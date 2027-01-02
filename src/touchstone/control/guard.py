"""The checks of a session, run by Claude Code before and after each of its tools.

Like `there.py` it lies on each machine as it is, so it needs nothing but the standard library
of Python 3.9. What a prompt asks may be forgotten; what is refused here is not done. It stops
slips, not somebody who wants to get around it: that is the work of a sandbox.

    python3 guard.py CHECKS    with what Claude Code says about the tool on standard input
"""

import fnmatch
import json
import os
import re
import shlex
import subprocess
import sys
import time
from pathlib import Path

WRITES = ("Edit", "Write", "MultiEdit", "NotebookEdit")
#: Seconds in which a commit counts as the one that was just made, and that a last check may take.
JUST, PATIENCE = 120, 1500
#: Forms that only keys have. A name such as API_KEY is none.
SECRETS = re.compile(
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----|\bgh[pousr]_[A-Za-z0-9]{36}|\bgithub_pat_\w{60,}"
    r"|\bsk-(?:ant|proj)-[\w-]{20,}|\bAKIA[0-9A-Z]{16}\b|\bxox[abprs]-[\w-]{20,}"
)


def refuse(why):
    # Two is how a hook says no, and this is what the model gets to read.
    sys.stderr.write(why + "\n")
    sys.exit(2)


def git(folder, *words):
    told = subprocess.run(
        ["git", "-C", str(folder), *words], capture_output=True, text=True, timeout=20
    )
    return told.stdout.strip() if told.returncode == 0 else ""


def steps(command):
    """The words of each command in a line, with the folder that `cd` left it in."""
    try:
        lexer = shlex.shlex(command.replace("\n", " ; "), posix=True, punctuation_chars=";&|()")
        lexer.whitespace_split = True
        words = list(lexer)
    except ValueError:
        # Quotes over several lines, mostly. The plain words still tell which program it is.
        words = re.findall(r"[;&|()]+|[^\s;&|()]+", command)
    one, folder = [], ""
    for word in [*words, ";"]:
        if not re.fullmatch(r"[;&|()]+", word):
            one.append(word)
            continue
        while one and re.fullmatch(r"\w+=.*", one[0]):
            one.pop(0)
        if one[:1] == ["cd"] and len(one) > 1:
            folder = os.path.join(folder, os.path.expanduser(one[1]))
        elif one:
            yield one, folder
        one = []


def of_git(words, folder):
    """What git is asked for, and where. Its own options come before that."""
    rest = words[1:]
    while rest and rest[0].startswith("-"):
        option = rest.pop(0)
        if option in ("-C", "-c", "--git-dir", "--work-tree") and rest:
            value = rest.pop(0)
            if option == "-C":
                folder = os.path.join(folder, os.path.expanduser(value))
    return (rest[0] if rest else ""), rest[1:], folder


def main_branch(folder):
    told = git(folder, "symbolic-ref", "--short", "refs/remotes/origin/HEAD")
    return told.partition("/")[2] or "main"


def before_command(command, cwd, checks):
    for words, moved in steps(command):
        program, folder = os.path.basename(words[0]), os.path.join(cwd, moved)
        if program == "git":
            verb, rest, folder = of_git(words, folder)
            if checks.get("main"):
                keep_main(verb, rest, folder)
            if checks.get("lost"):
                keep_work(verb, rest)
        elif program == "gh" and words[1:3] in (["pr", "create"], ["pr", "edit"]):
            form = checks.get("pull")
            title = option_of(words, "--title", "-t")
            if form and title and not fits(form, title):
                refuse("The pull request title must be like `{}`.".format(form["shown"]))
    if checks.get("secrets") and SECRETS.search(command):
        refuse("This command holds a secret. Name the variable or file it is in instead.")


def keep_main(verb, rest, folder):
    branch = main_branch(folder)
    if verb == "commit" and git(folder, "branch", "--show-current") in (branch, "main", "master"):
        refuse(f"Nothing is committed on `{branch}` here. Make a branch first.")
    if verb == "push":
        targets = [each.lstrip("+").rpartition(":")[2] for each in rest if each[0] != "-"][1:]
        here = git(folder, "branch", "--show-current")
        if {name.replace("refs/heads/", "") for name in targets or [here]} & {branch, "master"}:
            refuse(f"Nothing is pushed to `{branch}` directly. Push a branch and open a PR.")


def keep_work(verb, rest):
    flags = {each.partition("=")[0] for each in rest if each.startswith("-")}
    short = "".join(each[1:] for each in flags if not each.startswith("--"))
    if verb == "push" and ("--force" in flags or "f" in short or any(r[0] == "+" for r in rest)):
        refuse("A plain force push can drop the work of others. Use --force-with-lease.")
    if (
        (verb == "reset" and "--hard" in flags)
        or (verb == "clean" and ("f" in short or "--force" in flags))
        or (verb == "stash" and rest[:1] in (["drop"], ["clear"]))
        or (verb == "checkout" and rest[-1:] == ["."])
        or (verb == "restore" and rest[-1:] == ["."] and "--staged" not in flags)
    ):
        refuse("This throws changes away that are nowhere else. Commit them, or ask the owner.")


def option_of(words, *names):
    for name, value in zip(words, [*words[1:], ""]):
        if name in names:
            return value
        if name.partition("=")[0] in names:
            return name.partition("=")[2]
    return ""


def fits(form, title):
    plain = re.sub(r" \(#\d+\)$", "", title)
    return bool(re.fullmatch(form["pattern"], title)) and len(plain) <= form["longest"]


def after_command(command, cwd, checks):
    """A message can be written in many ways. What git then has is one line."""
    form = checks.get("commit")
    if not form:
        return
    for words, moved in steps(command):
        if os.path.basename(words[0]) != "git":
            continue
        verb, _, folder = of_git(words, os.path.join(cwd, moved))
        if verb != "commit":
            continue
        when, _, title = git(folder, "log", "-1", "--format=%ct %s").partition(" ")
        if when and time.time() - int(when) < JUST and not fits(form, title):
            refuse(
                f"The commit subject must be like `{form['shown']}`, at most {form['longest']}"
                f" characters. Amend it: {title}"
            )


def before_write(tool, given, cwd, checks):
    path = str(given.get("file_path") or given.get("notebook_path") or "")
    root = git(cwd, "rev-parse", "--show-toplevel") or cwd
    near = os.path.relpath(os.path.realpath(os.path.join(cwd, path)), os.path.realpath(root))
    for pattern in checks.get("closed") or ():
        if fnmatch.fnmatch(near, pattern) or near.startswith(pattern.rstrip("/*") + "/"):
            refuse(f"`{near}` is not changed here: the owner closed `{pattern}`.")
    if checks.get("secrets") and SECRETS.search(json.dumps(given)):
        refuse("This would write a secret into a file. Keep it where it is and refer to it.")


def at_the_end(said, checks, kept):
    """The last check, where something changed. A second failure is for the owner to see."""
    command = checks.get("before_end")
    if not command or said.get("stop_hook_active"):
        return
    cwd = said.get("cwd") or "."
    now = git(cwd, "rev-parse", "HEAD") + git(cwd, "status", "--porcelain")
    if kept.exists() and kept.read_text() == now:
        return
    told = subprocess.run(
        ["/bin/sh", "-c", command], cwd=cwd, capture_output=True, text=True, timeout=PATIENCE
    )
    if told.returncode:
        refuse(f"`{command}` fails. Mend it before you end:\n{(told.stdout + told.stderr)[-3000:]}")
    kept.write_text(now)


def main():
    path = Path(sys.argv[1])
    checks, said = json.loads(path.read_text()), json.load(sys.stdin)
    event, tool = said.get("hook_event_name"), said.get("tool_name")
    given, cwd = said.get("tool_input") or {}, said.get("cwd") or "."
    if event == "PreToolUse" and tool == "Bash":
        before_command(str(given.get("command") or ""), cwd, checks)
    elif event == "PreToolUse" and tool in WRITES:
        before_write(tool, given, cwd, checks)
    elif event == "PostToolUse" and tool == "Bash":
        after_command(str(given.get("command") or ""), cwd, checks)
    elif event == "Stop":
        at_the_end(said, checks, path.with_suffix(".passed"))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # A check that cannot be made is not a check that passed.
        refuse(f"The check itself failed ({type(error).__name__}). Tell the owner.")
