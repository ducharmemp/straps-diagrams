dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local normalize = require("straps_diagrams.normalize")
local render = require("straps_diagrams.render")
local cfg = require("straps_diagrams").config
local LIMITS = { max_dummies = 600, max_cells = 200000, max_route_steps = 1000000 }

local function draw(nodes, edges, limits)
  local spec = assert(normalize.normalize({ kind = "flow", flow = { nodes = nodes, edges = edges } }, cfg))
  spec.limits = limits or LIMITS
  return render.render(spec)
end

local function n(...)
  local t = {}
  for i, id in ipairs({ ... }) do t[i] = { id = id } end
  return t
end

local function e(...)
  local t = {}
  for i, p in ipairs({ ... }) do t[i] = { from = p[1], to = p[2], label = p[3] } end
  return t
end

local function grid(lines)
  local g = {}
  for i, line in ipairs(lines) do
    local row = {}
    for k = 0, vim.fn.strcharlen(line) - 1 do
      local ch = vim.fn.strcharpart(line, k, 1, 1)
      row[#row + 1] = ch
      if vim.fn.strdisplaywidth(ch) == 2 then row[#row + 1] = "" end
    end
    g[i] = row
  end
  return g
end

local function at(g, r, c) return (g[r] or {})[c] or " " end

local function region_col(lines, r)
  return vim.fn.strdisplaywidth(lines[r.row + 1]:sub(1, r.col_start)) + 1
end

describe("flow goldens", function()
  it("chain", function()
    assert.same({ "┌───┐", "│ a │", "└─┬─┘", "  │", "  ▼", "┌───┐", "│ b │", "└───┘" },
      assert(draw(n("a", "b"), e({ "a", "b" }))).lines)
  end)

  it("diamond", function()
    assert.same({
      "   ┌───┐", "   │ a │", "   └┬─┬┘", "    │ │", "  ┌─┘ └──┐", "  ▼      ▼",
      "┌───┐  ┌───┐", "│ b │  │ c │", "└─┬─┘  └─┬─┘", "  │      │", "  └──┐ ┌─┘", "     ▼ ▼",
      "    ┌───┐", "    │ d │", "    └───┘",
    }, assert(draw(n("a", "b", "c", "d"), e({ "a", "b" }, { "a", "c" }, { "b", "d" }, { "c", "d" }))).lines)
  end)

  it("cycle", function()
    assert.same({
      "  ┌───┐", "  │ a │", "  └┬──┘", "   │ ▲", "  ┌┘ └─┐", "  ▼    │", "┌───┐  │", "│ b │  │", "└─┬─┘  │",
      "  │    │", "  └─┐ ┌┘", "    ▼ │", "   ┌──┴┐", "   │ c │", "   └───┘",
    }, assert(draw(n("a", "b", "c"), e({ "a", "b" }, { "b", "c" }, { "c", "a" }))).lines)
  end)

  it("node with two self-loops", function()
    assert.same({ "┌─────────┐", "│ a       │", "│ ↻ retry │", "│ ↻       │", "└─────────┘" },
      assert(draw(n("a"), e({ "a", "a", "retry" }, { "a", "a" }))).lines)
  end)

  it("long edge through a dummy", function()
    assert.same({
      "  ┌───┐", "  │ a │", "  └┬─┬┘", "   │ │", "  ┌┘ └─┐", "  ▼    │", "┌───┐  │", "│ b │  │", "└─┬─┘  │",
      "  │    │", "  ▼    │", "┌───┐  │", "│ c │  │", "└─┬─┘  │", "  │    │", "  └─┐ ┌┘", "    ▼ ▼",
      "   ┌───┐", "   │ d │", "   └───┘",
    }, assert(draw(n("a", "b", "c", "d"), e({ "a", "b" }, { "b", "c" }, { "c", "d" }, { "a", "d" }))).lines)
  end)

  it("labelled edge", function()
    local out = assert(draw(n("a", "b"), e({ "a", "b", "yes" })))
    assert.same({ "┌───┐", "│ a │", "└─┬─┘", "  │", "  │", "  │ yes", "  │", "  ▼", "┌───┐", "│ b │", "└───┘" }, out.lines)
    local texts = {}
    for _, r in ipairs(out.regions) do texts[#texts + 1] = r.text end
    assert.same({ "a", "a → b: yes", "b", "a → b: yes" }, texts)
  end)

  it("a layer holding only label nodes", function()
    assert.same({
      "      ┌───┐", "      │ a │", "      └┬─┬┘", "       │ │", "  ┌────┘ └─────┐", "  │            │",
      "  │ label one  │ label two", "  │            │", "  ▼            ▼", "┌───┐        ┌───┐", "│ b │        │ c │",
      "└───┘        └───┘",
    }, assert(draw(n("a", "b", "c"), e({ "a", "b", "label one" }, { "a", "c", "label two" }))).lines)
  end)

  it("two components side by side, 4 cells apart", function()
    assert.same({ "┌───┐    ┌───┐", "│ a │    │ b │", "└───┘    └───┘" }, assert(draw(n("a", "b"), {})).lines)
  end)
end)

describe("flow arrowheads", function()
  it("puts ▲ at the top of a short box's extension with │ below it", function()
    local out = assert(draw({ { id = "s" }, { id = "tall", label = "a tall box with three lines of label text here" }, { id = "t" } },
      e({ "s", "t" }, { "tall", "t" }, { "t", "s" })))
    local g = grid(out.lines)
    local up
    for _, r in ipairs(out.regions) do if r.text == "t → s" then up = r end end
    local row, col = up.row + 1, region_col(out.lines, up)
    assert.equals("▲", at(g, row, col))
    assert.equals("─", at(g, row - 1, col))
    assert.equals("│", at(g, row + 1, col))
    local s_box
    for _, r in ipairs(out.regions) do if r.text == "s" then s_box = r end end
    assert.equals(s_box.row + 2, row - 1)
  end)

  it("draws one ▲ and no other arrowhead for a reversed edge spanning three layers", function()
    local out = assert(draw(n("a", "b", "c", "d"), e({ "a", "b" }, { "b", "c" }, { "c", "d" }, { "d", "a" })))
    local heads = {}
    for _, r in ipairs(out.regions) do
      if r.text == "d → a" then heads[#heads + 1] = at(grid(out.lines), r.row + 1, region_col(out.lines, r)) end
    end
    assert.same({ "▲" }, heads)
  end)

  it("gives parallel edges A→B and A→B plus B→A distinct ports without crossings", function()
    for _, edges in ipairs({ e({ "a", "b" }, { "a", "b" }), e({ "a", "b" }, { "a", "b" }, { "b", "a" }) }) do
      local text = table.concat(assert(draw(n("a", "b"), edges)).lines, "\n")
      assert.is_nil(text:find("┼", 1, true))
    end
  end)

  it("draws 8 to 12 parallel edges between boxes of different widths without crossings", function()
    for k = 8, 12 do
      local edges = {}
      for i = 1, k do edges[i] = { from = "a", to = "b" } end
      local out = assert(draw({ { id = "a", label = "aaaaaaaaaaaa" }, { id = "b", label = "bbbbbbbbbbbbbbbbbb" } }, edges))
      assert.is_nil(table.concat(out.lines, "\n"):find("┼", 1, true), "k = " .. k)
    end
  end)

  it("gives a one-character node of degree 8 eight distinct non-corner ports", function()
    local nodes, edges = { { id = "x" } }, {}
    for i = 1, 8 do nodes[#nodes + 1] = { id = "t" .. i }; edges[#edges + 1] = { from = "x", to = "t" .. i } end
    local out = assert(draw(nodes, edges))
    assert.is_truthy(out.lines[3]:match("^%s*└┬┬┬┬┬┬┬┬┘$"))
  end)
end)

local DIRS = { down = { 1, 0 }, up = { -1, 0 }, left = { 0, -1 }, right = { 0, 1 } }
local BITS = {
  ["│"] = { up = true, down = true }, ["─"] = { left = true, right = true }, ["┌"] = { down = true, right = true },
  ["┐"] = { down = true, left = true }, ["└"] = { up = true, right = true }, ["┘"] = { up = true, left = true },
}
local OPPOSITE = { up = "down", down = "up", left = "right", right = "left" }

local function walk(g, row, col, dir)
  for _ = 1, 100000 do
    local ch = at(g, row, col)
    if ch == "▼" or ch == "┴" then return ch, row, col end
    if BITS[ch] then
      local from = OPPOSITE[dir]
      assert(BITS[ch][from], ("walk enters %s from %s at %d,%d"):format(ch, from, row, col))
      for side in pairs(BITS[ch]) do if side ~= from then dir = side end end
    elseif ch ~= "┼" then
      error(("walk reaches %q at %d,%d"):format(ch, row, col))
    end
    row, col = row + DIRS[dir][1], col + DIRS[dir][2]
  end
  error("walk does not end")
end

local function box_at(out, g, row, col, bottom)
  local left = col
  while at(g, row, left) ~= (bottom and "└" or "┌") do left = left - 1 end
  local right = col
  while at(g, row, right) ~= (bottom and "┘" or "┐") do right = right + 1 end
  for _, r in ipairs(out.regions) do
    if r.element.kind == "node" then
      local c = region_col(out.lines, r)
      local inside = bottom and (r.row + 1 < row) or (r.row + 1 > row)
      if inside and c > left and c < right then
        local edge_row = r.row + 1
        local ok = true
        for k = math.min(edge_row, row) + 1, math.max(edge_row, row) - 1 do
          if at(g, k, left) ~= "│" then ok = false end
        end
        if ok then return r.element.id end
      end
    end
  end
end

local function boxes(g)
  local out = {}
  for row = 1, #g do
    for col = 1, #g[row] do
      if g[row][col] == "┌" then
        local right = col + 1
        while ("─┬┴"):find(at(g, row, right), 1, true) do right = right + 1 end
        local bottom = row + 1
        while ("│├┤"):find(at(g, bottom, col), 1, true) do bottom = bottom + 1 end
        if at(g, row, right) == "┐" and at(g, bottom, col) == "└" and at(g, bottom, right) == "┘" and right > col + 2 then
          out[#out + 1] = { row, col, bottom, right }
        end
      end
    end
  end
  return out
end

local function check_properties(edges, out, label)
  local g = grid(out.lines)
  local found = boxes(g)
  for i = 1, #found do
    for j = i + 1, #found do
      local a, b = found[i], found[j]
      local apart = a[3] < b[1] or b[3] < a[1] or a[4] < b[2] or b[4] < a[2]
      assert.is_true(apart, label .. ": boxes overlap")
    end
  end
  local by_index = {}
  for _, r in ipairs(out.regions) do
    if r.element.kind == "edge" then
      local ch = at(g, r.row + 1, region_col(out.lines, r))
      if ch == "▼" or ch == "▲" then by_index[r.row + 1 .. ":" .. region_col(out.lines, r)] = r.element.id end
    end
  end
  local reached = {}
  for row = 1, #g do
    for col = 1, #g[row] do
      local ch = g[row][col]
      assert.is_false(ch == "├" or ch == "┤", label)
      if ch == "┬" or ch == "┴" then
        assert.is_truthy(("─┬┴└┘┌┐"):find(at(g, row, col - 1), 1, true) and ("─┬┴└┘┌┐"):find(at(g, row, col + 1), 1, true), label)
      end
      if ch == "┬" then
        local head, hr, hc = walk(g, row + 1, col, "down")
        assert.equals("▼", head, label)
        local index = by_index[hr .. ":" .. hc]
        assert.is_not_nil(index, label)
        assert.is_nil(reached[index], label)
        reached[index] = true
        assert.equals(edges[index].from, box_at(out, g, row, col, true), label .. " edge " .. index)
        assert.equals(edges[index].to, box_at(out, g, hr + 1, hc, false), label .. " edge " .. index)
      elseif ch == "▲" then
        local index = by_index[row .. ":" .. col]
        local head, hr, hc = walk(g, row + 1, col, "down")
        assert.equals("┴", head, label)
        assert.is_nil(reached[index], label)
        reached[index] = true
        assert.equals(edges[index].to, box_at(out, g, row - 1, col, true), label .. " edge " .. index)
        assert.equals(edges[index].from, box_at(out, g, hr, hc, false), label .. " edge " .. index)
      end
    end
  end
  for i, edge in ipairs(edges) do
    if edge.from ~= edge.to then assert.is_true(reached[i], label .. " edge " .. i) end
  end
end

local function generated(seed)
  local state = seed
  local function rand(lo, hi)
    state = (state * 1103515245 + 12345) % 2147483648
    return lo + state % (hi - lo + 1)
  end
  local count = rand(2, 14)
  local nodes, edges = {}, {}
  for i = 1, count do
    nodes[i] = { id = "n" .. i, label = rand(1, 10) <= 3 and ("node " .. i .. " 日本 label") or nil }
  end
  for _ = 1, rand(0, 2 * count) do
    edges[#edges + 1] = { from = "n" .. rand(1, count), to = "n" .. rand(1, count), label = rand(1, 10) <= 2 and "label" or nil }
  end
  if rand(1, 3) == 1 then
    local a, b = rand(3, 5), rand(3, 5)
    for i = 1, a + b do nodes[#nodes + 1] = { id = "k" .. i } end
    for i = 1, a do for j = 1, b do edges[#edges + 1] = { from = "k" .. i, to = "k" .. (a + j) } end end
    edges[#edges + 1] = { from = "n1", to = "k1" }
  end
  return nodes, edges
end

describe("flow properties", function()
  it("walks every port to its own arrowhead on 200 generated graphs, none refused, expansions recorded", function()
    local steps = 0
    for seed = 1, 200 do
      local nodes, edges = generated(seed)
      local out, err = draw(nodes, edges)
      assert.is_not_nil(out, ("seed %d: %s"):format(seed, tostring(err)))
      steps = steps + out.route_steps
      assert.equals(#nodes, #boxes(grid(out.lines)), "seed " .. seed)
      check_properties(edges, out, "seed " .. seed)
    end
    assert.equals(6474787, steps)
  end)

  it("walks every port on a 60-node graph", function()
    local nodes, edges = {}, {}
    for i = 1, 60 do nodes[i] = { id = "v" .. i } end
    local state = 99
    for _ = 1, 80 do
      state = (state * 1103515245 + 12345) % 2147483648
      local a = 1 + state % 60
      state = (state * 1103515245 + 12345) % 2147483648
      local b = 1 + state % 60
      edges[#edges + 1] = { from = "v" .. a, to = "v" .. b }
    end
    local out = assert(draw(nodes, edges, { max_dummies = 2000, max_cells = 2000000, max_route_steps = 3000000 }))
    assert.equals(60, #boxes(grid(out.lines)))
    check_properties(edges, out, "60 nodes")
  end)
end)

describe("max_cells", function()
  local function seed_graph()
    math.randomseed(2)
    local count = math.random(3, 8)
    local nodes, edges = {}, {}
    for i = 1, count do nodes[i] = { id = "n" .. i } end
    for _ = 1, math.random(2, 2 * count) do edges[#edges + 1] = { from = "n" .. math.random(1, count), to = "n" .. math.random(1, count) } end
    return nodes, edges
  end
  local route = require("straps_diagrams.route")
  local function run(limit)
    local nodes, edges = seed_graph()
    local original, calls = route.route_channel, 0
    route.route_channel = function(...) calls = calls + 1; return original(...) end
    local out, err = draw(nodes, edges, { max_dummies = 600, max_cells = limit, max_route_steps = 1000000 })
    route.route_channel = original
    return out, err, calls
  end

  it("draws at exactly the measured 11×30 cells", function()
    local out, _, calls = run(330)
    assert.is_not_nil(out)
    assert.equals(30, #out.lines)
    assert.is_true(calls > 0)
  end)

  it("refuses one cell below the drawn size after routing", function()
    local out, err, calls = run(329)
    assert.is_nil(out)
    assert.equals("diagram exceeds max_cells (329)", err)
    assert.is_true(calls > 0)
  end)

  it("refuses before routing when the lower bound already exceeds the limit", function()
    local out, err, calls = run(10)
    assert.is_nil(out)
    assert.equals("diagram exceeds max_cells (10)", err)
    assert.equals(0, calls)
  end)
end)

describe("complete bipartite channels at the default limits", function()
  local function bipartite(a, b)
    local nodes, edges = {}, {}
    for i = 1, a do nodes[#nodes + 1] = { id = "u" .. i } end
    for j = 1, b do nodes[#nodes + 1] = { id = "v" .. j } end
    for i = 1, a do for j = 1, b do edges[#edges + 1] = { from = "u" .. i, to = "v" .. j } end end
    return draw(nodes, edges, { max_dummies = cfg.max_dummies, max_cells = cfg.max_cells, max_route_steps = cfg.max_route_steps })
  end

  it("routes K3,3 and K5,5 with the recorded expansion counts", function()
    assert.equals(4082, assert(bipartite(3, 3)).route_steps)
    assert.equals(345799, assert(bipartite(5, 5)).route_steps)
  end)

  it("refuses K10,10 with max_route_steps", function()
    local out, err = bipartite(10, 10)
    assert.is_nil(out)
    assert.equals("max_route_steps (1000000) exceeded", err)
  end)
end)

describe("self-loop regions", function()
  it("starts each continuation row's region after the 2-cell indent", function()
    local label = "aaaaaaaaaaaaaaaaaaaaaaa bbbbbbbbbbbbbbbbbbbbbbb ccccccccccccccccccccccc"
    local out = assert(draw(n("a"), e({ "a", "a", label })))
    local slices = {}
    for _, r in ipairs(out.regions) do
      if r.element.kind == "edge" then slices[#slices + 1] = out.lines[r.row + 1]:sub(r.col_start + 1, r.col_end) end
    end
    assert.same({ "↻ aaaaaaaaaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbbbbbbbbb", "ccccccccccccccccccccccc" }, slices)
  end)
end)
