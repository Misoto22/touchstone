import pytest
from conftest import FINDING

from touchstone.config import Limits
from touchstone.permissions import FileRules
from touchstone.policy import concerns
from touchstone.records import Candidate, Finding, Proof, Review

PROVEN = Proof(outcome="proven", detail="both ways")
APPROVED = Review(verdict="approve", reason="Fine.")


def judge(*paths, risk="low", proof=PROVEN, review=APPROVED, **rules):
    finding = Finding.model_validate({**FINDING, "risk": risk})
    candidate = Candidate(base="0" * 40, patch="x", paths=paths or ("src/a.py",))
    return concerns(finding, candidate, proof, review, FileRules(**rules), Limits())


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


def test_a_large_change_goes_to_a_person():
    assert "11 files" in judge(*(f"src/{n}.py" for n in range(11)))[0]
    big = Candidate(base="0" * 40, patch="--- a/x\n+++ b/x\n" + "+y\n" * 401, paths=("x",))
    finding = Finding.model_validate(FINDING)
    [reason] = concerns(finding, big, PROVEN, APPROVED, FileRules(), Limits())
    assert "401 lines" in reason
