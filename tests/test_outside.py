"""The App Store, Search Console and the websites, each answered for by something alike."""

import datetime as dt
import io
import json
import threading
import urllib.error
import urllib.request
from email.message import Message
from http.server import BaseHTTPRequestHandler, HTTPServer

import pytest

from touchstone import links, readable, search, storefront
from touchstone.kept import Kept
from touchstone.links import Link

READY = {"credentials": [{"name": "touchstone"}], "environmentCredentialsComplete": False}


@pytest.fixture(autouse=True)
def states(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "states"))


@pytest.fixture
def bin_(tmp_path, monkeypatch):
    place = tmp_path / "bin"
    place.mkdir()
    monkeypatch.setenv("PATH", f"{place}:/usr/bin:/bin")

    def put(name, text):
        (place / name).write_text(f"#!/bin/sh\n{text}\n")
        (place / name).chmod(0o755)

    return put


def test_an_answer_is_told_at_once_and_a_failure_keeps_the_last():
    said = iter([1, RuntimeError("no line")])

    def ask(key):
        one = next(said)
        if isinstance(one, Exception):
            raise one
        return one

    kept = Kept(ask, fresh=0)
    assert kept.of("a").value is None
    while kept._going:
        pass
    assert kept.of("a").value == 1
    kept.settle()
    last = kept._known["a"]
    assert (last.value, last.problem) == (1, "no line")


# The App Store


def _thing(kind, id_, related=None, **attributes):
    linked = {name: {"data": {"type": "x", "id": at}} for name, at in (related or {}).items()}
    return {"type": kind, "id": id_, "attributes": attributes, "relationships": linked}


def _version(id_, number, state, day, **more):
    return _thing(
        *("appStoreVersions", id_),
        **{"versionString": number, "platform": "IOS", "appVersionState": state},
        **{"createdDate": f"2026-12-{day}T10:00:00+11:00", "releaseType": "MANUAL"} | more,
    )


APPLE = {
    "apps list": {"data": [_thing("apps", "1", name="Lantern", bundleId="a.lantern")]},
    "versions list": {
        "data": [
            _version("v1", "1.0", "REPLACED_WITH_NEW_VERSION", "01"),
            _version("v2", "1.1", "READY_FOR_DISTRIBUTION", "10"),
            _version("v3", "1.2", "IN_REVIEW", "20"),
        ]
    },
    "review submissions-list": {
        "data": [
            _thing(
                *("reviewSubmissions", "r", {"appStoreVersionForReview": "v3"}),
                submittedDate="2026-12-21T09:00:00Z",
                state="IN_REVIEW",
            )
        ]
    },
    "builds list": {
        "data": [
            _thing(
                *("builds", "b"),
                {"preReleaseVersion": "p", "buildBetaDetail": "d", "betaAppReviewSubmission": "s"},
                version="42",
                uploadedDate="2026-12-20T09:00:00Z",
                expired=False,
                processingState="VALID",
            ),
            _thing("builds", "c", version="41", processingState="PROCESSING"),
        ],
        "included": [
            _thing("preReleaseVersions", "p", version="1.2", platform="IOS"),
            _thing(
                *("buildBetaDetails", "d"),
                internalBuildState="IN_BETA_TESTING",
                externalBuildState="WAITING_FOR_BETA_REVIEW",
            ),
            _thing("betaAppReviewSubmissions", "s", betaReviewState="WAITING_FOR_REVIEW"),
        ],
    },
    "testflight groups": {
        "data": [
            _thing("betaGroups", "g", name="Team", isInternalGroup=True),
            _thing(
                *("betaGroups", "h"),
                name="Everyone",
                isInternalGroup=False,
                publicLinkEnabled=True,
                publicLink="https://testflight.apple.com/join/x",
            ),
        ]
    },
}


def _apple(bin_, tmp_path, status=READY):
    for name, answer in APPLE.items():
        (tmp_path / name).write_text(json.dumps(answer))
    (tmp_path / "status").write_text(json.dumps(status))
    bin_(
        "asc",
        f'echo "$ASC_READ_ONLY $DO_NOT_TRACK $*" >> "{tmp_path}/log"\n'
        f'[ "$1" = auth ] && exec cat "{tmp_path}/status"\nexec cat "{tmp_path}/$1 $2"',
    )


def _told(ask, *names):
    """Asked until everything was heard."""
    for name in names:
        ask()
        while name._going:
            pass
    return ask()


def test_an_app_is_told_with_what_of_it_is_where(bin_, tmp_path):
    _apple(bin_, tmp_path)
    store = storefront.Storefront(is_on=True)
    parts = (store._access, store._apps, store._shipped)
    [app] = _told(lambda: store.told({}, ["lantern"]), *parts)["apps"]
    assert (app["project"], app["problem"]) == ("lantern", "")
    assert [each["version"] for each in app["live"]] == ["1.1"]
    [coming] = app["coming"]
    assert (coming["state"], coming["submitted"]) == ("IN_REVIEW", "2026-12-21T09:00:00Z")
    first, second = app["builds"]
    assert (first["number"], first["version"], first["internal"]) == (
        "42",
        "1.2",
        "IN_BETA_TESTING",
    )
    assert (first["external"], first["review"]) == ("WAITING_FOR_BETA_REVIEW", "WAITING_FOR_REVIEW")
    assert (second["processing"], second["internal"]) == ("PROCESSING", "")
    assert [(each["name"], each["is_internal"], bool(each["link"])) for each in app["groups"]] == [
        ("Team", True, False),
        ("Everyone", False, True),
    ]
    assert all(line.startswith("1 1 ") for line in (tmp_path / "log").read_text().splitlines())


def test_the_owner_says_what_an_app_belongs_to(bin_, tmp_path):
    _apple(bin_, tmp_path)
    store = storefront.Storefront(is_on=True)
    parts = (store._access, store._apps)
    assert _told(lambda: store.told({"a.lantern": "-"}, ["lantern"]), *parts)["apps"] == []
    assert store.told({"a.lantern": "shop"}, ["lantern"])["apps"][0]["project"] == "shop"


def test_nothing_is_asked_of_apple_without_leave_or_key(bin_, tmp_path):
    assert storefront.Storefront(is_on=False).told({}, [])["access"] == "off"
    assert storefront.access() == "absent"
    _apple(bin_, tmp_path, {"credentials": [], "environmentCredentialsComplete": False})
    assert storefront.access() == "signed_out"


def test_what_apple_refused_is_said(bin_):
    bin_("asc", "echo 'forbidden for this key' >&2; exit 3")
    with pytest.raises(RuntimeError, match="forbidden for this key"):
        storefront.apps()


# Search


@pytest.fixture
def console(monkeypatch, bin_, tmp_path):
    """Search Console, which knows one domain with a click a day, twice as many lately."""
    last = dt.datetime.now(dt.UTC).date() - dt.timedelta(days=3)
    seen = []

    def rows(wish):
        scale = 3 if wish.get("scope") else 1
        if wish["dimensions"] == ["date"]:
            for back in range(56, -1, -1):
                clicks = 2 if back < 28 else 1
                row = {"keys": [str(last - dt.timedelta(days=back))], "clicks": clicks}
                place = {} if wish.get("scope") else {"position": 4.0}
                yield row | {"impressions": 10 * clicks * scale, "ctr": 0.1} | place
        elif wish["endDate"] == str(last):
            yield {"keys": ["lamp"], "clicks": 9, "impressions": 90, "position": 2.0}

    class Answers(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/sites":
                entries = [
                    {"siteUrl": "sc-domain:lantern.app", "permissionLevel": "siteRestrictedUser"},
                    {"siteUrl": "https://no.example/", "permissionLevel": "siteUnverifiedUser"},
                ]
                self._say({"siteEntry": entries})
            else:
                contents = [{"type": "web", "submitted": "12"}]
                one = {"path": "https://lantern.app/sitemap.xml", "errors": "1", "warnings": "0"}
                self._say({"sitemap": [one | {"contents": contents}]})

        def do_POST(self):
            wish = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            seen.append((self.path, self.headers["Authorization"]))
            self._say({"rows": list(rows(wish))})

        def _say(self, told):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(json.dumps(told).encode())

        def log_message(self, *_):
            pass

    server = HTTPServer(("127.0.0.1", 0), Answers)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    monkeypatch.setattr(search, "_API", f"http://127.0.0.1:{server.server_port}/sites")
    account = tmp_path / "account.json"
    account.touch()
    bin_("gcloud", f'[ "$GOOGLE_APPLICATION_CREDENTIALS" = "{account}" ] && echo token')
    yield account, seen, last
    server.shutdown()


def test_two_periods_end_on_the_last_day_google_counted(console):
    account, seen, last = console
    google = search.Google(account)
    assert google.properties() == {"lantern.app": "sc-domain:lantern.app"}
    found = google.found("sc-domain:lantern.app")
    assert found.through == str(last)
    assert (found.results.now.clicks, found.results.before.clicks) == (56, 28)
    assert (len(found.results.days), found.results.now.position) == (28, 4.0)
    assert (found.answers.now.impressions, found.answers.now.position) == (1680, None)
    [lamp] = found.results.searches
    assert (lamp.name, lamp.now.clicks, lamp.before.clicks) == ("lamp", 9, 0)
    assert (found.sitemaps[0].errors, found.sitemaps[0].pages) == (1, 12)
    path, token = seen[0]
    assert path.startswith("/sites/sc-domain%3Alantern.app/") and token == "Bearer token"


def test_a_key_that_makes_no_token_is_not_printed(bin_, tmp_path):
    bin_("gcloud", "echo 'bad key: SECRET' >&2; exit 1")
    with pytest.raises(RuntimeError) as told:
        search.Google(tmp_path / "account.json").properties()
    assert "SECRET" not in str(told.value)


def test_a_website_is_found_by_its_homepage_or_its_property(console, monkeypatch):
    monkeypatch.setattr(readable, "_fetch", lambda url: ("<html></html>", "text/html"))
    sites = search.Sites(console[0])
    homepages = [("Lantern", "https://www.lantern.app/"), ("Tool", "https://github.com/me/tool")]
    parts = (sites._properties, sites._found, sites._readable)
    [one] = _told(lambda: sites.told({}, homepages), *parts)["sites"]
    assert (one["host"], one["project"]) == ("www.lantern.app", "Lantern")
    assert one["property"] == "sc-domain:lantern.app" and one["found"]["results"]["now"]["clicks"]
    assert sites.told({"www.lantern.app": "-"}, homepages)["sites"] == []
    assert [each["host"] for each in sites.told({}, [])["sites"]] == ["lantern.app"]


def test_without_an_account_the_websites_are_still_looked_at(monkeypatch, tmp_path):
    monkeypatch.setattr(readable, "_fetch", lambda url: ("<html></html>", "text/html"))
    sites = search.Sites(None)
    told = _told(lambda: sites.told({}, [("Shop", "https://shop.example")]), sites._readable)
    assert search.Sites(tmp_path / "not there").told({}, [])["access"] == "absent"
    assert told["access"] == "off" and told["sites"][0]["readable"] is not None


# What may be read


@pytest.fixture
def web(monkeypatch):
    def put(pages):
        def open_(asked, timeout):
            text = pages.get(asked.full_url)
            if text is None:
                raise urllib.error.HTTPError(asked.full_url, 404, "none", Message(), None)
            answer = io.BytesIO(text.encode())
            answer.headers = Message()
            answer.headers["Content-Type"] = "text/html" if "<html" in text else "text/plain"
            return answer

        monkeypatch.setattr(urllib.request, "urlopen", open_)

    return put


def test_who_may_read_a_website_and_what_it_says_of_itself(web):
    marked = json.dumps({"@graph": [{"@type": "Organization"}, {"@type": ["WebSite", "Thing"]}]})
    web(
        {
            "https://a.example/": '<html><meta name="description" content="x">'
            f'<script type="application/ld+json">{marked}</script></html>',
            "https://a.example/robots.txt": "User-agent: PerplexityBot\nDisallow: /\n\n"
            "User-agent: *\nDisallow: /private\n\nSitemap: https://a.example/map.xml",
            "https://a.example/map.xml": "<?xml?><urlset></urlset>",
            "https://a.example/llms.txt": "# A",
        }
    )
    found = readable.look("a.example")
    assert [each.name for each in found.readers if not each.may] == ["Perplexity"]
    assert found.has_sitemap and found.has_llms and found.has_description and not found.is_hidden
    assert found.structured == ("Organization", "WebSite", "Thing")


def test_a_page_that_answers_everything_is_no_file_for_models(web):
    page = '<html><meta name="robots" content="noindex"></html>'
    web({f"https://b.example/{each}": page for each in ("", "llms.txt", "sitemap.xml")})
    found = readable.look("b.example")
    assert found.is_hidden and not found.has_llms and not found.has_sitemap
    assert all(each.may for each in found.readers)


def test_a_link_is_kept_until_it_is_taken_back():
    links.link(Link(kind="site", id="a.example", project="Shop"))
    links.link(Link(kind="app", id="a.b", project="-"))
    assert (links.read().site, links.read().app) == ({"a.example": "Shop"}, {"a.b": "-"})
    links.link(Link(kind="site", id="a.example"))
    assert links.read().site == {}
