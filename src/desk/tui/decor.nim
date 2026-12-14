## Length-prefixed JSON stdio client for external TUI chrome (pixy serve --stdio).

import std/[json, monotimes, osproc, posix, strutils, tables, times]

import boba
import boba/ansi/wrap

import ../core/config

const
  MaxFrameBytes = 512 * 1024
  ReadTimeoutMs = 80

type
  DecorContext* = object
    tab*: string
    title*: string
    server*: string
    serverError*: string
    filter*: string
    message*: string
    selectedName*: string
    selectedMeta*: string
    selectedDesc*: string
    dialogKind*: string
    dialogTitle*: string
    keys*: string
    rowCount*: int
    cursor*: int

  DecorRun* = object
    text*: string
    style*: Style

  CachedDecor = object
    fingerprint: string
    width: int
    bucket: int64
    ok: bool
    rendered: string

  DecorClient* = ref object
    config*: DecorConfig
    process: Process
    stdinFd: cint
    stdoutFd: cint
    running: bool
    failed: bool
    cache: Table[string, CachedDecor]

proc parseColorToken*(token: string): tuple[ok: bool; color: Color] =
  let s = token.strip().toLowerAscii()
  if s.len == 0 or s == "default" or s == "none":
    return (true, NoColor)
  if s.startsWith("#") and s.len == 7:
    try:
      let r = uint8(parseHexInt(s[1 .. 2]))
      let g = uint8(parseHexInt(s[3 .. 4]))
      let b = uint8(parseHexInt(s[5 .. 6]))
      return (true, trueColor(r, g, b))
    except ValueError:
      return (false, NoColor)
  let numStr = if s.startsWith("color"): s[5 .. ^1] else: s
  try:
    let n = parseInt(numStr)
    if n >= 0 and n <= 255:
      return (true, extendedColor(uint8(n)))
  except ValueError:
    discard
  case s
  of "black": (true, extendedColor(0))
  of "red": (true, extendedColor(1))
  of "green": (true, extendedColor(2))
  of "yellow": (true, extendedColor(3))
  of "blue": (true, extendedColor(4))
  of "magenta", "purple": (true, extendedColor(5))
  of "cyan": (true, extendedColor(6))
  of "white": (true, extendedColor(7))
  of "bright_black", "gray", "grey": (true, extendedColor(8))
  of "bright_red": (true, extendedColor(9))
  of "bright_green": (true, extendedColor(10))
  of "bright_yellow": (true, extendedColor(11))
  of "bright_blue": (true, extendedColor(12))
  of "bright_magenta": (true, extendedColor(13))
  of "bright_cyan": (true, extendedColor(14))
  of "bright_white": (true, extendedColor(15))
  else: (false, NoColor)

proc parseRunStyle*(spec: string; base = newStyle()): Style =
  result = base
  for tok in spec.splitWhitespace():
    case tok
    of "bold": result = result.bold()
    of "dim", "faint": result = result.faint()
    of "italic": result = result.italic()
    of "underline": result = result.underlined()
    of "reverse", "invert": result = result.reverse()
    of "reset", "none": result = base
    else:
      if tok.startsWith("fg:"):
        let parsed = parseColorToken(tok[3 .. ^1])
        if parsed.ok: result = result.foreground(parsed.color)
      elif tok.startsWith("bg:"):
        let parsed = parseColorToken(tok[3 .. ^1])
        if parsed.ok: result = result.background(parsed.color)
      else:
        let parsed = parseColorToken(tok)
        if parsed.ok: result = result.foreground(parsed.color)

proc newDecorClient*(cfg: DecorConfig): DecorClient =
  DecorClient(
    config: cfg,
    stdinFd: -1,
    stdoutFd: -1,
    running: false,
    failed: false,
    cache: initTable[string, CachedDecor](),
  )

proc decorEnabled*(client: DecorClient): bool =
  client != nil and client.config.exec.len > 0 and not client.failed

proc closeDecor*(client: DecorClient) =
  if client == nil:
    return
  if client.running and client.process != nil:
    try:
      client.process.terminate()
    except CatchableError:
      discard
    try:
      discard client.process.waitForExit()
    except CatchableError:
      discard
    try:
      client.process.close()
    except CatchableError:
      discard
    client.process = nil
    client.stdinFd = -1
    client.stdoutFd = -1
    client.running = false

proc ensureStarted(client: DecorClient): bool =
  if client.running:
    return true
  if client.failed or client.config.exec.len == 0:
    return false
  try:
    let cmd = "exec 2>/dev/null; " & client.config.exec
    client.process = startProcess("sh", args = ["-c", cmd],
        options = {poUsePath})
    client.stdinFd = cint(client.process.inputHandle())
    client.stdoutFd = cint(client.process.outputHandle())
    client.running = true
    true
  except CatchableError:
    client.failed = true
    false

proc writeAllFd(fd: cint; data: openArray[uint8]): bool =
  var sent = 0
  while sent < data.len:
    let n = posix.write(fd, unsafeAddr data[sent], data.len - sent)
    if n <= 0:
      return false
    sent += n
  true

proc readExactTimeout(fd: cint; buf: var openArray[uint8];
    timeoutMs: int): bool =
  var got = 0
  let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
  while got < buf.len:
    let remaining = (deadline - getMonoTime()).inMilliseconds
    if remaining <= 0:
      return false
    var pfd = TPollfd(fd: fd, events: POLLIN)
    let rc = posix.poll(addr pfd, 1, cint(max(remaining, 1)))
    if rc <= 0:
      return false
    let n = posix.read(fd, addr buf[got], buf.len - got)
    if n <= 0:
      return false
    got += n
  true

proc buildRequestJson*(zone: string; width: int; ctx: DecorContext;
    nowMs: int64): string =
  let payload = %*{
    "select": [zone],
    "mode": "run",
    "width": max(width, 1),
    "height": 1,
    "now_ms": nowMs,
    "context": {
      "values": {
        "tab": ctx.tab,
        "title": ctx.title,
        "server": ctx.server,
        "server_error": ctx.serverError,
        "filter": ctx.filter,
        "message": ctx.message,
        "selected_name": ctx.selectedName,
        "selected_meta": ctx.selectedMeta,
        "selected_desc": ctx.selectedDesc,
        "dialog_kind": ctx.dialogKind,
        "dialog_title": ctx.dialogTitle,
        "keys": ctx.keys,
        "row_count": ctx.rowCount,
        "cursor": ctx.cursor,
    }
  }
  }
  $payload

proc parseResponseRuns*(body: string; base = newStyle()): tuple[ok: bool;
    runs: seq[DecorRun]] =
  try:
    let root = parseJson(body)
    if root.kind != JObject or not root{"ok"}.getBool(false):
      return (false, @[])
    let outObj = root{"output"}
    if outObj == nil or outObj.kind != JObject:
      return (false, @[])
    let arr = outObj{"runs"}
    if arr == nil or arr.kind != JArray:
      return (false, @[])
    var runs: seq[DecorRun]
    for item in arr:
      if item.kind != JObject:
        continue
      let text = item{"text"}.getStr()
      let styleStr = item{"style"}.getStr()
      runs.add(DecorRun(text: text, style: parseRunStyle(styleStr, base)))
    (true, runs)
  except CatchableError:
    (false, @[])

proc renderRuns*(runs: seq[DecorRun]; width: int): string =
  var raw = ""
  for run in runs:
    if run.text.len > 0:
      raw.add(run.style.render(run.text))
  if width > 0:
    wrap.truncate(raw, width, "…")
  else:
    raw

proc renderZone*(client: DecorClient; zone: string; width: int;
    ctx: DecorContext; base = newStyle()): tuple[ok: bool; text: string] =
  if not decorEnabled(client) or zone.len == 0 or width <= 0:
    return (false, "")
  let nowMs = getTime().toUnix() * 1000
  let bucket = if client.config.refreshMs > 0: nowMs div int64(
      client.config.refreshMs) else: 0'i64
  let fp = [
    zone, $width, ctx.tab, ctx.title, ctx.server, ctx.serverError,
    ctx.filter, ctx.message, ctx.selectedName, ctx.selectedMeta,
    ctx.dialogKind, ctx.dialogTitle, $ctx.rowCount, $ctx.cursor
  ].join("|")

  if client.cache.hasKey(zone):
    let entry = client.cache[zone]
    if entry.width == width and entry.bucket == bucket and
        entry.fingerprint == fp:
      return (entry.ok, entry.rendered)

  if not ensureStarted(client):
    return (false, "")

  let reqJson = buildRequestJson(zone, width, ctx, nowMs)
  if reqJson.len == 0 or reqJson.len > MaxFrameBytes:
    return (false, "")

  let n = uint32(reqJson.len)
  let hdr = [
    uint8((n shr 24) and 0xff'u32),
    uint8((n shr 16) and 0xff'u32),
    uint8((n shr 8) and 0xff'u32),
    uint8(n and 0xff'u32),
  ]
  var reqBytes = newSeq[uint8](reqJson.len)
  for i, ch in reqJson:
    reqBytes[i] = uint8(ch)

  if not writeAllFd(client.stdinFd, hdr) or not writeAllFd(client.stdinFd,
      reqBytes):
    closeDecor(client)
    client.failed = true
    return (false, "")

  var respHdr: array[4, uint8]
  if not readExactTimeout(client.stdoutFd, respHdr, ReadTimeoutMs):
    closeDecor(client)
    client.failed = true
    return (false, "")

  let respLen = (uint32(respHdr[0]) shl 24) or (uint32(respHdr[1]) shl 16) or
      (uint32(respHdr[2]) shl 8) or uint32(respHdr[3])
  if respLen == 0 or int(respLen) > MaxFrameBytes:
    closeDecor(client)
    client.failed = true
    return (false, "")

  var bodyBytes = newSeq[uint8](int(respLen))
  if not readExactTimeout(client.stdoutFd, bodyBytes, ReadTimeoutMs):
    closeDecor(client)
    client.failed = true
    return (false, "")

  var body = newString(bodyBytes.len)
  for i, b in bodyBytes:
    body[i] = char(b)

  let parsed = parseResponseRuns(body, base)
  let rendered = if parsed.ok and parsed.runs.len > 0: renderRuns(parsed.runs,
      width) else: ""
  let ok = parsed.ok and rendered.len > 0
  client.cache[zone] = CachedDecor(
    fingerprint: fp,
    width: width,
    bucket: bucket,
    ok: ok,
    rendered: rendered,
  )
  (ok, rendered)
