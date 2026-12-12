## `desk config` — inspect, validate, or scaffold ~/.config/desk/init.lua.

import std/[os, strutils, tables]

import ../cliargs
import ../config
import ../ui
import ../util

const StarterConfig = """local desk = require("desk")

-- Core settings (unassigned keys leave env vars and defaults in control)
-- desk.code_root = "~/code"
-- desk.vault = "~/.local/share/desk/vault"
-- desk.editor = "hx"
-- desk.namespace = "default"
-- desk.server.url = "https://desk.bresilla.com"
-- desk.skills.targets = { "~/.claude/skills", "~/.codex/skills", "~/.agents/skills", "~/.config/magi/skills" }

-- CLI & TUI colors (256-color index, #rrggbb, or ANSI color name)
-- desk.ui.colors.accent = "#a78bfa"
-- desk.tui.colors.primary = "#a78bfa"
-- desk.tui.start_tab = "projects"

-- Delegate TUI chrome to pixy while keeping built-in fallback if unavailable
-- desk.tui.decor = {
--   exec = "pixy serve --stdio",
--   header = "desk.header",
--   footer = "desk.footer",
--   dialog = "desk.dialog",
--   empty = "desk.empty",
--   refresh_ms = 250,
-- }

-- Custom TUI keybindings (string = desk command, function = handler, false = disable)
-- desk.tui.keys["ctrl+s"] = "sync"
-- desk.tui.keys.tasks["ctrl+r"] = function(ctx)
--   return { cmd = "todo list --project " .. ctx.selected_name, quiet = false }
-- end

-- Declarative registries (overlayed on top of TOML stores)
-- desk.machine("lab", {
--   username = os.getenv("USER"),
--   hosts = { "10.0.0.10:22:lan" },
--   tags = { "homelab" },
-- })

-- Lifecycle hooks (repeatable, isolated under pcall)
-- desk.on.sync(function(ctx)
--   desk.info("synced with " .. ctx.host)
-- end)
"""

proc showConfigHelp() =
  echo heading("desk config", "inspect, check, or scaffold ~/.config/desk/init.lua") &
      """


Usage: desk config [COMMAND]

Commands:
  [check]             validate init.lua and plugins and print active summary
  path                print the path to init.lua
  roots               list config runtimepath roots in load order
  init [--force]      write a starter init.lua
"""

proc handleConfig*(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    showConfigHelp()
    return
  let command = if args.len == 0 or args[0].startsWith("-"): "check" else: args[0]
  if args.len > 0 and not args[0].startsWith("-"):
    args.delete(0)

  case command
  of "path":
    rejectUnknownOptions(args)
    echo userConfigFile()
  of "roots":
    rejectUnknownOptions(args)
    for root in configRoots():
      echo root
  of "init":
    let force = popFlag(args, ["-f", "--force"])
    rejectUnknownOptions(args)
    let target = userConfigFile()
    if fileExists(target) and not force:
      die("Config already exists: " & target & " (pass --force to overwrite)", 2)
    createDir(parentDir(target))
    writeFile(target, StarterConfig)
    success("Wrote " & accent(target))
  of "check", "status", "info":
    rejectUnknownOptions(args)
    let cfg = appConfig()
    echo heading("desk config", if cfg.configPath.len >
        0: cfg.configPath else: "defaults only")
    var rows = @[
      ("init.lua", if cfg.configPath.len >
          0: cfg.configPath else: "(not present)"),
      ("plugins", $cfg.loadedPlugins.len),
      ("code_root", cfg.codeRoot),
      ("vault", cfg.vault),
      ("editor", cfg.editor),
      ("namespace", cfg.namespace),
      ("server", cfg.serverUrl),
      ("start_tab", cfg.tuiStartTab),
      ("decor", cfg.decor.exec),
      ("machines", if cfg.machines.len > 0: $cfg.machines.len &
          " from lua" else: ""),
      ("projects", if cfg.projects.len > 0: $cfg.projects.len &
          " from lua" else: ""),
      ("rsync", if cfg.syncs.len > 0: $cfg.syncs.len & " from lua" else: ""),
      ("ui colors", if cfg.uiColors.len > 0: $cfg.uiColors.len &
          " overrides" else: ""),
      ("tui colors", if cfg.tuiColors.len > 0: $cfg.tuiColors.len &
          " overrides" else: ""),
    ]
    echo facts(rows)
    for p in cfg.loadedPlugins:
      echo "  " & mute("plugin  ") & p
  else:
    die("Unknown config command: " & command, 2)
