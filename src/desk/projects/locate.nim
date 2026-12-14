## Resolve projects by cwd, bare name, or machine:name qualification.

import std/[os, strutils]

import ../core/fs
import ./store
import ./types

type
  LocatedCheckout* = object
    project*: Project
    machine*: string
    path*: string
    isLocal*: bool

proc splitQualified*(reference: string): tuple[machine, name: string] =
  let colon = reference.find(':')
  if colon <= 0:
    return ("", reference)
  (reference[0 ..< colon], reference[colon + 1 .. ^1])

proc isLocalMachine*(machine: string): bool =
  machine.len == 0 or machine == "local" or machine == thisMachine()

proc displayMachine*(machine: string): string =
  if isLocalMachine(machine): "local" else: machine

proc locateCheckouts*(projects: seq[Project]; reference: string): seq[
    LocatedCheckout] =
  let (wantedMachine, name) = splitQualified(reference)
  for p in projects:
    if p.name != name:
      continue
    if p.checkouts.len == 0 and wantedMachine.len == 0:
      result.add(LocatedCheckout(project: p, machine: "", path: "",
          isLocal: true))
      continue
    for co in p.checkouts:
      let loc = isLocalMachine(co.machine)
      if wantedMachine.len > 0:
        if wantedMachine == "local":
          if not loc: continue
        elif co.machine != wantedMachine:
          continue
      result.add(LocatedCheckout(
        project: p,
        machine: co.machine,
        path: co.path,
        isLocal: loc,
      ))

proc resolveProjectTarget*(projects: seq[Project]; reference: string): tuple[
    found: bool; ambiguous: bool; target: LocatedCheckout; options: seq[string]] =
  let matches = locateCheckouts(projects, reference)
  if matches.len == 0:
    return (false, false, LocatedCheckout(), @[])
  if matches.len == 1:
    return (true, false, matches[0], @[])
  let (wantedMachine, _) = splitQualified(reference)
  if wantedMachine.len == 0:
    for m in matches:
      if m.isLocal:
        return (true, false, m, @[])
  var opts: seq[string]
  for m in matches:
    opts.add(displayMachine(m.machine) & ":" & m.project.name)
  (false, true, LocatedCheckout(), opts)

proc currentProjectName*(explicit = ""; root = ""): string =
  if explicit.len > 0:
    return explicit
  let cwd = normalizedPath(getCurrentDir())
  let projects = listProjects(root)
  var bestName = ""
  var bestLen = -1
  for p in projects:
    let lp = p.localPath()
    if lp.len == 0:
      continue
    let norm = normalizedPath(lp)
    if cwd == norm or cwd.startsWith(norm & $DirSep):
      if norm.len > bestLen:
        bestLen = norm.len
        bestName = p.name
  if bestName.len > 0:
    return bestName
  let tail = splitPath(cwd).tail
  if dirExists(cwd / ".git") or fileExists(cwd / ".git"):
    return tail
  ""
