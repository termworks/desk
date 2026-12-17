## Pillar-grouped top-level help, command reference, and shell completions.

import std/strutils

import ../core/cliargs
import ../core/ui

proc commandLine(name, alias, description: string): string =
  let label = if alias.len > 0: name & " " & mute(alias) else: name
  "  " & padRight(accent(label), 18) & description

proc showHelp*() =
  echo heading("desk", "projects, templates, and coding agents")
  echo ""
  let usageOpts = mute(" [subcommand] [options]")
  let usageHint = mute("   ·   desk alone opens the TUI")
  echo "  " & mute("usage") & "  desk " & info("<pillar>") & usageOpts & usageHint
  echo ""
  echo strong("Pillars:")
  echo commandLine("project", "p", "projects, tasks, plans, docs, status, where, and search")
  echo commandLine("template", "t", "project templates (list, show, apply, new, edit, install, seed)")
  echo commandLine("agent", "a", "agent profiles, skills, rules, and applying to coding tools")
  echo ""
  echo strong("Shortcuts:")
  echo commandLine("todo", "td", "alias for `desk project todo`")
  echo commandLine("skill", "", "alias for `desk agent skill`")
  echo commandLine("rule", "", "alias for `desk agent rule`")
  echo commandLine("status", "st", "alias for `desk project status`")
  echo commandLine("search", "find", "alias for `desk project search`")
  echo ""
  echo strong("System:")
  echo commandLine("tui", "", "open the 3-pillar terminal dashboard")
  echo commandLine("sync", "", "sync desk store across peers via knot QUIC pipes")
  echo commandLine("init", "", "initialize the desk store (optional --seed)")
  echo commandLine("config", "cfg", "inspect, validate, scaffold, or edit ~/.config/desk/init.lua")
  echo commandLine("doctor", "", "check dependencies, store health, and coding tools")
  echo commandLine("completions", "", "generate bash, zsh, or fish shell completions")
  echo ""
  echo mute("  desk <cmd> -h  or  desk help <cmd>  ·  --no-config  ·  -V, --version")

proc commandReferenceMarkdown*(): string =
  """# desk command reference

## Pillars

### `desk project` (`p`)
- `desk project new TEMPLATE PATH` — scaffold from a template and register
- `desk project add|list|show|edit|rm|rename` — project registry
- `desk project clone|adopt|discover` — git layout, adoption, local discovery
- `desk project status` — uncommitted, unpushed, or stashed work
- `desk project where PROJECT` — local path of a registered project
- `desk project search QUERY` — search across the entire store
- `desk project todo ...` — per-project tasks (`list`, `add`, `start`, `done`, `reopen`, `show`, `note`, `edit`, `rm`)
- `desk project plan ...` — per-project plans (`list`, `add`, `show`, `edit`, `note`, `close`, `reopen`, `rm`)
- `desk project doc ...` — per-project docs (`list`, `show`, `edit`, `add`, `rm`)

### `desk template` (`t`)
- `desk template list|show|new|edit|rm|apply|install|seed` — project scaffolding templates

### `desk agent` (`a`)
- `desk agent list|show|new|edit|rm|seed` — canonical `AGENT.md` profiles
- `desk agent apply [--notes]` — render profiles, link skills, and place rules locally
- `desk agent skill list|show|new|edit|rm|install|update|link|seed` — reusable skills
- `desk agent rule show|edit|set|apply|list|rm` — global and per-project `AGENTS.md`

## Shortcuts & System
- Shortcuts: `desk todo`, `desk skill`, `desk rule`, `desk status`, `desk search`
- System: `desk tui`, `desk sync`, `desk init`, `desk config`, `desk doctor`, `desk completions`
"""

proc handleHelpCommand*(argsIn: seq[string]) =
  var args = argsIn
  discard popFlag(args, ["-h", "--help"])
  let md = popFlag(args, ["--man", "--markdown"])
  rejectUnknownOptions(args)
  if md:
    echo commandReferenceMarkdown()
  else:
    showHelp()

proc handleCompletions*(argsIn: seq[string]) =
  var args = argsIn
  if args.len == 0 or popFlag(args, ["-h", "--help"]):
    echo "Usage: desk completions <bash|zsh|fish>"
    return
  rejectUnknownOptions(args)
  let top = "project template agent todo skill rule status search tui sync init config doctor completions help"
  case args[0].toLowerAscii()
  of "bash":
    echo """_desk_complete() {
  local cur="${COMP_WORDS[COMP_CWORD]}"
  local prev="${COMP_WORDS[1]}"
  if [[ $COMP_CWORD -eq 1 ]]; then
    COMPREPLY=( $(compgen -W """ & "\"" & top & "\"" & """ -- "$cur") )
    return
  fi
  case "$prev" in
    project|p) COMPREPLY=( $(compgen -W "new add list show edit rm rename clone adopt discover status where search todo plan doc template" -- "$cur") ) ;;
    template|t|tpl) COMPREPLY=( $(compgen -W "list show new edit rm apply install seed" -- "$cur") ) ;;
    agent|a) COMPREPLY=( $(compgen -W "list show new edit rm apply seed skill rule" -- "$cur") ) ;;
    config|cfg) COMPREPLY=( $(compgen -W "path check init edit" -- "$cur") ) ;;
  esac
}
complete -F _desk_complete desk"""
  of "zsh":
    echo """#compdef desk
_desk() {
  local -a cmds
  cmds=(
    'project:projects, tasks, plans, docs'
    'template:project templates'
    'agent:agent profiles, skills, rules'
    'todo:shortcut for project todo'
    'skill:shortcut for agent skill'
    'rule:shortcut for agent rule'
    'status:shortcut for project status'
    'search:shortcut for project search'
    'tui:3-pillar dashboard'
    'sync:sync store via knot'
    'init:initialize store'
    'config:manage init.lua'
    'doctor:system diagnostics'
    'completions:shell completions'
  )
  _describe 'command' cmds
}
compdef _desk desk"""
  of "fish":
    echo """complete -c desk -f
complete -c desk -n "__fish_use_subcommand" -a "project" -d "Projects, tasks, plans, docs"
complete -c desk -n "__fish_use_subcommand" -a "template" -d "Project templates"
complete -c desk -n "__fish_use_subcommand" -a "agent" -d "Agent profiles, skills, rules"
complete -c desk -n "__fish_use_subcommand" -a "todo skill rule status search tui sync init config doctor completions" """
  else:
    die("Unsupported shell: " & args[0] & " (use bash, zsh, or fish)", 2)
