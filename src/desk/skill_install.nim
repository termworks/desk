## Source parsing, git fetching, and skill discovery for `desk skill install`.

import std/[algorithm, os, osproc, sets, strutils, uri]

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
    existsOnServer*: bool

  SelectedSkill* = object
    name*: string
    baseDir*: string
    relFiles*: seq[string]

  SkillInstallError* = object of CatchableError

const SkipDirs = [".git", "node_modules", ".venv", "__pycache__", "target",
    "dist", "build"]

proc sanitizeSkillName*(raw: string): string =
  var outStr = ""
  for c in raw.strip():
    if c in {'A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-'}:
      outStr.add(c)
    elif outStr.len == 0 or outStr[^1] != '-':
      outStr.add('-')
  outStr = outStr.strip(chars = {'-', '.'})
  if outStr.len > 100:
    outStr = outStr[0 ..< 100]
  if outStr in ["", "new", "import"]:
    outStr = "skill"
  outStr

proc repoNameFromUrl(url: string): string =
  var clean = url.strip(chars = {'/'})
  let slash = clean.rfind('/')
  let colon = clean.rfind(':')
  let cut = max(slash, colon)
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
    if seg.len > 0:
      parts.add(seg)
  if parts.len < 4:
    return
  let baseUrl = parsed.scheme & "://" & parsed.hostname &
      (if parsed.port.len > 0: ":" & parsed.port else: "") &
      "/" & parts[0] & "/" & parts[1]
  # GitHub: /owner/repo/tree/<ref>/<subpath...>
  if parts[2] == "tree" and parts.len >= 4:
    return (true, baseUrl, parts[3],
        if parts.len > 4: parts[4 .. ^1].join("/") else: "")
  # GitLab: /owner/repo/-/tree/<ref>/<subpath...>
  if parts.len >= 5 and parts[2] == "-" and parts[3] == "tree":
    return (true, baseUrl, parts[4],
        if parts.len > 5: parts[5 .. ^1].join("/") else: "")
  # Gitea / Forgejo: /owner/repo/src/(branch|tag|commit)/<ref>/<subpath...>
  if parts.len >= 5 and parts[2] == "src" and parts[3] in ["branch", "tag", "commit"]:
    return (true, baseUrl, parts[4],
        if parts.len > 5: parts[5 .. ^1].join("/") else: "")

proc isOwnerRepoShorthand(word: string): bool =
  let base = if '@' in word: word.split('@', 1)[0] else: word
  let parts = base.split('/')
  if parts.len != 2:
    return false
  for p in parts:
    if p.len == 0 or p.startsWith(".") or p.startsWith("~"):
      return false
    for c in p:
      if c notin {'A'..'Z', 'a'..'z', '0'..'9', '.', '_', '-'}:
        return false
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
    let gitRef = if refOverride.len > 0: refOverride else: tree.gitRef
    let subpath = if pathOverride.len > 0: pathOverride.strip(chars = {
        '/'}) else: tree.subpath
    return SkillSource(
      kind: sskGit,
      url: tree.url,
      gitRef: gitRef,
      subpath: subpath,
      repoName: repoNameFromUrl(tree.url),
    )

  var remote = ""
  if word.startsWith("github:"):
    remote = "https://github.com/" & word["github:".len .. ^1]
  elif word.startsWith("https://") or word.startsWith("http://") or
      word.startsWith("git@") or word.startsWith("ssh://") or
      word.startsWith("file://"):
    remote = word
  elif isOwnerRepoShorthand(word):
    remote = "https://github.com/" & word
  else:
    raise newException(SkillInstallError,
        word & ": not an existing directory or a recognizable git URL")

  let (urlRaw, parsedRef) = splitRefSuffix(remote)
  let cleanUrl = urlRaw.strip(chars = {'/'}, leading = false)
  let gitRef = if refOverride.len > 0: refOverride else: parsedRef
  SkillSource(
    kind: sskGit,
    url: cleanUrl,
    gitRef: gitRef,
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
    if code == 0:
      return
    removeDir(destDir)
    let cloneCmd = envPrefix & "git clone --quiet " & qUrl & " " & qDest
    let (cloneOut, cloneCode) = execCmdEx(cloneCmd)
    if cloneCode != 0:
      raise newException(SkillInstallError, "git clone failed: " &
          cloneOut.strip())
    let coCmd = envPrefix & "git -C " & qDest & " checkout --quiet " & qRef
    let (coOut, coCode) = execCmdEx(coCmd)
    if coCode != 0:
      raise newException(SkillInstallError, "git checkout " & source.gitRef &
          " failed: " & coOut.strip())
  else:
    let cmd = envPrefix & "git clone --depth 1 --quiet " & qUrl & " " & qDest
    let (outText, code) = execCmdEx(cmd)
    if code != 0:
      raise newException(SkillInstallError, "git clone failed: " &
          outText.strip())

proc frontmatterField*(text, fieldName: string): string =
  if not text.startsWith("---"):
    return ""
  let rest = text[3 .. ^1]
  let closeIdx = rest.find("\n---")
  if closeIdx < 0:
    return ""
  let lines = rest[0 ..< closeIdx].splitLines()
  let prefix = fieldName & ":"
  for i, line in lines:
    let stripped = line.strip(trailing = false)
    if line.startsWith(prefix) or stripped == line and line.startsWith(prefix):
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

proc toUnixRel(path: string): string =
  path.replace('\\', '/')

proc shouldSkipDir(name: string): bool =
  name in SkipDirs

proc collectFiles*(dir: string): seq[SkillFile] =
  proc walk(current, relPrefix: string; acc: var seq[SkillFile]) =
    var entries: seq[tuple[kind: PathComponent; path: string]]
    for kind, path in walkDir(current):
      entries.add((kind, path))
    entries.sort(proc (a, b: tuple[kind: PathComponent; path: string]): int =
      cmp(a.path, b.path))
    for (kind, path) in entries:
      let name = extractFilename(path)
      if kind in {pcLinkToFile, pcLinkToDir}:
        continue
      if kind == pcDir:
        if shouldSkipDir(name):
          continue
        let nextPrefix = if relPrefix.len > 0: relPrefix & "/" & name else: name
        walk(path, nextPrefix, acc)
      elif kind == pcFile:
        let rel = if relPrefix.len > 0: relPrefix & "/" & name else: name
        acc.add(SkillFile(relPath: toUnixRel(rel), fullPath: path,
            size: getFileSize(path)))

  if dirExists(dir):
    walk(dir, "", result)

proc findSkillDirsUnder(root: string): seq[string] =
  ## Collect directories under `root` that contain a SKILL.md file.
  proc walk(current: string; acc: var seq[string]) =
    if fileExists(current / "SKILL.md"):
      acc.add(current)
      return
    var entries: seq[tuple[kind: PathComponent; path: string]]
    for kind, path in walkDir(current):
      entries.add((kind, path))
    entries.sort(proc (a, b: tuple[kind: PathComponent; path: string]): int =
      cmp(a.path, b.path))
    for (kind, path) in entries:
      if kind == pcDir:
        let name = extractFilename(path)
        if not shouldSkipDir(name):
          walk(path, acc)

  if dirExists(root):
    walk(root, result)

proc buildDiscoveredSkill(skillDir, repoRoot, repoName: string;
    usedNames: var HashSet[string]): DiscoveredSkill =
  let rel = relativePath(skillDir, repoRoot, '/')
  let relDir = if rel == ".": "" else: rel
  let manifestPath = skillDir / "SKILL.md"
  let content = if fileExists(manifestPath): readFile(manifestPath) else: ""
  let desc = frontmatterField(content, "description")
  let fmName = frontmatterField(content, "name")

  var baseName =
    if relDir.len > 0:
      sanitizeSkillName(extractFilename(skillDir))
    elif fmName.len > 0:
      sanitizeSkillName(fmName)
    else:
      sanitizeSkillName(repoName)

  var candidate = baseName
  var suffix = 2
  while candidate in usedNames:
    candidate = baseName & "-" & $suffix
    inc suffix
  usedNames.incl(candidate)

  DiscoveredSkill(
    name: candidate,
    relDir: relDir,
    fullDir: skillDir,
    description: desc,
    files: collectFiles(skillDir),
  )

proc discoverSkills*(repoRoot, repoName: string;
    subpath = ""): seq[DiscoveredSkill] =
  let base = if subpath.len > 0: repoRoot / subpath else: repoRoot
  if not dirExists(base):
    raise newException(SkillInstallError,
        "subpath does not exist in repository: " & subpath)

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
    if subpath.len > 0:
      sanitizeSkillName(extractFilename(base.strip(chars = {'/'},
          leading = false)))
    else:
      repoName
  var used = initHashSet[string]()
  for d in dirs:
    result.add(buildDiscoveredSkill(d, base, fallbackName, used))

proc formatBytes*(n: int64): string =
  if n < 1024:
    return $n & " B"
  if n < 1024 * 1024:
    return formatFloat(float(n) / 1024.0, ffDecimal, 1) & " KB"
  formatFloat(float(n) / (1024.0 * 1024.0), ffDecimal, 1) & " MB"
