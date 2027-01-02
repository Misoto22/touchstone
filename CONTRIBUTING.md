# Contributing to Touchstone

## Setup

You need Python 3.15, Git, [uv](https://docs.astral.sh/uv/), and Docker for the sandbox tests.

```bash
git clone https://github.com/Misoto22/touchstone.git
cd touchstone
uv sync --extra dev --extra otlp
```

## Workflow

1. Create a branch named `<type>(<scope>)/<topic>`.
2. Add a failing test at the boundary where the behaviour shows. Most tests run whole runs with real Git and real test commands; only the model and GitHub are replaced.
3. Make the smallest change that passes.
4. Update the README, `CONTEXT.md` or a decision record when what they say changes.

Everything in the repository is written in English. Do not add real repositories, credentials, accounts or personal paths as defaults or test data.

After changing a brief, a tool or a default model, run `touchstone eval` before and after, and put the comparison in the pull request. A failure seen in real use becomes a case in `src/touchstone/evaluation/cases/`.

## Checks

The same as in CI:

```bash
uv run pytest -q -n auto
uv run ruff check .
uv run ruff format --check src tests
uv build && uv run twine check dist/*
```

The sandbox tests need a local image with a shell, and are skipped without one:

```bash
TOUCHSTONE_TEST_IMAGE=python:3.15-slim uv run pytest -q tests/test_sandbox.py
```

No test calls a model.

## Releases

Merging the release pull request of `misoto22-release-bot` bumps the version, writes the changelog, tags, and publishes to PyPI. Do not do any of these by hand.

## Pull requests

Say what behaviour changes, which test failed before, what it means for safety, and which commands you ran with what result. Never weaken a test, a protection or a required check to make a change pass.

By contributing, you agree that your contribution is licensed under the [Apache License 2.0](LICENSE).
