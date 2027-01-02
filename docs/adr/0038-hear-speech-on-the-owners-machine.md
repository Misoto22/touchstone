# Hear Speech on the Owner's Machine

The owner wants to speak to a session and see the words appear while speaking, with Chinese and English in one sentence.

**A local model does it, not the phone and not a service.** The recognition of iOS works in one language at a time. A cloud service would need a key, cost money and receive everything that is said. An open speech model on the machine that already runs the service handles both languages at once and answers in well under a second on a recent Mac.

**Sound goes over one WebSocket, and text comes back on it.** A recording sent at the end would show nothing until then. The model itself does not stream, so the service lets it look again at the last unfinished sentence. A sentence that no longer changes is settled, and its sound is dropped. That keeps each look short however long somebody speaks.

**The model runs in a process of its own.** It needs another Python and a lot of memory. The process begins with the first word, and ends after ten minutes without one. Names of projects are given to it as hints.

**A WebSocket is refused when it has an `Origin`.** Browsers do not ask before they open one to another address, so without this any page could listen in. The app sends none.

**Files are sent before the words that go with them.** The app gets a token for each, and the session is given tokens instead of paths, so that a request can name no other file of the machine.
