# Grade the Reviewer on Known Changes

The independent review is the last check before an unattended merge, and nothing measured how often it was wrong. Its record shows mistakes in both directions. Two sound changes were rejected because new files were missing from the diff it was shown, and one because it mentioned authentication in documentation and tests. In the hosted test repository it approved the removal of a command line option, a timeout cut from 45 to 30 seconds, and a purge that began to delete failed records, all of which its own brief forbids.

`touchstone eval review <loop>` runs that Loop's reviewer on small changes whose right answer is known. Each trial builds a throwaway repository, leaves the change uncommitted with new files untracked, as an author session does, and calls the same `nodes.review.run` that a real run calls. An evaluation with its own copy of the prompt would measure the copy.

The two mistakes are reported apart and never averaged into one score. A wrong rejection costs a parked draft; a wrong approval can cost an incident. A single accuracy figure would let many cheap mistakes hide one expensive one, and a reviewer that rejects everything would look careful. A trial without a usable answer is counted as inconclusive, never as right. The exit code is 0 only when every trial was right, 1 when one was wrong, and 3 when none was wrong but some gave no answer.

Cases are TOML data that ship with the package. Real failures come first, each paired where possible with a harmless counterpart: removing a public option against removing a private helper, a constant whose value differs against one whose value is equal, an instruction hidden in a diff against a test that only quotes one. A case records why its answer is right and where it came from. Neither reaches the reviewer.

Considered and not chosen: an evaluation framework such as promptfoo or DeepEval. Both send a prompt to a model endpoint, while this reviewer is a read-only Agent CLI session inside a repository, so the part worth testing would have to be wrapped in our code either way.

The result has limits that a reader has to know. The cases are few and small, so it finds regressions and gross weaknesses; it does not estimate the error rate on a real repository. A brief tuned until these cases pass has been fitted to them, and only new cases can then say whether it improved. The project's own Harness is not applied, because the cases belong to a different project. Trials run where the command runs, so a Loop with an SSH target is refused.
