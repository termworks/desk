## Runs desk subcommands for the info, delete, and command-prompt actions.

import std/[cmdline, os, osproc, streams, strutils]

import ../types
import ./model

proc runCliCommand*(commandInput: string): CommandResult =
  var command = commandInput.strip()
  if command.startsWith("desk "):
    command = command[5 .. ^1].strip()
  if command.len == 0:
    return CommandResult(code: 1, output: "Empty command")

  var args: seq[string]
  try:
    args = parseCmdLine(command)
  except ValueError as e:
    return CommandResult(code: 1, output: e.msg)

  if args.len == 0:
    return CommandResult(code: 1, output: "Empty command")
  if args[0] in ["tui", "ui", "dashboard"]:
    return CommandResult(code: 1, output: "Nested TUI commands are disabled inside the TUI")
  if args[0] in ["ssh", "connect", "go"] or (args.len >= 2 and args[0] in [
      "machine", "m", "machines", "host", "hosts"] and args[1] in [
      "connect", "c", "ssh"]):
    return CommandResult(code: 1, output: "Interactive ssh is disabled inside the TUI; run this from the normal CLI")

  try:
    let process = startProcess(getAppFilename(), args = args,
        options = {poStdErrToStdOut})
    let output = process.outputStream.readAll()
    let code = process.waitForExit()
    process.close()
    result = CommandResult(code: code, output: output)
  except OSError as e:
    result = CommandResult(code: 1, output: e.msg)

proc infoCommand*(section: DashboardSection; row: seq[string]): string =
  if row.len == 0:
    return ""
  case section.title
  of "Projects":
    # [host, name, path, language] -- the host qualifies the name, since the same name can be a
    # different project on another machine.
    if row.len < 2: "" else: "project info " & quoteShell(row[0] & ":" & row[1])
  of "Machines":
    "machine info " & quoteShell(row[0])
  of "Templates":
    "template info " & quoteShell(row[0])
  of "Tasks":
    # [project, number, ...] -- a task is a number within its project.
    if row.len < 2: "" else: "todo show " & row[1] & " --project " & quoteShell(row[0])
  of "Skills":
    "skill show " & quoteShell(row[0])
  of "Agents":
    "agent show " & quoteShell(row[0])
  of "Docs":
    if row.len < 2: "" else: "doc show " & quoteShell(row[1]) & " --project " &
        quoteShell(row[0])
  of "Rules":
    if row.len >= 1 and row[0] notin [".claude", ".codex", ".gemini",
        "opencode", "muse", "magi"]:
      "rules show " & quoteShell(row[0])
    else:
      "rules show"
  of "Sync", "Rsync":
    "rsync info " & quoteShell(row[0])
  else:
    ""

proc taskCommand*(section: DashboardSection; row: seq[string];
    action: string): string =
  ## start, done or reopen the selected task.
  if section.title != "Tasks" or row.len < 2:
    return ""
  action & " " & row[1] & " --project " & quoteShell(row[0])

proc deleteCommand*(section: DashboardSection; row: seq[string]): string =
  if row.len == 0:
    return ""
  case section.title
  of "Projects":
    if row.len < 2: "" else: "project remove " & quoteShell(row[0] & ":" & row[1])
  of "Machines":
    "machine remove " & quoteShell(row[0])
  of "Templates":
    "template remove " & quoteShell(row[0])
  of "Tasks":
    if row.len < 2: "" else: "todo rm " & row[1] & " --project " & quoteShell(row[0])
  of "Skills":
    "skill delete " & quoteShell(row[0]) & " --yes"
  of "Agents":
    "agent delete " & quoteShell(row[0]) & " --yes"
  of "Docs":
    if row.len < 2: "" else: "doc rm " & quoteShell(row[1]) & " --project " &
        quoteShell(row[0])
  of "Sync", "Rsync":
    "rsync remove " & quoteShell(row[0])
  else:
    ""
