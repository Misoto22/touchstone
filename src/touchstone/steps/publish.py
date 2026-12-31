"""Offer the change as a pull request, and carry out a person's decision on it."""

from __future__ import annotations

from typing import Literal

from touchstone.journal import Step
from touchstone.policy import concerns
from touchstone.records import Candidate, Finding, Proof, Published, Review
from touchstone.steps.tools import State, Tools


def publish(tools: Tools, state: State) -> tuple[State, Step]:
    finding = Finding.model_validate(state["finding"])
    candidate = Candidate.model_validate(state["candidate"])
    proof = Proof.model_validate(state["proof"])
    verdict = Review.model_validate(state["review"]) if state.get("review") else None
    reasons = concerns(finding, candidate, proof, verdict, tools.config.project.protected)
    detail = "; ".join(reasons) or "ready to merge"
    if state.get("rehearsal"):
        # Not settled in the journal: a rehearsal must not stop a real run from
        # raising the same finding.
        return {"outcome": "rehearsed", "detail": detail}, Step("publish", "rehearsed", detail)

    branch = f"touchstone/{finding.id}"
    pull = tools.forge.find(branch)
    head = tools.workspace.commit(
        candidate,
        branch=branch,
        message=f"{finding.commit_subject}\n\n{finding.summary}\n",
        author=tools.identity,
        push=pull is None,
    )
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
        body=describe(finding, proof, verdict, reasons),
        draft=bool(reasons),
    )
    published = Published(
        number=pull["number"], url=pull["html_url"], branch=branch, head=head, draft=bool(reasons)
    )
    outcome = "waiting" if reasons else "proposed"
    tools.journal.settle(state["run"], finding, candidate.paths, outcome, detail, published.number)
    return (
        {"published": published.model_dump(mode="json"), "outcome": outcome, "detail": detail},
        Step("publish", outcome, published.url),
    )


def decide(
    tools: Tools, state: State, *, answer: Literal["approve", "close"], reason: str
) -> tuple[State, Step]:
    """Do what a person said about a pull request that waited for them."""
    published = Published.model_validate(state["published"])
    finding = Finding.model_validate(state["finding"])
    paths = Candidate.model_validate(state["candidate"]).paths

    if answer == "close":
        tools.forge.close(published.number)
        outcome, detail = "closed", reason or "a person closed it"
    else:
        current = tools.forge.pull(published.number)
        if current["state"] != "open" or current["head"]["sha"] != published.head:
            # The approval was for the change that was examined, not for
            # whatever the branch holds now.
            outcome, detail = "stale", "the pull request changed after it was examined"
        else:
            tools.forge.ready(published.number)
            outcome, detail = "proposed", "a person approved it"
    tools.journal.settle(state["run"], finding, paths, outcome, detail, published.number)
    return {"outcome": outcome, "detail": detail}, Step("decide", outcome, detail)


def describe(
    finding: Finding, proof: Proof, review: Review | None, reasons: tuple[str, ...]
) -> str:
    """The pull request text. Claims and evidence stay apart."""
    judged = f"**{review.verdict}**: {review.reason}" if review else "not completed"
    lines = [
        finding.summary,
        "",
        "## Why",
        "",
        finding.rationale,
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
        lines += ["", "## Needs a person because", "", *(f"- {reason}" for reason in reasons)]
    return "\n".join([*lines, "", "_Opened by Touchstone. A person merges it._"])
