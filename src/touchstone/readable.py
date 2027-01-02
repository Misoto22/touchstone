"""Whether search engines and AI assistants may read a website, and find their way in it.

Asked as any visitor would, so it needs no account.
"""

import json
import re
import urllib.error
import urllib.request
import urllib.robotparser
from urllib.parse import urlsplit

from touchstone.records import Record

_PATIENCE, _MOST = 10, 2_000_000
#: The crawlers that bring a page into an answer, by who sends them. Those that only collect for
#: training are others, and keeping them out costs no visitor.
READERS = {
    "Google": "Googlebot",
    "Bing": "Bingbot",
    "ChatGPT": "OAI-SearchBot",
    "Claude": "Claude-SearchBot",
    "Perplexity": "PerplexityBot",
}


class Reader(Record):
    name: str
    agent: str
    may: bool


class Readable(Record):
    readers: tuple[Reader, ...] = ()
    has_sitemap: bool = False
    #: A page for language models, at `/llms.txt`.
    has_llms: bool = False
    #: The kinds of structured data on the first page, as schema.org calls them.
    structured: tuple[str, ...] = ()
    has_description: bool = False
    #: The first page asks not to be listed.
    is_hidden: bool = False


def look(host: str) -> Readable:
    root = f"https://{host}"
    page, _ = _fetch(root + "/")
    if page is None:
        raise RuntimeError("the first page did not answer")
    robots, _ = _fetch(root + "/robots.txt")
    llms, kind = _fetch(root + "/llms.txt")
    rules = urllib.robotparser.RobotFileParser()
    # Without the file everybody may read everything.
    rules.parse((robots or "").splitlines())
    named = rules.site_maps() or [root + "/sitemap.xml"]
    sitemap, _ = _fetch(named[0]) if urlsplit(named[0]).scheme == "https" else (None, "")
    return Readable(
        readers=tuple(
            Reader(name=name, agent=agent, may=rules.can_fetch(agent, root + "/"))
            for name, agent in READERS.items()
        ),
        has_sitemap="<urlset" in (sitemap or "") or "<sitemapindex" in (sitemap or ""),
        # Sites with one page answer everything with it.
        has_llms=bool(llms) and "html" not in kind and not llms.lstrip().startswith("<"),
        structured=_structured(page),
        has_description=bool(re.search(r"<meta[^>]+name=[\"']?description\b", page, re.I)),
        is_hidden=bool(
            re.search(r"<meta[^>]+name=[\"']?robots\b[^>]*noindex", page, re.I)
            or re.search(r"<meta[^>]+noindex[^>]*name=[\"']?robots\b", page, re.I)
        ),
    )


def _fetch(url: str) -> tuple[str | None, str]:
    """The text at an address and its type, or nothing where there is none."""
    asked = urllib.request.Request(url, headers={"User-Agent": "touchstone"})
    try:
        with urllib.request.urlopen(asked, timeout=_PATIENCE) as answer:
            kind = answer.headers.get("Content-Type", "")
            return answer.read(_MOST).decode("utf-8", "replace"), kind
    except urllib.error.HTTPError as error:
        if error.code >= 500:
            raise RuntimeError(f"{urlsplit(url).path} answered {error.code}") from None
        return None, ""


def _structured(page: str) -> tuple[str, ...]:
    found: dict[str, None] = {}
    marked = r"<script[^>]+application/ld\+json[^>]*>(.*?)</script>"
    for text in re.findall(marked, page, re.DOTALL | re.IGNORECASE):
        try:
            told = json.loads(text)
        except json.JSONDecodeError:
            continue
        several = told if isinstance(told, list) else [told]
        for each in several:
            inside = each.get("@graph", [each]) if isinstance(each, dict) else []
            for one in inside if isinstance(inside, list) else []:
                kind = one.get("@type") if isinstance(one, dict) else None
                for name in kind if isinstance(kind, list) else [kind]:
                    if isinstance(name, str):
                        found[name] = None
    return tuple(found)[:12]
