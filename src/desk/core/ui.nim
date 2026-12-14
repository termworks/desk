## Terminal styling, tables, badges, headings, and exit helpers.

import std/[os, strutils, tables, terminal, times, unicode]

import ./config

const
  Accent* = "38;5;141"
  Ok* = "38;5;114"
  Warn* = "38;5;179"
  Bad* = "38;5;203"
  Info* = "38;5;117"
  Mute* = "38;5;244"
  Strong* = "1"

proc colorOn*(f: File = stdout): bool =
  if getEnv("FORCE_COLOR").len > 0:
    return true
  if getEnv("NO_COLOR").len > 0 or getEnv("TERM") == "dumb":
    return false
  isatty(f)

proc parseSgrFg*(spec, fallback: string): string =
  let token = spec.strip().toLowerAscii()
  if token.len == 0:
    return fallback
  if ';' in token:
    return token
  if token.startsWith("#") and token.len == 7:
    try:
      let r = parseHexInt(token[1 .. 2])
      let g = parseHexInt(token[3 .. 4])
      let b = parseHexInt(token[5 .. 6])
      return "38;2;" & $r & ";" & $g & ";" & $b
    except ValueError:
      return fallback
  let numStr = if token.startsWith("color"): token[5 .. ^1] else: token
  try:
    let n = parseInt(numStr)
    if n >= 0 and n <= 255:
      return "38;5;" & $n
  except ValueError:
    discard
  case token
  of "black": "38;5;0"
  of "red": "38;5;1"
  of "green": "38;5;2"
  of "yellow": "38;5;3"
  of "blue": "38;5;4"
  of "magenta", "purple": "38;5;5"
  of "cyan": "38;5;6"
  of "white": "38;5;7"
  of "bright_black", "gray", "grey": "38;5;8"
  of "bright_red": "38;5;9"
  of "bright_green": "38;5;10"
  of "bright_yellow": "38;5;11"
  of "bright_blue": "38;5;12"
  of "bright_magenta": "38;5;13"
  of "bright_cyan": "38;5;14"
  of "bright_white": "38;5;15"
  else: fallback

proc paletteCode(key, fallback: string): string =
  let colors = appConfig().uiColors
  if colors.hasKey(key):
    return parseSgrFg(colors[key], fallback)
  fallback

proc style*(text, code: string; f: File = stdout): string =
  if text.len == 0 or not colorOn(f): text
  else: "\e[" & code & "m" & text & "\e[0m"

proc accent*(t: string): string = style(t, paletteCode("accent", Accent))
proc good*(t: string): string = style(t, paletteCode("ok", Ok))
proc warning*(t: string): string = style(t, paletteCode("warn", Warn))
proc bad*(t: string): string = style(t, paletteCode("bad", Bad))
proc info*(t: string): string = style(t, paletteCode("info", Info))
proc mute*(t: string): string = style(t, paletteCode("mute", Mute))
proc strong*(t: string): string = style(t, Strong)

proc paint*(value, code: string): string =
  if colorOn(): "\e[" & code & "m" & value & "\e[0m" else: value

proc die*(message: string; code = 1) =
  stderr.writeLine(style("✗ ", Bad, stderr) & message)
  quit(code)

proc visibleLen*(s: string): int =
  var i = 0
  while i < s.len:
    if s[i] == '\e':
      while i < s.len and s[i] != 'm':
        inc i
      inc i
      continue
    let rune = runeLenAt(s, i)
    inc result
    i += rune

proc padRight*(s: string; width: int): string =
  s & repeat(' ', max(0, width - visibleLen(s)))

proc padLeft*(s: string; width: int): string =
  repeat(' ', max(0, width - visibleLen(s))) & s

proc clip*(s: string; width: int): string =
  if width <= 0:
    return ""
  if s.runeLen <= width:
    return s
  $s.toRunes()[0 ..< max(0, width - 1)] & "…"

proc screenWidth*(): int =
  try:
    result = terminalWidth()
  except CatchableError:
    result = 100
  if result <= 0:
    result = 100

proc stateMark*(state: string): string =
  case state
  of "todo": info("○")
  of "doing": warning("◐")
  of "done": good("●")
  of "open": warning("◆")
  of "closed": good("◇")
  else: mute("·")

proc badge*(text, kind: string): string =
  let code = case kind
    of "ok": paletteCode("ok", Ok)
    of "warn": paletteCode("warn", Warn)
    of "bad": paletteCode("bad", Bad)
    of "info": paletteCode("info", Info)
    of "accent": paletteCode("accent", Accent)
    else: paletteCode("mute", Mute)
  if colorOn(): style(" " & text & " ", code & ";7") else: "[" & text & "]"

proc heading*(title: string; sub = ""): string =
  accent("◆ ") & strong(title) & (if sub.len > 0: "  " & mute(sub) else: "")

proc rule*(width = 0): string =
  mute(repeat("─", if width > 0: width else: min(screenWidth(), 72)))

proc facts*(rows: openArray[(string, string)]): string =
  var width = 0
  for (k, v) in rows:
    if v.len > 0:
      width = max(width, k.len)
  var lines: seq[string]
  for (k, v) in rows:
    if v.len > 0:
      lines.add("  " & mute(k.alignLeft(width)) & "  " & v)
  lines.join("\n")

proc bar*(done, total: int; width = 14): string =
  let filled = if total == 0: 0 else: (done * width) div total
  good(repeat("━", filled)) & mute(repeat("━", width - filled))

proc success*(msg: string) =
  echo good("✓ ") & msg

proc notice*(msg: string) =
  echo info("› ") & msg

proc caution*(msg: string) =
  stderr.writeLine(style("! ", Warn, stderr) & msg)

proc table*(headers: seq[string]; rows: seq[seq[string]]): string =
  var widths = newSeq[int](headers.len)
  for i, header in headers:
    widths[i] = header.len
  for row in rows:
    for i, cell in row:
      if i < widths.len:
        widths[i] = max(widths[i], visibleLen(cell))

  proc renderRow(row: seq[string]; head = false): string =
    var cells: seq[string] = @[]
    for i in 0 ..< widths.len:
      let cell = if i < row.len: row[i] else: ""
      let shown = if head: mute(cell) elif i == 0: strong(cell) else: cell
      cells.add(if i == widths.high: shown else: padRight(shown, widths[i]))
    " " & cells.join("  ")

  proc renderRule(): string =
    var cells: seq[string] = @[]
    for width in widths:
      cells.add(repeat(if colorOn(): "─" else: "-", width))
    " " & mute(cells.join("  "))

  result.add(renderRow(headers, head = true))
  result.add("\n")
  result.add(renderRule())
  for row in rows:
    result.add("\n")
    result.add(renderRow(row))

proc ago*(stamp: string): string =
  if stamp.len == 0:
    return ""
  var moment: DateTime
  try:
    moment = parse(stamp.replace("Z", "+00:00"), "yyyy-MM-dd'T'HH:mm:sszzz", utc())
  except CatchableError:
    return stamp
  let seconds = (now().utc - moment).inSeconds
  for (size, unit) in [(86400'i64 * 365, "y"), (86400'i64 * 30, "mo"),
      (86400'i64, "d"), (3600'i64, "h"), (60'i64, "m")]:
    if seconds >= size:
      return $(seconds div size) & unit & " ago"
  "just now"

proc dueNote*(due, state: string): string =
  if due.len == 0 or state == "done":
    return ""
  var day: DateTime
  try:
    day = parse(due, "yyyy-MM-dd", utc())
  except CatchableError:
    return mute("due " & due)
  let today = parse(now().utc.format("yyyy-MM-dd"), "yyyy-MM-dd", utc())
  let days = (day - today).inDays
  if days < 0: bad("overdue " & $(-days) & "d")
  elif days == 0: warning("due today")
  elif days <= 3: warning("due in " & $days & "d")
  else: mute("due " & due)
