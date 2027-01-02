"""What a tree lets its occupant do, and what is taken from it afterwards."""

from conftest import CODE, FIXED, git, write

from touchstone.workspace import Workspace


def test_a_tree_has_no_remote(repository):
    workspace = Workspace(repository, "main", repository.parent / "trees")
    with workspace.tree(workspace.fetch()) as tree:
        assert git(tree, "remote") == ""


def test_what_an_author_plants_in_its_own_git_directory_does_not_run(repository, tmp_path):
    workspace = Workspace(repository, "main", repository.parent / "trees")
    base = workspace.fetch()
    trace = tmp_path / "ran"
    with workspace.tree(base) as tree:
        write(tree, {"code_under_test.py": FIXED, ".gitattributes": "*.py filter=evil\n"})
        git(tree, "config", "filter.evil.clean", f"touch {trace}; cat")
        git(tree, "config", "core.fsmonitor", f"touch {trace}")
        trace.unlink(missing_ok=True)
        candidate = workspace.capture(tree, base)
    assert candidate is not None
    assert candidate.paths == (".gitattributes", "code_under_test.py")
    assert not trace.exists()


def test_commits_an_author_makes_are_still_part_of_the_change(repository):
    workspace = Workspace(repository, "main", repository.parent / "trees")
    base = workspace.fetch()
    with workspace.tree(base) as tree:
        write(tree, {"code_under_test.py": FIXED})
        git(tree, "commit", "--quiet", "--all", "--message=x")
        candidate = workspace.capture(tree, base)
    assert candidate is not None
    assert candidate.paths == ("code_under_test.py",)


def test_a_patch_can_be_limited_to_tests_however_deep(repository):
    workspace = Workspace(repository, "main", repository.parent / "trees")
    base = workspace.fetch()
    with workspace.tree(base) as tree:
        write(tree, {"code_under_test.py": FIXED, "tests/a/b/test_x.py": "x = 1\n", "b.bin": "\0"})
        candidate = workspace.capture(tree, base)
    for root in ("tests", "tests/"):
        with workspace.tree(base, candidate.patch, only=(root,)) as tree:
            assert (tree / "tests/a/b/test_x.py").exists()
            assert (tree / "code_under_test.py").read_text() == CODE
            assert not (tree / "b.bin").exists()
