## Local project discovery by repository and build manifests.

import std/[os, strutils]

import ../core/fs
import ./store
import ./types

type
  DetectedProject* = object
    name*: string
    path*: string
    language*: string
    framework*: string

proc hasNimbleFile(path: string): bool =
  for kind, item in walkDir(path):
    if kind == pcFile and item.endsWith(".nimble"):
      return true

proc detectProject*(path: string): tuple[found: bool;
    project: DetectedProject] =
  var language = ""
  var hints: seq[string]

  if dirExists(path / ".git") or fileExists(path / ".git"): hints.add("git")
  if fileExists(path / "go.mod"):
    language = "go"; hints.add("go modules")
  if fileExists(path / "Cargo.toml"):
    if language.len == 0: language = "rust"
    hints.add("cargo")
  if hasNimbleFile(path):
    if language.len == 0: language = "nim"
    hints.add("nimble")
  if fileExists(path / "pyproject.toml") or fileExists(path / "setup.py"):
    if language.len == 0: language = "python"
    hints.add("python")
  if fileExists(path / "package.json"):
    if language.len == 0: language = "node"
    hints.add("npm")
  if fileExists(path / "build.zig"):
    if language.len == 0: language = "zig"
    hints.add("zig")
  if fileExists(path / "xmake.lua") or fileExists(path / "CMakeLists.txt"):
    if language.len == 0: language = "cpp"
    hints.add("c/cpp")

  if hints.len == 0:
    return (false, DetectedProject())
  let normalized = normalizedPath(path)
  (true, DetectedProject(
    name: splitPath(normalized).tail,
    path: normalized,
    language: language,
    framework: hints.join(", "),
  ))

proc ignoredDiscoveryDir(path: string): bool =
  splitPath(path).tail in [".git", "node_modules", "target", "nimcache",
      ".direnv", "vendor", "result", ".zig-cache", "zig-out"]

proc discoverLocalProjects*(root: string; maxDepth: int): seq[DetectedProject] =
  var found: seq[DetectedProject]
  proc scan(path: string; depth: int) =
    if depth > maxDepth or (depth > 0 and ignoredDiscoveryDir(path)):
      return
    let detected = detectProject(path)
    if detected.found:
      found.add(detected.project)
    if depth == maxDepth:
      return
    for kind, child in walkDir(path):
      if kind == pcDir:
        scan(child, depth + 1)
  if not dirExists(root):
    raise newException(IOError, "Discovery path '" & root & "' does not exist")
  scan(root, 0)
  found

proc registerDiscovered*(found: seq[DetectedProject]; machine = "";
    namespace = "default"; root = ""): tuple[added, updated: int] =
  let stamp = nowStamp()
  let host = if machine.len > 0: machine else: thisMachine()
  for item in found:
    if not validName(item.name):
      continue
    var loaded = loadProject(item.name, root)
    if loaded.found:
      var p = loaded.project
      let hadPath = p.checkoutOn(host)
      p.setCheckout(host, item.path)
      if p.language.len == 0 and item.language.len > 0:
        p.language = item.language
      if p.framework.len == 0 and item.framework.len > 0:
        p.framework = item.framework
      p.updatedAt = stamp
      saveProject(p, root)
      if hadPath.len == 0: inc result.added else: inc result.updated
    else:
      var p = Project(
        name: item.name,
        namespace: namespace,
        language: item.language,
        framework: item.framework,
        createdAt: stamp,
        updatedAt: stamp,
      )
      p.setCheckout(host, item.path)
      saveProject(p, root)
      inc result.added
