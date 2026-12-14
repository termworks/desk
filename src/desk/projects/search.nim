## Direct full-text search across the unified desk store.

import std/[algorithm, os, strutils]

import ../core/paths
import ./store
import ./types

type
  FileHit* = object
    kind*: string
    name*: string
    relPath*: string
    snippet*: string

  SearchResult* = object
    projects*: seq[Project]
    tasks*: seq[Task]
    plans*: seq[Plan]
    files*: seq[FileHit]

proc snippetFor(text, needle: string): string =
  let lower = text.toLowerAscii()
  let at = lower.find(needle)
  if at < 0:
    return ""
  let s = max(0, at - 30)
  let e = min(text.len, at + needle.len + 70)
  text[s ..< e].replace("\n", " ").replace("\r", "").strip()

proc scanFolder(kind, baseDir, needle: string; hits: var seq[FileHit]) =
  if not dirExists(baseDir):
    return
  var names: seq[string]
  for k, path in walkDir(baseDir):
    if k == pcDir and not extractFilename(path).startsWith("."):
      names.add(extractFilename(path))
  names.sort()
  for name in names:
    let dir = baseDir / name
    var files: seq[string]
    for path in walkDirRec(dir, relative = false, skipSpecial = true):
      files.add(path)
    files.sort()
    for path in files:
      let rel = relativePath(path, dir, '/')
      if rel.startsWith(".") or rel.endsWith(".keep"):
        continue
      let body = try: readFile(path) except CatchableError: ""
      if '\0' in body:
        continue
      if needle in name.toLowerAscii() or needle in rel.toLowerAscii() or
          needle in body.toLowerAscii():
        hits.add(FileHit(kind: kind, name: name, relPath: rel,
            snippet: snippetFor(body, needle)))

proc searchStore*(query: string; root = ""): SearchResult =
  let needle = query.strip().toLowerAscii()
  if needle.len == 0:
    return
  for p in listProjects(root):
    let hay = (p.name & " " & p.description & " " & p.language & " " &
        p.namespace).toLowerAscii()
    if needle in hay:
      result.projects.add(p)
    let docsRoot = docsDir(p.name, root)
    if dirExists(docsRoot):
      for path in walkDirRec(docsRoot, relative = false, skipSpecial = true):
        let rel = relativePath(path, docsRoot, '/')
        let body = try: readFile(path) except CatchableError: ""
        if '\0' in body: continue
        if needle in rel.toLowerAscii() or needle in body.toLowerAscii():
          result.files.add(FileHit(kind: "doc", name: p.name, relPath: rel,
              snippet: snippetFor(body, needle)))

  for t in listTasks(root = root):
    if needle in t.title.toLowerAscii() or needle in t.notes.toLowerAscii():
      result.tasks.add(t)

  for l in listPlans(root = root):
    if needle in l.title.toLowerAscii() or needle in l.notes.toLowerAscii():
      result.plans.add(l)

  scanFolder("agent", agentsDir(root), needle, result.files)
  scanFolder("skill", skillsDir(root), needle, result.files)
  scanFolder("rule", rulesDir(root), needle, result.files)
  scanFolder("template", templatesDir(root), needle, result.files)
