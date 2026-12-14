## Compiled-in Lua prelude defining the `desk` module namespace.

const DeskPrelude* = """
local desk = {}

desk.templates = {}
desk.__user_templates = {}
desk.__loading_manifests = false
desk.__root = ""
desk.__owner = ""

function desk.template(name, spec)
  if type(name) ~= "string" or name == "" then
    error("desk.template requires a template name", 2)
  end
  if type(spec) ~= "table" then
    error("desk.template('" .. tostring(name) .. "') requires a table", 2)
  end
  if desk.__loading_manifests and desk.__user_templates[name] then
    return
  end
  spec.name = name
  spec.__root = desk.__root or ""
  if desk.__dir and desk.__dir ~= "" then
    spec.__dir = desk.__dir
  end
  desk.templates[name] = spec
  if not desk.__loading_manifests then
    desk.__user_templates[name] = true
  end
end

desk.skills = {}
desk.agents = {}
desk.ui = {
  colors = {},
}
desk.tui = {
  colors = {},
  icons = {},
  decor = {},
  keys = {
    projects = {},
    templates = {},
    agents = {},
  },
}
desk.decor = desk.tui.decor

desk.placeholders = {}

desk.on = {}
desk.on._apply = {}
function desk.on.apply(handler)
  if type(handler) ~= "function" then
    error("desk.on.apply requires a function", 2)
  end
  desk.on._apply[#desk.on._apply + 1] = handler
end

desk.on._project_add = {}
function desk.on.project_add(handler)
  if type(handler) ~= "function" then
    error("desk.on.project_add requires a function", 2)
  end
  desk.on._project_add[#desk.on._project_add + 1] = handler
end

desk.on._task = {}
function desk.on.task(handler)
  if type(handler) ~= "function" then
    error("desk.on.task requires a function", 2)
  end
  desk.on._task[#desk.on._task + 1] = handler
end

desk.checks = {}
desk.filters = {}

local function scope()
  return desk.__owner or ""
end

local function append(into, handler, what)
  if type(handler) ~= "function" then
    error("desk.on." .. what .. " requires a function", 3)
  end
  local key = scope()
  into[key] = into[key] or {}
  into[key][#into[key] + 1] = handler
end

function desk.on.check(handler)
  append(desk.checks, handler, "check")
end

function desk.on.file(handler)
  append(desk.filters, handler, "file")
end

_G.desk = desk
package.loaded["desk"] = desk
return desk
"""
