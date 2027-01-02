"""What GitHub says about how a repository comes along."""

import datetime as dt

import pytest

from touchstone.actions import Actions
from touchstone.development import WEEKS, Development, asked, notes, read, update

#: A Friday.
NOW = dt.datetime(2027, 1, 1, 15, 30, tzinfo=dt.timezone(dt.timedelta(hours=8)))


def answer(**changes):
    none = {"nodes": []}
    found = {
        "description": None,
        "homepageUrl": None,
        "isPrivate": True,
        "hasVulnerabilityAlertsEnabled": True,
        "primaryLanguage": None,
        "latestRelease": None,
        "releases": none,
        "defaultBranchRef": None,
        "open": none,
        "over": none,
        "openIssues": {"totalCount": 1, "nodes": []},
        "closedIssues": {"totalCount": 3},
        "milestones": none,
        "vulnerabilityAlerts": none,
    }
    return found | changes


def pull(title, branch, state="SUCCESS", author="somebody"):
    rollup = {"state": state} if state else None
    return {
        "number": 7,
        "title": title,
        "url": "https://github.com/x/y/pull/7",
        "isDraft": False,
        "updatedAt": "2027-01-01T00:00:00Z",
        "headRefName": branch,
        "isCrossRepository": False,
        "author": {"login": author} if author else None,
        "commits": {"nodes": [{"commit": {"statusCheckRollup": rollup}}]},
    }


def test_a_repository_with_nothing_in_it_can_be_read():
    nothing = Development(private=True, guarded=True, open_issues=1, closed_issues=3)
    assert read("x/y", answer(), NOW) == nothing


def test_what_github_hides_is_left_out():
    found = read("x/y", answer(vulnerabilityAlerts=None), NOW)
    assert found.alerts == () and found.guarded is None


def published(version, at, **changes):
    found = {"tagName": version, "publishedAt": at, "url": "https://x.y", "description": None}
    return found | {"isDraft": False, "isPrerelease": False} | changes


def test_commits_are_counted_week_by_week():
    # GitHub counts all commits since a day: 5 this week, 7 more in the one before, then none.
    counts = {f"w{week}": {"totalCount": 5 if week == 0 else 12} for week in range(WEEKS)}
    head = {"message": "Fix it (#3)\n\nAt length", "committedDate": "2027-01-01", "url": "u"}
    branch = {"target": {"history": {"nodes": [head]}} | counts}
    found = read("x/y", answer(defaultBranchRef=branch), NOW)
    assert [each.commits for each in found.weeks] == [0] * (WEEKS - 2) + [7, 5]
    # Monday at midnight where the service runs.
    assert found.weeks[-1].start == "2026-12-27T16:00:00+00:00" == asked("x/y", NOW)["w0"]
    assert found.commits[0].title == "Fix it (#3)"


def test_a_changelog_is_told_in_plain_words():
    text = """## [0.9.0](https://x/compare) (2027-01-01)

### Features

* **jobs:** hide `jobs` you [cannot](https://x) take ([#4](https://x/4)) ([51035c8](https://x/c))
* Keep the time by @someone in https://github.com/x/y/pull/5
- Keep the time

### Bug Fixes

* close the file ([#6](https://x/6)), closes [#2](https://x/2)
"""
    assert notes(text) == ("hide jobs you cannot take", "Keep the time", "close the file")
    assert notes("Nothing in points.") == ()


def test_everything_is_told():
    release = published("v1.2.0", "2027-01-01") | {"tag": {"compare": {"aheadBy": 4}}}
    hole = {"severity": "HIGH", "package": {"name": "left-pad"}, "firstPatchedVersion": None}
    stone = {"title": "1.3", "dueOn": None, "url": "https://x.y", "progressPercentage": 40.0}
    found = read(
        "x/y",
        answer(
            description="Keeps time",
            primaryLanguage={"name": "Python"},
            latestRelease=release,
            releases={
                "nodes": [
                    published("v1.3.0", None, isDraft=True),
                    published("v1.3.0-rc", "2026-12-31", isPrerelease=True),
                    published("v1.2.0", "2027-01-01"),
                    published("v1.1.0", "2026-12-01"),
                ]
            },
            open={
                "nodes": [
                    pull(
                        "build(deps): bump a from 1.0 to 2.0",
                        "dependabot/npm_and_yarn/a",
                        "FAILURE",
                    ),
                    pull("Bump a from 1 to 2", "feature", None, None),
                ]
            },
            milestones={"nodes": [stone]},
            vulnerabilityAlerts={"nodes": [{"number": 3, "securityVulnerability": hole}]},
        ),
        NOW,
    )
    assert (found.about, found.language, found.homepage) == ("Keeps time", "Python", "")
    assert [(each.version, each.since) for each in found.releases] == [
        ("v1.2.0", 4),
        ("v1.1.0", None),
    ]
    first, second = found.open
    assert (first.checks, first.update.package, first.update.new) == ("failed", "a", "2.0")
    assert first.update.ecosystem == "npm"
    assert (second.checks, second.update, second.author) == ("none", None, "")
    assert found.milestones[0].done == 0.4
    assert found.alerts[0].severity == "high" and found.alerts[0].fixed == ""
    assert found.alerts[0].url == "https://github.com/x/y/security/dependabot/3"


@pytest.mark.parametrize(
    ("title", "package", "old", "new", "count"),
    [
        (
            "build(deps): bump @types/node from 25.9.5 to 26.6.6",
            "@types/node",
            "25.9.5",
            "26.6.6",
            1,
        ),
        ("bump a/b from `c29f306` to `63e9cea`", "a/b", "c29f306", "63e9cea", 1),
        ("bump the npm-minor group across 1 directory with 41 updates", "npm-minor", "", "", 41),
        ("Update dependency vite from v7 to v8", "vite", "v7", "v8", 1),
        ("Something else", "Something else", "", "", 1),
    ],
)
def test_an_update_is_read_from_its_title(title, package, old, new, count):
    found = update(title)
    assert (found.package, found.old, found.new, found.count) == (package, old, new, count)


def settled(actions):
    """Nobody is kept waiting for GitHub, so what it says is there only afterwards."""
    asked = actions.development(("x/y",))["x/y"].asking
    if asked:
        asked.result(5)
    return actions.development(("x/y",))["x/y"].value


def test_an_answer_is_kept_for_a_while():
    variables = []

    def query(text, given):
        variables.append(given)
        return {"repository": answer()}

    actions = Actions(query=query)
    assert settled(actions).closed_issues == 3
    actions.development(("x/y",))
    assert [(each["owner"], each["name"]) for each in variables] == [("x", "y")]


def test_all_alerts_are_read_and_not_only_the_first_hundred():
    def page(number, more):
        vulnerability = {
            "severity": "HIGH",
            "package": {"name": f"p{number}"},
            "firstPatchedVersion": None,
        }
        return {
            "pageInfo": {"hasNextPage": more, "endCursor": f"after {number}"},
            "nodes": [{"number": number, "securityVulnerability": vulnerability}],
        }

    def query(text, given):
        if "after" not in given:
            return {"repository": answer(vulnerabilityAlerts=page(1, True))}
        number = int(given["after"].split()[1]) + 1
        return {"repository": {"vulnerabilityAlerts": page(number, number < 3)}}

    found = settled(Actions(query=query))
    assert [each.package for each in found.alerts] == ["p1", "p2", "p3"]
