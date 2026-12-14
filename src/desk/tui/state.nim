## In-process data loader, filtering, navigation helpers, and snapshot formatter.

import std/[sequtils, strutils]

import ../agents/render as agentRender
import ../agents/rules as agentRules
import ../agents/skills as agentSkills
import ../agents/tools as agentTools
import ../core/fs
import ../core/paths
import ../core/ui
import ../projects/locate
import ../projects/store as pstore
import ../projects/templates
import ./model

proc buildProjectsPillar(root: string): PillarData =
  let projects = pstore.listProjects(root)
  let tasks = pstore.listTasks(root = root)
  let plans = pstore.listPlans(root = root)
  let docs = pstore.listDocs(root = root)

  var projItems: seq[TuiItem]
  for p in projects:
    let pTasks = tasks.filterIt(it.project == p.name and it.state != "done")
    let pPlans = plans.filterIt(it.project == p.name)
    let pDocs = docs.filterIt(it.project == p.name)
    let co = p.primaryCheckout()
    var detail = @[
      "Project:     " & p.name & (if p.namespace.len > 0: "  [" & p.namespace &
          "]" else: ""),
      "Language:    " & noneIfEmpty(p.language),
      "Description: " & (if p.description.len > 0: p.description else: "—"),
      "Tags:        " & (if p.tags.len > 0: p.tags.join(", ") else: "—"),
      "",
      "Checkouts:",
    ]
    if p.checkouts.len == 0:
      detail.add("  (none)")
    else:
      for c in p.checkouts:
        detail.add("  · " & displayMachine(c.machine) & "  " & c.path)
    if pTasks.len > 0:
      detail.add("")
      detail.add("Open Tasks (" & $pTasks.len & "):")
      for t in pTasks[0 ..< min(pTasks.len, 8)]:
        let mark = if t.state == "doing": "◐" else: "○"
        detail.add("  " & mark & " #" & $t.number & " " & t.title)
    if pPlans.len > 0:
      detail.add("")
      detail.add("Plans (" & $pPlans.len & "):")
      for pl in pPlans[0 ..< min(pPlans.len, 5)]:
        detail.add("  ◆ #" & $pl.number & " " & pl.title & " (" & pl.state & ")")
    if pDocs.len > 0:
      detail.add("")
      detail.add("Docs (" & $pDocs.len & "):")
      for d in pDocs[0 ..< min(pDocs.len, 6)]:
        detail.add("  ▤ " & d.relPath & "  (" & $d.size & " B)")

    projItems.add(TuiItem(
      id: p.name,
      title: p.name,
      meta: displayMachine(co.machine) & " · " & (if co.path.len >
          0: co.path else: "no checkout"),
      badge: if pTasks.len > 0: $pTasks.len & " todo" elif p.language.len >
          0: p.language else: "",
      badgeKind: if pTasks.len > 0: "warn" else: "accent",
      detail: detail,
    ))

  var taskItems: seq[TuiItem]
  for state in ["doing", "todo", "done"]:
    for t in tasks:
      if t.state != state: continue
      let prio = ["low", "normal", "high"][clamp(t.priority, 0, 2)]
      var detail = @[
        "Task:     " & t.project & " #" & $t.number,
        "Title:    " & t.title,
        "State:    " & t.state,
        "Priority: " & prio,
        "Plan:     " & (if t.planNumber > 0: "#" & $t.planNumber else: "—"),
        "Due:      " & (if t.due.len > 0: t.due else: "—"),
        "Updated:  " & displayStamp(t.updatedAt),
      ]
      if t.notes.strip().len > 0:
        detail.add("")
        detail.add("Notes:")
        for line in t.notes.splitLines(): detail.add("  " & line)
      taskItems.add(TuiItem(
        id: t.project & ":" & $t.number,
        title: t.title,
        meta: "@" & t.project & " #" & $t.number & (if t.planNumber >
            0: " +plan#" & $t.planNumber else: ""),
        badge: if t.state == "done": "done" elif prio ==
            "high": "high" else: t.state,
        badgeKind: if t.state == "done": "ok" elif prio ==
            "high": "bad" elif t.state == "doing": "warn" else: "info",
        detail: detail,
      ))

  var planItems: seq[TuiItem]
  for pl in plans:
    let linked = tasks.filterIt(it.project == pl.project and it.planNumber == pl.number)
    let doneCount = linked.filterIt(it.state == "done").len
    var detail = @[
      "Plan:     " & pl.project & " #" & $pl.number,
      "Title:    " & pl.title,
      "State:    " & pl.state,
      "Progress: " & $doneCount & "/" & $linked.len & " tasks done",
      "Updated:  " & displayStamp(pl.updatedAt),
    ]
    if pl.notes.strip().len > 0:
      detail.add("")
      for line in pl.notes.splitLines(): detail.add("  " & line)
    if linked.len > 0:
      detail.add("")
      detail.add("Tasks:")
      for t in linked:
        let mark =
          if t.state == "done": "●"
          elif t.state == "doing": "◐"
          else: "○"
        detail.add("  " & mark & " #" & $t.number & " " & t.title)
    planItems.add(TuiItem(
      id: pl.project & ":" & $pl.number,
      title: pl.title,
      meta: "@" & pl.project & " plan #" & $pl.number,
      badge: $doneCount & "/" & $linked.len,
      badgeKind: if pl.state == "closed": "ok" else: "accent",
      detail: detail,
    ))

  var docItems: seq[TuiItem]
  for d in docs:
    let content = pstore.readDoc(d.project, d.relPath, root)
    var detail = @[
      "Doc:     " & d.project & "/" & d.relPath,
      "Size:    " & $d.size & " bytes",
      "",
    ]
    if content.found:
      let lines = content.content.splitLines()
      for line in lines[0 ..< min(lines.len, 40)]:
        detail.add(line)
    docItems.add(TuiItem(
      id: d.project & ":" & d.relPath,
      title: d.relPath,
      meta: "@" & d.project,
      badge: $d.size & " B",
      badgeKind: "info",
      detail: detail,
    ))

  PillarData(
    kind: pkProjects,
    scopes: @[
      ScopeData(name: "Projects", empty: "No projects. Press `a` or run `desk project add`.",
          items: projItems),
      ScopeData(name: "Tasks", empty: "No tasks. Press `a` to add one.",
          items: taskItems),
      ScopeData(name: "Plans", empty: "No plans. Run `desk project plan add TITLE`.",
          items: planItems),
      ScopeData(name: "Docs", empty: "No docs. Run `desk project doc edit notes.md`.",
          items: docItems),
    ],
  )

proc buildTemplatesPillar(root: string): PillarData =
  let tpls = listTemplates(root)
  var tplItems: seq[TuiItem]
  for s in tpls:
    var detail = @[
      "Template:    " & s.name,
      "Language:    " & noneIfEmpty(s.language),
      "Flavours:    " & flavourSummary(s),
      "Path:        " & templatePath(s),
      "Description: " & (if s.description.len > 0: s.description else: "—"),
      "Tags:        " & (if s.tags.len > 0: s.tags.join(", ") else: "—"),
    ]
    tplItems.add(TuiItem(
      id: s.name,
      title: s.name,
      meta: if s.description.len > 0: s.description else: templatePath(s),
      badge: s.language,
      badgeKind: "ok",
      detail: detail,
    ))

  PillarData(
    kind: pkTemplates,
    scopes: @[
      ScopeData(name: "Templates", empty: "No templates. Run `desk template seed`.",
          items: tplItems),
    ],
  )

proc buildAgentsPillar(root: string): PillarData =
  let installed = agentTools.installedTools()
  let profiles = agentRender.listAgents(root)
  let skills = agentSkills.listSkills(root)
  let ruleScopes = agentRules.listRuleScopes(root)
  let targetCount = agentTools.skillTargets().len

  var profItems: seq[TuiItem]
  for p in profiles:
    var detail = @[
      "Profile:  " & p.name,
      "Role:     " & (if p.description.len > 0: p.description else: "—"),
      "Model:    " & (if p.model.len > 0: p.model else: "default"),
      "Mode:     " & (if p.mode.len > 0: p.mode else: "auto"),
      "Thinking: " & (if p.thinking.len > 0: p.thinking else: "—"),
      "Default:  " & p.defaultAction,
      "Skills:   " & (if p.skills.len > 0: p.skills.join(", ") else: "—"),
      "",
      "Installed targets (" & $installed.len & "):",
    ]
    for r in agentRender.renderAllTargets(p):
      let mark = if r.target in installed: "● " else: "· "
      detail.add("  " & mark & padRight(r.target, 10) & "~/" & r.relPath)
    if p.prompt.len > 0:
      detail.add("")
      detail.add("Prompt:")
      let lines = p.prompt.splitLines()
      for line in lines[0 ..< min(lines.len, 18)]:
        detail.add("  " & line)
    profItems.add(TuiItem(
      id: p.name,
      title: p.name,
      meta: if p.description.len > 0: p.description else: "AGENT.md",
      badge: if p.mode.len > 0: p.mode else: $installed.len & " tools",
      badgeKind: "accent",
      detail: detail,
    ))

  var skillItems: seq[TuiItem]
  for s in skills:
    var detail = @[
      "Skill:  " & s.name,
      "Path:   " & s.dir,
      "Files:  " & $s.fileCount,
      "Linked: " & (if s.linkedTools.len > 0: s.linkedTools.join(
          ", ") else: "not linked (press `p`)"),
      "",
      "Description:",
      "  " & (if s.description.len > 0: s.description else: "—"),
    ]
    skillItems.add(TuiItem(
      id: s.name,
      title: s.name,
      meta: if s.description.len > 0: s.description else: s.dir,
      badge: $s.linkedTools.len & "/" & $targetCount,
      badgeKind: if s.linkedTools.len == targetCount and targetCount >
      0: "ok" else: "warn",
      detail: detail,
    ))

  var ruleItems: seq[TuiItem]
  for sc in ruleScopes:
    let r = agentRules.readRule(sc, root)
    var detail = @["Scope: " & sc, ""]
    if r.found:
      let lines = r.content.splitLines()
      for line in lines[0 ..< min(lines.len, 35)]: detail.add(line)
    ruleItems.add(TuiItem(
      id: sc,
      title: sc,
      meta: if sc == "global": "written to every installed coding tool" else: "written to project AGENTS.md",
      badge: "AGENTS.md",
      badgeKind: "ok",
      detail: detail,
    ))

  PillarData(
    kind: pkAgents,
    scopes: @[
      ScopeData(name: "Profiles", empty: "No agent profiles. Press `a` or run `desk agent seed`.",
          items: profItems),
      ScopeData(name: "Skills", empty: "No skills. Press `i` to install or run `desk agent skill seed`.",
          items: skillItems),
      ScopeData(name: "Rules", empty: "No rules. Run `desk agent rule edit`.",
          items: ruleItems),
    ],
  )

proc loadTuiSnapshot*(root = ""): TuiSnapshot =
  let base = if root.len > 0: root else: dataRoot()
  result.dataDir = base
  {.cast(gcsafe).}:
    result.pillars[pkProjects] = buildProjectsPillar(base)
    result.pillars[pkTemplates] = buildTemplatesPillar(base)
    result.pillars[pkAgents] = buildAgentsPillar(base)

proc currentScope*(m: DeskApp): ScopeData =
  let p = m.data.pillars[m.pillar]
  let idx = clamp(m.scopeIdx[m.pillar], 0, max(0, p.scopes.high))
  if p.scopes.len > 0: p.scopes[idx] else: ScopeData()

proc filteredItems*(m: DeskApp): seq[TuiItem] =
  let sc = currentScope(m)
  let needle = m.filter.strip().toLowerAscii()
  if needle.len == 0:
    return sc.items
  for item in sc.items:
    let hay = (item.title & " " & item.meta & " " & item.badge).toLowerAscii()
    if needle in hay:
      result.add(item)

proc selectedItem*(m: DeskApp): tuple[found: bool; item: TuiItem] =
  let items = filteredItems(m)
  if items.len == 0:
    return (false, TuiItem())
  let idx = clamp(m.cursor, 0, items.high)
  (true, items[idx])

proc clampSelection*(m: DeskApp) =
  let items = filteredItems(m)
  if items.len == 0:
    m.cursor = 0
    m.scroll = 0
    return
  m.cursor = clamp(m.cursor, 0, items.high)
  let visible = max(3, m.height - 8)
  if m.cursor < m.scroll:
    m.scroll = m.cursor
  elif m.cursor >= m.scroll + visible:
    m.scroll = m.cursor - visible + 1

proc pillarFromName*(name: string): PillarKind =
  case name.strip().toLowerAscii()
  of "templates", "template": pkTemplates
  of "agents", "agent": pkAgents
  else: pkProjects

proc renderSnapshot*(snap: TuiSnapshot): string =
  var lines = @["desk · " & snap.dataDir, ""]
  for pk in PillarKind:
    let p = snap.pillars[pk]
    var counts: seq[string]
    for sc in p.scopes:
      counts.add(sc.name & ": " & $sc.items.len)
    lines.add($pk & ":  " & counts.join("  ·  "))
  lines.join("\n") & "\n"
