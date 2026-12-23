dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local registry = require("straps.registry")
local diagrams = require("straps_diagrams")
diagrams.register()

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
