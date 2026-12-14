## 3-pillar Boba TUI program: in-process domain actions, key dispatch, and entrypoint.

import std/[os, strutils]

import boba

import ../agents/apply as agentApply
import ../agents/render as agentRender
import ../agents/rules as agentRules
import ../agents/skills as agentSkills
import ../core/cliargs
import ../core/config
import ../core/fs
import ../core/paths
import ../core/ui
import ../projects/store as pstore
import ../projects/types as ptypes
import ./decor
import ./model
import ./render
import ./state

proc tuiHelp*() =
  echo """Usage: desk tui [--snapshot]

3-pillar master-detail dashboard (Projects · Templates · Agents).

Keys:
  1 - 3             Switch pillar
  Tab / Shift-Tab   Cycle pane focus (Scope rail · List · Detail)
  [ / ] or h / l    Switch sub-scope in current pillar
  j / k / Up / Down Move cursor (or scroll detail pane)
  /                 Filter items in current scope
  a                 Quick add in current scope (project, task, agent, skill)
  s / x / o         On Tasks: start, done, reopen
  p                 On Agents: apply profiles, skills, and rules locally
  d                 Delete selected item (with confirmation)
  r                 Reload store
  ?                 Help overlay
  q / Ctrl-C        Quit
"""

proc showOverlay(m: DeskApp; title: string; lines: seq[string]) =
  m.mode = modeOverlay
  m.overlayTitle = title
  m.overlayLines = if lines.len > 0: lines else: @["(empty)"]
  m.overlayScroll = 0

proc showPrompt(m: DeskApp; kind: PromptKind; title, initial: string) =
  m.mode = modePrompt
  m.promptKind = kind
  m.promptTitle = title
  m.promptValue = initial

proc reload(m: DeskApp) =
  m.data = loadTuiSnapshot()
  m.clampSelection()

proc switchPillar(m: DeskApp; pk: PillarKind) =
  m.pillar = pk
  m.cursor = 0
  m.scroll = 0
  m.detailScroll = 0
  m.filter = ""
  m.clampSelection()

proc stepScope(m: DeskApp; delta: int) =
  let count = m.data.pillars[m.pillar].scopes.len
  if count <= 1: return
  let cur = m.scopeIdx[m.pillar]
  m.scopeIdx[m.pillar] = (cur + delta + count) mod count
  m.cursor = 0
  m.scroll = 0
  m.detailScroll = 0
  m.filter = ""
  m.clampSelection()

proc updateTaskState(m: DeskApp; newState: string) =
  let sel = selectedItem(m)
  if not sel.found: return
  let parts = sel.item.id.split(':', 1)
  if parts.len != 2: return
  let num = try: parseInt(parts[1]) except ValueError: return
  let loaded = pstore.loadTask(parts[0], num)
  if not loaded.found: return
  var t = loaded.task
  t.state = newState
  t.updatedAt = nowStamp()
  t.doneAt = if newState == "done": t.updatedAt else: ""
  pstore.saveTask(t)
  m.reload()
  m.message = "ok: " & t.project & " #" & $t.number & " -> " & newState

proc performDelete(m: DeskApp; id: string) =
  let sc = currentScope(m).name
  var ok = false
  case sc
  of "Projects": ok = pstore.deleteProject(id)
  of "Tasks":
    let parts = id.split(':', 1)
    if parts.len == 2:
      ok = pstore.deleteTask(parts[0], parseInt(parts[1]))
  of "Plans":
    let parts = id.split(':', 1)
    if parts.len == 2:
      ok = pstore.deletePlan(parts[0], parseInt(parts[1]))
  of "Docs":
    let parts = id.split(':', 1)
    if parts.len == 2:
      ok = pstore.deleteDoc(parts[0], parts[1]) > 0
  of "Templates":
    let dir = templatesDir() / id
    if dirExists(dir): removeDir(dir); ok = true
  of "Profiles": ok = agentRender.deleteAgent(id)
  of "Skills":
    ok = agentSkills.deleteSkill(id)
    if ok: discard agentSkills.linkSkills()
  of "Rules": ok = agentRules.deleteRule(id)
  else: discard
  m.reload()
  m.message = if ok: "ok: removed " & id else: "err: could not remove " & id

proc submitPrompt(m: DeskApp) =
  let val = m.promptValue.strip()
  let kind = m.promptKind
  m.mode = modeMain
  m.promptKind = promptNone
  try:
    case kind
    of promptFilter:
      m.filter = val
      m.cursor = 0
      m.scroll = 0
      m.clampSelection()
    of promptDeleteConfirm:
      if val.toLowerAscii() in ["y", "yes"]:
        m.performDelete(m.pendingDeleteId)
      else:
        m.message = "cancelled delete"
    of promptAddTask:
      # Format: @project title text [!high|!low]
      let parts = val.splitWhitespace()
      if parts.len < 2 or not parts[0].startsWith("@"):
        m.message = "err: expected `@project task title`"
        return
      let proj = parts[0][1 .. ^1]
      var prio = 1
      var words: seq[string]
      for w in parts[1 .. ^1]:
        if w == "!high": prio = 2
        elif w == "!low": prio = 0
        else: words.add(w)
      let t = pstore.addTask(proj, words.join(" "), prio)
      m.reload()
      m.message = "ok: added " & proj & " #" & $t.number
    of promptAddProject:
      # Format: name /path/to/dir
      let parts = val.splitWhitespace()
      if parts.len < 1: return
      let name = parts[0]
      let ppath = if parts.len > 1: expandTilde(parts[1]) else: getCurrentDir()
      var p = Project(name: name, namespace: "default", createdAt: nowStamp(),
          updatedAt: nowStamp())
      p.setCheckout("", ppath)
      pstore.saveProject(p)
      m.reload()
      m.message = "ok: added project " & name
    of promptAddAgent:
      let parts = val.splitWhitespace()
      if parts.len < 1: return
      let name = parts[0]
      let desc = if parts.len > 1: parts[1 .. ^1].join(
          " ") else: "Coding agent profile"
      agentRender.saveAgent(name, StarterAgent.replace("$name", name).replace(
          "$description", desc))
      m.reload()
      m.message = "ok: created agent " & name
    of promptInstallSkill:
      if val.len == 0: return
      let src = agentSkills.parseSkillSource(val)
      var tmp = ""
      defer:
        if tmp.len > 0 and dirExists(tmp): removeDir(tmp)
      let repoDir =
        if src.kind == sskGit:
          tmp = getTempDir() / ("desk-tui-skill-" & $getCurrentProcessId())
          agentSkills.cloneSkillRepo(src, tmp)
          tmp
        else: src.path
      let found = agentSkills.discoverSkills(repoDir, src.repoName, src.subpath)
      for sk in found:
        var rels: seq[string]
        for f in sk.files: rels.add(f.relPath)
        agentSkills.writeSkillFromSelection(SelectedSkill(name: sk.name,
            baseDir: sk.fullDir, relFiles: rels), src, repoDir)
      discard agentSkills.linkSkills()
      m.reload()
      m.message = "ok: installed " & $found.len & " skill(s)"
    else: discard
  except CatchableError as err:
    m.message = "err: " & err.msg

method init(m: DeskApp): Cmd =
  nil

method update(m: DeskApp; msg: Msg): (Model, Cmd) =
  if msg of WindowSizeMsg:
    let sz = WindowSizeMsg(msg)
    m.width = sz.width
    m.height = sz.height
    m.clampSelection()
    return (Model(m), nil)

  if not (msg of KeyPressMsg):
    return (Model(m), nil)

  let key = KeyPressMsg(msg).key
  if key.matchString("ctrl+c"):
    return (Model(m), Quit)

  case m.mode
  of modeOverlay:
    if key.matchString("esc", "enter", "q"):
      m.mode = modeMain
    elif key.matchString("j", "down"):
      inc m.overlayScroll
    elif key.matchString("k", "up"):
      m.overlayScroll = max(0, m.overlayScroll - 1)
    return (Model(m), nil)
  of modePrompt:
    if key.matchString("esc"):
      m.mode = modeMain
      m.promptKind = promptNone
    elif key.matchString("enter"):
      m.submitPrompt()
    elif key.matchString("backspace"):
      if m.promptValue.len > 0:
        m.promptValue.setLen(m.promptValue.len - 1)
    elif key.text.len > 0:
      m.promptValue.add(key.text)
    elif key.code == KeySpace:
      m.promptValue.add(" ")
    return (Model(m), nil)
  of modeMain:
    if key.matchString("q"):
      return (Model(m), Quit)
    elif key.matchString("1"): m.switchPillar(pkProjects)
    elif key.matchString("2"): m.switchPillar(pkTemplates)
    elif key.matchString("3"): m.switchPillar(pkAgents)
    elif key.matchString("tab"):
      m.focus = case m.focus
        of pfRail: pfList
        of pfList: pfDetail
        of pfDetail: pfRail
    elif key.matchString("shift+tab"):
      m.focus = case m.focus
        of pfRail: pfDetail
        of pfList: pfRail
        of pfDetail: pfList
    elif key.matchString("[", "h", "left"):
      m.stepScope(-1)
    elif key.matchString("]", "l", "right"):
      m.stepScope(1)
    elif key.matchString("j", "down"):
      case m.focus
      of pfRail: m.stepScope(1)
      of pfList:
        inc m.cursor
        m.detailScroll = 0
        m.clampSelection()
      of pfDetail: inc m.detailScroll
    elif key.matchString("k", "up"):
      case m.focus
      of pfRail: m.stepScope(-1)
      of pfList:
        m.cursor = max(0, m.cursor - 1)
        m.detailScroll = 0
        m.clampSelection()
      of pfDetail: m.detailScroll = max(0, m.detailScroll - 1)
    elif key.matchString("/"):
      m.showPrompt(promptFilter, "Filter " & currentScope(m).name, m.filter)
    elif key.matchString("esc"):
      if m.filter.len > 0:
        m.filter = ""
        m.clampSelection()
    elif key.matchString("r"):
      m.reload()
      m.message = "ok: reloaded"
    elif key.matchString("?"):
      m.showOverlay("desk TUI Help", @[
        "1-3            Switch pillar (Projects, Templates, Agents)",
        "Tab/Shift-Tab  Cycle pane focus (Rail · List · Detail)",
        "[ / ] or h/l   Switch sub-scope in current pillar",
        "j / k          Move selection (or scroll detail pane)",
        "/              Filter list   (Esc clears filter)",
        "a              Quick add in current scope",
        "s / x / o      On Tasks: start, done, reopen",
        "p              On Agents: apply profiles, skills, and rules",
        "d              Delete selected item",
        "r              Reload store",
        "q              Quit",
      ])
    elif key.matchString("enter"):
      let sel = selectedItem(m)
      if sel.found:
        m.showOverlay(sel.item.title, sel.item.detail)
    elif key.matchString("s") and currentScope(m).name == "Tasks":
      m.updateTaskState("doing")
    elif key.matchString("x") and currentScope(m).name == "Tasks":
      m.updateTaskState("done")
    elif key.matchString("o") and currentScope(m).name == "Tasks":
      m.updateTaskState("todo")
    elif key.matchString("p") and m.pillar == pkAgents:
      let rep = agentApply.applyAll()
      m.reload()
      m.message = "ok: applied " & $rep.agentsWritten & " agents, " &
          $rep.skillsLinked & " links, " & $rep.rulesWritten.len & " rules"
    elif key.matchString("a"):
      case currentScope(m).name
      of "Projects":
        m.showPrompt(promptAddProject, "Add project: NAME [PATH]", "")
      of "Tasks":
        let sel = selectedItem(m)
        let prefix = if sel.found: "@" & sel.item.id.split(':')[0] & " " else: "@"
        m.showPrompt(promptAddTask, "Add task: @project title [!high|!low]", prefix)
      of "Profiles":
        m.showPrompt(promptAddAgent, "New agent: NAME [DESCRIPTION]", "")
      of "Skills":
        m.showPrompt(promptInstallSkill, "Install skill: git URL or owner/repo", "")
      else:
        m.message = "Use CLI to add in " & currentScope(m).name
    elif key.matchString("d"):
      let sel = selectedItem(m)
      if sel.found:
        m.pendingDeleteId = sel.item.id
        m.pendingDeleteLabel = sel.item.title
        m.showPrompt(promptDeleteConfirm,
            "Delete '" & sel.item.title & "'? Type yes to confirm", "")

  (Model(m), nil)

method view(m: DeskApp): View =
  let base = newStyle().padding(1, 2).render(renderDashboard(m))
  var content = base
  case m.mode
  of modeOverlay:
    let modalStr = renderModal(m.overlayTitle, m.overlayLines,
        m.overlayScroll, m.width, m.height)
    content = placeOverlay(modalStr, m.width, m.height)
  of modePrompt:
    let modalStr = renderPrompt(m.promptTitle, m.promptValue, m.width)
    content = placeOverlay(modalStr, m.width, m.height)
  of modeMain:
    discard
  result = newView(content)
  result.altScreen = true
  result.windowTitle = "desk"

proc runTui*(argsIn: seq[string] = @[]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    tuiHelp(); return
  let snapshot = popFlag(args, ["--snapshot"])
  rejectUnknownOptions(args)
  if args.len > 0:
    die("Unknown tui argument: " & args[0], 2)

  let cfg = appConfig()
  let snap = loadTuiSnapshot()
  if snapshot:
    stdout.write(renderSnapshot(snap))
    return

  let startPillar = pillarFromName(cfg.tuiStartPillar)
  let decorClient = newDecorClient(cfg.decor)
  defer: closeDecor(decorClient)
  let app = DeskApp(
    data: snap,
    decor: decorClient,
    pillar: startPillar,
    focus: pfList,
    width: 100,
    height: 30,
  )
  discard newProgram(Model(app)).run()
