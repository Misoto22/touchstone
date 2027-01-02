# Touchstone for iOS and the Mac

All your projects in one place: what waits for you, how each comes along, what its agents and GitHub Actions do now, and which packages, checks and releases need care. Where a project allows it, you can set a task or start an agent. It reads `touchstone serve` every few seconds while it is open. Approving and declining stay at the terminal.

The last answer stays on the phone, for the widget and for when there is no connection, until you disconnect. Notifications are off until you turn them on in the settings of the app. The phone makes them itself: now and then iOS lets the app look for what is new, at a moment iOS picks. There is no push service.

It needs iOS 26 and Tailscale on the phone. How to start the service is in the [main README](../../README.md#watching-from-a-phone).

## Build

What the service says, what follows from it and what is kept of it is read by a [core in Rust](../../core), which every app of Touchstone shares. Build it first, with [Rust](https://rustup.rs) installed, and again whenever it changes: `ios`, `sim` and `mac` name the platforms, and without any all three are built.

```bash
brew install xcodegen
core/scripts/build-xcframework.sh
cd apps/ios
xcodegen generate
open Touchstone.xcodeproj
```

To run on a device, put your Apple team into `Config/Local.xcconfig`, which is not committed.

A Debug build takes these launch arguments:

| Argument | Shows |
| --- | --- |
| `-fixture` | Made-up projects from `Fixtures/fixtures.json`, with no service |
| `-server 127.0.0.1:8642` | The service on this Mac, started with `--local` |
| `-tab projects`, `-tab sessions`, `-tab agents`, `-tab ops`, `-tab machines` | That tab |
| `-project lantern`, `-project lantern -agent audit` | That project, or one of its agents |
| `-project lantern -part devops` | That part of its page: `overview`, `progress`, `agents`, `devops` or `live` |
| `-machine workshop -part now` | That machine |
| `-program codex -on mini` | The program of that provider on that machine |
| `-release example.lantern`, `-website lantern.example` | That app in the App Store, or that website |
| `-apps`, `-deployments`, `-releases`, `-websites`, `-runners`, `-conventions`, `-usage`, `-models` | That page |
| `-automations`, `-automation a2` | What begins by itself, with `-none` before there is any, or one of them |
| `-automate`, `-automate -start checks` | A new automation, or one from that starting point |
| `-task`, `-build` | A new task, or a new build |
| `-scenes linting,scanning` | Those pictures of work in motion, side by side |
| `-bottom`, `-measure`, `-grid` | The end of a page, how long it is, or the lines its parts should stand on |
| `-welcome` | The first screen |

## The Mac app

The target `TouchstoneMac` has the same pages, and settings for Touchstone on that Mac: it keeps the service and the agents running, shares it with your phone, and changes every setting. It asks `touchstone panel` for that, which checks each change and keeps the comments in your files.

| Folder | For |
| --- | --- |
| `Sources` | Both: what is shown, and how it is read |
| `Phone` | iOS: what it does in its own way, under the same names as in `Mac` |
| `Mac` | macOS: the look of the window and its pictures, the settings (`Mac/Panel`), the menu bar |

A Debug build also takes `-settings service`, or `phone`, `access`, `machines`, `projects` and `app`, for that part of the settings, and `-look.mode dark`.

## Test

The terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), compiled into the app. It brings a build plug-in that writes its version into a file. Xcode asks once whether to trust it; on the command line pass `-skipPackagePluginValidation`.

`xcodebuild test` runs the unit tests, and walks through the app on the made-up projects, with an accessibility audit of each page. To walk the whole way against a real service, which sets a task and takes it back, name one:

```bash
TEST_RUNNER_TOUCHSTONE_SERVER=localhost:8642 xcodebuild test -scheme Touchstone -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TouchstoneUITests/LiveTests
```

The Mac app has tests of its own, of how it talks to the program: `xcodebuild test -scheme TouchstoneMac -destination 'platform=macOS'`.

The widget reads what the app has kept through the app group `group.com.misoto22.touchstone`, which a signed build needs. In a build without signing it stays empty.

## Shared with other apps

The time axis, the progress bar, the colour roles and the way an address is read come from [AppleKit](https://github.com/Misoto22/apple-kit). To work on both, copy `project.yml` to `project.local.yml`, which is not committed, give the package a `path` in place of `url` and `minorVersion`, and run `xcodegen generate --spec project.local.yml`.

The typefaces are Figtree and, for Chinese titles, Noto Serif SC, both under the [SIL Open Font License](Resources/Fonts).
