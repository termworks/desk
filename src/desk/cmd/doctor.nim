## `desk doctor` — everything desk depends on, checked in one command.
##
## The point is not the checkmarks. It is that every failure names the command that fixes it: a
## diagnosis you have to go and interpret is a second problem, not a solution to the first.

import std/[json, os, osproc, streams, strutils]

import ../cliargs
import ../config
import ../machines/facts
import ../remote
import ../server
import ../ssh
import ../storage
import ../store/machines
import ../store/projects
import ../store/templates
import ../builtins/paths
import ../builtins/registry
import ../types
import ../util
import ../vault

type
  Verdict = enum
    vOk, vWarn, vFail

  Check = object
    name: string
    verdict: Verdict
    detail: string
    fix: string ## the command that makes it right, empty when there is nothing to do

proc mark(verdict: Verdict): string =
  case verdict
  of vOk: paint("✓", "32")
  of vWarn: paint("!", "33")
  of vFail: paint("✗", "31")

proc check(name: string; verdict: Verdict; detail = ""; fix = ""): Check =
  Check(name: name, verdict: verdict, detail: detail, fix: fix)

proc toolCheck(name, command, fix: string; required: bool): Check =
  let found = findExe(command)
  if found.len > 0:
    return check(name, vOk, found)
  check(name, if required: vFail else: vWarn, "not on $PATH", fix)

proc versionOf(command: string; args: seq[string]): string =
  ## First line only: every tool answers `--version` differently and most of them say too much.
  try:
    let process = startProcess(command, args = args,
        options = {poUsePath, poStdErrToStdOut})
    let output = process.outputStream.readAll()
    discard process.waitForExit()
    process.close()
    for line in output.splitLines():
      if line.strip().len > 0:
        return line.strip()
  except CatchableError:
    discard
  ""

proc toolChecks(): seq[Check] =
  result.add(toolCheck("nix", "nix",
      "install nix: https://nixos.org/download", required = false))
  result.add(toolCheck("oslo", "oslo",
      "install oslo: https://github.com/termworks/oslo", required = false))
  result.add(toolCheck("git", "git", "install git", required = true))
  result.add(toolCheck("rsync", "rsync",
      "install rsync — desk sync and machine push need it", required = false))
  result.add(toolCheck("ssh", "ssh", "install openssh", required = false))

  # git-flow and git-rel are what a generated project's `make release` calls, so their absence is
  # felt later rather than now -- which is exactly why it is worth saying now.
  result.add(toolCheck("git-flow", "git-flow",
      "install git-flow-next — new projects get main/develop from it",
      required = false))
  result.add(toolCheck("git-rel", "git-rel",
      "install git-rel — `make release` in a generated project calls it",
      required = false))

proc identityCheck(): Check =
  ## git-flow's first act in a new project is a commit, and a commit with no author fails with
  ## nothing but `exit status 128`.
  let email = execCmdEx("git config --get user.email").output.strip()
  let name = execCmdEx("git config --get user.name").output.strip()
  if email.len > 0 and name.len > 0:
    return check("git identity", vOk, name & " <" & email & ">")
  check("git identity", vWarn, "no user.name or user.email",
      "git config --global user.email you@example.com")

proc storeChecks(): seq[Check] =
  let root = dataRoot()
  if not dirExists(root):
    result.add(check("data directory", vFail, root & " does not exist", "desk init"))
    return
  result.add(check("data directory", vOk, root))

  # Each store is parsed rather than stat'd: a file that exists and does not parse is the failure
  # people actually hit, and it looks like everything is fine until something silently reads empty.
  try:
    let projects = parseProjects(ensureProjectsFile())
    result.add(check("projects.toml", vOk, $projects.len & " registered"))
  except CatchableError as err:
    result.add(check("projects.toml", vFail, err.msg, "check the file by hand"))
  try:
    let machines = parseMachines(ensureMachinesFile())
    result.add(check("machines.toml", vOk, $machines.len & " registered"))
  except CatchableError as err:
    result.add(check("machines.toml", vFail, err.msg, "check the file by hand"))
  try:
    let templates = parseTemplates(ensureTemplatesFile())
    result.add(check("templates.toml", vOk, $templates.len & " registered"))
  except CatchableError as err:
    result.add(check("templates.toml", vFail, err.msg,
        "check the file by hand"))

proc templateChecks(): seq[Check] =
  let roots = templateRoots()
  if roots.len == 0:
    return @[check("template roots", vFail, "no template tree is reachable",
        "run from a desk checkout, or `make configs` to install them")]
  result.add(check("template roots", vOk, $roots.len & ": " & roots.join(", ")))
  let specs = builtinSpecs()
  if specs.len == 0:
    result.add(check("templates", vWarn, "the roots declare nothing",
        "check template.lua in each template directory"))
  else:
    var unavailable: seq[string]
    for spec in specs:
      if not builtinTemplateAvailable(spec):
        unavailable.add(spec.name)
    if unavailable.len == 0:
      result.add(check("templates", vOk, $specs.len & " usable"))
    else:
      result.add(check("templates", vWarn,
          $specs.len & " declared, missing files: " & unavailable.join(", "),
          "the manifest names a directory that is not there"))

proc envCheck(): Check =
  ## The direnv-style loader only does anything once the shell hook is installed, and nothing about
  ## a project that silently never loads says so.
  let shell = getEnv("SHELL").extractFilename()
  if getEnv("DESK_ENV_ACTIVE").len > 0 or getEnv("__desk_env_loaded").len > 0 or
      getEnv("DESK_DIFF").len > 0:
    return check("env hook", vOk, "loaded in this shell")
  check("env hook", vWarn, "not loaded in this shell",
      "add to your rc: eval \"$(desk env hook " &
      (if shell.len > 0: shell else: "bash") & ")\"")

proc configChecks(): seq[Check] =
  if configDisabled():
    return @[check("lua config", vOk, "disabled (--no-config)")]
  let cfg = appConfig()
  if cfg.configPath.len > 0:
    var detail = cfg.configPath
    if cfg.loadedPlugins.len > 0:
      detail.add(" (" & $cfg.loadedPlugins.len & " plugins)")
    result.add(check("lua config", vOk, detail))
  else:
    result.add(check("lua config", vOk, "none (" & userConfigFile() & ")"))
  if cfg.decor.exec.len > 0:
    let bin = cfg.decor.exec.splitWhitespace()[0]
    if findExe(bin).len > 0:
      result.add(check("tui decor", vOk, cfg.decor.exec))
    else:
      result.add(check("tui decor", vWarn, bin & " not on $PATH",
          "install " & bin & " or clear desk.tui.decor.exec"))

proc machineChecks(timeoutMs: int; probe: bool): seq[Check] =
  let machines = mergeMachines(parseMachines(ensureMachinesFile()))
  if machines.len == 0:
    return @[check("machines", vOk, "none registered")]
  if not probe:
    return @[check("machines", vOk, $machines.len & " registered",
        "desk doctor --machines to check they answer")]

  # Every machine at once, and with a deadline: a doctor that hangs on one unreachable host is a
  # doctor nobody runs twice.
  let results = runOn(targetsFor(machines), "true", timeoutMs)
  for r in sortedByName(results):
    if r.exitCode == 0:
      result.add(check("machine " & r.machine, vOk, "answers"))
    else:
      result.add(check("machine " & r.machine, vWarn,
          r.output.strip().splitLines()[^1], "desk machine check " & r.machine & " --ssh"))

proc agentChecks(): seq[Check] =
  var tools: seq[string]
  for (key, _) in ToolHomes:
    if toolInstalled(key):
      tools.add(key)
  if tools.len == 0:
    result.add(check("coding tools", vWarn, "none detected",
        "install claude, opencode, codex, gemini, muse, or magi"))
  else:
    result.add(check("coding tools", vOk, tools.join(", ")))

  let root = serverSkillsRoot()
  var skills: seq[string]
  if dirExists(root):
    for kind, path in walkDir(root):
      if kind == pcDir and not extractFilename(path).startsWith("."):
        skills.add(extractFilename(path))
  if skills.len == 0:
    result.add(check("skills", vWarn, "none pulled yet", "desk sync"))
    return
  var blocked: seq[string]
  var missing = 0
  for target in skillTargets():
    for name in skills:
      let entry = target / name
      if symlinkExists(entry):
        if expandSymlink(entry) != root / name:
          inc missing
      elif dirExists(entry) or fileExists(entry):
        blocked.add(entry.replace(getHomeDir(), "~/"))
      else:
        inc missing
  if blocked.len > 0:
    result.add(check("skills", vWarn, $skills.len & " skills, " & $blocked.len &
        " blocked by real folders: " & blocked[0],
        "remove the local folder and run `desk skill link`"))
  elif missing > 0:
    result.add(check("skills", vWarn, $skills.len & " skills, " & $missing &
        " links missing", "desk skill link"))
  else:
    result.add(check("skills", vOk, $skills.len & " linked across " &
        $skillTargets().len & " targets"))

proc backendChecks(probe: bool): seq[Check] =
  let cfg = loadServer()
  if cfg.configured:
    if probe:
      try:
        let found = cfg.request("GET", "/api/projects", timeout = 5)
        result.add(check("server", vOk, cfg.host & " (" & $found.len & " projects)"))
      except CatchableError as err:
        result.add(check("server", vFail, cfg.host & ": " & err.msg,
            "desk server status"))
    else:
      result.add(check("server", vOk, cfg.host,
          "desk doctor --remote to probe"))
  elif vaultConfigured():
    result.add(check("vault", vOk, vaultRoot()))
  else:
    result.add(check("backend", vWarn, "no git vault or desk server configured",
        "desk init --git URL  or  desk server login URL"))

proc handleDoctor*(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    echo """Usage: desk doctor [--machines|--remote] [--timeout MS]

Check tools, git identity, vault/server backend, coding agent links, templates, and machines."""
    return
  let probe = popFlag(args, ["--machines", "--remote"])
  let timeoutValue = popValue(args, ["--timeout"], "5000")
  rejectUnknownOptions(args)
  var timeoutMs = 5000
  try:
    timeoutMs = parseInt(timeoutValue)
  except ValueError:
    die("Invalid timeout: " & timeoutValue, 2)

  var checks: seq[Check]
  checks.add(check("desk", vOk, getAppFilename()))
  checks.add(toolChecks())
  checks.add(identityCheck())
  checks.add(backendChecks(probe))
  checks.add(agentChecks())
  checks.add(storeChecks())
  checks.add(configChecks())
  checks.add(templateChecks())
  checks.add(envCheck())
  checks.add(machineChecks(timeoutMs, probe))

  var failed, warned = 0
  for c in checks:
    var line = " " & mark(c.verdict) & " " & c.name
    if c.detail.len > 0:
      line.add(repeat(" ", max(1, 18 - c.name.len)) & paint(c.detail, "37"))
    echo line
    if c.verdict != vOk and c.fix.len > 0:
      echo "     " & paint("→ " & c.fix, "36")
    if c.verdict == vFail: failed.inc
    elif c.verdict == vWarn: warned.inc

  echo ""
  if failed == 0 and warned == 0:
    echo paint("Everything checks out.", "32")
  else:
    echo $failed & " failed, " & $warned & " to look at"
  quit(if failed > 0: 1 else: 0)
