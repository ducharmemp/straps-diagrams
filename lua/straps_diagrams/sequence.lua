local M = {}

local canvas_mod = require("straps_diagrams.canvas")
local U, D, L, R = canvas_mod.UP, canvas_mod.DOWN, canvas_mod.LEFT, canvas_mod.RIGHT
local SOLID, DASHED = canvas_mod.SOLID, canvas_mod.DASHED
local BOX, EDGE, ARROW = "StrapsDiagramBox", "StrapsDiagramEdge", "StrapsDiagramArrow"

M.BOX_GAP = 4
M.BOTTOM_ROW_AT = 21

local function message_text(m)
  if m.from == m.to then return ("%s ↻: %s"):format(m.from, m.text) end
  return ("%s → %s: %s"):format(m.from, m.to, m.text)
end

local function message_rows(m)
  if m.from == m.to then return #m.lines + 3 end
  return #m.lines + 1
end

function M.columns(spec)
  local ps = spec.participants
  local index_of = {}
  for i, p in ipairs(ps) do
    index_of[p.id] = i
    p.w = p.width + 4
  end
  local need = {}
  for i = 1, #ps - 1 do
    need[i] = math.ceil(ps[i].w / 2) + math.floor(ps[i + 1].w / 2) + M.BOX_GAP
  end
  local tail = math.ceil(ps[#ps].w / 2)
  for _, m in ipairs(spec.messages) do
    local a, b = index_of[m.from], index_of[m.to]
    m.a, m.b = a, b
    if a == b then
      local distance = math.max(m.width + 3, 5)
      if a < #ps then need[a] = math.max(need[a], distance)
      else tail = math.max(tail, distance) end
    elseif b > a then
      need[a] = math.max(need[a], m.width + 3)
    else
      need[a - 1] = math.max(need[a - 1], m.width + 3)
    end
  end
  local life = { math.floor(ps[1].w / 2) }
  for i = 2, #ps do life[i] = life[i - 1] + need[i - 1] end
  return life, life[#ps] + tail
end

local function draw_boxes(c, spec, life, y, h, top)
  for i, p in ipairs(spec.participants) do
    local x = life[i] - math.floor(p.w / 2)
    local w = p.w
    c:line(y, x, D + R, nil, p, BOX)
    c:line(y, x + w - 1, D + L, nil, p, BOX)
    c:line(y + h - 1, x, U + R, nil, p, BOX)
    c:line(y + h - 1, x + w - 1, U + L, nil, p, BOX)
    for col = x + 1, x + w - 2 do
      c:line(y, col, L + R, nil, p, BOX)
      c:line(y + h - 1, col, L + R, nil, p, BOX)
    end
    for row = y + 1, y + h - 2 do
      c:line(row, x, U + D, nil, p, BOX)
      c:line(row, x + w - 1, U + D, nil, p, BOX)
    end
    if top then c:line(y + h - 1, life[i], D, nil, p, BOX) else c:line(y, life[i], U, nil, p, BOX) end
    for k, line in ipairs(p.lines) do
      c:put_text(y + k, x + 2, line, BOX, { text = p.label, element = p.element, ref = p.ref })
    end
  end
end

local function lifelines(c, life, from, to)
  for row = from, to do
    for _, col in ipairs(life) do c:line(row, col, U + D, DASHED, "lifeline", EDGE) end
  end
end

local function draw_message(c, m, life, y)
  local style = m.reply and DASHED or SOLID
  local region = { text = message_text(m), element = m.element, ref = m.ref }
  local x = life[m.a]
  local rows = message_rows(m)
  lifelines(c, life, y, y + rows - 1)
  for k, line in ipairs(m.lines) do
    if m.b >= m.a then
      c:put_text(y + k - 1, x + 2, line, nil, region)
    else
      c:put_text(y + k - 1, x - 1 - vim.api.nvim_strwidth(line), line, nil, region)
    end
  end
  if m.a == m.b then
    local top, bottom = y + #m.lines, y + rows - 1
    c:replace_line(top, x, U + D + R, SOLID, m, EDGE)
    c:line(top, x + 1, L + R, style, m, EDGE)
    c:line(top, x + 2, L + R, style, m, EDGE)
    c:line(top, x + 3, L + D, SOLID, m, EDGE)
    c:line(top + 1, x + 3, U + D, style, m, EDGE)
    c:glyph_cell(bottom, x + 1, "◀", ARROW, m)
    c:line(bottom, x + 2, L + R, style, m, EDGE)
    c:line(bottom, x + 3, U + L, SOLID, m, EDGE)
    c:add_region(bottom, x + 1, x + 1, region)
    return rows
  end
  local target = life[m.b]
  local arrow_row = y + #m.lines
  if m.b > m.a then
    c:replace_line(arrow_row, x, U + D + R, SOLID, m, EDGE)
    for col = x + 1, target - 2 do c:replace_line(arrow_row, col, L + R, style, m, EDGE) end
    c:glyph_cell(arrow_row, target - 1, "▶", ARROW, m)
    c:add_region(arrow_row, target - 1, target - 1, region)
  else
    c:replace_line(arrow_row, x, U + D + L, SOLID, m, EDGE)
    for col = target + 2, x - 1 do c:replace_line(arrow_row, col, L + R, style, m, EDGE) end
    c:glyph_cell(arrow_row, target + 1, "◀", ARROW, m)
    c:add_region(arrow_row, target + 1, target + 1, region)
  end
  return rows
end

function M.render(spec)
  local limits = spec.limits
  for _, p in ipairs(spec.participants) do p.element = { kind = "participant", id = p.id } end
  for _, m in ipairs(spec.messages) do m.element = { kind = "message", id = m.index } end
  local life, width = M.columns(spec)
  local box_h = 0
  for _, p in ipairs(spec.participants) do box_h = math.max(box_h, #p.lines + 2) end
  local height = box_h + 1
  for _, m in ipairs(spec.messages) do height = height + 1 + message_rows(m) end
  local bottom = #spec.messages >= M.BOTTOM_ROW_AT
  if bottom then height = height + box_h end
  if width * height > limits.max_cells then
    return nil, ("diagram exceeds max_cells (%d)"):format(limits.max_cells)
  end
  local c = canvas_mod.new(width, height)
  draw_boxes(c, spec, life, 0, box_h, true)
  local y = box_h
  for _, m in ipairs(spec.messages) do
    lifelines(c, life, y, y)
    y = y + 1
    y = y + draw_message(c, m, life, y)
  end
  lifelines(c, life, y, y)
  y = y + 1
  if bottom then draw_boxes(c, spec, life, y, box_h, false) end
  local out = c:output()
  out.notes = {}
  return out
end

return M
