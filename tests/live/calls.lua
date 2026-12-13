local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local straps_root = vim.env.STRAPS_ROOT or (root .. "/../straps")
package.path = root .. "/lua/?.lua;" .. straps_root .. "/lua/?.lua;" .. package.path
vim.opt.rtp:prepend(root)
local work = vim.fn.tempname()
vim.fn.mkdir(work, "p")
vim.fn.writefile({
  "def lex():",
  "    return 1",
  "def parse():",
  "    return lex() + lex()",
  "def main():",
  "    return parse()",
}, work .. "/m.py")
vim.fn.chdir(work)
local buf = vim.fn.bufadd(work .. "/m.py")
vim.fn.bufload(buf)
vim.lsp.start({ name = "pyright", cmd = { "pyright-langserver", "--stdio" }, root_dir = work,
  settings = { python = { analysis = {} } } }, { bufnr = buf })
local sources = require("straps_diagrams.sources")
local config = vim.deepcopy(require("straps_diagrams").config)
local co, done, out, notes
local ctx = { await = function(start)
  start(function(...) local a = { ... } vim.schedule(function() coroutine.resume(co, unpack(a)) end) end)
  return coroutine.yield()
end }
vim.wait(30000, function()
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = buf })) do if c.initialized then return true end end
end, 50)
vim.wait(3000)
for _, direction in ipairs({ "outgoing", "incoming" }) do
  done = false
  local line = direction == "outgoing" and 5 or 1
  co = coroutine.create(function()
    out, notes = sources.lsp_calls({ path = work .. "/m.py", line = line, col = 5, direction = direction, depth = 2 }, ctx, config)
    done = true
  end)
  coroutine.resume(co)
  vim.wait(30000, function() return done end, 50)
  print(direction, vim.inspect(out and { nodes = vim.tbl_map(function(n) return n.label .. "@" .. n.ref.line end, out.nodes),
    edges = out.edges, notes = notes } or notes))
end
