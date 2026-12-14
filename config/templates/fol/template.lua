local desk = require("desk")

desk.template("fol", {
  description = "FOL CLI app with build.fol, .make.lua, flake.nix, tests, and release hooks",
  language = "fol",
  framework = "cli",
  tags = { "builtin", "fol", "cli" },
  environment = "The dev shell provides the FOL toolchain (`fol` CLI and LSP) from github:fol-lang/fol.",
})
