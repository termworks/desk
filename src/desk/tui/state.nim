## Snapshot loader, multi-layer drill-down builders, pagination, and search helpers.

import std/[json, os, sequtils, strutils, tables]

import ../agents/render as agentRender
import ../agents/rules as agentRules
import ../agents/skills as agentSkills
import ../agents/tools as agentTools
import ../core/fs
import ../core/paths
import ../core/ui
import ../projects/locate
import ../projects/search as psearch
import ../projects/status as pstatus
import ../projects/store as pstore
import ../projects/templates
import ../projects/types as ptypes
import ./model

const CardHeight* = 3

proc firstPreviewLine(text: string; fallback = ""): string =
  var inFront = false
  var lineNo = 0
  for raw in text.splitLines():
    let s = raw.strip()
    if lineNo == 0 and s == "---":
      inFront = true
      inc lineNo
      continue
    if inFront:
      if s == "---":
        inFront = false
      inc lineNo
      continue
    inc lineNo
    if s.len == 0:
      continue
    let cleaned = s.strip(leading = true, trailing = false, chars = {'#', ' ',
        '-', '*'})
    if cleaned.len > 0:
      return cleaned
  fallback

proc filePreviewLines(path: string; maxLines = 400): seq[string] =
  if not fileExists(path):
    return @["(file not found: " & path & ")"]
  let raw = try: readFile(path) except CatchableError: return @["(unreadable file)"]
  if '\0' in raw:
    return @["(binary file — " & formatBytes(raw.len.int64) & ")"]
  let lines = raw.splitLines()
  let lim = min(lines.len, maxLines)
  for i in 0 ..< lim:
    result.add(lines[i])
  if lines.len > maxLines:
    result.add("")
    result.add("… (" & $(lines.len - maxLines) & " more lines — press `e` to open in $EDITOR)")

proc readSkillOriginUrl(skillDir: string): string =
  let originPath = skillDir / ".desk-origin.json"
  if not fileExists(originPath):
    return ""
  try:
    let node = parseFile(originPath)
    let url = node{"url"}.getStr()
    if url.len > 0:
      return url.replace("https://github.com/", "").replace("https://",
          "").replace(".git", "")
  except CatchableError:
    discard
  ""

proc gitSummary(st: pstatus.RepoState): tuple[badge, kind, dot: string] =
  if st.missing:
    return ("missing", "bad", "bad")
  if st.notRepo:
    return ("no-git", "mute", "info")
  var parts: seq[string]
  if st.branch.len > 0:
    parts.add(st.branch)
  if st.dirty > 0:
    parts.add("*" & $st.dirty)
  if st.ahead.len > 0 and st.ahead != "0/0":
    let lr = st.ahead.split('/')
    if lr.len == 2:
      if lr[1] != "0": parts.add("↑" & lr[1])
      if lr[0] != "0": parts.add("↓" & lr[0])
  if st.stashes > 0:
    parts.add("$" & $st.stashes)
  if st.dirty > 0:
    return (parts.join(" "), "warn", "warn")
  if parts.len > 0:
    return (parts.join(" ") & " ✓", "ok", "ok")
  ("clean ✓", "ok", "ok")

proc taskToItem(t: ptypes.Task; root: string; showProject = true): TuiItem =
  let prio = ["low", "normal", "high"][clamp(t.priority, 0, 2)]
  let filePath = pstore.tasksDir(t.project, root) / ($t.number & ".md")
  var detail = @[
    "Task:     " & t.project & " #" & $t.number,
    "Title:    " & t.title,
    "State:    " & t.state & "   Priority: " & prio,
    "Plan:     " & (if t.planNumber > 0: "#" & $t.planNumber else: "—") &
      "   Due: " & (if t.due.len > 0: t.due else: "—"),
    "Updated:  " & displayStamp(t.updatedAt),
    "File:     " & filePath,
  ]
  if t.notes.strip().len > 0:
    detail.add("")
    for line in t.notes.splitLines():
      detail.add(line)
  else:
    detail.add("")
    detail.add("(no notes — press `e` to edit in $EDITOR)")

  let dot =
    if t.state == "done": "ok"
    elif t.priority == 2: "bad"
    elif t.state == "doing": "warn"
    else: "info"
  var badge =
    if t.state == "done": "done ✓"
    elif t.state == "doing": "doing"
    else: "todo"
  if t.priority == 2 and t.state != "done":
    badge = "!high · " & badge
  elif t.priority == 0 and t.state != "done":
    badge = "low · " & badge
  let badgeKind =
    if t.state == "done": "ok"
    elif t.priority == 2: "bad"
    elif t.state == "doing": "warn"
    else: "info"

  var metaParts: seq[string]
  if showProject:
    metaParts.add("@" & t.project)
  metaParts.add("#" & $t.number)
  if t.planNumber > 0:
    metaParts.add("+plan#" & $t.planNumber)
  if t.due.len > 0:
    metaParts.add("due " & t.due)

  let sub = firstPreviewLine(t.notes,
      "no notes · press e to edit in $EDITOR")
  TuiItem(
    id: t.project & ":" & $t.number,
    kind: ikTask,
    title: t.title,
    meta: metaParts.join(" · "),
    metaRight: displayStamp(t.updatedAt),
    subtitle: sub,
    badge: badge,
    badgeKind: badgeKind,
    dotKind: dot,
    editPath: filePath,
    drillable: false,
    detail: detail,
  )

proc planToItem(pl: ptypes.Plan; tasks: seq[ptypes.Task]; root: string;
    showProject = true): TuiItem =
  let linked = tasks.filterIt(it.project == pl.project and it.planNumber == pl.number)
  let doneCount = linked.filterIt(it.state == "done").len
  let filePath = pstore.plansDir(pl.project, root) / ($pl.number & ".md")
  var detail = @[
    "Plan:     " & pl.project & " #" & $pl.number,
    "Title:    " & pl.title,
    "State:    " & pl.state & "   Progress: " & $doneCount & "/" & $linked.len &
    " tasks",
    "Updated:  " & displayStamp(pl.updatedAt),
    "File:     " & filePath,
  ]
  if pl.notes.strip().len > 0:
    detail.add("")
    for line in pl.notes.splitLines():
      detail.add(line)
  if linked.len > 0:
    detail.add("")
    detail.add("Linked Tasks (" & $doneCount & "/" & $linked.len & "):")
    for t in linked:
      let mark =
        if t.state == "done": "●"
        elif t.state == "doing": "◐"
        else: "○"
      detail.add("  " & mark & " #" & $t.number & " " & t.title)

  let metaPrefix = if showProject: "@" & pl.project & " · " else: ""
  let prog = $doneCount & "/" & $linked.len & " done"
  let badge = if pl.state == "closed": "closed · " & prog else: prog
  TuiItem(
    id: pl.project & ":" & $pl.number,
    kind: ikPlan,
    title: pl.title,
    meta: metaPrefix & "plan #" & $pl.number & " · " & pl.state,
    metaRight: displayStamp(pl.updatedAt),
    subtitle: firstPreviewLine(pl.notes,
        "press Enter to view tasks · e to edit"),
    badge: badge,
    badgeKind: if pl.state == "closed": "ok" else: "accent",
    dotKind: if pl.state == "closed": "ok" else: "accent",
    editPath: filePath,
    drillable: true,
    detail: detail,
  )

proc docToItem(d: ptypes.DocEntry; root: string; showProject = true): TuiItem =
  let filePath = pstore.docsDir(d.project, root) / d.relPath
  let content = pstore.readDoc(d.project, d.relPath, root)
  var detail = @[
    "Doc:   " & d.project & "/" & d.relPath,
    "Size:  " & formatBytes(d.size.int64),
    "File:  " & filePath,
    "",
  ]
  var preview = "empty document · press e to edit in $EDITOR"
  if content.found:
    preview = firstPreviewLine(content.content, preview)
    detail.add(filePreviewLines(filePath))

  let meta = if showProject: "@" & d.project & " · docs/" &
      d.relPath else: "docs/" & d.relPath
  TuiItem(
    id: d.project & ":" & d.relPath,
    kind: ikDoc,
    title: d.relPath,
    meta: meta,
    metaRight: formatBytes(d.size.int64),
    subtitle: preview,
    badge: formatBytes(d.size.int64),
    badgeKind: "info",
    dotKind: "info",
    editPath: filePath,
    drillable: false,
    detail: detail,
  )

proc buildProjectsPillar(root: string;
    gitStates: Table[string, pstatus.RepoState]): PillarData =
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
    let hasGit = gitStates.hasKey(p.name)
    var detail = @[
      "Project:     " & p.name & (if p.namespace.len > 0: "  [" & p.namespace &
          "]" else: ""),
      "Language:    " & noneIfEmpty(p.language) &
        (if p.framework.len > 0: " (" & p.framework & ")" else: ""),
      "Description: " & (if p.description.len > 0: p.description else: "—"),
      "Tags:        " & (if p.tags.len > 0: p.tags.join(", ") else: "—"),
      "Config:      " & pstore.projectFile(p.name, root),
    ]
    if hasGit:
      let gs = gitSummary(gitStates[p.name])
      detail.add("Git:         " & gs.badge)
    detail.add("")
    detail.add("Checkouts:")
    if p.checkouts.len == 0:
      detail.add("  (none)")
    else:
      for c in p.checkouts:
        detail.add("  · " & displayMachine(c.machine) & "  " & c.path)
    if pTasks.len > 0:
      detail.add("")
      detail.add("Open Tasks (" & $pTasks.len & "):")
      for t in pTasks:
        let mark = if t.state == "doing": "◐" else: "○"
        detail.add("  " & mark & " #" & $t.number & " " & t.title)
    if pPlans.len > 0:
      detail.add("")
      detail.add("Plans (" & $pPlans.len & "):")
      for pl in pPlans:
        detail.add("  ◆ #" & $pl.number & " " & pl.title & " (" & pl.state & ")")
    if pDocs.len > 0:
      detail.add("")
      detail.add("Docs (" & $pDocs.len & "):")
      for d in pDocs:
        detail.add("  ▤ " & d.relPath & "  (" & formatBytes(d.size.int64) & ")")

    var badge = ""
    var badgeKind = "accent"
    var dotKind = if co.path.len > 0 and dirExists(co.path): "ok" else: "mute"
    if hasGit:
      let gs = gitSummary(gitStates[p.name])
      badge = gs.badge
      badgeKind = gs.kind
      dotKind = gs.dot
    elif pTasks.len > 0:
      badge = $pTasks.len & " todo"
      badgeKind = "warn"
    elif p.language.len > 0:
      badge = p.language

    var metaParts: seq[string]
    if p.language.len > 0:
      metaParts.add(p.language)
    if p.namespace.len > 0 and p.namespace != "default":
      metaParts.add("[" & p.namespace & "]")
    metaParts.add($pTasks.len & " tasks · " & $pPlans.len & " plans · " &
        $pDocs.len & " docs")
    let rightMeta = if p.tags.len > 0: p.tags.join(",") else: displayMachine(co.machine)
    let sub =
      if p.description.len > 0: p.description
      elif co.path.len > 0: co.path
      else: "no local checkout · press Enter to browse · e to edit"

    projItems.add(TuiItem(
      id: p.name,
      kind: ikProject,
      title: p.name,
      meta: metaParts.join(" · "),
      metaRight: rightMeta,
      subtitle: sub,
      badge: badge,
      badgeKind: badgeKind,
      dotKind: dotKind,
      editPath: pstore.projectFile(p.name, root),
      drillable: true,
      detail: detail,
    ))

  var taskItems: seq[TuiItem]
  for state in ["doing", "todo", "done"]:
    for t in tasks:
      if t.state == state:
        taskItems.add(taskToItem(t, root, true))

  var planItems: seq[TuiItem]
  for pl in plans:
    planItems.add(planToItem(pl, tasks, root, true))

  var docItems: seq[TuiItem]
  for d in docs:
    docItems.add(docToItem(d, root, true))

  PillarData(
    kind: pkProjects,
    scopes: @[
      ScopeData(name: "Projects",
          empty: "No projects. Press `a` to add or `D` to discover a folder.",
          items: projItems),
      ScopeData(name: "Tasks", empty: "No tasks. Press `a` to add one.",
          items: taskItems),
      ScopeData(name: "Plans", empty: "No plans. Press `a` to add one.",
          items: planItems),
      ScopeData(name: "Docs", empty: "No docs. Press `a` to create a doc in $EDITOR.",
          items: docItems),
    ],
  )

proc buildTemplatesPillar(root: string): PillarData =
  let tpls = listTemplates(root)
  let storeT = templatesDir(root).normalizedPath()
  var tplItems: seq[TuiItem]
  for s in tpls:
    let tpath = templatePath(s)
    let inStore = tpath.normalizedPath().startsWith(storeT)
    let files = agentSkills.collectFiles(tpath)
    var detail = @[
      "Template:    " & s.name & (if inStore: "  (store)" else: "  (bundled)"),
      "Language:    " & noneIfEmpty(s.language),
      "Flavours:    " & flavourSummary(s),
      "Path:        " & tpath,
      "Files:       " & $files.len,
      "Description: " & (if s.description.len > 0: s.description else: "—"),
      "Tags:        " & (if s.tags.len > 0: s.tags.join(", ") else: "—"),
      "",
      "template.lua:",
    ]
    detail.add(filePreviewLines(tpath / ManifestName, 160))

    let flav = flavourSummary(s)
    var metaParts = @[if inStore: "store" else: "bundled", $files.len & " files"]
    if flav != "None" and flav.len > 0:
      metaParts.add(flav)
    tplItems.add(TuiItem(
      id: s.name,
      kind: ikTemplate,
      title: s.name,
      meta: metaParts.join(" · "),
      metaRight: if s.tags.len > 0: s.tags.join(",") else: s.language,
      subtitle: if s.description.len > 0: s.description else: tpath,
      badge: if s.language.len > 0: s.language else: (
          if inStore: "store" else: "bundled"),
      badgeKind: if inStore: "ok" else: "info",
      dotKind: if inStore: "ok" else: "info",
      editPath: tpath / ManifestName,
      drillable: true,
      readOnly: not inStore,
      detail: detail,
    ))

  PillarData(
    kind: pkTemplates,
    scopes: @[
      ScopeData(name: "Templates",
          empty: "No templates. Press `B` to seed bundled templates or `a` to create one.",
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
    let filePath = agentRender.agentFile(p.name, root)
    var detail = @[
      "Profile:  " & p.name,
      "Role:     " & (if p.description.len > 0: p.description else: "—"),
      "Model:    " & (if p.model.len > 0: p.model else: "default") &
        "   Mode: " & (if p.mode.len > 0: p.mode else: "auto") &
        "   Default: " & p.defaultAction,
      "Skills:   " & (if p.skills.len > 0: p.skills.join(", ") else: "—"),
      "File:     " & filePath,
      "",
      "Installed targets (" & $installed.len & "):",
    ]
    for r in agentRender.renderAllTargets(p):
      let mark = if r.target in installed: "● " else: "· "
      detail.add("  " & mark & padRight(r.target, 10) & "~/" & r.relPath)
    if p.prompt.len > 0:
      detail.add("")
      detail.add("Prompt:")
      for line in p.prompt.splitLines():
        detail.add(line)

    var metaParts: seq[string]
    if p.model.len > 0: metaParts.add("model:" & p.model)
    if p.mode.len > 0: metaParts.add("mode:" & p.mode)
    metaParts.add($installed.len & " tools")
    if p.skills.len > 0: metaParts.add($p.skills.len & " skills")

    profItems.add(TuiItem(
      id: p.name,
      kind: ikAgent,
      title: p.name,
      meta: metaParts.join(" · "),
      metaRight: p.defaultAction,
      subtitle: if p.description.len > 0: p.description else: filePath,
      badge: if p.mode.len > 0: p.mode else: $installed.len & " tools",
      badgeKind: "accent",
      dotKind: "accent",
      editPath: filePath,
      drillable: true,
      detail: detail,
    ))

  var skillItems: seq[TuiItem]
  for s in skills:
    let skillMd = s.dir / "SKILL.md"
    let originUrl = readSkillOriginUrl(s.dir)
    let files = agentSkills.collectFiles(s.dir)
    var detail = @[
      "Skill:   " & s.name,
      "Path:    " & s.dir,
      "Files:   " & $s.fileCount,
      "Linked:  " & (if s.linkedTools.len > 0: s.linkedTools.join(
          ", ") else: "not linked (press `p`)"),
    ]
    if originUrl.len > 0:
      detail.add("Origin:  " & originUrl & "  (press `u` to update)")
    detail.add("")
    detail.add("Files (press Enter to browse & edit any file):")
    for f in files[0 ..< min(files.len, 16)]:
      detail.add("  · " & padRight(f.relPath, 34) & formatBytes(f.size))
    if files.len > 16:
      detail.add("  … +" & $(files.len - 16) & " more files")
    if fileExists(skillMd):
      detail.add("")
      detail.add("SKILL.md:")
      detail.add(filePreviewLines(skillMd, 200))

    let fullyLinked = s.linkedTools.len == targetCount and targetCount > 0
    var metaParts = @[$s.fileCount & " files"]
    if s.linkedTools.len > 0:
      metaParts.add(s.linkedTools.join(" "))
    else:
      metaParts.add("unlinked")
    var badge = $s.linkedTools.len & "/" & $targetCount & (
        if fullyLinked: " ✓" else: "")
    if originUrl.len > 0:
      badge = "git · " & badge
    skillItems.add(TuiItem(
      id: s.name,
      kind: ikSkill,
      title: s.name,
      meta: metaParts.join(" · "),
      metaRight: if originUrl.len > 0: originUrl else: "local",
      subtitle: if s.description.len > 0: s.description else: s.dir,
      badge: badge,
      badgeKind: if fullyLinked: "ok" else: "warn",
      dotKind: if fullyLinked: "ok" else: "warn",
      editPath: skillMd,
      drillable: true,
      detail: detail,
    ))

  var ruleItems: seq[TuiItem]
  for sc in ruleScopes:
    let filePath = agentRules.ruleFile(sc, root)
    let r = agentRules.readRule(sc, root)
    let lineCount = if r.found: r.content.splitLines().len else: 0
    let byteCount = if r.found: r.content.len.int64 else: 0'i64
    var detail = @[
      "Rule Scope: " & sc,
      "File:       " & filePath,
      "Size:       " & $lineCount & " lines · " & formatBytes(byteCount),
      "",
    ]
    if r.found:
      detail.add(filePreviewLines(filePath))

    let targetDesc =
      if sc == "global": "CLAUDE.md · GEMINI.md · AGENTS.md (" &
          $installed.len & " tools)"
      else: "@" & sc & " -> AGENTS.md"
    ruleItems.add(TuiItem(
      id: sc,
      kind: ikRule,
      title: sc,
      meta: targetDesc,
      metaRight: $lineCount & " lines",
      subtitle: firstPreviewLine(r.content,
          "empty rule · press e to edit in $EDITOR"),
      badge: formatBytes(byteCount),
      badgeKind: "ok",
      dotKind: "ok",
      editPath: filePath,
      drillable: false,
      detail: detail,
    ))

  PillarData(
    kind: pkAgents,
    scopes: @[
      ScopeData(name: "Profiles",
          empty: "No agent profiles. Press `a` to create or `B` to seed bundled.",
          items: profItems),
      ScopeData(name: "Skills",
          empty: "No skills. Press `a` to create, `i` to install, or `B` to seed.",
          items: skillItems),
      ScopeData(name: "Rules",
          empty: "No rules. Press `a` to create global or project rules.",
          items: ruleItems),
    ],
  )

# --- Layer 2 / Layer 3 Drill-Down Builders ------------------------------------

proc buildProjectDrill*(projName, root: string;
    gitStates: Table[string, pstatus.RepoState]): DrillFrame =
  let loaded = pstore.loadProject(projName, root)
  let tasks = pstore.listTasks(project = projName, root = root)
  let plans = pstore.listPlans(project = projName, root = root)
  let docs = pstore.listDocs(project = projName, root = root)

  var taskItems: seq[TuiItem]
  for state in ["doing", "todo", "done"]:
    for t in tasks:
      if t.state == state:
        taskItems.add(taskToItem(t, root, false))

  var planItems: seq[TuiItem]
  for pl in plans:
    planItems.add(planToItem(pl, tasks, root, false))

  var docItems: seq[TuiItem]
  for d in docs:
    docItems.add(docToItem(d, root, false))

  var ruleItems: seq[TuiItem]
  let rulePath = agentRules.ruleFile(projName, root)
  let r = agentRules.readRule(projName, root)
  if r.found:
    let lc = r.content.splitLines().len
    ruleItems.add(TuiItem(
      id: projName,
      kind: ikRule,
      title: projName & " AGENTS.md",
      meta: "project rule · applied to checkout/AGENTS.md",
      metaRight: $lc & " lines",
      subtitle: firstPreviewLine(r.content, "press e to edit"),
      badge: formatBytes(r.content.len.int64),
      badgeKind: "ok",
      dotKind: "ok",
      editPath: rulePath,
      detail: filePreviewLines(rulePath),
    ))

  var infoItems: seq[TuiItem]
  if loaded.found:
    let p = loaded.project
    let pFile = pstore.projectFile(p.name, root)
    infoItems.add(TuiItem(
      id: p.name,
      kind: ikProject,
      title: "project.toml",
      meta: noneIfEmpty(p.language) & " · namespace:" & p.namespace,
      metaRight: if p.tags.len > 0: p.tags.join(",") else: "—",
      subtitle: if p.description.len > 0: p.description else: pFile,
      badge: if gitStates.hasKey(p.name): gitSummary(gitStates[
          p.name]).badge else: "config",
      badgeKind: if gitStates.hasKey(p.name): gitSummary(gitStates[
          p.name]).kind else: "accent",
      dotKind: "accent",
      editPath: pFile,
      detail: filePreviewLines(pFile),
    ))

  DrillFrame(
    kind: dkProject,
    id: projName,
    label: projName,
    scopes: @[
      ScopeData(name: "Tasks", empty: "No tasks in " & projName &
          ". Press `a` to add one.", items: taskItems),
      ScopeData(name: "Plans", empty: "No plans in " & projName &
          ". Press `a` to add one.", items: planItems),
      ScopeData(name: "Docs", empty: "No docs in " & projName &
          ". Press `a` to create one in $EDITOR.", items: docItems),
      ScopeData(name: "Rules", empty: "No project rule for " & projName &
          ". Press `a` or `e` to create AGENTS.md.", items: ruleItems),
      ScopeData(name: "Config", empty: "Missing project.toml",
          items: infoItems),
    ],
  )

proc buildPlanDrill*(planId, root: string): DrillFrame =
  let parts = planId.split(':', 1)
  if parts.len != 2:
    return DrillFrame(kind: dkPlan, id: planId, label: planId)
  let proj = parts[0]
  let num = try: parseInt(parts[1]) except ValueError: 0
  let loaded = pstore.loadPlan(proj, num, root)
  let allTasks = pstore.listTasks(project = proj, root = root)
  let linked = allTasks.filterIt(it.planNumber == num)
  let planFile = pstore.plansDir(proj, root) / ($num & ".md")

  var taskItems: seq[TuiItem]
  for state in ["doing", "todo", "done"]:
    for t in linked:
      if t.state == state:
        taskItems.add(taskToItem(t, root, false))

  let noteTitle = if loaded.found: loaded.plan.title else: "Plan #" & $num
  let noteItems = @[TuiItem(
    id: planId,
    kind: ikPlan,
    title: noteTitle,
    meta: "@" & proj & " · plan #" & $num,
    metaRight: if loaded.found: loaded.plan.state else: "open",
    subtitle: "press e to edit full plan markdown in $EDITOR",
    badge: if loaded.found: loaded.plan.state else: "open",
    badgeKind: "accent",
    dotKind: "accent",
    editPath: planFile,
    detail: filePreviewLines(planFile),
  )]

  DrillFrame(
    kind: dkPlan,
    id: planId,
    label: "#" & $num & " " & noteTitle,
    scopes: @[
      ScopeData(name: "Tasks",
          empty: "No tasks in plan #" & $num &
          ". Press `a` to add a task linked to this plan.",
          items: taskItems),
      ScopeData(name: "Plan Doc", empty: "Missing plan file", items: noteItems),
    ],
  )

proc buildSkillDrill*(skillName, root: string): DrillFrame =
  let dir = skillsDir(root) / skillName
  let files = agentSkills.collectFiles(dir)
  var fileItems: seq[TuiItem]
  for f in files:
    let isMain = f.relPath == "SKILL.md"
    let ext = splitFile(f.relPath).ext.strip(chars = {'.'})
    let previewLines = filePreviewLines(f.fullPath)
    let sub =
      if previewLines.len > 0 and not previewLines[0].startsWith("(binary"):
        firstPreviewLine(previewLines.join("\n"), f.fullPath)
      elif previewLines.len > 0: previewLines[0]
      else: f.fullPath
    fileItems.add(TuiItem(
      id: skillName & ":" & f.relPath,
      kind: ikSkillFile,
      title: f.relPath,
      meta: "skills/" & skillName & "/" & f.relPath,
      metaRight: if ext.len > 0: ext else: "file",
      subtitle: sub,
      badge: formatBytes(f.size),
      badgeKind: if isMain: "ok" else: "info",
      dotKind: if isMain: "ok" else: "info",
      editPath: f.fullPath,
      drillable: false,
      detail: @["File: " & f.fullPath, "Size: " & formatBytes(f.size), ""] &
          previewLines,
    ))

  DrillFrame(
    kind: dkSkill,
    id: skillName,
    label: skillName,
    scopes: @[
      ScopeData(name: "Files",
          empty: "Empty skill directory. Press `a` to create a file.",
          items: fileItems),
    ],
  )

proc buildTemplateDrill*(tplName, root: string): DrillFrame =
  let tpls = listTemplates(root)
  var tpath = templatesDir(root) / tplName
  var inStore = true
  let storeT = templatesDir(root).normalizedPath()
  for s in tpls:
    if s.name == tplName:
      tpath = templatePath(s)
      inStore = tpath.normalizedPath().startsWith(storeT)
      break
  let files = agentSkills.collectFiles(tpath)
  var fileItems: seq[TuiItem]
  for f in files:
    let isManifest = f.relPath == ManifestName or f.relPath == "init.lua"
    let previewLines = filePreviewLines(f.fullPath)
    let sub =
      if previewLines.len > 0 and not previewLines[0].startsWith("(binary"):
        firstPreviewLine(previewLines.join("\n"), f.fullPath)
      elif previewLines.len > 0: previewLines[0]
      else: f.fullPath
    fileItems.add(TuiItem(
      id: tplName & ":" & f.relPath,
      kind: ikTemplateFile,
      title: f.relPath,
      meta: (if inStore: "store" else: "bundled (edit copies to store)") &
          " · " & tplName,
      metaRight: formatBytes(f.size),
      subtitle: sub,
      badge: if isManifest: "lua" else: formatBytes(f.size),
      badgeKind: if isManifest: "accent" else: "info",
      dotKind: if isManifest: "accent" else: "info",
      editPath: f.fullPath,
      drillable: false,
      readOnly: not inStore,
      detail: @["File: " & f.fullPath, "Size: " & formatBytes(f.size), ""] &
          previewLines,
    ))

  DrillFrame(
    kind: dkTemplate,
    id: tplName,
    label: tplName,
    scopes: @[
      ScopeData(name: "Files",
          empty: "No files in template.",
          items: fileItems),
    ],
  )

proc buildAgentDrill*(agentName, root: string): DrillFrame =
  let loaded = agentRender.loadAgent(agentName, root)
  let filePath = agentRender.agentFile(agentName, root)
  let installed = agentTools.installedTools()
  var items: seq[TuiItem]
  items.add(TuiItem(
    id: agentName & ":source",
    kind: ikAgent,
    title: "AGENT.md (canonical source)",
    meta: "agents/" & agentName & "/AGENT.md",
    metaRight: "source",
    subtitle: "press e or Enter to edit canonical profile in $EDITOR",
    badge: "edit",
    badgeKind: "accent",
    dotKind: "accent",
    editPath: filePath,
    detail: filePreviewLines(filePath),
  ))
  if loaded.found:
    for r in agentRender.renderAllTargets(loaded.profile):
      let inst = r.target in installed
      var detail = @[
        "Target:    " & agentTools.toolName(r.target) & (
            if inst: " (installed)" else: " (not installed)"),
        "Output:    ~/" & r.relPath,
      ]
      if r.notes.len > 0:
        detail.add("")
        detail.add("Translation notes:")
        for n in r.notes:
          detail.add("  ! " & n)
      detail.add("")
      detail.add("Rendered content:")
      for ln in r.content.splitLines():
        detail.add(ln)
      items.add(TuiItem(
        id: agentName & ":" & r.target,
        kind: ikAgentTarget,
        title: agentTools.toolName(r.target),
        meta: "~/" & r.relPath,
        metaRight: if r.notes.len > 0: $r.notes.len & " notes" else: "clean",
        subtitle: "rendered output for " & r.target &
            " · press e to edit AGENT.md",
        badge: if inst: "installed ✓" else: "not installed",
        badgeKind: if inst: "ok" else: "mute",
        dotKind: if inst: "ok" else: "mute",
        editPath: filePath,
        readOnly: true,
        detail: detail,
      ))

  DrillFrame(
    kind: dkAgent,
    id: agentName,
    label: agentName,
    scopes: @[
      ScopeData(name: "Source & Targets", empty: "Agent profile not found.",
          items: items),
    ],
  )

proc refreshDrillStack*(m: DeskApp) =
  let root = m.data.dataDir
  for i in 0 ..< m.drill.len:
    let prev = m.drill[i]
    var rebuilt =
      case prev.kind
      of dkProject: buildProjectDrill(prev.id, root, m.data.gitStates)
      of dkPlan: buildPlanDrill(prev.id, root)
      of dkSkill: buildSkillDrill(prev.id, root)
      of dkTemplate: buildTemplateDrill(prev.id, root)
      of dkAgent: buildAgentDrill(prev.id, root)
      of dkNone: prev
    rebuilt.scopeIdx = clamp(prev.scopeIdx, 0, max(0, rebuilt.scopes.high))
    rebuilt.savedCursor = prev.savedCursor
    rebuilt.savedPage = prev.savedPage
    rebuilt.savedFilter = prev.savedFilter
    m.drill[i] = rebuilt

proc loadTuiSnapshot*(root = "";
    gitStates = initTable[string, pstatus.RepoState]()): TuiSnapshot =
  let base = if root.len > 0: root else: dataRoot()
  result.dataDir = base
  result.gitStates = gitStates
  {.cast(gcsafe).}:
    result.pillars[pkProjects] = buildProjectsPillar(base, gitStates)
    result.pillars[pkTemplates] = buildTemplatesPillar(base)
    result.pillars[pkAgents] = buildAgentsPillar(base)

# --- Active scope, filtering, selection, pagination ---------------------------

proc inDrill*(m: DeskApp): bool = m.drill.len > 0

proc currentDrill*(m: DeskApp): DrillFrame =
  if m.drill.len > 0: m.drill[^1] else: DrillFrame()

proc activeScopes*(m: DeskApp): seq[ScopeData] =
  if m.drill.len > 0: m.drill[^1].scopes
  else: m.data.pillars[m.pillar].scopes

proc activeScopeIdx*(m: DeskApp): int =
  let scopes = activeScopes(m)
  if scopes.len == 0: return 0
  if m.drill.len > 0: clamp(m.drill[^1].scopeIdx, 0, scopes.high)
  else: clamp(m.scopeIdx[m.pillar], 0, scopes.high)

proc setActiveScopeIdx*(m: DeskApp; idx: int) =
  let scopes = activeScopes(m)
  if scopes.len == 0: return
  let clamped = clamp(idx, 0, scopes.high)
  if m.drill.len > 0:
    m.drill[^1].scopeIdx = clamped
  else:
    m.scopeIdx[m.pillar] = clamped

proc currentScope*(m: DeskApp): ScopeData =
  let scopes = activeScopes(m)
  if scopes.len == 0: return ScopeData()
  scopes[activeScopeIdx(m)]

proc filteredItems*(m: DeskApp): seq[TuiItem] =
  let sc = currentScope(m)
  let needle = m.filter.strip().toLowerAscii()
  if needle.len == 0:
    return sc.items
  for item in sc.items:
    let hay = (item.title & " " & item.meta & " " & item.metaRight & " " &
        item.subtitle & " " & item.badge).toLowerAscii()
    if needle in hay:
      result.add(item)

proc helpLineCount*(m: DeskApp): int =
  if m.showFullHelp: 9 else: 1

proc totalPages*(total, perPage: int): int =
  if total <= 0: return 1
  max(1, (total + max(1, perPage) - 1) div max(1, perPage))

proc computePerPage*(m: DeskApp): int =
  # Frame top/bottom(2) + title(2) + scope/status(2) + paginator(2) + help(1+N) + spare(1)
  let chrome = 2 + 2 + 2 + 2 + 1 + helpLineCount(m) + 1
  let avail = max(CardHeight, m.height - chrome)
  max(1, avail div CardHeight)

proc clampSelection*(m: DeskApp) =
  let items = filteredItems(m)
  let pp = computePerPage(m)
  m.perPage = pp
  if items.len == 0:
    m.cursor = 0
    m.page = 0
    m.scroll = 0
    return
  m.cursor = clamp(m.cursor, 0, items.high)
  m.page = m.cursor div pp
  m.scroll = m.page * pp

proc selectedItem*(m: DeskApp): tuple[found: bool; item: TuiItem] =
  let items = filteredItems(m)
  if items.len == 0:
    return (false, TuiItem())
  let idx = clamp(m.cursor, 0, items.high)
  (true, items[idx])

proc previewVisible*(m: DeskApp): bool =
  if m.previewToggled:
    return m.showPreview and m.width >= 96
  m.width >= 118

proc runGlobalSearch*(query, root: string): seq[SearchHitItem] =
  if query.strip().len == 0:
    return @[]
  let res = psearch.searchStore(query, root)
  for p in res.projects:
    result.add(SearchHitItem(
      kind: "project",
      title: p.name,
      subtitle: if p.description.len > 0: p.description else: p.localPath(),
      editPath: pstore.projectFile(p.name, root),
      jumpPillar: pkProjects, jumpScope: 0, jumpId: p.name,
    ))
  for t in res.tasks:
    result.add(SearchHitItem(
      kind: "task",
      title: "@" & t.project & " #" & $t.number & " · " & t.title,
      subtitle: "[" & t.state & "] " & firstPreviewLine(t.notes, ""),
      editPath: pstore.tasksDir(t.project, root) / ($t.number & ".md"),
      jumpPillar: pkProjects, jumpScope: 1, jumpId: t.project & ":" & $t.number,
    ))
  for pl in res.plans:
    result.add(SearchHitItem(
      kind: "plan",
      title: "@" & pl.project & " plan #" & $pl.number & " · " & pl.title,
      subtitle: "[" & pl.state & "] " & firstPreviewLine(pl.notes, ""),
      editPath: pstore.plansDir(pl.project, root) / ($pl.number & ".md"),
      jumpPillar: pkProjects, jumpScope: 2, jumpId: pl.project & ":" &
          $pl.number,
    ))
  for f in res.files:
    var editPath = ""
    var jp = pkProjects
    var js = 3
    var jid = f.name
    case f.kind
    of "doc":
      editPath = pstore.docsDir(f.name, root) / f.relPath
      jp = pkProjects; js = 3; jid = f.name & ":" & f.relPath
    of "agent":
      editPath = agentsDir(root) / f.name / f.relPath
      jp = pkAgents; js = 0; jid = f.name
    of "skill":
      editPath = skillsDir(root) / f.name / f.relPath
      jp = pkAgents; js = 1; jid = f.name
    of "rule":
      editPath = rulesDir(root) / f.name / f.relPath
      jp = pkAgents; js = 2; jid = f.name
    of "template":
      editPath = templatesDir(root) / f.name / f.relPath
      jp = pkTemplates; js = 0; jid = f.name
    else: discard
    result.add(SearchHitItem(
      kind: f.kind,
      title: f.name & "/" & f.relPath,
      subtitle: f.snippet,
      editPath: editPath,
      jumpPillar: jp, jumpScope: js, jumpId: jid,
    ))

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
