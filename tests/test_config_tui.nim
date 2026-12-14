## Tests for Lua config, CLI router, and the 3-pillar TUI snapshot & state.

import std/[os, strutils, unittest]

import ../src/desk/core/paths
import ../src/desk/projects/store
import ../src/desk/projects/types
import ../src/desk/tui/model
import ../src/desk/tui/render
import ../src/desk/tui/state
import ./test_support

suite "config and 3-pillar TUI":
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

  test "3-pillar TUI snapshot and master-detail renderer":
    let env = newTestEnv("tui")
    defer: env.cleanup()
    discard ensureStoreLayout(env.dataDir)
    var p = Project(name: "demo", namespace: "default", language: "nim")
    p.setCheckout("", env.root)
    saveProject(p, env.dataDir)
    discard addTask("demo", "Test master-detail TUI", 2, root = env.dataDir)

    let snap = loadTuiSnapshot(env.dataDir)
    let txt = renderSnapshot(snap)
    check "Projects:" in txt
    check "Templates:" in txt
    check "Agents:" in txt

    let app = DeskApp(data: snap, pillar: pkProjects, focus: pfList,
        width: 120, height: 32)
    let frame = renderDashboard(app)
    check "Projects" in frame
    check "Templates" in frame
    check "Agents" in frame
    check "demo" in frame

    let cliSnap = env.runDesk(["tui", "--snapshot"])
    check cliSnap.code == 0
    check "Projects:" in cliSnap.output
