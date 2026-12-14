## Lua VM lifecycle and stack-safe table readers.

import std/strutils

import ./api

type
  LuaVm* = object
    L*: LuaState

  LuaError* = object of CatchableError

proc newLuaVm*(): LuaVm =
  result.L = luaL_newstate()
  if result.L == nil:
    raise newException(LuaError, "could not create a Lua state")
  luaL_openlibs(result.L)

proc close*(vm: var LuaVm) =
  if vm.L != nil:
    lua_close(vm.L)
    vm.L = nil

proc popError*(L: LuaState): string =
  var length: csize_t
  let text = lua_tolstring(L, -1, addr length)
  result = if text == nil: "unknown Lua error" else: $text
  lua_pop(L, 1)

proc run*(vm: LuaVm; source, chunkName: string) =
  if luaL_loadbufferx(vm.L, source.cstring, source.len.csize_t,
      chunkName.cstring, nil) != LuaOk:
    raise newException(LuaError, popError(vm.L))
  if lua_pcall(vm.L, 0, 0, 0) != LuaOk:
    raise newException(LuaError, popError(vm.L))

proc runText*(vm: LuaVm; source, chunkName: string) =
  if luaL_loadbufferx(vm.L, source.cstring, source.len.csize_t,
      chunkName.cstring, "t".cstring) != LuaOk:
    raise newException(LuaError, popError(vm.L))
  if lua_pcall(vm.L, 0, 0, 0) != LuaOk:
    raise newException(LuaError, popError(vm.L))

proc toStr*(L: LuaState; idx: cint): string =
  if lua_type(L, idx) notin [LuaTString, LuaTNumber]:
    return ""
  var length: csize_t
  let text = lua_tolstring(L, idx, addr length)
  if text == nil: "" else: newString(0) & $text

proc addPackagePath*(L: LuaState; dir: string) =
  if dir.len == 0:
    return
  discard lua_getglobal(L, "package")
  if lua_type(L, -1) != LuaTTable:
    lua_pop(L, 1)
    return
  discard lua_getfield(L, -1, "path")
  let existing = toStr(L, -1)
  lua_pop(L, 1)
  let addition = dir & "/?.lua;" & dir & "/?/init.lua"
  let combined = if existing.len > 0: addition & ";" & existing else: addition
  discard lua_pushlstring(L, combined.cstring, combined.len.csize_t)
  lua_setfield(L, -2, "path")
  lua_pop(L, 1)

proc fieldStr*(L: LuaState; tbl: cint; key, fallback: string): string =
  let at = lua_absindex(L, tbl)
  discard lua_getfield(L, at, key.cstring)
  result = if lua_type(L, -1) == LuaTNil: fallback else: toStr(L, -1)
  lua_pop(L, 1)

proc fieldBool*(L: LuaState; tbl: cint; key: string; fallback: bool): bool =
  let at = lua_absindex(L, tbl)
  discard lua_getfield(L, at, key.cstring)
  result = if lua_type(L, -1) == LuaTNil: fallback else: lua_toboolean(L, -1) != 0
  lua_pop(L, 1)

proc fieldInt*(L: LuaState; tbl: cint; key: string; fallback: int): int =
  let at = lua_absindex(L, tbl)
  discard lua_getfield(L, at, key.cstring)
  if lua_type(L, -1) == LuaTNumber:
    var isNum: cint = 0
    let v = lua_tointegerx(L, -1, addr isNum)
    result = if isNum != 0: v.int else: fallback
  else:
    result = fallback
  lua_pop(L, 1)

proc fieldStrSeq*(L: LuaState; tbl: cint; key: string): seq[string] =
  let at = lua_absindex(L, tbl)
  discard lua_getfield(L, at, key.cstring)
  case lua_type(L, -1)
  of LuaTString:
    result = @[toStr(L, -1)]
  of LuaTTable:
    let n = lua_rawlen(L, -1).int
    for i in 1 .. n:
      discard lua_rawgeti(L, -1, i.LuaInteger)
      let item = toStr(L, -1).strip()
      if item.len > 0:
        result.add(item)
      lua_pop(L, 1)
  else:
    discard
  lua_pop(L, 1)

proc keysOf*(L: LuaState; tbl: cint): seq[string] =
  let at = lua_absindex(L, tbl)
  if lua_type(L, at) != LuaTTable:
    return
  lua_pushnil(L)
  while lua_next(L, at) != 0:
    if lua_type(L, -2) == LuaTString:
      result.add(toStr(L, -2))
    lua_pop(L, 1)

proc hasField*(L: LuaState; tbl: cint; key: string): bool =
  let at = lua_absindex(L, tbl)
  discard lua_getfield(L, at, key.cstring)
  result = lua_type(L, -1) != LuaTNil
  lua_pop(L, 1)

proc pushStrTable*(L: LuaState; pairs: openArray[(string, string)]) =
  lua_createtable(L, 0, pairs.len.cint)
  for pair in pairs:
    discard lua_pushlstring(L, pair[1].cstring, pair[1].len.csize_t)
    lua_setfield(L, -2, pair[0].cstring)

proc callWithContext*(L: LuaState; fnIdx: cint; ctx: openArray[(string, string)];
                      results: cint): tuple[ok: bool; err: string] =
  lua_pushvalue(L, fnIdx)
  pushStrTable(L, ctx)
  if lua_pcall(L, 1, results, 0) != LuaOk:
    return (false, popError(L))
  (true, "")
