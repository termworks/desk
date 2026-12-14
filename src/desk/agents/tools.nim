## Coding-tool definitions, home directories, and local installation detection.

import std/[os, strutils]

import ../core/config

const
  ToolHomes* = [
    ("claude", ".claude"),
    ("opencode", ".config/opencode"),
    ("gemini", ".gemini"),
    ("codex", ".codex"),
    ("muse", ".config/muse"),
    ("magi", ".config/magi"),
  ]

  ToolNames* = [
    ("claude", "Claude Code"),
    ("opencode", "OpenCode"),
    ("gemini", "Gemini CLI / Antigravity"),
    ("codex", "Codex"),
    ("muse", "Muse"),
    ("magi", "Magi"),
  ]

  ToolPrograms = [
    ("claude", "claude"),
    ("opencode", "opencode opencode2"),
    ("gemini", "gemini agy antigravity"),
    ("codex", "codex"),
    ("muse", "muse"),
    ("magi", "magi"),
  ]

  GlobalRuleFiles* = [
    ("claude", "CLAUDE.md"),
    ("opencode", "AGENTS.md"),
    ("gemini", "GEMINI.md"),
    ("codex", "AGENTS.md"),
    ("muse", "AGENTS.md"),
    ("magi", "AGENTS.md"),
  ]

proc toolHome*(target: string): string =
  for (key, dir) in ToolHomes:
    if key == target:
      return getHomeDir() / dir

proc toolName*(target: string): string =
  for (key, name) in ToolNames:
    if key == target:
      return name
  target

proc toolInstalled*(target: string): bool =
  let allowed = appConfig().agentTools
  if allowed.len > 0:
    return target in allowed
  let home = toolHome(target)
  if home.len > 0 and dirExists(home):
    return true
  for (key, programs) in ToolPrograms:
    if key == target:
      for program in programs.splitWhitespace():
        if findExe(program).len > 0:
          return true

proc installedTools*(): seq[string] =
  for (key, _) in ToolHomes:
    if toolInstalled(key):
      result.add(key)

proc skillTargets*(): seq[string] =
  let envTargets = getEnv("DESK_SKILL_TARGETS").strip()
  if envTargets.len > 0:
    for item in envTargets.split(':'):
      let clean = item.strip()
      if clean.len > 0:
        result.add(expandTilde(clean))
    return
  let fromLua = appConfig().skillTargets
  if fromLua.len > 0:
    return fromLua
  let home = getHomeDir()
  @[
    home / ".claude" / "skills",
    home / ".codex" / "skills",
    home / ".agents" / "skills",
    home / ".config" / "magi" / "skills",
  ]
