## Dimmed backdrop and ANSI-aware centered modal overlays (geto-inspired).

import std/[strutils, unicode]

import boba
import boba/ansi/c0
import boba/ansi/width
import boba/ansi/wrap
import boba/bubbles/textinput

import ./model

proc clipText*(s: string; maxWidth: int; tail = "…"): string =
  if maxWidth <= 0: return ""
  if stringWidth(s) <= maxWidth: return s
  truncate(s, maxWidth, tail)

proc stripAnsi*(s: string): string =
  var i = 0
  let n = s.len
  result = newStringOfCap(n)
  while i < n:
    if s[i] == ESC and i + 1 < n:
      let nxt = s[i + 1]
      case nxt
      of '[':
        i += 2
        while i < n and (s[i] < '\x40' or s[i] > '\x7e'): inc i
        if i < n: inc i
        continue
      of ']':
        i += 2
        while i < n:
          if s[i] == BEL: (inc i; break)
          if s[i] == ESC and i + 1 < n and s[i + 1] == '\\': (i += 2; break)
          inc i
        continue
      else:
        i += 2
        continue
    result.add(s[i])
    inc i

proc truncateLeftAnsi*(s: string; dropCols: int): string =
  ## Drop the first `dropCols` visible columns while preserving trailing text.
  if dropCols <= 0:
    return s
  var w = 0
  var i = 0
  let n = s.len
  while i < n and w < dropCols:
    if s[i] == ESC and i + 1 < n:
      let nxt = s[i + 1]
      if nxt == '[':
        i += 2
        while i < n and (s[i] < '\x40' or s[i] > '\x7e'): inc i
        if i < n: inc i
        continue
      elif nxt == ']':
        i += 2
        while i < n:
          if s[i] == BEL: (inc i; break)
          if s[i] == ESC and i + 1 < n and s[i + 1] == '\\': (i += 2; break)
          inc i
        continue
      else:
        i += 2
        continue
    var r: Rune
    fastRuneAt(s, i, r, true)
    w += max(runeWidth(r), 0)
  if i >= n: "" else: s[i .. ^1]

proc dimBackdrop*(text: string; pal: TuiPalette): string =
  let plain = stripAnsi(text)
  var outLines: seq[string]
  let st = newStyle().foreground(pal.helpDesc)
  for ln in plain.split('\n'):
    outLines.add(st.render(ln))
  outLines.join("\n")

proc overlayCentered*(bg, fg: string): string =
  ## Center `fg` on top of `bg`, preserving ANSI columns on both sides.
  var bgLines = bg.split('\n')
  let fgLines = fg.split('\n')

  var bgW = 0
  for ln in bgLines:
    bgW = max(bgW, stringWidth(ln))
  var fgW = 0
  for ln in fgLines:
    fgW = max(fgW, stringWidth(ln))

  let startRow = max(0, (bgLines.len - fgLines.len) div 2)
  let startCol = max(0, (bgW - fgW) div 2)

  while bgLines.len < startRow + fgLines.len:
    bgLines.add("")

  for idx, front in fgLines:
    let row = startRow + idx
    let back = bgLines[row]
    let frontW = stringWidth(front)
    let left = truncate(back, startCol)
    let leftW = stringWidth(left)
    let pad = if leftW < startCol: spaces(startCol - leftW) else: ""
    let right = truncateLeftAnsi(back, startCol + frontW)
    bgLines[row] = left & pad & "\x1b[0m" & front & "\x1b[0m" & right

  bgLines.join("\n")

proc coloredRoundedBorder*(fg: Color): Border =
  let st = newStyle().foreground(fg)
  Border(
    top: st.render("─"), bottom: st.render("─"),
    left: st.render("│"), right: st.render("│"),
    topLeft: st.render("╭"), topRight: st.render("╮"),
    bottomLeft: st.render("╰"), bottomRight: st.render("╯"),
  )

proc renderScrollingInput*(input: TextInput; boxW: int; focused: bool;
    pal: TuiPalette): string =
  let w = max(8, boxW)
  let rawText = input.value()
  let runes = toRunes(rawText)
  if runes.len == 0 and input.placeholder.len > 0 and not focused:
    return newStyle().foreground(pal.statusEmpty).width(w).render(
        clipText(input.placeholder, w))
  let cur = clamp(input.cursor, 0, runes.len)
  # Compute visible rune window keeping the caret inside [0, w-1].
  var startIdx = 0
  if cur >= w - 1:
    startIdx = cur - (w - 2)
  var body = ""
  var usedW = 0
  let fg = if focused: pal.text else: pal.muted
  let fgSt = newStyle().foreground(fg)
  let caretSt = newStyle().background(pal.primary).foreground(extendedColor(16)).bold
  for i in startIdx .. runes.len:
    if usedW >= w: break
    if i == cur and focused:
      let ch = if i < runes.len: $runes[i] else: " "
      let cw = if i < runes.len: max(1, runeWidth(runes[i])) else: 1
      if usedW + cw > w: break
      body.add(caretSt.render(ch))
      usedW += cw
    elif i < runes.len:
      let cw = max(1, runeWidth(runes[i]))
      if usedW + cw > w: break
      body.add(fgSt.render($runes[i]))
      usedW += cw
  if usedW < w:
    body.add(spaces(w - usedW))
  body

proc dialogBox*(title, body, footer: string; pal: TuiPalette;
    innerW = 58): string =
  let w = max(32, innerW)
  let chip = newStyle().background(pal.primary).foreground(extendedColor(16))
    .bold.padding(0, 1).render(clipText(title, max(12, w - 2)))
  var parts = @[chip, "", body]
  if footer.len > 0:
    parts.add("")
    parts.add(newStyle().foreground(pal.muted).render(clipText(footer, w)))
  newStyle().width(w).padding(1, 2).withBorder(coloredRoundedBorder(
      pal.primary)).render(parts.join("\n"))

proc pillButton*(label: string; focused: bool; pal: TuiPalette;
    danger = false): string =
  if focused:
    let bg = if danger: pal.bad else: pal.primary
    newStyle().background(bg).foreground(extendedColor(16)).bold.padding(0,
        3).render(label)
  else:
    newStyle().background(pal.rowBgAlt).foreground(pal.muted).padding(0,
        3).render(label)

proc renderFormField*(label: string; input: TextInput; focused: bool;
    width: int; pal: TuiPalette): string =
  let lbl =
    if focused:
      newStyle().foreground(pal.primary).bold.render("▸ " & label)
    else:
      newStyle().foreground(pal.muted).render("  " & label)
  let boxW = max(24, width - 4)
  let rendered = renderScrollingInput(input, boxW, focused, pal)
  let bColor = if focused: pal.primary else: pal.muted
  let box = newStyle().padding(0, 1).withBorder(coloredRoundedBorder(
      bColor)).render(rendered)
  lbl & "\n" & box
