"""Take up an open pull request again, after its checks or a person objected.

It goes through the same steps as a new change. What differs is the start, from
the change as it is on GitHub, and the end: a further commit on the same branch
and a reply, which also says what was dealt with.
"""

from touchstone import briefs
from touchstone.conversation import News, Reply, mark_reply, quiet, told
from touchstone.journal import Step
from touchstone.policy import concerns, unfit
from touchstone.records import Candidate, Finding, Proof, Published, Pull, Review
from touchstone.steps.observe import index
from touchstone.steps.tools import State, Tools, forbidden

#: Failed checks whose logs the author is shown.
_CHECKS = 3


def request(tools: Tools, news: News) -> str:
    """What is asked of the author, or nothing if the checks that failed never ran."""
    parts = []
    logs = [(check.name, tools.forge.log(check)) for check in news.checks[:_CHECKS]]
    ran = [(name, log) for name, log in logs if log is not None]
    if news.comments:
        said = "\n\n".join(told(comment) for comment in news.comments)
        parts.append(
            "People who decide about this pull request commented. Do what they ask as far as it"
            " concerns this change; where it does not, or is mistaken, say so in your answer.\n\n"
            + briefs.quoted("comments", said)
        )
    if ran:
        shown = "\n\n".join(f"{name}:\n{log}" for name, log in ran)
        more = ", ".join(check.name for check in news.checks[_CHECKS:])
        parts.append(
            "Checks fail on GitHub. Find out whether the change causes"
            " it. If it does not, report nothing and say what does.\n\n"
            + briefs.quoted("checks", shown + (f"\n\nAlso failing: {more}" if more else ""))
        )
    return "\n\n".join(parts)


def revisit(tools: Tools, state: State) -> tuple[State, Step]:
    """Start from the change as it is on GitHub."""
    pull = Pull.model_validate(state["pull"])
    candidate = tools.workspace.published(pull.branch, pull.head, pull.base)
    if candidate is None:
        detail = "the branch moved while it was looked at"
        return {"outcome": "stale", "detail": detail}, Step("revisit", "stale", detail)
    index(tools, pull.base)
    update: State = {
        "base": pull.base,
        "attempt": 0,
        "candidate": candidate.model_dump(mode="json"),
        "feedback": pull.request,
    }
    return update, Step("revisit", "ok", f"pull request {pull.number} at {pull.head[:12]}")


def update(tools: Tools, state: State) -> tuple[State, Step]:
    """Add a commit to the pull request, unless its branch moved in the meantime."""
    pull = Pull.model_validate(state["pull"])
    finding = Finding.model_validate(state["finding"])
    candidate = Candidate.model_validate(state["candidate"])
    review = Review.model_validate(state["review"]) if state.get("review") else None
    config = tools.config
    # Asked again here: an exported change comes from another machine.
    broken = forbidden(tools, candidate)
    if broken:
        return _end("forbidden", broken)
    now = tools.forge.conversation(pull.number)
    reasons = concerns(
        finding,
        candidate,
        Proof.model_validate(state["proof"]),
        review,
        config.permissions.files,
        config.limits,
    )
    if now.draft:
        # It waited for a person before, and no person has decided since.
        reasons = (*reasons, "it was a draft before this follow-up")
    if config.permissions.asks_nobody:
        if why := unfit(review):
            return _end("refuted", why)
        reasons = ()
    detail = "; ".join(reasons) or "ready to merge"
    if state.get("rehearsal"):
        return _end("rehearsed", detail)

    if not now.open or now.foreign or now.branch != pull.branch:
        return _end("stale", "the pull request was closed or replaced during the follow-up")
    # Pushed only onto the commit that was examined.
    head = tools.workspace.commit(
        candidate,
        branch=pull.branch,
        message=f"{finding.commit_subject}\n\n{finding.answer or finding.summary}\n",
        author=tools.identity,
        onto=pull.head,
    )
    if head is None:
        return _end("stale", "somebody pushed to the branch during the follow-up")
    if reasons and not now.draft:
        tools.forge.unready(pull.number)
    elif now.draft and not reasons:
        tools.forge.ready(pull.number)
    published = Published(
        number=pull.number, url=now.url, branch=pull.branch, head=head, draft=bool(reasons)
    )
    outcome = "waiting" if reasons else "proposed"
    tools.audit.record(tools.actor, "update", published.url, reason=detail)
    tools.journal.settle(state["run"], finding, candidate.paths, outcome, detail, pull.number)
    return (
        {"published": published.model_dump(mode="json"), "outcome": outcome, "detail": detail},
        Step("update", outcome, published.url),
    )


def respond(tools: Tools, state: State) -> tuple[State, Step]:
    """Say on the pull request what came of it. That also marks it as dealt with."""
    pull = Pull.model_validate(state["pull"])
    if state.get("rehearsal"):
        # Kept for the machine that publishes: it has to say how this ended.
        over = {key: state[key] for key in ("outcome", "detail")}
        ending = None if state["outcome"] == "rehearsed" else over
        return {"ending": ending, "outcome": "rehearsed"}, Step(
            "respond", "rehearsed", state["detail"]
        )
    if state["outcome"] == "stale":
        return {}, Step("respond", "skipped", "somebody else went on with it")
    now = tools.forge.conversation(pull.number)
    if state["run"] in {reply.run for reply in now.replies}:
        return {}, Step("respond", "ok", "said before this run was cut short")
    tools.forge.comment(pull.number, _reply(tools, state, pull, len(now.replies) + 1))
    tools.audit.record(tools.actor, "reply", now.url, reason=state["outcome"])
    return {}, Step("respond", "ok", now.url)


def _reply(tools: Tools, state: State, pull: Pull, turn: int) -> str:
    if state.get("published"):
        finding = Finding.model_validate(state["finding"])
        proof = Proof.model_validate(state["proof"])
        review = Review.model_validate(state["review"]) if state.get("review") else None
        judged = f"**{review.verdict}**: {quiet(review.reason)}" if review else "not completed"
        lines = [
            f"Pushed {state['published']['head']}.",
            "",
            quiet(finding.answer or finding.summary),
            "",
            f"- Proof: **{proof.outcome}**, {proof.detail}",
            "- Project checks: passed",
            f"- Independent review: {judged}",
        ]
        if state["outcome"] == "waiting":
            lines += ["", f"This needs a person: {quiet(state['detail'])}."]
    elif state["outcome"] == "kept":
        lines = ["I looked into this and changed nothing.", "", quiet(state["detail"])]
    else:
        lines = [f"I could not resolve this ({state['outcome']}): {quiet(state['detail'])}"]
    limit = tools.config.limits.follow_ups
    last = " A person has to take it from here." if turn >= limit else ""
    reply = Reply(run=state["run"], head=pull.head if pull.checked else "", seen=pull.seen)
    lines += ["", f"_Touchstone, follow-up {turn} of {limit}.{last}_", ""]
    lines.append(mark_reply(reply))
    return "\n".join(lines)


def _end(outcome: str, detail: str) -> tuple[State, Step]:
    return {"outcome": outcome, "detail": detail}, Step("update", outcome, detail)
