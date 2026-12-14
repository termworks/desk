## Palette, pillar/scope enums, and model records for the 3-pillar master-detail TUI.

import std/tables

import boba

import ../core/config
import ./decor

type
  TuiPalette* = object
    primary*: Color
    ok*: Color
    warn*: Color
    bad*: Color
    tag*: Color
    muted*: Color
    text*: Color
    rowBg*: Color
    rowBgAlt*: Color
    rowBgSelected*: Color
    panelBg*: Color

let
  cPrimary* = extendedColor(141)
  cOk* = extendedColor(114)
  cWarn* = extendedColor(179)
  cBad* = extendedColor(203)
  cTag* = extendedColor(117)
  cMuted* = extendedColor(244)
  cText* = extendedColor(252)
  rowBg* = extendedColor(234)
  rowBgAlt* = extendedColor(235)
  rowBgSelected* = extendedColor(237)
  panelBg* = extendedColor(235)

proc pickColor(colors: Table[string, string]; key: string;
    fallback: Color): Color =
  if colors.hasKey(key):
    let parsed = parseColorToken(colors[key])
    if parsed.ok:
      return parsed.color
  fallback

proc tuiPalette*(): TuiPalette =
  var colors: Table[string, string]
  {.cast(gcsafe).}:
    colors = appConfig().tuiColors
  TuiPalette(
    primary: pickColor(colors, "primary", pickColor(colors, "accent",
        cPrimary)),
    ok: pickColor(colors, "ok", cOk),
    warn: pickColor(colors, "warn", cWarn),
    bad: pickColor(colors, "bad", cBad),
    tag: pickColor(colors, "tag", cTag),
    muted: pickColor(colors, "muted", cMuted),
    text: pickColor(colors, "text", cText),
    rowBg: pickColor(colors, "row_bg", rowBg),
    rowBgAlt: pickColor(colors, "row_bg_alt", rowBgAlt),
    rowBgSelected: pickColor(colors, "selected_bg", rowBgSelected),
    panelBg: pickColor(colors, "panel_bg", panelBg),
  )

type
  PillarKind* = enum
    pkProjects = "Projects"
    pkTemplates = "Templates"
    pkAgents = "Agents"

  PaneFocus* = enum
    pfRail
    pfList
    pfDetail

  TuiItem* = object
    id*: string
    title*: string
    meta*: string
    badge*: string
    badgeKind*: string ## ok, warn, bad, info, accent, mute
    detail*: seq[string]

  ScopeData* = object
    name*: string
    empty*: string
    items*: seq[TuiItem]

  PillarData* = object
    kind*: PillarKind
    scopes*: seq[ScopeData]

  TuiSnapshot* = object
    dataDir*: string
    pillars*: array[PillarKind, PillarData]

  UiMode* = enum
    modeMain
    modeOverlay
    modePrompt

  PromptKind* = enum
    promptNone
    promptFilter
    promptDeleteConfirm
    promptAddTask
    promptAddProject
    promptAddAgent
    promptInstallSkill

  DeskApp* = ref object of Model
    data*: TuiSnapshot
    decor*: DecorClient
    pillar*: PillarKind
    scopeIdx*: array[PillarKind, int]
    focus*: PaneFocus
    cursor*: int
    scroll*: int
    detailScroll*: int
    filter*: string
    message*: string
    width*: int
    height*: int
    mode*: UiMode
    overlayTitle*: string
    overlayLines*: seq[string]
    overlayScroll*: int
    promptKind*: PromptKind
    promptTitle*: string
    promptValue*: string
    pendingDeleteId*: string
    pendingDeleteLabel*: string
