import json

from touchstone import relations, serving
from touchstone.actions import Activity, Kept
from touchstone.development import Development
from touchstone.relations import Link, Told

PAGE = {
    "name": "site",
    "private": True,
    "dependencies": {"@acme/kit": "^2.1.0", "react": "19.0.0", "@acme/own": "workspace:*"},
    "devDependencies": {"lint": "github:acme/lint#v3", "@acme/shared": "catalog:"},
}
PROJECT = """
packages:
  # url: https://github.com/acme/old
  Kit:
    minorVersion: 0.5.0
    url: https://github.com/acme/swift-kit.git
  Plain:
    url: https://github.com/acme/plain
    from: "1.2.0"
targets:
  App:
    version: "9"
"""
SWIFT = """
let package = Package(dependencies: [
    // .package(url: "https://github.com/acme/old", from: "1.0.0"),
    .package(url: "https://github.com/acme/swift-kit.git", .upToNextMinor(from: "0.4.1")),
    .package(path: "../local"),
    .package(url: "https://github.com/acme/plain", from: "1.0.0"),
])
"""
PYTHON = """
[project]
dependencies = ["tool @ git+https://github.com/acme/tool.git@v1.4", "pydantic>=2"]
[project.urls]
Homepage = "https://github.com/acme/app"
[tool.uv.sources]
lib = { git = "https://github.com/acme/lib", tag = "v2.0" }
"""
FLOW = f"""
# uses: acme/old/.github/workflows/x.yml@v1
on:
  workflow_call:
    inputs:
      image:
        description: Such as ghcr.io/acme/example.
jobs:
  title:
    uses: acme/ci/.github/workflows/title.yml@{"a" * 40} # v0.9.0
  rules:
    uses: acme/ci/.github/workflows/rules.yml@{"b" * 40} # main 2026-11
  test:
    steps:
      - uses: actions/checkout@v9
        with:
          repository: acme/fixtures
      - run: git clone --depth 1 git@github.com:acme/web.git "$RUNNER_TEMP/web"
    container: ghcr.io/acme/app/web:1.2@sha256:0
"""


def told(files):
    """`files` are texts by their path."""
    given = dict(files)
    found = relations.files(given)
    _, asked = relations.question(found)
    answer = {key: {"text": given[place.removeprefix("HEAD:")]} for key, place in asked.items()}
    return relations.read(found, answer)


def links(path, text):
    return {
        (each.kind, each.to, each.name, each.version) for each in told(files={path: text}).links
    }


def test_packages_are_found_with_their_versions():
    assert links("apps/ios/project.yml", PROJECT) == {
        ("package", "acme/swift-kit", "swift-kit", "0.5.0"),
        ("package", "acme/plain", "plain", "1.2.0"),
    }
    assert links("Package.swift", SWIFT) == {
        ("package", "acme/swift-kit", "swift-kit", "0.4.1"),
        ("package", "acme/plain", "plain", "1.0.0"),
    }
    assert links("pyproject.toml", PYTHON) == {
        ("package", "acme/tool", "tool", "v1.4"),
        ("package", "acme/lib", "lib", "v2.0"),
    }
    assert links("Cargo.toml", 'core = { git = "https://github.com/acme/core", rev = "abc" }') == {
        ("package", "acme/core", "core", "abc")
    }
    assert links("package.json", json.dumps(PAGE)) == {
        ("package", "", "@acme/kit", "^2.1.0"),
        ("package", "", "react", "19.0.0"),
        ("package", "acme/lint", "lint", "v3"),
        ("package", "", "@acme/shared", ""),
    }


def test_a_workflow_uses_others_their_images_and_their_source():
    assert links(".github/workflows/ci.yml", FLOW) == {
        ("ci", "acme/ci", "title.yml", "v0.9.0"),
        ("ci", "acme/ci", "rules.yml", "bbbbbbb"),
        ("ci", "actions/checkout", "checkout", "v9"),
        ("source", "acme/fixtures", "fixtures", ""),
        ("source", "acme/web", "web", ""),
        ("image", "acme/app", "acme/app/web", "1.2"),
    }
    assert links("compose.yaml", "image: ghcr.io/acme/app:latest") == {
        ("image", "acme/app", "acme/app", "latest")
    }
    assert links(".gitmodules", "url = ../x\nurl = https://github.com/acme/theme.git") == {
        ("source", "acme/theme", "theme", "")
    }


def test_only_files_that_are_its_own_are_read_and_not_too_many():
    paths = ["vendor/a/package.json", "README.md", "a/b/c/d/e/package.json", ".x/Cargo.toml"]
    assert relations.files([*paths, "web/package.json", "Dockerfile"]) == (
        "Dockerfile",
        "web/package.json",
    )
    assert len(relations.files(f"p{number}/package.json" for number in range(99))) == 40


def test_a_broken_file_does_not_hide_the_others():
    found = told(files={"package.json": "{", "Package.swift": SWIFT, "web/package.json": "[]"})
    assert len(found.links) == 2 and found.publishes == ()
    assert relations.read(("package.json",), {"f0": None}) == Told()


def test_each_need_is_told_once_and_only_between_those_shown():
    kit = {"name": "@acme/kit", "devDependencies": {"@acme/kit": "1"}}
    found = {
        "Acme/Site": told(
            files={
                "package.json": json.dumps(PAGE),
                "web/package.json": json.dumps(PAGE),
                ".github/workflows/ci.yml": FLOW,
            }
        ),
        "Acme/Kit": told(files={"packages/kit/package.json": json.dumps(kit)}),
        "Acme/CI": Told(),
    }
    needs = relations.needs(found, {"Acme/Kit": "v2.3.0"}, lambda name: name.partition("/")[2])
    assert needs["Acme/Kit"] == needs["Acme/CI"] == ()
    package, *flows = needs["Acme/Site"]
    assert package.model_dump() == {
        "repository": "Acme/Site",
        "on": "Kit",
        "to": "Acme/Kit",
        "kind": "package",
        "name": "@acme/kit",
        "version": "^2.1.0",
        "latest": "v2.3.0",
        "file": "package.json",
    }
    assert {(each.to, each.kind, each.name) for each in flows} == {
        ("Acme/CI", "ci", "title.yml"),
        ("Acme/CI", "ci", "rules.yml"),
    }


def test_a_project_says_what_it_needs_of_those_that_are_not_hidden(tmp_path):
    link = Link(kind="package", to="acme/kit", name="kit", version="1.0.0", file="Package.swift")
    along = {
        "acme/app": Development(relations=Told(links=(link,))),
        "acme/kit": Development(),
    }

    class Actions:
        def read(self, names):
            return {name: Activity() for name in names}

        def development(self, names):
            return {name: Kept(along[name]) for name in names}

    desk = serving.Desk((), tuple(along), actions=Actions(), kept=tmp_path / "shelves.json")
    app, kit = desk.projects()
    assert [(each.on, each.version) for each in app.needs] == [("kit", "1.0.0")]
    assert kit.needs == ()
    assert "relations" not in app.model_dump()["repositories"][0]["development"]
    desk.place("kit", "hidden")
    [app] = [each for each in desk.projects() if each.name == "app"]
    assert app.needs == ()


def test_the_workers_of_a_repository_are_told_by_their_files():
    found = relations.files(["web/wrangler.jsonc", "api/wrangler.toml", "tests/wrangler.toml"])
    assert found == ("api/wrangler.toml", "web/wrangler.jsonc")
    toml = {"text": 'name = "shop-api"\n[[queues]]\nname = "MAIL"\n'}
    json = {"text": '{\n  // "name" is it\n  "name": "shop-web",\n  "x": [{ "name": "Y" }]\n}'}
    assert relations.read(found, {"f0": toml, "f1": json}).workers == ("shop-api", "shop-web")


def test_the_workers_of_a_repository_with_very_many_files_are_still_found():
    others = [f".github/workflows/check-{each}.yml" for each in range(60)]
    found = relations.files([*others, "packages/web/wrangler.jsonc", "packages/api/wrangler.toml"])
    assert set(found[:2]) == {"packages/web/wrangler.jsonc", "packages/api/wrangler.toml"}
    assert len(found) == 40
