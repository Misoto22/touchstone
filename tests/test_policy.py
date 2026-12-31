from __future__ import annotations

import pytest
from conftest import FINDING

from touchstone.policy import concerns
from touchstone.records import Candidate, Finding, Proof, Review

PROVEN = Proof(outcome="proven", detail="both ways")
APPROVED = Review(verdict="approve", reason="Fine.")


def judge(*paths, risk="low", proof=PROVEN, review=APPROVED, protected=()):
    finding = Finding.model_validate({**FINDING, "risk": risk})
    candidate = Candidate(base="0" * 40, patch="x", paths=paths or ("src/a.py",))
    return concerns(finding, candidate, proof, review, protected)


def test_nothing_to_say_about_a_proven_approved_low_risk_change():
    assert judge() == ()


@pytest.mark.parametrize(
    "path",
    [".github/workflows/ci.yml", "db/migrations/1.sql", ".env.example", "a/CLAUDE.md",
     "touchstone.toml", "infra/main.tf"],
)  # fmt: skip
def test_protected_files_go_to_a_person(path):
    assert path in judge(path, protected=("infra/",))[0]


@pytest.mark.parametrize(
    "change",
    [
        {"risk": "medium"},
        {"proof": Proof(outcome="unproven", detail="no test")},
        {"review": None},
        {"review": Review(verdict="reject", reason="No.")},
    ],
)
def test_each_missing_assurance_goes_to_a_person(change):
    assert len(judge(**change)) == 1
