## Canonical repository URL parsing and ghq-style clone layout paths.

import std/[os, strutils]

import ../core/config

type
  RepoRef* = object
    url*: string
    host*: string
    owner*: string
    name*: string

proc stripSuffix(value, suffix: string): string =
  if value.endsWith(suffix): value[0 ..< value.len - suffix.len] else: value

proc parseRepoRef*(reference: string): RepoRef =
  var value = reference.strip()
  if value.len == 0:
    return
  let hasAt = '@' in value
  let hasColon = ':' in value
  let hasScheme = "://" in value

  if value.startsWith("git@") or (hasAt and hasColon and not hasScheme):
    let at = value.find('@')
    let colon = value.find(':')
    result.host = value[at + 1 ..< colon]
    let path = value[colon + 1 .. ^1].strip(chars = {'/'})
    let parts = path.split('/')
    result.owner = if parts.len > 1: parts[0 .. ^2].join("/") else: ""
    result.name = stripSuffix(parts[^1], ".git")
    result.url = value
    return

  if value.startsWith("file://") or value.startsWith("/") or
      value.startsWith("./") or value.startsWith("~"):
    result.url = value
    var path = value
    if path.startsWith("file://"):
      path = path[7 .. ^1]
    result.name = stripSuffix(path.strip(chars = {'/'}).lastPathPart, ".git")
    return

  if value.contains("://"):
    let withoutScheme = value.split("://", 1)[1]
    let parts = withoutScheme.strip(chars = {'/'}).split('/')
    if parts.len >= 2:
      result.host = parts[0]
      result.owner = parts[1 .. ^2].join("/")
      result.name = stripSuffix(parts[^1], ".git")
    result.url = value
    return

  let parts = value.strip(chars = {'/'}).split('/')
  if parts.len >= 2:
    result.host = "github.com"
    result.owner = parts[0 .. ^2].join("/")
    result.name = stripSuffix(parts[^1], ".git")
    result.url = "https://github.com/" & result.owner & "/" & result.name & ".git"

proc codeRoot*(): string =
  let configured = getEnv("DESK_CODE_ROOT").strip()
  if configured.len > 0:
    return expandTilde(configured)
  let fromLua = appConfig().codeRoot
  if fromLua.len > 0:
    return fromLua
  getHomeDir() / "code"

proc layoutPath*(root: string; repo: RepoRef): string =
  if repo.name.len == 0:
    return ""
  var path = root
  if repo.host.len > 0:
    path = path / repo.host
  if repo.owner.len > 0:
    path = path / repo.owner
  path / repo.name
