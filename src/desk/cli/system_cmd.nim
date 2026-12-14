## System commands: `desk init`, `desk config`, and `desk doctor`.

import std/[os, strutils]

import ../agents/render as agentRender
import ../agents/skills as agentSkills
import ../agents/tools as agentTools
import ../core/cliargs
import ../core/config
import ../core/fs
import ../core/lua/hostapi
import ../core/lua/prelude
import ../core/lua/vm
import ../core/paths
import ../core/ui
import ../projects/store as pstore
import ../projects/templates

const StarterConfig = """local desk = require("desk")

-- Core preferences
-- desk.code_root = "~/code"
-- desk.editor = "hx"
-- desk.namespace = "default"
-- desk.default_flavour = "nix"
-- desk.skills.targets = { "~/.claude/skills", "~/.codex/skills", "~/.agents/skills", "~/.config/magi/skills" }

-- CLI & TUI colors (256-color index, #rrggbb, or ANSI color name)
-- desk.ui.colors.accent = "#a78bfa"
-- desk.tui.colors.accent = "#a78bfa"
-- desk.tui.start_pillar = "projects"

-- Lifecycle hooks
-- desk.on.project_add(function(ctx) end)
-- desk.on.task(function(ctx) end)
"""

proc handleInit*(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    echo heading("desk init", "initialize the unified desk store") & """


Usage: desk init [--seed] [--force]

Options:
  --seed        seed bundled templates, starter agents, and starter skills into the store
  --force       overwrite existing files when seeding
"""
    return
  let seed = popFlag(args, ["--seed"])
  let force = popFlag(args, ["--force"])
  rejectUnknownOptions(args)
  if args.len > 0:
    die("Usage: desk init [--seed] [--force]", 2)

  let root = ensureStoreLayout()
  success("Initialized desk store: " & accent(root))

  if seed:
    let t = seedTemplates(force, root)
    let a = agentRender.seedAgents(force, root)
    let s = agentSkills.seedSkills(force, root)
    notice("Seeded: templates(+" & $t.added & ") · agents(+" & $a.added &
        ") · skills(+" & $s.added & ")")

proc handleConfig*(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    echo heading("desk config", "inspect, check, scaffold, or edit ~/.config/desk/init.lua") & """


Usage: desk config [show | path | check | init [--force] | edit]
"""
    return
  let sub = if args.len == 0: "show" else: args[0]
  if args.len > 0: args.delete(0)

  case sub
  of "path":
    rejectUnknownOptions(args)
    echo configFile()
  of "init":
    let force = popFlag(args, ["-f", "--force"])
    rejectUnknownOptions(args)
    let target = configFile()
    if fileExists(target) and not force:
      die("Config already exists at " & target & " (pass --force to overwrite)", 2)
    atomicWriteFile(target, StarterConfig)
    success("Wrote " & accent(target))
  of "edit":
    rejectUnknownOptions(args)
    let target = configFile()
    if not fileExists(target):
      atomicWriteFile(target, StarterConfig)
    if not openInEditor(target, appConfig().editor):
      die("Editor exited with an error")
  of "check":
    rejectUnknownOptions(args)
    let target = configFile()
    if not fileExists(target):
      notice("No config file at " & target & " (using defaults)")
      return
    var vm = newLuaVm()
    defer: vm.close()
    try:
      vm.run(DeskPrelude, "=[desk prelude]")
      registerHostApi(vm.L)
      vm.runText(readFile(target), "@" & target)
      success("Config OK: " & accent(target))
    except LuaError as err:
      die("Config error: " & err.msg)
  of "show", "info":
    rejectUnknownOptions(args)
    let cfg = appConfig()
    echo heading("desk config", if cfg.configPath.len >
        0: cfg.configPath else: "defaults")
    echo facts([
      ("config file", if cfg.configPath.len >
          0: cfg.configPath else: "(none — `desk config init`)"),
      ("data root", dataRoot()),
      ("code root", if cfg.codeRoot.len > 0: cfg.codeRoot else: "~/code"),
      ("editor", if cfg.editor.len > 0: cfg.editor else: getEnv("VISUAL",
          getEnv("EDITOR", "vi"))),
      ("namespace", if cfg.namespace.len > 0: cfg.namespace else: "default"),
    ])
  else:
    die("Unknown config subcommand: " & sub, 2)

type
  Verdict = enum vOk, vWarn, vFail
  Check = object
    name, detail, fix: string
    verdict: Verdict

proc checkTool(name, bin, fix: string; required = false): Check =
  let found = findExe(bin)
  if found.len > 0:
    Check(name: name, verdict: vOk, detail: found)
  else:
    Check(name: name, verdict: if required: vFail else: vWarn,
        detail: "not on $PATH", fix: fix)

proc handleDoctor*(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    echo heading("desk doctor", "check tools, unified store, and coding agents") & """


Usage: desk doctor
"""
    return
  rejectUnknownOptions(args)

  var checks: seq[Check]
  checks.add(checkTool("git", "git", "install git", required = true))
  checks.add(checkTool("git-flow", "git-flow", "install gitflow"))

  let root = dataRoot()
  let projects = pstore.listProjects(root)
  let templates = listTemplates(root)
  let agents = agentRender.listAgents(root)
  let skills = agentSkills.listSkills(root)
  checks.add(Check(name: "store", verdict: vOk,
      detail: root & " (" & $projects.len & " projects, " & $templates.len &
      " templates)"))

  let tools = agentTools.installedTools()
  if tools.len == 0:
    checks.add(Check(name: "coding tools", verdict: vWarn,
        detail: "none detected",
        fix: "install claude, opencode, codex, gemini, muse, or magi"))
  else:
    checks.add(Check(name: "coding tools", verdict: vOk,
        detail: tools.join(", ") & " · " & $agents.len & " profiles, " &
            $skills.len & " skills"))

  echo heading("desk doctor", "system diagnostics")
  echo ""
  var failed = 0
  for c in checks:
    let sym = case c.verdict
      of vOk: good("✓")
      of vWarn: warning("!")
      of vFail: bad("✗")
    if c.verdict == vFail: inc failed
    echo "  " & sym & " " & padRight(strong(c.name), 16) & c.detail
    if c.fix.len > 0:
      echo "    " & mute("fix: " & c.fix)
  if failed > 0:
    quit(1)
