## Project, task, plan, doc, and template domain records.

type
  ProjectCheckout* = object
    machine*: string
    path*: string

  Project* = object
    name*: string
    namespace*: string
    templateName*: string
    description*: string
    language*: string
    framework*: string
    tags*: seq[string]
    checkouts*: seq[ProjectCheckout]
    createdAt*: string
    updatedAt*: string

  Task* = object
    project*: string
    number*: int
    title*: string
    state*: string ## todo, doing, done
    priority*: int ## 0=low, 1=normal, 2=high
    planNumber*: int
    due*: string
    notes*: string
    createdAt*: string
    updatedAt*: string
    doneAt*: string

  Plan* = object
    project*: string
    number*: int
    title*: string
    state*: string ## open, closed
    notes*: string
    createdAt*: string
    updatedAt*: string

  DocEntry* = object
    project*: string
    relPath*: string
    size*: int

  TemplateFlavour* = object
    name*: string
    nixPackages*: string
    environment*: string

  TemplateSpec* = object
    name*: string
    root*: string
    dir*: string
    description*: string
    language*: string
    framework*: string
    tags*: seq[string]
    nixPackages*: string
    environment*: string
    flavours*: seq[TemplateFlavour]
    defaultFlavour*: string
