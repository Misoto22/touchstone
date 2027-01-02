# The core of the Touchstone apps

What every app needs and none should do in its own way: the types of what `touchstone serve` says, what follows from them (what waits for the owner, how far a run is, who uses what), how to ask again only for what has changed, and what stays on the device for the next start. Words, pictures and the network stay with each app. Why it is so stands in [ADR 0041](../docs/adr/0041-one-core-in-rust-for-all-apps.md).

```bash
cargo test
cargo clippy --all-targets --all-features -- -D warnings
scripts/build-xcframework.sh        # for iOS, its simulator and macOS, into apps/ios/Generated
```

- `wire` has the types as the service writes them. Fields that it does not send are worked out once, when an answer is read.
- `derive` works them out.
- `core` keeps what it has of each feed: it says which request to send and takes the reply.
- `deed`, `question` and `line` are everything else that an app can ask.

The tests read the same made-up answers as the apps, in `apps/ios/Fixtures/fixtures.json`.
