## Global and per-project AGENTS.md rule storage and rendering.

import std/[algorithm, os, strutils]

import ../core/fs
import ../core/paths

const GlobalRulesKey* = "global"

proc ruleFile*(name: string; root = ""): string =
  rulesDir(root) / name / "AGENTS.md"

proc listRuleScopes*(root = ""): seq[string] =
  let base = rulesDir(root)
  if not dirExists(base):
    return
  for kind, path in walkDir(base):
    if kind == pcDir and fileExists(path / "AGENTS.md"):
      let name = extractFilename(path)
      if not name.startsWith("."):
        result.add(name)
  result.sort()

proc readRule*(name: string; root = ""): tuple[found: bool; content: string] =
  let path = ruleFile(name, root)
  if not fileExists(path):
    return (false, "")
  (true, readFile(path))

proc writeRule*(name, content: string; root = "") =
  if not validName(name):
    raise newException(ValueError, "invalid rule scope: " & name)
  atomicWriteFile(ruleFile(name, root), content)

proc deleteRule*(name: string; root = ""): bool =
  let dir = rulesDir(root) / name
  if not dirExists(dir):
    return false
  removeDir(dir)
  true
