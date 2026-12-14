## NDJSON stdio RBSR adapter for `knot` (`desk _knot-adapter`) and thin `desk sync` shim.

import std/[base64, json, os, osproc, sha1, strutils]

import ../core/paths
import ../core/ui

const SupportedScopes = [
  "projects", "tasks", "plans", "docs", "rules", "agents", "skills", "templates"
]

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
  of "projects", "tasks", "plans", "docs":
    if scope == "projects": projectsDir(root)
    else: root / scope
  of "templates": templatesDir(root)
  of "agents": agentsDir(root)
  of "skills": skillsDir(root)
  of "rules": rulesDir(root)
  else: root / scope

proc collectManifest(scope: string): JsonNode =
  let dir = scopeDir(scope)
  var items = newJArray()
  if not dirExists(dir):
    return %*{"items": items}
  for path in walkDirRec(dir, yieldFilter = {pcFile}):
    let rel = relativePath(path, dir).replace("\\", "/")
    if not safeRelPath(rel):
      continue
    let raw = readFile(path)
    let h = ($secureHash(raw)).toLowerAscii()
    items.add(%*{"id": rel, "hash": h})
  %*{"items": items}

proc handleAdapterRequest(line: string): JsonNode =
  let req = parseJson(line)
  let op = req.getOrDefault("op").getStr()
  let scope = req.getOrDefault("scope").getStr()
  if scope notin SupportedScopes:
    return %*{"ok": false, "error": "unsupported scope: " & scope}

  case op
  of "manifest":
    collectManifest(scope)
  of "export":
    let id = req.getOrDefault("id").getStr()
    if not safeRelPath(id):
      return %*{"ok": false, "error": "invalid id"}
    let full = scopeDir(scope) / id
    if not fileExists(full):
      return %*{"ok": false, "error": "not found"}
    %*{"ok": true, "payload_b64": encode(readFile(full))}
  of "apply":
    let id = req.getOrDefault("id").getStr()
    if not safeRelPath(id):
      return %*{"ok": false, "error": "invalid id"}
    let del = req.getOrDefault("del").getBool(false)
    let full = scopeDir(scope) / id
    if del:
      if fileExists(full):
        removeFile(full)
    else:
      let raw = decode(req.getOrDefault("payload_b64").getStr())
      createDir(parentDir(full))
      writeFile(full, raw)
    %*{"ok": true}
  of "post_sync":
    %*{"ok": true}
  else:
    %*{"ok": false, "error": "unknown op: " & op}

proc handleSync*(args: seq[string]) =
  if getEnv("KNOT_PROTO") == "knot-rbsr/1":
    delEnv("KNOT_PROTO")
    for line in stdin.lines:
      let trimmed = line.strip()
      if trimmed.len == 0:
        continue
      try:
        echo $handleAdapterRequest(trimmed)
        flushFile(stdout)
      except CatchableError as e:
        echo $(%*{"ok": false, "error": e.msg})
        flushFile(stdout)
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
