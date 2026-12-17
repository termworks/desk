# Changelog

## [0.15.4] - 2026-12-17

### <!-- 0 -->⛰️  Features

- Overhaul tui with cards, editor, sync

## [0.15.3] - 2026-12-16

### <!-- 1 -->🐛 Bug Fixes

- Resolve sibling templates and test order

### <!-- 5 -->🎨 Styling

- Format knot_adapter with nimpretty

## [0.15.2] - 2026-12-15

### <!-- 2 -->🚜 Refactor

- Pure KNOT_PIPE_FD pipe sync

## [0.15.1] - 2026-12-14

### <!-- 0 -->⛰️  Features

- Add knot RBSR env adapter

## [0.15.0] - 2026-12-14

### <!-- 0 -->⛰️  Features

- Add magi target and starter assets

### <!-- 2 -->🚜 Refactor

- 3-pillar desk without machines or sync

## [0.14.0] - 2026-12-11

### <!-- 0 -->⛰️  Features

- Add mesh sync with signed roster

## [0.13.0] - 2026-12-10

### <!-- 0 -->⛰️  Features

- Add app-wide lua config engine
- [**breaking**] Work is now desk

## [0.12.2] - 2026-12-10

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Migrate .muros.lua to .cast.lua

## [0.12.1] - 2026-12-06

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Drop github nix-cache, built by muros
- Build releases on build.bresilla.com

## [0.12.0] - 2026-12-06

### <!-- 0 -->⛰️  Features

- 4-pillar hierarchy and pure git vault
- Install from git with tree picker

### <!-- 1 -->🐛 Bug Fixes

- Template healing, cli help, and vault bugs
- Show only skills folder in picker

### <!-- 3 -->📚 Documentation

- Readme covers server, agents and skills

## [0.11.0] - 2026-11-29

### <!-- 0 -->⛰️  Features

- [**breaking**] Wing is now work

## [0.10.1] - 2026-11-29

### <!-- 0 -->⛰️  Features

- Muse and antigravity as agent targets

### <!-- 1 -->🐛 Bug Fixes

- Missing line breaks in the help

## [0.10.0] - 2026-11-28

### <!-- 0 -->⛰️  Features

- Docs, rules, search, issues and repos from the cli

## [0.9.0] - 2026-11-28

### <!-- 0 -->⛰️  Features

- Agent profiles from the wing server
- One palette, server parity, tui tasks and skills

### <!-- 1 -->🐛 Bug Fixes

- Show the token prompt, hide what is typed

### <!-- 5 -->🎨 Styling

- Nimpretty the server commands

## [0.8.0] - 2026-11-27

### <!-- 0 -->⛰️  Features

- Agent skills from the wing server
- Checkouts per machine, client tests
- Wing server, todo, plan and templates

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Merge main
- Retain five package revisions
- Merge develop
- Publish to cache.bresilla.com
- Retain five package revisions

## [0.7.4] - 2026-10-04

### <!-- 0 -->⛰️  Features

- Clone, adopt, status, tunnels and ssh config
- Check, diff and update against the template
- Hosts view and host-aware projects
- Copy a project between hosts
- Host-namespaced projects and an ssh client

### <!-- 1 -->🐛 Bug Fixes

- Show and apply what the tree declares
- Restore operator mangled by nimpretty
- Restore operator mangled by nimpretty

### <!-- 2 -->🚜 Refactor

- Fold hosts into machines

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Cache wing tagged releases
- Install the config with the binary

## [0.7.3] - 2026-08-24

### <!-- 0 -->⛰️  Features

- Remote exec, tags, facts, transfer, doctor

## [0.7.2] - 2026-08-23

### <!-- 0 -->⛰️  Features

- Make configs installs config/ into the config dir
- One nix release workflow on v* tags
- Ship an MIT LICENSE
- Init git and git-flow on apply

### <!-- 1 -->🐛 Bug Fixes

- Stage generated files for nix
- Derive go, d and python versions

### <!-- 2 -->🚜 Refactor

- Drop PROJECT for native manifests

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Track AGENTS.md again
- Say why agent notes are ignored
- Ignore agent notes and plans

## [0.7.1] - 2026-08-23

### <!-- 0 -->⛰️  Features

- Add carbon and mojo templates
- Let a template describe its shell
- Add ocaml and vala templates
- Add crystal and c3 templates
- Add haskell and odin templates

### <!-- 1 -->🐛 Bug Fixes

- Repair odin and haskell ci quoting

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Ignore compiled test binaries

## [0.7.0] - 2026-08-23

### <!-- 0 -->⛰️  Features

- Give every bundled template logic of its own
- Install templates from git, and give them logic

### <!-- 1 -->🐛 Bug Fixes

- Stop release tooling rewriting the v template version

## [0.6.0] - 2026-08-23

### <!-- 0 -->⛰️  Features

- Add a make templates recipe to sync into the config dir
- Report the built artifact from every make build
- Build c and c++ static against musl by default
- Default c and c++ to clang, add static musl builds
- Add v and d templates, default c and c++ to xmake
- Give c and c++ cmake and xmake flavours
- Drive generated projects with .make.lua and .env.lua
- Search every template root, layering common
- Add user config, placeholders and apply handlers
- Declare templates in lua, not in nim

### <!-- 1 -->🐛 Bug Fixes

- Build the zig template against zig 0.16
- Stop release tooling rewriting the nim template version
- Run the static build instead of listing the environment

### <!-- 3 -->📚 Documentation

- Document the lua config surface

### Build

- Source nim, musl and lua from the flake in CI

## [0.5.3] - 2026-08-22

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Build static musl linux only, drop macos

### Build

- Make the static musl binary the default

## [0.5.2] - 2026-08-22

### <!-- 1 -->🐛 Bug Fixes

- Format every Nim source, not one level deep
- Unload a project when the next .envrc is refused
- Read the version from wing.nimble

### <!-- 2 -->🚜 Refactor

- Drop the bobabrew --path workaround

## [0.5.1] - 2026-08-22

### <!-- 0 -->⛰️  Features

- Better structure
- Transition TUI to Bobabrew
- Embed templates and expose `dp init` command
- Add built-in starter templates

### <!-- 2 -->🚜 Refactor

- Rename project to wing and restructure src

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Cleanup

## [0.2.1] - 2026-06-21

## [0.2.0] - 2026-06-21

### <!-- 0 -->⛰️  Features

- Consolidate data management under `wing data`
- To NIIIIIM
- To NIIIIIM
- Add project, template, workspace, and machine commands

### Build

- Simplify devbox configuration and scripts

## [0.1.10] - 2025-04-25

### <!-- 0 -->⛰️  Features

- Refactor item selection and improve user interaction in app
- Enhance machine selection and user interaction in TUI
- Refactor machine listing command and implement table formatting

### <!-- 1 -->🐛 Bug Fixes

- Cleanup stupid staff

### <!-- 2 -->🚜 Refactor

- Machine command and help message in mod.rs and list.rs
- Refactor machine addition functionality
- Refactor code for improved readability and maintainability
- Refactor and add traits to Host and Machine structs
- Refactor machine handling and add TOML support
- Refactor code for improved readability and maintainability

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Use Jammy Jellyfish in GitHub Actions
- Refactor command handling and improve environment integration
- Refactor devbox configuration for improved build process
- Refactor machine listing and table generation
- Update widget appearance in UI
- Add `regex` dependency with version `1.10.5` to `Cargo.toml`

### Build

- Refine build and script execution environment

### Refractor

- Refactor machine command and methods in Machines
- Update tabled crate and refactor handle function

## [0.1.6] - 2024-06-24

### <!-- 0 -->⛰️  Features

- Refactor machine management logic
- Handle serialization and deserialization of machines.toml
- Update dependencies and refactor machine handling
- Add `serde` dependency and refactor machine-related code
- Add 'inquire' dependency and 'list' subcommand
- Update machine commands to support interfaces
- Refactor machine-related code and add config related crates
- Refactor interactive mode interface and error handling
- Refactor interactive UI functionality with ratatui

### <!-- 2 -->🚜 Refactor

- Refactor code structure and remove unused imports and commented code

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Refactor code and optimize imports in machine commands

## [0.1.5] - 2024-06-22

### <!-- 0 -->⛰️  Features

- Update machine arguments and commands

## [0.1.4] - 2024-06-22

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Update TOOLCHAIN_VERSION in release workflow

## [0.1.3] - 2024-06-22

### <!-- 0 -->⛰️  Features

- Update command line interface options
- Refactor file structure and remove unused imports in arguments and commands
- Add commands for managing projects, workspaces, and templates

### <!-- 7 -->⚙️ Miscellaneous Tasks

- Update `rust-build/rust-build.action` action to `v1.4.5` in release workflow
- Update .gitignore to ignore devbox.lock file

## [0.1.1] - 2024-06-21

### <!-- 0 -->⛰️  Features

- Refactor command line argument handling and add subcommands

### <!-- 2 -->🚜 Refactor

- Remove commented out code and utilities

### <!-- 3 -->📚 Documentation

- Update wing description in README file
- Update README.md file and fix license badge

### Build

- Update build and run export aliases

<!-- BRESILLA -->
