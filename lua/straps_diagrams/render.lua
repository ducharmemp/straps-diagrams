local M = {}

local canvas_mod = require("straps_diagrams.canvas")
local layout = require("straps_diagrams.layout")
local route = require("straps_diagrams.route")
local U, D, L, R = canvas_mod.UP, canvas_mod.DOWN, canvas_mod.LEFT, canvas_mod.RIGHT
local BOX, EDGE, ARROW = "StrapsDiagramBox", "StrapsDiagramEdge", "StrapsDiagramArrow"

local function edge_text(edge)
  if edge.from == edge.to then
    return edge.label and ("%s ↻: %s"):format(edge.from, edge.label) or ("%s ↻"):format(edge.from)
  end
  if edge.label then return ("%s → %s: %s"):format(edge.from, edge.to, edge.label) end
  return ("%s → %s"):format(edge.from, edge.to)
end

local function edge_element(edge)
  edge.element = edge.element or { kind = "edge", id = edge.index }
  return edge.element
end

local function draw_box(c, ox, y, e)
  local x, w, h = ox + e.x, e.w, e.h
  c:line(y, x, D + R, nil, e, BOX)
  c:line(y, x + w - 1, D + L, nil, e, BOX)
  c:line(y + h - 1, x, U + R, nil, e, BOX)
  c:line(y + h - 1, x + w - 1, U + L, nil, e, BOX)
  for col = x + 1, x + w - 2 do
    c:line(y, col, L + R, nil, e, BOX)
    c:line(y + h - 1, col, L + R, nil, e, BOX)
  end
  for row = y + 1, y + h - 2 do
    c:line(row, x, U + D, nil, e, BOX)
    c:line(row, x + w - 1, U + D, nil, e, BOX)
  end
  local n = e.node
  n.element = n.element or { kind = "node", id = n.id }
  local element = n.element
  for k, line in ipairs(n.lines) do
    c:put_text(y + k, x + 2, line, BOX, { text = n.label, element = element, ref = n.ref })
  end
  for k, loop in ipairs(e.loops) do
    local edge = loop.edge
    local indent = #loop.text:match("^ *")
    c:put_text(y + #n.lines + k, x + 2 + indent, loop.text:sub(indent + 1), BOX,
      { text = edge_text(edge), element = edge_element(edge), ref = edge.ref })
  end
end

local function arrow_target(seg)
  local arc = seg.arc
  if arc.reversed then return seg.first and "up" or nil end
  return seg.last and "down" or nil
end

local function draw_component(c, ox, lay)
  for Lr, layer in ipairs(lay.layers) do
    local y, lh = lay.layer_y[Lr], lay.layer_h[Lr]
    for _, e in ipairs(layer) do
      if e.kind == "node" then
        draw_box(c, ox, y, e)
        for _, s in ipairs(e.bottom) do
          local col = ox + e.x + s.s_off
          if arrow_target(s) ~= "up" then c:line(y + e.h - 1, col, D, nil, e, BOX) end
          local first_ext = y + e.h
          for row = first_ext, y + lh - 1 do
            if row == first_ext and arrow_target(s) == "up" then
              c:glyph_cell(row, col, "▲", ARROW, s)
              s.arrow_drawn = { row, col }
            else
              c:line(row, col, U + D, nil, s, EDGE)
            end
          end
        end
        for _, s in ipairs(e.top) do
          if arrow_target(s) ~= "down" then c:line(y, ox + e.x + s.t_off, U, nil, e, BOX) end
        end
      else
        local col = ox + e.x
        local s_in = e.top[1]
        for row = y, y + lh - 1 do c:line(row, col, U + D, nil, s_in, EDGE) end
        if e.kind == "label" then
          local edge = e.edge
          for k, line in ipairs(edge.lines) do
            c:put_text(y + k - 1, col + 2, line, nil, { text = edge_text(edge), element = edge_element(edge), ref = edge.ref })
          end
        end
      end
    end
    local segs = lay.channels[Lr]
    if segs then
      local cy = y + lh
      for _, s in ipairs(segs) do
        local cells = s.path
        for k, cell in ipairs(cells) do
          local row, col = cy + cell.r, ox + cell.c
          local target = arrow_target(s)
          if k == #cells and target == "down" then
            c:glyph_cell(row, col, "▼", ARROW, s)
            s.arrow_drawn = { row, col }
          elseif k == 1 and target == "up" and not s.arrow_drawn then
            c:glyph_cell(row, col, "▲", ARROW, s)
            s.arrow_drawn = { row, col }
          else
            local into = k == 1 and U or (({ [route.DOWN] = U, [route.UP] = D, [route.LEFT] = R, [route.RIGHT] = L })[cell.d])
            local out_d = cells[k + 1] and cells[k + 1].d or route.DOWN
            local out = ({ [route.DOWN] = D, [route.UP] = U, [route.LEFT] = L, [route.RIGHT] = R })[out_d]
            c:line(row, col, bit.bor(into, out), nil, s, EDGE)
          end
        end
      end
    end
  end
  for _, arc in ipairs(lay.arcs) do
    for _, s in ipairs(arc.chain) do
      if s.arrow_drawn then
        c:add_region(s.arrow_drawn[1], s.arrow_drawn[2], s.arrow_drawn[2],
          { text = edge_text(arc.edge), element = edge_element(arc.edge), ref = arc.edge.ref })
      end
    end
  end
end

local function component_left(lay)
  local left = math.huge
  for _, e in ipairs(lay.elements) do left = math.min(left, e.x) end
  for _, segs in ipairs(lay.channels) do
    for _, s in ipairs(segs) do
      for _, cell in ipairs(s.path) do left = math.min(left, cell.c) end
    end
  end
  return left
end

local function component_right(lay)
  local right = 0
  for _, e in ipairs(lay.elements) do right = math.max(right, e.x + e.w - 1) end
  for _, segs in ipairs(lay.channels) do
    for _, s in ipairs(segs) do
      for _, cell in ipairs(s.path) do right = math.max(right, cell.c) end
    end
  end
  return right
end

M.COMPONENT_GAP = 4

local function cells_error(limits)
  return ("diagram exceeds max_cells (%d)"):format(limits.max_cells)
end

function M.render_flow(spec)
  local limits = spec.limits
  local comps = require("straps_diagrams.components").split(spec.nodes, spec.edges)
  local lays, dummies = {}, 0
  for k, comp in ipairs(comps) do
    lays[k] = layout.prepare(comp)
    dummies = dummies + lays[k].dummies
  end
  if dummies > limits.max_dummies then
    return nil, ("diagram needs %d dummy and label nodes, over max_dummies (%d)"):format(dummies, limits.max_dummies)
  end
  for _, lay in ipairs(lays) do
    local ok, err = layout.finish(lay)
    if not ok then return nil, err end
    if lay.extent * layout.min_height(lay) > limits.max_cells then return nil, cells_error(limits) end
  end
  local budget = { used = 0, limit = limits.max_route_steps }
  for _, lay in ipairs(lays) do
    local ok, err = layout.route(lay, budget)
    if not ok then return nil, err end
  end
  local offsets, width, height = {}, 0, 0
  for k, lay in ipairs(lays) do
    local left, right = component_left(lay), component_right(lay)
    local start = k == 1 and 0 or width + M.COMPONENT_GAP
    offsets[k] = start - left
    width = start + right - left + 1
    height = math.max(height, lay.height)
  end
  if width * height > limits.max_cells then return nil, cells_error(limits) end
  local c = canvas_mod.new(width, height)
  for k, lay in ipairs(lays) do draw_component(c, offsets[k], lay) end
  local out = c:output()
  local notes = {}
  local reversed = 0
  for _, lay in ipairs(lays) do reversed = reversed + lay.reversed end
  if reversed > 0 then notes[#notes + 1] = ("%d edge%s drawn upward to close cycles"):format(reversed, reversed == 1 and "" or "s") end
  out.notes = notes
  out.route_steps = budget.used
  return out
end

function M.render(spec)
  local draw = spec.kind == "sequence" and require("straps_diagrams.sequence").render or M.render_flow
  local ok, out, err = pcall(draw, spec)
  if not ok then return nil, tostring(out) end
  return out, err
end

return M
