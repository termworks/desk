## Tests for Lua config, CLI router, multi-line geto-style TUI, drill-down, $EDITOR, and sync menus.

import std/[os, strutils, unittest]

import boba

import ../src/desk/agents/render as agentRender
import ../src/desk/agents/rules as agentRules
import ../src/desk/core/fs
import ../src/desk/core/paths
import ../src/desk/projects/store
import ../src/desk/projects/types
import ../src/desk/tui/actions
import ../src/desk/tui/app
import ../src/desk/tui/model
import ../src/desk/tui/overlay
import ../src/desk/tui/render
import ../src/desk/tui/state
import ./test_support

proc keyMsg(s: string): Msg =
  case s
  of "enter": KeyPressMsg(key: Key(code: KeyEnter))
  of "esc": KeyPressMsg(key: Key(code: KeyEscape))
  of "tab": KeyPressMsg(key: Key(code: KeyTab))
  of "backspace": KeyPressMsg(key: Key(code: KeyBackspace))
  of "down": KeyPressMsg(key: Key(code: KeyDown))
  of "up": KeyPressMsg(key: Key(code: KeyUp))
  of "right": KeyPressMsg(key: Key(code: KeyRight))
  of "left": KeyPressMsg(key: Key(code: KeyLeft))
  of " ": KeyPressMsg(key: Key(code: KeySpace, text: " "))
  else:
    let ch = if s.len > 0: int32(s[0].ord) else: int32(0)
    KeyPressMsg(key: Key(code: ch, text: s))

proc sendKeys(app: DeskApp; keys: openArray[string]): Cmd =
  var last: Cmd = nil
  for k in keys:
    let (_, c) = Model(app).update(keyMsg(k))
    if c != nil: last = c
  last

suite "config and overhauled desk TUI":
  test "desk config init, check, path, and hooks":
    let env = newTestEnv("cfg")
    defer: env.cleanup()

    let r1 = env.runDesk(["config", "init"])
    check r1.code == 0
    let r2 = env.runDesk(["config", "check"])
    check r2.code == 0
    check "Config OK" in r2.output

    let hookLog = env.root / "hook.txt"
    writeFile(env.configDir / "desk" / "init.lua",
        """
local desk = require("desk")
desk.on.project_add(function(ctx)
  local f = io.open(""" & "\"" & hookLog & "\"" & """, "w")
  f:write(ctx.name .. ":" .. ctx.path)
  f:close()
end)
""")
    let r3 = env.runDesk(["project", "add", "hooked", "--path", env.root])
    check r3.code == 0
    check fileExists(hookLog)
    check readFile(hookLog).startsWith("hooked:")

  test "3-line cards, drill-down layers, $EDITOR resolution, modals, and search":
    let env = newTestEnv("tui")
    defer: env.cleanup()
    discard ensureStoreLayout(env.dataDir)

    var p = Project(name: "demo", namespace: "default", language: "nim",
        description: "Demo Nim workspace")
    p.setCheckout("", env.root)
    saveProject(p, env.dataDir)
    let pl = addPlan("demo", "TUI Overhaul",
        notes = "Multi-line cards and editor", root = env.dataDir)
    discard addTask("demo", "Build 3-line cards", 2, planNumber = pl.number,
        notes = "Match geto card aesthetic", root = env.dataDir)
    writeDoc("demo", "architecture.md", "# Architecture\n\nDetails here.\n",
        env.dataDir)

    agentRender.saveAgent("critic", StarterAgent.replace("$name",
        "critic").replace("$description", "Stateless reviewer"), env.dataDir)
    atomicWriteFile(skillsDir(env.dataDir) / "caveman" / "SKILL.md",
        "---\nname: caveman\ndescription: Short replies\n---\n\nBe terse.\n")
    atomicWriteFile(skillsDir(env.dataDir) / "caveman" / "scripts" / "check.sh",
        "#!/bin/sh\necho ok\n")
    agentRules.writeRule("global", "# Global rules\n\nUse built-in tools.\n",
        env.dataDir)

    let snap = loadTuiSnapshot(env.dataDir)
    let txt = renderSnapshot(snap)
    check "Projects:" in txt
    check "Templates:" in txt
    check "Agents:" in txt

    let app = newDeskApp(snap, pkProjects, width = 132, height = 34)

    # Layer 1 dashboard renders 3-line cards with metadata, subtitle, and preview.
    let frame = stripAnsi(renderDashboard(app))
    check "desk · Projects" in frame
    check "demo" in frame
    check "Demo Nim workspace" in frame
    check "1 tasks" in frame
    check "e edit" in frame

    # Drill into Project (Layer 2: Tasks · Plans · Docs · Rules · Config)
    discard sendKeys(app, ["enter"])
    check app.inDrill()
    check app.currentDrill().kind == dkProject
    let projFrame = stripAnsi(renderDashboard(app))
    check "desk › Projects › demo" in projFrame
    check "Build 3-line cards" in projFrame
    check "Match geto card aesthetic" in projFrame

    # Switch to Plans inside Project, then drill into Plan (Layer 3!)
    discard sendKeys(app, ["tab"])
    check currentScope(app).name == "Plans"
    discard sendKeys(app, ["enter"])
    check app.drill.len == 2
    check app.currentDrill().kind == dkPlan
    check "Build 3-line cards" in stripAnsi(renderDashboard(app))

    # Pop back twice cleanly
    discard sendKeys(app, ["esc", "esc"])
    check not app.inDrill()

    # Switch to Agents -> Skills -> drill into skill files -> edit in $EDITOR
    discard sendKeys(app, ["3", "tab"])
    check currentScope(app).name == "Skills"
    let skillFrame = stripAnsi(renderDashboard(app))
    check "caveman" in skillFrame
    check "Short replies" in skillFrame

    discard sendKeys(app, ["enter"])
    check app.inDrill()
    check app.currentDrill().kind == dkSkill
    let filesFrame = stripAnsi(renderDashboard(app))
    check "SKILL.md" in filesFrame
    check "scripts/check.sh" in filesFrame

    # Pressing `e` returns an ExecProcess Cmd targeting SKILL.md
    let editCmd = sendKeys(app, ["e"])
    check editCmd != nil
    let editMsg = editCmd()
    check editMsg of ExecMsg
    let em = ExecMsg(editMsg)
    check em.args.len >= 1
    check em.args[^1].endsWith("caveman/SKILL.md")

    # Resolve editor with flags (e.g. `code --wait`)
    let (edExe, edArgs) = resolveEditorCmd("/tmp/test.md", "code --wait")
    check edExe == "code"
    check edArgs == @["--wait", "/tmp/test.md"]

    # Sync menu opens over dimmed backdrop
    discard sendKeys(app, ["esc", "S"])
    check app.mode == modeMenu
    check app.menu.kind == menuSync
    let syncView = stripAnsi(Model(app).view().content)
    check "Sync desk (knot)" in syncView
    check "Dry-run preview" in syncView
    discard sendKeys(app, ["esc"])
    check app.mode == modeMain

    # Global full-text search finds doc content across store
    let hits = runGlobalSearch("Architecture", env.dataDir)
    check hits.len >= 1
    check hits[0].kind == "doc"

    # Confirm delete modal uses Yes/No pills (defaults to No) and cancels safely
    discard sendKeys(app, ["d"])
    check app.mode == modeConfirm
    check not app.confirm.yesFocused
    let confView = stripAnsi(Model(app).view().content)
    check "Yes" in confView
    check "No" in confView
    discard sendKeys(app, ["n"])
    check app.mode == modeMain

    # Full help toggle renders all 3 columns and updates pagination safely
    discard sendKeys(app, ["?"])
    check app.showFullHelp
    let helpFrame = stripAnsi(renderDashboard(app))
    check "Navigation" in helpFrame
    check "Editing & Actions" in helpFrame
    check "Sync & System" in helpFrame
    discard sendKeys(app, ["?"])
    check not app.showFullHelp

    # Live filter mode filters cards cleanly and Esc clears
    discard sendKeys(app, ["/", "c", "a", "v", "enter"])
    check app.mode == modeMain
    check app.filter == "cav"
    check filteredItems(app).len == 1
    discard sendKeys(app, ["esc"])
    check app.filter == ""

    # CLI snapshot still works for Nix installCheckPhase
    let cliSnap = env.runDesk(["tui", "--snapshot"])
    check cliSnap.code == 0
    check "Projects:" in cliSnap.output
