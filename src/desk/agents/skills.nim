## Skill store, direct symlinking into coding tools, and git/path skill installation.

import std/[algorithm, json, os, osproc, sets, strutils, uri]

import ../core/fs
import ../core/paths
import ./tools

type
  SkillSourceKind* = enum
    sskPath, sskGit

  SkillSource* = object
    kind*: SkillSourceKind
    url*: string
    path*: string
    gitRef*: string
    subpath*: string
    repoName*: string

  SkillFile* = object
    relPath*: string
    fullPath*: string
    size*: int64

  DiscoveredSkill* = object
    name*: string
    relDir*: string
    fullDir*: string
    description*: string
    files*: seq[SkillFile]
    existsLocally*: bool

  SelectedSkill* = object
    name*: string
    baseDir*: string
    relFiles*: seq[string]

  SkillInfo* = object
    name*: string
    dir*: string
    description*: string
    fileCount*: int
    linkedTools*: seq[string]

  SkillInstallError* = object of CatchableError

const
  StarterSkill* = """---
name: $name
description: $description
---

# $name

Describe what this skill does and the steps an agent follows when using it.
"""
  SkipDirs = [".git", "node_modules", ".venv", "__pycache__", "target",
      "dist", "build"]

proc sanitizeSkillName*(raw: string): string =
  var outStr = ""
  for c in raw.strip():
    if c in {'A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-'}:
      outStr.add(c)
    elif outStr.len == 0 or outStr[^1] != '-':
      outStr.add('-')
  outStr = outStr.strip(chars = {'-', '.'})
  if outStr.len > 100: outStr = outStr[0 ..< 100]
  if outStr in ["", "new", "import"]: outStr = "skill"
  outStr

proc frontmatterField*(text, fieldName: string): string =
  let (head, _, hasFront) = splitFrontmatter(text)
  if not hasFront: return ""
  let lines = head.splitLines()
  let prefix = fieldName & ":"
  for i, line in lines:
    if line.startsWith(prefix):
      var value = line[prefix.len .. ^1].strip()
      if value in ["", ">", "|", ">-", "|-"]:
        var parts: seq[string]
        for j in i + 1 ..< lines.len:
          let follow = lines[j]
          if follow.strip().len > 0 and not follow.startsWith(" ") and
              not follow.startsWith("\t"):
            break
          if follow.strip().len > 0:
            parts.add(follow.strip())
        value = parts.join(" ")
      return value.strip(chars = {'\'', '"'})
  ""

proc formatBytes*(n: int64): string =
  if n < 1024: return $n & " B"
  if n < 1024 * 1024: return formatFloat(float(n) / 1024.0, ffDecimal, 1) & " KB"
  formatFloat(float(n) / (1024.0 * 1024.0), ffDecimal, 1) & " MB"

# --- Store & direct symlinking ------------------------------------------------

proc listSkills*(root = ""): seq[SkillInfo] =
  let base = skillsDir(root)
  if not dirExists(base):
    return
  let targets = skillTargets()
  var names: seq[string]
  for kind, path in walkDir(base):
    if kind == pcDir and not extractFilename(path).startsWith("."):
      names.add(extractFilename(path))
  names.sort()
  for name in names:
    let dir = base / name
    let desc =
      if fileExists(dir / "SKILL.md"): frontmatterField(readFile(dir /
          "SKILL.md"), "description")
      else: ""
    var count = 0
    for _ in walkDirRec(dir, relative = false, skipSpecial = true):
      inc count
    var linked: seq[string]
    for target in targets:
      let linkPath = target / name
      if symlinkExists(linkPath) and expandSymlink(linkPath) == dir:
        linked.add(extractFilename(parentDir(target)).strip(chars = {'.'}))
    result.add(SkillInfo(name: name, dir: dir, description: desc,
        fileCount: count, linkedTools: linked))

proc deleteSkill*(name: string; root = ""): bool =
  let dir = skillsDir(root) / name
  if not dirExists(dir):
    return false
  removeDir(dir)
  true

proc linkSkills*(root = ""): tuple[linked, removed: int; skipped: seq[string]] =
  let base = skillsDir(root)
  createDir(base)
  var active: seq[string]
  for kind, path in walkDir(base):
    if kind == pcDir and not extractFilename(path).startsWith("."):
      active.add(extractFilename(path))
  active.sort()

  for target in skillTargets():
    createDir(target)
    for kind, path in walkDir(target):
      if kind in {pcLinkToDir, pcLinkToFile}:
        let dest = expandSymlink(path)
        let name = extractFilename(path)
        if dest.startsWith(base & $DirSep) and name notin active:
          removeFile(path)
          inc result.removed
    for name in active:
      let src = base / name
      let dst = target / name
      if symlinkExists(dst):
        if expandSymlink(dst) == src:
          continue
        removeFile(dst)
      elif dirExists(dst) or fileExists(dst):
        result.skipped.add(dst)
        continue
      createSymlink(src, dst)
      inc result.linked

proc seedSkills*(force = false; root = ""): tuple[added, updated,
    skipped: int] =
  let dstBase = skillsDir(root)
  createDir(dstBase)
  var srcRoot = ""
  for assetDir in bundledAssetsDirs():
    if dirExists(assetDir / "skills"):
      srcRoot = assetDir / "skills"
      break
  if srcRoot.len == 0:
    return
  for kind, path in walkDir(srcRoot):
    if kind != pcDir or not fileExists(path / "SKILL.md"):
      continue
    let name = extractFilename(path)
    let dst = dstBase / name
    if dirExists(dst):
      if force:
        removeDir(dst)
        copyDir(path, dst)
        inc result.updated
      else:
        inc result.skipped
    else:
      copyDir(path, dst)
      inc result.added

# --- Git / path skill discovery & install -------------------------------------

proc repoNameFromUrl(url: string): string =
  var clean = url.strip(chars = {'/'})
  let cut = max(clean.rfind('/'), clean.rfind(':'))
  if cut >= 0 and cut + 1 < clean.len:
    clean = clean[cut + 1 .. ^1]
  if clean.endsWith(".git"):
    clean = clean[0 ..< clean.len - 4]
  sanitizeSkillName(clean)

proc parseWebTreeUrl(raw: string): tuple[matched: bool; url, gitRef,
    subpath: string] =
  let parsed = parseUri(raw)
  if parsed.scheme notin ["http", "https"] or parsed.hostname.len == 0:
    return
  var parts: seq[string]
  for seg in parsed.path.split('/'):
    if seg.len > 0: parts.add(seg)
  if parts.len < 4: return
  let baseUrl = parsed.scheme & "://" & parsed.hostname &
      (if parsed.port.len > 0: ":" & parsed.port else: "") &
      "/" & parts[0] & "/" & parts[1]
  if parts[2] == "tree" and parts.len >= 4:
    return (true, baseUrl, parts[3],
        if parts.len > 4: parts[4 .. ^1].join("/") else: "")
  if parts.len >= 5 and parts[2] == "-" and parts[3] == "tree":
    return (true, baseUrl, parts[4],
        if parts.len > 5: parts[5 .. ^1].join("/") else: "")
  if parts.len >= 5 and parts[2] == "src" and parts[3] in ["branch", "tag", "commit"]:
    return (true, baseUrl, parts[4],
        if parts.len > 5: parts[5 .. ^1].join("/") else: "")

proc isOwnerRepoShorthand(word: string): bool =
  let base = if '@' in word: word.split('@', 1)[0] else: word
  let parts = base.split('/')
  if parts.len != 2: return false
  for p in parts:
    if p.len == 0 or p.startsWith(".") or p.startsWith("~"): return false
    for c in p:
      if c notin {'A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-'}: return false
  true

proc splitRefSuffix(remote: string): tuple[url, gitRef: string] =
  let at = remote.rfind('@')
  let sep = max(remote.rfind('/'), remote.rfind(':'))
  if at > sep and at + 1 < remote.len:
    return (remote[0 ..< at], remote[at + 1 .. ^1])
  (remote, "")

proc parseSkillSource*(raw: string; refOverride = "";
    pathOverride = ""): SkillSource =
  let word = raw.strip()
  if word.len == 0:
    raise newException(SkillInstallError, "source is required")
  let expanded = expandTilde(word)
  if dirExists(expanded) or word.startsWith("./") or word.startsWith("../") or
      word.startsWith("/") or word.startsWith("~/"):
    if not dirExists(expanded):
      raise newException(SkillInstallError, "directory does not exist: " & word)
    let abs = absolutePath(expanded)
    return SkillSource(
      kind: sskPath,
      path: abs,
      subpath: pathOverride.strip(chars = {'/'}),
      repoName: sanitizeSkillName(extractFilename(abs.strip(chars = {'/'},
          leading = false))),
    )
  let tree = parseWebTreeUrl(word)
  if tree.matched:
    return SkillSource(
      kind: sskGit,
      url: tree.url,
      gitRef: if refOverride.len > 0: refOverride else: tree.gitRef,
      subpath: if pathOverride.len > 0: pathOverride.strip(chars = {
          '/'}) else: tree.subpath,
      repoName: repoNameFromUrl(tree.url),
    )
  var remote = ""
  if word.startsWith("github:"):
    remote = "https://github.com/" & word["github:".len .. ^1]
  elif word.startsWith("https://") or word.startsWith("http://") or
      word.startsWith("git@") or word.startsWith("ssh://") or word.startsWith("file://"):
    remote = word
  elif isOwnerRepoShorthand(word):
    remote = "https://github.com/" & word
  else:
    raise newException(SkillInstallError, word & ": not a directory or recognizable git URL")
  let (urlRaw, parsedRef) = splitRefSuffix(remote)
  let cleanUrl = urlRaw.strip(chars = {'/'}, leading = false)
  SkillSource(
    kind: sskGit,
    url: cleanUrl,
    gitRef: if refOverride.len > 0: refOverride else: parsedRef,
    subpath: pathOverride.strip(chars = {'/'}),
    repoName: repoNameFromUrl(cleanUrl),
  )

proc cloneSkillRepo*(source: SkillSource; destDir: string) =
  if source.kind != sskGit:
    raise newException(SkillInstallError, "cannot clone a local path source")
  removeDir(destDir)
  let envPrefix = "GIT_TERMINAL_PROMPT=0 "
  let qUrl = quoteShell(source.url)
  let qDest = quoteShell(destDir)
  if source.gitRef.len > 0:
    let qRef = quoteShell(source.gitRef)
    let cmd = envPrefix & "git clone --depth 1 --branch " & qRef &
        " --quiet " & qUrl & " " & qDest
    let (_, code) = execCmdEx(cmd)
    if code == 0: return
    removeDir(destDir)
    let (cloneOut, cloneCode) = execCmdEx(envPrefix & "git clone --quiet " &
        qUrl & " " & qDest)
    if cloneCode != 0:
      raise newException(SkillInstallError, "git clone failed: " &
          cloneOut.strip())
    let (coOut, coCode) = execCmdEx(envPrefix & "git -C " & qDest &
        " checkout --quiet " & qRef)
    if coCode != 0:
      raise newException(SkillInstallError, "git checkout failed: " &
          coOut.strip())
  else:
    let (outText, code) = execCmdEx(envPrefix & "git clone --depth 1 --quiet " &
        qUrl & " " & qDest)
    if code != 0:
      raise newException(SkillInstallError, "git clone failed: " &
          outText.strip())

proc collectFiles*(dir: string): seq[SkillFile] =
  proc walk(current, relPrefix: string; acc: var seq[SkillFile]) =
    var entries: seq[tuple[kind: PathComponent; path: string]]
    for kind, path in walkDir(current):
      entries.add((kind, path))
    entries.sort(proc (a, b: tuple[kind: PathComponent;
        path: string]): int = cmp(a.path, b.path))
    for (kind, path) in entries:
      let name = extractFilename(path)
      if kind in {pcLinkToFile, pcLinkToDir}: continue
      if kind == pcDir:
        if name in SkipDirs: continue
        let nextPrefix = if relPrefix.len > 0: relPrefix & "/" & name else: name
        walk(path, nextPrefix, acc)
      elif kind == pcFile:
        let rel = if relPrefix.len > 0: relPrefix & "/" & name else: name
        acc.add(SkillFile(relPath: rel.replace('\\', '/'), fullPath: path,
            size: getFileSize(path)))
  if dirExists(dir):
    walk(dir, "", result)

proc findSkillDirsUnder(root: string): seq[string] =
  proc walk(current: string; acc: var seq[string]) =
    if fileExists(current / "SKILL.md"):
      acc.add(current); return
    var entries: seq[tuple[kind: PathComponent; path: string]]
    for kind, path in walkDir(current):
      entries.add((kind, path))
    entries.sort(proc (a, b: tuple[kind: PathComponent;
        path: string]): int = cmp(a.path, b.path))
    for (kind, path) in entries:
      if kind == pcDir and extractFilename(path) notin SkipDirs:
        walk(path, acc)
  if dirExists(root):
    walk(root, result)

proc discoverSkills*(repoRoot, repoName: string; subpath = ""): seq[
    DiscoveredSkill] =
  let base = if subpath.len > 0: repoRoot / subpath else: repoRoot
  if not dirExists(base):
    raise newException(SkillInstallError, "subpath does not exist: " & subpath)
  var dirs: seq[string]
  if dirExists(base / "skills"):
    dirs = findSkillDirsUnder(base / "skills")
  if dirs.len == 0:
    for candidate in [".agents/skills", ".claude/skills", ".codex/skills",
        ".config/magi/skills", ".magi/skills"]:
      if dirExists(base / candidate):
        dirs.add(findSkillDirsUnder(base / candidate))
  if dirs.len == 0 and fileExists(base / "SKILL.md"):
    dirs = @[base]
  if dirs.len == 0:
    dirs = findSkillDirsUnder(base)

  let fallbackName =
    if subpath.len > 0: sanitizeSkillName(extractFilename(base.strip(chars = {
        '/'}, leading = false)))
    else: repoName
  var used = initHashSet[string]()
  for d in dirs:
    let rel = relativePath(d, base, '/')
    let relDir = if rel == ".": "" else: rel
    let content = if fileExists(d / "SKILL.md"): readFile(d /
        "SKILL.md") else: ""
    let desc = frontmatterField(content, "description")
    let fmName = frontmatterField(content, "name")
    let baseName =
      if relDir.len > 0: sanitizeSkillName(extractFilename(d))
      elif fmName.len > 0: sanitizeSkillName(fmName)
      else: sanitizeSkillName(fallbackName)
    var candidate = baseName
    var suffix = 2
    while candidate in used:
      candidate = baseName & "-" & $suffix
      inc suffix
    used.incl(candidate)
    result.add(DiscoveredSkill(name: candidate, relDir: relDir, fullDir: d,
        description: desc, files: collectFiles(d)))

proc writeSkillFromSelection*(sk: SelectedSkill; source: SkillSource;
    repoDir: string; root = "") =
  let dst = skillsDir(root) / sk.name
  if dirExists(dst): removeDir(dst)
  createDir(dst)
  for rel in sk.relFiles:
    let clean = cleanRelPath(rel)
    let srcFile = sk.baseDir / clean
    if fileExists(srcFile):
      let dstFile = dst / clean
      createDir(parentDir(dstFile))
      copyFile(srcFile, dstFile)
  if source.kind == sskGit:
    let relSub = relativePath(sk.baseDir, repoDir, '/')
    let origin = %*{
      "url": source.url,
      "ref": source.gitRef,
      "subpath": (if relSub == ".": "" else: relSub),
      "files": sk.relFiles,
    }
    atomicWriteFile(dst / ".desk-origin.json", origin.pretty() & "\n")

proc updateInstalledSkills*(names: seq[string] = @[]; root = ""): tuple[
    updated, skipped: int; details: seq[string]] =
  let base = skillsDir(root)
  let targets =
    if names.len > 0: names
    else:
      var all: seq[string]
      for s in listSkills(root): all.add(s.name)
      all
  for name in targets:
    let originPath = base / name / ".desk-origin.json"
    if not fileExists(originPath):
      inc result.skipped
      continue
    let origin = parseFile(originPath)
    let url = origin{"url"}.getStr()
    if url.len == 0:
      inc result.skipped
      continue
    let src = SkillSource(
      kind: sskGit,
      url: url,
      gitRef: origin{"ref"}.getStr(),
      subpath: origin{"subpath"}.getStr(),
      repoName: name,
    )
    let tmp = getTempDir() / ("desk-skill-upd-" & $getCurrentProcessId() & "-" & name)
    defer:
      if dirExists(tmp): removeDir(tmp)
    cloneSkillRepo(src, tmp)
    let srcBase = if src.subpath.len > 0: tmp / src.subpath else: tmp
    var relFiles: seq[string]
    if origin{"files"}.kind == JArray and origin["files"].len > 0:
      for f in origin["files"]:
        if fileExists(srcBase / f.getStr()):
          relFiles.add(f.getStr())
    if relFiles.len == 0:
      for f in collectFiles(srcBase):
        relFiles.add(f.relPath)
    writeSkillFromSelection(SelectedSkill(name: name, baseDir: srcBase,
        relFiles: relFiles), src, tmp, root)
    inc result.updated
    result.details.add(name)
