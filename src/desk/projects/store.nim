## Direct filesystem store for projects, tasks, plans, and docs.

import std/[algorithm, json, os, strutils]

import ../core/fs
import ../core/paths
import ../core/toml
import ./types

# --- Project CRUD -------------------------------------------------------------

proc projectDir*(name: string; root = ""): string =
  projectsDir(root) / name

proc projectFile*(name: string; root = ""): string =
  projectDir(name, root) / "project.toml"

proc loadProject*(name: string; root = ""): tuple[found: bool;
    project: Project] =
  let path = projectFile(name, root)
  if not fileExists(path):
    return (false, Project())
  var p = Project(name: name, namespace: "default")
  var inCheckout = false
  for rawLine in readFile(path).splitLines():
    let line = rawLine.strip()
    if line.len == 0 or line.startsWith("#"):
      continue
    if line == "[[checkouts]]":
      p.checkouts.add(ProjectCheckout())
      inCheckout = true
      continue
    if not line.contains("="):
      continue
    let (key, value) = splitKeyValue(line)
    if inCheckout and p.checkouts.len > 0:
      let idx = p.checkouts.high
      case key
      of "machine": p.checkouts[idx].machine = unquoteToml(value)
      of "path": p.checkouts[idx].path = unquoteToml(value)
      else: discard
    else:
      case key
      of "name": p.name = unquoteToml(value)
      of "namespace": p.namespace = unquoteToml(value)
      of "template": p.templateName = unquoteToml(value)
      of "description": p.description = unquoteToml(value)
      of "language": p.language = unquoteToml(value)
      of "framework": p.framework = unquoteToml(value)
      of "tags": p.tags = parseStringArray(value)
      of "created_at": p.createdAt = unquoteToml(value)
      of "updated_at": p.updatedAt = unquoteToml(value)
      else: discard
  (true, p)

proc saveProject*(p: Project; root = "") =
  if not validName(p.name):
    raise newException(ValueError, "invalid project name: " & p.name)
  var text = "schema_version = " & $SchemaVersion & "\n"
  text.add("name = " & tomlString(p.name) & "\n")
  text.add("namespace = " & tomlString(if p.namespace.len >
      0: p.namespace else: "default") & "\n")
  if p.templateName.len > 0:
    text.add("template = " & tomlString(p.templateName) & "\n")
  if p.description.len > 0:
    text.add("description = " & tomlString(p.description) & "\n")
  if p.language.len > 0:
    text.add("language = " & tomlString(p.language) & "\n")
  if p.framework.len > 0:
    text.add("framework = " & tomlString(p.framework) & "\n")
  if p.tags.len > 0:
    text.add("tags = " & tomlArray(p.tags) & "\n")
  let now = nowStamp()
  text.add("created_at = " & tomlString(if p.createdAt.len >
      0: p.createdAt else: now) & "\n")
  text.add("updated_at = " & tomlString(if p.updatedAt.len >
      0: p.updatedAt else: now) & "\n")
  for co in p.checkouts:
    text.add("\n[[checkouts]]\n")
    text.add("machine = " & tomlString(co.machine) & "\n")
    text.add("path = " & tomlString(co.path) & "\n")
  atomicWriteFile(projectFile(p.name, root), text)

proc listProjects*(root = ""): seq[Project] =
  let base = projectsDir(root)
  if not dirExists(base):
    return
  var names: seq[string]
  for kind, path in walkDir(base):
    if kind == pcDir:
      let name = extractFilename(path)
      if not name.startsWith(".") and fileExists(path / "project.toml"):
        names.add(name)
  names.sort()
  for name in names:
    let loaded = loadProject(name, root)
    if loaded.found:
      result.add(loaded.project)

proc deleteProject*(name: string; root = ""): bool =
  let dir = projectDir(name, root)
  if not dirExists(dir):
    return false
  removeDir(dir)
  true

proc renameProject*(oldName, newName: string; root = "") =
  if not validName(newName):
    raise newException(ValueError, "invalid project name: " & newName)
  let oldDir = projectDir(oldName, root)
  let newDir = projectDir(newName, root)
  if not dirExists(oldDir):
    raise newException(ValueError, "Project '" & oldName & "' not found")
  if dirExists(newDir):
    raise newException(ValueError, "Project '" & newName & "' already exists")
  moveDir(oldDir, newDir)
  var loaded = loadProject(newName, root)
  if loaded.found:
    loaded.project.name = newName
    loaded.project.updatedAt = nowStamp()
    saveProject(loaded.project, root)

proc setCheckout*(p: var Project; machine, path: string) =
  let normMachine = if machine.len == 0 or machine == "local": thisMachine() else: machine
  for i in 0 .. p.checkouts.high:
    if p.checkouts[i].machine == normMachine:
      p.checkouts[i].path = path
      return
  p.checkouts.add(ProjectCheckout(machine: normMachine, path: path))

proc localPath*(p: Project): string =
  let me = thisMachine()
  for co in p.checkouts:
    if co.machine == me or co.machine == "" or co.machine == "local":
      return co.path
  ""

proc primaryCheckout*(p: Project): ProjectCheckout =
  let me = thisMachine()
  for co in p.checkouts:
    if co.machine == me or co.machine == "" or co.machine == "local":
      return co
  if p.checkouts.len > 0:
    return p.checkouts[0]
  ProjectCheckout()

proc checkoutOn*(p: Project; machine: string): string =
  let target = if machine == "local" or machine.len == 0: thisMachine() else: machine
  for co in p.checkouts:
    if co.machine == target or (target == thisMachine() and co.machine in ["", "local"]):
      return co.path
  ""

# --- Tasks --------------------------------------------------------------------

proc tasksDir*(project: string; root = ""): string =
  projectDir(project, root) / "tasks"

proc formatTaskMd(t: Task): string =
  var lines = @[
    "---",
    "number: " & $t.number,
    "title: " & quoteYaml(t.title),
    "state: " & (if t.state.len > 0: t.state else: "todo"),
    "priority: " & $t.priority,
    "plan: " & $t.planNumber,
    "due: " & quoteYaml(t.due),
    "created: " & quoteYaml(t.createdAt),
    "updated: " & quoteYaml(t.updatedAt),
    "done_at: " & quoteYaml(t.doneAt),
    "---",
  ]
  let notes = t.notes.strip(leading = false)
  if notes.len > 0:
    lines.add("")
    lines.add(notes)
  lines.join("\n") & "\n"

proc parseTaskFile(project, path: string): Task =
  let (meta, body) = parseFrontmatter(readFile(path))
  let fallbackNum = try: parseInt(splitFile(path).name) except ValueError: 0
  Task(
    project: project,
    number: meta{"number"}.getInt(fallbackNum),
    title: meta{"title"}.getStr(),
    state: meta{"state"}.getStr("todo"),
    priority: meta{"priority"}.getInt(1),
    planNumber: meta{"plan"}.getInt(0),
    due: meta{"due"}.getStr(),
    notes: body,
    createdAt: meta{"created"}.getStr(),
    updatedAt: meta{"updated"}.getStr(),
    doneAt: meta{"done_at"}.getStr(),
  )

proc listTasks*(project = ""; state = ""; root = ""): seq[Task] =
  let projectList =
    if project.len > 0: @[project]
    else:
      var names: seq[string]
      for p in listProjects(root):
        names.add(p.name)
      names
  for pname in projectList:
    let dir = tasksDir(pname, root)
    if not dirExists(dir):
      continue
    var files: seq[string]
    for kind, path in walkDir(dir):
      if kind == pcFile and path.endsWith(".md"):
        files.add(path)
    files.sort()
    for path in files:
      let t = parseTaskFile(pname, path)
      if state.len == 0 or t.state == state:
        result.add(t)
  result.sort(proc (a, b: Task): int =
    result = cmp(a.project, b.project)
    if result == 0:
      result = cmp(a.number, b.number))

proc loadTask*(project: string; number: int; root = ""): tuple[found: bool; task: Task] =
  let path = tasksDir(project, root) / ($number & ".md")
  if not fileExists(path):
    return (false, Task())
  (true, parseTaskFile(project, path))

proc nextTaskNumber(project: string; root = ""): int =
  result = 1
  for t in listTasks(project, root = root):
    if t.number >= result:
      result = t.number + 1

proc saveTask*(t: Task; root = "") =
  let path = tasksDir(t.project, root) / ($t.number & ".md")
  atomicWriteFile(path, formatTaskMd(t))

proc addTask*(project, title: string; priority = 1; planNumber = 0;
    due = ""; notes = ""; root = ""): Task =
  let now = nowStamp()
  if not loadProject(project, root).found:
    saveProject(Project(name: project, namespace: "default",
        createdAt: now, updatedAt: now), root)
  result = Task(
    project: project,
    number: nextTaskNumber(project, root),
    title: title,
    state: "todo",
    priority: clamp(priority, 0, 2),
    planNumber: planNumber,
    due: due,
    notes: notes,
    createdAt: now,
    updatedAt: now,
  )
  saveTask(result, root)

proc deleteTask*(project: string; number: int; root = ""): bool =
  let path = tasksDir(project, root) / ($number & ".md")
  if not fileExists(path):
    return false
  removeFile(path)
  true

# --- Plans --------------------------------------------------------------------

proc plansDir*(project: string; root = ""): string =
  projectDir(project, root) / "plans"

proc formatPlanMd(l: Plan): string =
  var lines = @[
    "---",
    "number: " & $l.number,
    "title: " & quoteYaml(l.title),
    "state: " & (if l.state.len > 0: l.state else: "open"),
    "created: " & quoteYaml(l.createdAt),
    "updated: " & quoteYaml(l.updatedAt),
    "---",
  ]
  let notes = l.notes.strip(leading = false)
  if notes.len > 0:
    lines.add("")
    lines.add(notes)
  lines.join("\n") & "\n"

proc parsePlanFile(project, path: string): Plan =
  let (meta, body) = parseFrontmatter(readFile(path))
  let fallbackNum = try: parseInt(splitFile(path).name) except ValueError: 0
  Plan(
    project: project,
    number: meta{"number"}.getInt(fallbackNum),
    title: meta{"title"}.getStr(),
    state: meta{"state"}.getStr("open"),
    notes: body,
    createdAt: meta{"created"}.getStr(),
    updatedAt: meta{"updated"}.getStr(),
  )

proc listPlans*(project = ""; root = ""): seq[Plan] =
  let projectList =
    if project.len > 0: @[project]
    else:
      var names: seq[string]
      for p in listProjects(root):
        names.add(p.name)
      names
  for pname in projectList:
    let dir = plansDir(pname, root)
    if not dirExists(dir):
      continue
    var files: seq[string]
    for kind, path in walkDir(dir):
      if kind == pcFile and path.endsWith(".md"):
        files.add(path)
    files.sort()
    for path in files:
      result.add(parsePlanFile(pname, path))
  result.sort(proc (a, b: Plan): int =
    result = cmp(a.project, b.project)
    if result == 0:
      result = cmp(a.number, b.number))

proc loadPlan*(project: string; number: int; root = ""): tuple[found: bool; plan: Plan] =
  let path = plansDir(project, root) / ($number & ".md")
  if not fileExists(path):
    return (false, Plan())
  (true, parsePlanFile(project, path))

proc findPlanByRef*(project, reference: string; root = ""): tuple[found: bool; plan: Plan] =
  let plans = listPlans(project, root)
  try:
    let n = parseInt(reference)
    for pl in plans:
      if pl.number == n:
        return (true, pl)
  except ValueError:
    discard
  let lower = reference.toLowerAscii()
  for pl in plans:
    if pl.title.toLowerAscii() == lower:
      return (true, pl)
  (false, Plan())

proc nextPlanNumber(project: string; root = ""): int =
  result = 1
  for pl in listPlans(project, root):
    if pl.number >= result:
      result = pl.number + 1

proc savePlan*(l: Plan; root = "") =
  let path = plansDir(l.project, root) / ($l.number & ".md")
  atomicWriteFile(path, formatPlanMd(l))

proc addPlan*(project, title: string; notes = ""; root = ""): Plan =
  let now = nowStamp()
  if not loadProject(project, root).found:
    saveProject(Project(name: project, namespace: "default",
        createdAt: now, updatedAt: now), root)
  result = Plan(
    project: project,
    number: nextPlanNumber(project, root),
    title: title,
    state: "open",
    notes: notes,
    createdAt: now,
    updatedAt: now,
  )
  savePlan(result, root)

proc deletePlan*(project: string; number: int; root = ""): bool =
  let path = plansDir(project, root) / ($number & ".md")
  if not fileExists(path):
    return false
  removeFile(path)
  true

# --- Docs ---------------------------------------------------------------------

proc docsDir*(project: string; root = ""): string =
  projectDir(project, root) / "docs"

proc listDocs*(project = ""; root = ""): seq[DocEntry] =
  let projectList =
    if project.len > 0: @[project]
    else:
      var names: seq[string]
      for p in listProjects(root):
        names.add(p.name)
      names
  for pname in projectList:
    let dir = docsDir(pname, root)
    if not dirExists(dir):
      continue
    var rels: seq[string]
    for path in walkDirRec(dir, relative = false, skipSpecial = true):
      let rel = relativePath(path, dir, '/')
      if not rel.startsWith(".") and not rel.endsWith(".keep"):
        rels.add(rel)
    rels.sort()
    for rel in rels:
      result.add(DocEntry(project: pname, relPath: rel,
          size: getFileSize(dir / rel).int))

proc readDoc*(project, relPath: string; root = ""): tuple[found: bool;
    content: string] =
  let clean = cleanRelPath(relPath)
  let path = docsDir(project, root) / clean
  if not fileExists(path):
    return (false, "")
  (true, readFile(path))

proc writeDoc*(project, relPath, content: string; root = "") =
  let clean = cleanRelPath(relPath)
  if not loadProject(project, root).found:
    let now = nowStamp()
    saveProject(Project(name: project, namespace: "default",
        createdAt: now, updatedAt: now), root)
  atomicWriteFile(docsDir(project, root) / clean, content)

proc deleteDoc*(project, relPath: string; root = ""): int =
  let clean = cleanRelPath(relPath)
  let target = docsDir(project, root) / clean
  if fileExists(target):
    removeFile(target)
    return 1
  if dirExists(target):
    var count = 0
    for _ in walkDirRec(target, relative = false, skipSpecial = true):
      inc count
    removeDir(target)
    return count
  0
