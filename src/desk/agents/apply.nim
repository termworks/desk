## Unified local application of agents, skills, and rules into installed coding tools.

import std/[json, os, strutils]

import ../core/paths
import ../projects/store as pstore
import ./render
import ./rules
import ./skills
import ./tools

type
  ApplyReport* = object
    agentsWritten*: int
    agentsRemoved*: int
    agentsSkipped*: seq[string]
    skillsLinked*: int
    skillsRemoved*: int
    skillsSkipped*: seq[string]
    rulesWritten*: seq[string]
    rulesLeft*: seq[string]
    notes*: seq[string]

proc readAppliedState*(root = ""): JsonNode =
  let path = appliedStateFile(root)
  try:
    if fileExists(path):
      return parseFile(path)
  except CatchableError:
    discard
  %*{"agent_files": {}, "agents": {}, "rule_files": {}}

proc saveAppliedState(state: JsonNode; root = "") =
  let path = appliedStateFile(root)
  createDir(parentDir(path))
  writeFile(path, state.pretty() & "\n")

proc placeRuleFile(path, content: string; prev: JsonNode;
    written: var JsonNode): string =
  let ours = prev != nil and prev.kind == JObject and prev.hasKey(path)
  if fileExists(path):
    if readFile(path) == content:
      written[path] = %true
      return "same"
    if not ours:
      return "left"
  createDir(parentDir(path))
  writeFile(path, content)
  written[path] = %true
  "wrote"

proc applyAgents*(verbose = false; root = ""): ApplyReport =
  var state = readAppliedState(root)
  let before = state{"agent_files"}
  var files = newJObject()
  var agentsMeta = newJObject()
  let home = getHomeDir()

  for prof in listAgents(root):
    var wroteTargets: seq[string]
    var noteCount = 0
    for rendered in renderAllTargets(prof):
      if not toolInstalled(rendered.target):
        continue
      let path = home / rendered.relPath
      if fileExists(path) and (before == nil or not before.hasKey(
          rendered.relPath)):
        if readFile(path) == rendered.content:
          files[rendered.relPath] = %prof.name
          wroteTargets.add(rendered.target)
          noteCount += rendered.notes.len
          continue
        result.agentsSkipped.add("~/" & rendered.relPath)
        continue
      createDir(parentDir(path))
      writeFile(path, rendered.content)
      files[rendered.relPath] = %prof.name
      wroteTargets.add(rendered.target)
      noteCount += rendered.notes.len
      if verbose:
        for n in rendered.notes:
          result.notes.add(prof.name & " · " & toolName(rendered.target) &
              ": " & n)
    inc result.agentsWritten
    agentsMeta[prof.name] = %*{
      "description": prof.description,
      "targets": wroteTargets,
      "notes": noteCount,
    }

  if before != nil and before.kind == JObject:
    for rel, _ in before:
      if not files.hasKey(rel) and fileExists(home / rel):
        removeFile(home / rel)
        inc result.agentsRemoved

  state["agent_files"] = files
  state["agents"] = agentsMeta
  saveAppliedState(state, root)

proc applyRules*(root = ""): ApplyReport =
  var state = readAppliedState(root)
  let before = state{"rule_files"}
  var written = newJObject()

  let global = readRule(GlobalRulesKey, root)
  if global.found and global.content.strip().len > 0:
    for (target, file) in GlobalRuleFiles:
      if not toolInstalled(target):
        continue
      let path = toolHome(target) / file
      case placeRuleFile(path, global.content, before, written)
      of "wrote": result.rulesWritten.add(path)
      of "left": result.rulesLeft.add(path)
      else: discard

  for proj in pstore.listProjects(root):
    let lp = proj.localPath()
    if lp.len == 0 or not dirExists(lp):
      continue
    let pr = readRule(proj.name, root)
    if not pr.found or pr.content.strip().len == 0:
      continue
    let path = lp / "AGENTS.md"
    case placeRuleFile(path, pr.content, before, written)
    of "wrote": result.rulesWritten.add(path)
    of "left": result.rulesLeft.add(path)
    else: discard

  if before != nil and before.kind == JObject:
    for path, _ in before:
      if not written.hasKey(path) and fileExists(path):
        removeFile(path)
        result.rulesWritten.add(path & " (removed)")

  state["rule_files"] = written
  saveAppliedState(state, root)

proc applyAll*(verbose = false; root = ""): ApplyReport =
  let ag = applyAgents(verbose, root)
  let lnk = linkSkills(root)
  let rl = applyRules(root)
  ApplyReport(
    agentsWritten: ag.agentsWritten,
    agentsRemoved: ag.agentsRemoved,
    agentsSkipped: ag.agentsSkipped,
    skillsLinked: lnk.linked,
    skillsRemoved: lnk.removed,
    skillsSkipped: lnk.skipped,
    rulesWritten: rl.rulesWritten,
    rulesLeft: rl.rulesLeft,
    notes: ag.notes,
  )
