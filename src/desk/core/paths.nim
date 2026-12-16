## Unified store, config, and machine-local runtime paths.

import std/[os, strutils]

const SchemaVersion* = 3

proc configDir*(): string =
  let xdg = getEnv("XDG_CONFIG_HOME").strip()
  let base = if xdg.len > 0: xdg else: getHomeDir() / ".config"
  base / "desk"

proc configFile*(): string =
  configDir() / "init.lua"

proc dataRoot*(): string =
  let envData = getEnv("DESK_DATA").strip()
  if envData.len > 0:
    result = expandTilde(envData)
  else:
    let xdg = getEnv("XDG_DATA_HOME").strip()
    let base = if xdg.len > 0: xdg else: getHomeDir() / ".local" / "share"
    result = base / "desk"
  createDir(result)

proc localStateDir*(root = ""): string =
  let base = if root.len > 0: root else: dataRoot()
  base / ".local"

proc projectsDir*(root = ""): string =
  (if root.len > 0: root else: dataRoot()) / "projects"

proc templatesDir*(root = ""): string =
  (if root.len > 0: root else: dataRoot()) / "templates"

proc agentsDir*(root = ""): string =
  (if root.len > 0: root else: dataRoot()) / "agents"

proc skillsDir*(root = ""): string =
  (if root.len > 0: root else: dataRoot()) / "skills"

proc rulesDir*(root = ""): string =
  (if root.len > 0: root else: dataRoot()) / "rules"

proc appliedStateFile*(root = ""): string =
  localStateDir(root) / "applied.json"

proc bundledAssetsDirs*(): seq[string] =
  let appDir = parentDir(getAppFilename())
  let candidates = @[
    getEnv("DESK_ASSETS_DIR").strip(),
    appDir / ".." / "share" / "desk",
    appDir,
    appDir / "config",
    getCurrentDir() / "config",
  ]
  for candidate in candidates:
    if candidate.len == 0:
      continue
    let norm = expandTilde(candidate).normalizedPath()
    if dirExists(norm) and norm notin result:
      result.add(norm)

proc ensureStoreLayout*(root = ""): string =
  result = if root.len > 0: root else: dataRoot()
  for sub in ["projects", "templates", "agents", "skills", "rules", ".local"]:
    createDir(result / sub)
  let marker = result / "desk.toml"
  if not fileExists(marker):
    writeFile(marker, "schema_version = " & $SchemaVersion & "\n")
  let gi = result / ".gitignore"
  if not fileExists(gi):
    writeFile(gi, ".local/\n")
