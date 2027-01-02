---
root: true
targets: ["agentsmd"]
description: Project-owned rules for Touchstone
scope: project
---

# Touchstone

- **[TOUCH-ARCH-002] MUST — Keep unattended work fail-closed.** Proof, checks and review are established by separate steps on clean trees; a missing or failed one never counts as passed, and nothing is merged without a person unless the owner's configuration hands that over.
- **[TOUCH-SEC-002] MUST — Preserve credential isolation.** Project code runs in the sandbox without network or credentials; what models, programs and people may do is decided in `permissions` alone, built-in rules cannot be loosened, and refusals are kept in the audit log; the CLI receives only its configured login, and the publishing login reaches only Git and `gh`.
- **[TOUCH-CONF-002] MUST — Respect configuration ownership.** `touchstone.toml` is the only configuration file and is project-owned; unknown keys are errors.
- **[TOUCH-GATE-002] MUST — Keep evidence apart from claims.** What a model says is a claim; only a program's own run of a test or check is evidence, and a test that could not run is never a pass.
- **[TOUCH-TEST-002] MUST — Run package quality gates.** Use the uv-managed development environment and run pytest, Ruff and packaging checks; compare `touchstone eval` before and after changing a brief, a tool or a default model.
