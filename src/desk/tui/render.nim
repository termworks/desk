## 3-pane master-detail renderer (pillar bar, scope rail, filterable list, live detail preview).

import std/strutils

import boba
import boba/ansi/wrap

import ./model
import ./state

proc pillBar(m: DeskApp; width: int): string =
  let p = tuiPalette()
  var parts = @[newStyle().foreground(p.primary).bold.render("◆ desk")]
  for i, pk in [pkProjects, pkTemplates, pkAgents]:
    let label = " [" & $(i + 1) & "] " & $pk & " "
    if pk == m.pillar:
      parts.add(newStyle().background(p.primary).foreground(extendedColor(
          16)).bold.render(label))
    else:
      parts.add(newStyle().foreground(p.muted).render(label))
  let bar = parts.join(" ")
  newStyle().width(width).render(truncate(bar, width, "…"))

proc badgeColor(kind: string; p: TuiPalette): Color =
  case kind
  of "ok": p.ok
  of "warn": p.warn
  of "bad": p.bad
  of "info": p.tag
  of "accent": p.primary
  else: p.muted

proc renderRail(m: DeskApp; width, height: int): seq[string] =
  let p = tuiPalette()
  let pillar = m.data.pillars[m.pillar]
  let cur = m.scopeIdx[m.pillar]
  let headColor = if m.focus == pfRail: p.primary else: p.muted
  result.add(newStyle().foreground(headColor).bold.width(width).render(
      truncate($m.pillar, width, "…")))
  result.add(newStyle().foreground(p.muted).width(width).render(repeat("─", width)))
  for i, sc in pillar.scopes:
    let active = i == cur
    let prefix = if active: "▸ " else: "  "
    let label = prefix & sc.name & " (" & $sc.items.len & ")"
    var st = newStyle().width(width)
    if active:
      st = st.background(p.rowBgSelected).foreground(p.primary).bold
    else:
      st = st.foreground(p.text)
    result.add(st.render(truncate(label, width, "…")))
  while result.len < height:
    result.add(repeat(" ", width))

proc renderList(m: DeskApp; width, height: int): seq[string] =
  let p = tuiPalette()
  let sc = currentScope(m)
  let items = filteredItems(m)
  let headColor = if m.focus == pfList: p.primary else: p.muted
  let title = sc.name & " (" & $items.len & ")" &
      (if m.filter.len > 0: "  /" & m.filter else: "")
  result.add(newStyle().foreground(headColor).bold.width(width).render(
      truncate(title, width, "…")))
  result.add(newStyle().foreground(p.muted).width(width).render(repeat("─", width)))

  let listRows = max(1, height - 2)
  if items.len == 0:
    result.add(newStyle().foreground(p.muted).width(width).render(
        truncate(sc.empty, width, "…")))
  else:
    let startIdx = clamp(m.scroll, 0, max(0, items.high))
    let endIdx = min(items.len, startIdx + listRows)
    for i in startIdx ..< endIdx:
      let item = items[i]
      let selected = i == m.cursor
      let bg = if selected: p.rowBgSelected elif (i mod 2) ==
          0: p.rowBg else: p.rowBgAlt
      let badgeLen = if item.badge.len > 0: min(14, item.badge.len + 2) else: 0
      let titleW = max(8, width - badgeLen - 2)
      let mark = if selected: "▸ " else: "  "
      let left = newStyle().background(bg).foreground(
          if selected: p.primary else: p.text)
      let leftStr = (if selected: left.bold else: left).width(titleW +
          2).render(truncate(mark & item.title, titleW + 2, "…"))
      if badgeLen > 0:
        let rightStr = newStyle().background(bg).foreground(badgeColor(
            item.badgeKind, p))
          .width(badgeLen).align(alRight).render(truncate(item.badge, badgeLen, "…"))
        result.add(leftStr & rightStr)
      else:
        result.add(leftStr)
  while result.len < height:
    result.add(repeat(" ", width))

proc renderDetail(m: DeskApp; width, height: int): seq[string] =
  let p = tuiPalette()
  let sel = selectedItem(m)
  let headColor = if m.focus == pfDetail: p.primary else: p.muted
  let title = if sel.found: "Detail · " & sel.item.title else: "Detail"
  result.add(newStyle().foreground(headColor).bold.width(width).render(
      truncate(title, width, "…")))
  result.add(newStyle().foreground(p.muted).width(width).render(repeat("─", width)))
  let bodyRows = max(1, height - 2)
  if not sel.found:
    result.add(newStyle().foreground(p.muted).width(width).render("Nothing selected."))
  else:
    let lines = sel.item.detail
    let startIdx = clamp(m.detailScroll, 0, max(0, lines.high))
    let endIdx = min(lines.len, startIdx + bodyRows)
    for i in startIdx ..< endIdx:
      result.add(newStyle().foreground(p.text).width(width).render(
          truncate(lines[i], width, "…")))
  while result.len < height:
    result.add(repeat(" ", width))

proc footerHints(m: DeskApp): string =
  let sc = currentScope(m).name
  var extra = ""
  if sc == "Tasks": extra = " · s start · x done · o reopen"
  elif m.pillar == pkAgents: extra = " · p apply"
  "1-3 pillar · Tab pane · [/] scope · j/k move · / filter · a add · d rm" &
      extra & " · r reload · ? help · q quit"

proc renderDashboard*(m: DeskApp): string =
  let p = tuiPalette()
  let w = max(50, m.width - 4)
  let h = max(12, m.height - 2)
  let bodyH = max(6, h - 4)

  let header = pillBar(m, w)
  let rule = newStyle().foreground(p.muted).render(repeat("─", w))

  let railW = min(20, max(14, w div 5))
  let showDetail = w >= 92
  let sep = newStyle().foreground(p.muted).render(" │ ")
  let listW =
    if showDetail: max(22, (w - railW - 6) div 2)
    else: max(20, w - railW - 3)
  let detailW = if showDetail: max(20, w - railW - listW - 6) else: 0

  let railLines = renderRail(m, railW, bodyH)
  let listLines = renderList(m, listW, bodyH)
  let detailLines = if showDetail: renderDetail(m, detailW, bodyH) else: @[]

  var body: seq[string]
  for i in 0 ..< bodyH:
    if showDetail:
      body.add(railLines[i] & sep & listLines[i] & sep & detailLines[i])
    else:
      body.add(railLines[i] & sep & listLines[i])

  let statusLine =
    if m.message.len > 0:
      let fg = if m.message.startsWith("err:"): p.bad else: p.ok
      newStyle().foreground(fg).width(w).render(truncate(m.message, w, "…"))
    else:
      newStyle().foreground(p.muted).width(w).render(truncate(footerHints(m), w, "…"))

  (@[header, rule] & body & @[rule, statusLine]).join("\n")

proc renderModal*(title: string; lines: seq[string]; scroll, width,
    height: int): string =
  let p = tuiPalette()
  let boxW = clamp(width - 10, 44, 84)
  let innerW = boxW - 4
  let maxBody = max(4, height - 10)
  var body = @[newStyle().foreground(p.primary).bold.render(truncate(title,
      innerW, "…")), ""]
  let startIdx = clamp(scroll, 0, max(0, lines.high))
  let endIdx = min(lines.len, startIdx + maxBody)
  for i in startIdx ..< endIdx:
    body.add(newStyle().foreground(p.text).render(truncate(lines[i], innerW, "…")))
  body.add("")
  body.add(newStyle().foreground(p.muted).render("Esc / Enter close · j/k scroll"))
  newStyle().background(p.panelBg).padding(1, 2).width(boxW).render(body.join("\n"))

proc placeOverlay*(modalStr: string; width, height: int): string =
  place(max(1, width), max(1, height), 0.5, 0.5, modalStr)

proc renderPrompt*(title, value: string; width: int): string =
  let p = tuiPalette()
  let boxW = clamp(width - 12, 44, 78)
  let innerW = boxW - 4
  let body = @[
    newStyle().foreground(p.primary).bold.render(truncate(title, innerW,
        "…")),
    "",
    newStyle().background(p.rowBg).foreground(p.text).width(innerW).render(
        truncate("> " & value & "█", innerW, "…")),
    "",
    newStyle().foreground(p.muted).render("Enter submit · Esc cancel"),
  ].join("\n")
  newStyle().background(p.panelBg).padding(1, 2).width(boxW).render(body)
