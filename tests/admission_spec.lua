dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local registry = require("straps.registry")
local targets = require("straps.contextual_targets")
local diagrams = require("straps_diagrams")
diagrams.register()

local fields = { "outcome", "mode", "targets", "effects", "constraints", "reserved_decisions", "latitude", "unresolved_scope" }
local adapters, assessed = {}, 0
local config = {
  enabled = true, disclosure = { approved = true },
  limits = { max_bytes = 1048576, max_depth = 32, max_items = 10000 },
  receipts = { identity = function() return "fixture" end, validate = function() return true end,
    prepare_adoption = function() return { transcript = "local task" }, {} end,
    adopt = function(_, validate) return validate() end },
  discover = function() return { id = "standing", config_hash = "fixture", sources = {} } end,
  run_human = function(buf, fn) fn({ bufnr = buf, cancelled = function() return false end }) end,
  adopt = function(_, answer) answer(true) end,
  consent_display = function(_, answer) answer(false) end,
  resolve_targets = targets.resolve, validate_targets = targets.validate,
  assessor_factory = function() return {
    synthesize = function(snapshot)
      local spec = { schema_version = 1, task_id = snapshot.task_id, instruction_revision = snapshot.epoch }
      for _, field in ipairs(fields) do spec[field] = { value = {}, sources = { snapshot.adopted[1] } } end
      spec.outcome.value, spec.mode.value = "local task", "implementation"
      return spec, { unsupported_authority = false, untrusted_authority = false, omitted_constraint = false,
        expanded_scope = false, lost_authorization = false, hidden_ambiguity = false }
    end,
    assess = function() assessed = assessed + 1; return { decision = "allow", reasons = {}, effects = {}, source_ids = {} } end,
  } end,
  install = {},
}
for _, name in ipairs({ "human", "loop", "questions", "children" }) do
  local key = name
  config.install[key] = function(adapter) adapters[key] = adapter end
end

local function diagram_state()
  local result = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "strapsdiagram" then
      result[#result + 1] = { win = win, buf = buf, lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false) }
    end
  end
  return result
end

local path = vim.fn.tempname()
assert.equals(0, vim.fn.writefile({ "local function step() end" }, path))
teardown(function() vim.fn.delete(path) end)

local FN_FILE_APIS = { "readfile", "readblob", "filereadable", "getfsize", "getftype", "getfperm", "isdirectory", "glob",
  "globpath", "findfile", "readdir", "resolve", "bufadd", "bufload" }

local function count_file_calls()
  local uv = vim.uv or vim.loop
  local saved, calls = {}, {}
  local function wrap(tbl, name, label)
    local fn = tbl[name]
    if type(fn) ~= "function" then return end
    saved[#saved + 1] = { tbl, name, fn }
    tbl[name] = function(...)
      calls[#calls + 1] = label
      return fn(...)
    end
  end
  for name in pairs(uv) do
    if name:sub(1, 3) == "fs_" then wrap(uv, name, "uv." .. name) end
  end
  wrap(io, "open", "io.open")
  wrap(io, "lines", "io.lines")
  for _, name in ipairs(FN_FILE_APIS) do wrap(vim.fn, name, "fn." .. name) end
  wrap(vim.api, "nvim_buf_get_lines", "api.nvim_buf_get_lines")
  return function()
    for _, s in ipairs(saved) do s[1][s[2]] = s[3] end
    return calls
  end
end

local cases = {
  { name = "flow", input = { kind = "flow", flow = { nodes = { { id = "alpha", ref = { path = path, line = 1 } }, { id = "beta" } },
    edges = { { from = "alpha", to = "beta" } } } }, expect = "opened a flow diagram", text = "alpha" },
  { name = "sequence", input = { kind = "sequence", sequence = { participants = { { id = "alpha" }, { id = "beta" } },
    messages = { { from = "alpha", to = "beta", text = "ping", ref = { path = path, line = 1 } } } } },
    expect = "opened a sequence diagram", text = "ping" },
}

for _, case in ipairs(cases) do
  it("admits a " .. case.name .. " diagram with a ref through the ordinary gate and makes no call to the wrapped file APIs", function()
    local existing = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do existing[buf] = true end
    local function new_diagrams()
      return vim.tbl_filter(function(d) return not existing[d.buf] end, diagram_state())
    end
    finally(function()
      for _, d in ipairs(new_diagrams()) do
        vim.api.nvim_win_close(d.win, true)
        if vim.api.nvim_buf_is_valid(d.buf) then vim.api.nvim_buf_delete(d.buf, { force = true }) end
      end
    end)
    local stop = count_file_calls()
    local gated, allowed, reason, run = pcall(registry.gate_tool, "show_diagram", case.input)
    local ran, ok, result = false, false, nil
    if gated and allowed then ran, ok, result = pcall(run) end
    local calls = stop()
    assert.is_true(gated, tostring(allowed))
    assert.is_true(allowed, tostring(reason))
    assert.is_true(ran and ok, tostring(result))
    assert.same({}, calls)
    assert.matches(case.expect, result)
    local found = new_diagrams()
    assert.equals(1, #found)
    assert.is_truthy(table.concat(found[1].lines, "\n"):find(case.text, 1, true))
  end)
end

it("denies the same diagrams at production contextual admission before it opens a diagram", function()
  require("straps.contextual").setup(config)
  adapters.human.create(1)
  adapters.human.submit(1, "local task", function() end)
  local original = diagrams.show_diagram
  local calls = 0
  diagrams.show_diagram = function(...) calls = calls + 1; return original(...) end
  local before = diagram_state()
  local uv = vim.uv or vim.loop
  local reads = 0
  local saved = {}
  local function count(tbl, name)
    local fn = tbl[name]
    saved[#saved + 1] = { tbl, name, fn }
    tbl[name] = function(first, ...)
      local caller = debug.getinfo(2, "S").source
      if first == path or caller:find("straps_diagrams", 1, true) then reads = reads + 1 end
      return fn(first, ...)
    end
  end
  for _, name in ipairs({ "fs_open", "fs_realpath", "fs_stat" }) do count(uv, name) end
  for _, name in ipairs({ "nvim_list_bufs", "nvim_buf_get_name", "nvim_buf_get_lines" }) do count(vim.api, name) end
  finally(function()
    for _, s in ipairs(saved) do s[1][s[2]] = s[3] end
    diagrams.show_diagram = original
  end)
  for _, case in ipairs(cases) do
    local ctx = { bufnr = 1 }
    adapters.loop.begin(ctx)
    local allowed, reason, run = registry.gate_tool("show_diagram", case.input, ctx)
    assert.is_false(allowed, case.name .. ": " .. tostring(reason))
    assert.matches("contextual authorization denied", reason)
    assert.is_nil(run)
    local receipt = adapters.human.inspect(1)
    assert.is_true(#receipt.assessment.uncertainty.unresolved > 0)
    assert.is_false(receipt.execution_started)
    assert.equals(0, calls)
    assert.equals(0, reads)
    assert.same(before, diagram_state())
  end
  assert.equals(0, assessed)
end)
