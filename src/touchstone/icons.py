"""Which picture in a repository is the icon of what it makes."""

import re
from collections.abc import Iterable

PNG = b"\x89PNG\r\n\x1a\n"
#: Bytes. A larger one is artwork and no icon.
_MOST = 2_000_000
#: Variants for one place or look, and pictures that only the tests or others use.
_NOT = re.compile(
    r"(^|[-_/@. ])(old|dark|tinted|mask|maskable|mono|white|black|mac|watch"
    r"|16|32|48|16x16|32x32|48x48|node_modules|vendor|tests?|fixtures?)(?=$|[-_/@. ])"
)
#: The best first. Each is for the whole path in lower case.
_KINDS = tuple(
    re.compile(each)
    for each in (
        r"\.appiconset/[^/]+\.png$",
        r"(^|/)apple-(touch-)?icon[^/]*\.png$",
        r"(^|[-/])app-?icon[^/]*\.png$",
        r"(^|/)icon-(180|192|256|512)[^/]*\.png$",
        r"(^|/)icon\.png$",
        r"(^|/)logo\.png$",
    )
)


def best(files: Iterable[tuple[str, int]]) -> str | None:
    """`files` are paths with their sizes. Only PNG: a phone shows no SVG."""
    found = []
    for path, size in files:
        name = path.lower()
        if size > _MOST or _NOT.search(name.removesuffix(".png")):
            continue
        kind = next((at for at, each in enumerate(_KINDS) if each.search(name)), None)
        if kind is not None:
            # Among several looks to choose from, the one that is on at first.
            found.append((kind, "default" not in name, path.count("/"), len(path), path))
    return min(found)[-1] if found else None
