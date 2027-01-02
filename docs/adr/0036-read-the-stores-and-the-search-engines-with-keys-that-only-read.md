# Read the Stores and the Search Engines With Keys That Only Read

The owner asked how far each app is on its way through TestFlight and App Review, and how each website is found in search and in the answers of AI models.

**App Store Connect is read with `asc`, which keeps the key.** Touchstone never holds it. `asc` has its own place for it in the keychain, and runs here with `ASC_READ_ONLY`, so it refuses whatever would change something, even where the key itself would allow it. A client of our own would have needed the private key in our process, and a copy of Apple's long list of states to keep up with. What Apple says is passed on in Apple's words, and only the app gives them a meaning. A state nobody has heard of is shown as it is written.

**The way of a version has five stations**: the build, internal testing, external testing, App Review and the store. Apple keeps these in four unrelated lists. Which one is stuck is the question people have, so it is answered in one line.

**Google is asked with a service account that may only read.** `gcloud` makes a token from it for the scope `webmasters.readonly`. The file is named in `machines.toml` and never leaves the computer. The owner adds the account as a user of each website in Search Console, and takes it away there.

**Only what is counted is shown as a figure.** Search Console tells the clicks and impressions of AI Overviews and AI Mode together. Bing shows the citations of Copilot on a page without a documented interface, and ChatGPT, Claude and Perplexity tell nothing. Services that estimate it by asking the models again and again were left out. Instead the app says what can be checked for certain and is often the cause: whether the crawlers that answer questions may read the page, and whether it has a sitemap, a description, structured data and an `llms.txt`.

**A project is found by name and homepage, and its owner can say otherwise.** An app belongs to the project of the same name, a website to the repository whose homepage it is. A different choice is kept in the state directory and not in `machines.toml`, because it is made on the phone and allows nothing.

**Answers are told at once and renewed behind them.** Apple takes seconds for each app. The last answer is shown with its time, and a failure keeps it and says so.
