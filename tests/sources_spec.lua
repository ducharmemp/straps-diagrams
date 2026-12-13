dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local diagrams = require("straps_diagrams")
local sources = require("straps_diagrams.sources")
diagrams.register()

local unpack = unpack or table.unpack
local function pack(...) return { n = select("#", ...), ... } end

local work = assert(vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h")))
work = work .. "/diagram_sources_" .. tostring(vim.uv.hrtime())
vim.fn.mkdir(work, "p")
vim.fn.chdir(work)

local function write(name, lines)
  local path = work .. "/" .. name
  assert(vim.fn.writefile(lines, path) == 0)
  return path
end

local main = write("main.lua", {
  "local function main() end",
  "local function parse() end",
  "local function check() end",
  "local function lex() end",
  "local é = function() helper() end",
})
local other = write("other.lua", { "local function helper() end" })

local function drive(thunk)
  local out, raised, finished, co
  local ctx = {
    bufnr = 0,
    await = function(start)
      local resolved = false
      start(function(...)
        if resolved then return end
        resolved = true
        local a = pack(...)
        vim.schedule(function()
          if coroutine.status(co) == "suspended" then
            local ok, e = coroutine.resume(co, unpack(a, 1, a.n))
            if not ok then finished = true; error(e) end
          end
        end)
      end)
      return coroutine.yield()
    end,
  }
  co = coroutine.create(function()
    local ok, a, b = pcall(thunk, ctx)
    if ok then out = { a, b } else raised = tostring(a) end
    finished = true
  end)
  local ok, err = coroutine.resume(co)
  if not ok then error(err) end
  vim.wait(10000, function() return finished end, 10)
  assert(finished, "drive: thunk did not finish")
  assert(not raised, raised)
  return out[1], out[2]
end

local function longest_block(thunk)
  local last, longest = vim.uv.hrtime(), 0
  local timer = vim.uv.new_timer()
  timer:start(0, 5, function()
    local now = vim.uv.hrtime()
    longest = math.max(longest, (now - last) / 1e6)
    last = now
  end)
  local a, b = drive(thunk)
  longest = math.max(longest, (vim.uv.hrtime() - last) / 1e6)
  timer:stop()
  timer:close()
  return a, b, longest
end

local server = { log = {}, handlers = {}, encoding = "utf-16", hierarchy = true, hang = {}, linger = false, errors = {}, refuse = {} }
local function fake_cmd(dispatchers)
  local closing = false
  local id = 0
  return {
    request = function(method, params, callback)
      id = id + 1
      server.log[#server.log + 1] = { method = method, params = params }
      if server.refuse[method] then return false end
      if server.hang[method] then return true, id end
      if server.errors[method] then
        local e = server.errors[method]
        vim.schedule(function() callback(e, nil) end)
        return true, id
      end
      local result
      if method == "initialize" then
        result = { capabilities = { positionEncoding = server.encoding, callHierarchyProvider = server.hierarchy } }
      elseif server.handlers[method] then
        result = server.handlers[method](params)
      end
      vim.schedule(function() callback(nil, result) end)
      return true, id
    end,
    notify = function(method, params)
      server.log[#server.log + 1] = { method = method, params = params }
      return true
    end,
    is_closing = function() return closing end,
    terminate = function()
      if closing then return end
      closing = true
      if not server.linger then vim.schedule(function() dispatchers.on_exit(0, 0) end) end
    end,
  }
end

local function item(name, path, line)
  local uri = vim.uri_from_fname(path)
  local range = { start = { line = line - 1, character = 15 }, ["end"] = { line = line - 1, character = 15 + #name } }
  return { name = name, kind = 12, uri = uri, range = range, selectionRange = range }
end

local items = {
  main = item("main", main, 1), parse = item("parse", main, 2), check = item("check", main, 3),
  lex = item("lex", main, 4), anon = item("helper", main, 5), helper = item("helper", other, 1),
}
local outgoing = {
  main = { { "parse", 2 }, { "check", 1 } },
  parse = { { "lex", 1 } },
  lex = { { "parse", 1 } },
  check = {},
  anon = { { "helper", 1 } },
  helper = {},
}
local function key_of(it)
  for k, v in pairs(items) do
    if v.uri == it.uri and v.range.start.line == it.range.start.line then return k end
  end
end
local function ranges(n)
  local out = {}
  for i = 1, n do out[i] = { start = { line = 0, character = i }, ["end"] = { line = 0, character = i + 1 } } end
  return out
end

server.handlers["textDocument/prepareCallHierarchy"] = function(params)
  for _, it in pairs(items) do
    local r, pos = it.range, params.position
    if it.uri == params.textDocument.uri and r.start.line == pos.line and pos.character >= r.start.character
      and pos.character <= r["end"].character then
      return { it }
    end
  end
  return {}
end
server.handlers["callHierarchy/outgoingCalls"] = function(params)
  local out = {}
  for _, call in ipairs(outgoing[key_of(params.item)] or {}) do
    out[#out + 1] = { to = items[call[1]], fromRanges = ranges(call[2]) }
  end
  return out
end
server.handlers["callHierarchy/incomingCalls"] = function(params)
  local target = key_of(params.item)
  local out = {}
  for caller, calls in pairs(outgoing) do
    for _, call in ipairs(calls) do
      if call[1] == target then out[#out + 1] = { from = items[caller], fromRanges = ranges(call[2]) } end
    end
  end
  table.sort(out, function(a, b) return a.from.name < b.from.name end)
  return out
end

local clients = {}
local function attach(path)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.bo[buf].filetype = "lua"
  local id = vim.lsp.start({ name = "fake-" .. (#clients + 1) .. "-" .. vim.uv.hrtime(), cmd = fake_cmd, root_dir = work },
    { bufnr = buf, reuse_client = function() return false end })
  vim.wait(2000, function()
    local c = vim.lsp.get_client_by_id(id)
    return c and c.initialized
  end, 10)
  clients[#clients + 1] = id
  return buf
end

local function detach_all()
  for _, id in ipairs(clients) do
    local c = vim.lsp.get_client_by_id(id)
    if c then c:stop(true) end
  end
  vim.wait(2000, function()
    for _, id in ipairs(clients) do
      if vim.lsp.get_client_by_id(id) then return false end
    end
    return true
  end, 10)
  clients = {}
end

local cfg = vim.deepcopy(diagrams.config)

local function resolve(lsp_calls, config)
  return drive(function(ctx)
    return sources.resolve({ kind = "flow", source = { lsp_calls = lsp_calls } }, ctx, config or cfg)
  end)
end

local function labels(flow)
  local by_id, out = {}, {}
  for _, n in ipairs(flow.nodes) do by_id[n.id] = n.label end
  for _, e in ipairs(flow.edges) do
    out[#out + 1] = by_id[e.from] .. ">" .. by_id[e.to] .. (e.label and (" " .. e.label) or "")
  end
  table.sort(out)
  return out
end

describe("lsp_calls source", function()
  before_each(function()
    server.encoding, server.hierarchy, server.hang, server.log, server.errors, server.refuse = "utf-16", true, {}, {}, {}, {}
    sources.request_timeout_ms = 5000
    attach(main)
  end)
  after_each(detach_all)

  it("follows outgoing calls to depth 1", function()
    local out, notes = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    assert.are.same({ "main>check", "main>parse ×2" }, labels(out.flow))
    assert.are.same({ "source: lsp call hierarchy (outgoing, depth 1)" }, notes)
  end)

  it("follows outgoing calls to depth 3 and visits a cycle once", function()
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 3 })
    assert.are.same({ "lex>parse", "main>check", "main>parse ×2", "parse>lex" }, labels(out.flow))
    assert.are.equal(4, #out.flow.nodes)
  end)

  it("draws incoming calls from caller to callee", function()
    local out = resolve({ path = main, line = 2, col = 16, direction = "incoming", depth = 1 })
    assert.are.same({ "lex>parse", "main>parse ×2" }, labels(out.flow))
  end)

  it("gives every node a ref from the server", function()
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    local refs = {}
    for _, n in ipairs(out.flow.nodes) do refs[n.label] = n.ref end
    assert.are.same({ path = main, line = 1 }, refs.main)
    assert.are.same({ path = main, line = 3 }, refs.check)
  end)

  it("disambiguates duplicate names with path and line", function()
    local out = resolve({ path = main, line = 5, col = 20, direction = "outgoing", depth = 1 })
    assert.are.same({ "helper (main.lua:5)>helper (other.lua:1)" }, labels(out.flow))
  end)

  it("truncates at max_nodes and reports the calls not drawn", function()
    local small = vim.tbl_extend("force", cfg, { max_nodes = 2 })
    local out, notes = resolve({ path = main, line = 1, col = 16, direction = "outgoing" }, small)
    assert.are.equal(2, #out.flow.nodes)
    assert.are.equal("truncated at max_nodes 2 or max_edges 150, 2 calls not drawn", notes[2])
  end)

  it("truncates at max_edges", function()
    local small = vim.tbl_extend("force", cfg, { max_edges = 1 })
    local out, notes = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 }, small)
    assert.are.equal(1, #out.flow.edges)
    assert.are.equal(2, #out.flow.nodes)
    assert.matches("1 calls not drawn", notes[2])
  end)

  it("follows incoming calls past depth 1", function()
    local out = resolve({ path = main, line = 4, col = 16, direction = "incoming", depth = 2 })
    assert.are.same({ "lex>parse", "main>parse ×2", "parse>lex" }, labels(out.flow))
  end)

  it("sums call sites when the server repeats a callee", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    server.handlers["callHierarchy/outgoingCalls"] = function()
      return { { to = items.lex, fromRanges = ranges(2) }, { to = items.lex, fromRanges = ranges(3) } }
    end
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.are.same({ "main>lex ×5" }, labels(out.flow))
  end)

  it("gives no ref to a file URI whose path is not valid single-line UTF-8", function()
    for _, uri in ipairs({ "file:///tmp/a%0Ab.py", "file:///tmp/a%FFb.py", "file:///tmp/a%00b.py" }) do
      local saved = server.handlers["callHierarchy/outgoingCalls"]
      local bad = vim.tbl_extend("force", items.check, { uri = uri, name = "B" })
      server.handlers["callHierarchy/outgoingCalls"] = function() return { { to = bad, fromRanges = ranges(1) } } end
      local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
      server.handlers["callHierarchy/outgoingCalls"] = saved
      assert.is_not_nil(out, uri)
      assert.is_nil(out.flow.nodes[2].ref, uri)
    end
  end)

  it("labels a function whose name has no visible text as ? and a NUL byte as ?", function()
    for _, case in ipairs({ { "\226\128\139", "?" }, { "a\0b", "a?b" } }) do
      local saved = server.handlers["callHierarchy/outgoingCalls"]
      local odd = vim.tbl_extend("force", items.check, { name = case[1] })
      server.handlers["callHierarchy/outgoingCalls"] = function() return { { to = odd, fromRanges = ranges(1) } } end
      local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
      server.handlers["callHierarchy/outgoingCalls"] = saved
      assert.are.equal(case[2], out.flow.nodes[2].label)
    end
  end)

  it("takes the ref line from selectionRange when it differs from range", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local decorated = vim.deepcopy(items.check)
    decorated.range = { start = { line = 5, character = 0 }, ["end"] = { line = 9, character = 0 } }
    decorated.selectionRange = { start = { line = 7, character = 15 }, ["end"] = { line = 7, character = 20 } }
    server.handlers["callHierarchy/outgoingCalls"] = function(params)
      if params.item.name ~= "main" then return {} end
      return { { to = decorated, fromRanges = ranges(1) } }
    end
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.are.same({ path = main, line = 8 }, out.flow.nodes[2].ref)
  end)

  it("takes the ref line from range when selectionRange is missing", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local range = { start = { line = 6, character = 0 }, ["end"] = { line = 6, character = 3 } }
    local plain = { name = "plain", kind = 12, uri = vim.uri_from_fname(main), range = range }
    server.handlers["callHierarchy/outgoingCalls"] = function() return { { to = plain, fromRanges = ranges(1) } } end
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.are.same({ path = main, line = 7 }, out.flow.nodes[2].ref)
  end)

  it("skips an incoming call without a caller", function()
    local saved = server.handlers["callHierarchy/incomingCalls"]
    server.handlers["callHierarchy/incomingCalls"] = function() return { { to = items.lex, fromRanges = ranges(1) } } end
    local out = resolve({ path = main, line = 2, col = 16, direction = "incoming", depth = 1 })
    server.handlers["callHierarchy/incomingCalls"] = saved
    assert.are.equal(1, #out.flow.nodes)
    assert.are.equal(0, #out.flow.edges)
  end)

  it("still adds an edge between drawn nodes after max_nodes", function()
    local small = vim.tbl_extend("force", cfg, { max_nodes = 2 })
    local out = resolve({ path = main, line = 4, col = 16, direction = "incoming", depth = 3 }, small)
    assert.are.same({ "lex>parse", "parse>lex" }, labels(out.flow))
  end)

  it("refuses a line past the end of the file", function()
    local out, err = resolve({ path = main, line = 99, col = 1, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal(main .. " has no line 99", err)
  end)

  it("sends a col past the end of the line as the line's end", function()
    server.log = {}
    resolve({ path = main, line = 1, col = 999, direction = "outgoing", depth = 1 })
    local sent
    for _, entry in ipairs(server.log) do
      if entry.method == "textDocument/prepareCallHierarchy" then sent = entry.params.position end
    end
    assert.are.same({ line = 0, character = #vim.fn.readfile(main)[1] }, sent)
  end)

  it("finds the open buffer through a symlink to its file", function()
    local link = work .. "/link_" .. vim.uv.hrtime() .. ".lua"
    assert(vim.uv.fs_symlink(main, link))
    local out, err = resolve({ path = link, line = 1, col = 16, direction = "outgoing", depth = 1 })
    assert.is_not_nil(out, err)
    assert.are.equal("main", out.flow.nodes[1].label)
  end)

  it("gives no ref to an item outside the file scheme", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local remote = vim.tbl_extend("force", items.check, { uri = "jdt://contents/a/B.class?x=1", name = "B" })
    server.handlers["callHierarchy/outgoingCalls"] = function() return { { to = remote, fromRanges = ranges(1) } } end
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.is_nil(out.flow.nodes[2].ref)
    assert.are.equal("B", out.flow.nodes[2].label)
  end)

  it("replaces format and C1 characters in a server name", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local odd = vim.tbl_extend("force", items.check, { name = "a\226\128\139b\194\133c" })
    server.handlers["callHierarchy/outgoingCalls"] = function() return { { to = odd, fromRanges = ranges(1) } } end
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.are.equal("a b c", out.flow.nodes[2].label)
  end)

  it("reports a server error with the method name", function()
    server.errors["callHierarchy/outgoingCalls"] = { code = -32603, message = "boom" }
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("callHierarchy/outgoingCalls boom", err)
  end)

  it("refuses at once when the client does not send the request", function()
    server.refuse["callHierarchy/outgoingCalls"] = true
    local start = vim.uv.now()
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("callHierarchy/outgoingCalls request failed", err)
    assert.is_true(vim.uv.now() - start < 2000)
  end)

  it("stops on cancel and cancels the pending request without waiting for the timeout", function()
    server.hang["textDocument/prepareCallHierarchy"] = true
    local start = vim.uv.hrtime()
    local out, err = drive(function(ctx)
      local n, handlers, cancelled = 0, {}, false
      local wrapped = {
        on_cancel = function(fn) handlers[#handlers + 1] = fn end,
        cancelled = function() return cancelled end,
        await = function(start)
          n = n + 1
          if n ~= 2 then return ctx.await(start) end
          return ctx.await(function(resolve)
            start(resolve)
            cancelled = true
            for _, fn in ipairs(handlers) do fn() end
          end)
        end,
      }
      return sources.resolve({ kind = "flow", source = { lsp_calls = { path = main, line = 1, col = 16, direction = "outgoing" } } }, wrapped, cfg)
    end)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < sources.request_timeout_ms / 2)
    assert.is_nil(out)
    assert.are.equal("cancelled", err)
    local sent = false
    vim.wait(500, function()
      for _, entry in ipairs(server.log) do
        if entry.method == "$/cancelRequest" then sent = true end
      end
      return sent
    end, 10)
    assert.is_true(sent)
  end)

  it("stops when the turn is cancelled while waiting for a client", function()
    local out, err = drive(function()
      local wrapped = { cancelled = function() return true end, await = function() end }
      return sources.resolve({ kind = "flow", source = { lsp_calls = { path = main, line = 1, col = 16, direction = "outgoing" } } }, wrapped, cfg)
    end)
    assert.is_nil(out)
    assert.are.equal("cancelled", err)
  end)

  it("treats an await that returns nothing as a cancel", function()
    local out, err = drive(function(ctx)
      local n = 0
      local wrapped = { await = function(start)
        n = n + 1
        if n == 1 then return ctx.await(start) end
        start(function() end)
        return
      end }
      return sources.resolve({ kind = "flow", source = { lsp_calls = { path = main, line = 1, col = 16, direction = "outgoing" } } }, wrapped, cfg)
    end)
    assert.is_nil(out)
    assert.are.equal("cancelled", err)
  end)

  it("converts the byte column with the client's utf-16 encoding", function()
    resolve({ path = main, line = 5, col = 20, direction = "outgoing", depth = 1 })
    local prepare
    for _, entry in ipairs(server.log) do
      if entry.method == "textDocument/prepareCallHierarchy" then prepare = entry.params end
    end
    assert.are.equal(18, prepare.position.character)
  end)

  it("skips a prepare result item with no usable range", function()
    local saved = server.handlers["textDocument/prepareCallHierarchy"]
    server.handlers["textDocument/prepareCallHierarchy"] = function()
      return { { name = "broken", kind = 12, uri = vim.uri_from_fname(main) }, items.main }
    end
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["textDocument/prepareCallHierarchy"] = saved
    assert.is_not_nil(out, err)
    assert.are.equal("main", out.flow.nodes[1].label)
  end)

  it("adds the path only to a shared name that has a ref", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local remote = vim.deepcopy(items.helper)
    remote.uri = "jdt://contents/helper"
    server.handlers["callHierarchy/outgoingCalls"] = function(params)
      if params.item.name ~= "main" then return {} end
      return { { to = items.helper, fromRanges = ranges(1) }, { to = remote, fromRanges = ranges(1) } }
    end
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.is_not_nil(out, err)
    assert.are.same({ "main", "helper (other.lua:1)", "helper" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
  end)

  it("treats a null prepare result as no symbol and a null calls result as no calls", function()
    local saved = server.handlers["textDocument/prepareCallHierarchy"]
    server.handlers["textDocument/prepareCallHierarchy"] = function() return nil end
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    server.handlers["textDocument/prepareCallHierarchy"] = saved
    assert.is_nil(out)
    assert.are.equal("no callable symbol at " .. main .. ":1:16", err)
    saved = server.handlers["callHierarchy/outgoingCalls"]
    server.handlers["callHierarchy/outgoingCalls"] = function() return nil end
    out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.is_not_nil(out, err)
    assert.are.same({ "main" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
    assert.are.equal(0, #out.flow.edges)
  end)

  it("pauses for the event loop between calls and between node labels", function()
    local function awaits(slice)
      local saved, count = sources.slice_ms, 0
      sources.slice_ms = slice
      local out, err = drive(function(ctx)
        local await = ctx.await
        ctx.await = function(start) count = count + 1; return await(start) end
        return sources.resolve({ kind = "flow", source = { lsp_calls = { path = main, line = 1, col = 16, direction = "outgoing", depth = 1 } } }, ctx, cfg)
      end)
      sources.slice_ms = saved
      assert.is_not_nil(out, err)
      return count, #out.flow.nodes
    end
    local slow = awaits(1e9)
    local fast, nodes = awaits(0)
    local calls = nodes - 1
    assert.are.equal(3, nodes)
    assert.are.equal(slow + calls + nodes, fast)
  end)

  it("follows calls to depth 2 by default", function()
    local out, notes = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.are.equal("source: lsp call hierarchy (outgoing, depth 2)", notes[1])
    assert.are.same({ "main>check", "main>parse ×2", "parse>lex" }, labels(out.flow))
  end)

  it("labels shared names with no visible text as ? plus their location", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local function blank(name, line) local it = vim.deepcopy(items.check); it.name = name; it.range.start.line = line; it.selectionRange = it.range; return it end
    server.handlers["callHierarchy/outgoingCalls"] = function(params)
      if params.item.name ~= "main" then return {} end
      return { { to = blank("\226\128\139", 2), fromRanges = ranges(1) }, { to = blank("\t", 3), fromRanges = ranges(1) } }
    end
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.is_not_nil(out, err)
    assert.are.same({ "main", "? (main.lua:3)", "? (main.lua:4)" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
  end)

  it("stops with cancelled when the turn is cancelled while labelling nodes", function()
    local input = { kind = "flow", source = { lsp_calls = { path = main, line = 1, col = 16, direction = "outgoing", depth = 1 } } }
    local saved, before = sources.slice_ms, 0
    sources.slice_ms = 1e9
    local first = drive(function(ctx)
      ctx.cancelled = function() before = before + 1; return false end
      return sources.resolve(input, ctx, cfg)
    end)
    sources.slice_ms = 0
    local out, err = drive(function(ctx)
      local calls = 0
      ctx.cancelled = function() calls = calls + 1; return calls > before end
      return sources.resolve(input, ctx, cfg)
    end)
    sources.slice_ms = saved
    assert.is_not_nil(first)
    assert.are.same({ nil, "cancelled" }, { out, err })
  end)

  it("labels a callee whose name is not a string ? and draws a call whose fromRanges is not a list without a count", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local nameless = vim.deepcopy(items.check)
    nameless.name = 7
    server.handlers["callHierarchy/outgoingCalls"] = function(params)
      if params.item.name ~= "main" then return {} end
      return { { to = nameless, fromRanges = ranges(1) }, { to = items.lex, fromRanges = true } }
    end
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.is_not_nil(out, err)
    assert.are.same({ "main>?", "main>lex" }, labels(out.flow))
  end)

  it("stops reading calls when the turn is cancelled during the call loop", function()
    local saved = sources.slice_ms
    sources.slice_ms = 0
    local out, err = drive(function(ctx)
      local count = 0
      local wrapped = setmetatable({
        cancelled = function() return count >= 4 end,
        await = function(start) count = count + 1; return ctx.await(start) end,
      }, { __index = ctx })
      return sources.resolve({ kind = "flow", source = { lsp_calls = { path = main, line = 1, col = 16, direction = "outgoing", depth = 2 } } }, wrapped, cfg)
    end)
    sources.slice_ms = saved
    assert.is_nil(out)
    assert.are.equal("cancelled", err)
    local sent = 0
    for _, entry in ipairs(server.log) do
      if entry.method == "callHierarchy/outgoingCalls" then sent = sent + 1 end
    end
    assert.are.equal(1, sent)
  end)

  it("ends a request at once when the language server detaches or the buffer is unloaded", function()
    for _, case in ipairs({
      { function() for _, id in ipairs(clients) do vim.lsp.get_client_by_id(id):stop(true) end end,
        "prepareCallHierarchy stopped: the buffer was unloaded or its language server detached" },
      { function() vim.api.nvim_buf_delete(vim.fn.bufnr(main), { force = true }) end,
        "prepareCallHierarchy stopped: the buffer was unloaded or its language server detached" },
    }) do
      if #vim.lsp.get_clients({ bufnr = vim.fn.bufnr(main) }) == 0 then attach(main) end
      server.hang["textDocument/prepareCallHierarchy"] = true
      vim.defer_fn(case[1], 100)
      local start = vim.uv.hrtime()
      local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
      assert.is_nil(out)
      assert.are.equal(case[2], err)
      assert.is_true((vim.uv.hrtime() - start) / 1e6 < sources.request_timeout_ms / 2)
    end
  end)

  it("escapes control characters in a language server error message", function()
    server.errors["textDocument/prepareCallHierarchy"] = { code = -32603, message = "boom\27]52;c;aGk=\7\194\155x" }
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("prepareCallHierarchy boom\\x1B]52;c;aGk=\\x07\\xC2\\x9Bx", err)
  end)

  it("skips a callee with no uri", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local nouri = vim.deepcopy(items.check)
    nouri.uri = nil
    server.handlers["callHierarchy/outgoingCalls"] = function(params)
      if params.item.name ~= "main" then return {} end
      return { { to = nouri, fromRanges = ranges(1) }, { to = items.lex, fromRanges = ranges(1) } }
    end
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.is_not_nil(out, err)
    assert.are.same({ "main>lex" }, labels(out.flow))
  end)

  it("refuses an empty prepare result", function()
    local out, err = resolve({ path = main, line = 1, col = 1, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("no callable symbol at " .. main .. ":1:1", err)
  end)

  it("refuses a request that times out", function()
    sources.request_timeout_ms = 50
    server.hang["callHierarchy/outgoingCalls"] = true
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("callHierarchy/outgoingCalls timed out", err)
    local sent = 0
    for _, entry in ipairs(server.log) do
      if entry.method == "$/cancelRequest" then sent = sent + 1 end
    end
    assert.are.equal(1, sent)
  end)

  it("refuses a result that is not a list", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    server.handlers["callHierarchy/outgoingCalls"] = function() return "nope" end
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.is_nil(out)
    assert.are.equal("callHierarchy/outgoingCalls returned a malformed result", err)
  end)

  it("skips callees with malformed or out-of-range positions", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    local function bad(range) return { name = "x", uri = items.check.uri, selectionRange = range, range = range } end
    server.handlers["callHierarchy/outgoingCalls"] = function()
      return {
        { to = bad(5) }, { to = bad({ start = 3 }) },
        { to = bad({ start = { line = -1, character = 0 } }) }, { to = bad({ start = { line = 1.5, character = 0 } }) },
        { to = bad({ start = { line = 1, character = -1 } }) }, { to = bad({ start = { line = 1, character = 2 ^ 31 } }) },
        { to = bad({ start = { line = 2147483647, character = 0 } }) },
        { to = items.lex, fromRanges = ranges(1) },
      }
    end
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.are.same({ "main>lex" }, labels(out.flow))
  end)

  it("draws a function that calls itself as a self edge", function()
    local saved = server.handlers["callHierarchy/outgoingCalls"]
    server.handlers["callHierarchy/outgoingCalls"] = function(params) return { { to = params.item, fromRanges = ranges(1) } } end
    local out = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 2 })
    server.handlers["callHierarchy/outgoingCalls"] = saved
    assert.are.same({ "main>main" }, labels(out.flow))
  end)

  it("draws a sourced diagram and names the source in the confirmation", function()
    local msg = drive(function(ctx)
      return diagrams.show_diagram({ kind = "flow", source = { lsp_calls = {
        path = main, line = 1, col = 16, direction = "outgoing", depth = 1 } } }, ctx)
    end)
    assert.matches("^opened a flow diagram %(3 nodes, 2 edges, %d+×%d+ cells; 3 references%)", msg)
    assert.matches("; source: lsp call hierarchy %(outgoing, depth 1%)", msg)
  end)
end)

describe("lsp_calls source with utf-8 positions", function()
  before_each(function()
    server.encoding, server.hierarchy, server.log = "utf-8", true, {}
    attach(main)
  end)
  after_each(detach_all)

  it("sends the byte column unchanged", function()
    resolve({ path = main, line = 5, col = 20, direction = "outgoing", depth = 1 })
    local prepare
    for _, entry in ipairs(server.log) do
      if entry.method == "textDocument/prepareCallHierarchy" then prepare = entry.params end
    end
    assert.are.equal(19, prepare.position.character)
  end)
end)

describe("lsp_calls refusals without a usable server", function()
  before_each(function() server.encoding, server.hierarchy, server.linger = "utf-16", true, false end)
  after_each(detach_all)

  it("refuses when no client is attached", function()
    local lone = write("lone.lua", { "return 1" })
    vim.fn.bufload(vim.fn.bufadd(lone))
    local out, err = resolve({ path = lone, line = 1, col = 1, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("no LSP client attached to " .. lone .. " yet; if a server is starting, retry in a few seconds", err)
  end)

  it("refuses when the server lacks call hierarchy", function()
    server.hierarchy = false
    attach(main)
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("no attached LSP server supports call hierarchy", err)
  end)

  it("skips a stopped client that is still listed", function()
    server.linger = true
    attach(main)
    local stale = vim.lsp.get_client_by_id(clients[#clients])
    stale:stop(true)
    vim.wait(500, function() return stale:is_stopped() end, 10)
    server.linger, server.hierarchy = false, false
    attach(main)
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("no attached LSP server supports call hierarchy", err)
    server.hierarchy = true
  end)

  it("waits for a client that attaches after the call starts", function()
    local buf = vim.fn.bufadd(main)
    vim.fn.bufload(buf)
    vim.defer_fn(function()
      local id = vim.lsp.start({ name = "fake-late-" .. vim.uv.hrtime(), cmd = fake_cmd, root_dir = work },
        { bufnr = buf, reuse_client = function() return false end })
      clients[#clients + 1] = id
    end, 200)
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing", depth = 1 })
    assert.is_not_nil(out, err)
    assert.are.equal("main", out.flow.nodes[1].label)
  end)

  it("names no client when only a stopped client is listed", function()
    server.linger = true
    attach(main)
    local stale = vim.lsp.get_client_by_id(clients[#clients])
    stale:stop(true)
    vim.wait(500, function() return stale:is_stopped() end, 10)
    server.linger = false
    local out, err = resolve({ path = main, line = 1, col = 16, direction = "outgoing" })
    assert.is_nil(out)
    assert.are.equal("no LSP client attached to " .. main .. " yet; if a server is starting, retry in a few seconds", err)
  end)

  it("refuses a file that is not open in a buffer and does not load it", function()
    local closed = write("closed_" .. vim.uv.hrtime() .. ".lua", { "return 1" })
    local fifo = work .. "/pipe_" .. vim.uv.hrtime() .. ".py"
    assert(vim.fn.system({ "mkfifo", fifo }) == "" and vim.v.shell_error == 0)
    for _, path in ipairs({ closed, fifo }) do
      local out, err = resolve({ path = path, line = 1, col = 1, direction = "outgoing" })
      assert.is_nil(out)
      assert.are.equal(path .. " is not open in a buffer; open it in Neovim first", err)
      assert.are.equal(0, vim.fn.bufexists(path))
    end
  end)

  it("refuses without an asynchronous context", function()
    local out, err = sources.resolve({ kind = "flow", source = { lsp_calls = {
      path = main, line = 1, col = 1, direction = "outgoing" } } }, {}, cfg)
    assert.is_nil(out)
    assert.are.equal("lsp_calls requires an asynchronous Straps context", err)
  end)

  local cases = {
    { "a bad direction", { path = "x", line = 1, col = 1, direction = "up" },
      'source.lsp_calls.direction must be "incoming" or "outgoing"' },
    { "depth 7", { path = "x", line = 1, col = 1, direction = "incoming", depth = 7 },
      "source.lsp_calls.depth must be an integer from 1 to 6" },
    { "line 0", { path = "x", line = 0, col = 1, direction = "incoming" }, "source.lsp_calls.line must be an integer from 1" },
    { "an empty path", { path = "", line = 1, col = 1, direction = "incoming" },
      "source.lsp_calls.path must be a non-empty single-line string" },
    { "a path with a newline", { path = "a\nb", line = 1, col = 1, direction = "incoming" },
      "source.lsp_calls.path must be a non-empty single-line string" },
    { "a path with a carriage return", { path = "a\rb", line = 1, col = 1, direction = "incoming" },
      "source.lsp_calls.path must be a non-empty single-line string" },
    { "col 0", { path = "x", line = 1, col = 0, direction = "incoming" }, "source.lsp_calls.col must be an integer from 1" },
    { "a list in place of an object", { "x", 1, 1, "incoming" }, "source.lsp_calls must be an object" },
    { "an unknown key", { path = "x", line = 1, col = 1, direction = "incoming", name = "f" },
      "source.lsp_calls has unknown key name" },
    { "a missing file", { path = work .. "/missing.lua", line = 1, col = 1, direction = "incoming" },
      "no such file: " .. work .. "/missing.lua" },
  }
  for _, case in ipairs(cases) do
    it("refuses " .. case[1], function()
      local out, err = resolve(case[2])
      assert.is_nil(out)
      assert.are.equal(case[3], err)
    end)
  end
end)

describe("edge list source", function()
  local function file_resolve(source, input)
    return sources.resolve(vim.tbl_extend("force", { kind = "flow", source = source }, input or {}), nil, cfg)
  end

  it("builds nodes in first-seen order from a CSV file", function()
    local path = write("edges.csv", { "parent,child,why", "a,b,calls", "b,c,", "a,c,imports" })
    local out, notes = file_resolve({ format = "csv", path = path, from = "parent", to = "child", label = "why" })
    assert.are.same({ "a", "b", "c" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
    assert.are.same({ "a>b calls", "a>c imports", "b>c" }, labels(out.flow))
    assert.are.same({ "source: " .. path .. " (3 rows)" }, notes)
  end)

  it("reads JSON with numeric node values", function()
    local path = work .. "/edges.json"
    assert(vim.fn.writefile({ '[{"f":1,"t":2},{"f":2,"t":1}]' }, path) == 0)
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t" })
    assert.are.same({ "1>2", "2>1" }, labels(out.flow))
  end)

  it("draws duplicate rows as one edge and says so", function()
    local path = write("dups.csv", { "f,t", "a,b", "a,b", "b,c" })
    local out, notes = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.same({ "a>b", "b>c" }, labels(out.flow))
    assert.are.equal("1 duplicate rows drawn as one edge", notes[2])
  end)

  it("replaces each byte of an overlong UTF-8 sequence with ?", function()
    local path = write("overlong.csv", { "f,t", "a\224\128\128b,c", "d\240\128\128\128e,c", "g\192\175h,c", "i\193\129j,c" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.same({ "a???b", "c", "d????e", "g??h", "i??j" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
  end)

  it("passes on the straps.tabular refusal for a missing file", function()
    local out, err = file_resolve({ format = "csv", path = work .. "/absent.csv", from = "f", to = "t" })
    assert.is_nil(out)
    local _, expected = require("straps.tabular").read({ format = "csv", path = work .. "/absent.csv" })
    assert.are.equal(expected, err)
  end)

  it("accepts exactly max_edges distinct edges and refuses one more", function()
    local lines = { "f,t,l" }
    for i = 1, cfg.max_edges do lines[#lines + 1] = "a,b,l" .. i end
    local out, err = file_resolve({ format = "csv", path = write("edges_at_cap.csv", lines), from = "f", to = "t", label = "l" })
    assert.is_not_nil(out, err)
    assert.are.equal(cfg.max_edges, #out.flow.edges)
    lines[#lines + 1] = "a,b,extra"
    out, err = file_resolve({ format = "csv", path = write("edges_over_cap.csv", lines), from = "f", to = "t", label = "l" })
    assert.is_nil(out)
    assert.are.equal(("the edge list has more than max_edges (%d) distinct edges"):format(cfg.max_edges), err)
  end)

  it("does not pause when called with a ctx outside a coroutine", function()
    local saved = sources.slice_ms
    sources.slice_ms = 0
    local ctx = { await = function() error("paused outside a coroutine") end }
    local ok, out = pcall(sources.resolve, { kind = "flow", source = { format = "csv", path = write("direct.csv", { "f,t", "a,b" }), from = "f", to = "t" } }, ctx, cfg)
    sources.slice_ms = saved
    assert.is_true(ok, out)
    assert.are.equal(1, #out.flow.edges)
  end)

  it("replaces format, C1 and bare combining characters and invalid bytes in a cell", function()
    local path = write("odd.csv", { "f,t", "x\226\128\139y\194\133z,\204\129b", "p,q\255r", "t\tu,v\127w" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.same({ "x y z", "b", "p", "q?r", "t u", "v w" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
  end)

  it("keeps a combining mark after a blank off the word before it", function()
    local path = write("mark_gap.csv", { "f,t", "a \204\129b,c" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.equal("a b", out.flow.nodes[1].label)
  end)

  it("counts a base character and its combining mark as one character", function()
    local word = string.rep("e\204\129", 70)
    local path = write("decomposed.csv", { "f,t", word .. ",b" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.equal(word, out.flow.nodes[1].label)
    path = write("decomposed_long.csv", { "f,t", string.rep("e\204\129", 80) .. ",b" })
    out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.matches("…$", out.flow.nodes[1].label)
  end)

  it("replaces only the invalid bytes and keeps valid characters", function()
    local path = write("mixed.csv", { "f,t", "café \255 naïve,b" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.equal("café ? naïve", out.flow.nodes[1].label)
  end)

  it("draws a node cell made only of invalid bytes as ?", function()
    local path = write("invalid_only.csv", { "f,t", "\255,b" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.equal("?", out.flow.nodes[1].label)
  end)

  it("draws no edge label for a label cell with no visible text", function()
    local path = write("blank_label.csv", { "f,t,l", "a,b,\226\128\139" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t", label = "l" })
    assert.is_nil(out.flow.edges[1].label)
  end)

  it("merges cells and edge labels that differ only in whitespace", function()
    local path = write("spaces.csv", { "f,t,l", "a, b,x", "b,c,", "a,b, x" })
    local out, notes = file_resolve({ format = "csv", path = path, from = "f", to = "t", label = "l" })
    assert.are.same({ "a", "b", "c" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
    assert.are.same({ "a>b x", "b>c" }, labels(out.flow))
    assert.truthy(table.concat(notes, "; "):find("1 duplicate rows drawn as one edge", 1, true))
  end)

  it("makes a JSON number and the equal string one node", function()
    local path = write("mixed_types.json", { '[{"f":1,"t":"1"},{"f":"1","t":2}]' })
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t" })
    assert.are.equal(2, #out.flow.nodes)
    assert.are.same({ "1>1", "1>2" }, labels(out.flow))
  end)

  it("refuses an edge list with more distinct nodes than max_nodes", function()
    local lines = { "f,t" }
    for i = 1, cfg.max_nodes do lines[#lines + 1] = "s" .. i .. ",hub" end
    local out, err = file_resolve({ format = "csv", path = write("hub.csv", lines), from = "f", to = "t" })
    assert.is_nil(out)
    assert.are.equal(("the edge list has more than max_nodes (%d) distinct nodes"):format(cfg.max_nodes), err)
  end)

  it("refuses a node cell with no visible text", function()
    for _, cell in ipairs({ "\194\160", " ", "\226\128\139" }) do
      local path = write("blank_" .. #cell .. ".csv", { "f,t", cell .. ",b" })
      local out, err = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
      assert.is_nil(out)
      assert.are.equal("row 1 column f must hold visible text", err)
    end
  end)

  it("refuses a label cell holding a JSON integer the decoder cannot keep exact", function()
    local path = work .. "/inexact_label.json"
    assert(vim.fn.writefile({ '[{"f":"a","t":"b","l":9007199254740993}]' }, path) == 0)
    local out, err = file_resolve({ format = "json", path = path, from = "f", to = "t", label = "l" })
    assert.is_nil(out)
    assert.are.equal("row 1 column l holds a number that cannot be kept exact; write it as a string", err)
  end)

  it("refuses a JSON integer the decoder cannot keep exact, and an infinite number", function()
    for _, text in ipairs({ '[{"f":9007199254740993,"t":1}]', '[{"f":1e400,"t":1}]' }) do
      local path = work .. "/inexact_" .. #text .. ".json"
      assert(vim.fn.writefile({ text }, path) == 0)
      local out, err = file_resolve({ format = "json", path = path, from = "f", to = "t" })
      assert.is_nil(out)
      assert.are.equal("row 1 column f holds a number that cannot be kept exact; write it as a string", err)
    end
  end)

  it("writes number and boolean labels as text", function()
    local path = work .. "/typed_labels.json"
    assert(vim.fn.writefile({ '[{"f":"a","t":"b","l":2.5},{"f":"b","t":"c","l":true}]' }, path) == 0)
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t", label = "l" })
    assert.are.same({ "a>b 2.5", "b>c true" }, labels(out.flow))
  end)

  it("refuses a label column the source does not have, and a label that names no column", function()
    local path = write("cols2.csv", { "f,t", "a,b" })
    local out, err = file_resolve({ format = "csv", path = path, from = "f", to = "t", label = "l" })
    assert.is_nil(out)
    assert.are.equal('source has no column "l"', err)
    out, err = file_resolve({ format = "csv", path = path, from = "f", to = "t", label = 3 })
    assert.is_nil(out)
    assert.are.equal("source.label must name a column", err)
  end)

  it("names a buffer source and its range in the note", function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "noise", "f,t", "x,y" })
    local _, notes = file_resolve({ format = "csv", bufnr = buf, start_line = 2, from = "f", to = "t" })
    assert.matches(":2%-3 %(1 rows%)$", notes[1])
  end)

  it("refuses an empty list and a non-object source", function()
    local out, err = file_resolve({})
    assert.is_nil(out)
    assert.are.equal("source.from must name a column", err)
    out, err = sources.resolve({ kind = "flow", source = { 1 } }, nil, cfg)
    assert.is_nil(out)
    assert.are.equal("source must be an object", err)
  end)

  it("writes a JSON integer from 1e15 up to 2^53 with every digit, matching the same string", function()
    local path = work .. "/round_ids.json"
    assert(vim.fn.writefile({ '[{"f":1000000000000000,"t":"1000000000000000"},{"f":4503599627370496,"t":"x"}]' }, path) == 0)
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t" })
    assert.are.same({ "1000000000000000", "4503599627370496", "x" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
  end)

  it("keeps every digit of a large JSON number id", function()
    local path = work .. "/big_ids.json"
    assert(vim.fn.writefile({ '[{"f":123456789012341,"t":123456789012342},{"f":0.1,"t":2.5},{"f":0.30000000000000004,"t":0.3}]' }, path) == 0)
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t" })
    assert.are.same({ "123456789012341", "123456789012342", "0.1", "2.5", "0.30000000000000004", "0.3" },
      vim.tbl_map(function(n) return n.label end, out.flow.nodes))
  end)

  it("refuses a column that the source does not have", function()
    local path = write("cols.csv", { "f,t", "a,b" })
    local out, err = file_resolve({ format = "csv", path = path, from = "f", to = "c" })
    assert.is_nil(out)
    assert.are.equal('source has no column "c"', err)
  end)

  it("keeps two edges whose long labels cut to the same text", function()
    local long = string.rep("word ", 30)
    local path = write("cutlabels.csv", { "f,t,l", "a,b," .. long .. "one", "a,b," .. long .. "two" })
    local out, notes = file_resolve({ format = "csv", path = path, from = "f", to = "t", label = "l" })
    assert.are.equal(2, #out.flow.edges)
    assert.is_nil(notes[2])
  end)

  it("merges long multibyte cells that differ only in whitespace", function()
    local long = string.rep("界", 1500)
    local path = write("long_cjk.csv", { "f,t", long .. ",b", long .. " ,b" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.equal(2, #out.flow.nodes)
    assert.are.equal(1, #out.flow.edges)
  end)

  it("draws no label for an array or object cell and refuses one as a node", function()
    local path = write("structured.json", { '[{"f":"a","t":"b","l":[1]},{"f":"b","t":"c","l":{"k":1}}]' })
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t", label = "l" })
    assert.is_nil(out.flow.edges[1].label)
    assert.is_nil(out.flow.edges[2].label)
    for _, cell in ipairs({ "[1]", '{"k":1}', "null" }) do
      local bad = write("bad_node_" .. #cell .. ".json", { '[{"f":' .. cell .. ',"t":"b"}]' })
      local none, err = file_resolve({ format = "json", path = bad, from = "f", to = "t" })
      assert.is_nil(none)
      assert.are.equal("row 1 column f must hold visible text", err)
    end
  end)

  it("draws a NUL byte in a node or label cell as ?", function()
    local path = write("nul_cells.json", { '[{"f":"a\\u0000b","t":"c","l":"x\\u0000y"}]' })
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t", label = "l" })
    assert.are.same({ "a?b>c x?y" }, labels(out.flow))
  end)

  it("keeps long cells apart when they differ after the first 4096 characters", function()
    local head = string.rep("x", 4100)
    local path = write("long_tail.csv", { "f,t", head .. "a,z", head .. "b,z" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.equal(3, #out.flow.nodes)
  end)

  it("keeps the label of a cell with more leading blanks than the label holds", function()
    local pad = string.rep(" ", 80)
    local path = write("lead_blank.json", { vim.json.encode({
      { f = pad .. "abc", t = pad .. "xyz", l = string.rep(" ", 100) .. "why" }, { f = "abc", t = "xyz", l = "" },
    }) })
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t", label = "l" })
    assert.are.same({ "abc", "xyz" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
    assert.are.same({ "abc>xyz", "abc>xyz why" }, labels(out.flow))
  end)

  it("does not cut a short label followed by trailing blanks", function()
    local path = write("trail_blank.csv", { "f,t", "abc" .. string.rep(" ", 100) .. ",a" .. string.rep(" ", 100) })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.are.same({ "abc", "a" }, vim.tbl_map(function(n) return n.label end, out.flow.nodes))
  end)

  it("draws each byte of an encoded surrogate, a lead byte above F4 and a 5-byte sequence as ?", function()
    local cells = { "a\237\160\128b", "a\245\128\128\128b", "a\248\136\128\128\128b", "\244\144\128\128" }
    local lines = { "f,t" }
    for i, cell in ipairs(cells) do lines[#lines + 1] = cell .. ",t" .. i end
    local out = file_resolve({ format = "csv", path = write("invalid_utf8.csv", lines), from = "f", to = "t" })
    local got = {}
    for _, n in ipairs(out.flow.nodes) do if not n.label:find("^t%d$") then got[#got + 1] = n.label end end
    assert.are.same({ "a???b", "a????b", "a?????b", "????" }, got)
  end)

  it("keeps 8 combining marks per character and cleans a 1 MB run of marks within a second", function()
    local mark = "\204\129"
    local path = write("marks_run.csv", { "f,t", string.rep("x", 100) .. string.rep(mark, 500000) .. ",a" .. string.rep(mark, 12) })
    local start = vim.uv.hrtime()
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 1000)
    assert.are.equal("a" .. string.rep(mark, 8), out.flow.nodes[2].label)
  end)

  it("reads 9990 rows of multibyte labels within a second and refuses past max_edges early", function()
    local cyr = ""
    for c = 0x0410, 0x043F do cyr = cyr .. vim.fn.nr2char(c) end
    local same, distinct = { "f,t,l" }, { "f,t,l" }
    for i = 1, 9990 do
      same[#same + 1] = "a,b," .. cyr
      distinct[#distinct + 1] = "a,b," .. cyr .. i
    end
    local start = vim.uv.hrtime()
    local out = file_resolve({ format = "csv", path = write("rows_same.csv", same), from = "f", to = "t", label = "l" })
    assert.are.equal(1, #out.flow.edges)
    local none, err = file_resolve({ format = "csv", path = write("rows_distinct.csv", distinct), from = "f", to = "t", label = "l" })
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 1000)
    assert.is_nil(none)
    assert.are.equal(("the edge list has more than max_edges (%d) distinct edges"):format(cfg.max_edges), err)
  end)

  it("classifies each distinct character once across the cells of a source", function()
    local pool = {}
    for c = 0x4E00, 0x4E00 + 3000 do pool[#pool + 1] = vim.fn.nr2char(c) end
    local lines = { "f,t,l" }
    for r = 1, 87 do
      local cell = {}
      for k = 1, 4000 do cell[k] = pool[((r * 37 + k) % #pool) + 1] end
      lines[#lines + 1] = "a" .. (r % 12) .. ",b," .. table.concat(cell)
    end
    local path = write("ideographs.csv", lines)
    local normalize = require("straps_diagrams.normalize")
    local blank, calls = normalize.blank, 0
    normalize.blank = function(s) calls = calls + 1; return blank(s) end
    local ok, out, err = pcall(file_resolve, { format = "csv", path = path, from = "f", to = "t", label = "l" })
    normalize.blank = blank
    assert.is_true(ok, out)
    assert.is_not_nil(out, err)
    assert.are.equal(87, #out.flow.edges)
    assert.is_true(calls <= #pool, tostring(calls))
  end)

  it("pauses for the event loop while it cleans and fits labels", function()
    local function cell(seed)
      local t = {}
      for k = 1, 80 do t[k] = vim.fn.nr2char(0x4E00 + (seed * 131 + k) % 20000) .. string.rep("\204\129", 8) end
      return table.concat(t)
    end
    local lines = { "f,t,l" }
    for i = 1, 12 do lines[#lines + 1] = cell(1000 + i) .. "," .. cell(2000 + i) .. "," .. cell(i) end
    local path = write("marked_labels.csv", lines)
    local start = vim.uv.hrtime()
    local out, err, longest = longest_block(function(ctx)
      return sources.resolve({ kind = "flow", source = { format = "csv", path = path, from = "f", to = "t", label = "l" } }, ctx, cfg)
    end)
    local total = (vim.uv.hrtime() - start) / 1e6
    assert.is_not_nil(out, err)
    assert.are.equal(12, #out.flow.edges)
    assert.is_true(total > 300, ("total %.0f ms"):format(total))
    assert.is_true(longest < 250, ("longest block %.0f ms of %.0f ms"):format(longest, total))
  end)

  it("stops with cancelled when the turn is cancelled during a pause", function()
    local lines = { "f,t" }
    for i = 1, 3000 do lines[#lines + 1] = "a" .. (i % 40) .. ",b" .. (i % 37) end
    local path = write("cancel_rows.csv", lines)
    local saved = sources.slice_ms
    sources.slice_ms = 0
    local out, err = drive(function(ctx)
      ctx.cancelled = function() return true end
      return sources.resolve({ kind = "flow", source = { format = "csv", path = path, from = "f", to = "t" } }, ctx, cfg)
    end)
    sources.slice_ms = saved
    assert.is_nil(out)
    assert.are.equal("cancelled", err)
  end)

  it("cleans labels that differ only in blanks once per edge", function()
    local wide = string.rep("漢", 80)
    local blanks = { " ", "\t" }
    local lines = { "f,t,l" }
    for i = 1, 3000 do
      local pad = {}
      for b = 0, 11 do pad[#pad + 1] = blanks[(math.floor(i / 2 ^ b) % 2) + 1] end
      lines[#lines + 1] = "a,b," .. wide .. table.concat(pad) .. "x"
    end
    local start = vim.uv.hrtime()
    local out = file_resolve({ format = "csv", path = write("blank_variants.csv", lines), from = "f", to = "t", label = "l" })
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 1000)
    assert.are.equal(1, #out.flow.edges)
  end)

  it("cleans a 900000-byte cell of invalid bytes within a second", function()
    local path = write("invalid_huge.csv", { "f,t", string.rep("\255", 900000) .. ",b" })
    local start = vim.uv.hrtime()
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.matches("…$", out.flow.nodes[1].label)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 1000)
  end)

  it("turns boolean node cells into text", function()
    local path = write("bools.json", { '[{"f":true,"t":false}]' })
    local out = file_resolve({ format = "json", path = path, from = "f", to = "t" })
    assert.are.same({ "true>false" }, labels(out.flow))
  end)

  it("cuts a very long cell before fitting it", function()
    local path = write("huge.csv", { "f,t", string.rep("x", 200000) .. ",b" })
    local start = vim.uv.hrtime()
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.matches("…$", out.flow.nodes[1].label)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 1000)
  end)

  it("reads a buffer line range", function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "noise", "f,t", "x,y" })
    local out = file_resolve({ format = "csv", bufnr = buf, start_line = 2, from = "f", to = "t" })
    assert.are.same({ "x>y" }, labels(out.flow))
  end)

  it("truncates a label that would not fit", function()
    local path = write("long.csv", { "f,t", string.rep("word ", 30) .. ",b" })
    local out = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    local label = out.flow.nodes[1].label
    assert.matches("…$", label)
    assert.is_true(#require("straps_diagrams.normalize").wrap(label, cfg.label_width) <= cfg.label_lines)
  end)

  local cases = {
    { "flow and source together", { format = "csv", path = "x", from = "a", to = "b" }, { flow = { nodes = {} } },
      "a flow diagram takes flow or source, not both" },
    { "source on a sequence diagram", { format = "csv", path = "x", from = "a", to = "b" }, { kind = "sequence" },
      "source is only supported for flow diagrams" },
    { "a missing to column name", { format = "csv", path = "x", from = "a" }, nil, "source.to must name a column" },
    { "an unknown key", { format = "csv", path = "x", from = "a", to = "b", weight = "w" }, nil,
      "source has unknown key weight" },
    { "lsp_calls with other keys", { lsp_calls = {}, format = "csv" }, nil, "source.lsp_calls must be the only key in source" },
  }
  for _, case in ipairs(cases) do
    it("refuses " .. case[1], function()
      local out, err = file_resolve(case[2], case[3])
      assert.is_nil(out)
      assert.are.equal(case[4], err)
    end)
  end

  it("refuses a row whose from cell is empty", function()
    local path = write("gap.csv", { "f,t", ",b" })
    local out, err = file_resolve({ format = "csv", path = path, from = "f", to = "t" })
    assert.is_nil(out)
    assert.are.equal("row 1 column f must hold visible text", err)
  end)

  it("draws through show_diagram with the source note", function()
    local path = write("tool.csv", { "f,t", "a,b" })
    local msg = diagrams.show_diagram({ kind = "flow", source = { format = "csv", path = path, from = "f", to = "t" } }, nil)
    assert.matches("^opened a flow diagram %(2 nodes, 1 edges", msg)
    assert.matches("; source: " .. vim.pesc(path) .. " %(1 rows%)", msg)
  end)
end)

describe("edge-list source without straps.tabular", function()
  it("refuses when straps.tabular fails to load and leaves no failed entry in package.loaded", function()
    local saved = package.loaded["straps.tabular"]
    package.loaded["straps.tabular"] = nil
    package.preload["straps.tabular"] = function() error("boom", 0) end
    local ok, out, err = pcall(sources.resolve, { kind = "flow", source = { format = "csv", path = "x.csv", from = "a", to = "b" } }, nil, cfg)
    local left = package.loaded["straps.tabular"]
    package.preload["straps.tabular"] = nil
    package.loaded["straps.tabular"] = saved
    assert(ok, out)
    assert.is_nil(left)
    assert.is_nil(out)
    assert.are.equal("file sources require a straps revision with straps.tabular", err)
  end)
end)
