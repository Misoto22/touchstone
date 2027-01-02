"""What a session can and cannot do with its tools."""

import pytest
from conftest import CODE, FINDING, write

from touchstone.records import Finding
from touchstone.toolbox import Desk, Toolbox, ToolError


@pytest.fixture
def desk(tmp_path, repository, config):
    return Desk(
        run="r",
        role="author",
        tree=repository,
        project=config.project,
        sandbox=config.sandbox,
        memory=config.memory,
        permissions=config.permissions,
        journal=tmp_path / "journal.sqlite",
        calls=50,
    )


@pytest.fixture
def box(desk):
    return Toolbox(desk)


def test_reading(box):
    assert box.call("list_files", pattern="tests/*").splitlines() == [
        "tests/__init__.py",
        "tests/test_other.py",
    ]
    assert box.call("search", pattern=r"len\(") == "code_under_test.py:2: return items[len(items)]"
    assert box.call("search", pattern="len", path="tests") == "no match"
    assert box.call("read_file", path="code_under_test.py", first_line=2).startswith(
        "2\t    return"
    )


@pytest.mark.parametrize(
    "path",
    [
        "../outside",
        "/etc/hosts",
        ".git/config",
        "link/secret",
        ".env",
        ".ENV",
        ".Git/config",
        "sub/../../outside",
    ],
)
@pytest.mark.parametrize("tool", ["read_file", "write_file", "edit_file"])
def test_nothing_outside_the_tree_or_secret_is_touched(box, repository, tmp_path, tool, path):
    write(tmp_path, {"outside": "private", "elsewhere/secret": "private"})
    write(repository, {".env": "TOKEN=private"})
    (repository / "link").symlink_to(tmp_path / "elsewhere")
    more = {
        "read_file": {},
        "write_file": {"content": "x"},
        "edit_file": {"old_text": "private", "new_text": "x"},
    }[tool]
    with pytest.raises(ToolError):
        box.call(tool, path=path, **more)
    assert (tmp_path / "outside").read_text() == "private"
    assert (tmp_path / "elsewhere/secret").read_text() == "private"


def test_searching_does_not_show_secrets_or_follow_links(box, repository, tmp_path):
    write(tmp_path, {"outside": "private"})
    write(repository, {".env": "private", "deploy.pem": "private"})
    (repository / "link").symlink_to(tmp_path / "outside")
    assert box.call("search", pattern="private") == "no match"


def test_an_edit_has_to_name_one_place(box, repository):
    with pytest.raises(ToolError, match="occurs 2 times"):
        box.call("edit_file", path="code_under_test.py", old_text="items)", new_text="x")
    box.call("edit_file", path="code_under_test.py", old_text="[len(items)]", new_text="[-1]")
    assert (repository / "code_under_test.py").read_text() == CODE.replace("[len(items)]", "[-1]")
    with pytest.raises(ToolError, match="exists"):
        box.call("write_file", path="code_under_test.py", content="")


def test_an_edit_keeps_line_endings(box, repository):
    (repository / "dos.txt").write_bytes(b"one\r\ntwo\r\n")
    box.call("edit_file", path="dos.txt", old_text="two", new_text="three")
    assert (repository / "dos.txt").read_bytes() == b"one\r\nthree\r\n"


def test_tests_run_and_only_test_files_can_be_named(box):
    assert box.call("run_tests").startswith("exit code 0")
    with pytest.raises(ToolError, match="not a test file"):
        box.call("run_tests", paths=["code_under_test.py"])
    with pytest.raises(ToolError, match="not a test file"):
        box.call("run_tests", paths=["--help"])


def test_a_report_about_a_missing_test_is_refused(box):
    with pytest.raises(ToolError, match="not a test file"):
        box.call("report_fix", finding=Finding.model_validate(FINDING))
    assert box.report is None


def test_a_role_has_only_its_own_tools(desk):
    reviewer = Toolbox(desk.model_copy(update={"role": "reviewer"}))
    for tool in ("edit_file", "write_file", "run_tests", "report_fix", "call", "_hand_in"):
        with pytest.raises(ToolError, match="no tool"):
            reviewer.call(tool)


def test_a_spent_budget_still_lets_the_session_report(desk):
    log = []
    box = Toolbox(desk.model_copy(update={"calls": 1}), log.append)
    box.call("list_files")
    with pytest.raises(ToolError, match="budget"):
        box.call("list_files")
    box.call("report_nothing", summary="Looked around.")
    assert box.report.tool == "report_nothing"
    assert [(call.tool, call.ok) for call in log] == [
        ("list_files", True),
        ("report_nothing", True),
    ]
