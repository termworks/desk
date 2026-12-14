---
name: review-spec
description: Fork a stateless critic subagent to adversarially review a spec (Goldfish phase)
---

You are running the **review-spec** workflow (Goldfish phase).

1. Identify the target spec path from the user's arguments (or ask if none was named).
2. Spawn a **stateless, zero-memory** critic subagent using `magi fork --role critic --profile critic --stateless` (or the `spawn` / `agent` tool with `profile = "critic"`).
3. Give the critic **only** the spec path and a minimal prompt — do **not** leak your brainstorming history, rationale, or hints:
   > "Read `<spec_path>` and every source file it cites. Perform two passes:
   > (A) **Comprehension check** — restate what the spec requires and list every ambiguity, missing contract, or unstated assumption a cold reader would hit.
   > (B) **Adversarial critique** — probe for edge cases, race conditions, security/permission flaws, architectural gate violations, or over-engineering against the real codebase.
   > Return concrete findings ranked by severity with file/line citations."
4. When the critic reports back, present the raw findings to the user without rationalizing them away, and resolve each blocking item in the spec before coding.
