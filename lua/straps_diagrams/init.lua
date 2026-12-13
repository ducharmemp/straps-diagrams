local M = {}

M.config = {
  max_nodes = 60,
  max_edges = 150,
  max_dummies = 600,
  max_cells = 200000,
  max_participants = 12,
  max_messages = 100,
  label_width = 24,
  label_lines = 3,
  highlight = true,
  prompt_layer = true,
  split = "vertical",
  max_route_steps = 1000000,
}

M.BOUNDS = {
  max_nodes = { 1, 200 },
  max_edges = { 0, 400 },
  max_dummies = { 0, 2000 },
  max_cells = { 1000, 2000000 },
  max_participants = { 1, 40 },
  max_messages = { 1, 400 },
  label_width = { 8, 60 },
  label_lines = { 1, 6 },
  max_route_steps = { 10000, 3000000 },
}

local tool_registered = false
local layer_registered = false

local function straps_ready(registry)
  return registry.get("fn.system_prompt_layer.project") ~= nil
end

function M.register()
  local ok, registry = pcall(require, "straps.registry")
  if not ok then
    return false, "straps is not on the runtimepath"
  end
  local define = registry.define_default or registry.define
  local entries = require("straps_diagrams.entries")
  if not tool_registered then
    entries.register_tool(define)
    tool_registered = true
  end
  if M.config.prompt_layer and not layer_registered then
    if not straps_ready(registry) then
      return false, "prompt layer not registered: straps setup() has not run"
    end
    entries.register_layer(define)
    layer_registered = true
  end
  return true
end

local function remove_layer()
  local registry = require("straps.registry")
  local entries = require("straps_diagrams.entries")
  local current = registry.get(entries.LAYER_NAME)
  if not current or current.source ~= entries.LAYER_SRC then
    layer_registered = false
    return
  end
  local ok, err = pcall(registry.remove, entries.LAYER_NAME, { scope = "global" })
  if ok then
    layer_registered = false
  else
    vim.notify("straps_diagrams: cannot remove the prompt layer: " .. tostring(err), vim.log.levels.WARN)
  end
end

function M.setup(opts)
  assert(opts == nil or type(opts) == "table", "straps_diagrams: setup options must be a table")
  for key, value in pairs(opts or {}) do
    assert(M.config[key] ~= nil, "straps_diagrams: unknown option " .. tostring(key))
    assert(type(value) == type(M.config[key]), "straps_diagrams: invalid type for " .. key)
    local bounds = M.BOUNDS[key]
    if bounds then
      assert(value % 1 == 0 and value >= bounds[1] and value <= bounds[2],
        ("straps_diagrams: %s must be an integer from %d to %d"):format(key, bounds[1], bounds[2]))
    end
  end
  if opts and opts.split ~= nil then
    assert(opts.split == "vertical" or opts.split == "horizontal", "straps_diagrams: invalid split")
  end
  M.config = vim.tbl_extend("force", M.config, opts or {})
  if not M.config.prompt_layer and package.loaded["straps.registry"] then remove_layer() end
  local ok, why = M.register()
  if not ok then
    vim.notify("straps_diagrams: " .. why, vim.log.levels.WARN)
  end
  return M
end

local function canvas_size(lines)
  local width = 0
  for _, line in ipairs(lines) do width = math.max(width, vim.api.nvim_strwidth(line)) end
  return width, #lines
end

local function confirmation(spec, rendered, refs, window_width, source_notes)
  local parts = { ("opened a %s diagram"):format(spec.kind) }
  if spec.title then parts[#parts + 1] = (" — %s"):format(spec.title) end
  local width, height = canvas_size(rendered.lines)
  if spec.kind == "flow" then
    parts[#parts + 1] = (" (%d nodes, %d edges, %d×%d cells; %d references)")
      :format(#spec.nodes, #spec.edges, width, height, refs)
  else
    parts[#parts + 1] = (" (%d participants, %d messages, %d×%d cells; %d references)")
      :format(#spec.participants, #spec.messages, width, height, refs)
  end
  local notes = vim.list_extend(vim.list_extend({}, source_notes or {}), rendered.notes or {})
  if window_width and width > window_width then
    notes[#notes + 1] = ("wider than the window (%d > %d cells)"):format(width, window_width)
  end
  if #notes > 0 then parts[#parts + 1] = "; " .. table.concat(notes, "; ") end
  return table.concat(parts)
end

function M.show_diagram(input, ctx)
  local function refusal(err) return "show_diagram: " .. tostring(err) end
  if type(input) ~= "table" then return refusal("input must be an object") end
  local resolved, source_notes = require("straps_diagrams.sources").resolve(input, ctx, M.config)
  if not resolved then return refusal(source_notes) end
  local spec, err = require("straps_diagrams.normalize").normalize(resolved, M.config)
  if not spec then return refusal(err) end
  local refs = 0
  for _, key in ipairs({ "nodes", "edges", "participants", "messages" }) do
    for _, e in ipairs(spec[key] or {}) do
      if e.ref then refs = refs + 1 end
    end
  end
  spec.limits = { max_dummies = M.config.max_dummies, max_cells = M.config.max_cells,
    max_route_steps = M.config.max_route_steps }
  local registry = require("straps.registry")
  local ok, rendered, render_err = pcall(registry.call, "fn.diagrams_render", spec)
  if not ok then return refusal(rendered) end
  if type(rendered) ~= "table" then return refusal(render_err or "renderer did not return a diagram") end
  local notes = rendered.notes
  if notes ~= nil and not (type(notes) == "table" and vim.islist(notes)) then return refusal("renderer notes must be an array") end
  for _, note in ipairs(notes or {}) do
    if type(note) ~= "string" or note:find("[%z\r\n]") then return refusal("renderer notes must be single-line strings") end
  end
  local view = require("straps_diagrams.view")
  local opened, buf, win = pcall(view.open, rendered, {
    title = spec.title, highlight = M.config.highlight, split = spec.split or M.config.split,
  })
  if not opened then return refusal(buf) end
  return confirmation(spec, rendered, refs, view.text_width(win), source_notes)
end

function M.status()
  local layer_state
  if not M.config.prompt_layer then
    layer_state = "disabled by config.prompt_layer"
  elseif layer_registered then
    layer_state = "registered"
  else
    layer_state = "not registered: straps setup() has not run"
  end
  return { tool = tool_registered, prompt_layer = layer_state, config = M.config }
end

M._reset = function()
  tool_registered = false
  layer_registered = false
end

return M
