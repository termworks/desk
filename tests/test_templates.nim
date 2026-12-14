## Tests for unified templates: seed, flavours, Lua hooks, apply, install, and `project new`.

import std/[os, unittest]

import ../src/desk/projects/store
import ../src/desk/projects/templates
import ./test_support

suite "templates":
  test "seed, list, apply nim and python flavour":
    let env = newTestEnv("templates")
    defer: env.cleanup()

    let seeded = seedTemplates(root = env.dataDir)
    check seeded.added >= 10
    let specs = listTemplates(env.dataDir)
    check specs.len >= 10

    let nimOut = env.root / "my_nim_app"
    let applied = applyTemplate("nim", nimOut, noGit = true, root = env.dataDir)
    check applied.effectiveName == "my_nim_app"
    check fileExists(nimOut / "my_nim_app.nimble")

    let pyOut = env.root / "py_uv_app"
    let pyRes = applyTemplate("python", pyOut, requestedFlavour = "uv",
        noGit = true, root = env.dataDir)
    check pyRes.flavour == "uv"
    check dirExists(pyOut)

  test "install custom template from folder with Lua filter":
    let env = newTestEnv("tpl-custom")
    defer: env.cleanup()

    let custom = env.root / "custom-tpl"
    createDir(custom)
    writeFile(custom / "template.lua", """
local desk = require("desk")
desk.template("custom", { description = "Custom", language = "zig" })
""")
    writeFile(custom / "init.lua", """
local desk = require("desk")
desk.on.file(function(ctx)
  if ctx.rel == "secret.txt" then return { skip = true } end
end)
""")
    writeFile(custom / "hello.txt", "Hello {{name}} ({{PascalName}})!\n")
    writeFile(custom / "secret.txt", "should be skipped\n")

    let installed = installTemplate(custom, root = env.dataDir)
    check installed == @["custom"]

    let outDir = env.root / "demo_proj"
    discard applyTemplate("custom", outDir, noGit = true, root = env.dataDir)
    check fileExists(outDir / "hello.txt")
    check readFile(outDir / "hello.txt") == "Hello demo_proj (DemoProj)!\n"
    check not fileExists(outDir / "secret.txt")

  test "CLI project new and fol template scaffold":
    let env = newTestEnv("proj-new")
    defer: env.cleanup()
    let target = env.root / "new_zig_tool"
    let res = env.runDesk(["project", "new", "zig", target, "--no-git"])
    check res.code == 0
    check fileExists(target / "build.zig")
    check loadProject("new_zig_tool", env.dataDir).found

    let folTarget = env.root / "fol_demo"
    let folRes = env.runDesk(["template", "apply", "fol", folTarget, "--no-git"])
    check folRes.code == 0
    check fileExists(folTarget / "build.fol")
