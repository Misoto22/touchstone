# One Core in Rust for All Apps

The phone had some three thousand lines that read what the service says and worked out what it means: what waits for its owner, which workflow fails, how far a run is. A Mac app is next, and other systems may follow. Written again for each, they would soon not agree with each other.

**`core` is one Rust library for all of them.** It reads answers, works out what follows, asks again only for what has changed, puts parts together and keeps the last answers on the device. Apps never read the service's JSON themselves.

**It sends nothing.** It says which request to make and takes the reply, so that each app uses the network of its system, with its proxies, its energy saving and its way to give up, and so that the core can be tested without one.

**Words, symbols and colours stay in the apps.** They are translated there, and each system has its own.

**Everything that is worked out is worked out when an answer is read**, and handed over as plain fields. Pages then only show it, and nothing crosses between the languages while they scroll.

**UniFFI writes the bindings**, for Swift now and for Kotlin and others later. Hand-written ones would be faster to call and would have to be kept right by hand; an answer is read and handed over in some six milliseconds, where Swift alone took more than nine.

**The library and its bindings are built, not committed.** `core/scripts/build-xcframework.sh` makes them, and without it the Xcode project does not build.
