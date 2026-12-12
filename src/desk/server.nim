## The client of a desk server (desk.bresilla.com): projects, their tasks and plans, and the
## templates projects are made from, over its JSON /api with a token made on its settings page.
##
## Requests go through curl rather than Nim's httpclient: the release binary is static musl and
## links no TLS library, and curl is on every machine this runs on.

import std/[base64, json, os, osproc, streams, strutils, times, uri]

import ./config
import ./storage
import ./types
import ./vault

type
  ServerConfig* = object
    url*: string
    token*: string

  ServerError* = object of CatchableError

proc serverConfigPath*(): string =
  dataRoot() / "server.json"

proc loadServer*(): ServerConfig =
  ## Saved login, overridden by desk.server.* and DESK_SERVER/DESK_TOKEN.
  let path = serverConfigPath()
  if fileExists(path):
    try:
      let node = parseFile(path)
      result.url = node{"url"}.getStr()
      result.token = node{"token"}.getStr()
    except CatchableError:
      discard
  let cfg = appConfig()
  if cfg.serverUrl.len > 0:
    result.url = cfg.serverUrl
  if cfg.serverToken.len > 0:
    result.token = cfg.serverToken
  if getEnv("DESK_SERVER").len > 0:
    result.url = getEnv("DESK_SERVER")
  if getEnv("DESK_TOKEN").len > 0:
    result.token = getEnv("DESK_TOKEN")
  result.url = result.url.strip(chars = {'/', ' '}, leading = false)

proc saveServer*(config: ServerConfig) =
  let path = serverConfigPath()
  writeFile(path, $(%*{"url": config.url, "token": config.token}) & "\n")
  setFilePermissions(path, {fpUserRead, fpUserWrite})

proc configured*(config: ServerConfig): bool =
  config.url.len > 0 and config.token.len > 0

proc backendConfigured*(): bool =
  loadServer().configured or vaultConfigured()

proc host*(config: ServerConfig): string =
  parseUri(config.url).hostname

proc backendHost*(): string =
  let cfg = loadServer()
  if cfg.configured: cfg.host else: "vault"

proc quoteConfig(value: string): string =
  "\"" & value.replace("\\", "\\\\").replace("\"", "\\\"") & "\""

proc thisMachine*(): string =
  ## This machine's name, as the server lists where a project is checked out and which machine
  ## last used a token.
  try:
    result = readFile("/proc/sys/kernel/hostname").strip()
  except IOError:
    result = getEnv("HOSTNAME")

# The coding tools desk writes agents and rules for: where each keeps its files, and the
# programs that mean it is installed.
const ToolHomes* = [("claude", ".claude"), ("opencode", ".config/opencode"),
    ("gemini", ".gemini"), ("codex", ".codex"), ("muse", ".config/muse"),
    ("magi", ".config/magi")]
const ToolPrograms = [("claude", "claude"), ("opencode", "opencode opencode2"),
    ("gemini", "gemini agy antigravity"), ("codex", "codex"), ("muse", "muse"),
    ("magi", "magi")]

proc toolHome*(target: string): string =
  for (key, dir) in ToolHomes:
    if key == target:
      return getHomeDir() / dir

proc toolInstalled*(target: string): bool =
  ## True when tool is configured in desk.agents.tools (or detected locally if unset).
  let allowed = appConfig().agentTools
  if allowed.len > 0:
    return target in allowed
  if toolHome(target).len > 0 and dirExists(toolHome(target)):
    return true
  for (key, programs) in ToolPrograms:
    if key == target:
      for program in programs.splitWhitespace():
        if findExe(program).len > 0:
          return true

proc request*(config: ServerConfig; meth, path: string; body: JsonNode = nil;
    timeout = 30): JsonNode =
  ## One call to the server's API. The token goes to curl on stdin, so it is never in argv.
  if not config.configured:
    raise newException(ServerError, "not logged in to a desk server; run `desk server login URL --token TOKEN`")
  var args = @["-sS", "-X", meth, "--max-time", $timeout, "-K", "-", "-w", "\n%{http_code}",
               "-H", "Accept: application/json", "-H", "X-Desk-Machine: " &
               thisMachine()]
  var bodyFile = ""
  if body != nil:
    bodyFile = getTempDir() / ("desk-request-" & $getCurrentProcessId() & ".json")
    writeFile(bodyFile, $body)
    args.add(@["-H", "Content-Type: application/json", "--data-binary", "@" & bodyFile])
  let process = startProcess("curl", args = args, options = {poUsePath,
      poStdErrToStdOut})
  try:
    let input = process.inputStream()
    input.write("header = " & quoteConfig("Authorization: Bearer " &
        config.token) & "\n")
    input.write("url = " & quoteConfig(config.url & path) & "\n")
    input.close()
    let output = process.outputStream().readAll()
    let exitCode = process.waitForExit()
    if exitCode != 0:
      raise newException(ServerError, "could not reach " & config.url & ": " &
          output.strip())
    let cut = output.rfind('\n')
    let code = output[cut + 1 .. ^1].strip()
    let text = if cut > 0: output[0 ..< cut] else: ""
    var parsed: JsonNode = newJNull()
    if text.strip().len > 0:
      try:
        parsed = parseJson(text)
      except CatchableError:
        raise newException(ServerError, config.url & " answered " & code & " with something that is not JSON")
    if not code.startsWith("2"):
      let said = if parsed.kind == JObject: parsed{"error"}.getStr() else: ""
      raise newException(ServerError, (if said.len > 0: said else: config.url &
          " answered " & code))
    parsed
  finally:
    process.close()
    if bodyFile.len > 0:
      removeFile(bodyFile)

proc api*(path: string; meth = "GET"; body: JsonNode = nil): JsonNode =
  let cfg = loadServer()
  if cfg.configured:
    return cfg.request(meth, "/api" & path, body)
  if vaultConfigured():
    try:
      return vaultApi(path, meth, body)
    except VaultError as err:
      raise newException(ServerError, err.msg)
  raise newException(ServerError,
      "not logged in to a desk server and no git vault initialized; run `desk init --git URL` or `desk server login URL --token TOKEN`")

proc enc*(part: string): string =
  encodeUrl(part, usePlus = false)

# --- Projects ------------------------------------------------------------------------------

proc gitRemotes*(path: string): seq[tuple[name, url: string]] =
  ## A checkout's remotes, the fetch side of each, in the order git lists them.
  if path.len == 0 or not dirExists(path / ".git") and not fileExists(path / ".git"):
    return
  let (output, code) = execCmdEx("git -C " & quoteShell(path) & " remote -v")
  if code != 0:
    return
  for line in output.splitLines():
    let fields = line.splitWhitespace()
    if fields.len >= 3 and fields[2] == "(fetch)":
      result.add((fields[0], fields[1]))

proc projectPayload*(project: Project): JsonNode =
  result = %*{"name": project.name}
  if project.namespace.len > 0 and project.namespace != "default":
    result["namespace"] = %project.namespace
  if project.description.len > 0:
    result["description"] = %project.description
  if project.language.len > 0:
    result["language"] = %project.language
  if project.tags.len > 0:
    result["tags"] = %project.tags
  if project.path.len > 0:
    let machine = if project.machine.len > 0: project.machine else: thisMachine()
    if machine.len > 0:
      result["checkout"] = %*{"machine": machine, "path": project.path}
  if project.machine.len == 0:
    let remotes = gitRemotes(project.path)
    if remotes.len > 0:
      var list = newJArray()
      for remote in remotes:
        list.add(%*{"name": remote.name, "url": remote.url})
      result["remotes"] = list

proc registerProjects*(projects: openArray[Project]; quiet = false) =
  ## Register projects on the desk server or git vault when configured.
  if not backendConfigured():
    return
  let target = backendHost()
  var done = 0
  for project in projects:
    try:
      discard api("/projects", "POST", projectPayload(project))
      inc done
    except ServerError as error:
      stderr.writeLine("desk: could not register '" & project.name & "' on " &
          target & ": " & error.msg)
  if done > 0 and not quiet:
    echo "Registered " & (if done == 1: "'" & projects[0].name &
        "'" else: $done & " projects") & " on " & target

proc registerProject*(project: Project; quiet = false) =
  registerProjects([project], quiet)

# --- Templates and skills ------------------------------------------------------------------
# Both are folders of files the server keeps (`plural` is "templates" or "skills"), mirrored
# here into one folder each.

proc serverRoot*(plural: string): string =
  dataRoot() / "server" / plural

proc serverTemplatesRoot*(): string =
  ## Where pulled templates live: one more template root, the most specific one.
  serverRoot("templates")

proc serverSkillsRoot*(): string =
  serverRoot("skills")

proc pullStatePath(plural: string): string =
  dataRoot() / "server" / (plural & ".json")

proc readPullState(plural: string): JsonNode =
  try:
    result = parseFile(pullStatePath(plural))
  except CatchableError:
    result = %*{"pulled": 0, "hashes": {}}

proc writeBundle*(full: JsonNode; dir: string) =
  ## A template or skill as the API sends it, written out as the folder it is.
  removeDir(dir)
  createDir(dir)
  for file in full["files"]:
    let rel = file["path"].getStr()
    if rel.len == 0 or rel.startsWith("/") or ".." in rel.split('/'):
      continue
    let target = dir / rel
    createDir(parentDir(target))
    writeFile(target, base64.decode(file["data"].getStr()))
    let mode = file{"mode"}.getInt(0o644)
    var perms = {fpUserRead, fpUserWrite, fpGroupRead, fpOthersRead}
    if (mode and 0o111) != 0:
      perms.incl({fpUserExec, fpGroupExec, fpOthersExec})
    setFilePermissions(target, perms)

proc getBundle*(plural, name: string): JsonNode =
  api("/" & plural & "/" & enc(name))

proc listBundles*(plural: string): JsonNode =
  api("/" & plural)

proc deleteBundle*(plural, name: string) =
  discard api("/" & plural & "/" & enc(name), "DELETE")

proc pullBundles*(plural: string; force = false): tuple[changed, removed, kept: int] =
  ## Mirror templates or skills from the server or vault into the local server root.
  let listing = api("/" & plural)
  let root = serverRoot(plural)
  createDir(root)
  var state = readPullState(plural)
  let previous = state{"hashes"}
  var hashes = newJObject()
  var wanted: seq[string]
  for entry in listing:
    let name = entry["name"].getStr()
    let hash = entry["hash"].getStr()
    if name.len == 0 or name.contains('/') or name.startsWith("."):
      continue
    wanted.add(name)
    hashes[name] = %hash
    if not force and previous != nil and previous{name}.getStr() == hash and
        dirExists(root / name):
      inc result.kept
      continue
    let full = api("/" & plural & "/" & enc(name))
    let staging = root / ("." & name & ".new")
    writeBundle(full, staging)
    removeDir(root / name)
    moveDir(staging, root / name)
    inc result.changed
  for kind, path in walkDir(root):
    let name = extractFilename(path)
    if kind == pcDir and not name.startsWith(".") and name notin wanted:
      removeDir(path)
      inc result.removed
  state["hashes"] = hashes
  state["pulled"] = %getTime().toUnix()
  writeFile(pullStatePath(plural), $state)

proc pullTemplates*(force = false): tuple[changed, removed, kept: int] =
  pullBundles("templates", force)

proc pullIfStale*(maxAge = 600) =
  ## Keep the pulled templates fresh without making every command wait on the network.
  if not backendConfigured() or getEnv("DESK_TEMPLATE_DIR").len > 0:
    return
  let last = readPullState("templates"){"pulled"}.getBiggestInt(0)
  if getTime().toUnix() - last < maxAge:
    return
  try:
    discard pullTemplates()
  except CatchableError as error:
    stderr.writeLine("desk: templates not refreshed from " & backendHost() &
        ": " & error.msg)

proc bundlePayloadFiles*(dir: string; relFiles: openArray[string]): JsonNode =
  ## Selected files under a bundle folder, encoded for the server API.
  var files = newJArray()
  for rel in relFiles:
    let clean = rel.replace('\\', '/').strip(chars = {'/'})
    if clean.len == 0 or ".." in clean.split('/'):
      continue
    let full = dir / clean
    if symlinkExists(full) or not fileExists(full):
      continue
    var mode = 0o644
    if fpUserExec in getFilePermissions(full):
      mode = 0o755
    files.add(%*{"path": clean, "mode": mode, "data": base64.encode(
        readFile(full))})
  %*{"files": files}

proc templatePayload*(dir: string): JsonNode =
  ## Every file under a template or skill folder, as the server stores them.
  var rels: seq[string]
  for rel in walkDirRec(dir, relative = true, skipSpecial = true):
    let full = dir / rel
    if symlinkExists(full):
      continue
    let parts = rel.split(DirSep)
    if ".git" in parts:
      continue
    rels.add(parts.join("/"))
  bundlePayloadFiles(dir, rels)

proc pushBundle*(plural, name, dir: string): JsonNode =
  api("/" & plural & "/" & enc(name), "PUT", templatePayload(dir))

proc pushBundleFiles*(plural, name, dir: string;
    relFiles: openArray[string]): JsonNode =
  api("/" & plural & "/" & enc(name), "PUT", bundlePayloadFiles(dir, relFiles))

proc pushTemplate*(name, dir: string): JsonNode =
  pushBundle("templates", name, dir)

# --- Skills in the agents' folders ---------------------------------------------------------

proc skillTargets*(): seq[string] =
  ## Target skill folders: DESK_SKILL_TARGETS > desk.skills.targets > defaults.
  let fromEnv = getEnv("DESK_SKILL_TARGETS")
  if fromEnv.len > 0:
    for part in fromEnv.split(':'):
      if part.strip().len > 0:
        result.add(expandTilde(part.strip()))
    return
  let fromLua = appConfig().skillTargets
  if fromLua.len > 0:
    return fromLua
  let home = getHomeDir()
  @[home / ".claude" / "skills", home / ".codex" / "skills",
    home / ".agents" / "skills", home / ".config" / "magi" / "skills"]

proc linkSkills*(): tuple[linked, removed: int; skipped: seq[string]] =
  ## Every pulled skill linked into every agent folder. A link that points elsewhere (an older
  ## tool's) is taken over; a real folder of the same name is somebody's own and left alone. Links
  ## into the pulled skills whose skill is gone are removed.
  let root = serverSkillsRoot()
  var names: seq[string]
  if dirExists(root):
    for kind, path in walkDir(root):
      if kind == pcDir and not extractFilename(path).startsWith("."):
        names.add(extractFilename(path))
  for target in skillTargets():
    createDir(target)
    for name in names:
      let entry = target / name
      let source = root / name
      if symlinkExists(entry):
        if expandSymlink(entry) == source:
          continue
        removeFile(entry)
      elif fileExists(entry) or dirExists(entry):
        result.skipped.add(entry)
        continue
      createSymlink(source, entry)
      inc result.linked
    let oldWorkRoot = parentDir(dataRoot()) / "work" / "server" / "skills"
    for kind, path in walkDir(target):
      if kind in {pcLinkToDir, pcLinkToFile}:
        let points = expandSymlink(path)
        let ours = points.startsWith(root & DirSep) or
            points.startsWith(oldWorkRoot & DirSep)
        if ours and extractFilename(path) notin names:
          removeFile(path)
          inc result.removed

# --- Tasks and plans -----------------------------------------------------------------------

proc projectTasks*(project: string; state = ""): JsonNode =
  api("/projects/" & enc(project) & "/tasks" & (if state.len > 0: "?state=" &
      enc(state) else: ""))

proc allTasks*(state = ""): JsonNode =
  api("/tasks" & (if state.len > 0: "?state=" & enc(state) else: ""))

proc addTask*(project, text: string; fields: JsonNode = nil): JsonNode =
  var body = if fields == nil: newJObject() else: fields
  body["quick"] = %text
  api("/projects/" & enc(project) & "/tasks", "POST", body)

proc changeTask*(project: string; number: int; fields: JsonNode): JsonNode =
  api("/projects/" & enc(project) & "/tasks/" & $number, "PATCH", fields)

proc removeTask*(project: string; number: int) =
  discard api("/projects/" & enc(project) & "/tasks/" & $number, "DELETE")

proc getTask*(project: string; number: int): JsonNode =
  api("/projects/" & enc(project) & "/tasks/" & $number)

proc projectPlans*(project: string): JsonNode =
  api("/projects/" & enc(project) & "/plans")

proc getPlan*(project: string; number: int): JsonNode =
  api("/projects/" & enc(project) & "/plans/" & $number)

proc addPlan*(project, title, notes: string): JsonNode =
  api("/projects/" & enc(project) & "/plans", "POST", %*{"title": title,
      "notes": notes})

proc changePlan*(project: string; number: int; fields: JsonNode): JsonNode =
  api("/projects/" & enc(project) & "/plans/" & $number, "PATCH", fields)

proc removePlan*(project: string; number: int) =
  discard api("/projects/" & enc(project) & "/plans/" & $number, "DELETE")

proc serverProject*(project: string): JsonNode =
  api("/projects/" & enc(project))

proc serverProjects*(): JsonNode =
  api("/projects")
