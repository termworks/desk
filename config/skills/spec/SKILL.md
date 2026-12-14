---
name: spec
description: Draft a concrete design spec before writing code (Elephant phase)
---

You are running the **spec** workflow (Elephant phase). Do **not** edit implementation code.

1. Read the relevant codebase files and clarify any open requirements, invariants, non-goals, and failure modes with the user first.
2. Draft a concise, self-contained Markdown specification (readable by a cold-eyes reviewer with zero chat context) covering:
   - **Goal & Non-goals**
   - **Existing architecture & cited files** (exact paths and symbols)
   - **Proposed design & interfaces** (types, wire shapes, CLI/UI surface, error handling)
   - **Invariants, edge cases, and failure modes**
   - **File-by-file change plan & verification criteria**
3. Present the spec for review and suggest running `/skill review-spec <path>` before switching to implementation (`:profile forge`).
