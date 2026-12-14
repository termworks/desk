## Sandboxed temporary workspace helpers for desk tests.

import std/[os, osproc, streams, strtabs]

type
  TestEnv* = object
    root*: string
    home*: string
    dataDir*: string
    configDir*: string
    binPath*: string

proc deskBin*(): string =
  let candidate = getCurrentDir() / "desk"
  if fileExists(candidate): candidate
  else: parentDir(currentSourcePath()) / ".." / "desk"

proc newTestEnv*(tag: string): TestEnv =
  let base = getTempDir() / ("desk-test-" & tag & "-" & $getCurrentProcessId())
  if dirExists(base): removeDir(base)
  result = TestEnv(
    root: base,
    home: base / "home",
    dataDir: base / "data",
    configDir: base / "config",
    binPath: deskBin(),
  )
  createDir(result.home)
  createDir(result.dataDir)
  createDir(result.configDir)

proc cleanup*(env: TestEnv) =
  if env.root.len > 0 and dirExists(env.root):
    removeDir(env.root)

proc runDesk*(env: TestEnv; args: openArray[string]; cwd = "";
    extraEnv: openArray[(string, string)] = @[]): tuple[code: int;
        output: string] =
  var e = newStringTable(modeCaseSensitive)
  for k, v in envPairs():
    e[k] = v
  e["HOME"] = env.home
  e["DESK_DATA"] = env.dataDir
  e["XDG_CONFIG_HOME"] = env.configDir
  e["NO_COLOR"] = "1"
  for (k, v) in extraEnv:
    e[k] = v
  let workDir = if cwd.len > 0: cwd else: getCurrentDir()
  let p = startProcess(env.binPath, workingDir = workDir, args = @args,
      env = e, options = {poStdErrToStdOut})
  result.output = p.outputStream.readAll()
  result.code = p.waitForExit()
  p.close()
