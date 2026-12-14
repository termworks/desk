<img align="right" width="32%" src="./misc/pilot.png">

desk
====

`desk` manages your **projects**, **templates**, and **coding agents** from one unified
plain-file store (`~/.local/share/desk`, or `$DESK_DATA`) — no database, no daemon, and no
central server required.

`desk` alone opens the 3-pillar master-detail TUI. Run `desk <pillar> -h` for any subcommand.

## Hierarchy

| Pillar | Alias | What it owns |
| --- | --- | --- |
| **`project`** | `p` | projects, `todo`, `plan`, `doc`, `status`, `where`, `search`, `clone`, `adopt`, `discover` |
| **`template`** | `t` | Lua-driven project scaffolding templates (`list`, `show`, `apply`, `new`, `edit`, `install`, `seed`) |
| **`agent`** | `a` | canonical `AGENT.md` profiles, `skill`, `rule` (`AGENTS.md`), and `apply` across Claude, OpenCode, Gemini/Antigravity, Codex, Muse, and Magi |

**Daily shortcuts**: `desk todo`, `desk skill`, `desk rule`, `desk status`, `desk search` forward
straight into their pillar.

**System ops**: `desk tui`, `desk init`, `desk config`, `desk doctor`, `desk completions`.

*(Fleet SSH management and multi-machine sync live in `knot`.)*

## Quick start

```sh
desk init --seed                                    # create store + seed templates, agents, skills
desk project new nim ~/code/thing                   # scaffold from template and register
desk template apply zig ./mytool                    # scaffold from a template directly
desk todo add "ship v1" !high                       # shortcut for `desk project todo add`
desk agent apply                                    # render agents, link skills, place AGENTS.md
```

## Unified store layout

```text
~/.local/share/desk/
├── desk.toml               # schema_version = 3
├── projects/<name>/        # project.toml, tasks/*.md, plans/*.md, docs/*
├── templates/<name>/       # template.lua + template files
├── agents/<name>/AGENT.md  # rendered into all installed coding tools
├── skills/<name>/SKILL.md  # symlinked directly into tool skill dirs
├── rules/<scope>/AGENTS.md # global or per-project standing rules
└── .local/                 # machine-local state (applied.json)
```

## Development

```sh
nix develop .#ci
oslo make build             # static musl ./desk
oslo make test
oslo make verify            # fmt-check + check + test
```

## License

MIT. See [LICENSE.md](LICENSE.md).
