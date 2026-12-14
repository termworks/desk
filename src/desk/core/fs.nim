## Atomic file I/O, path validation, git helpers, frontmatter, and timestamps.

import std/[json, os, osproc, strutils, times]

proc nowStamp*(): string =
  getTime().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc displayStamp*(value: string): string =
  if value.len == 0: "unknown"
  else: value.replace("T", " ").replace("Z", " UTC")

proc dateOnly*(value: string): string =
  if value.len >= 10: value[0 .. 9] else: value

proc noneIfEmpty*(value: string): string =
  if value.len == 0: "None" else: value

proc unknownIfEmpty*(value: string): string =
  if value.len == 0: "unknown" else: value

proc thisMachine*(): string =
  try:
    result = readFile("/proc/sys/kernel/hostname").strip()
  except IOError:
    result = getEnv("HOSTNAME").strip()

proc validName*(name: string): bool =
  if name.len == 0 or name.len > 100:
    return false
  for c in name:
    if c notin {'A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-'}:
      return false
  true

proc cleanRelPath*(path: string): string =
  var parts: seq[string]
  for seg in path.replace('\\', '/').split('/'):
    if seg.len == 0 or seg == ".":
      continue
    if seg == "..":
      raise newException(ValueError, "invalid relative path: " & path)
    parts.add(seg)
  if parts.len == 0:
    raise newException(ValueError, "empty relative path")
  parts.join("/")

proc atomicWriteFile*(path, content: string) =
  createDir(parentDir(path))
  let tmpPath = path & ".tmp." & $getCurrentProcessId()
  var file: File
  if not open(file, tmpPath, fmWrite):
    raise newException(IOError, "Unable to open temp file for write: " & tmpPath)
  try:
    file.write(content)
    file.flushFile()
    file.close()
    moveFile(tmpPath, path)
  except CatchableError:
    try: file.close()
    except CatchableError: discard
    if fileExists(tmpPath):
      removeFile(tmpPath)
    raise

proc ensureFile*(path, defaultContent: string) =
  createDir(parentDir(path))
  if (not fileExists(path)) or getFileSize(path) == 0:
    atomicWriteFile(path, defaultContent)

proc runGit*(dir: string; args: openArray[string]): tuple[output: string;
    exitCode: int] =
  var cmd = "GIT_TERMINAL_PROMPT=0 git -C " & quoteShell(dir)
  for a in args:
    cmd.add(" " & quoteShell(a))
  execCmdEx(cmd)

proc gitRemotes*(path: string): seq[tuple[name, url: string]] =
  if path.len == 0 or (not dirExists(path / ".git") and not fileExists(path / ".git")):
    return
  let (output, code) = runGit(path, ["remote", "-v"])
  if code != 0:
    return
  for line in output.splitLines():
    let fields = line.splitWhitespace()
    if fields.len >= 3 and fields[2] == "(fetch)":
      result.add((fields[0], fields[1]))

proc splitFrontmatter*(text: string): tuple[head, body: string;
    hasFront: bool] =
  let normalized = text.replace("\r\n", "\n")
  let lines = normalized.split('\n')
  if lines.len == 0 or lines[0].strip() != "---":
    return ("", normalized, false)
  for i in 1 ..< lines.len:
    if lines[i].strip() == "---":
      return (lines[1 ..< i].join("\n"), lines[i + 1 .. ^1].join("\n"), true)
  ("", normalized, false)

proc parseFrontmatter*(text: string): tuple[meta: JsonNode; body: string] =
  result.meta = newJObject()
  let (head, body, hasFront) = splitFrontmatter(text)
  result.body = body.strip(leading = false)
  if not hasFront:
    return
  for line in head.splitLines():
    let trimmed = line.strip()
    if trimmed.len == 0 or trimmed.startsWith("#"):
      continue
    let colon = trimmed.find(':')
    if colon <= 0:
      continue
    let key = trimmed[0 ..< colon].strip()
    var val = trimmed[colon + 1 .. ^1].strip()
    if val.len >= 2 and ((val[0] == '"' and val[^1] == '"') or
        (val[0] == '\'' and val[^1] == '\'')):
      val = val[1 ..< val.len - 1].replace("\\\"", "\"").replace("\\\\", "\\")
      result.meta[key] = %val
    elif val == "true":
      result.meta[key] = %true
    elif val == "false":
      result.meta[key] = %false
    else:
      try:
        result.meta[key] = %parseInt(val)
      except ValueError:
        result.meta[key] = %val

proc quoteYaml*(s: string): string =
  "\"" & s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ") & "\""

proc unquoteYaml*(s: string): string =
  let v = s.strip()
  if v.len >= 2 and ((v[0] == '"' and v[^1] == '"') or
      (v[0] == '\'' and v[^1] == '\'')):
    return v[1 ..< v.len - 1].replace("\\\"", "\"").replace("\\\\", "\\")
  v

proc openInEditor*(path, preferredEditor: string): bool =
  let chosen =
    if preferredEditor.len > 0: preferredEditor
    else:
      let envEd = getEnv("VISUAL", getEnv("EDITOR"))
      if envEd.len > 0: envEd else: "vi"
  execShellCmd(chosen & " " & quoteShell(path)) == 0
