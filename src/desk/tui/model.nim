## Palette, data types, navigation layers, modals, and messages for the desk TUI.

import std/tables

import boba
import boba/bubbles/spinner
import boba/bubbles/textinput

import ../agents/skills as agentSkills
import ../core/config
import ../projects/status as pstatus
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
    helpKey*: Color
    helpDesc*: Color
    helpSep*: Color
    statusBar*: Color
    statusEmpty*: Color
    activeDot*: Color
    inactiveDot*: Color

let
  cPrimary* = extendedColor(141)
  cOk* = extendedColor(114)
  cWarn* = extendedColor(179)
  cBad* = extendedColor(203)
  cTag* = extendedColor(117)
  cMuted* = extendedColor(244)
  cText* = extendedColor(252)
  rowBg* = extendedColor(232)
  rowBgAlt* = extendedColor(235)
  rowBgSelected* = extendedColor(237)
  panelBg* = extendedColor(235)
  cHelpKey* = rgbColor(0x6E6E6E'u32)
  cHelpDesc* = rgbColor(0x525252'u32)
  cHelpSep* = rgbColor(0x3C3C3C'u32)
  cStatusBar* = rgbColor(0x777777'u32)
  cStatusEmpty* = rgbColor(0x5C5C5C'u32)
  cActiveDot* = rgbColor(0x979797'u32)
  cInactiveDot* = rgbColor(0x3C3C3C'u32)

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
    helpKey: cHelpKey,
    helpDesc: cHelpDesc,
    helpSep: cHelpSep,
    statusBar: cStatusBar,
    statusEmpty: cStatusEmpty,
    activeDot: cActiveDot,
    inactiveDot: cInactiveDot,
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

  ItemKind* = enum
    ikProject
    ikTask
    ikPlan
    ikDoc
    ikTemplate
    ikTemplateFile
    ikAgent
    ikAgentTarget
    ikSkill
    ikSkillFile
    ikRule
    ikInfo

  TuiItem* = object
    id*: string
    kind*: ItemKind
    title*: string
    meta*: string
    metaRight*: string
    subtitle*: string
    badge*: string
    badgeKind*: string ## ok, warn, bad, info, accent, mute
    dotKind*: string   ## ok, warn, bad, info, accent, mute
    editPath*: string
    drillable*: bool
    readOnly*: bool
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
    gitStates*: Table[string, pstatus.RepoState]

  DrillKind* = enum
    dkNone
    dkProject
    dkPlan
    dkSkill
    dkTemplate
    dkAgent

  DrillFrame* = object
    kind*: DrillKind
    id*: string ## project name, skill name, template name, agent name, or proj:num
    label*: string
    scopes*: seq[ScopeData]
    scopeIdx*: int
    savedCursor*: int
    savedPage*: int
    savedFilter*: string

  UiMode* = enum
    modeMain
    modeFilter
    modeOverlay
    modeConfirm
    modeForm
    modeMenu
    modeSearch
    modeSkillSelect

  FormKind* = enum
    formNone
    formAddProject
    formDiscoverProjects
    formAddTask
    formAddPlan
    formAddDoc
    formNewTemplate
    formApplyTemplate
    formInstallTemplate
    formAddAgent
    formNewSkill
    formNewSkillFile
    formInstallSkill
    formNewRule
    formSyncScope

  FormField* = object
    label*: string
    input*: TextInput

  FormState* = object
    kind*: FormKind
    title*: string
    subtitle*: string
    fields*: seq[FormField]
    focus*: int
    contextId*: string

  ConfirmKind* = enum
    confirmNone
    confirmDelete

  ConfirmState* = object
    kind*: ConfirmKind
    title*: string
    body*: string
    targetId*: string
    targetKind*: ItemKind
    targetLabel*: string
    yesFocused*: bool

  MenuKind* = enum
    menuNone
    menuSync
    menuActions

  MenuEntry* = object
    key*: string
    id*: string
    title*: string
    subtitle*: string

  MenuState* = object
    kind*: MenuKind
    title*: string
    subtitle*: string
    entries*: seq[MenuEntry]
    cursor*: int

  SearchHitItem* = object
    kind*: string
    title*: string
    subtitle*: string
    editPath*: string
    jumpPillar*: PillarKind
    jumpScope*: int
    jumpId*: string

  SearchState* = object
    input*: TextInput
    hits*: seq[SearchHitItem]
    cursor*: int

  SkillSelectState* = object
    sourceRaw*: string
    source*: agentSkills.SkillSource
    tmpDir*: string
    repoDir*: string
    skills*: seq[agentSkills.DiscoveredSkill]
    selected*: seq[bool]
    cursor*: int

  # Async / lifecycle messages
  StatusExpireMsg* = ref object of Msg
    token*: int

  EditorDoneMsg* = ref object of Msg
    exitCode*: int
    path*: string
    label*: string
    relinkSkills*: bool

  GitStatusMsg* = ref object of Msg
    states*: seq[pstatus.RepoState]

  SyncDoneMsg* = ref object of Msg
    ok*: bool
    label*: string
    output*: string
    showModal*: bool

  SkillDiscoverMsg* = ref object of Msg
    ok*: bool
    err*: string
    sourceRaw*: string
    source*: agentSkills.SkillSource
    tmpDir*: string
    repoDir*: string
    skills*: seq[agentSkills.DiscoveredSkill]

  WorkerDoneMsg* = ref object of Msg
    ok*: bool
    message*: string
    detailTitle*: string
    detailLines*: seq[string]
    reload*: bool

  DeskApp* = ref object of Model
    data*: TuiSnapshot
    decor*: DecorClient
    pillar*: PillarKind
    scopeIdx*: array[PillarKind, int]
    focus*: PaneFocus
    drill*: seq[DrillFrame]
    cursor*: int
    page*: int
    perPage*: int
    scroll*: int
    detailScroll*: int
    showPreview*: bool
    previewToggled*: bool
    showFullHelp*: bool
    filter*: string
    filterInput*: TextInput
    message*: string
    messageIsErr*: bool
    statusToken*: int
    busy*: int
    spin*: Spinner
    width*: int
    height*: int
    mode*: UiMode
    overlayTitle*: string
    overlayLines*: seq[string]
    overlayScroll*: int
    overlayEditPath*: string
    overlayEditItem*: TuiItem
    overlayHasItem*: bool
    confirm*: ConfirmState
    form*: FormState
    menu*: MenuState
    search*: SearchState
    skillSelect*: SkillSelectState
