local M = {}

local function check(ok, msg)
  if not ok then error(msg, 0) end
end

M.NAMESPACE = "straps_diagrams"
M.INSPECTION_NAMESPACE = "straps_diagrams_inspection"
M.FILETYPE = "strapsdiagram"
M.HISTORY_LIMIT = 20

local api = vim.api
local diagrams = {}
local history = {}

function M.define_highlights()
  api.nvim_set_hl(0, "StrapsDiagramBox", { default = true, link = "Function" })
  api.nvim_set_hl(0, "StrapsDiagramEdge", { default = true, link = "Comment" })
  api.nvim_set_hl(0, "StrapsDiagramArrow", { default = true, link = "Special" })
  api.nvim_set_hl(0, "StrapsDiagramRef", { default = true, link = "Underlined" })
end

function M.text_width(win)
  if not win or not api.nvim_win_is_valid(win) then return nil end
  local info = vim.fn.getwininfo(win)[1]
  return info.width - info.textoff
end

local function single_line(value)
  return type(value) == "string" and not value:find("[%z\r\n]")
end

local function integer(value)
  return type(value) == "number" and value >= 0 and value < math.huge and value % 1 == 0
end

local function byte_boundary(line, col)
  local byte = line:byte(col + 1)
  return not byte or byte < 128 or byte >= 192
end

local function valid_range(entry, lines)
  if type(entry) ~= "table" or not integer(entry.row) then return false end
  local line = lines[entry.row + 1]
  local a, b = entry.col_start, entry.col_end
  return line and integer(a) and integer(b) and a < b and b <= #line
    and byte_boundary(line, a) and byte_boundary(line, b)
end

local function valid_ref(ref)
  return ref == nil or (type(ref) == "table" and single_line(ref.path) and ref.path:sub(1, 1) == "/"
    and integer(ref.line) and ref.line >= 1)
end

local function candidate(rendered, opts)
  check(type(rendered) == "table" and vim.islist(rendered.lines), "diagram lines must be an array")
  check(#rendered.lines > 0, "diagram lines must not be empty")
  for i, line in ipairs(rendered.lines) do check(single_line(line), ("invalid diagram line %d"):format(i)) end
  check(vim.islist(rendered.spans), "diagram spans must be an array")
  local regions = rendered.regions or {}
  check(vim.islist(regions), "diagram regions must be an array")
  for i, span in ipairs(rendered.spans) do
    local group = type(span) == "table" and span.group
    check(valid_range(span, rendered.lines) and type(group) == "string" and #group <= 200
      and group:match("^[a-zA-Z0-9_@.%-]+$"), ("invalid diagram span %d"):format(i))
  end
  local by_row, ordered = {}, {}
  for i, region in ipairs(regions) do
    check(valid_range(region, rendered.lines) and single_line(region.text) and region.text ~= ""
      and type(region.element) == "table" and type(region.element.kind) == "string"
      and (type(region.element.id) == "string" or type(region.element.id) == "number")
      and valid_ref(region.ref), ("invalid diagram region %d"):format(i))
    local copy = { row = region.row, col_start = region.col_start, col_end = region.col_end, text = region.text,
      element = region.element, ref = region.ref }
    local row = by_row[region.row] or {}
    row[#row + 1] = copy
    by_row[region.row] = row
    ordered[#ordered + 1] = copy
  end
  table.sort(ordered, function(a, b)
    if a.row ~= b.row then return a.row < b.row end
    return a.col_start < b.col_start
  end)
  check(opts.title == nil or single_line(opts.title), "invalid diagram title")
  check(opts.highlight == nil or type(opts.highlight) == "boolean", "invalid diagram highlight option")
  local highlight = opts.highlight
  if highlight == nil then highlight = true end
  return { lines = rendered.lines, spans = rendered.spans, regions = by_row, ordered = ordered,
    title = opts.title or "", highlight = highlight }
end

local function regions_at(b, win)
  local d = diagrams[b]
  if not d or api.nvim_win_get_buf(win) ~= b then return {} end
  local pos = api.nvim_win_get_cursor(win)
  local row = pos[1] - 1
  local out = {}
  for _, region in ipairs(d.regions[row] or {}) do
    if region.col_start <= pos[2] and pos[2] < region.col_end then out[#out + 1] = region end
  end
  return out, row
end

local function inspect(b, win)
  local ns = api.nvim_create_namespace(M.INSPECTION_NAMESPACE)
  api.nvim_buf_clear_namespace(b, ns, 0, -1)
  local matches, row = regions_at(b, win)
  if #matches == 0 then return end
  local lines = {}
  for i, region in ipairs(matches) do
    local text = region.text
    if region.ref then text = ("%s  (%s:%d)"):format(text, vim.fn.fnamemodify(region.ref.path, ":~:."), region.ref.line) end
    lines[i] = { { text, "Comment" } }
  end
  api.nvim_buf_set_extmark(b, ns, row, 0, { virt_lines = lines })
  if api.nvim__ns_set then api.nvim__ns_set(ns, { wins = { win } }) end
end

local function is_session(b)
  local ok, findings = pcall(require, "straps.findings")
  if ok then return findings.is_session(b) end
  return vim.b[b].straps_session == true
end

local function hideable(win)
  local b = api.nvim_win_get_buf(win)
  if not vim.bo[b].modified then return true end
  return vim.o.hidden or vim.bo[b].bufhidden == "hide" or #vim.fn.win_findbuf(b) > 1
end

function M.eligible(win)
  if not api.nvim_win_is_valid(win) then return false end
  if api.nvim_win_get_tabpage(win) ~= api.nvim_get_current_tabpage() then return false end
  if api.nvim_win_get_config(win).relative ~= "" then return false end
  local b = api.nvim_win_get_buf(win)
  if is_session(b) or vim.bo[b].buftype ~= "" then return false end
  if vim.w[win].straps_view ~= nil or vim.wo[win].winfixbuf then return false end
  return hideable(win)
end

local DIAGRAM_OPTIONS = {
  wrap = false, number = false, relativenumber = false, list = false, spell = false, cursorcolumn = false,
  colorcolumn = "", signcolumn = "no", foldcolumn = "0", foldenable = false, statuscolumn = "", conceallevel = 0,
}

local function split_below(anchor, b)
  return api.nvim_open_win(b, false, { win = anchor, split = "below" })
end

local function candidates(target_buf, from_win)
  local tab = api.nvim_get_current_tabpage()
  local out = {}
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_win_get_buf(win) == target_buf and M.eligible(win) then out[#out + 1] = function() return win end end
  end
  local last = vim.t[tab].straps_diagram_preview
  if last and M.eligible(last) then out[#out + 1] = function() return last end end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if M.eligible(win) then
      out[#out + 1] = function() return split_below(win, target_buf), true end
      break
    end
  end
  out[#out + 1] = function() return split_below(from_win, target_buf), true end
  return out
end

function M.show_in_preview(b, from_win)
  local errors = {}
  for _, choose in ipairs(candidates(b, from_win)) do
    local ok, win, created = pcall(choose)
    if ok then
      local set_ok, err = pcall(api.nvim_win_set_buf, win, b)
      if set_ok then
        vim.t[api.nvim_get_current_tabpage()].straps_diagram_preview = win
        return win
      end
      if created and api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
      errors[#errors + 1] = tostring(err)
    else
      errors[#errors + 1] = tostring(win)
    end
  end
  return nil, "cannot show the reference: " .. table.concat(errors, "; ")
end

local function notify(msg) vim.notify("straps_diagrams: " .. msg, vim.log.levels.WARN) end

function M.open_ref(ref, from_win)
  local refs = require("straps_diagrams.refs")
  local real, loaded = refs.check_jump(ref.path)
  if not real then return nil, loaded end
  local b = loaded
  local added = false
  local function drop_added()
    if added and api.nvim_buf_is_valid(b) and #vim.fn.win_findbuf(b) == 0 then
      pcall(api.nvim_buf_delete, b, { force = true })
    end
  end
  if not b then
    added = vim.fn.bufexists(real) == 0
    b = vim.fn.bufadd(real)
    local ok, err = pcall(vim.fn.bufload, b)
    if not ok then
      drop_added()
      return nil, ("cannot load %s: %s"):format(ref.path, tostring(err))
    end
    vim.bo[b].buflisted = true
  end
  local win, err = M.show_in_preview(b, from_win)
  if not win then
    drop_added()
    return nil, err
  end
  local line = math.max(1, math.min(ref.line, api.nvim_buf_line_count(b)))
  api.nvim_win_set_cursor(win, { line, 0 })
  api.nvim_win_call(win, function() vim.cmd("normal! zz") end)
  return win
end

local function open_at_cursor(b)
  local win = api.nvim_get_current_win()
  for _, region in ipairs(regions_at(b, win)) do
    if region.ref then
      local ok, err = M.open_ref(region.ref, win)
      if not ok then notify(err) end
      return
    end
  end
end

local function element_key(element)
  return tostring(element.kind) .. "\0" .. tostring(element.id)
end

local function ref_elements(d)
  local list, seen = {}, {}
  for _, r in ipairs(d.ordered) do
    local key = element_key(r.element)
    if r.ref and not seen[key] then
      seen[key] = true
      list[#list + 1] = r
    end
  end
  return list
end

local function step(b, direction)
  local win = api.nvim_get_current_win()
  local list = ref_elements(diagrams[b])
  if #list == 0 then return notify("this diagram has no references") end
  local pos = api.nvim_win_get_cursor(win)
  local row, col = pos[1] - 1, pos[2]
  local here = regions_at(b, win)[1]
  local current
  if here then
    for k, r in ipairs(list) do
      if element_key(r.element) == element_key(here.element) then current = k end
    end
  end
  local pick
  if current then
    pick = list[(current - 1 + direction) % #list + 1]
  elseif direction > 0 then
    for _, r in ipairs(list) do
      if r.row > row or (r.row == row and r.col_start > col) then pick = r break end
    end
    pick = pick or list[1]
  else
    for k = #list, 1, -1 do
      local r = list[k]
      if r.row < row or (r.row == row and r.col_start < col) then pick = r break end
    end
    pick = pick or list[#list]
  end
  api.nvim_win_set_cursor(win, { pick.row + 1, pick.col_start })
  local ok, err = M.open_ref(pick.ref, win)
  if not ok then notify(err) end
end

local function caption(win, d)
  local title = d.title:gsub("%%", "%%%%")
  vim.wo[win][0].winbar = title == "" and "g? keys" or (title .. " %=g? keys")
end

local function key_reference()
  vim.notify(table.concat({
    "Diagram keys",
    "Move the cursor over label text or an arrowhead to see the element it belongs to.",
    "gf / Enter  Open the reference at the cursor in a preview window.",
    "]e / [e     Move to the next or previous element with a reference and open it.",
    ":ls and :buffer {number}  List and reopen retained diagrams.",
  }, "\n"), vim.log.levels.INFO)
end

local function configure_buffer(b)
  api.nvim_create_autocmd({ "CursorMoved", "BufEnter", "WinEnter" }, { buffer = b, callback = function()
    local win = api.nvim_get_current_win()
    caption(win, diagrams[b])
    inspect(b, win)
  end })
  api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { buffer = b, callback = function()
    api.nvim_buf_clear_namespace(b, api.nvim_create_namespace(M.INSPECTION_NAMESPACE), 0, -1)
  end })
  api.nvim_create_autocmd("BufWipeout", { buffer = b, callback = function()
    vim.schedule(function()
      if not api.nvim_buf_is_valid(b) then diagrams[b] = nil end
    end)
  end })
  local function map(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = b, desc = desc }) end
  map("gf", function() open_at_cursor(b) end, "Open the diagram reference at the cursor")
  map("<CR>", function() open_at_cursor(b) end, "Open the diagram reference at the cursor")
  map("]e", function() step(b, 1) end, "Next diagram reference")
  map("[e", function() step(b, -1) end, "Previous diagram reference")
  map("g?", key_reference, "List diagram keys and commands")
end

local function paint(b, d)
  if not d.highlight then return end
  local ns = api.nvim_create_namespace(M.NAMESPACE)
  for _, span in ipairs(d.spans) do
    api.nvim_buf_set_extmark(b, ns, span.row, span.col_start, { end_col = span.col_end, hl_group = span.group })
  end
end

local function reserve(win)
  local live = {}
  for _, buf in ipairs(history) do
    if diagrams[buf] and api.nvim_buf_is_valid(buf) then live[#live + 1] = buf end
  end
  history = live
  if #history < M.HISTORY_LIMIT then return end
  local previous
  for i, buf in ipairs(history) do
    local wins = vim.fn.win_findbuf(buf)
    if #wins == 0 then return i end
    if #wins == 1 and wins[1] == win then previous = i end
  end
  check(previous, "diagram history is full; close a diagram window before opening a new diagram")
  return previous
end

function M.window(opts)
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if diagrams[api.nvim_win_get_buf(win)] then return win, false end
  end
  local win = api.nvim_open_win(0, false, { win = -1, split = opts.split == "horizontal" and "below" or "right" })
  return win, true
end

local function fill(win, d)
  local evict = reserve(win)
  M.define_highlights()
  local old = api.nvim_win_get_buf(win)
  local b = api.nvim_create_buf(false, true)
  local ok, err = pcall(function()
    vim.bo[b].bufhidden = "hide"
    vim.bo[b].undolevels = -1
    api.nvim_buf_set_lines(b, 0, -1, false, d.lines)
    paint(b, d)
    d.lines, d.spans = nil, nil
    vim.bo[b].modifiable = false
    vim.bo[b].modified = false
    local base = "straps://diagram/" .. b
    local name, suffix = base, 0
    while vim.fn.bufexists(name) == 1 do
      suffix = suffix + 1
      name = base .. "-" .. suffix
    end
    api.nvim_buf_set_name(b, name)
    diagrams[b] = d
    configure_buffer(b)
    vim.bo[b].filetype = M.FILETYPE
    api.nvim_win_set_buf(win, b)
    for option, value in pairs(DIAGRAM_OPTIONS) do vim.wo[win][0][option] = value end
    caption(win, d)
    vim.bo[b].buflisted = true
    if evict then api.nvim_buf_delete(history[evict], { force = true }) end
  end)
  if not ok then
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == b then pcall(api.nvim_win_set_buf, win, old) end
    if api.nvim_buf_is_valid(b) then pcall(api.nvim_buf_delete, b, { force = true }) end
    diagrams[b] = nil
    error(err, 0)
  end
  if evict then table.remove(history, evict) end
  history[#history + 1] = b
  return b
end

function M.open(rendered, opts)
  opts = opts or {}
  local d = candidate(rendered, opts)
  local win, created = M.window(opts)
  local ok, b = pcall(fill, win, d)
  if not ok then
    if created and api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
    error(b, 0)
  end
  return b, win
end

function M.get(b) return diagrams[b] end

return M
