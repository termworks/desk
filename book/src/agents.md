# Agents, skills, and rules

`desk` manages one canonical set of coding-agent configuration and applies it across every
installed tool on your machine: Claude Code, Codex, OpenCode, Gemini CLI / Antigravity, Muse, and Magi.

## Skills

A skill is a folder containing a `SKILL.md` (plus optional `references/`, `scripts/`, `assets/`).

```sh
desk skill install https://github.com/owner/repo   # inspects skills/, opens interactive tree picker
desk skill install https://github.com/owner/repo --all
desk skill update [NAME]                           # refresh git-installed skills from upstream
desk skill pull                                    # mirror skills locally and symlink into agents
desk skill list                                    # show symlink status per agent folder
```

Pulled skills live in `~/.local/share/desk/server/skills/` and are symlinked into
`~/.claude/skills`, `~/.codex/skills`, `~/.agents/skills`, and `~/.config/magi/skills` (override with `DESK_SKILL_TARGETS`).

## Agent profiles

An agent profile is an `AGENT.md` with YAML frontmatter (`name`, `description`, `model`, `thinking`,
`mode`, `memory` / `stateless`, `agents`, `skills`, `tools.allow`, `tools.ask`, `tools.deny`, `default`)
and a Markdown prompt body.

Magi profiles are rendered directly into `~/.config/magi/profiles/<name>.md` (honoring `mode`, `thinking`,
`memory: none` / `stateless: true`, `skills_preload`, `agents`, and Magi grant shorthands).

```sh
desk agent new reviewer "Reviews diffs for bugs"
desk agent edit reviewer
desk agent pull --notes
```

`desk agent pull` renders each profile into every installed tool's native format. Where a tool
cannot express a rule, the stricter reading wins and is reported with `--notes`.

## Rules

Standing instructions live in `AGENTS.md`:

- **Global rules** (`desk rules edit`) are written into each installed tool's home directory
  (`~/.claude/CLAUDE.md`, `~/.gemini/GEMINI.md`, `~/.codex/AGENTS.md`, `~/.config/magi/AGENTS.md`, etc.).
- **Project rules** (`desk rules edit --project NAME`) are written into that project's `AGENTS.md`
  — the only file `desk` ever writes inside a project checkout.
