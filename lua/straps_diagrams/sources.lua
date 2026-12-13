local M = {}

local uv = vim.uv or vim.loop
M.request_timeout_ms = 5000
M.slice_ms = 20
local CLIENT_WAIT_MS = 1000
local LSP_KEYS = { path = true, line = true, col = true, direction = true, depth = true }
local FILE_KEYS = { format = true, path = true, bufnr = true, start_line = true, end_line = true,
  from = true, to = true, label = true }

local function integer_in(v, low, high)
  return type(v) == "number" and v % 1 == 0 and v >= low and v <= high
end

local function decode(text, i)
  local b = text:byte(i)
  if b == 0 then return nil, i + 1 end
  if b < 0x80 then return text:sub(i, i), i + 1 end
  local len, lo, hi
  if b >= 0xC2 and b <= 0xDF then len, lo, hi = 2, 0x80, 0xBF
  elseif b == 0xE0 then len, lo, hi = 3, 0xA0, 0xBF
  elseif (b >= 0xE1 and b <= 0xEC) or b == 0xEE or b == 0xEF then len, lo, hi = 3, 0x80, 0xBF
  elseif b == 0xED then len, lo, hi = 3, 0x80, 0x9F
  elseif b == 0xF0 then len, lo, hi = 4, 0x90, 0xBF
  elseif b >= 0xF1 and b <= 0xF3 then len, lo, hi = 4, 0x80, 0xBF
  elseif b == 0xF4 then len, lo, hi = 4, 0x80, 0x8F
  else return nil, i + 1 end
  local second = text:byte(i + 1)
  if not second or second < lo or second > hi then return nil, i + 1 end
  for k = 2, len - 1 do
    local c = text:byte(i + k)
    if not c or c < 0x80 or c > 0xBF then return nil, i + 1 end
  end
  return text:sub(i, i + len - 1), i + len
end

local function valid_utf8(text)
  local i = 1
  while i <= #text do
    local ch
    ch, i = decode(text, i)
    if not ch then return false end
  end
  return true
end

local function number_text(v)
  if v % 1 == 0 and math.abs(v) < 2 ^ 53 then return ("%d"):format(v) end
  local s = ("%.15g"):format(v)
  if tonumber(s) ~= v then s = ("%.17g"):format(v) end
  return s
end

local MAX_MARKS = 8

local kinds, kind_count = {}, 0

local function clean(text, limit)
  local normalize = require("straps_diagrams.normalize")
  local function kind(ch)
    if #ch == 1 then
      local b = ch:byte()
      return (b > 32 and b ~= 127) and "visible" or "hidden"
    end
    if kinds[ch] == nil then
      kind_count = kind_count + 1
      if kind_count > 65536 then kinds, kind_count = {}, 1 end
      local w = vim.api.nvim_strwidth(ch)
      if normalize.has_control(ch) or normalize.blank(ch) then
        kinds[ch] = "hidden"
      elseif vim.api.nvim_strwidth(" " .. ch) == 1 then
        kinds[ch] = "mark"
      elseif w ~= 1 and w ~= 2 then
        kinds[ch] = "hidden"
      else
        kinds[ch] = "visible"
      end
    end
    return kinds[ch]
  end
  local out, n, gap, i, cut, marks = {}, 0, false, 1, false, 0
  while i <= #text do
    local ch
    ch, i = decode(text, i)
    local k = ch and kind(ch) or "visible"
    ch = ch or "?"
    if k == "mark" and n > 0 and not gap then
      if marks < MAX_MARKS then
        out[#out] = out[#out] .. ch
        marks = marks + 1
      end
    elseif k ~= "visible" then
      gap = n > 0
    else
      local step = gap and 2 or 1
      if n + step > limit then cut = true; break end
      if gap then out[#out + 1] = " " end
      out[#out + 1] = ch
      n, gap, marks = n + step, false, 0
    end
  end
  if n == 0 then return nil end
  return table.concat(out), cut
end

local function fit(text, config)
  local normalize = require("straps_diagrams.normalize")
  local cut
  text, cut = clean(tostring(text), config.label_width * config.label_lines)
  if not text then return nil end
  if not cut and #normalize.wrap(text, config.label_width) <= config.label_lines then return text end
  local n = vim.fn.strchars(text, 1)
  while n > 1 do
    n = n - 1
    local candidate = vim.fn.strcharpart(text, 0, n, 1) .. "…"
    if #normalize.wrap(candidate, config.label_width) <= config.label_lines then return candidate end
  end
  return "…"
end

local function loaded_buf(path)
  local real = (vim.uv or vim.loop).fs_realpath(vim.fs.normalize(path, { expand_env = false }))
  if not real then return nil, "no such file: " .. path end
  local buf = require("straps_diagrams.refs").loaded_buffer(real)
  if not buf then return nil, path .. " is not open in a buffer; open it in Neovim first" end
  return buf
end

local function wait_client(ctx, buf)
  return ctx.await(function(resolve)
    local start = uv.now()
    local function poll()
      local live = 0
      for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
        if not client:is_stopped() then
          live = live + 1
          if client.server_capabilities and client.server_capabilities.callHierarchyProvider then
            resolve(client, live)
            return
          end
        end
      end
      if uv.now() - start >= CLIENT_WAIT_MS then resolve(nil, live); return end
      vim.defer_fn(poll, 50)
    end
    poll()
  end)
end

local function cancelled(ctx)
  return type(ctx.cancelled) == "function" and ctx.cancelled() == true
end

local function pacer(ctx)
  if type(ctx) ~= "table" or type(ctx.await) ~= "function" or not coroutine.running() then
    return function() return true end
  end
  local last = vim.uv.hrtime()
  return function()
    if (vim.uv.hrtime() - last) / 1e6 < M.slice_ms then return true end
    ctx.await(function(resume) vim.defer_fn(resume, 0) end)
    last = vim.uv.hrtime()
    return not cancelled(ctx)
  end
end

local function escape(s)
  return (s:gsub("[%z\1-\31\127]", function(c) return ("\\x%02X"):format(c:byte()) end)
    :gsub("\194([\128-\159])", function(c) return ("\\xC2\\x%02X"):format(c:byte()) end))
end

local watches = 0
local STOPPED = "stopped: the buffer was unloaded or its language server detached"

local function watch(client, buf, stop)
  watches = watches + 1
  local group = vim.api.nvim_create_augroup("straps_diagrams_request_" .. watches, { clear = true })
  vim.api.nvim_create_autocmd("LspDetach", { group = group, buffer = buf, callback = function(ev)
    if ev.data and ev.data.client_id == client.id then stop(STOPPED) end
  end })

  return function() pcall(vim.api.nvim_del_augroup_by_id, group) end
end

local function request(ctx, client, buf, method, params)
  local result, err = ctx.await(function(resolve)
    local done, id, unwatch = false, nil, nil
    local function finish(a, b)
      if done then return end
      done = true
      if unwatch then unwatch() end
      resolve(a, b)
    end
    local function abandon()
      if id and not done then pcall(client.cancel_request, client, id) end
    end
    if type(ctx.on_cancel) == "function" then ctx.on_cancel(function() abandon(); finish(nil, "cancelled") end) end
    vim.defer_fn(function() abandon(); finish(nil, "timed out") end, M.request_timeout_ms)
    local ok, sent, request_id = pcall(client.request, client, method, params, function(e, r)
      if e then finish(nil, escape(tostring(e.message or e))) else finish(r == nil and {} or r) end
    end, buf)
    if not ok or not sent then finish(nil, "request failed") else id = request_id end
    if not done then unwatch = watch(client, buf, function(why) abandon(); finish(nil, why) end) end
  end)
  if cancelled(ctx) then return nil, "cancelled" end
  if result == nil and err == nil then return nil, "cancelled" end
  if result ~= nil and type(result) ~= "table" then return nil, "returned a malformed result" end
  return result, err
end

local function item_pos(item)
  for _, key in ipairs({ "selectionRange", "range" }) do
    local r = item[key]
    if type(r) == "table" and type(r.start) == "table" and integer_in(r.start.line, 0, 2147483646)
      and integer_in(r.start.character, 0, 2147483647) then
      return r.start
    end
  end
end

local function usable(item)
  return type(item) == "table" and type(item.uri) == "string" and item_pos(item) ~= nil
end

local function item_key(item)
  local pos = item_pos(item)
  return ("%s\0%d\0%d"):format(item.uri, pos.line, pos.character)
end

local function item_ref(item)
  if not item.uri:find("^file:") then return nil end
  local ok, path = pcall(vim.uri_to_fname, item.uri)
  if not ok or type(path) ~= "string" or path == "" or not valid_utf8(path)
    or require("straps_diagrams.normalize").has_control(path) then
    return nil
  end
  return { path = path, line = item_pos(item).line + 1 }
end

local function validate_lsp(s)
  if type(s) ~= "table" or vim.islist(s) then return nil, "source.lsp_calls must be an object" end
  for key in pairs(s) do
    if not LSP_KEYS[key] then return nil, "source.lsp_calls has unknown key " .. tostring(key) end
  end
  if type(s.path) ~= "string" or s.path == "" or s.path:find("[%z\n\r]") then
    return nil, "source.lsp_calls.path must be a non-empty single-line string"
  end
  if not integer_in(s.line, 1, 2147483647) then return nil, "source.lsp_calls.line must be an integer from 1" end
  if not integer_in(s.col, 1, 2147483647) then return nil, "source.lsp_calls.col must be an integer from 1" end
  if s.direction ~= "incoming" and s.direction ~= "outgoing" then
    return nil, 'source.lsp_calls.direction must be "incoming" or "outgoing"'
  end
  if s.depth ~= nil and not integer_in(s.depth, 1, 6) then return nil, "source.lsp_calls.depth must be an integer from 1 to 6" end
  return true
end

function M.lsp_calls(s, ctx, config)
  local ok, err = validate_lsp(s)
  if not ok then return nil, err end
  if type(ctx) ~= "table" or type(ctx.await) ~= "function" then
    return nil, "lsp_calls requires an asynchronous Straps context"
  end
  local depth = s.depth or 2
  local buf, load_err = loaded_buf(s.path)
  if not buf then return nil, load_err end
  local client, attached = wait_client(ctx, buf)
  if cancelled(ctx) then return nil, "cancelled" end
  if not client then
    if attached == 0 then return nil, "no LSP client attached to " .. s.path .. " yet; if a server is starting, retry in a few seconds" end
    return nil, "no attached LSP server supports call hierarchy"
  end
  local line = vim.api.nvim_buf_get_lines(buf, s.line - 1, s.line, false)[1]
  if not line then return nil, ("%s has no line %d"):format(s.path, s.line) end
  local col0 = math.min(s.col - 1, #line)
  local character = vim.str_utfindex(line, client.offset_encoding or "utf-16", col0, false)
  local roots, rerr = request(ctx, client, buf, "textDocument/prepareCallHierarchy", {
    textDocument = { uri = vim.uri_from_bufnr(buf) },
    position = { line = s.line - 1, character = character },
  })
  if not roots then return nil, rerr == "cancelled" and rerr or ("prepareCallHierarchy " .. rerr) end

  local nodes, edges, by_key, names = {}, {}, {}, {}
  local skipped = 0
  local truncated = false
  local function node_for(item)
    local key = item_key(item)
    if by_key[key] then return by_key[key], false end
    if #nodes >= config.max_nodes then truncated = true; return nil end
    local node = { id = "c" .. (#nodes + 1), name = type(item.name) == "string" and fit(item.name, config) or "?", ref = item_ref(item), item = item }
    nodes[#nodes + 1] = node
    by_key[key] = node
    names[node.name] = (names[node.name] or 0) + 1
    return node, true
  end
  local frontier = {}
  for _, item in ipairs(roots) do
    if usable(item) then
      local node = node_for(item)
      if node then frontier[#frontier + 1] = node end
    end
  end
  if #nodes == 0 then return nil, ("no callable symbol at %s:%d:%d"):format(s.path, s.line, s.col) end
  local method = s.direction == "incoming" and "callHierarchy/incomingCalls" or "callHierarchy/outgoingCalls"
  local edge_at = {}
  local pace = pacer(ctx)
  for _ = 1, depth do
    local next_frontier = {}
    for _, node in ipairs(frontier) do
      local calls, cerr = request(ctx, client, buf, method, { item = node.item })
      if not calls then return nil, cerr == "cancelled" and cerr or (method .. " " .. cerr) end
      for _, call in ipairs(calls) do
        if not pace() then return nil, "cancelled" end
        local other_item
        if type(call) == "table" then
          if s.direction == "incoming" then other_item = call.from else other_item = call.to end
        end
        if usable(other_item) then
          local existing = by_key[item_key(other_item)]
          local ekey
          if existing then
            ekey = s.direction == "incoming" and (existing.id .. "\0" .. node.id) or (node.id .. "\0" .. existing.id)
          end
          local count = type(call.fromRanges) == "table" and #call.fromRanges or 0
          if ekey and edge_at[ekey] then
            local edge = edge_at[ekey]
            edge.count = edge.count + count
            edge.label = edge.count > 1 and ("×%d"):format(edge.count) or nil
          elseif #edges >= config.max_edges then
            truncated = true
            skipped = skipped + 1
          else
            local other, fresh = node_for(other_item)
            if not other then
              skipped = skipped + 1
            else
              if fresh then next_frontier[#next_frontier + 1] = other end
              local from, to = node, other
              if s.direction == "incoming" then from, to = other, node end
              local edge = { from = from.id, to = to.id, count = count, label = count > 1 and ("×%d"):format(count) or nil }
              edges[#edges + 1] = edge
              edge_at[from.id .. "\0" .. to.id] = edge
            end
          end
        end
      end
    end
    frontier = next_frontier
    if #frontier == 0 then break end
  end

  local flow_nodes = {}
  for i, node in ipairs(nodes) do
    if not pace() then return nil, "cancelled" end
    local label = node.name
    if names[node.name] > 1 and node.ref then
      label = ("%s (%s:%d)"):format(node.name, vim.fn.fnamemodify(node.ref.path, ":~:."), node.ref.line)
    end
    flow_nodes[i] = { id = node.id, label = fit(label, config) or "?", ref = node.ref }
  end
  local notes = { ("source: lsp call hierarchy (%s, depth %d)"):format(s.direction, depth) }
  if truncated then
    notes[#notes + 1] = ("truncated at max_nodes %d or max_edges %d, %d calls not drawn")
      :format(config.max_nodes, config.max_edges, skipped)
  end
  for _, edge in ipairs(edges) do edge.count = nil end
  return { nodes = flow_nodes, edges = edges }, notes
end

local KEY_CHARS = 4096

local function cell_key(value)
  local key, cut = clean(value, KEY_CHARS)
  if key and cut then return key .. "\0" .. value end
  return key
end

function M.file_edges(s, config, ctx)
  local pace = pacer(ctx)
  local tabular_ok, tabular = pcall(require, "straps.tabular")
  if not tabular_ok then
    package.loaded["straps.tabular"] = nil
    return nil, "file sources require a straps revision with straps.tabular"
  end
  for key in pairs(s) do
    if not FILE_KEYS[key] then return nil, "source has unknown key " .. tostring(key) end
  end
  for _, key in ipairs({ "from", "to" }) do
    if not tabular.column_name(s[key]) then return nil, "source." .. key .. " must name a column" end
  end
  if s.label ~= nil and not tabular.column_name(s.label) then return nil, "source.label must name a column" end
  local rows, origin, columns = tabular.read(s)
  if not rows then return nil, origin end
  for _, key in ipairs({ "from", "to", "label" }) do
    if s[key] ~= nil and not vim.tbl_contains(columns, s[key]) then
      return nil, ("source has no column %s"):format(vim.inspect(s[key]))
    end
  end
  local nodes, by_value, edges, seen, merged = {}, {}, {}, {}, 0
  local function cell_text(value, i, column)
    if type(value) == "number" then
      if value ~= value or math.abs(value) == math.huge or (value % 1 == 0 and math.abs(value) >= 2 ^ 53) then
        return nil, ("row %d column %s holds a number that cannot be kept exact; write it as a string"):format(i, column)
      end
      return number_text(value)
    end
    if type(value) == "boolean" then return tostring(value) end
    return value
  end
  local keys, labels = {}, {}
  local function key_of(value)
    if keys[value] == nil then keys[value] = cell_key(value) or false end
    return keys[value] or nil
  end
  local function label_of(value)
    if labels[value] == nil then labels[value] = fit(value, config) or false end
    return labels[value] or nil
  end
  local function node(value, i, column)
    local err
    value, err = cell_text(value, i, column)
    if value == nil and err then return nil, err end
    local key = type(value) == "string" and key_of(value) or nil
    if not key then
      return nil, ("row %d column %s must hold visible text"):format(i, column)
    end
    if by_value[key] then return by_value[key] end
    if #nodes >= config.max_nodes then
      return nil, ("the edge list has more than max_nodes (%d) distinct nodes"):format(config.max_nodes)
    end
    local id = "n" .. (#nodes + 1)
    nodes[#nodes + 1] = { id = id, label = label_of(value) }
    by_value[key] = id
    return id
  end
  for i, row in ipairs(rows) do
    if not pace() then return nil, "cancelled" end
    local from, err = node(row[s.from], i, s.from)
    if not from then return nil, err end
    local to
    to, err = node(row[s.to], i, s.to)
    if not to then return nil, err end
    local edge, label, raw = { from = from, to = to }, nil, ""
    if s.label ~= nil then
      local lerr
      label, lerr = cell_text(row[s.label], i, s.label)
      if label == nil and lerr then return nil, lerr end
      raw = type(label) == "string" and key_of(label) or ""
    end
    local key = from .. "\0" .. to .. "\0" .. raw
    if seen[key] then
      merged = merged + 1
    else
      if #edges >= config.max_edges then
        return nil, ("the edge list has more than max_edges (%d) distinct edges"):format(config.max_edges)
      end
      if raw ~= "" then edge.label = label_of(label) end
      seen[key] = true
      edges[#edges + 1] = edge
    end
  end
  local notes = { ("source: %s (%d rows)"):format(origin, #rows) }
  if merged > 0 then notes[#notes + 1] = ("%d duplicate rows drawn as one edge"):format(merged) end
  return { nodes = nodes, edges = edges }, notes
end

function M.resolve(input, ctx, config)
  if input.source == nil then return input, {} end
  if input.kind ~= "flow" then return nil, "source is only supported for flow diagrams" end
  if input.flow ~= nil then return nil, "a flow diagram takes flow or source, not both" end
  local s = input.source
  if type(s) ~= "table" or (vim.islist(s) and next(s) ~= nil) then return nil, "source must be an object" end
  local flow, notes
  if s.lsp_calls ~= nil then
    if next(s, nil) ~= "lsp_calls" or next(s, "lsp_calls") ~= nil then
      return nil, "source.lsp_calls must be the only key in source"
    end
    flow, notes = M.lsp_calls(s.lsp_calls, ctx, config)
  else
    flow, notes = M.file_edges(s, config, ctx)
  end
  if not flow then return nil, notes end
  local out = {}
  for k, v in pairs(input) do
    if k ~= "source" then out[k] = v end
  end
  out.flow = flow
  return out, notes
end

return M
