"""Offer the change as a pull request, and carry out a person's decision on it."""

from touchstone.conversation import mark_origin, quiet
from touchstone.forge import PREFIX
from touchstone.journal import Step
from touchstone.policy import concerns, unfit
from touchstone.records import Candidate, Finding, Proof, Published, Review
from touchstone.steps.tools import State, Tools, forbidden, give_up
from touchstone.workspace import WorkspaceError


def publish(tools: Tools, state: State) -> tuple[State, Step]:
    finding = Finding.model_validate(state["finding"])
    candidate = Candidate.model_validate(state["candidate"])
    proof = Proof.model_validate(state["proof"])
    verdict = Review.model_validate(state["review"]) if state.get("review") else None
    config = tools.config
    # Asked again here: an exported change comes from another machine.
    broken = forbidden(tools, candidate)
    if broken:
        return {"outcome": "forbidden", "detail": broken}, Step("publish", "forbidden", broken)
    noted = concerns(finding, candidate, proof, verdict, config.permissions.files, config.limits)
    reasons = noted
    if config.permissions.asks_nobody:
        if (why := unfit(verdict)) and not state.get("rehearsal"):
            return give_up(tools, state, "refuted", why), Step("publish", "refuted", why)
        reasons = ()
    detail = "; ".join(reasons) or "ready to merge"
    if state.get("rehearsal"):
        # Not settled in the journal: a rehearsal must not stop a real run from
        # raising the same finding.
        return {"outcome": "rehearsed", "detail": detail}, Step("publish", "rehearsed", detail)

    branch = f"{PREFIX}{finding.id}"
    pull = tools.forge.find(branch)
    head = tools.workspace.commit(
        candidate,
        branch=branch,
        message=f"{finding.commit_subject}\n\n{finding.summary}\n",
        author=tools.identity,
        push=pull is None,
    )
    if head is None:
        raise WorkspaceError(f"{branch} holds other work on GitHub and has no pull request")
    # A pull request with this very head is this run's own, opened just before
    # it was cut short.
    if pull is not None and (pull["state"] != "open" or pull["head"]["sha"] != head):
        detail = f"pull request {pull['number']} already covers this finding"
        tools.journal.settle(
            state["run"], finding, candidate.paths, "duplicate", detail, pull["number"]
        )
        return {"outcome": "duplicate", "detail": detail}, Step("publish", "duplicate", detail)
    pull = pull or tools.forge.open(
        branch=branch,
        base=tools.config.project.branch,
        title=finding.commit_subject,
        body=describe(
            state["loop"],
            finding,
            proof,
            verdict,
            noted,
            waits=bool(reasons),
            merges="merge" in config.permissions.unattended,
        ),
        draft=bool(reasons),
    )
    published = Published(
        number=pull["number"], url=pull["html_url"], branch=branch, head=head, draft=bool(reasons)
    )
    outcome = "waiting" if reasons else "proposed"
    tools.audit.record(tools.actor, "open", published.url, reason=detail)
    tools.journal.settle(state["run"], finding, candidate.paths, outcome, detail, published.number)
    return (
        {"published": published.model_dump(mode="json"), "outcome": outcome, "detail": detail},
        Step("publish", outcome, published.url),
    )


def decide(tools: Tools, state: State) -> tuple[State, Step]:
    """Do what a person said about a pull request that waited for them."""
    published = Published.model_validate(state["published"])
    finding = Finding.model_validate(state["finding"])
    paths = Candidate.model_validate(state["candidate"]).paths
    answer = state["decision"]

    if answer["answer"] == "close":
        tools.forge.close(published.number)
        outcome, detail = "closed", answer["reason"] or "a person closed it"
    else:
        current = tools.forge.pull(published.number)
        if current["state"] != "open" or current["head"]["sha"] != published.head:
            # The approval was for the change that was examined, not for
            # whatever the branch holds now.
            outcome, detail = "stale", "the pull request changed after it was examined"
        else:
            tools.forge.ready(published.number)
            outcome, detail = "proposed", answer["reason"] or "a person approved it"
    tools.journal.settle(state["run"], finding, paths, outcome, detail, published.number)
    return {"outcome": outcome, "detail": detail}, Step("decide", outcome, detail)


def describe(
    loop: str,
    finding: Finding,
    proof: Proof,
    review: Review | None,
    reasons: tuple[str, ...],
    *,
    waits: bool = True,
    merges: bool = False,
) -> str:
    """The pull request text. Claims and evidence stay apart."""
    judged = f"**{review.verdict}**: {quiet(review.reason)}" if review else "not completed"
    lines = [
        quiet(finding.summary),
        "",
        "## Why",
        "",
        quiet(finding.rationale),
        "",
        "## Evidence",
        "",
        f"- Proof: **{proof.outcome}**, {proof.detail}",
        "- Project checks: passed",
        f"- Independent review: {judged}",
        f"- Risk, as the author rates it: {finding.risk}",
    ]
    if finding.tests:
        lines.append(f"- Test: {', '.join(f'`{name}`' for name in finding.tests)}")
    if reasons:
        lines += [
            "",
            "## Needs a person because" if waits else "## Worth knowing",
            "",
            *(f"- {quiet(reason)}" for reason in reasons),
        ]
    last = (
        "It is merged once its checks pass"
        if merges and not (reasons and waits)
        else "A person merges it"
    )
    lines += ["", f"_Opened by Touchstone. {last}._", "", mark_origin(loop, finding)]
    return "\n".join(lines)
