from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import tomllib
import zipfile
from importlib.metadata import version
from pathlib import Path

import touchstone

ROOT = Path(__file__).resolve().parents[1]


def test_documented_pytest_entrypoint_collects_internal_helpers() -> None:
    result = subprocess.run(
        [
            str(Path(sys.executable).with_name("pytest")),
            "--collect-only",
            "-q",
            "tests/test_context.py",
        ],
        cwd=ROOT,
        capture_output=True,
        text=True,
    )

    assert result.returncode == 0, result.stdout + result.stderr


def test_distribution_metadata_declares_public_contract() -> None:
    metadata = tomllib.loads((ROOT / "pyproject.toml").read_text(encoding="utf-8"))
    project = metadata["project"]

    assert project["name"] == "touchstone-agent"
    assert project["license"] == "Apache-2.0"
    assert project["readme"] == "README.md"
    assert "dev" in project["optional-dependencies"]


def test_runtime_version_matches_installed_distribution_metadata() -> None:
    assert touchstone.__version__ == version("touchstone-agent")


def test_release_uses_pypi_trusted_publishing_only() -> None:
    workflow = (ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")

    assert "release:" in workflow and "published" in workflow
    assert "id-token: write" in workflow
    assert "environment:" in workflow and "name: pypi" in workflow
    assert "password:" not in workflow and "PYPI_API_TOKEN" not in workflow


def test_the_release_bot_bumps_this_project_s_own_uv_lock_entry() -> None:
    """A release that moves `pyproject.toml` and leaves `uv.lock` behind breaks
    `uv sync --locked` for everyone on the next commit, so the release
    configuration bumps the lock's own entry too.

    release-please reads that entry through a TOML parser that wraps every
    scalar as `{start, end, value}`, so the selector has to compare
    `@.name.value` — a plain `@.name` filter matches nothing and the bot leaves
    the lock behind silently. This test pins the selector to the distribution
    this repository actually publishes, and the lock entry to the version
    `pyproject.toml` declares.
    """

    config = json.loads((ROOT / "release-please-config.json").read_text(encoding="utf-8"))
    entry = next(item for item in config["extra-files"] if item.get("path") == "uv.lock")
    match = re.fullmatch(
        r'\$\.package\[\?\(@\.name\.value=="([^"]+)"\)\]\.version', entry["jsonpath"]
    )
    assert match, f"the uv.lock extra file must select one package by name: {entry['jsonpath']}"
    lock = tomllib.loads((ROOT / "uv.lock").read_text(encoding="utf-8"))
    project = tomllib.loads((ROOT / "pyproject.toml").read_text(encoding="utf-8"))["project"]
    selected = [package for package in lock["package"] if package["name"] == match.group(1)]

    assert entry["type"] == "toml"
    assert match.group(1) == project["name"]
    assert len(selected) == 1
    assert selected[0]["version"] == project["version"]


def test_built_wheel_runs_without_the_source_checkout(tmp_path: Path) -> None:
    dist = tmp_path / "dist"
    subprocess.run(
        [sys.executable, "-m", "build", "--wheel", "--outdir", str(dist)],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
    )
    wheel = next(dist.glob("touchstone_agent-*.whl"))
    environment = tmp_path / "venv"
    subprocess.run([sys.executable, "-m", "venv", str(environment)], check=True)
    python = environment / "bin" / "python"
    subprocess.run(
        [str(python), "-m", "pip", "install", "--quiet", str(wheel)],
        check=True,
        capture_output=True,
        text=True,
    )

    clean_env = os.environ.copy()
    clean_env.pop("PYTHONPATH", None)
    result = subprocess.run(
        [str(environment / "bin" / "touchstone"), "graph"],
        cwd=tmp_path,
        env=clean_env,
        check=True,
        capture_output=True,
        text=True,
    )

    assert "audit" in result.stdout
    with zipfile.ZipFile(wheel) as archive:
        names = archive.namelist()
    assert "touchstone/resources/briefs/code-audit.md" in names
    assert "touchstone/resources/evaluation/project.toml" in names
    assert "touchstone/resources/evaluation/review/removes-cli-option.toml" in names
    assert any(name.endswith(".dist-info/licenses/LICENSE") for name in names)
