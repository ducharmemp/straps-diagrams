dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local canvas = require("straps_diagrams.canvas")
local normalize = require("straps_diagrams.normalize")
local render = require("straps_diagrams.render")
local cfg = require("straps_diagrams").config
local U, D, L, R = canvas.UP, canvas.DOWN, canvas.LEFT, canvas.RIGHT

local function owners(c, row, col)
  local i = row * c.W + col
  return { c.owner1[i], c.owner2[i] }
end

describe("glyphs", function()
  it("maps every solid bit combination", function()
    local expected = {
      [U] = "│", [D] = "│", [U + D] = "│", [L] = "─", [R] = "─", [L + R] = "─",
      [D + R] = "┌", [D + L] = "┐", [U + R] = "└", [U + L] = "┘",
      [U + D + R] = "├", [U + D + L] = "┤", [D + L + R] = "┬", [U + L + R] = "┴", [U + D + L + R] = "┼",
    }
    for bits = 1, 15 do assert.equals(expected[bits], canvas.glyph(bits, canvas.SOLID), "bits " .. bits) end
  end)

  it("draws dashed straight runs and solid corners", function()
    assert.equals("┆", canvas.glyph(U + D, canvas.DASHED))
    assert.equals("┄", canvas.glyph(L + R, canvas.DASHED))
    assert.equals("┐", canvas.glyph(D + L, canvas.DASHED))
    for bits, ch in pairs({ [U] = "┆", [D] = "┆", [L] = "┄", [R] = "┄" }) do assert.equals(ch, canvas.glyph(bits, canvas.DASHED)) end
  end)
end)

describe("cells", function()
  it("ORs bits so a border cell with a port draws a junction", function()
    local c = canvas.new(3, 1)
    c:line(0, 1, L + R, canvas.SOLID, "box")
    c:line(0, 1, D, canvas.SOLID, "box")
    assert.equals(" ┬", c:output().lines[1])
  end)

  it("records two owners at a crossing and refuses a third", function()
    local c = canvas.new(1, 1)
    c:line(0, 0, U + D, canvas.SOLID, "a")
    c:line(0, 0, L + R, canvas.SOLID, "b")
    assert.same({ "a", "b" }, owners(c, 0, 0))
    assert.has_error(function() c:line(0, 0, U, canvas.SOLID, "c") end, "internal layout error at row 0 col 0")
  end)

  it("refuses text over a drawn cell and a line over text", function()
    local c = canvas.new(4, 1)
    c:line(0, 2, L + R, canvas.SOLID, "a")
    assert.has_error(function() c:put_text(0, 1, "ab") end, "internal layout error at row 0 col 2")
    c:put_text(0, 0, "x")
    assert.has_error(function() c:line(0, 0, U, canvas.SOLID, "a") end, "internal layout error at row 0 col 0")
  end)

  it("refuses a cell outside the grid", function()
    local c = canvas.new(2, 2)
    assert.has_error(function() c:put_text(0, 1, "ab") end, "internal layout error at row 0 col 2")
  end)

  it("replace_line gives a lifeline cell to a crossing arrow, in the arrow's style", function()
    for _, case in ipairs({ { canvas.SOLID, "─" }, { canvas.DASHED, "┄" } }) do
      local c = canvas.new(1, 1)
      c:line(0, 0, U + D, canvas.DASHED, "lifeline")
      c:replace_line(0, 0, L + R, case[1], "arrow")
      assert.equals(case[2], c:output().lines[1])
      assert.same({ "arrow" }, owners(c, 0, 0))
    end
  end)
end)

describe("flow port and arrowhead rules", function()
  local function draw(nodes, edges)
    local spec = assert(normalize.normalize({ kind = "flow", flow = { nodes = nodes, edges = edges } }, cfg))
    spec.limits = { max_dummies = 600, max_cells = 200000, max_route_steps = 1000000 }
    return assert(render.render(spec)).lines
  end

  it("starts a downward edge at ┬ and ends it with ▼ above a top border that keeps ─", function()
    assert.same({ "┌───┐", "│ a │", "└─┬─┘", "  │", "  ▼", "┌───┐", "│ b │", "└───┘" },
      draw({ { id = "a" }, { id = "b" } }, { { from = "a", to = "b" } }))
  end)

  it("starts a reversed edge at ┴ on its source's top border and ends it with ▲ below a bottom border that keeps ─", function()
    local lines = draw({ { id = "a" }, { id = "b" } }, { { from = "a", to = "b" }, { from = "b", to = "a" } })
    assert.same({ "┌───┐", "│ a │", "└┬──┘", " │ ▲", " ▼ │", "┌──┴┐", "│ b │", "└───┘" }, lines)
  end)
end)

describe("regions and spans", function()
  local labels = { "日本語", "e\204\129clair", "go 🚀 now", "plain" }
  for _, label in ipairs(labels) do
    it("byte range of " .. label .. " equals the displayed text", function()
      local c = canvas.new(20, 1)
      c:line(0, 0, L + R, canvas.SOLID, "edge", "StrapsDiagramEdge")
      local w = c:put_text(0, 2, label, "StrapsDiagramBox", { text = label, element = { kind = "node", id = "n" } })
      c:line(0, 2 + w, L + R, canvas.SOLID, "edge", "StrapsDiagramEdge")
      local out = c:output()
      local r = out.regions[1]
      assert.equals(label, out.lines[1]:sub(r.col_start + 1, r.col_end))
      for _, sp in ipairs(out.spans) do
        for _, b in ipairs({ sp.col_start, sp.col_end }) do
          local byte = out.lines[1]:byte(b + 1)
          assert.is_true(byte == nil or byte < 128 or byte >= 192, "span edge inside a character")
        end
      end
    end)
  end

  it("gives referenced text StrapsDiagramRef over StrapsDiagramBox", function()
    local c = canvas.new(6, 1)
    c:put_text(0, 1, "ab", "StrapsDiagramBox", { text = "ab", element = { kind = "node", id = "n" }, ref = { path = "/x", line = 1 } })
    assert.same({ { row = 0, col_start = 1, col_end = 3, group = "StrapsDiagramRef" } }, c:output().spans)
    local plain = canvas.new(6, 1)
    plain:put_text(0, 1, "ab", "StrapsDiagramBox", { text = "ab", element = { kind = "node", id = "n" } })
    assert.equals("StrapsDiagramBox", plain:output().spans[1].group)
  end)

  it("keeps StrapsDiagramArrow on the arrowhead of a referenced edge", function()
    local c = canvas.new(1, 1)
    c:glyph_cell(0, 0, "▼", "StrapsDiagramArrow", "e")
    c:add_region(0, 0, 0, { text = "a → b", element = { kind = "edge", id = 1 }, ref = { path = "/x", line = 1 } })
    assert.equals("StrapsDiagramArrow", c:output().spans[1].group)
  end)
end)

describe("canvas round 2 additions", function()
  it("keeps the higher-priority group in either write order: Ref > Arrow > Box > Edge", function()
    local order = { "StrapsDiagramEdge", "StrapsDiagramBox", "StrapsDiagramArrow", "StrapsDiagramRef" }
    for i = 1, #order do
      for j = 1, #order do
        local c = canvas.new(1, 1)
        c:set_group(0, 0, order[i])
        c:set_group(0, 0, order[j])
        assert.equals(order[math.max(i, j)], c.group[0], order[i] .. " then " .. order[j])
      end
    end
  end)

  it("refuses an arrowhead on a drawn line cell", function()
    local c = canvas.new(2, 1)
    c:line(0, 0, L + R, nil, "e", "StrapsDiagramEdge")
    assert.has_error(function() c:glyph_cell(0, 0, "▶", "StrapsDiagramArrow", "m") end, "internal layout error at row 0 col 0")
  end)
end)

describe("canvas round 3 additions", function()
  it("records an owner that writes a cell twice once, leaving room for a second owner", function()
    local c = canvas.new(1, 1)
    c:line(0, 0, L + R, nil, "a", "StrapsDiagramEdge")
    c:line(0, 0, L + R, nil, "a", "StrapsDiagramEdge")
    c:line(0, 0, U + D, nil, "b", "StrapsDiagramEdge")
    assert.same({ "a", "b" }, owners(c, 0, 0))
  end)

  it("keeps the first style written to a cell by line", function()
    local c = canvas.new(1, 1)
    c:line(0, 0, U + D, canvas.DASHED, "a")
    c:line(0, 0, U + D, canvas.SOLID, "a")
    assert.equals("┆", c:output().lines[1])
  end)

  it("replace_line drops the cell's previous group, style and owners", function()
    local c = canvas.new(1, 1)
    c:line(0, 0, L + R, canvas.DASHED, "box", "StrapsDiagramBox")
    c:replace_line(0, 0, U + D, canvas.SOLID, "edge", "StrapsDiagramEdge")
    assert.equals("│", c:output().lines[1])
    assert.equals("StrapsDiagramEdge", c:output().spans[1].group)
    assert.same({ "edge" }, owners(c, 0, 0))
  end)
end)

describe("canvas spans", function()
  it("starts a new span where adjacent cells change group", function()
    local c = canvas.new(3, 1)
    c:line(0, 0, L + R, nil, "a", "StrapsDiagramEdge")
    c:line(0, 1, L + R, nil, "a", "StrapsDiagramEdge")
    c:line(0, 2, L + R, nil, "b", "StrapsDiagramBox")
    local spans = c:output().spans
    assert.same({ { 0, 0, 6, "StrapsDiagramEdge" }, { 0, 6, 9, "StrapsDiagramBox" } },
      vim.tbl_map(function(s) return { s.row, s.col_start, s.col_end, s.group } end, spans))
  end)
end)
