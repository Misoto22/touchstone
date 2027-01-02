# Hold the Port in Rust

The service needs about four seconds until it can answer, most of them for Python to load. After every restart an app saw a dead port for that long, and then asked again only after a pause.

**A small process in Rust holds the port, and Python answers behind it.** It is there within milliseconds, starts Python with a socket that only its owner may open, passes requests and open lines on as they are, and starts Python again when it fails.

**Until Python is there it tells what was last said.** Only lists and overviews are kept, never what was said in a session, in files that only the owner can read. Who already has an answer waits for the next one, and everything else waits until Python can answer.

**It knows who may ask, and nothing more.** It reads the same options as Python, so that nobody gets a kept answer whom Python would refuse. What an answer means, and every change, stays in Python: two owners of one rule would drift apart.

**It is not needed.** Where it was not built, `touchstone serve` holds the port itself as before. `front/scripts/install.sh` builds it, and the next `touchstone setup` puts it in front.
