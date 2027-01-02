# Prompts on a Schedule

The agents of Touchstone look for work by themselves, in a repository that was set up for them. What was missing is the small thing that somebody wants every morning in any project: the same words to a session, at a time they choose. Claude Code on the desktop and Orca both have that, each on the computer whose clock it is.

**The service keeps the time, and the outbox begins the session.** Everything that waits for a machine lies in the outbox already, with its rules: one that is away or has enough to do is waited for, and what may have arrived is not sent again. An automation only adds when. It also reaches every machine, where the others begin something on their own alone.

**A time is claimed before anything is done for it.** The claim and the time up to which an automation was dealt with are one transaction in SQLite. Two looks at once, or a service that ends in the middle, therefore begin nothing twice. Where it ended just as it handed something over, nobody knows, and the owner is told that.

**What was missed is caught up once, and only within a day.** Nine sessions that all begin when a Mac wakes up help nobody. Older times are noted and left.

**One after the other.** While the session before still works, or still waits for its machine, a time is skipped and noted. Who taps "Run now" means it, and is asked neither for that nor for the condition.

**The condition is a command on the machine.** It runs in the folder of the project like everything else there, for two minutes at most, and ends with all it began. Success means that there is something to do. A command that is missing or takes too long is a failure, because "nothing to do" would hide it. It may be asked again when a machine did not answer, so it should only look.

**Times are those of the clock on the wall.** They are in the time zone of the computer that serves. In the night on which an hour is left out, a time in it comes an hour later; where an hour comes twice, its times count once. Every hour is every hour that passes. Our own reckoning is a page of Python and has five kinds: hourly, daily, on weekdays, weekly, and a cron expression. A package for that would be one more to keep up to date. Less than five minutes between two times is refused, since each costs something.

**No sleeping until the next time.** A Mac that sleeps does not count the seconds, and its clock may be set. The service looks every fifteen seconds at a small table instead, which needs no process and no machine.
