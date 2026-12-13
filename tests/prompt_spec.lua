dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local registry = require("straps.registry")
local diagrams = require("straps_diagrams")
local entries = require("straps_diagrams.entries")
local prompt = require("straps_diagrams.prompt")

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
local f = assert(io.open(tmp .. "/AGENTS.md", "w"))
f:write("project-marker-text\n")
f:close()
local saved_home, saved_cwd = vim.env.HOME, vim.fn.getcwd()
vim.env.HOME = tmp
vim.fn.chdir(tmp)

teardown(function()
  vim.env.HOME = saved_home
  vim.fn.chdir(saved_cwd)
end)

local function section_order(text)
  local out = {}
  for header in text:gmatch("\n# ([^\n]+)") do out[#out + 1] = header end
  return out
end

describe("register before straps setup", function()
  it("defines the tool, renderer and skill but defers the prompt layer", function()
    local ok, why = diagrams.register()
    assert.is_false(ok)
    assert.equals("prompt layer not registered: straps setup() has not run", why)
    assert.is_not_nil(registry.get("tool.show_diagram"))
    assert.equals("read", registry.get("tool.show_diagram").capability)
    assert.is_not_nil(registry.get("fn.diagrams_render"))
    assert.is_not_nil(registry.get("skill.diagramming"))
    assert.is_nil(registry.get(entries.LAYER_NAME))
    assert.equals("not registered: straps setup() has not run", diagrams.status().prompt_layer)
  end)

  it("setup() warns with the reason when the layer cannot register", function()
    local seen = {}
    local orig = vim.notify
    vim.notify = function(msg, level) seen[#seen + 1] = { msg, level } end
    diagrams.setup({})
    vim.notify = orig
    assert.same({ { "straps_diagrams: prompt layer not registered: straps setup() has not run",
      vim.log.levels.WARN } }, seen)
  end)
end)

describe("register after straps setup", function()
  setup(function()
    local straps = require("straps").setup({})
    straps.config.session_dir = vim.fn.tempname()
  end)

  it("appends # Diagrams as the last section, after # Project instructions", function()
    assert.is_true(diagrams.register())
    assert.equals("registered", diagrams.status().prompt_layer)
    local text = registry.call("fn.system_prompt")
    local order = section_order(text)
    assert.equals("Diagrams", order[#order])
    local project_at
    for i, h in ipairs(order) do
      if h == "Project instructions" then project_at = i end
    end
    assert.is_not_nil(project_at)
    assert.is_true(project_at < #order)
    assert.is_not_nil(text:find("project-marker-text", 1, true))
    assert.is_not_nil(text:find(prompt.LAYER, 1, true))
  end)

  it("lists skill.diagramming under # Skills", function()
    local text = registry.call("fn.system_prompt")
    local skills = text:match("\n# Skills\n(.-)\n# ")
    assert.is_not_nil(skills)
    assert.is_not_nil(skills:find("- skill.diagramming: " .. registry.get("skill.diagramming").doc, 1, true))
    assert.equals(prompt.SKILL, registry.call("skill.diagramming"))
  end)

  it("setup({ prompt_layer = false }) removes the entry, and setup({}) restores it", function()
    diagrams.setup({ prompt_layer = false })
    assert.is_nil(registry.get(entries.LAYER_NAME))
    assert.equals("disabled by config.prompt_layer", diagrams.status().prompt_layer)
    local text = registry.call("fn.system_prompt")
    assert.is_nil(text:find("\n# Diagrams", 1, true))
    diagrams.setup({ prompt_layer = true })
    assert.is_not_nil(registry.get(entries.LAYER_NAME))
    assert.is_not_nil(registry.call("fn.system_prompt"):find("\n# Diagrams", 1, true))
  end)

  it("keeps a user redefinition of the layer when prompt_layer is false", function()
    local user_src = [[return function() return "# Diagrams\n\nmine" end]]
    registry.define({ name = entries.LAYER_NAME, kind = "fn", source = user_src }, { scope = "global" })
    diagrams.setup({ prompt_layer = false })
    assert.equals(user_src, registry.get(entries.LAYER_NAME).source)
    registry.remove(entries.LAYER_NAME, { scope = "global" })
    diagrams.setup({ prompt_layer = true })
    assert.equals(entries.LAYER_SRC, registry.get(entries.LAYER_NAME).source)
  end)

  it("warns and keeps the layer state when removing the layer fails", function()
    local remove, notify = registry.remove, vim.notify
    local seen = {}
    registry.remove = function() error("locked") end
    vim.notify = function(msg) seen[#seen + 1] = msg end
    local ok, err = pcall(diagrams.setup, { prompt_layer = false })
    registry.remove, vim.notify = remove, notify
    assert.is_true(ok, err)
    assert.matches("^straps_diagrams: cannot remove the prompt layer: .*locked", seen[1])
    assert.is_not_nil(registry.get(entries.LAYER_NAME))
    diagrams.setup({ prompt_layer = true })
  end)

  it("keeps the section under 20 lines and names both kinds", function()
    local n = select(2, prompt.LAYER:gsub("\n", "\n")) + 1
    assert.is_true(n <= 20, "layer is " .. n .. " lines")
    for _, kind in ipairs({ "flow", "sequence" }) do
      assert.is_not_nil(prompt.LAYER:find(kind, 1, true), kind)
      assert.is_not_nil(prompt.SKILL:find("- " .. kind .. ":", 1, true), kind)
    end
  end)
end)

describe("source and tree guidance", function()
  it("points call chains at lsp_calls and single-parent hierarchies at show_tree", function()
    local layer = prompt.LAYER:gsub("%s+", " ")
    assert.truthy(layer:find("pass source = { lsp_calls = { path, line, col, direction } } instead of flow", 1, true))
    assert.truthy(layer:find("For a hierarchy where every node has one parent, call show_tree when it is registered.", 1, true))
  end)
end)
