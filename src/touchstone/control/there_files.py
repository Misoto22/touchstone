"""Runs on each machine after `there.py`, as a part of it: reads and writes the files of a folder.

The folder comes from the service, which knows it from the list of sessions or of checkouts. The
path comes from whoever asks, so it is followed to its end before anything is opened.
"""

import base64
import contextlib
import hashlib
import os
import stat
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from touchstone.control.there import (
    DEEDS,
    HOME,
    SECRET,
    Refused,
    began_at,
    plain_git,
    within_home,
)

#: Names that are told at most, and files that are told where several fit.
NAMES, PLACES = 60_000, 20
#: Seconds to look through a folder that is in no repository.
WALK = 5
#: Folders that only programs look into.
DULL = {"node_modules", "__pycache__", "venv", "target", "build", "dist"}
#: Bytes that go out at once, of a file that can be written, and at the start of one by which text
#: is told from anything else.
PART, WRITTEN, START = 2_000_000, 4_000_000, 8_000


def whole(folder):
    """The folder that all of it is in, and whether that is a repository."""
    place = within_home(folder)
    if not place.is_dir():
        raise Refused("this folder is not there")
    top = plain_git(place, "rev-parse", "--show-toplevel", ok=(0, 128)).strip()
    # Somebody may have their home folder in a repository, which is more than was asked for.
    if top and HOME.resolve() in Path(top).resolve().parents:
        return Path(top).resolve(), True
    return place, False


def listed_by_git(top, *more):
    return [each for each in plain_git(top, "ls-files", "-z", *more).split("\0") if each]


def different(top):
    """What is no longer as it was where the branch began, by name."""
    if not plain_git(top, "rev-parse", "--verify", "--quiet", "HEAD", ok=(0, 1)).strip():
        return "", {}
    branch = plain_git(top, "symbolic-ref", "--quiet", "--short", "HEAD", ok=(0, 1)).strip()
    _, left = began_at(top, branch)
    form = ("diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--name-status", "-z")
    parts = plain_git(top, *form, left or "HEAD", "--").split("\0")
    kinds = {"A": "new", "D": "gone"}
    return branch, {name: kinds.get(kind, "changed") for kind, name in zip(parts[::2], parts[1::2])}


def walked(top):
    """The files of a folder that no repository keeps a list of."""
    found, until = [], time.monotonic() + WALK
    for at, folders, files in os.walk(top):
        folders[:] = sorted(
            each for each in folders if each not in DULL and not each.startswith(".")
        )
        inner = os.path.relpath(at, top)
        found += [each if inner == "." else inner + "/" + each for each in sorted(files)]
        if len(found) > NAMES or time.monotonic() > until:
            return found, True
    return found, False


def names(folder, **_):
    """Every file by its name, and which of them are different."""
    top, is_git = whole(folder)
    if not is_git:
        found, is_cut = walked(top)
        return {"root": str(top), "branch": "", "names": found[:NAMES], "changed": {},
                "is_cut": is_cut}  # fmt: skip
    with ThreadPoolExecutor(3) as pool:
        known = pool.submit(listed_by_git, top, "--cached")
        fresh = pool.submit(listed_by_git, top, "--others", "--exclude-standard")
        branch, changed = different(top)
        # A repository in it ends with a slash, and has its own files.
        new = [each for each in fresh.result() if not each.endswith("/")]
        changed.update(dict.fromkeys(new, "new"))
        # One that is in conflict is listed once for each side.
        found = list(dict.fromkeys(known.result() + new))
    found = [each for each in found if changed.get(each) != "gone"]
    return {
        "root": str(top),
        "branch": branch,
        "names": found[:NAMES],
        "changed": changed,
        "is_cut": len(found) > NAMES,
    }


def is_hidden(path):
    """It is what Git keeps for itself, where a hook would be run and a login may be written."""
    return any(part.casefold() == ".git" for part in Path(path).parts)


def inside(top, place):
    """Where it really is. Nil: nowhere. What leads out of the folder is refused."""
    try:
        real = place.resolve()
    except (OSError, RuntimeError, ValueError):
        return None
    if top not in real.parents:
        raise Refused("this file is not in the folder of this work")
    if is_hidden(real.relative_to(top)):
        raise Refused("what Git keeps for itself is not shown")
    return real if real.exists() else None


def found_at(folder, path):
    """The folder of all, and the file that is meant: by its whole name, or as somebody at work
    there would write it. Several places: only the end of its name is known."""
    top, is_git = whole(folder)
    if not path or "\0" in path:
        raise Refused("there is no such file")
    given = Path(path)
    if path.startswith("~/"):
        given = HOME / path[2:]
    tries = [given] if given.is_absolute() else [top / given, within_home(folder) / given]
    for each in dict.fromkeys(tries):
        try:
            real = inside(top, each)
        except Refused:
            if each is tries[-1]:
                raise
            continue
        if real:
            return top, real, []
    end = path.removeprefix("./")
    if is_git and end and not given.is_absolute():
        every = listed_by_git(top, "--cached", "--others", "--exclude-standard")
        ends = [each for each in dict.fromkeys(every) if each.endswith("/" + end)]
        ends = [each for each in ends if (top / each).is_file()]
        if len(ends) == 1:
            return top, inside(top, top / ends[0]), []
        if ends:
            return top, None, sorted(ends, key=lambda each: (each.count("/"), each))[:PLACES]
    raise Refused("there is no such file")


def opened(real):
    """Never through a link that was laid there meanwhile, and nothing that waits for a writer."""
    handle = os.open(real, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    about = os.fstat(handle)
    if not stat.S_ISREG(about.st_mode):
        os.close(handle)
        raise Refused("this is a folder" if stat.S_ISDIR(about.st_mode) else "this is no file")
    return os.fdopen(handle, "rb"), about


def tag_of(about, data=None):
    """Which version it is: by what is in it, and for a large one by when it was written."""
    if data is not None:
        return hashlib.sha256(data).hexdigest()[:32]
    return f"{about.st_size:x}-{about.st_mtime_ns:x}-{about.st_ino:x}"


def is_secret(asked, name):
    return bool(SECRET.search(asked) or SECRET.search(name))


def file(folder, path, start=0, have="", is_meant=False, **_):
    """What a file is, and a part of it. One that often holds a secret is only named until its owner
    says that they mean it."""
    top, real, places = found_at(folder, path)
    if real is None:
        return {"places": places}
    handle, about = opened(real)
    with handle:
        name = str(real.relative_to(top))
        told = {"path": name, "place": str(real), "size": about.st_size, "changed": about.st_mtime}
        if is_secret(path, name) and not is_meant:
            return dict(told, is_held=True, tag="", form="other", is_writable=False, data="")
        if about.st_size <= WRITTEN:
            data = handle.read(WRITTEN + 1)
            tag, head = tag_of(about, data), data[:START]
            part = data[start : start + PART]
        else:
            tag, head = tag_of(about), handle.read(START)
            handle.seek(start)
            part = handle.read(PART)
    if have and have == tag:
        return {"is_known": True, "tag": tag}
    can_write = os.access(real, os.W_OK) and os.access(real.parent, os.W_OK)
    return dict(
        told,
        tag=tag,
        form="other" if b"\0" in head else "text",
        is_held=False,
        is_writable=can_write and about.st_size <= WRITTEN,
        data=base64.b64encode(part).decode(),
    )


def write(folder, path, tag, data, is_meant=False, **_):
    """Puts other text in the place of the one that was read, if that is still what is there."""
    top, real, _places = found_at(folder, path)
    if real is None:
        raise Refused("there is no such file")
    name = str(real.relative_to(top))
    if is_secret(path, name) and not is_meant:
        raise Refused("this file often holds a secret, and is only changed by who means it")
    new = base64.b64decode(data)
    if len(new) > WRITTEN:
        raise Refused("this is too long to be written from here")
    handle, about = opened(real)
    with handle:
        old = handle.read(WRITTEN + 1)
    if len(old) > WRITTEN or b"\0" in old[:START] or b"\0" in new[:START]:
        raise Refused("only text is written from here")
    if tag_of(about, old) != tag:
        return {"is_changed": True, "tag": tag_of(about, old)}
    if old == new:
        return {"is_changed": False, "tag": tag}
    made, beside = tempfile.mkstemp(prefix=".touchstone-", dir=str(real.parent))
    try:
        with os.fdopen(made, "wb") as out:
            out.write(new)
            out.flush()
            os.fchmod(out.fileno(), stat.S_IMODE(about.st_mode))
            os.fsync(out.fileno())
        now = os.lstat(real)
        if (now.st_ino, now.st_mtime_ns, now.st_size) != (
            about.st_ino,
            about.st_mtime_ns,
            about.st_size,
        ):
            # Somebody was quicker by a moment.
            os.unlink(beside)
            return {"is_changed": True, "tag": ""}
        os.replace(beside, real)
    except BaseException:
        with contextlib.suppress(OSError):
            os.unlink(beside)
        raise
    return {"is_changed": False, "tag": tag_of(about, new)}


def answered(deed):
    """What the system says against it is for a person too."""

    def done(**given):
        try:
            return deed(**given)
        except PermissionError:
            raise Refused("this machine does not let Touchstone do that") from None
        except FileNotFoundError:
            raise Refused("there is no such file") from None
        except OSError as error:
            raise Refused(error.strerror or "it did not work") from None
        except subprocess.TimeoutExpired:
            raise Refused("git takes too long here") from None

    return done


DEEDS.update(names=answered(names), file=answered(file), write=answered(write))
