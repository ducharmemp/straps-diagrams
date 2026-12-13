local M = {}

local TOP_KEYS = { kind = true, title = true, split = true, flow = true, sequence = true }
local TITLE_CELLS = 200

local function array(t)
  return type(t) == "table" and vim.islist(t)
end

local function width(s)
  return vim.api.nvim_strwidth(s)
end

local function chars(s)
  local out = {}
  for i = 0, vim.fn.strcharlen(s) - 1 do out[#out + 1] = vim.fn.strcharpart(s, i, 1, 1) end
  return out
end

function M.wrap(s, limit)
  local lines, current, current_w = {}, "", 0
  local function flush()
    lines[#lines + 1] = current
    current, current_w = "", 0
  end
  for word in s:gmatch("%S+") do
    local w = width(word)
    if current_w > 0 and current_w + 1 + w <= limit then
      current, current_w = current .. " " .. word, current_w + 1 + w
    else
      if current_w > 0 then flush() end
      if w <= limit then
        current, current_w = word, w
      else
        for _, ch in ipairs(chars(word)) do
          local cw = width(ch)
          if current_w + cw > limit then flush() end
          current, current_w = current .. ch, current_w + cw
        end
      end
    end
  end
  if current_w > 0 then flush() end
  return lines
end

local FORMAT_RANGES = {
  { 0xAD, 0xAD }, { 0x600, 0x605 }, { 0x61C, 0x61C }, { 0x6DD, 0x6DD }, { 0x70F, 0x70F }, { 0x890, 0x891 },
  { 0x8E2, 0x8E2 }, { 0x180E, 0x180E }, { 0x200B, 0x200F }, { 0x2028, 0x202E }, { 0x2060, 0x2064 },
  { 0x2066, 0x206F }, { 0xFEFF, 0xFEFF }, { 0xFFF9, 0xFFFB }, { 0x110BD, 0x110BD }, { 0x110CD, 0x110CD },
  { 0x13430, 0x1343F }, { 0x1BCA0, 0x1BCA3 }, { 0x1D173, 0x1D17A }, { 0xE0001, 0xE0001 }, { 0xE0020, 0xE007F },
}

local BLANK_CHARS = { 0xA0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009,
  0x200A, 0x202F, 0x205F, 0x3000, 0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0 }

local function is_format(code)
  for _, r in ipairs(FORMAT_RANGES) do
    if code >= r[1] and code <= r[2] then return true end
  end
  return false
end

function M.has_control(s)
  if s:find("%c") or s:find("\194[\128-\159]") then return true end
  if s:find("[\192\193]") or s:find("\224[\128-\159]") or s:find("\240[\128-\143]") or s:find("[\245-\253]") then
    return true
  end
  for _, code in ipairs(vim.fn.str2list(s)) do
    if code < 32 or (code >= 127 and code <= 159) or (code >= 0xD800 and code <= 0xDFFF) or code > 0x10FFFF
      or is_format(code) then
      return true
    end
  end
  return false
end

function M.blank(s)
  for _, code in ipairs(vim.fn.str2list(s)) do
    if code > 32 and not vim.tbl_contains(BLANK_CHARS, code) then return false end
  end
  return true
end

local function character_problem(s)
  for k, ch in ipairs(chars(s)) do
    local w = width(ch)
    if w ~= 1 and w ~= 2 then return " contains a character that is not 1 or 2 cells wide" end
    local composed_on_space = #ch > 1 and ch:sub(1, 1):find("%s")
    if composed_on_space or (k == 1 and width(" " .. ch) == 1) then
      return " must not start a word with a combining character"
    end
  end
end

local function text_lines(s, what, config)
  if type(s) ~= "string" then return nil, what .. " must be a string" end
  if M.has_control(s) then return nil, what .. " must not contain tabs or control characters" end
  if M.blank(s) then return nil, what .. " must not be empty" end
  local bad = character_problem(s)
  if bad then return nil, what .. bad end
  local lines = M.wrap(s, config.label_width)
  if #lines > config.label_lines then
    return nil, ("%s is longer than %d lines of %d cells"):format(what, config.label_lines, config.label_width)
  end
  return lines
end

local function lines_width(lines)
  local w = 0
  for _, line in ipairs(lines) do w = math.max(w, width(line)) end
  return w
end

function M.absolute(path)
  local p = vim.fs.normalize(path, { expand_env = false })
  if p:sub(1, 1) ~= "/" then p = vim.fs.normalize(vim.fn.getcwd() .. "/" .. p, { expand_env = false }) end
  return (p:gsub("^//+", "/"))
end

local function ref_of(ref, what)
  if ref == nil then return nil end
  if type(ref) ~= "table" then return nil, what .. ".ref must be an object" end
  for key in pairs(ref) do
    if key ~= "path" and key ~= "line" then return nil, what .. ".ref has unknown key " .. tostring(key) end
  end
  if type(ref.path) ~= "string" or ref.path == "" or M.has_control(ref.path) then
    return nil, what .. ".ref.path must be a non-empty single-line string"
  end
  if vim.fn.list2str(vim.fn.str2list(ref.path)) ~= ref.path then return nil, what .. ".ref.path must be valid UTF-8" end
  if ref.path:find("^~[^/]") then return nil, what .. ".ref.path must not start with ~ followed by a character other than /" end
  if type(ref.line) ~= "number" or ref.line % 1 ~= 0 or ref.line < 1 or ref.line > 2147483647 then
    return nil, what .. ".ref.line must be an integer from 1 to 2147483647"
  end
  return { path = M.absolute(ref.path), line = ref.line }
end

local function known_keys(t, allowed, what)
  for key in pairs(t) do
    if not allowed[key] then return nil, what .. " has unknown key " .. tostring(key) end
  end
  return true
end

local function element(raw, what, config, keys)
  if type(raw) ~= "table" then return nil, what .. " must be an object" end
  local ok, err = known_keys(raw, keys, what)
  if not ok then return nil, err end
  local id_lines
  id_lines, err = text_lines(raw.id, what .. ".id", config)
  if not id_lines then return nil, err end
  local label = raw.label
  if label == nil then label = raw.id end
  local lines
  lines, err = text_lines(label, what .. ".label", config)
  if not lines then return nil, err end
  local ref
  ref, err = ref_of(raw.ref, what)
  if err then return nil, err end
  return { id = raw.id, label = label, lines = lines, width = lines_width(lines), ref = ref }
end

local function elements(list, what, limit_name, limit, config)
  if not array(list) or #list == 0 then return nil, what .. " must be a non-empty array" end
  if #list > limit then return nil, ("%s exceeds %s (%d)"):format(what, limit_name, limit) end
  local out, by_id = {}, {}
  for i, raw in ipairs(list) do
    local e, err = element(raw, ("%s[%d]"):format(what, i), config, { id = true, label = true, ref = true })
    if not e then return nil, err end
    if by_id[e.id] then return nil, ("%s[%d]: duplicate id %q"):format(what, i, e.id) end
    e.index = i
    by_id[e.id] = e
    out[i] = e
  end
  return out, by_id
end

local function links(list, what, limit_name, limit, by_id, config, text_key, required_text, extra)
  if list == nil then list = {} end
  if not array(list) then return nil, what .. " must be an array" end
  if #list > limit then return nil, ("%s exceeds %s (%d)"):format(what, limit_name, limit) end
  local allowed = { from = true, to = true, ref = true, [text_key] = true }
  for _, key in ipairs(extra or {}) do allowed[key] = true end
  local out = {}
  for i, raw in ipairs(list) do
    local where = ("%s[%d]"):format(what, i)
    if type(raw) ~= "table" then return nil, where .. " must be an object" end
    local ok, err = known_keys(raw, allowed, where)
    if not ok then return nil, err end
    for _, side in ipairs({ "from", "to" }) do
      if type(raw[side]) ~= "string" then return nil, ("%s.%s must be a string"):format(where, side) end
      if not by_id[raw[side]] then
        return nil, ("%s.%s names unknown id %q"):format(where, side, vim.fn.strcharpart(raw[side], 0, 60))
      end
    end
    local link = { from = raw.from, to = raw.to, index = i }
    if raw[text_key] ~= nil or required_text then
      link[text_key] = raw[text_key]
      link.lines, err = text_lines(raw[text_key], where .. "." .. text_key, config)
      if not link.lines then return nil, err end
      link.width = lines_width(link.lines)
    end
    link.ref, err = ref_of(raw.ref, where)
    if err then return nil, err end
    if raw.reply ~= nil then
      if type(raw.reply) ~= "boolean" then return nil, where .. ".reply must be a boolean" end
      link.reply = raw.reply
    end
    out[i] = link
  end
  return out
end

function M.normalize(input, config)
  local ok, err = known_keys(input, TOP_KEYS, "input")
  if not ok then return nil, err end
  local kind = input.kind
  if kind ~= "flow" and kind ~= "sequence" then return nil, 'kind must be "flow" or "sequence"' end
  local other = kind == "flow" and "sequence" or "flow"
  if input[other] ~= nil then return nil, ("a %s diagram must not carry a %s section"):format(kind, other) end
  if type(input[kind]) ~= "table" then
    return nil, kind == "flow" and "a flow diagram needs a flow section or a source" or "a sequence diagram needs a sequence section"
  end
  local spec = { kind = kind, notes = {} }
  if input.title ~= nil then
    local t = input.title
    if type(t) ~= "string" or M.has_control(t) or M.blank(t) then
      return nil, "title must be a non-empty single-line string without control characters"
    end
    local bad = character_problem(t)
    if bad then return nil, "title" .. bad end
    if width(t) > TITLE_CELLS then return nil, ("title exceeds %d cells"):format(TITLE_CELLS) end
    spec.title = t
  end
  if input.split ~= nil then
    if input.split ~= "vertical" and input.split ~= "horizontal" then return nil, 'split must be "vertical" or "horizontal"' end
    spec.split = input.split
  end
  local section = input[kind]
  local by_id
  if kind == "flow" then
    ok, err = known_keys(section, { nodes = true, edges = true }, "flow")
    if not ok then return nil, err end
    spec.nodes, by_id = elements(section.nodes, "flow.nodes", "max_nodes", config.max_nodes, config)
    if not spec.nodes then return nil, by_id end
    spec.edges, err = links(section.edges, "flow.edges", "max_edges", config.max_edges, by_id, config, "label", false)
    if not spec.edges then return nil, err end
  else
    ok, err = known_keys(section, { participants = true, messages = true }, "sequence")
    if not ok then return nil, err end
    spec.participants, by_id = elements(section.participants, "sequence.participants", "max_participants",
      config.max_participants, config)
    if not spec.participants then return nil, by_id end
    spec.messages, err = links(section.messages, "sequence.messages", "max_messages", config.max_messages, by_id,
      config, "text", true, { "reply" })
    if not spec.messages then return nil, err end
  end
  return spec
end

return M
