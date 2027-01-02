from test_actions import GitHub, settle, step

from touchstone.actions import Actions
from touchstone.ci_jobs import read


def job(number, status="completed", conclusion="success", steps=None, **changes):
    return {
        "id": number,
        "name": f"job {number}",
        "html_url": f"https://github.com/a/b/actions/runs/1/job/{number}",
        "status": status,
        "conclusion": conclusion if status == "completed" else None,
        "started_at": f"2027-01-01T00:{number:02}:00Z",
        "completed_at": "2027-01-01T00:30:00Z" if status == "completed" else None,
        "steps": [step("Set up", "completed")] if steps is None else steps,
        "runner_name": "",
    } | changes


def test_every_state_of_a_job_is_told():
    """One after another, side by side, waiting, left out, broken off, and never taken."""
    failed = [step("Set up", "completed"), step("Test", "completed") | {"conclusion": "failure"}]
    found = read(
        [
            job(9, "queued", steps=[]),
            job(8, "waiting", steps=[]),
            job(1),
            job(2, steps=failed, conclusion="failure"),
            job(3, "in_progress", steps=[step("A", "completed"), step("B", "in_progress")]),
            job(4, conclusion="skipped", steps=[]),
            job(5, conclusion="cancelled"),
            job(6, conclusion="cancelled", steps=[]),
            job(7, conclusion="failure", steps=[]),
        ]
    )
    assert {each.id: each.state for each in found} == {
        1: "passed",
        2: "failed",
        3: "running",
        4: "skipped",
        5: "cancelled",
        6: "cancelled",
        7: "unstarted",
        8: "waiting",
        9: "queued",
    }
    by = {each.id: each for each in found}
    assert by[2].step == "Test"
    assert (by[3].step, by[3].done, by[3].total, by[3].finished) == ("B", 1, 2, None)
    # Only what ran has a place on the clock, and those come first.
    assert [each.id for each in found if each.started] == [1, 2, 3, 5]
    assert [each.id for each in found][:4] == [1, 2, 3, 5]


def test_a_large_matrix_is_read_page_by_page():
    class Paged(GitHub):
        def __call__(self, path, tag):
            page = int(path.rpartition("=")[2])
            numbers = range(1, 51) if page == 1 else range(51, 61)
            self.answers["jobs"] = {"total_count": 60, "jobs": [job(each % 60) for each in numbers]}
            return super().__call__(path, tag)

    actions = Actions(Paged())
    actions.jobs("a/b", 1)
    settle(actions)
    assert len(actions.jobs("a/b", 1).jobs) == 60
    assert len(actions.ask.asked) == 2
