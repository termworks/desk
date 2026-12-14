## Interactive bobabrew tree picker for selecting skills, folders, and files to install.

import std/[algorithm, os, sets, strutils]

import boba
import boba/ansi/wrap

import ../agents/skills
import ./model

type
  PickerMode* = enum
    pmSkills
    pmRepo

  CheckState* = enum
    csNone
    csPartial
    csAll

  TreeNode* = ref object
    name*: string
    relPath*: string
    repoRelPath*: string
    isDir*: bool
    isSkillRoot*: bool
    skillName*: string
    skillDesc*: string
    existsLocally*: bool
    size*: int64
    selected*: bool
    expanded*: bool
    children*: seq[TreeNode]
    parent*: TreeNode

  FlatRow* = object
    node*: TreeNode
    depth*: int

  SkillPickerModel* = ref object of Model
    sourceLabel*: string
    repoDir*: string
    repoName*: string
    discovered*: seq[DiscoveredSkill]
    skillsRoot*: TreeNode
    repoRoot*: TreeNode
    mode*: PickerMode
    cursor*: int
    scroll*: int
    filter*: string
    filtering*: bool
    width*: int
    height*: int
    confirmed*: bool
    cancelled*: bool

proc sortTree(node: TreeNode) =
  node.children.sort(proc (a, b: TreeNode): int =
    if a.isDir != b.isDir:
      return (if a.isDir: -1 else: 1)
    cmp(a.name.toLowerAscii(), b.name.toLowerAscii()))
  for child in node.children:
    if child.isDir:
      sortTree(child)

proc insertFileIntoTree(root: TreeNode; relPath, repoRelPath: string;
    size: int64; selected: bool) =
  let parts = relPath.split('/')
  var current = root
  var accPath = ""
  for i, part in parts:
    accPath = if accPath.len > 0: accPath & "/" & part else: part
    let isLeaf = i == parts.high
    if isLeaf:
      let leaf = TreeNode(
        name: part,
        relPath: accPath,
        repoRelPath: repoRelPath,
        isDir: false,
        size: size,
        selected: selected,
        parent: current,
      )
      current.children.add(leaf)
    else:
      var next: TreeNode = nil
      for child in current.children:
        if child.isDir and child.name == part:
          next = child
          break
      if next == nil:
        next = TreeNode(
          name: part,
          relPath: accPath,
          isDir: true,
          expanded: false,
          parent: current,
        )
        current.children.add(next)
      current = next

proc countStats*(node: TreeNode): tuple[selectedFiles, totalFiles: int;
    selectedBytes, totalBytes: int64] =
  if not node.isDir:
    result.totalFiles = 1
    result.totalBytes = node.size
    if node.selected:
      result.selectedFiles = 1
      result.selectedBytes = node.size
    return
  for child in node.children:
    let sub = countStats(child)
    result.selectedFiles += sub.selectedFiles
    result.totalFiles += sub.totalFiles
    result.selectedBytes += sub.selectedBytes
    result.totalBytes += sub.totalBytes

proc checkState*(node: TreeNode): CheckState =
  if not node.isDir:
    return if node.selected: csAll else: csNone
  let st = countStats(node)
  if st.selectedFiles == 0: csNone
  elif st.selectedFiles == st.totalFiles: csAll
  else: csPartial

proc setSubtreeSelected*(node: TreeNode; selected: bool) =
  if not node.isDir:
    node.selected = selected
    return
  for child in node.children:
    setSubtreeSelected(child, selected)

proc collectSelectedPaths(node: TreeNode; acc: var HashSet[string]) =
  if not node.isDir:
    if node.selected and node.repoRelPath.len > 0:
      acc.incl(node.repoRelPath)
    return
  for child in node.children:
    collectSelectedPaths(child, acc)

proc applySelectedPaths(node: TreeNode; chosen: HashSet[string]) =
  if not node.isDir:
    node.selected = node.repoRelPath in chosen
    return
  for child in node.children:
    applySelectedPaths(child, chosen)

proc syncSelection*(m: SkillPickerModel; fromMode: PickerMode) =
  var chosen = initHashSet[string]()
  if fromMode == pmSkills:
    collectSelectedPaths(m.skillsRoot, chosen)
    # Keep non-skill files that may already be selected in repoRoot.
    var skillUniverse = initHashSet[string]()
    for sk in m.discovered:
      for f in sk.files:
        let fullRel = if sk.relDir.len > 0: sk.relDir & "/" &
            f.relPath else: f.relPath
        skillUniverse.incl(fullRel)
    var repoChosen = initHashSet[string]()
    collectSelectedPaths(m.repoRoot, repoChosen)
    for p in repoChosen:
      if p notin skillUniverse:
        chosen.incl(p)
    applySelectedPaths(m.repoRoot, chosen)
  else:
    collectSelectedPaths(m.repoRoot, chosen)
    applySelectedPaths(m.skillsRoot, chosen)

proc buildPickerModel*(sourceLabel, repoDir, repoName: string;
    discovered: seq[DiscoveredSkill]; repoFiles: seq[
        SkillFile]): SkillPickerModel =
  let skillsRoot = TreeNode(name: "", isDir: true, expanded: true)
  var initialSelected = initHashSet[string]()

  let autoExpand = discovered.len == 1
  for sk in discovered:
    let skNode = TreeNode(
      name: sk.name,
      relPath: sk.relDir,
      isDir: true,
      isSkillRoot: true,
      skillName: sk.name,
      skillDesc: sk.description,
      existsLocally: sk.existsLocally,
      expanded: autoExpand,
      parent: skillsRoot,
    )
    for f in sk.files:
      let repoRel = if sk.relDir.len > 0: sk.relDir & "/" &
          f.relPath else: f.relPath
      initialSelected.incl(repoRel)
      insertFileIntoTree(skNode, f.relPath, repoRel, f.size, true)
    sortTree(skNode)
    skillsRoot.children.add(skNode)

  let repoRoot = TreeNode(name: "", isDir: true, expanded: true)
  for f in repoFiles:
    insertFileIntoTree(repoRoot, f.relPath, f.relPath, f.size, f.relPath in initialSelected)
  sortTree(repoRoot)

  # Expand the skills/ directory in repo view when skills were found inside it.
  if discovered.len > 0:
    for child in repoRoot.children:
      if child.isDir and child.name == "skills":
        child.expanded = true

  SkillPickerModel(
    sourceLabel: sourceLabel,
    repoDir: repoDir,
    repoName: repoName,
    discovered: discovered,
    skillsRoot: skillsRoot,
    repoRoot: repoRoot,
    mode: if discovered.len > 0: pmSkills else: pmRepo,
    cursor: 0,
    scroll: 0,
    width: 80,
    height: 24,
  )

proc activeRoot*(m: SkillPickerModel): TreeNode =
  if m.mode == pmSkills: m.skillsRoot else: m.repoRoot

proc nodeMatchesFilter(node: TreeNode; needle: string): bool =
  if needle.len == 0:
    return true
  let hay = (node.name & " " & node.relPath & " " &
      node.skillDesc).toLowerAscii()
  if needle in hay:
    return true
  if node.isDir:
    for child in node.children:
      if nodeMatchesFilter(child, needle):
        return true
  false

proc visibleRows*(m: SkillPickerModel): seq[FlatRow] =
  let needle = m.filter.strip().toLowerAscii()
  proc walk(node: TreeNode; depth: int; acc: var seq[FlatRow]) =
    for child in node.children:
      if needle.len > 0 and not nodeMatchesFilter(child, needle):
        continue
      acc.add(FlatRow(node: child, depth: depth))
      if child.isDir and (child.expanded or needle.len > 0):
        walk(child, depth + 1, acc)
  walk(m.activeRoot(), 0, result)

proc clampCursor*(m: SkillPickerModel) =
  let rows = m.visibleRows()
  if rows.len == 0:
    m.cursor = 0
    m.scroll = 0
    return
  m.cursor = max(0, min(m.cursor, rows.high))
  let bodyRows = max(3, m.height - 9)
  if m.cursor < m.scroll:
    m.scroll = m.cursor
  elif m.cursor >= m.scroll + bodyRows:
    m.scroll = m.cursor - bodyRows + 1
  m.scroll = max(0, min(m.scroll, max(0, rows.len - bodyRows)))

proc uniqueSkillName(base: string; usedNames: var HashSet[string]): string =
  let clean = sanitizeSkillName(base)
  var candidate = clean
  var n = 2
  while candidate in usedNames:
    candidate = clean & "-" & $n
    inc n
  usedNames.incl(candidate)
  candidate

proc unclaimedUnder(node: TreeNode; basePrefix: string;
    claimed: var HashSet[string]; acc: var seq[string]) =
  if not node.isDir:
    if node.selected and node.repoRelPath notin claimed:
      let rel =
        if basePrefix.len > 0 and node.repoRelPath.startsWith(basePrefix & "/"):
          node.repoRelPath[basePrefix.len + 1 .. ^1]
        else:
          node.repoRelPath
      acc.add(rel)
      claimed.incl(node.repoRelPath)
    return
  for child in node.children:
    unclaimedUnder(child, basePrefix, claimed, acc)

proc hasUnclaimed(node: TreeNode; claimed: HashSet[string]): bool =
  if not node.isDir:
    return node.selected and node.repoRelPath notin claimed
  for child in node.children:
    if hasUnclaimed(child, claimed):
      return true
  false

proc hasDirectUnclaimedFile(node: TreeNode; claimed: HashSet[string]): bool =
  for child in node.children:
    if not child.isDir and child.selected and child.repoRelPath notin claimed:
      return true
  false

proc collectCustomSkills(node: TreeNode; isVirtualRoot: bool;
    repoDir, repoName: string; claimed, usedNames: var HashSet[string];
    acc: var seq[SelectedSkill]) =
  if not hasUnclaimed(node, claimed):
    return
  if not isVirtualRoot and (node.checkState() == csAll or
      hasDirectUnclaimedFile(node, claimed)):
    var rels: seq[string]
    unclaimedUnder(node, node.relPath, claimed, rels)
    if rels.len > 0:
      rels.sort()
      acc.add(SelectedSkill(
        name: uniqueSkillName(node.name, usedNames),
        baseDir: repoDir / node.relPath,
        relFiles: rels,
      ))
    return
  for child in node.children:
    if child.isDir:
      collectCustomSkills(child, false, repoDir, repoName, claimed, usedNames, acc)
  if isVirtualRoot:
    var rootFiles: seq[string]
    for child in node.children:
      if not child.isDir and child.selected and child.repoRelPath notin claimed:
        rootFiles.add(child.repoRelPath)
        claimed.incl(child.repoRelPath)
    if rootFiles.len > 0:
      rootFiles.sort()
      acc.add(SelectedSkill(
        name: uniqueSkillName(repoName, usedNames),
        baseDir: repoDir,
        relFiles: rootFiles,
      ))

proc resolveSelections*(m: SkillPickerModel): seq[SelectedSkill] =
  ## Map checked files back into skills with relative file lists.
  m.syncSelection(m.mode)
  var allChosen = initHashSet[string]()
  collectSelectedPaths(m.repoRoot, allChosen)
  if allChosen.len == 0:
    return @[]

  var claimed = initHashSet[string]()
  var usedNames = initHashSet[string]()

  for sk in m.discovered:
    var picked: seq[string]
    for f in sk.files:
      let repoRel = if sk.relDir.len > 0: sk.relDir & "/" &
          f.relPath else: f.relPath
      if repoRel in allChosen:
        picked.add(f.relPath)
        claimed.incl(repoRel)
    if picked.len > 0:
      picked.sort()
      usedNames.incl(sk.name)
      result.add(SelectedSkill(name: sk.name, baseDir: sk.fullDir,
          relFiles: picked))

  collectCustomSkills(m.repoRoot, true, m.repoDir, m.repoName, claimed,
      usedNames, result)

proc toggleCurrent*(m: SkillPickerModel) =
  let rows = m.visibleRows()
  if rows.len == 0 or m.cursor > rows.high:
    return
  let node = rows[m.cursor].node
  let turnOn = node.checkState() != csAll
  setSubtreeSelected(node, turnOn)
  m.syncSelection(m.mode)

proc toggleAll*(m: SkillPickerModel) =
  let root = m.activeRoot()
  let turnOn = root.checkState() != csAll
  setSubtreeSelected(root, turnOn)
  m.syncSelection(m.mode)

proc expandOrDescend*(m: SkillPickerModel) =
  let rows = m.visibleRows()
  if rows.len == 0 or m.cursor > rows.high:
    return
  let node = rows[m.cursor].node
  if node.isDir:
    if not node.expanded:
      node.expanded = true
    elif node.children.len > 0 and m.cursor + 1 < m.visibleRows().len:
      inc m.cursor

proc collapseOrAscend*(m: SkillPickerModel) =
  let rows = m.visibleRows()
  if rows.len == 0 or m.cursor > rows.high:
    return
  let node = rows[m.cursor].node
  if node.isDir and node.expanded:
    node.expanded = false
  elif node.parent != nil and node.parent != m.activeRoot():
    for i, r in rows:
      if r.node == node.parent:
        m.cursor = i
        break

proc switchMode*(m: SkillPickerModel) =
  let prev = m.mode
  m.syncSelection(prev)
  m.mode = if prev == pmSkills: pmRepo else: pmSkills
  m.cursor = 0
  m.scroll = 0

method update(m: SkillPickerModel; msg: Msg): (Model, Cmd) =
  if msg of WindowSizeMsg:
    let ws = WindowSizeMsg(msg)
    if ws.width > 0: m.width = ws.width
    if ws.height > 0: m.height = ws.height
    m.clampCursor()
    return (Model(m), nil)

  if msg of KeyPressMsg:
    let key = KeyPressMsg(msg).key
    if m.filtering:
      if key.matchString("esc"):
        m.filter = ""
        m.filtering = false
      elif key.matchString("enter"):
        m.filtering = false
      elif key.matchString("backspace", "ctrl+h"):
        if m.filter.len > 0:
          m.filter.setLen(m.filter.len - 1)
      elif key.matchString("ctrl+c"):
        m.cancelled = true
        return (Model(m), Quit)
      elif key.text.len > 0:
        m.filter.add(key.text)
      elif key.code == KeySpace:
        m.filter.add(" ")
      m.cursor = 0
      m.scroll = 0
      m.clampCursor()
      return (Model(m), nil)

    if key.matchString("q", "Q", "esc", "ctrl+c"):
      m.cancelled = true
      return (Model(m), Quit)
    elif key.matchString("enter"):
      m.confirmed = true
      return (Model(m), Quit)
    elif key.matchString("up", "k"):
      dec m.cursor
    elif key.matchString("down", "j"):
      inc m.cursor
    elif key.matchString("pgup"):
      dec m.cursor, max(3, m.height - 9)
    elif key.matchString("pgdown"):
      inc m.cursor, max(3, m.height - 9)
    elif key.matchString("space", " "):
      m.toggleCurrent()
    elif key.matchString("right", "l"):
      m.expandOrDescend()
    elif key.matchString("left", "h"):
      m.collapseOrAscend()
    elif key.matchString("a", "A"):
      m.toggleAll()
    elif key.matchString("/"):
      m.filtering = true

  m.clampCursor()
  (Model(m), nil)

proc renderPickerBody*(m: SkillPickerModel): string =
  let innerWidth = max(48, m.width - 4)
  var lines: seq[string]

  let title = newStyle().foreground(cPrimary).bold.render("◆ skill install") &
      "  " & newStyle().foreground(cMuted).render(truncate(m.sourceLabel, max(
          16, innerWidth - 20), "…"))
  lines.add(title)

  var modeLine =
    if m.mode == pmSkills:
      newStyle().background(cPrimary).foreground(extendedColor(16)).bold.render(
          " Skills (" & $m.discovered.len & ") ")
    else:
      newStyle().background(cWarn).foreground(extendedColor(16)).bold.render(
          " Repository files (no skills/ found) ")
  if m.filtering or m.filter.len > 0:
    modeLine.add("   " & newStyle().foreground(cTag).render("/ " & m.filter &
        (if m.filtering: "_" else: "")))
  lines.add(modeLine)
  lines.add(newStyle().foreground(cMuted).render(repeat("─", innerWidth)))

  let rows = m.visibleRows()
  let bodyRows = max(3, m.height - 9)
  if rows.len == 0:
    lines.add(newStyle().foreground(cMuted).render("  No matching entries."))
  else:
    let endIdx = min(rows.len, m.scroll + bodyRows)
    for idx in m.scroll ..< endIdx:
      let row = rows[idx]
      let node = row.node
      let selectedRow = idx == m.cursor
      let bg = if selectedRow: rowBgSelected elif idx mod 2 ==
          1: rowBgAlt else: rowBg

      let st = node.checkState()
      let boxMark = case st
        of csAll: "[x]"
        of csPartial: "[-]"
        of csNone: "[ ]"
      let boxFg = case st
        of csAll: cOk
        of csPartial: cWarn
        of csNone: cMuted

      let indent = repeat("  ", row.depth)
      let arrow =
        if node.isDir:
          if node.expanded or m.filter.len > 0: "▾ " else: "▸ "
        else:
          "  "
      let suffix = if node.isDir and not node.isSkillRoot: "/" else: ""

      var meta = ""
      if node.isSkillRoot:
        let stats = countStats(node)
        meta = $stats.selectedFiles & "/" & $stats.totalFiles & " files · " &
            formatBytes(stats.selectedBytes)
        if node.existsLocally:
          meta.add(" · update")
      elif node.isDir:
        let stats = countStats(node)
        meta = $stats.selectedFiles & "/" & $stats.totalFiles
      else:
        meta = formatBytes(node.size)

      let rightWidth = min(30, max(12, meta.len + 2))
      let leftWidth = max(12, innerWidth - rightWidth - 4)
      var label = indent & arrow & node.name & suffix
      if node.isSkillRoot and node.skillDesc.len > 0 and leftWidth > label.len + 8:
        label.add("  " & node.skillDesc)

      let checkCell = newStyle().background(bg).foreground(boxFg).bold.render(
          " " & boxMark & " ")
      let nameFg =
        if selectedRow: cText
        elif node.isSkillRoot: cPrimary
        elif node.isDir: cTag
        else: cText
      var nameStyle = newStyle().background(bg).foreground(nameFg).width(leftWidth)
      if node.isSkillRoot or selectedRow:
        nameStyle = nameStyle.bold
      let nameCell = nameStyle.render(truncate(label, leftWidth, "…"))
      let metaCell = newStyle().background(bg).foreground(cMuted).width(
          rightWidth).align(alRight).render(truncate(meta, rightWidth, "…"))
      lines.add(checkCell & nameCell & metaCell)

  lines.add(newStyle().foreground(cMuted).render(repeat("─", innerWidth)))

  let preview = m.resolveSelections()
  var totalFiles = 0
  for sk in preview:
    totalFiles += sk.relFiles.len
  let summary =
    if preview.len == 0:
      newStyle().foreground(cWarn).render("Nothing selected")
    else:
      let names = block:
        var ns: seq[string]
        for sk in preview:
          ns.add(sk.name)
        ns.join(", ")
      newStyle().foreground(cOk).bold.render($preview.len &
          (if preview.len == 1: " skill" else: " skills") & " (" & $totalFiles &
              " files)") &
          "  " & newStyle().foreground(cMuted).render(truncate(names, max(10,
              innerWidth - 28), "…"))
  lines.add(summary)

  let help = "Space toggle  ←/→ fold  a all/none  / filter  Enter install  q cancel"
  lines.add(newStyle().foreground(cMuted).render(truncate(help, innerWidth, "…")))
  lines.join("\n")

method view(m: SkillPickerModel): View =
  result = newView(newStyle().padding(1, 2).render(m.renderPickerBody()))
  result.altScreen = true
  result.windowTitle = "desk skill install"

proc runSkillPicker*(sourceLabel, repoDir, repoName: string;
    discovered: seq[DiscoveredSkill];
    repoFiles: seq[SkillFile]): tuple[confirmed: bool; skills: seq[
        SelectedSkill]] =
  let model = buildPickerModel(sourceLabel, repoDir, repoName, discovered, repoFiles)
  discard newProgram(Model(model)).run()
  if model.confirmed and not model.cancelled:
    return (true, model.resolveSelections())
  (false, @[])
