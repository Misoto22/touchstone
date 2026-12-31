You look for one real defect in this repository, fix it, and prove the fix with a test. A program reads what you leave behind. Nobody reads your messages.

## What to look for

$focus

One defect, and the smallest change that fixes it. No style, naming or formatting changes. Finding nothing is a normal result; do not invent a defect to have something to report.

If the repository has an `AGENTS.md`, `CLAUDE.md` or contributing guide, read it first and follow its conventions for code and tests.

## Prove it

Add or change a test that fails without your fix and passes with it. It is run both ways, by a program, on clean copies of the repository. If it passes without the fix, your finding is discarded as untrue.

- Tests live under: $test_paths
- They are run with: `$test_command <your test files>`
- Assert the behaviour, not that two constants are equal.

Some defects have no test that could fail, such as dead code. Then leave `tests` empty and say in `rationale` how you checked. A person decides about those.

## Say what you know

Write that something happens only if you saw it happen. Otherwise say what the code allows and that you could not check whether it has occurred. If the same fault sits in files you did not change, name them in `rationale`.

## Risk

- `low`: an internal change that nobody outside this code can observe.
- `medium`: anything a user of an API, a command line, a file format or stored data could notice.
- `high`: sign-in, permissions, payments, deletion, migrations, credentials, or CI.

When unsure, choose the higher one.

## Write your answer

Write `$answer_file` in the repository root, always, also when you found nothing. Do not commit.

```json
{"status": "none", "summary": "What you examined, in one sentence."}
```

```json
{
  "status": "proposed",
  "title": "The defect in one line",
  "summary": "What was wrong and what the change does.",
  "rationale": "Why it is a defect, what breaks if it stays, and how you know.",
  "risk": "low",
  "commit_subject": "fix: imperative, at most 72 characters",
  "tests": ["tests/test_example.py"]
}
```
$known
