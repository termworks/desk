## Pure KNOT_PIPE_FD peer-to-peer sync for `desk sync` over `knot` QUIC pipes.

import std/[base64, json, os, osproc, posix, sha1, strutils, tables, times]

import ../core/paths
import ../core/ui

const SupportedScopes = [
  "projects", "tasks", "plans", "docs", "rules", "agents", "skills", "templates"
]

type
  FileEntry = object
    scope: string
    id: string
    hash: string
    mtime: int64

proc safeRelPath(rel: string): bool =
  if rel.len == 0 or rel.startsWith("/") or rel.startsWith("\\"):
    return false
  for seg in rel.split({'/', '\\'}):
    if seg == ".." or seg == "." or seg.len == 0:
      return false
  true

proc scopeDir(scope: string): string =
  let root = ensureStoreLayout()
  case scope
  of "projects": projectsDir(root)
  of "templates": templatesDir(root)
  of "agents": agentsDir(root)
  of "skills": skillsDir(root)
  of "rules": rulesDir(root)
  else: root / scope

proc writeAllFd(fd: cint; data: openArray[byte]): bool =
  var off = 0
  while off < data.len:
    let n = posix.write(fd, unsafeAddr data[off], data.len - off)
    if n < 0:
      if errno == EINTR: continue
      return false
    if n == 0: return false
    off += n
  true

proc readExactFd(fd: cint; dst: var openArray[byte]): bool =
  var off = 0
  while off < dst.len:
    let n = posix.read(fd, addr dst[off], dst.len - off)
    if n < 0:
      if errno == EINTR: continue
      return false
    if n == 0: return false
    off += n
  true

proc sendFrame(fd: cint; payload: string): bool =
  var hdr: array[4, byte]
  let n = uint32(payload.len)
  hdr[0] = byte((n shr 24) and 0xff'u32)
  hdr[1] = byte((n shr 16) and 0xff'u32)
  hdr[2] = byte((n shr 8) and 0xff'u32)
  hdr[3] = byte(n and 0xff'u32)
  if not writeAllFd(fd, hdr): return false
  if payload.len == 0: return true
  writeAllFd(fd, payload.toOpenArrayByte(0, payload.high))

proc recvFrame(fd: cint; outMsg: var string): bool =
  var hdr: array[4, byte]
  if not readExactFd(fd, hdr): return false
  let size = (uint32(hdr[0]) shl 24) or (uint32(hdr[1]) shl 16) or
             (uint32(hdr[2]) shl 8) or uint32(hdr[3])
  if size > 32'u32 * 1024'u32 * 1024'u32: return false
  outMsg = newString(int(size))
  if size == 0: return true
  readExactFd(fd, outMsg.toOpenArrayByte(0, outMsg.high))

proc activeScopes(): seq[string] =
  let raw = getEnv("KNOT_SCOPES").strip()
  if raw.len == 0:
    return @SupportedScopes
  for part in raw.split(','):
    let s = part.strip()
    if s in SupportedScopes and s notin result:
      result.add(s)
  if result.len == 0:
    result = @SupportedScopes

proc collectLocalFiles(scopes: seq[string]): Table[string, FileEntry] =
  result = initTable[string, FileEntry]()
  for scope in scopes:
    let dir = scopeDir(scope)
    if not dirExists(dir):
      continue
    for path in walkDirRec(dir, yieldFilter = {pcFile}):
      let rel = relativePath(path, dir).replace("\\", "/")
      if not safeRelPath(rel):
        continue
      let raw = readFile(path)
      let h = ($secureHash(raw)).toLowerAscii()
      let mt = getLastModificationTime(path).toUnix()
      result[scope & "/" & rel] = FileEntry(scope: scope, id: rel, hash: h, mtime: mt)

proc runPipeServer(fd: cint; scopes: seq[string]) =
  let local = collectLocalFiles(scopes)
  var items = newJArray()
  for _, e in local:
    items.add(%*{"scope": e.scope, "id": e.id, "hash": e.hash,
        "mtime": e.mtime})
  if not sendFrame(fd, $(%*{"op": "manifest", "items": items})):
    return

  var raw: string
  while recvFrame(fd, raw):
    let req = parseJson(raw)
    let op = req.getOrDefault("op").getStr()
    case op
    of "get":
      let scope = req.getOrDefault("scope").getStr()
      let id = req.getOrDefault("id").getStr()
      if scope notin SupportedScopes or not safeRelPath(id):
        discard sendFrame(fd, $(%*{"ok": false, "error": "invalid path"}))
        continue
      let full = scopeDir(scope) / id
      if not fileExists(full):
        discard sendFrame(fd, $(%*{"ok": false, "error": "not found"}))
        continue
      let data = readFile(full)
      let mt = getLastModificationTime(full).toUnix()
      discard sendFrame(fd, $(%*{"ok": true, "mtime": mt, "data_b64": encode(data)}))
    of "put":
      let scope = req.getOrDefault("scope").getStr()
      let id = req.getOrDefault("id").getStr()
      if scope notin SupportedScopes or not safeRelPath(id):
        discard sendFrame(fd, $(%*{"ok": false, "error": "invalid path"}))
        continue
      let data = decode(req.getOrDefault("data_b64").getStr())
      let full = scopeDir(scope) / id
      createDir(parentDir(full))
      writeFile(full, data)
      discard sendFrame(fd, $(%*{"ok": true}))
    of "done":
      discard sendFrame(fd, $(%*{"ok": true}))
      break
    else:
      discard sendFrame(fd, $(%*{"ok": false, "error": "unknown op"}))

proc runPipeClient(fd: cint; scopes: seq[string]) =
  let dirEnv = getEnv("KNOT_DIRECTION", "both").toLowerAscii()
  let allowPull = dirEnv == "both" or dirEnv == "pull"
  let allowPush = dirEnv == "both" or dirEnv == "push"
  let dryRun = getEnv("KNOT_DRY_RUN", "0") == "1"

  var raw: string
  if not recvFrame(fd, raw):
    die("desk pipe sync: failed reading peer manifest", 1)
  let msg = parseJson(raw)
  var remote = initTable[string, FileEntry]()
  for item in msg.getOrDefault("items"):
    let sc = item.getOrDefault("scope").getStr()
    let id = item.getOrDefault("id").getStr()
    if sc in SupportedScopes and safeRelPath(id):
      remote[sc & "/" & id] = FileEntry(
        scope: sc,
        id: id,
        hash: item.getOrDefault("hash").getStr(),
        mtime: item.getOrDefault("mtime").getBiggestInt(),
      )

  let local = collectLocalFiles(scopes)
  var pulled = 0
  var pushed = 0

  if allowPull:
    for key, rem in remote:
      let needPull =
        if not local.hasKey(key): true
        else: local[key].hash != rem.hash and rem.mtime > local[key].mtime
      if not needPull: continue
      if dryRun:
        inc pulled
        continue
      if not sendFrame(fd, $(%*{"op": "get", "scope": rem.scope,
          "id": rem.id})):
        break
      var respRaw: string
      if not recvFrame(fd, respRaw): break
      let resp = parseJson(respRaw)
      if resp.getOrDefault("ok").getBool(false):
        let full = scopeDir(rem.scope) / rem.id
        createDir(parentDir(full))
        writeFile(full, decode(resp.getOrDefault("data_b64").getStr()))
        inc pulled

  if allowPush:
    for key, loc in local:
      let needPush =
        if not remote.hasKey(key): true
        else: remote[key].hash != loc.hash and loc.mtime >= remote[key].mtime
      if not needPush: continue
      if dryRun:
        inc pushed
        continue
      let full = scopeDir(loc.scope) / loc.id
      let payload = encode(readFile(full))
      if not sendFrame(fd, $(%*{"op": "put", "scope": loc.scope, "id": loc.id,
          "mtime": loc.mtime, "data_b64": payload})):
        break
      var respRaw: string
      if not recvFrame(fd, respRaw): break
      let resp = parseJson(respRaw)
      if resp.getOrDefault("ok").getBool(false):
        inc pushed

  discard sendFrame(fd, $(%*{"op": "done"}))
  var ack: string
  discard recvFrame(fd, ack)

  let tag = if dryRun: " (dry-run)" else: ""
  echo "  desk: +" & $pulled & " pulled, ↑" & $pushed & " pushed" & tag

proc handleSync*(args: seq[string]) =
  if getEnv("KNOT_PROTO") == "knot-pipe/1":
    let side = getEnv("KNOT_SIDE", "client")
    let fdStr = getEnv("KNOT_PIPE_FD", "")
    delEnv("KNOT_PROTO")
    delEnv("KNOT_PIPE_FD")
    delEnv("KNOT_SIDE")
    let fd = if fdStr.len > 0: cint(parseInt(fdStr)) else: cint(-1)
    if fd < 3:
      die("desk pipe sync requires KNOT_PIPE_FD >= 3", 1)
    let scopes = activeScopes()
    if side == "server":
      runPipeServer(fd, scopes)
    else:
      runPipeClient(fd, scopes)
    return

  let knotBin = findExe("knot")
  if knotBin.len == 0:
    die("`knot` binary not found on PATH — install knot to sync desk", 1)
  var cmdArgs = @["sync", "desk"]
  for a in args:
    cmdArgs.add(a)
  let code = execCmd(quoteShellCommand(@[knotBin] & cmdArgs))
  if code != 0:
    quit(code)
