"""What a run will do, before GitHub names its jobs, and what its jobs wrote."""

import base64

import pytest
from test_actions import GitHub, settle, step
from test_ci_jobs import job

from touchstone import ci_log, ci_plan
from touchstone.actions import Actions, Answer

CI = """
on: [push]
jobs:
  deploy:
    needs: [build, test]
    uses: ./.github/workflows/deploy.yml
  lint: {runs-on: ubuntu, steps: []}
  test:
    name: Test on ${{ matrix.os }}
    needs: lint
    strategy:
      matrix:
        os: [linux, mac]
        include: [{os: windows, slow: true}]
  build:
    needs: lint
    strategy: {matrix: {py: [3.14, 3.15], os: [a, b], exclude: [{py: 3.14, os: b}]}}
  tell: {needs: deploy, if: always()}
"""
DEPLOY = """
on: workflow_call
jobs:
  staging: {environment: staging}
  production: {needs: staging, environment: {name: production, url: https://example.invalid}}
"""
FILES = {".github/workflows/ci.yml": CI, ".github/workflows/deploy.yml": DEPLOY}


def plan(**files):
    return ci_plan.read(".github/workflows/ci.yml", lambda path: (FILES | files).get(path, ""))


def named(number, name, **more):
    return ci_plan.Job(id=number, name=name, state="passed", url="", **more)


def test_the_file_says_what_waits_for_what_also_through_a_called_workflow():
    stages = {each.stage.key: each.stage for each in plan()}
    assert {key: each.needs for key, each in stages.items()} == {
        "deploy / staging": ("build", "test"),
        "deploy / production": ("deploy / staging",),
        "lint": (),
        "test": ("lint",),
        "build": ("lint",),
        "tell": ("deploy / production",),
    }
    assert stages["test"].name == "Test on"
    assert stages["test"].legs == ("Test on linux", "Test on mac", "Test on windows")
    assert stages["build"].legs == ("build (3.14, a)", "build (3.15, a)", "build (3.15, b)")
    assert stages["deploy / production"].environment == "production"


def test_the_jobs_of_a_run_find_their_stage_and_none_is_lost():
    jobs = (
        named(1, "lint"),
        named(2, "Test on linux"),
        named(3, "Test on mac"),
        named(4, "deploy / staging"),
        named(5, "something else"),
    )
    usual = {"Test on linux": 60.0, "Test on mac": 90.0, "build (3.15, a)": 30.0}
    found = {each.key: each for each in ci_plan.put_together(plan(), jobs, usual)}
    assert found["test"].jobs == (2, 3) and found["test"].legs == ()
    assert found["test"].usual == 90 and found["build"].usual == 30
    assert found["build"].jobs == () and len(found["build"].legs) == 3
    assert found["deploy / staging"].jobs == (4,)
    assert found["#5"].jobs == (5,)


@pytest.mark.parametrize(
    "text",
    ["", "jobs: [", "jobs: 3", "a: &a [*a]", "jobs: {a: {needs: b}, b: {needs: a}}", "- 1"],
)
def test_a_file_that_makes_no_sense_plans_nothing(text):
    assert plan(**{".github/workflows/ci.yml": text}) == ()
    assert ci_plan.put_together((), (named(1, "a"),), {}) == ()


def test_a_called_workflow_that_cannot_be_read_is_one_stage():
    text = "jobs: {call: {uses: x/y/.github/workflows/z.yml@v1}}"
    [only] = plan(**{".github/workflows/ci.yml": text})
    [told] = ci_plan.put_together((only,), (named(1, "call / a"), named(2, "call / b")), {})
    assert told.jobs == (1, 2)


def test_a_matrix_that_only_the_run_knows_has_no_legs():
    text = "jobs: {a: {strategy: {matrix: '${{ fromJSON(needs.b.outputs.c) }}'}}}"
    [only] = plan(**{".github/workflows/ci.yml": text})
    assert only.stage.legs == ()
    [told] = ci_plan.put_together((only,), (named(1, "a (1)"), named(2, "a (2)")), {})
    assert told.jobs == (1, 2)


class Whole(GitHub):
    """With the run itself, the files of its commit, the runs before and the log of a job."""

    def __call__(self, path, tag):
        if path.endswith("/actions/runs/1"):
            told = '{"path": ".github/workflows/ci.yml@refs/heads/main", "workflow_id": 9,'
            return Answer(200, "", 4000, told + '"head_sha": "abc"}')
        if "/contents/" in path:
            self.asked.append((path, tag))
            file = path.partition("/contents/")[2].partition("?")[0]
            content = base64.b64encode(FILES[file].encode()).decode()
            return Answer(200, "", 4000, f'{{"content": "{content}"}}')
        if path.endswith("/logs"):
            self.asked.append((path, tag))
            return self.answers["log"]
        return super().__call__(path, tag)


LOG = "\n".join(
    [
        "2027-01-01T00:00:00.1234567Z ##[group]Run make",
        *(f"2027-01-01T00:00:01.0Z line {number}" for number in range(300)),
        "2027-01-01T00:00:02.0Z \x1b[31mE   assert 1 == 2\x1b[0m",
        "2027-01-01T00:00:02.0Z ##[error]Process completed with exit code 1.",
        *(f"2027-01-01T00:00:03.0Z Cleaning {number}" for number in range(20)),
    ]
)


def actions(**answers):
    told = {"total_count": 1, "jobs": [job(1, name="lint")]}
    return Actions(Whole(jobs=told, runs={"workflow_runs": [{"id": 7}]}, **answers))


def test_a_run_is_told_with_its_plan_and_how_long_it_usually_takes():
    found = actions()
    found.jobs("a/b", 1)
    settle(found)
    told = found.jobs("a/b", 1)
    stages = {each.key: each for each in told.stages}
    assert stages["lint"].jobs == (1,) and stages["lint"].usual == 29 * 60
    assert stages["tell"].jobs == ()
    assert any("ref=abc" in path for path, _ in found.ask.asked)
    asked = len(found.ask.asked)
    found.jobs("a/b", 1)
    assert len(found.ask.asked) == asked, "nothing is asked twice"


def test_the_steps_of_a_job_are_told_with_their_times():
    steps = [
        step("Set up", "completed") | {"number": 1, "conclusion": "success"},
        step("Test", "in_progress") | {"number": 2, "started_at": "2027-01-01T00:01:00Z"},
    ]
    found = actions()
    found.ask.answers["jobs"] = {"total_count": 1, "jobs": [job(1, "in_progress", steps=steps)]}
    told = found.steps("a/b", 1, 1)
    assert [(each.name, each.state) for each in told] == [("Set up", "passed"), ("Test", "running")]
    assert found.steps("a/b", 1, 2) is None


def test_of_a_log_what_matters_comes_first_and_the_rest_in_parts():
    found = actions(log=Answer(200, "", None, LOG))
    log = found.log("a/b", 1)
    part = ci_log.part(log)
    texts = [each.text for each in part.lines]
    assert "E   assert 1 == 2" in texts and texts[-4] == "Process completed with exit code 1."
    assert part.total == 323 and len(part.lines) == 120
    assert {each.kind for each in part.lines} == {"plain", "wrong", "error"}
    earlier = ci_log.part(log, before=part.first)
    assert earlier.first + len(earlier.lines) == part.first
    assert len(ci_log.part(log, after=300).lines) == 23
    found.log("a/b", 1)
    assert len(found.ask.asked) == 1, "a log is fetched once"
