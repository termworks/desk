## `desk project` — projects, tasks, plans, docs, templates, status, where, and search.

import std/[json, os, osproc, sequtils, strutils]

import ../core/cliargs
import ../core/config
import ../core/fs
import ../core/paths
import ../core/ui
import ../projects/discovery
import ../projects/layout
import ../projects/locate
import ../projects/search
import ../projects/status
import ../projects/store as pstore
import ../projects/templates
import ../projects/types as ptypes

# --- Help screens -------------------------------------------------------------

proc showProjectHelp() =
  echo heading("desk project", "projects, tasks, plans, docs, and templates") & """


Usage: desk project <COMMAND> [options]

Registry & git:
  new TEMPLATE PATH [opts]    scaffold from a template and register
  add NAME [--path PATH]      register a project checkout
  list [--json]               list registered projects
  show NAME                   project metadata, checkouts, and open tasks
  edit NAME [opts]            update description, language, namespace, tags
  rename OLD NEW              rename a project in the store
  rm NAME                     remove a project from the store
  clone REF [opts]            clone into ghq-style layout and register
  adopt [PATH] [--in-place]   move checkout into layout (or register in place)
  discover PATH [opts]        scan local directory for repos
  status [--all]              uncommitted, unpushed, or stashed local work
  where NAME                  local path of a registered project
  search QUERY...             full-text search across the entire desk store

Nested resources:
  todo     (td)               per-project tasks
  plan     (pl)               per-project plans
  doc                         per-project docs
  template (t)                project templates
"""

proc showTodoHelp() =
  echo heading("desk project todo", "per-project tasks (shortcut: `desk todo`)") & """


Usage: desk project todo <COMMAND> [--project NAME]

  list [--all|--done] [--project NAME]
  add TEXT [+PLAN] [!high|!low] [@YYYY-MM-DD] [--project NAME]
  start|done|reopen NUMBER [--project NAME]
  show NUMBER [--project NAME]
  note NUMBER TEXT... [--project NAME]
  edit NUMBER [--title T] [--priority P] [--plan N] [--due D] [--project NAME]
  rm NUMBER [--project NAME]
"""

proc showPlanHelp() =
  echo heading("desk project plan", "per-project plans") & """


Usage: desk project plan <COMMAND> [--project NAME]

  list [--project NAME]
  add TITLE [--notes TEXT] [--project NAME]
  show NUMBER [--project NAME]
  edit NUMBER [--title T] [--notes TEXT] [--project NAME]
  close|reopen NUMBER [--project NAME]
  rm NUMBER [--project NAME]
"""

proc showDocHelp() =
  echo heading("desk project doc", "per-project docs") & """


Usage: desk project doc <COMMAND> [--project NAME]

  list [--project NAME]
  show FILE [--project NAME]
  edit FILE [--project NAME]
  add LOCAL [AS] [--project NAME]
  rm FILE [--project NAME]
"""

proc showTemplateHelp() =
  echo heading("desk project template", "project templates in the unified store") & """


Usage: desk project template <COMMAND>

  list [--raw] [--json]
  show NAME
  new NAME [DESCRIPTION...]
  edit NAME [FILE]
  rm NAME
  apply TEMPLATE TARGET [--name N] [--flavour F] [--dry-run] [--force] [--no-git]
  install SOURCE [--name N] [--force]
  seed [--force]
"""

# --- Shared helpers -----------------------------------------------------------

proc requireProjectName(explicit: string): string =
  result = currentProjectName(explicit)
  if result.len == 0:
    die("Not inside a registered project; pass --project NAME", 2)

proc parsePriority(raw: string): int =
  case raw.toLowerAscii()
  of "high", "2", "!": 2
  of "low", "0": 0
  else: 1

proc priorityLabel(p: int): string =
  case clamp(p, 0, 2)
  of 2: bad("high")
  of 0: mute("low")
  else: "normal"

proc projectJsonNode(p: Project): JsonNode =
  var cos = newJArray()
  for co in p.checkouts:
    cos.add(%*{"machine": co.machine, "path": co.path})
  %*{
    "name": p.name, "namespace": p.namespace, "template": p.templateName,
    "description": p.description, "language": p.language,
    "framework": p.framework, "tags": p.tags, "checkouts": cos,
    "created_at": p.createdAt, "updated_at": p.updatedAt,
  }

# --- Nested: Todo -------------------------------------------------------------

proc handleTodoSub(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    showTodoHelp(); return
  let explicit = popValue(args, ["-P", "--project"])
  let cmd = if args.len == 0 or args[0].startsWith("-"): "list" else: args[0]
  if args.len > 0 and not args[0].startsWith("-"):
    args.delete(0)

  case cmd
  of "list", "ls", "l":
    let showAll = popFlag(args, ["-a", "--all"])
    let onlyDone = popFlag(args, ["--done"])
    let allProjects = popFlag(args, ["--every", "--global"])
    rejectUnknownOptions(args)
    let proj = if allProjects: "" else: currentProjectName(explicit)
    let stateFilter = if onlyDone: "done" else: ""
    var tasks = pstore.listTasks(proj, stateFilter)
    if not showAll and not onlyDone:
      tasks = tasks.filterIt(it.state != "done")
    if tasks.len == 0:
      notice("No tasks" & (if proj.len > 0: " in " & proj else: ""))
      return
    var rows: seq[seq[string]]
    for t in tasks:
      rows.add(@[
        stateMark(t.state) & " #" & $t.number,
        t.project,
        t.title,
        priorityLabel(t.priority),
        if t.planNumber > 0: "plan #" & $t.planNumber else: mute("—"),
        dueNote(t.due, t.state),
      ])
    echo table(@["#", "Project", "Task", "Priority", "Plan", "Due"], rows)
  of "add", "a", "new":
    let prioFlag = popValue(args, ["--priority"])
    let planFlag = popValue(args, ["--plan"])
    let dueFlag = popValue(args, ["--due"])
    let notesFlag = popValue(args, ["--notes", "-m"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project todo add TEXT... [--project NAME]")
    let proj = requireProjectName(explicit)
    var prio = if prioFlag.len > 0: parsePriority(prioFlag) else: 1
    var planRef = planFlag
    var due = dueFlag
    var words: seq[string]
    for w in args:
      if w.startsWith("!") and w.len > 1:
        prio = parsePriority(w[1 .. ^1])
      elif w.startsWith("+") and w.len > 1:
        planRef = w[1 .. ^1]
      elif w.startsWith("@") and w.len > 1:
        due = w[1 .. ^1]
      else:
        words.add(w)
    let title = words.join(" ").strip()
    if title.len == 0:
      die("Task title is required", 2)
    var planNum = 0
    if planRef.len > 0:
      let hit = pstore.findPlanByRef(proj, planRef)
      if hit.found: planNum = hit.plan.number
      else: die("Plan '" & planRef & "' not found in " & proj, 2)
    let created = pstore.addTask(proj, title, prio, planNum, due, notesFlag)
    success("Added " & accent(proj & " #" & $created.number) & "  " & created.title)
    runTaskHooks([("action", "add"), ("project", proj), ("number",
        $created.number), ("title", created.title)])
  of "start", "doing", "done", "finish", "close", "reopen", "open":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project todo " & cmd & " NUMBER [--project NAME]")
    let proj = requireProjectName(explicit)
    let num = try: parseInt(args[0]) except ValueError: die(
        "Invalid task number", 2); 0
    let loaded = pstore.loadTask(proj, num)
    if not loaded.found:
      die("Task #" & $num & " not found in " & proj)
    var t = loaded.task
    t.state = case cmd
      of "start", "doing": "doing"
      of "done", "finish", "close": "done"
      else: "todo"
    t.updatedAt = nowStamp()
    if t.state == "done": t.doneAt = t.updatedAt else: t.doneAt = ""
    pstore.saveTask(t)
    success(stateMark(t.state) & " " & accent(proj & " #" & $t.number) &
        " -> " & t.state)
    runTaskHooks([("action", t.state), ("project", proj), ("number", $t.number),
        ("title", t.title)])
  of "show", "info":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project todo show NUMBER [--project NAME]")
    let proj = requireProjectName(explicit)
    let num = try: parseInt(args[0]) except ValueError: die(
        "Invalid task number", 2); 0
    let loaded = pstore.loadTask(proj, num)
    if not loaded.found:
      die("Task #" & $num & " not found in " & proj)
    let t = loaded.task
    echo heading(proj & " #" & $t.number, t.state)
    echo facts([
      ("title", t.title),
      ("priority", priorityLabel(t.priority)),
      ("plan", if t.planNumber > 0: "#" & $t.planNumber else: ""),
      ("due", t.due),
      ("created", displayStamp(t.createdAt)),
      ("updated", displayStamp(t.updatedAt)),
    ])
    if t.notes.strip().len > 0:
      echo ""
      echo t.notes
  of "note":
    rejectUnknownOptions(args)
    requireArgs(args, 2, "desk project todo note NUMBER TEXT... [--project NAME]")
    let proj = requireProjectName(explicit)
    let num = try: parseInt(args[0]) except ValueError: die(
        "Invalid task number", 2); 0
    let loaded = pstore.loadTask(proj, num)
    if not loaded.found: die("Task #" & $num & " not found in " & proj)
    var t = loaded.task
    let addition = args[1 .. ^1].join(" ")
    t.notes = if t.notes.strip().len > 0: t.notes.strip() & "\n\n" &
        addition else: addition
    t.updatedAt = nowStamp()
    pstore.saveTask(t)
    success("Updated notes on " & accent(proj & " #" & $num))
  of "edit", "set":
    let newTitle = popValue(args, ["--title"])
    let prioStr = popValue(args, ["--priority"])
    let planStr = popValue(args, ["--plan"])
    let dueStr = popValue(args, ["--due"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project todo edit NUMBER [options]")
    let proj = requireProjectName(explicit)
    let num = try: parseInt(args[0]) except ValueError: die(
        "Invalid task number", 2); 0
    let loaded = pstore.loadTask(proj, num)
    if not loaded.found: die("Task #" & $num & " not found in " & proj)
    var t = loaded.task
    if newTitle.len > 0: t.title = newTitle
    if prioStr.len > 0: t.priority = parsePriority(prioStr)
    if dueStr.len > 0: t.due = dueStr
    if planStr.len > 0:
      let hit = pstore.findPlanByRef(proj, planStr)
      if hit.found: t.planNumber = hit.plan.number
      else: die("Plan '" & planStr & "' not found", 2)
    t.updatedAt = nowStamp()
    pstore.saveTask(t)
    success("Updated " & accent(proj & " #" & $num))
  of "rm", "remove", "delete":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project todo rm NUMBER [--project NAME]")
    let proj = requireProjectName(explicit)
    let num = try: parseInt(args[0]) except ValueError: die(
        "Invalid task number", 2); 0
    if not pstore.deleteTask(proj, num):
      die("Task #" & $num & " not found in " & proj)
    success("Removed " & proj & " #" & $num)
  else:
    die("Unknown todo command: " & cmd, 2)

# --- Nested: Plan -------------------------------------------------------------

proc handlePlanSub(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    showPlanHelp(); return
  let explicit = popValue(args, ["-P", "--project"])
  let cmd = if args.len == 0 or args[0].startsWith("-"): "list" else: args[0]
  if args.len > 0 and not args[0].startsWith("-"): args.delete(0)

  case cmd
  of "list", "ls", "l":
    let allProjects = popFlag(args, ["-a", "--all"])
    rejectUnknownOptions(args)
    let proj = if allProjects: "" else: currentProjectName(explicit)
    let plans = pstore.listPlans(proj)
    if plans.len == 0:
      notice("No plans")
      return
    var rows: seq[seq[string]]
    for pl in plans:
      let tasks = pstore.listTasks(pl.project).filterIt(it.planNumber == pl.number)
      let doneCount = tasks.filterIt(it.state == "done").len
      rows.add(@[stateMark(pl.state) & " #" & $pl.number, pl.project, pl.title,
          pl.state, bar(doneCount, tasks.len, 10) & " " & $doneCount & "/" & $tasks.len])
    echo table(@["#", "Project", "Plan", "State", "Progress"], rows)
  of "add", "a", "new":
    let notes = popValue(args, ["--notes", "-m"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project plan add TITLE [--project NAME]")
    let proj = requireProjectName(explicit)
    let pl = pstore.addPlan(proj, args.join(" "), notes)
    success("Added plan " & accent(proj & " #" & $pl.number) & "  " & pl.title)
  of "show", "info":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project plan show NUMBER [--project NAME]")
    let proj = requireProjectName(explicit)
    let hit = pstore.findPlanByRef(proj, args[0])
    if not hit.found: die("Plan '" & args[0] & "' not found in " & proj)
    let pl = hit.plan
    let tasks = pstore.listTasks(proj).filterIt(it.planNumber == pl.number)
    let doneCount = tasks.filterIt(it.state == "done").len
    echo heading(proj & " plan #" & $pl.number, pl.state)
    echo facts([
      ("title", pl.title),
      ("progress", bar(doneCount, tasks.len) & " " & $doneCount & "/" &
          $tasks.len),
      ("updated", displayStamp(pl.updatedAt)),
    ])
    if pl.notes.strip().len > 0:
      echo "\n" & pl.notes
    if tasks.len > 0:
      echo ""
      for t in tasks:
        echo "  " & stateMark(t.state) & " #" & $t.number & "  " & t.title
  of "edit", "set":
    let newTitle = popValue(args, ["--title"])
    let newNotes = popValue(args, ["--notes"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project plan edit NUMBER [--title T] [--notes N]")
    let proj = requireProjectName(explicit)
    let hit = pstore.findPlanByRef(proj, args[0])
    if not hit.found: die("Plan '" & args[0] & "' not found")
    var pl = hit.plan
    if newTitle.len > 0: pl.title = newTitle
    if newNotes.len > 0: pl.notes = newNotes
    pl.updatedAt = nowStamp()
    pstore.savePlan(pl)
    success("Updated plan #" & $pl.number)
  of "close", "done", "reopen", "open":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project plan " & cmd & " NUMBER")
    let proj = requireProjectName(explicit)
    let hit = pstore.findPlanByRef(proj, args[0])
    if not hit.found: die("Plan '" & args[0] & "' not found")
    var pl = hit.plan
    pl.state = if cmd in ["close", "done"]: "closed" else: "open"
    pl.updatedAt = nowStamp()
    pstore.savePlan(pl)
    success("Plan #" & $pl.number & " -> " & pl.state)
  of "rm", "remove", "delete":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project plan rm NUMBER")
    let proj = requireProjectName(explicit)
    let hit = pstore.findPlanByRef(proj, args[0])
    if not hit.found or not pstore.deletePlan(proj, hit.plan.number):
      die("Plan '" & args[0] & "' not found")
    success("Removed plan #" & $hit.plan.number)
  else:
    die("Unknown plan command: " & cmd, 2)

# --- Nested: Doc --------------------------------------------------------------

proc handleDocSub(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    showDocHelp(); return
  let explicit = popValue(args, ["-P", "--project"])
  let cmd = if args.len == 0 or args[0].startsWith("-"): "list" else: args[0]
  if args.len > 0 and not args[0].startsWith("-"): args.delete(0)
  let proj = requireProjectName(explicit)
  rejectUnknownOptions(args)

  case cmd
  of "list", "ls", "l":
    let docs = pstore.listDocs(proj)
    echo heading(proj, $docs.len & " docs")
    for d in docs:
      echo "  " & mute("·") & " " & padRight(d.relPath, 44) & mute(padLeft(
          $d.size & " B", 9))
  of "show", "cat":
    requireArgs(args, 1, "desk project doc show FILE")
    let res = pstore.readDoc(proj, args[0])
    if not res.found: die("No doc '" & args[0] & "' in " & proj)
    stdout.write(res.content)
  of "edit", "new":
    requireArgs(args, 1, "desk project doc edit FILE")
    let clean = cleanRelPath(args[0])
    let target = docsDir(proj) / clean
    if not fileExists(target):
      pstore.writeDoc(proj, clean, "# " & splitFile(clean).name & "\n")
    if not openInEditor(target, appConfig().editor):
      die("Editor exited with an error")
    success("Saved " & accent(proj & "/" & clean))
  of "add":
    requireArgs(args, 1, "desk project doc add LOCAL [AS]")
    if not fileExists(args[0]): die("File not found: " & args[0], 2)
    let target = if args.len > 1: args[1] else: extractFilename(args[0])
    pstore.writeDoc(proj, target, readFile(args[0]))
    success("Added " & accent(target) & " to " & proj)
  of "rm", "remove", "delete":
    requireArgs(args, 1, "desk project doc rm FILE")
    let gone = pstore.deleteDoc(proj, args[0])
    if gone == 0: die("No doc '" & args[0] & "' in " & proj)
    success("Removed " & $gone & " file(s)")
  else:
    die("Unknown doc command: " & cmd, 2)

# --- Nested: Template ---------------------------------------------------------

proc handleTemplateSub*(argsIn: seq[string]) =
  var args = argsIn
  if args.len == 0 or popFlag(args, ["-h", "--help"]):
    showTemplateHelp(); return
  let cmd = args[0]
  args.delete(0)

  case cmd
  of "list", "ls", "l":
    let raw = popFlag(args, ["-r", "--raw"])
    let asJson = popFlag(args, ["--json"])
    rejectUnknownOptions(args)
    let specs = listTemplates()
    if asJson:
      var arr = newJArray()
      for s in specs:
        arr.add(%*{"name": s.name, "description": s.description,
            "language": s.language, "flavours": flavourNames(s),
            "path": templatePath(s)})
      echo arr.pretty()
    elif raw:
      for s in specs:
        echo s.name & "\t" & s.language & "\t" & templatePath(s)
    elif specs.len == 0:
      notice("No templates found. Run `desk project template seed`")
    else:
      echo table(@["Name", "Language", "Flavours", "Description"],
          specs.mapIt(@[it.name, noneIfEmpty(it.language), flavourSummary(it),
              clip(it.description, 52)]))
  of "show", "info":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project template show NAME")
    let hit = findTemplate(args[0])
    if not hit.found: die("Template '" & args[0] & "' not found")
    let s = hit.spec
    echo heading(s.name, s.language)
    echo facts([
      ("description", s.description),
      ("path", templatePath(s)),
      ("flavours", flavourSummary(s)),
      ("tags", s.tags.join(", ")),
    ])
  of "new", "create":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project template new NAME [DESCRIPTION...]")
    let name = args[0]
    if not validName(name): die("Invalid template name: " & name, 2)
    let desc = if args.len > 1: args[1 .. ^1].join(" ") else: "Custom template"
    let dir = templatesDir() / name
    if dirExists(dir): die("Template '" & name & "' already exists", 2)
    let manifest = StarterManifest.replace("$name", name).replace(
        "$description", desc)
    atomicWriteFile(dir / ManifestName, manifest)
    success("Created template " & accent(name) & " at " & dir)
  of "edit":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project template edit NAME [FILE]")
    let name = args[0]
    let rel = if args.len > 1: cleanRelPath(args[1]) else: ManifestName
    let dir = templatesDir() / name
    if not dirExists(dir):
      let hit = findTemplate(name)
      if hit.found:
        copyDir(templatePath(hit.spec), dir)
      else:
        die("Template '" & name & "' not found")
    if not openInEditor(dir / rel, appConfig().editor):
      die("Editor exited with an error")
    success("Saved " & accent(name & "/" & rel))
  of "rm", "remove", "delete":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project template rm NAME")
    let dir = templatesDir() / args[0]
    if not dirExists(dir): die("Template '" & args[0] & "' is not in the store")
    removeDir(dir)
    success("Removed template " & args[0])
  of "apply", "use":
    let projName = popValue(args, ["-n", "--name"])
    let flavour = popValue(args, ["--flavour", "--flavor"], appConfig().defaultFlavour)
    let dryRun = popFlag(args, ["--dry-run", "-d"])
    let force = popFlag(args, ["-f", "--force"])
    let skipExisting = popFlag(args, ["--skip-existing"])
    let allowSymlinks = popFlag(args, ["--allow-symlinks"])
    let noGit = popFlag(args, ["--no-git"])
    rejectUnknownOptions(args)
    requireArgs(args, 2, "desk project template apply TEMPLATE TARGET_PATH [options]")
    try:
      let res = applyTemplate(args[0], args[1], projName, flavour, dryRun,
          force, skipExisting, allowSymlinks, noGit)
      if dryRun:
        echo heading("Dry run: " & args[0], res.effectiveName)
        for f in res.plan.copyFiles: echo "  + " & f
        for f in res.plan.conflicts: echo "  ! conflict: " & f
      else:
        success("Applied " & accent(args[0]) & " -> " & args[1] &
            " (" & $res.plan.copyFiles.len & " files)")
        if res.repo.initialized and res.repo.flow:
          notice("Initialized git repo and git-flow (main, develop)")
        elif res.repo.initialized:
          notice("Initialized git repo (" & res.repo.note & ")")
    except CatchableError as err:
      die(err.msg)
  of "install":
    let nameOv = popValue(args, ["--name"])
    let force = popFlag(args, ["-f", "--force"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project template install SOURCE [--name N] [--force]")
    try:
      let names = installTemplate(args[0], nameOv, force)
      for n in names:
        success("Installed template " & accent(n))
    except CatchableError as err:
      die(err.msg)
  of "seed":
    let force = popFlag(args, ["-f", "--force"])
    rejectUnknownOptions(args)
    let s = seedTemplates(force)
    success("Templates seeded: +" & $s.added & " added, ~" & $s.updated &
        " updated, " & $s.skipped & " skipped")
  else:
    die("Unknown template command: " & cmd, 2)

# --- Status, Where, Search, Clone, Adopt, Discover ----------------------------

proc handleStatusSub*(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    echo "Usage: desk project status [--all]"
    return
  let showAll = popFlag(args, ["-a", "--all"])
  rejectUnknownOptions(args)
  let projects = pstore.listProjects()
  if projects.len == 0:
    notice("No projects registered. Run `desk project discover PATH --register`")
    return
  let res = checkProjectsStatus(projects)
  for e in res.errors: caution(e)
  var shownAny = false
  for st in res.states:
    var notes: seq[string]
    if st.missing: notes.add(bad("gone"))
    elif st.notRepo: notes.add(mute("not a repo"))
    else:
      if st.dirty > 0: notes.add(warning($st.dirty & " dirty"))
      if st.ahead.len > 0 and st.ahead != "0/0":
        let sides = st.ahead.split('/')
        if sides.len == 2:
          if sides[1] != "0": notes.add(info(sides[1] & " unpushed"))
          if sides[0] != "0": notes.add(warning(sides[0] & " behind"))
      if st.stashes > 0: notes.add($st.stashes & " stashed")
    if notes.len == 0 and not showAll:
      continue
    shownAny = true
    let body = if notes.len > 0: notes.join("  ") else: good("clean")
    let br = if st.branch.len > 0 and st.branch != "HEAD": mute("  " &
        st.branch) else: ""
    echo "  " & padRight(strong(st.project), 20) & body & br
  if not shownAny:
    success("Everything is clean, pushed, and unstashed.")

proc handleWhereSub(argsIn: seq[string]) =
  var args = argsIn
  if args.len == 0 or popFlag(args, ["-h", "--help"]):
    echo "Usage: desk project where NAME"; return
  rejectUnknownOptions(args)
  let hit = resolveProjectTarget(pstore.listProjects(), args[0])
  if hit.ambiguous:
    die("Ambiguous project '" & args[0] & "': " & hit.options.join(", "), 2)
  if not hit.found:
    die("No project called '" & args[0] & "'", 2)
  if hit.target.isLocal:
    echo hit.target.path
  else:
    echo hit.target.machine & ":" & hit.target.path

proc handleSearchSub*(argsIn: seq[string]) =
  var args = argsIn
  if args.len == 0 or popFlag(args, ["-h", "--help"]):
    echo "Usage: desk project search WORDS..."; return
  rejectUnknownOptions(args)
  let q = args.join(" ")
  let found = searchStore(q)
  var total = 0
  if found.projects.len > 0:
    echo heading("Projects")
    for p in found.projects:
      echo "  " & padRight(strong(p.name), 22) & mute(clip(p.description, 60))
      inc total
  if found.tasks.len > 0:
    echo heading("Tasks")
    for t in found.tasks:
      echo "  " & stateMark(t.state) & " " & mute(t.project & " #" &
          $t.number) & "  " & t.title
      inc total
  if found.plans.len > 0:
    echo heading("Plans")
    for pl in found.plans:
      echo "  " & stateMark(pl.state) & " " & mute(pl.project & " plan #" &
          $pl.number) & "  " & pl.title
      inc total
  if found.files.len > 0:
    echo heading("Files")
    for f in found.files:
      echo "  " & mute(f.kind & " ") & f.name & "/" & f.relPath
      if f.snippet.len > 0:
        echo "      " & mute("… " & clip(f.snippet, 90) & " …")
      inc total
  if total == 0:
    notice("Nothing matches '" & q & "'")

# --- Main `desk project` entrypoint -------------------------------------------

proc handleProject*(argsIn: seq[string]) =
  var args = argsIn
  if args.len == 0 or args[0] in ["-h", "--help"]:
    showProjectHelp(); return
  let cmd = args[0]
  args.delete(0)

  case cmd
  of "todo", "td", "task", "tasks":
    handleTodoSub(args)
  of "plan", "pl", "plans":
    handlePlanSub(args)
  of "doc", "docs":
    handleDocSub(args)
  of "template", "t", "templates":
    handleTemplateSub(args)
  of "status", "st":
    handleStatusSub(args)
  of "where", "path":
    handleWhereSub(args)
  of "search", "find":
    handleSearchSub(args)
  of "new", "create":
    if popFlag(args, ["-h", "--help"]):
      echo "Usage: desk project new TEMPLATE TARGET_PATH [--name N] [--flavour F] [--namespace NS] [--description D] [--tags A,B] [--no-git]"
      return
    let cfg = appConfig()
    let defaultNs = if cfg.namespace.len > 0: cfg.namespace else: "default"
    let name = popValue(args, ["-n", "--name"])
    let flavour = popValue(args, ["--flavour", "--flavor"], cfg.defaultFlavour)
    let ns = popValue(args, ["--namespace"], defaultNs)
    let desc = popValue(args, ["-d", "--description"])
    let tagsRaw = popValue(args, ["--tags"])
    let noGit = popFlag(args, ["--no-git"])
    rejectUnknownOptions(args)
    requireArgs(args, 2, "desk project new TEMPLATE TARGET_PATH [options]")
    let target = absolutePath(expandTilde(args[1])).normalizedPath()
    try:
      let res = applyTemplate(args[0], target, name, flavour, noGit = noGit)
      let det = detectProject(target)
      let now = nowStamp()
      var p = Project(
        name: res.effectiveName,
        namespace: ns,
        templateName: args[0],
        description: desc,
        language: if det.found: det.project.language else: "",
        framework: if det.found: det.project.framework else: "",
        createdAt: now,
        updatedAt: now,
      )
      for tag in tagsRaw.split(','):
        if tag.strip().len > 0: p.tags.add(tag.strip())
      p.setCheckout("", target)
      pstore.saveProject(p)
      success("Created and registered " & accent(p.name) & " -> " & target)
      runProjectAddHooks([("name", p.name), ("path", target), ("template", args[0])])
    except CatchableError as err:
      die(err.msg)
  of "add", "a":
    let pathVal = popValue(args, ["-p", "--path"], getCurrentDir())
    let ns = popValue(args, ["-n", "--namespace"],
        if appConfig().namespace.len > 0: appConfig().namespace else: "default")
    let desc = popValue(args, ["-d", "--description"])
    let lang = popValue(args, ["-l", "--language"])
    let fw = popValue(args, ["-f", "--framework"])
    let tags = popValues(args, ["--tag", "--tags"])
    let onMachine = popValue(args, ["-m", "--machine"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project add NAME [--path PATH] [--machine M]")
    let name = args[0]
    let now = nowStamp()
    let loaded = pstore.loadProject(name)
    var p = if loaded.found: loaded.project else: Project(name: name,
        namespace: ns, createdAt: now)
    if desc.len > 0: p.description = desc
    if lang.len > 0: p.language = lang
    if fw.len > 0: p.framework = fw
    for t in tags:
      if t notin p.tags: p.tags.add(t)
    let absPath = if onMachine.len > 0: pathVal else: absolutePath(expandTilde(
        pathVal)).normalizedPath()
    if p.language.len == 0 and onMachine.len == 0 and dirExists(absPath):
      let det = detectProject(absPath)
      if det.found: p.language = det.project.language
    p.setCheckout(onMachine, absPath)
    p.updatedAt = now
    pstore.saveProject(p)
    success("Saved project " & accent(name) & " (" & displayMachine(onMachine) &
        ": " & absPath & ")")
    runProjectAddHooks([("name", name), ("path", absPath), ("machine", onMachine)])
  of "list", "ls", "l":
    let onMachine = popValue(args, ["-m", "--machine"])
    let localOnly = popFlag(args, ["--local"])
    let raw = popFlag(args, ["-r", "--raw"])
    let asJson = popFlag(args, ["--json"])
    rejectUnknownOptions(args)
    var projects = pstore.listProjects()
    if localOnly:
      projects = projects.filterIt(it.localPath().len > 0)
    elif onMachine.len > 0:
      projects = projects.filterIt(it.checkoutOn(onMachine).len > 0)
    if asJson:
      var arr = newJArray()
      for p in projects: arr.add(projectJsonNode(p))
      echo arr.pretty()
    elif raw:
      for p in projects:
        let co = p.primaryCheckout()
        echo p.name & "\t" & displayMachine(co.machine) & "\t" & co.path &
            "\t" & p.language
    elif projects.len == 0:
      notice("No projects registered. Run `desk project add NAME` or `desk project discover PATH --register`")
    else:
      var rows: seq[seq[string]]
      for p in projects:
        let hosts = p.checkouts.mapIt(displayMachine(it.machine)).join(", ")
        let co = p.primaryCheckout()
        rows.add(@[p.name, noneIfEmpty(hosts), noneIfEmpty(co.path),
            noneIfEmpty(p.language)])
      echo table(@["Project", "Machines", "Path", "Language"], rows)
  of "show", "info":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project show NAME")
    let loaded = pstore.loadProject(args[0])
    if not loaded.found: die("Project '" & args[0] & "' not found")
    let p = loaded.project
    let tasks = pstore.listTasks(p.name).filterIt(it.state != "done")
    let docs = pstore.listDocs(p.name)
    echo heading(p.name, p.namespace)
    var rows = @[
      ("language", p.language),
      ("framework", p.framework),
      ("template", p.templateName),
      ("description", p.description),
      ("tags", p.tags.join(", ")),
      ("tasks", if tasks.len > 0: $tasks.len & " open" else: ""),
      ("docs", if docs.len > 0: $docs.len & " file(s)" else: ""),
      ("updated", displayStamp(p.updatedAt)),
    ]
    for co in p.checkouts:
      rows.add(("checkout", displayMachine(co.machine) & "  " & co.path))
    echo facts(rows)
  of "edit", "set":
    let desc = popValue(args, ["-d", "--description"])
    let lang = popValue(args, ["-l", "--language"])
    let ns = popValue(args, ["-n", "--namespace"])
    let addTags = popValues(args, ["--tag"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project edit NAME [options]")
    let loaded = pstore.loadProject(args[0])
    if not loaded.found: die("Project '" & args[0] & "' not found")
    var p = loaded.project
    if desc.len > 0: p.description = desc
    if lang.len > 0: p.language = lang
    if ns.len > 0: p.namespace = ns
    for t in addTags:
      if t notin p.tags: p.tags.add(t)
    p.updatedAt = nowStamp()
    pstore.saveProject(p)
    success("Updated project " & accent(p.name))
  of "rename", "mv":
    rejectUnknownOptions(args)
    requireArgs(args, 2, "desk project rename OLD NEW")
    try:
      pstore.renameProject(args[0], args[1])
      success("Renamed " & args[0] & " -> " & accent(args[1]))
    except CatchableError as err:
      die(err.msg)
  of "rm", "remove", "delete":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project rm NAME")
    if not pstore.deleteProject(args[0]):
      die("Project '" & args[0] & "' not found")
    success("Removed project " & args[0])
  of "clone", "get":
    let intoRoot = popValue(args, ["--root"], codeRoot())
    let atPath = popValue(args, ["--path"])
    let branch = popValue(args, ["-b", "--branch"])
    let dryRun = popFlag(args, ["--dry-run", "-n"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project clone URL|owner/repo [options]")
    let repo = parseRepoRef(args[0])
    if repo.name.len == 0: die("Could not parse repository ref: " & args[0], 2)
    let target = if atPath.len > 0: atPath else: layoutPath(intoRoot, repo)
    var cloneCmd = "git clone"
    if branch.len > 0: cloneCmd.add(" --branch " & quoteShell(branch))
    cloneCmd.add(" " & quoteShell(repo.url) & " " & quoteShell(target))
    if dryRun:
      echo cloneCmd
      return
    createDir(parentDir(target))
    if execCmd(cloneCmd) != 0: die("git clone failed")
    let det = detectProject(target)
    discard registerDiscovered(@[DetectedProject(name: repo.name,
        path: target, language: if det.found: det.project.language else: "")])
    success(repo.name & " -> " & target)
  of "adopt":
    let inPlace = popFlag(args, ["--in-place", "--here"])
    let intoRoot = popValue(args, ["--root"], codeRoot())
    let dryRun = popFlag(args, ["--dry-run", "-n"])
    rejectUnknownOptions(args)
    let src = expandFilename(if args.len > 0: args[0] else: getCurrentDir())
    if not dirExists(src): die("Not a directory: " & src, 2)
    if inPlace:
      let det = detectProject(src)
      let name = src.lastPathPart
      if dryRun: echo "register " & name & " -> " & src; return
      discard registerDiscovered(@[DetectedProject(name: name, path: src,
          language: if det.found: det.project.language else: "")])
      success("Registered " & accent(name) & " -> " & src)
      return
    let asked = runGit(src, ["remote", "get-url", "origin"])
    if asked.exitCode != 0 or asked.output.strip().len == 0:
      die("No origin remote in " & src &
          " (pass --in-place to register where it is)", 2)
    let repo = parseRepoRef(asked.output.strip())
    let target = layoutPath(intoRoot, repo)
    if dryRun: echo src & " -> " & target; return
    if target != src:
      if dirExists(target): die("Target already exists: " & target)
      createDir(parentDir(target))
      moveDir(src, target)
    let det = detectProject(target)
    discard registerDiscovered(@[DetectedProject(name: repo.name, path: target,
        language: if det.found: det.project.language else: "")])
    success("Adopted " & accent(repo.name) & " -> " & target)
  of "discover", "scan":
    let depthStr = popValue(args, ["--depth"], "3")
    let register = popFlag(args, ["--register", "--save"])
    let asJson = popFlag(args, ["--json"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk project discover PATH [--depth N] [--register]")
    let depth = try: parseInt(depthStr) except ValueError: 3
    var found: seq[DetectedProject]
    try:
      found = discoverLocalProjects(expandTilde(args[0]), depth)
    except CatchableError as err:
      die(err.msg)
    if register:
      let counts = registerDiscovered(found)
      success("Registered " & $counts.added & " new, " & $counts.updated & " updated")
    elif asJson:
      var arr = newJArray()
      for item in found:
        arr.add(%*{"name": item.name, "path": item.path,
            "language": item.language})
      echo arr.pretty()
    elif found.len == 0:
      notice("No projects discovered")
    else:
      echo table(@["Name", "Path", "Language"],
          found.mapIt(@[it.name, it.path, noneIfEmpty(it.language)]))
  else:
    die("Unknown project command: " & cmd & " (run `desk project --help`)", 2)
