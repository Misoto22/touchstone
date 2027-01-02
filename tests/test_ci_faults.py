"""Why a run failed and who can help: again, an agent, or only the owner."""

import pytest

from touchstone import ci_log
from touchstone.ci_faults import read


def told(text, *notes):
    return [(each.kind, each.who) for each in read(ci_log.read(text) if text else None, notes)]


def test_an_updater_whose_push_was_refused_is_for_an_agent():
    text = """##[group]Run git push origin HEAD:updates
git push origin HEAD:updates || echo "no TOKEN is set"
shell: /usr/bin/bash -e {0}
env:
  GH_TOKEN: ***

 ! [rejected]          updates -> updates (stale info)
error: failed to push some refs to 'https://github.com/example/lantern'
##[error]Process completed with exit code 128."""
    assert told(text)[0] == ("push", "agent")


def test_a_sync_without_rights_elsewhere_needs_its_owner_and_has_more_to_mend():
    text = """##[group]Run ./sync.sh
gh: Resource not accessible by integration (HTTP 403)
lantern: blocked: rule source missing: /home/runner/_work/fleet/rules/50-project.md
##[error]Process completed with exit code 1."""
    assert told(text) == [("foreign", "owner"), ("file", "agent")]


def test_a_smoke_test_that_looks_in_the_wrong_place_is_for_an_agent():
    text = """##[group]Run ./smoke.sh
expected version 1.4.2, got 1.4.1 (cf-cache-status: HIT)
smoke test failed
##[error]Process completed with exit code 1."""
    assert told(text) == [("test", "agent")]


def test_a_build_that_gets_nothing_from_a_shop_is_for_an_agent():
    text = """##[group]Run pnpm build
Error: Failed to fetch products from the shop
    at async generateStaticParams (page.js:1:1197)
##[error]Process completed with exit code 1."""
    assert told(text) == [("upstream", "agent")]


def test_an_upload_that_timed_out_only_has_to_be_run_again():
    text = """##[group]Run upload
error: exportArchive App Store Connect Error. The request timed out.
##[error]Process completed with exit code 1."""
    assert told(text) == [("network", "again")]


def test_what_github_did_not_start_is_for_the_owner():
    note = (
        "The job was not started because recent account payments have failed or your spending "
        "limit needs to be increased. Please check the 'Billing & plans' section in your settings"
    )
    assert told("", note) == [("billing", "owner")]


def test_what_nobody_recognises_says_what_the_program_said_last():
    text = """error: SKILL.md names a file that is not installed
##[error]Process completed with exit code 1.
git version 2.56.0"""
    [only] = read(ci_log.read(text))
    assert (only.kind, only.said) == ("other", "error: SKILL.md names a file that is not installed")


@pytest.mark.parametrize(
    ("line", "fault"),
    [
        ("Not interactive: set the CLOUDFLARE_API_TOKEN environment variable", "secret"),
        ("##[error]Input required and not supplied: token", "secret"),
        ("GitHub Actions is not permitted to create or approve pull requests.", "setting"),
        ("E   AssertionError: assert 1 == 2", "test"),
        ("src/a.ts(3,1): error TS2322: Type 'a' is not assignable", "check"),
        ("FAILED tests/test_a.py::test_b - Timeout: Test timed out", "test"),
        ("something nobody has seen", "other"),
    ],
)
def test_the_rest_is_told_apart(line, fault):
    assert told(line)[0][0] == fault


def test_a_time_out_beside_a_real_fault_is_what_came_of_it():
    assert told("ETIMEDOUT\nAssertionError: x") == [("test", "agent")]
