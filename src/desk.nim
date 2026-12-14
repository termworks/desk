## Top-level binary entrypoint for desk.

import std/os

import desk/cli/router
import desk/core/config
import desk/tui/app as tui

when isMainModule:
  var args: seq[string]
  var noConfig = false
  var stopGlobal = false
  for arg in commandLineParams():
    if not stopGlobal and arg == "--":
      stopGlobal = true
      args.add(arg)
    elif not stopGlobal and arg == "--no-config":
      noConfig = true
    else:
      args.add(arg)
  setNoConfig(noConfig)

  if args.len == 0 or args[0] in ["tui", "ui", "dashboard"]:
    if args.len > 0:
      args.delete(0)
    tui.runTui(args)
  elif args.len >= 2 and args[0] == "help" and args[1] in ["tui", "ui", "dashboard"]:
    tui.tuiHelp()
  else:
    router.main(args)
