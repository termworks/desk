## `desk agent` — agent profiles, skills, rules, and local tool application.

import std/[os, sequtils, sets, strutils, terminal]

import ../agents/apply
import ../agents/render
import ../agents/rules
import ../agents/skills
import ../agents/tools
import ../core/cliargs
import ../core/config
import ../core/fs
import ../core/paths
import ../core/ui
import ../tui/skill_picker

proc showAgentHelp() =
  echo heading("desk agent", "canonical agent profiles, skills, and rules for all coding tools") & """


Usage: desk agent <COMMAND>

Profiles:
  list                        list profiles and target tools
  show NAME [--render TOOL]   inspect AGENT.md or rendered output for a tool
  new NAME [DESCRIPTION...]   create a starter AGENT.md
  edit NAME                   edit AGENT.md in $EDITOR
  rm NAME                     remove an agent profile
  apply [--notes]             render profiles, link skills, and write rules locally
  seed [--force]              seed shipped starter agents and skills into store

Nested resources:
  skill (sk)                  list|show|new|edit|rm|install|update|link|seed
  rule  (r)                   show|edit|set|apply|list|rm

Targets: Claude Code, OpenCode, Gemini/Antigravity, Codex, Muse, and Magi.
"""

proc showSkillHelp() =
  echo heading("desk agent skill", "reusable coding-agent skills") & """


Usage: desk agent skill <COMMAND>

  list                        list skills in store and symlink status
  show NAME                   list files in a skill
  new NAME [DESCRIPTION...]   create a starter SKILL.md
  edit NAME [FILE]            edit SKILL.md (or FILE) in $EDITOR
  rm NAME                     remove a skill and refresh links
  install SOURCE [options]    install from git repo or folder (--all, --ref, --path, --name)
  update [NAME...]            refresh git-installed skills from upstream
  link                        re-symlink all skills into configured targets
  seed [--force]              seed shipped starter skills into store
"""

proc showRuleHelp() =
  echo heading("desk agent rule", "global and per-project AGENTS.md instructions") & """


Usage: desk agent rule <COMMAND>

  show [global|PROJECT]       print rules
  edit [global|PROJECT]       edit rules in $EDITOR
  set global|PROJECT FILE     import a local file as rules
  apply                       write global rules to tools and project AGENTS.md
  list                        list rule scopes in store
  rm global|PROJECT           remove rules for a scope
"""

proc handleSkillSub(argsIn: seq[string]) =
  var args = argsIn
  if args.len == 0 or popFlag(args, ["-h", "--help"]):
    showSkillHelp(); return
  let cmd = args[0]
  args.delete(0)

  case cmd
  of "list", "ls", "l":
    rejectUnknownOptions(args)
    let skills = listSkills()
    if skills.len == 0:
      notice("No skills in store. Install with `desk agent skill install SOURCE` or `desk agent skill seed`")
      return
    let totalTargets = skillTargets().len
    var rows: seq[seq[string]]
    for s in skills:
      let linked = $s.linkedTools.len & "/" & $totalTargets & " " &
          s.linkedTools.join(" ")
      rows.add(@[s.name, linked.strip(), $s.fileCount, clip(s.description, 52)])
    echo table(@["Skill", "Linked", "Files", "Description"], rows)
  of "show", "info":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent skill show NAME")
    let dir = skillsDir() / args[0]
    if not dirExists(dir): die("Skill '" & args[0] & "' not found")
    echo heading(args[0], dir)
    for f in collectFiles(dir):
      echo "  " & mute("·") & " " & padRight(f.relPath, 44) & mute(padLeft(
          formatBytes(f.size), 10))
  of "new", "create":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent skill new NAME [DESCRIPTION...]")
    let name = sanitizeSkillName(args[0])
    let desc = if args.len > 1: args[1 .. ^1].join(
        " ") else: "Reusable agent skill"
    let dst = skillsDir() / name / "SKILL.md"
    if fileExists(dst): die("Skill '" & name & "' already exists", 2)
    atomicWriteFile(dst, StarterSkill.replace("$name", name).replace(
        "$description", desc))
    success("Created skill " & accent(name))
  of "edit":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent skill edit NAME [FILE]")
    let rel = if args.len > 1: cleanRelPath(args[1]) else: "SKILL.md"
    let target = skillsDir() / args[0] / rel
    if not fileExists(target): die("Skill file not found: " & target)
    if not openInEditor(target, appConfig().editor): die("Editor exited with an error")
    success("Saved " & accent(args[0] & "/" & rel))
  of "rm", "remove", "delete":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent skill rm NAME")
    if not deleteSkill(args[0]): die("Skill '" & args[0] & "' not found")
    discard linkSkills()
    success("Removed skill " & args[0])
  of "link":
    rejectUnknownOptions(args)
    let lnk = linkSkills()
    success("Skills linked: " & $lnk.linked & " created, " & $lnk.removed & " removed")
    for s in lnk.skipped:
      caution("Left " & s & " alone: real folder, not a link")
  of "seed":
    let force = popFlag(args, ["-f", "--force"])
    rejectUnknownOptions(args)
    let res = seedSkills(force)
    discard linkSkills()
    success("Skills seeded: +" & $res.added & " added, ~" & $res.updated & " updated")
  of "install":
    let all = popFlag(args, ["--all", "-y", "--yes"])
    let noLink = popFlag(args, ["--no-link"])
    let gitRef = popValue(args, ["--ref", "-b", "--branch"])
    let subpath = popValue(args, ["--path", "--subpath"])
    let nameOv = popValue(args, ["--name"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent skill install SOURCE [options]")
    let source = try: parseSkillSource(args[0], gitRef, subpath)
      except SkillInstallError as err: die(err.msg, 2); SkillSource()
    var existing = initHashSet[string]()
    for s in listSkills(): existing.incl(s.name)
    var tmpDir = ""
    var repoDir = ""
    defer:
      if tmpDir.len > 0 and dirExists(tmpDir): removeDir(tmpDir)
    try:
      if source.kind == sskGit:
        tmpDir = getTempDir() / ("desk-skill-install-" & $getCurrentProcessId())
        notice("Fetching " & source.url & "...")
        cloneSkillRepo(source, tmpDir)
        repoDir = tmpDir
      else:
        repoDir = source.path

      var discovered = discoverSkills(repoDir, source.repoName, source.subpath)
      for i in 0 ..< discovered.len:
        discovered[i].existsLocally = discovered[i].name in existing

      let baseDir = if source.subpath.len > 0: repoDir /
          source.subpath else: repoDir
      let interactive = not all and isatty(stdin) and isatty(stdout)
      var selected: seq[SelectedSkill]
      if interactive:
        let repoFiles = collectFiles(baseDir)
        if repoFiles.len == 0: die("No files found in " & args[0], 2)
        let picked = runSkillPicker(args[0], baseDir, source.repoName,
            discovered, repoFiles)
        if not picked.confirmed:
          notice("Cancelled"); return
        selected = picked.skills
      else:
        if discovered.len == 0: die("No skills found in " & args[0], 2)
        for sk in discovered:
          selected.add(SelectedSkill(name: sk.name, baseDir: sk.fullDir,
              relFiles: sk.files.mapIt(it.relPath)))

      if nameOv.len > 0:
        if selected.len != 1: die("--name requires a single selected skill", 2)
        selected[0].name = sanitizeSkillName(nameOv)

      for sk in selected:
        writeSkillFromSelection(sk, source, repoDir)
        echo "  " & good("✓ ") & accent(sk.name) & mute("  (" &
            $sk.relFiles.len & " files)")
      if not noLink:
        let lnk = linkSkills()
        notice("Linked " & $lnk.linked & " skill symlink(s)")
    except CatchableError as err:
      die(err.msg)
  of "update":
    let noLink = popFlag(args, ["--no-link"])
    rejectUnknownOptions(args)
    try:
      let res = updateInstalledSkills(args)
      success("Updated " & $res.updated & " skill(s), skipped " & $res.skipped)
      if not noLink and res.updated > 0:
        discard linkSkills()
    except CatchableError as err:
      die(err.msg)
  else:
    die("Unknown skill command: " & cmd, 2)

proc handleRuleSub(argsIn: seq[string]) =
  var args = argsIn
  if popFlag(args, ["-h", "--help"]):
    showRuleHelp(); return
  let cmd = if args.len == 0: "show" else: args[0]
  if args.len > 0: args.delete(0)
  rejectUnknownOptions(args)

  case cmd
  of "show", "cat":
    let scope = if args.len > 0: args[0] else: GlobalRulesKey
    let res = readRule(scope)
    if not res.found: notice("No rules for '" & scope & "'")
    else: stdout.write(res.content)
  of "edit":
    let scope = if args.len > 0: args[0] else: GlobalRulesKey
    let target = ruleFile(scope)
    if not fileExists(target):
      writeRule(scope, "# Rules (" & scope & ")\n\n")
    if not openInEditor(target, appConfig().editor): die("Editor exited with an error")
    success("Saved rules for " & accent(scope))
  of "set":
    requireArgs(args, 2, "desk agent rule set global|PROJECT FILE")
    if not fileExists(args[1]): die("File not found: " & args[1], 2)
    writeRule(args[0], readFile(args[1]))
    success("Updated rules for " & accent(args[0]))
  of "apply":
    let rep = applyRules()
    success("Rules applied: " & $rep.rulesWritten.len & " written")
    for p in rep.rulesLeft:
      caution("Left " & p & " alone: desk did not write it")
  of "list", "ls":
    let scopes = listRuleScopes()
    if scopes.len == 0:
      notice("No rules in store yet (`desk agent rule edit`)")
      return
    for s in scopes:
      echo "  " & accent("◆ ") & s
  of "rm", "remove", "delete":
    requireArgs(args, 1, "desk agent rule rm global|PROJECT")
    if not deleteRule(args[0]): die("No rules for '" & args[0] & "'")
    success("Removed rules for " & args[0])
  else:
    die("Unknown rule command: " & cmd, 2)

proc handleAgent*(argsIn: seq[string]) =
  var args = argsIn
  if args.len == 0 or args[0] in ["-h", "--help"]:
    showAgentHelp(); return
  let cmd = args[0]
  args.delete(0)

  case cmd
  of "skill", "sk", "skills":
    handleSkillSub(args)
  of "rule", "r", "rules":
    handleRuleSub(args)
  of "list", "ls", "l":
    rejectUnknownOptions(args)
    let profiles = listAgents()
    if profiles.len == 0:
      notice("No agent profiles in store. Run `desk agent seed` or `desk agent new NAME`")
      return
    var rows: seq[seq[string]]
    for p in profiles:
      var marks: seq[string]
      for (key, _) in ToolHomes:
        marks.add(if toolInstalled(key): good("●") else: mute("·"))
      rows.add(@[p.name] & marks & @[clip(p.description, 48)])
    echo table(@["Agent"] & ToolHomes.mapIt(it[0]) & @["Role"], rows)
  of "show", "info":
    let renderTool = popValue(args, ["--render", "-t"])
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent show NAME [--render TOOL]")
    let loaded = loadAgent(args[0])
    if not loaded.found: die("Agent '" & args[0] & "' not found")
    if renderTool.len > 0:
      for r in renderAllTargets(loaded.profile):
        if r.target == renderTool.toLowerAscii():
          echo heading(loaded.profile.name, "~/" & r.relPath)
          echo r.content
          return
      die("Unknown target tool: " & renderTool, 2)
    echo heading(loaded.profile.name, loaded.profile.description)
    echo facts([
      ("model", loaded.profile.model),
      ("mode", loaded.profile.mode),
      ("thinking", loaded.profile.thinking),
      ("skills", loaded.profile.skills.join(", ")),
      ("default", loaded.profile.defaultAction),
      ("allow", loaded.profile.allow.join(", ")),
      ("deny", loaded.profile.deny.join(", ")),
    ])
  of "new", "create":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent new NAME [DESCRIPTION...]")
    let name = args[0]
    let desc = if args.len > 1: args[1 .. ^1].join(
        " ") else: "Coding agent profile"
    if loadAgent(name).found: die("Agent '" & name & "' already exists", 2)
    saveAgent(name, StarterAgent.replace("$name", name).replace("$description", desc))
    success("Created agent " & accent(name))
  of "edit":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent edit NAME")
    let path = agentFile(args[0])
    if not fileExists(path): die("Agent '" & args[0] & "' not found")
    if not openInEditor(path, appConfig().editor): die("Editor exited with an error")
    success("Saved agent " & accent(args[0]))
  of "rm", "remove", "delete":
    rejectUnknownOptions(args)
    requireArgs(args, 1, "desk agent rm NAME")
    if not deleteAgent(args[0]): die("Agent '" & args[0] & "' not found")
    success("Removed agent " & args[0])
  of "apply", "sync":
    let verbose = popFlag(args, ["--notes", "-v", "--verbose"])
    rejectUnknownOptions(args)
    let rep = applyAll(verbose)
    success("Applied locally: " & $rep.agentsWritten & " agents · " &
        $rep.skillsLinked & " skills linked · " & $rep.rulesWritten.len & " rules")
    for s in rep.agentsSkipped & rep.skillsSkipped & rep.rulesLeft:
      caution("Left " & s & " alone")
    if verbose:
      for n in rep.notes:
        echo "  " & mute(n)
  of "seed":
    let force = popFlag(args, ["-f", "--force"])
    rejectUnknownOptions(args)
    let a = seedAgents(force)
    let s = seedSkills(force)
    success("Seeded agents(+" & $a.added & ") and skills(+" & $s.added & ")")
  else:
    die("Unknown agent command: " & cmd & " (run `desk agent --help`)", 2)
