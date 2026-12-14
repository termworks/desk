## Tests for the Projects pillar: CRUD, multi-machine checkouts, tasks, plans, docs, discovery, status, search.

import std/[os, strutils, unittest]

import ../src/desk/projects/discovery
import ../src/desk/projects/locate
import ../src/desk/projects/search
import ../src/desk/projects/store
import ../src/desk/projects/types
import ./test_support

suite "projects pillar":
  test "unified project, task, plan, doc, and search round-trip":
    let env = newTestEnv("projects")
    defer: env.cleanup()

    var p = Project(name: "alpha", namespace: "core", language: "nim",
        description: "Alpha service", tags: @["cli"])
    p.setCheckout("", env.root / "alpha")
    p.setCheckout("buildbox", "/srv/alpha")
    saveProject(p, env.dataDir)

    let loaded = loadProject("alpha", env.dataDir)
    check loaded.found
    check loaded.project.checkouts.len == 2
    check loaded.project.localPath() == env.root / "alpha"
    check loaded.project.checkoutOn("buildbox") == "/srv/alpha"

    let hit = resolveProjectTarget(listProjects(env.dataDir), "buildbox:alpha")
    check hit.found
    check not hit.target.isLocal
    check hit.target.path == "/srv/alpha"

    let pl = addPlan("alpha", "v1 launch", "Ship cleanly", env.dataDir)
    check pl.number == 1
    let t = addTask("alpha", "Fix mesh adapter", priority = 2,
        planNumber = pl.number, due = "2027-01-01", root = env.dataDir)
    check t.number == 1
    check listTasks("alpha", root = env.dataDir).len == 1

    writeDoc("alpha", "design/arch.md", "# Architecture\nUnified store.\n", env.dataDir)
    let doc = readDoc("alpha", "design/arch.md", env.dataDir)
    check doc.found
    check "Unified store" in doc.content

    let found = searchStore("Unified", env.dataDir)
    check found.files.len == 1
    check found.files[0].kind == "doc"

    renameProject("alpha", "beta", env.dataDir)
    check not loadProject("alpha", env.dataDir).found
    check loadProject("beta", env.dataDir).found
    check deleteProject("beta", env.dataDir)
    check listProjects(env.dataDir).len == 0

  test "local discovery recognizes build manifests":
    let env = newTestEnv("discover")
    defer: env.cleanup()
    let repoA = env.root / "ws" / "rustapp"
    let repoB = env.root / "ws" / "nimapp"
    createDir(repoA)
    createDir(repoB)
    writeFile(repoA / "Cargo.toml", "[package]\nname=\"rustapp\"\n")
    writeFile(repoB / "nimapp.nimble", "version = \"0.1.0\"\n")

    let found = discoverLocalProjects(env.root / "ws", 2)
    check found.len == 2
    let counts = registerDiscovered(found, root = env.dataDir)
    check counts.added == 2
    check listProjects(env.dataDir).len == 2

  test "CLI shortcuts and project subcommands":
    let env = newTestEnv("proj-cli")
    defer: env.cleanup()
    let r1 = env.runDesk(["project", "add", "demo", "--path", env.root,
        "--language", "nim"])
    check r1.code == 0
    let r2 = env.runDesk(["todo", "add", "Write tests", "!high", "--project", "demo"])
    check r2.code == 0
    let r3 = env.runDesk(["todo", "start", "1", "--project", "demo"])
    check r3.code == 0
    let r4 = env.runDesk(["todo", "done", "1", "--project", "demo"])
    check r4.code == 0
    let r5 = env.runDesk(["search", "Write tests"])
    check r5.code == 0
    check "Write tests" in r5.output
    let r6 = env.runDesk(["project", "where", "demo"])
    check r6.code == 0
    check env.root in r6.output
