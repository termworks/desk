## Canonical 3-pillar CLI router with minimal ops and daily-driver shortcuts.

import std/[os, strutils]

import ../core/meta
import ../core/ui
import ./agent_cmd
import ./help
import ./knot_adapter
import ./project_cmd
import ./system_cmd

proc dispatchCommand*(command: string; argsIn: seq[string]) =
  var args = argsIn
  case command
  of "project", "p", "projects":
    handleProject(args)
  of "template", "t", "tpl", "templates":
    handleTemplateSub(args)
  of "agent", "a", "agents":
    handleAgent(args)
  # Thin daily-driver shortcuts forwarding straight into the 3 pillars
  of "todo", "td":
    args.insert("todo", 0)
    handleProject(args)
  of "skill", "skills":
    args.insert("skill", 0)
    handleAgent(args)
  of "rule", "rules":
    args.insert("rule", 0)
    handleAgent(args)
  of "status", "st":
    args.insert("status", 0)
    handleProject(args)
  of "search", "find":
    args.insert("search", 0)
    handleProject(args)
  # Minimal system ops
  of "init":
    handleInit(args)
  of "config", "cfg":
    handleConfig(args)
  of "doctor":
    handleDoctor(args)
  of "completions", "completion":
    handleCompletions(args)
  of "help":
    handleHelpCommand(args)
  of "sync":
    handleSync(args)
  else:
    die("Unknown command: " & command & " (run `desk --help`)", 2)

proc main*(argsIn: seq[string] = @[]) =
  var args = if argsIn.len > 0: argsIn else: commandLineParams()
  if args.len == 0 or args[0] in ["-h", "--help"]:
    showHelp()
    return
  if args[0] in ["-V", "--version"]:
    echo Version
    return
  if args[0] == "--about":
    echo About
    return
  if args[0] == "help":
    args.delete(0)
    if args.len == 0 or args[0].startsWith("-"):
      handleHelpCommand(args)
      return
    let target = args[0]
    args.delete(0)
    args.add("--help")
    dispatchCommand(target, args)
    return
  let command = args[0]
  args.delete(0)
  dispatchCommand(command, args)
