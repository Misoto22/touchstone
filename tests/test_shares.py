"""Who uses a machine, told from a made-up list of processes."""

import json
import subprocess
import sys
from pathlib import Path

from touchstone.control import shares


def test_what_was_started_counts_for_who_started_it(tmp_path):
    repo = tmp_path / "shop"
    (repo / ".git").mkdir(parents=True)
    all_ = {
        1: [0, 0.0, 10, "/sbin/init"],
        10: [1, 0.1, 100, "claude"],
        11: [10, 1.5, 200, "node vitest --token=secret"],
        20: [1, 0.0, 50, "/runner/bin/Runner.Worker spawnclient"],
        21: [20, 2.0, 400, "python /runner/_work/harbour/harbour/.venv/bin/pytest"],
        30: [1, 0.2, 900, "/apps/ComfyUI/.venv/bin/python main.py --listen"],
        40: [1, 0.3, 70, "make"],
    }
    known = {10: ("s-1", str(repo))}
    found = shares.told(all_, known, {40: str(repo)}, {30: 5_000_000_000})
    told = {(each["kind"], each["name"] or each["project"]): each for each in found}
    assert told["session", "shop"]["used"] == 1.6
    assert told["session", "shop"]["session"] == "s-1"
    assert told["ci", "harbour"]["memory"] == 450
    assert told["pictures", "ComfyUI"]["graphics"] == 5_000_000_000
    assert told["project", "shop"]["used"] == 0.3
    assert found[-1]["kind"] == "other"
    assert "secret" not in json.dumps(found)


def test_it_runs_by_itself_on_this_machine():
    script = Path(shares.__file__).read_text()
    answer = subprocess.run(
        [sys.executable, "-"], input=script, capture_output=True, text=True, timeout=60
    )
    found = json.loads(answer.stdout)
    assert found["shares"], answer.stderr
    assert all(each["memory"] >= 0 for each in found["shares"])
