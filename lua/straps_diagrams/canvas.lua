local M = {}

M.UP, M.DOWN, M.LEFT, M.RIGHT = 1, 2, 4, 8
M.SOLID, M.DASHED = 1, 2

local SOLID_GLYPHS = {
  [1] = "│", [2] = "│", [3] = "│", [4] = "─", [8] = "─", [12] = "─",
  [10] = "┌", [6] = "┐", [9] = "└", [5] = "┘",
  [11] = "├", [7] = "┤", [14] = "┬", [13] = "┴", [15] = "┼",
}

local DASHED_GLYPHS = { [1] = "┆", [2] = "┆", [3] = "┆", [4] = "┄", [8] = "┄", [12] = "┄" }

M.GROUP_PRIORITY = { StrapsDiagramEdge = 1, StrapsDiagramBox = 2, StrapsDiagramArrow = 3, StrapsDiagramRef = 4 }

function M.glyph(bits, style)
  if style == M.DASHED and DASHED_GLYPHS[bits] then return DASHED_GLYPHS[bits] end
  return SOLID_GLYPHS[bits]
end

local Canvas = {}
Canvas.__index = Canvas

function M.new(width, height)
  return setmetatable({ W = width, H = height, bits = {}, style = {}, text = {}, group = {},
    owner1 = {}, owner2 = {}, regions = {} }, Canvas)
end

function Canvas:index(row, col)
  if row < 0 or row >= self.H or col < 0 or col >= self.W then
    error(("internal layout error at row %d col %d"):format(row, col), 0)
  end
  return row * self.W + col
end

function Canvas:set_group(row, col, group)
  local i = self:index(row, col)
  local old = self.group[i]
  if not old or M.GROUP_PRIORITY[group] > M.GROUP_PRIORITY[old] then self.group[i] = group end
end

function Canvas:add_owner(i, owner, row, col)
  if owner == nil then return end
  local a, b = self.owner1[i], self.owner2[i]
  if a == nil or a == owner then self.owner1[i] = owner return end
  if b == nil or b == owner then self.owner2[i] = owner return end
  error(("internal layout error at row %d col %d"):format(row, col), 0)
end

function Canvas:line(row, col, bits, style, owner, group)
  local i = self:index(row, col)
  if self.text[i] then error(("internal layout error at row %d col %d"):format(row, col), 0) end
  self.bits[i] = bit.bor(self.bits[i] or 0, bits)
  self.style[i] = self.style[i] or style or M.SOLID
  self:add_owner(i, owner, row, col)
  if group then self:set_group(row, col, group) end
end

function Canvas:replace_line(row, col, bits, style, owner, group)
  local i = self:index(row, col)
  if self.text[i] then error(("internal layout error at row %d col %d"):format(row, col), 0) end
  self.bits[i], self.style[i] = bits, style or M.SOLID
  self.owner1[i], self.owner2[i] = nil, nil
  self:add_owner(i, owner, row, col)
  self.group[i] = nil
  if group then self:set_group(row, col, group) end
end

function Canvas:glyph_cell(row, col, glyph, group, owner)
  local i = self:index(row, col)
  if self.text[i] or self.bits[i] then error(("internal layout error at row %d col %d"):format(row, col), 0) end
  self.text[i] = glyph
  self:add_owner(i, owner, row, col)
  if group then self:set_group(row, col, group) end
end

function Canvas:put_text(row, col, s, group, region)
  local cells = {}
  local c = col
  for k = 0, vim.fn.strcharlen(s) - 1 do
    local ch = vim.fn.strcharpart(s, k, 1, 1)
    local w = vim.api.nvim_strwidth(ch)
    cells[#cells + 1] = { c, ch }
    if w == 2 then cells[#cells + 1] = { c + 1, "" } end
    c = c + w
  end
  for _, cell in ipairs(cells) do
    local i = self:index(row, cell[1])
    if self.text[i] or self.bits[i] then
      error(("internal layout error at row %d col %d"):format(row, cell[1]), 0)
    end
  end
  for _, cell in ipairs(cells) do
    self.text[self:index(row, cell[1])] = cell[2]
    if group then self:set_group(row, cell[1], group) end
  end
  if region then
    self.regions[#self.regions + 1] = { row = row, first = col, last = c - 1, text = region.text,
      element = region.element, ref = region.ref, is_text = true }
  end
  return c - col
end

function Canvas:add_region(row, first, last, info)
  self.regions[#self.regions + 1] = { row = row, first = first, last = last, text = info.text,
    element = info.element, ref = info.ref }
end

function Canvas:output()
  local lines, spans, starts = {}, {}, {}
  for row = 0, self.H - 1 do
    local parts, offsets, byte = {}, {}, 0
    for col = 0, self.W - 1 do
      local i = row * self.W + col
      offsets[col] = byte
      local t = self.text[i]
      local s
      if t then s = t
      elseif self.bits[i] then s = M.glyph(self.bits[i], self.style[i])
      else s = " " end
      parts[#parts + 1] = s
      byte = byte + #s
    end
    offsets[self.W] = byte
    starts[row] = offsets
    lines[row + 1] = (table.concat(parts):gsub("%s+$", ""))
  end
  local regions = {}
  for _, r in ipairs(self.regions) do
    regions[#regions + 1] = { row = r.row, col_start = starts[r.row][r.first], col_end = starts[r.row][r.last + 1],
      text = r.text, element = r.element, ref = r.ref }
    if r.ref and r.is_text then
      for col = r.first, r.last do self:set_group(r.row, col, "StrapsDiagramRef") end
    end
  end
  for row = 0, self.H - 1 do
    local open
    local limit = #lines[row + 1]
    for col = 0, self.W - 1 do
      local g = self.group[row * self.W + col]
      local a, b = starts[row][col], starts[row][col + 1]
      if b > a and g and b <= limit then
        if open and open.group == g then
          open.col_end = b
        else
          open = { row = row, col_start = a, col_end = b, group = g }
          spans[#spans + 1] = open
        end
      elseif b > a then
        open = nil
      end
    end
  end
  return { lines = lines, spans = spans, regions = regions }
end

return M
