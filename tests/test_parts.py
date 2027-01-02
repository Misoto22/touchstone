"""What a repository is made of, told from the names of its files and a few of them."""

import json
import re

from touchstone import parts

FILES = (
    "README.md",
    "Dockerfile",
    "pyproject.toml",
    "src/shop/app.py",
    "src/shop/models.py",
    "tests/test_app.py",
    "frontend/package.json",
    "frontend/next.config.ts",
    "frontend/src/page.tsx",
    "apps/ios/project.yml",
    "apps/ios/Sources/App.swift",
    "deploy/compose.yml",
)
PAGE = json.dumps({"dependencies": {"next": "^16.1.0", "react": "19"}})
SERVER = '[project]\ndependencies = ["fastapi>=0.120", "httpx"]\n'


def commits(*each):
    return {"nodes": [{"message": message, "committedDate": at} for message, at in each]}


def answered(found, **texts):
    """GitHub's answer to the question about `found`. The folder decides when it changed."""
    _, asked = parts.question(found)
    branch, answer = {}, {}
    for name, value in asked.items():
        if name.startswith("m"):
            answer[name] = {"text": texts.get(re.split("[:/]", value)[-1].replace(".", "_"), "")}
        else:
            branch[name] = commits(
                ("chore(main): release 2.0.0", "2027-01-02"),
                (f"Change {value}\n\nWhy.", "2027-01-01"),
            )
    return answer | {"defaultBranchRef": {"target": branch}}


def test_a_project_is_told_part_by_part():
    found = parts.places(FILES)
    told = parts.read(found, answered(found, package_json=PAGE, pyproject_toml=SERVER))
    assert [(each.kind, each.folders, each.tech) for each in told] == [
        ("ios", ("apps/ios",), "Swift"),
        ("web", ("frontend",), "Next.js 16"),
        ("server", ("", "src"), "FastAPI"),
        ("infra", ("deploy",), "Docker"),
    ]
    assert told[1].changed == parts.Changed(title="Change frontend", at="2027-01-01")


def test_a_hole_counts_where_its_package_is_used():
    found = parts.places(FILES)
    told = parts.read(found, answered(found))
    holes = [("frontend/package-lock.json", "a"), ("frontend/package-lock.json", "a")]
    counted = parts.with_holes(told, [*holes, ("uv.lock", "b"), ("elsewhere/go.mod", "c")])
    assert {each.kind: each.holes for each in counted} == {
        "ios": 0,
        "web": 1,
        "server": 1,
        "infra": 0,
    }


def test_a_file_that_cannot_be_read_hides_nothing():
    found = parts.places(FILES)
    told = parts.read(found, answered(found, package_json="{", pyproject_toml="["))
    assert [each.kind for each in told] == ["ios", "web", "server", "infra"]
    assert told[2].tech == "Python"


def test_an_app_for_the_mac_is_no_iphone_app():
    found = parts.places(["project.yml", "Sources/App.swift"])
    told = parts.read(found, answered(found, project_yml="platform: macOS"))
    assert [(each.kind, each.folders) for each in told] == [("mac", ("", "Sources"))]


def test_a_library_has_no_parts():
    assert parts.places(["README.md", "pyproject.toml", "src/a.py", "tests/package.json"]) == ()
