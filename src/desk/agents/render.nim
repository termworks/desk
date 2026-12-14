## Agent profile store and multi-tool AGENT.md renderer (Claude, OpenCode, Gemini, Codex, Muse, Magi).

import std/[algorithm, os, sequtils, strutils, tables]

import ../core/fs
import ../core/paths

type
  AgentProfile* = object
    name*: string
    description*: string
    model*: string
    thinking*: string
    mode*: string
    memory*: string
    stateless*: bool
    hasAgents*: bool
    agents*: seq[string]
    skills*: seq[string]
    defaultAction*: string
    allow*: seq[string]
    ask*: seq[string]
    deny*: seq[string]
    prompt*: string

  RenderedTarget* = object
    target*: string
    relPath*: string
    content*: string
    notes*: seq[string]

const
  StarterAgent* = """---
name: $name
description: $description
tools:
  allow: [read, grep, glob]
  deny: [bash(rm *), bash(git push*)]
default: ask
---

You are $name. Describe your role, workflow, and boundaries.
"""
  Actions = ["allow", "ask", "deny"]
  MagiModes = ["ask", "plan", "edits", "architect", "auto", "locked"]
  AgentTargets* = ["claude", "opencode", "gemini", "codex", "muse", "magi"]
  ClaudeTools = [
    ("read", @["Read"]),
    ("grep", @["Grep"]),
    ("glob", @["Glob"]),
    ("edit", @["Edit", "MultiEdit", "NotebookEdit"]),
    ("write", @["Write"]),
    ("bash", @["Bash"]),
    ("web.search", @["WebSearch"]),
    ("web.fetch", @["WebFetch"]),
    ("task", @["Task"]),
  ]
  GeminiTools = [
    ("read", @["read_file", "read_many_files"]),
    ("grep", @["search_file_content"]),
    ("glob", @["glob"]),
    ("edit", @["replace"]),
    ("write", @["write_file"]),
    ("bash", @["run_shell_command"]),
    ("web.fetch", @["web_fetch"]),
    ("web.search", @["google_web_search"]),
  ]

proc parseInlineList(raw: string): seq[string] =
  let inner = raw.strip()
  if inner.startsWith("[") and inner.endsWith("]"):
    let body = inner[1 ..< inner.len - 1].strip()
    if body.len == 0:
      return @[]
    var cur = ""
    var inQuote = '\0'
    var paren = 0
    for c in body:
      if inQuote != '\0':
        if c == inQuote: inQuote = '\0'
        else: cur.add(c)
      elif c in {'\'', '"'}:
        inQuote = c
      elif c == '(':
        inc paren; cur.add(c)
      elif c == ')':
        dec paren; cur.add(c)
      elif c == ',' and paren == 0:
        if cur.strip().len > 0: result.add(cur.strip())
        cur = ""
      else:
        cur.add(c)
    if cur.strip().len > 0: result.add(cur.strip())
  elif inner.len > 0:
    for part in inner.split(','):
      let clean = part.strip(chars = {' ', '\'', '"'})
      if clean.len > 0: result.add(clean)

proc parseAgentProfile*(text: string; fallbackName = ""): AgentProfile =
  let (head, body, hasFront) = splitFrontmatter(text)
  result.name = fallbackName
  result.defaultAction = "ask"
  result.prompt = body.strip()
  if not hasFront:
    return

  var section = ""
  var subList = ""
  let lines = head.splitLines()
  var i = 0
  while i < lines.len:
    let rawLine = lines[i]
    let trimmed = rawLine.strip()
    inc i
    if trimmed.len == 0 or trimmed.startsWith("#"):
      continue
    let indent = rawLine.len - rawLine.strip(trailing = false).len
    if indent == 0:
      section = ""
      subList = ""
      let colon = trimmed.find(':')
      if colon <= 0: continue
      let key = trimmed[0 ..< colon].strip()
      let val = trimmed[colon + 1 .. ^1].strip()
      case key
      of "name": result.name = unquoteYaml(val)
      of "model": result.model = unquoteYaml(val)
      of "thinking": result.thinking = unquoteYaml(val)
      of "mode":
        let m = unquoteYaml(val).toLowerAscii()
        if m in MagiModes: result.mode = m
      of "stateless":
        if unquoteYaml(val).toLowerAscii() == "true": result.stateless = true
      of "memory":
        let mem = unquoteYaml(val)
        result.memory = mem
        if mem.toLowerAscii() == "none": result.stateless = true
      of "agents":
        result.hasAgents = true
        if val.len > 0: result.agents = parseInlineList(val)
        else: section = "agents"
      of "default":
        let d = unquoteYaml(val)
        if d in Actions: result.defaultAction = d
      of "description":
        if val in ["", ">", "|", ">-", "|-"]:
          var parts: seq[string]
          while i < lines.len:
            let nxt = lines[i]
            if nxt.strip().len > 0 and not nxt.startsWith(" ") and
                not nxt.startsWith("\t"):
              break
            if nxt.strip().len > 0: parts.add(nxt.strip())
            inc i
          result.description = parts.join(" ")
        else:
          result.description = unquoteYaml(val)
      of "skills":
        if val.len > 0: result.skills = parseInlineList(val)
        else: section = "skills"
      of "tools":
        if val.len > 0: result.allow = parseInlineList(val)
        else: section = "tools"
      else: discard
    elif section == "agents" and trimmed.startsWith("- "):
      result.agents.add(unquoteYaml(trimmed[2 .. ^1]))
    elif section == "skills" and trimmed.startsWith("- "):
      result.skills.add(unquoteYaml(trimmed[2 .. ^1]))
    elif section == "tools":
      if trimmed.startsWith("- ") and subList.len > 0:
        let item = unquoteYaml(trimmed[2 .. ^1])
        case subList
        of "allow": result.allow.add(item)
        of "ask": result.ask.add(item)
        of "deny": result.deny.add(item)
        else: discard
      else:
        let colon = trimmed.find(':')
        if colon > 0:
          let key = trimmed[0 ..< colon].strip()
          let val = trimmed[colon + 1 .. ^1].strip()
          subList = key
          if val.len > 0:
            let items = parseInlineList(val)
            case key
            of "allow": result.allow.add(items)
            of "ask": result.ask.add(items)
            of "deny": result.deny.add(items)
            else: discard
  if result.name.len == 0:
    result.name = fallbackName

proc parseRule*(text: string): tuple[kind, pat: string] =
  let s = text.strip()
  let openIdx = s.find('(')
  if openIdx > 0 and s.endsWith(")"):
    return (s[0 ..< openIdx].strip(), s[openIdx + 1 ..< s.len - 1].strip())
  (s, "")

proc listForAction(p: AgentProfile; action: string): seq[string] =
  case action
  of "allow": p.allow
  of "ask": p.ask
  of "deny": p.deny
  else: @[]

proc actionFor*(p: AgentProfile; tool: string): string =
  for action in ["deny", "ask", "allow"]:
    for r in listForAction(p, action):
      let parsed = parseRule(r)
      if parsed.kind == tool and parsed.pat.len == 0:
        return action
  p.defaultAction

proc yamlQuote(s: string): string =
  if s.len == 0: return "\"\""
  let needsQuote = s.contains(':') or s.contains('#') or s.contains('\'') or
      s.contains('"') or s.contains('\n') or s.startsWith("-") or
      s.startsWith("[") or s.startsWith("{") or s.startsWith("*") or
      s.startsWith(" ") or s.endsWith(" ")
  if needsQuote: "\"" & s.replace("\\", "\\\\").replace("\"", "\\\"") & "\""
  else: s

proc yamlInlineList(items: seq[string]): string =
  "[" & items.mapIt(yamlQuote(it)).join(", ") & "]"

proc dedup(items: seq[string]): seq[string] =
  for item in items:
    if item notin result:
      result.add(item)

proc lookupTools(table: openArray[(string, seq[string])];
    kind: string): tuple[found: bool; names: seq[string]] =
  for (k, v) in table:
    if k == kind:
      return (true, v)
  (false, @[])

proc toClaude*(p: AgentProfile): RenderedTarget =
  var notes, allowed, banned: seq[string]
  for action in ["allow", "ask", "deny"]:
    for r in listForAction(p, action):
      let (kind, pat) = parseRule(r)
      let hit = lookupTools(ClaudeTools, kind)
      if hit.found:
        for t in hit.names:
          let entry = if pat.len > 0: t & "(" & pat & ")" else: t
          if action == "deny": banned.add(entry) else: allowed.add(entry)
      else:
        notes.add(r & ": no such tool here; left out")
  if p.ask.len > 0:
    notes.add("ask rules are listed as allowed: Claude Code asks per your settings")
  if p.stateless:
    notes.add("stateless / memory: none is enforced natively by Magi; Claude Code ignores it")
  var front = @[
    "name: " & yamlQuote(p.name),
    "description: " & yamlQuote(if p.description.len >
        0: p.description else: p.name),
  ]
  if p.defaultAction == "deny":
    let toolsList = dedup(allowed)
    front.add("tools: " & yamlQuote(if toolsList.len > 0: toolsList.join(
        ", ") else: "Read"))
  elif p.defaultAction == "ask":
    notes.add("default ask: every tool not denied is available")
  if banned.len > 0:
    front.add("disallowedTools: " & yamlQuote(dedup(banned).join(", ")))
  if p.model.len > 0:
    front.add("model: " & yamlQuote(p.model))
  if p.skills.len > 0:
    front.add("skills: " & yamlInlineList(p.skills))
  RenderedTarget(
    target: "claude",
    relPath: ".claude/agents/" & p.name & ".md",
    content: "---\n" & front.join("\n") & "\n---\n\n" & p.prompt & "\n",
    notes: notes,
  )

proc toMuse*(p: AgentProfile): RenderedTarget =
  result = toClaude(p)
  result.target = "muse"
  result.relPath = ".config/muse/agents/" & p.name & ".md"
  for i in 0 .. result.notes.high:
    result.notes[i] = result.notes[i].replace("Claude Code", "Muse")

proc toOpencode*(p: AgentProfile): RenderedTarget =
  var notes: seq[string]
  let editAct = actionFor(p, "edit")
  let writeAct = actionFor(p, "write")
  let editPerm =
    if "deny" in [editAct, writeAct]: "deny"
    elif "ask" in [editAct, writeAct]: "ask"
    else: "allow"
  var bashKeys: seq[string]
  var bashMap = initTable[string, string]()
  for action in ["allow", "ask", "deny"]:
    for r in listForAction(p, action):
      let (kind, pat) = parseRule(r)
      if kind == "bash" and pat.len > 0 and pat notin bashMap:
        bashMap[pat] = action
        bashKeys.add(pat)
  let bashStar = actionFor(p, "bash")
  let webfetch = actionFor(p, "web.fetch")
  for r in p.allow & p.ask & p.deny:
    if parseRule(r).kind in ["read", "grep", "glob", "web.search", "task"]:
      notes.add(r & ": OpenCode has no per-agent rule for it")
  var front = @[
    "description: " & yamlQuote(if p.description.len >
        0: p.description else: p.name),
    "mode: subagent",
    "permission:",
    "  edit: " & editPerm,
  ]
  if bashKeys.len > 0:
    front.add("  bash:")
    for pat in bashKeys:
      front.add("    " & yamlQuote(pat) & ": " & bashMap[pat])
    front.add("    \"*\": " & bashStar)
  else:
    front.add("  bash: " & bashStar)
  front.add("  webfetch: " & webfetch)
  if p.model.len > 0 and '/' in p.model:
    front.add("model: " & yamlQuote(p.model))
  elif p.model.len > 0:
    notes.add("model '" & p.model & "' left out: OpenCode wants provider/model")
  if p.skills.len > 0:
    notes.add("skills are not limited per agent in OpenCode")
  RenderedTarget(
    target: "opencode",
    relPath: ".config/opencode/agents/" & p.name & ".md",
    content: "---\n" & front.join("\n") & "\n---\n\n" & p.prompt & "\n",
    notes: notes,
  )

proc toGemini*(p: AgentProfile): RenderedTarget =
  var notes, tools: seq[string]
  for (kind, names) in GeminiTools:
    let action = actionFor(p, kind)
    var patterned: seq[string]
    for r in p.allow & p.ask:
      let (rk, rp) = parseRule(r)
      if rk == kind and rp.len > 0:
        patterned.add(rp)
    if action in ["allow", "ask"]:
      tools.add(names)
    elif kind == "bash" and patterned.len > 0:
      notes.add("shell left out: Gemini CLI cannot limit it to " &
          patterned.join(", "))
  if p.ask.len > 0:
    notes.add("ask rules are allowed: Gemini CLI confirms per its own settings")
  for r in p.allow & p.ask:
    if parseRule(r).kind == "task":
      notes.add(r & ": not listed; Gemini CLI names built-in tools only")
  var front = @[
    "name: " & yamlQuote(p.name),
    "description: " & yamlQuote(if p.description.len >
        0: p.description else: p.name),
    "kind: local",
    "tools: " & yamlInlineList(tools),
  ]
  if p.model.startsWith("gemini"):
    front.add("model: " & yamlQuote(p.model))
  elif p.model.len > 0:
    notes.add("model '" & p.model & "' left out: not a Gemini model")
  if p.skills.len > 0:
    notes.add("skills are not limited per agent in Gemini CLI")
  RenderedTarget(
    target: "gemini",
    relPath: ".gemini/agents/" & p.name & ".md",
    content: "---\n" & front.join("\n") & "\n---\n\n" & p.prompt & "\n",
    notes: notes,
  )

proc toCodex*(p: AgentProfile): RenderedTarget =
  let editAct = actionFor(p, "edit")
  let writeAct = actionFor(p, "write")
  let sandbox = if "deny" in [editAct, writeAct]: "read-only" else: "workspace-write"
  var notes = @[
    "Codex uses sandbox_mode = '" & sandbox & "'",
    "use it with: codex --profile " & p.name,
  ]
  var lines = @[
    ("# " & p.name & ": " & p.description).strip(chars = {':', ' '},
        leading = false),
    "# Written by desk from AGENT.md.",
  ]
  let nonCodex = ["opus", "sonnet", "haiku", "claude", "gemini", "inherit"]
  if p.model.len > 0:
    var skip = false
    for prefix in nonCodex:
      if p.model.startsWith(prefix): skip = true
    if skip:
      notes.add("model '" & p.model & "' left out: not a Codex model")
    else:
      lines.add("model = \"" & p.model & "\"")
  lines.add("sandbox_mode = \"" & sandbox & "\"")
  lines.add("approval_policy = \"on-request\"")
  if p.prompt.len > 0:
    let escaped = p.prompt.replace("\\", "\\\\").replace("\"\"\"", "\\\"\\\"\\\"")
    lines.add("developer_instructions = \"\"\"\n" & escaped & "\n\"\"\"")
  RenderedTarget(
    target: "codex",
    relPath: ".codex/" & p.name & ".config.toml",
    content: lines.join("\n") & "\n",
    notes: notes,
  )

proc magiGrantFor(rule: string; notes: var seq[string]): string =
  let (kind, pat) = parseRule(rule)
  case kind
  of "read", "grep", "glob":
    if pat.len > 0 and '*' notin pat: "read:" & pat else: "read:*"
  of "edit", "write":
    if pat.len > 0 and '*' notin pat: "write:" & pat else: "write:*"
  of "bash":
    if pat.len == 0 or pat == "*": return "run:*"
    let cleaned = pat.strip(chars = {' ', '*'})
    if cleaned.len == 0: return "run:*"
    let parts = cleaned.splitWhitespace()
    if parts.len >= 2: "run:" & parts[0] & " " & parts[1]
    else: "run:" & parts[0]
  of "web.fetch", "web.search":
    if pat.len > 0 and '*' notin pat: "reach:" & pat else: "reach:*"
  of "task": ""
  else:
    notes.add(rule & ": no matching Magi grant verb; left out")
    ""

proc toMagi*(p: AgentProfile): RenderedTarget =
  var notes, allowGrants, askGrants, denyGrants: seq[string]
  let editAct = actionFor(p, "edit")
  let writeAct = actionFor(p, "write")
  let mode =
    if p.mode.len > 0: p.mode
    elif "deny" in [editAct, writeAct]: "plan"
    elif editAct == "allow" or writeAct == "allow": "edits"
    elif p.defaultAction == "deny": "locked"
    else: "ask"

  for r in p.allow:
    let g = magiGrantFor(r, notes)
    if g.len > 0: allowGrants.add(g)
  for r in p.ask:
    let g = magiGrantFor(r, notes)
    if g.len > 0: askGrants.add(g)
  for r in p.deny:
    let g = magiGrantFor(r, notes)
    if g.len > 0: denyGrants.add(g)
  if mode == "plan" and "write:*" notin denyGrants:
    denyGrants.add("write:*")

  var front = @[
    "description: " & yamlQuote(if p.description.len >
        0: p.description else: p.name),
    "mode: " & mode,
  ]
  if p.model.len > 0:
    let lower = p.model.toLowerAscii()
    let mapped =
      if lower in ["fast", "balanced", "deep"] or '/' in p.model: p.model
      elif lower.startsWith("haiku"):
        notes.add("model '" & p.model & "' mapped to Magi tier 'fast'")
        "fast"
      elif lower.startsWith("sonnet"):
        notes.add("model '" & p.model & "' mapped to Magi tier 'balanced'")
        "balanced"
      elif lower.startsWith("opus"):
        notes.add("model '" & p.model & "' mapped to Magi tier 'deep'")
        "deep"
      else: p.model
    front.add("model: " & yamlQuote(mapped))
  if p.thinking.len > 0:
    front.add("thinking: " & yamlQuote(p.thinking))
  if p.stateless:
    front.add("memory: none")
  elif p.memory.len > 0:
    front.add("memory: " & yamlQuote(p.memory))
  if p.skills.len > 0:
    front.add("skills_preload: " & yamlInlineList(dedup(p.skills)))
  let allowDedup = dedup(allowGrants)
  let askDedup = dedup(askGrants)
  let denyDedup = dedup(denyGrants)
  if allowDedup.len > 0: front.add("allow: " & yamlInlineList(allowDedup))
  if askDedup.len > 0: front.add("ask: " & yamlInlineList(askDedup))
  if denyDedup.len > 0: front.add("deny: " & yamlInlineList(denyDedup))
  if p.hasAgents:
    front.add("agents: " & yamlInlineList(dedup(p.agents)))
  elif actionFor(p, "task") == "deny":
    front.add("agents: []")
  RenderedTarget(
    target: "magi",
    relPath: ".config/magi/profiles/" & p.name & ".md",
    content: "---\n" & front.join("\n") & "\n---\n\n" & p.prompt & "\n",
    notes: notes,
  )

proc renderAllTargets*(p: AgentProfile): seq[RenderedTarget] =
  @[toClaude(p), toOpencode(p), toGemini(p), toCodex(p), toMuse(p), toMagi(p)]

# --- Store operations ---------------------------------------------------------

proc agentFile*(name: string; root = ""): string =
  agentsDir(root) / name / "AGENT.md"

proc listAgents*(root = ""): seq[AgentProfile] =
  let base = agentsDir(root)
  if not dirExists(base):
    return
  var names: seq[string]
  for kind, path in walkDir(base):
    if kind == pcDir and fileExists(path / "AGENT.md"):
      let name = extractFilename(path)
      if not name.startsWith("."):
        names.add(name)
  names.sort()
  for name in names:
    result.add(parseAgentProfile(readFile(base / name / "AGENT.md"), name))

proc loadAgent*(name: string; root = ""): tuple[found: bool;
    profile: AgentProfile; raw: string] =
  let path = agentFile(name, root)
  if not fileExists(path):
    return (false, AgentProfile(), "")
  let raw = readFile(path)
  (true, parseAgentProfile(raw, name), raw)

proc saveAgent*(name, content: string; root = "") =
  if not validName(name):
    raise newException(ValueError, "invalid agent name: " & name)
  atomicWriteFile(agentFile(name, root), content)

proc deleteAgent*(name: string; root = ""): bool =
  let dir = agentsDir(root) / name
  if not dirExists(dir):
    return false
  removeDir(dir)
  true

proc seedAgents*(force = false; root = ""): tuple[added, updated,
    skipped: int] =
  let dstBase = agentsDir(root)
  createDir(dstBase)
  var srcRoot = ""
  for assetDir in bundledAssetsDirs():
    if dirExists(assetDir / "agents"):
      srcRoot = assetDir / "agents"
      break
  if srcRoot.len == 0:
    return
  for kind, path in walkDir(srcRoot):
    if kind != pcDir or not fileExists(path / "AGENT.md"):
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
