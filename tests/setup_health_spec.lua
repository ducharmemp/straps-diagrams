dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local plugin = require("straps_diagrams")
local health = require("straps_diagrams.health")

local function capture_health(fn)
  local saved = vim.health
  local reports = {}
  vim.health = setmetatable({}, { __index = function(_, key)
    return function(msg) reports[#reports + 1] = key .. ":" .. tostring(msg) end
  end })
  local ok, err = pcall(fn)
  vim.health = saved
  assert(ok, err)
  return table.concat(reports, "\n")
end

describe("setup validation", function()
  local invalid = {
    false, { typo = true }, { split = "tab" }, { highlight = 1 }, { prompt_layer = "no" },
    { label_width = 7 }, { label_width = 61 }, { label_width = 8.5 },
    { label_lines = 0 }, { label_lines = 7 },
    { max_nodes = 0 }, { max_nodes = 201 },
    { max_edges = -1 }, { max_edges = 401 },
    { max_dummies = -1 }, { max_dummies = 2001 },
    { max_cells = 999 }, { max_cells = 2000001 },
    { max_participants = 0 }, { max_participants = 41 },
    { max_messages = 0 }, { max_messages = 401 },
    { max_route_steps = 9999 }, { max_route_steps = 3000001 },
  }
  it("names the unknown key", function()
    assert.has_error(function() plugin.setup({ typo = true }) end, "straps_diagrams: unknown option typo")
  end)
  for _, opts in ipairs(invalid) do
    it("rejects " .. vim.inspect(opts, { newline = " ", indent = "" }) .. " before changing config", function()
      local before = vim.deepcopy(plugin.config)
      assert.is_false(pcall(plugin.setup, opts))
      assert.same(before, plugin.config)
    end)
  end

  it("accepts every key at its bounds", function()
    local saved = vim.deepcopy(plugin.config)
    local notify = vim.notify
    vim.notify = function() end
    local lows, highs = { highlight = false, split = "horizontal" }, { prompt_layer = true }
    for key, bounds in pairs(plugin.BOUNDS) do lows[key], highs[key] = bounds[1], bounds[2] end
    lows.prompt_layer = true
    assert.is_true(pcall(plugin.setup, lows))
    assert.equals("horizontal", plugin.config.split)
    assert.equals(8, plugin.config.label_width)
    assert.is_true(pcall(plugin.setup, highs))
    assert.equals(3000000, plugin.config.max_route_steps)
    vim.notify = notify
    plugin.config = saved
  end)
end)

describe("health", function()
  it("reports missing core", function()
    local saved, loader = package.loaded["straps.registry"], package.preload["straps.registry"]
    package.loaded["straps.registry"] = nil
    package.preload["straps.registry"] = function() error("missing") end
    local out = capture_health(health.check)
    package.loaded["straps.registry"], package.preload["straps.registry"] = saved, loader
    assert.is_truthy(out:find("error:Straps is missing", 1, true))
  end)

  it("reports registration and one-cell glyphs", function()
    plugin.register()
    local out = capture_health(health.check)
    assert.is_truthy(out:find("ok:show_diagram registered", 1, true))
    assert.is_truthy(out:find("ok:diagram glyphs are one cell wide", 1, true))
  end)

  it("warns when ambiwidth=double widens glyphs", function()
    vim.o.ambiwidth = "double"
    local out = capture_health(health.check)
    vim.o.ambiwidth = "single"
    assert.is_truthy(out:find("warn:ambiwidth=double makes these diagram glyphs wider", 1, true))
    assert.is_truthy(out:find("▼", 1, true))
  end)

  it("warns when setcellwidths widens one box-drawing glyph and one arrow glyph", function()
    vim.fn.setcellwidths({ { 0x2500, 0x2500, 2 }, { 0x25BC, 0x25BC, 2 } })
    local out = capture_health(health.check)
    vim.fn.setcellwidths({})
    assert.is_truthy(out:find("warn:setcellwidths() makes these diagram glyphs wider than one cell, which misaligns diagrams: ─ ▼", 1, true))
  end)
end)
