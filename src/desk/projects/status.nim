## Local git repository status probing across registered projects.

import std/[os, osproc, strutils]

import ./locate
import ./types

type
  RepoState* = object
    project*: string
    path*: string
    dirty*: int
    ahead*: string
    branch*: string
    stashes*: int
    missing*: bool
    notRepo*: bool

const statusProbe = """
for dir in %PATHS%; do
  if [ ! -d "$dir" ]; then printf '%s\t?\t\t\t\n' "$dir"; continue; fi
  cd "$dir" 2>/dev/null || continue
  if [ ! -e .git ]; then printf '%s\t-\t\t\t\n' "$dir"; continue; fi
  dirty=$(git status --porcelain 2>/dev/null | wc -l)
  branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
  ahead=$(git rev-list --count --left-right @{upstream}...HEAD 2>/dev/null | tr '\t' '/')
  stash=$(git stash list 2>/dev/null | wc -l)
  printf '%s\t%s\t%s\t%s\t%s\n' "$dir" "$dirty" "$branch" "$ahead" "$stash"
done
"""

proc probeFor(paths: seq[string]): string =
  var quoted: seq[string]
  for path in paths:
    quoted.add(quoteShell(path))
  statusProbe.replace("%PATHS%", quoted.join(" "))

proc parseStates(output: string; names: seq[string]): seq[RepoState] =
  var idx = 0
  for line in output.splitLines():
    if line.strip().len == 0:
      continue
    let parts = line.split('\t')
    if parts.len < 5:
      continue
    let pname = if idx < names.len: names[idx] else: parts[0].lastPathPart
    var state = RepoState(project: pname, path: parts[0],
        branch: parts[2], ahead: parts[3])
    if parts[1] == "?":
      state.missing = true
    elif parts[1] == "-":
      state.notRepo = true
    else:
      state.dirty = try: parseInt(parts[1].strip()) except ValueError: 0
      state.stashes = try: parseInt(parts[4].strip()) except ValueError: 0
    result.add(state)
    inc idx

proc probeLocalProject*(path: string): RepoState =
  if path.len == 0 or not dirExists(path):
    return RepoState(path: path, missing: true)
  let (captured, _) = execCmdEx("sh -c " & quoteShell(probeFor(@[path])))
  let states = parseStates(captured, @[path.lastPathPart])
  if states.len > 0: states[0] else: RepoState(path: path, notRepo: true)

proc checkProjectsStatus*(projects: seq[Project]): tuple[
    states: seq[RepoState]; errors: seq[string]] =
  var names: seq[string]
  var paths: seq[string]
  for p in projects:
    for co in p.checkouts:
      if displayMachine(co.machine) != "local":
        continue
      names.add(p.name)
      paths.add(co.path)
  if paths.len == 0:
    return
  let (captured, code) = execCmdEx("sh -c " & quoteShell(probeFor(paths)))
  if code != 0 and captured.strip().len == 0:
    result.errors.add("could not read local projects")
    return
  result.states = parseStates(captured, names)
