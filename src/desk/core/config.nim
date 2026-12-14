## Process-wide Lua configuration loader, hooks, and TUI customization.

import std/[os, strutils, tables]

import ./lua/api
import ./lua/hostapi
import ./lua/prelude
import ./lua/vm
import ./paths

type
  DecorConfig* = object
    exec*: string
    header*: string
    footer*: string
    dialog*: string
    empty*: string
    refreshMs*: int

  TuiKeyActionKind* = enum
    tkNone
    tkDisabled
    tkCommand
    tkOverlay
    tkMessage
    tkReload
    tkPillar
    tkQuit

  TuiKeyAction* = object
    kind*: TuiKeyActionKind
    command*: string
    quiet*: bool
    title*: string
    content*: string
    message*: string
    pillar*: string

  AppConfig* = object
    loaded*: bool
    configPath*: string
    codeRoot*: string
    editor*: string
    namespace*: string
    defaultFlavour*: string
    skillTargets*: seq[string]
    agentTools*: seq[string]
    uiColors*: Table[string, string]
    tuiStartPillar*: string
    tuiColors*: Table[string, string]
    tuiIcons*: Table[string, string]
    decor*: DecorConfig

var
  optNoConfig = false
  vmReady = false
  vmGen = 0
  sharedVm: LuaVm
  cachedConfig: AppConfig

proc setNoConfig*(disabled: bool) =
  optNoConfig = disabled

proc configDisabled*(): bool =
  optNoConfig or getEnv("DESK_NO_CONFIG").len > 0

proc readStringMap(L: LuaState; tbl: cint): Table[string, string] =
  result = initTable[string, string]()
  let at = lua_absindex(L, tbl)
  if lua_type(L, at) != LuaTTable:
    return
  for k in keysOf(L, at):
    discard lua_getfield(L, at, k.cstring)
    let v = toStr(L, -1).strip()
    if v.len > 0:
      result[k] = v
    lua_pop(L, 1)

proc readDecorTable(L: LuaState; tbl: cint; dst: var DecorConfig) =
  let at = lua_absindex(L, tbl)
  if lua_type(L, at) != LuaTTable:
    return
  let execVal = fieldStr(L, at, "exec", "")
  let headerVal = fieldStr(L, at, "header", "")
  let footerVal = fieldStr(L, at, "footer", "")
  let dialogVal = fieldStr(L, at, "dialog", "")
  let emptyVal = fieldStr(L, at, "empty", "")
  let refreshVal = fieldInt(L, at, "refresh_ms", -1)
  if execVal.len > 0: dst.exec = execVal
  if headerVal.len > 0: dst.header = headerVal
  if footerVal.len > 0: dst.footer = footerVal
  if dialogVal.len > 0: dst.dialog = dialogVal
  if emptyVal.len > 0: dst.empty = emptyVal
  if refreshVal >= 0: dst.refreshMs = refreshVal

proc readAppConfig(L: LuaState; cfg: var AppConfig) =
  discard lua_getglobal(L, "desk")
  if lua_type(L, -1) != LuaTTable:
    lua_pop(L, 1)
    return
  let deskIdx = lua_gettop(L)

  let rawCodeRoot = fieldStr(L, deskIdx, "code_root", "")
  if rawCodeRoot.len > 0:
    cfg.codeRoot = expandTilde(rawCodeRoot)
  cfg.editor = fieldStr(L, deskIdx, "editor", "")
  cfg.namespace = fieldStr(L, deskIdx, "namespace", "")
  cfg.defaultFlavour = fieldStr(L, deskIdx, "default_flavour", "")

  discard lua_getfield(L, deskIdx, "skills")
  if lua_type(L, -1) == LuaTTable:
    for item in fieldStrSeq(L, -1, "targets"):
      cfg.skillTargets.add(expandTilde(item))
  lua_pop(L, 1)

  discard lua_getfield(L, deskIdx, "agents")
  if lua_type(L, -1) == LuaTTable:
    cfg.agentTools = fieldStrSeq(L, -1, "tools")
  lua_pop(L, 1)

  discard lua_getfield(L, deskIdx, "ui")
  if lua_type(L, -1) == LuaTTable:
    discard lua_getfield(L, -1, "colors")
    cfg.uiColors = readStringMap(L, -1)
    lua_pop(L, 1)
  lua_pop(L, 1)

  discard lua_getfield(L, deskIdx, "tui")
  if lua_type(L, -1) == LuaTTable:
    let tuiIdx = lua_gettop(L)
    cfg.tuiStartPillar = fieldStr(L, tuiIdx, "start_pillar",
        fieldStr(L, tuiIdx, "start_tab", ""))
    discard lua_getfield(L, tuiIdx, "colors")
    cfg.tuiColors = readStringMap(L, -1)
    lua_pop(L, 1)
    discard lua_getfield(L, tuiIdx, "icons")
    cfg.tuiIcons = readStringMap(L, -1)
    lua_pop(L, 1)
    discard lua_getfield(L, tuiIdx, "decor")
    readDecorTable(L, -1, cfg.decor)
    lua_pop(L, 1)
  lua_pop(L, 1)

  discard lua_getfield(L, deskIdx, "decor")
  readDecorTable(L, -1, cfg.decor)
  lua_pop(L, 1)

  lua_pop(L, 1)

proc initSharedVm() =
  if vmReady:
    return
  sharedVm = newLuaVm()
  sharedVm.run(DeskPrelude, "=[desk prelude]")
  registerHostApi(sharedVm.L)

  cachedConfig = AppConfig(
    loaded: true,
    uiColors: initTable[string, string](),
    tuiColors: initTable[string, string](),
    tuiIcons: initTable[string, string](),
  )

  if not configDisabled():
    let luaDir = configDir() / "lua"
    if dirExists(luaDir):
      addPackagePath(sharedVm.L, luaDir)
    let cfgFile = configFile()
    if fileExists(cfgFile):
      cachedConfig.configPath = cfgFile
      try:
        sharedVm.runText(readFile(cfgFile), "@" & cfgFile)
      except LuaError as err:
        stderr.writeLine("desk config: " & err.msg)
        quit(1)

  readAppConfig(sharedVm.L, cachedConfig)
  inc vmGen
  vmReady = true

proc configGeneration*(): int =
  vmGen

proc reloadAppConfig*() =
  {.cast(gcsafe).}:
    if vmReady:
      sharedVm.close()
      vmReady = false
    initSharedVm()

proc appConfig*(): AppConfig =
  {.cast(gcsafe).}:
    initSharedVm()
    cachedConfig

proc appConfigVm*(): LuaVm =
  {.cast(gcsafe).}:
    initSharedVm()
    sharedVm

proc runOnList(listField, label: string; ctx: openArray[(string, string)]) =
  let vm = appConfigVm()
  let L = vm.L
  discard lua_getglobal(L, "desk")
  if lua_type(L, -1) != LuaTTable:
    lua_pop(L, 1)
    return
  discard lua_getfield(L, -1, "on")
  if lua_type(L, -1) != LuaTTable:
    lua_pop(L, 2)
    return
  discard lua_getfield(L, -1, listField.cstring)
  if lua_type(L, -1) != LuaTTable:
    lua_pop(L, 3)
    return
  let tbl = lua_gettop(L)
  for i in 1 .. lua_rawlen(L, tbl).int:
    discard lua_rawgeti(L, tbl, i.LuaInteger)
    if lua_type(L, -1) == LuaTFunction:
      let call = callWithContext(L, lua_gettop(L), ctx, 0)
      if not call.ok:
        stderr.writeLine("desk: " & label & " handler " & $i & ": " & call.err)
    lua_pop(L, 1)
  lua_pop(L, 3)

proc runProjectAddHooks*(ctx: openArray[(string, string)]) =
  runOnList("_project_add", "on.project_add", ctx)

proc runTaskHooks*(ctx: openArray[(string, string)]) =
  runOnList("_task", "on.task", ctx)

proc parseKeyResult(L: LuaState; idx: cint): TuiKeyAction =
  let at = lua_absindex(L, idx)
  case lua_type(L, at)
  of LuaTString:
    let cmd = toStr(L, at).strip()
    if cmd.len > 0:
      return TuiKeyAction(kind: tkCommand, command: cmd)
  of LuaTTable:
    if fieldBool(L, at, "quit", false):
      return TuiKeyAction(kind: tkQuit)
    if fieldBool(L, at, "reload", false):
      return TuiKeyAction(kind: tkReload)
    let pillar = fieldStr(L, at, "pillar", fieldStr(L, at, "tab", ""))
    if pillar.len > 0:
      return TuiKeyAction(kind: tkPillar, pillar: pillar)
    let cmd = fieldStr(L, at, "cmd", fieldStr(L, at, "command", ""))
    if cmd.len > 0:
      return TuiKeyAction(kind: tkCommand, command: cmd,
          quiet: fieldBool(L, at, "quiet", false))
    discard lua_getfield(L, at, "overlay")
    if lua_type(L, -1) == LuaTTable:
      let ovTitle = fieldStr(L, -1, "title", "Info")
      let ovContent = fieldStr(L, -1, "content", "")
      lua_pop(L, 1)
      return TuiKeyAction(kind: tkOverlay, title: ovTitle, content: ovContent)
    lua_pop(L, 1)
    let msg = fieldStr(L, at, "message", "")
    if msg.len > 0:
      return TuiKeyAction(kind: tkMessage, message: msg)
  else:
    discard
  TuiKeyAction(kind: tkNone)

proc dispatchTuiKey*(pillarName, keyName: string;
    ctx: openArray[(string, string)]): TuiKeyAction =
  let vm = appConfigVm()
  let L = vm.L
  let base = lua_gettop(L)
  defer: lua_settop(L, base)

  discard lua_getglobal(L, "desk")
  if lua_type(L, -1) != LuaTTable:
    return
  discard lua_getfield(L, -1, "tui")
  if lua_type(L, -1) != LuaTTable:
    return
  discard lua_getfield(L, -1, "keys")
  if lua_type(L, -1) != LuaTTable:
    return
  let keysIdx = lua_gettop(L)

  var found = false
  let pKey = pillarName.toLowerAscii()
  if pKey.len > 0:
    discard lua_getfield(L, keysIdx, pKey.cstring)
    if lua_type(L, -1) == LuaTTable:
      discard lua_getfield(L, -1, keyName.cstring)
      if lua_type(L, -1) != LuaTNil:
        found = true
      else:
        lua_pop(L, 2)
    else:
      lua_pop(L, 1)

  if not found:
    discard lua_getfield(L, keysIdx, keyName.cstring)
    if lua_type(L, -1) != LuaTNil:
      found = true

  if not found:
    return

  case lua_type(L, -1)
  of LuaTBoolean:
    if lua_toboolean(L, -1) == 0:
      return TuiKeyAction(kind: tkDisabled)
  of LuaTString:
    let cmd = toStr(L, -1).strip()
    if cmd.len > 0:
      return TuiKeyAction(kind: tkCommand, command: cmd)
  of LuaTFunction:
    let call = callWithContext(L, lua_gettop(L), ctx, 1)
    if not call.ok:
      return TuiKeyAction(kind: tkMessage, message: "failed: key " & keyName &
          ": " & call.err)
    result = parseKeyResult(L, -1)
    if result.kind == tkNone:
      result = TuiKeyAction(kind: tkMessage, message: "")
  else:
    discard
