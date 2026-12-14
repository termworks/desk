## Tests for the Agents pillar: AGENT.md rendering (incl. Magi), skills, rules, and apply.

import std/[os, strutils, unittest]

import ../src/desk/agents/apply
import ../src/desk/agents/render
import ../src/desk/agents/rules
import ../src/desk/agents/skills
import ./test_support

suite "agents pillar":
  test "render AGENT.md for all 6 tools including Magi":
    let raw = """---
name: critic
description: Cold-eyes diff critic
model: opus
thinking: high
mode: plan
memory: none
agents: []
skills: [review-spec, drift]
tools:
  allow: [read, grep, glob, bash(git diff *)]
  deny: [edit, write, bash(rm *)]
default: ask
---

Review diffs ruthlessly.
"""
    let prof = parseAgentProfile(raw, "critic")
    check prof.name == "critic"
    check prof.mode == "plan"
    check prof.thinking == "high"
    check prof.stateless
    check prof.hasAgents and prof.agents.len == 0

    let targets = renderAllTargets(prof)
    check targets.len == 6

    let magi = toMagi(prof)
    check magi.relPath == ".config/magi/profiles/critic.md"
    check "mode: plan" in magi.content
    check "model: deep" in magi.content
    check "thinking: high" in magi.content
    check "memory: none" in magi.content
    check "skills_preload: [review-spec, drift]" in magi.content
    check "agents: []" in magi.content
    check "write:*" in magi.content

    let claude = toClaude(prof)
    check claude.relPath == ".claude/agents/critic.md"
    check "disallowedTools:" in claude.content

  test "seed agents & skills, link directly, and apply rules safely":
    let env = newTestEnv("agents-apply")
    defer: env.cleanup()

    putEnv("HOME", env.home)
    putEnv("DESK_SKILL_TARGETS", env.home / ".claude/skills:" & env.home / ".config/magi/skills")
    createDir(env.home / ".claude")
    createDir(env.home / ".config/magi")

    let aSeed = seedAgents(root = env.dataDir)
    let sSeed = seedSkills(root = env.dataDir)
    check aSeed.added >= 4
    check sSeed.added >= 3

    writeRule("global", "# Global Agent Rules\nBe concise.\n", env.dataDir)
    # Pre-existing hand-written file must never be clobbered.
    writeFile(env.home / ".claude/CLAUDE.md", "# User custom file\n")

    let rep = applyAll(root = env.dataDir)
    check rep.agentsWritten >= 4
    check rep.skillsLinked >= 6
    check fileExists(env.home / ".config/magi/profiles/critic.md")
    check fileExists(env.home / ".config/magi/AGENTS.md")
    check symlinkExists(env.home / ".config/magi/skills/spec")
    check readFile(env.home / ".claude/CLAUDE.md") == "# User custom file\n"
    check rep.rulesLeft.len == 1
