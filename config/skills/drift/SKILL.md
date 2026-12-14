---
name: drift
description: Fork a stateless critic to compare an implemented diff against its approved spec
---

You are running the **drift** workflow (post-implementation spec-vs-code check).

1. Identify the approved spec path (and optional git ref/range; default `HEAD` working tree + staged changes).
2. Spawn a **stateless, zero-memory** critic subagent (`magi fork --role critic --profile critic --stateless`) given **only** the spec path and instructions to inspect `git diff` / `git status` and the touched files:
   > "Compare `<spec_path>` against the current git diff and modified files. Report:
   > 1. **Missing requirements** — anything the spec required that is absent or incomplete.
   > 2. **Undocumented drift** — behavioral changes, extra abstractions, or surface changes not in the spec.
   > 3. **Verification gaps** — spec edge cases or failure modes lacking tests.
   > Cite exact files and line numbers."
3. Summarize the drift report clearly for the user so they decide whether to fix the code or update the spec.
