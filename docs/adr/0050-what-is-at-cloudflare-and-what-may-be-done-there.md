# What Is at Cloudflare, and What May Be Done There

The page about Cloudflare was a sum and a list of meters. It did not say whether anything failed, who caused a cost, or what to do about it.

**`cf` stays the only way there.** It keeps the login, so this service has no token to lose. Figures come from its `sql query`, which the same login may use. What it may not read is left out, and one line says how to allow it. Nobody is asked for a second token.

**Each answer is kept by itself.** Costs, requests, sites, bindings and the look at a certificate are asked at different times, because they change at different speeds: every five minutes for requests, once a day for what needs one question per Worker or site. The page shows what there is and waits for none of them.

**An alarm compares a Worker with itself.** It fails when 5 of 100 answers are errors, or got worse when there are three times as many as the day before, and at least 1 of 100. Fewer than ten errors say nothing. A visitor who went away before the answer is not an error. One fixed limit would either miss a quiet Worker or never be silent about a busy one.

**A project owns what only its Workers use.** A bucket that two projects share is in the bill of neither, because every way to split it would be made up. So the projects do not add up to the whole. Containers do not say to which Worker they belong, and are in no project either.

**The environment is the end of the name.** `wrangler` puts it there, and Cloudflare knows no other word for it. A Worker without such an end is production.

**What a site answers by itself is not called the cache.** The figures do not say what came from the cache, only whether the server behind was asked. The app says that and no more.

**Two deeds, and only after a question that names the target.** An earlier version of a Worker can run again, and the cache of a site can be cleared. Both are in the audit log. Going back also says which version was seen running: where another one runs by now, or two share the visitors, nothing is done. Everything else at Cloudflare stays with its own tools, since it can break more than it helps to have at hand.

**The period before is remembered here.** Cloudflare forgets figures after a month. The last look at a period is kept and shown beside the next one, so for the first month there is nothing to compare with.
