# Keep the State of a Follow-Up on the Pull Request

An open pull request gets failed checks and comments, and something has to answer them. A follow-up is a run like any other: the same repair, proof, checks and review, with another start and end.

**What was dealt with is written into the reply.** The description of a pull request holds the finding, and each reply holds the commit and the comments it covers, both invisible. A machine without history can go on, and there is no second record that could disagree with GitHub. Such a mark counts only in comments by our own login or by an app, so nobody can silence a follow-up by copying one.

**The branch belongs to whoever pushed last.** If anybody else has committed to it, Touchstone leaves it alone. A push carries a lease on the commit that was examined.

**Only people who could approve are heard.** Anybody can comment on a public repository, and a follow-up spends quota and changes code. Apps are not heard, or two of them could keep each other busy.

**A follow-up never makes a change more approved.** A draft stays one. A change that was ready becomes a draft when the new version gives a reason for it. A decision that waited for the earlier version ends, since it would be about something nobody can see any more.

**Rounds are limited**, by the replies on the pull request. After the last one a person has to go on.
