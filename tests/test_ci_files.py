"""Whether a workflow brings something to people is said by what is in it, and not by its name."""

import pytest

from touchstone.ci_files import Goal, flows, read

PUSH = "on: {push: {branches: [main]}}\n"


def only(text, name="site.yml"):
    [found] = flows({f".github/workflows/{name}": text})
    return found


def steps(*each, more=""):
    return f"{PUSH}name: Site\njobs:\n  one:\n    {more}\n    steps: [{', '.join(each)}]\n"


@pytest.mark.parametrize(
    ("step", "host"),
    [
        ("{run: pnpm wrangler deploy --env production}", "cloudflare"),
        ("{uses: cloudflare/wrangler-action@v3}", "cloudflare"),
        ("{uses: cloudflare/wrangler-action@v3, with: {command: pages deploy dist}}", "cloudflare"),
        ("{run: vercel deploy --prebuilt --prod}", "vercel"),
        ("{uses: actions/deploy-pages@v4}", "pages"),
        ("{uses: docker/build-push-action@v6, with: {push: true}}", "registry"),
        ("{run: docker compose up -d}", "docker"),
        ("{run: bundle exec fastlane ios release}", "appstore"),
        ("{run: xcrun altool --upload-app -f a.ipa}", "appstore"),
        ("{uses: pypa/gh-action-pypi-publish@v1}", "pypi"),
        ("{run: pnpm -r publish}", "npm"),
    ],
)
def test_where_it_delivers_to_is_read_from_its_steps(step, host):
    found = only(steps(step))
    assert found.delivers and found.to == (Goal(host=host),)


@pytest.mark.parametrize(
    "step",
    [
        "{run: pnpm test}",
        "{run: wrangler deploy --dry-run}",
        "{uses: cloudflare/wrangler-action@v3, with: {command: types}}",
        "{uses: docker/build-push-action@v6, with: {push: false}}",
        "{uses: docker/build-push-action@v6}",
        "{run: docker compose -f test.yml build}",
    ],
)
def test_what_only_builds_or_checks_delivers_nothing(step):
    found = only(steps(step))
    assert not found.delivers and found.to == ()


def test_an_environment_and_a_called_workflow_say_it_too():
    found = only(steps("{run: ./go}", more="environment: staging"))
    assert found.to == (Goal(host="", environment="staging"),)
    called = {
        ".github/workflows/ci.yml": PUSH + "jobs: {a: {uses: ./.github/workflows/go.yml}}",
        ".github/workflows/go.yml": "on: workflow_call\njobs:\n  a: {environment: production, "
        "steps: [{run: vercel --prod}]}",
    }
    ci, go = flows(called)
    assert ci.to == go.to == (Goal(host="vercel", environment="production"),)
    assert go.starts == ("workflow_call",)


def test_the_name_is_the_last_hint():
    empty = PUSH + "jobs: {a: {steps: [{run: ./x}]}}"
    assert only(empty, "deploy.yml").delivers
    assert not only(empty, "ci.yml").delivers and not only(empty, "deploy-check.yml").delivers


def test_what_it_asks_of_who_starts_it():
    text = """
on:
  workflow_dispatch:
    inputs:
      version: {description: Which, required: true}
      dry: {type: boolean, default: false}
      where: {type: choice, options: [staging, production], default: staging}
jobs: {}
"""
    found = only(text, "x.yml")
    assert found.by_hand
    assert [(each.name, each.kind, each.usual, each.is_needed) for each in found.inputs] == [
        ("version", "string", "", True),
        ("dry", "boolean", "false", False),
        ("where", "choice", "staging", False),
    ]
    assert found.inputs[2].choices == ("staging", "production")


def test_a_repository_without_workflows_has_none():
    assert read(None) == ()
    assert read({"entries": [{"name": "README.md", "object": {"text": "x"}}]}) == ()
    assert read({"entries": [{"name": "a.yml", "object": {"text": "on: push\njobs: {"}}]}) == ()
