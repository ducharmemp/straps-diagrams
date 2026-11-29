dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local layout = require("straps_diagrams.layout")
local normalize = require("straps_diagrams.normalize")
local components = require("straps_diagrams.components")
local render = require("straps_diagrams.render")
local cfg = require("straps_diagrams").config
local ROOT = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

local function comps_of(nodes, edges)
  local spec = assert(normalize.normalize({ kind = "flow", flow = { nodes = nodes, edges = edges } }, cfg))
  return components.split(spec.nodes, spec.edges)
end

local function lay(nodes, edges)
  return assert(layout.layout(comps_of(nodes, edges)[1]))
end

local function ids(n, prefix)
  local t = {}
  for i = 1, n do t[i] = { id = (prefix or "n") .. i } end
  return t
end

local function pairs_to_edges(list, prefix)
  local out = {}
  for i, p in ipairs(list) do out[i] = { from = (prefix or "n") .. p[1], to = (prefix or "n") .. p[2], label = p[3] } end
  return out
end

local function node_of(l, id)
  for _, e in ipairs(l.elements) do
    if e.kind == "node" and e.node.id == id then return e end
  end
end

local function total_crossings(l)
  local t = 0
  for _, segs in ipairs(l.channels) do t = t + layout.crossings_between(segs) end
  return t
end

local function lcg(seed)
  local state = seed
  return function(lo, hi)
    state = (state * 1103515245 + 12345) % 2147483648
    return lo + state % (hi - lo + 1)
  end
end

local function random_graph(seed)
  local rand = lcg(seed)
  local n = rand(2, 14)
  local edges = {}
  for _ = 1, rand(1, 2 * n) do
    edges[#edges + 1] = { from = "n" .. rand(1, n), to = "n" .. rand(1, n), label = rand(1, 5) == 1 and "lbl" or nil }
  end
  return ids(n), edges
end

describe("components", function()
  it("splits weakly connected components in first-node order; self-loops do not join", function()
    local comps = comps_of(ids(4), pairs_to_edges({ { 4, 2 }, { 1, 3 }, { 2, 2 } }))
    assert.equals(2, #comps)
    assert.same({ "n1", "n3" }, { comps[1].nodes[1].id, comps[1].nodes[2].id })
    assert.same({ "n2", "n4" }, { comps[2].nodes[1].id, comps[2].nodes[2].id })
  end)
end)

describe("cycle removal and layering", function()
  it("reverses exactly the back edges of a fixed graph", function()
    local l = lay(ids(4), pairs_to_edges({ { 1, 2 }, { 2, 3 }, { 3, 1 }, { 1, 3 }, { 3, 4 }, { 4, 2 } }))
    local reversed = {}
    for _, arc in ipairs(l.arcs) do if arc.reversed then reversed[#reversed + 1] = arc.edge.index end end
    assert.same({ 3, 6 }, reversed)
  end)

  it("keeps every layout edge at least its minimum length downward, over 300 generated graphs", function()
    for seed = 1, 300 do
      local nodes, edges = random_graph(seed)
      for _, comp in ipairs(comps_of(nodes, edges)) do
        local l = layout.prepare(comp)
        for _, arc in ipairs(l.arcs) do
          local u, v = l.elements[arc.u], l.elements[arc.v]
          assert.is_true(v.layer - u.layer >= arc.minlen, "seed " .. seed)
        end
      end
    end
  end)

  it("counts dummies as span − 1 − labelled and one label node per labelled edge, over 300 generated graphs", function()
    for seed = 1, 300 do
      local nodes, edges = random_graph(seed)
      for _, comp in ipairs(comps_of(nodes, edges)) do
        local l = layout.prepare(comp)
        local expected_dummies, expected_labels, dummies, labels = 0, 0, 0, 0
        for _, arc in ipairs(l.arcs) do
          local span = l.elements[arc.v].layer - l.elements[arc.u].layer
          local labelled = arc.edge.lines and 1 or 0
          expected_dummies = expected_dummies + span - 1 - labelled
          expected_labels = expected_labels + labelled
        end
        for _, e in ipairs(l.elements) do
          if e.kind == "dummy" then dummies = dummies + 1 elseif e.kind == "label" then labels = labels + 1 end
        end
        assert.equals(expected_dummies, dummies, "seed " .. seed)
        assert.equals(expected_labels, labels, "seed " .. seed)
        assert.equals(dummies + labels, l.dummies, "seed " .. seed)
      end
    end
  end)

  it("gives a labelled edge minlen 2 with its label node in the layer below the source", function()
    local l = lay(ids(2), { { from = "n1", to = "n2", label = "yes" } })
    assert.equals(2, node_of(l, "n2").layer)
    for _, e in ipairs(l.elements) do
      if e.kind == "label" then
        assert.equals(1, e.layer)
        assert.equals(5, e.w)
      end
    end
  end)

  it("moves a source down to sit above its nearest target", function()
    local l = lay(ids(4), pairs_to_edges({ { 1, 2 }, { 2, 3 }, { 4, 3 } }))
    assert.equals(1, node_of(l, "n4").layer)
  end)

  it("lays out a node with two self-loops and no other edges as one component", function()
    local comps = comps_of({ { id = "a" } }, { { from = "a", to = "a", label = "again and again" }, { from = "a", to = "a" } })
    assert.equals(1, #comps)
    local l = assert(layout.layout(comps[1]))
    local e = node_of(l, "a")
    assert.equals(0, #l.arcs)
    assert.equals(5, e.h)
    assert.equals(vim.fn.strdisplaywidth("↻ again and again") + 4, e.w)
  end)
end)

describe("crossing reduction", function()
  it("counts pairs on each side and one merge step per element consumed, equal runs included", function()
    layout.merge_steps = 0
    assert.same({ 0, 0 }, { layout.count_pairs({ 1, 1, 1, 1, 1, 1 }, { 1, 1, 1, 1, 1, 1 }) })
    assert.equals(12, layout.merge_steps)
    layout.merge_steps = 0
    assert.same({ 3, 3 }, { layout.count_pairs({ 1, 3, 5 }, { 2, 4 }) })
    assert.equals(4, layout.merge_steps)
  end)

  it("counts strict inversions by merge sort", function()
    assert.equals(0, layout.count_inversions({ 1, 2, 2, 3 }))
    assert.equals(3, layout.count_inversions({ 3, 2, 1 }))
    assert.equals(1, layout.count_inversions({ 1, 3, 2, 3 }))
  end)

  local function baseline_and_result(nodes, edges)
    local base, result = 0, 0
    for _, comp in ipairs(comps_of(nodes, edges)) do
      local l = layout.prepare(comp)
      for _, layer in ipairs(l.layers) do
        for i, e in ipairs(layer) do e.pos = i end
      end
      base = base + total_crossings(l)
      layout.order(l)
      result = result + total_crossings(l)
    end
    return base, result
  end

  local fixtures = {
    { "best sweep kept", 7, { { 7, 1 }, { 6, 5 }, { 1, 5 }, { 2, 5 }, { 3, 5 }, { 7, 2 }, { 3, 1 }, { 7, 2 }, { 3, 6 }, { 4, 7 }, { 4, 1 } }, 0 },
    { "transpose after barycenter", 10, { { 5, 3 }, { 1, 6 }, { 2, 6 }, { 10, 5 }, { 7, 3 }, { 2, 9 }, { 6, 5 }, { 9, 7 }, { 7, 5 },
      { 9, 6 }, { 9, 1 }, { 8, 9 }, { 1, 3 }, { 8, 9 }, { 1, 4 }, { 4, 5 }, { 4, 9 }, { 10, 5 }, { 4, 9 } }, 4 },
    { "crossed pair", 4, { { 1, 4 }, { 2, 3 }, { 1, 3 } }, 0 },
  }
  for _, f in ipairs(fixtures) do
    it(("reaches the recorded %d crossings below the baseline on %s"):format(f[4], f[1]), function()
      local base, result = baseline_and_result(ids(f[2]), pairs_to_edges(f[3]))
      assert.equals(f[4], result)
      assert.is_true(result < base, ("baseline %d"):format(base))
    end)
  end

  local function permutations(list)
    local out = {}
    local function go(k)
      if k > #list then out[#out + 1] = { unpack(list) } return end
      for i = k, #list do
        list[k], list[i] = list[i], list[k]
        go(k + 1)
        list[k], list[i] = list[i], list[k]
      end
    end
    go(1)
    return out
  end

  local function layered_graph(rand, layer_count, max_width)
    local layers, nodes, edges = {}, {}, {}
    for L = 1, layer_count do
      layers[L] = {}
      for _ = 1, rand(2, max_width) do
        nodes[#nodes + 1] = { id = "v" .. #nodes + 1 }
        layers[L][#layers[L] + 1] = #nodes
      end
    end
    for L = 2, layer_count do
      for _, v in ipairs(layers[L]) do
        local u = layers[L - 1][rand(1, #layers[L - 1])]
        edges[#edges + 1] = { from = "v" .. u, to = "v" .. v }
      end
      for _, u in ipairs(layers[L - 1]) do
        local v = layers[L][rand(1, #layers[L])]
        edges[#edges + 1] = { from = "v" .. u, to = "v" .. v }
        if rand(1, 2) == 1 then edges[#edges + 1] = { from = "v" .. u, to = "v" .. layers[L][rand(1, #layers[L])] } end
      end
    end
    return layers, nodes, edges
  end

  local function optimum(layers, edges)
    local index = {}
    for L, layer in ipairs(layers) do for _, v in ipairs(layer) do index[v] = L end end
    local parsed = {}
    for k, e in ipairs(edges) do parsed[k] = { tonumber(e.from:sub(2)), tonumber(e.to:sub(2)) } end
    local orders = {}
    for L, layer in ipairs(layers) do orders[L] = permutations(layer) end
    local best = math.huge
    local pos = {}
    local function count()
      local c = 0
      for i = 1, #parsed do
        for j = i + 1, #parsed do
          local a, b = parsed[i], parsed[j]
          if index[a[1]] == index[b[1]] then
            local d1, d2 = pos[a[1]] - pos[b[1]], pos[a[2]] - pos[b[2]]
            if d1 * d2 < 0 then c = c + 1 end
          end
        end
      end
      return c
    end
    local function go(L)
      if L > #layers then
        best = math.min(best, count())
        return
      end
      for _, order in ipairs(orders[L]) do
        for i, v in ipairs(order) do pos[v] = i end
        go(L + 1)
      end
    end
    go(1)
    return best
  end

  local function heuristic(nodes, edges)
    local t = 0
    for _, comp in ipairs(comps_of(nodes, edges)) do
      local l = layout.prepare(comp)
      layout.order(l)
      t = t + total_crossings(l)
    end
    return t
  end

  it("stays within the recorded excess over the brute-force optimum on generated layered graphs", function()
    local rand = lcg(2024)
    local excess, worst = 0, 0
    for _ = 1, 25 do
      local layers, nodes, edges = layered_graph(rand, 3, 4)
      local d = heuristic(nodes, edges) - optimum(layers, edges)
      assert.is_true(d >= 0)
      excess, worst = excess + d, math.max(worst, d)
    end
    for _ = 1, 25 do
      local layers, nodes, edges = layered_graph(rand, 2, 6)
      local d = heuristic(nodes, edges) - optimum(layers, edges)
      assert.is_true(d >= 0)
      excess, worst = excess + d, math.max(worst, d)
    end
    assert.same({ 19, 6 }, { excess, worst })
  end)

  it("keeps the input order of six nodes with equal barycenters while the sweeps remove a crossing", function()
    local nodes = { { id = "r" }, { id = "p" }, { id = "q" }, { id = "d1" }, { id = "d2" } }
    local edges = { { from = "p", to = "d2" }, { from = "q", to = "d1" } }
    for i = 1, 6 do
      nodes[#nodes + 1] = { id = "c" .. i }
      edges[#edges + 1] = { from = "r", to = "c" .. i }
    end
    edges[#edges + 1] = { from = "r", to = "p" }
    edges[#edges + 1] = { from = "r", to = "q" }
    local l = lay(nodes, edges)
    local order = {}
    for _, e in ipairs(l.layers[2]) do order[#order + 1] = e.node.id end
    local cs = {}
    for _, id in ipairs(order) do if id:sub(1, 1) == "c" then cs[#cs + 1] = id end end
    assert.same({ "c1", "c2", "c3", "c4", "c5", "c6" }, cs)
    assert.equals(0, total_crossings(l))
  end)

  it("spends at most 2 × the layer's degree sum merge steps per transpose pass, over 100 generated graphs", function()
    for seed = 1, 100 do
      local nodes, edges = random_graph(seed)
      for _, comp in ipairs(comps_of(nodes, edges)) do
        local l = layout.prepare(comp)
        layout.order(l)
        for _, per_layer in ipairs(l.transpose_steps) do
          for L, steps in pairs(per_layer) do
            local degree = 0
            for _, e in ipairs(l.layers[L]) do degree = degree + #e.ups + #e.downs end
            assert.is_true(steps <= 2 * degree, ("seed %d layer %d: %d > 2 × %d"):format(seed, L, steps, degree))
          end
        end
      end
    end
  end)
end)

describe("positions and ports", function()
  it("keeps a 2-cell gap in every layer and separates terminal columns within the bound, over 300 generated graphs", function()
    for seed = 1, 300 do
      local nodes, edges = random_graph(seed)
      for _, comp in ipairs(comps_of(nodes, edges)) do
        local l = assert(layout.layout(comp))
        assert.is_true(l.separation_iterations <= l.separation_bound, "seed " .. seed)
        for _, layer in ipairs(l.layers) do
          for i = 2, #layer do
            assert.is_true(layer[i].x - (layer[i - 1].x + layer[i - 1].w) >= 2, "seed " .. seed)
          end
        end
        for _, segs in ipairs(l.channels) do
          local starts, ends = {}, {}
          for _, s in ipairs(segs) do
            local a, b = layout.start_col(s), layout.end_col(s)
            assert.is_nil(starts[a], "seed " .. seed)
            assert.is_nil(ends[b], "seed " .. seed)
            starts[a], ends[b] = s, s
          end
          for _, s in ipairs(segs) do
            local other = starts[layout.end_col(s)]
            assert.is_true(other == nil or other == s, "seed " .. seed)
          end
          for _, s in ipairs(segs) do
            if s.lower.kind == "node" then
              for k = 2, #s.lower.top do assert.is_true(s.lower.top[k].t_off > s.lower.top[k - 1].t_off, "seed " .. seed) end
            end
          end
        end
      end
    end
  end)

  local function separated(nodes, edges)
    local l = layout.prepare(comps_of(nodes, edges)[1])
    layout.order(l)
    layout.position(l)
    local xs, offs = {}, {}
    for i, e in ipairs(l.elements) do xs[i] = e.x end
    for i, s in ipairs(l.segments) do offs[i] = s.t_off end
    assert(layout.separate(l))
    local moved, ports = {}, 0
    for i, e in ipairs(l.elements) do if e.x ~= xs[i] then moved[#moved + 1] = i end end
    for i, s in ipairs(l.segments) do if s.t_off ~= offs[i] then ports = ports + 1 end end
    return l, moved, ports, xs
  end

  it("absorbs a collision in a free border cell without moving an element", function()
    local l, moved, ports = separated(ids(6), pairs_to_edges({ { 3, 3 }, { 5, 1 }, { 3, 5 }, { 5, 5 }, { 3, 3 }, { 5, 1 }, { 1, 1 }, { 3, 1 }, { 5, 5 } }))
    assert.equals(1, l.separation_iterations)
    assert.same({}, moved)
    assert.equals(1, ports)
  end)

  it("separates the 2×2 aligned fixture", function()
    local nodes = { { id = "a", label = "xxx" }, { id = "b", label = "xxxxxx" }, { id = "c", label = "x" }, { id = "d", label = "x" } }
    local l = separated(nodes, { { from = "a", to = "c" }, { from = "a", to = "d" }, { from = "b", to = "c" } })
    assert.is_true(l.separation_iterations > 0)
    local starts = {}
    for _, s in ipairs(l.channels[1]) do starts[layout.start_col(s)] = s end
    for _, s in ipairs(l.channels[1]) do
      local other = starts[layout.end_col(s)]
      assert.is_true(other == nil or other == s)
    end
  end)

  it("shifts only the colliding element and keeps a dummy chain to its right in its column", function()
    local nodes = {}
    for i = 1, 10 do nodes[i] = { id = "n" .. i, label = "wide label text" } end
    local edges = pairs_to_edges({ { 1, 1 }, { 3, 5 }, { 3, 5, "l" }, { 7, 3 }, { 7, 1, "l" }, { 7, 1 }, { 5, 1 }, { 7, 5 }, { 9, 5, "l" }, { 9, 5 },
      { 3, 9 }, { 5, 7 }, { 9, 3 }, { 3, 5 }, { 9, 9 }, { 7, 1 }, { 1, 3, "l" }, { 5, 7 }, { 1, 3 }, { 3, 1 }, { 1, 3, "l" }, { 1, 7 },
      { 9, 5, "l" }, { 1, 7, "l" }, { 5, 1 }, { 1, 7 }, { 3, 3 }, { 3, 5 }, { 7, 1 } })
    local l, moved, _, xs = separated(nodes, edges)
    assert.is_true(#moved > 0)
    local kept = false
    for _, i in ipairs(moved) do
      local e = l.elements[i]
      for _, other in ipairs(l.layers[e.layer + 1]) do
        if other.kind == "dummy" and other.pos > e.pos then
          for k, x in ipairs(l.elements) do
            if x == other and x.x == xs[k] then kept = true end
          end
        end
      end
    end
    assert.is_true(kept)
  end)

  it("lays out the same input identically twice", function()
    local nodes, edges = random_graph(42)
    local function snapshot()
      local l = lay(nodes, edges)
      local out = {}
      for _, e in ipairs(l.elements) do out[#out + 1] = { e.kind, e.layer, e.x, e.w } end
      return out
    end
    assert.same(snapshot(), snapshot())
  end)
end)

describe("determinism", function()
  it("uses no pairs() or next iteration in layout, route, components, canvas or sequence", function()
    for _, name in ipairs({ "layout", "route", "components", "canvas", "sequence" }) do
      local text = table.concat(vim.fn.readfile(ROOT .. "/lua/straps_diagrams/" .. name .. ".lua"), "\n")
      local stripped = text:gsub("ipairs%(", "")
      assert.is_nil(stripped:find("%f[%w_]pairs%s*%("), name)
      assert.is_nil(stripped:find("next%s*[(,]"), name)
    end
  end)

  it("regression check: three processes draw identical bytes", function()
    local script = vim.fn.tempname() .. ".lua"
    vim.fn.writefile({
      ("vim.opt.rtp:prepend(%q)"):format(ROOT),
      "local n = require('straps_diagrams.normalize')",
      "local spec = n.normalize({ kind = 'flow', flow = { nodes = { {id='a'},{id='b'},{id='c'},{id='d'},{id='e'} },",
      "  edges = { {from='a',to='c'},{from='b',to='c'},{from='a',to='d'},{from='b',to='d'},{from='c',to='e'},{from='d',to='a'},{from='e',to='b',label='back'} } } },",
      "  require('straps_diagrams').config)",
      "spec.limits = { max_dummies = 600, max_cells = 200000, max_route_steps = 1000000 }",
      "io.stdout:write(table.concat(require('straps_diagrams.render').render(spec).lines, '\\n'))",
    }, script)
    local outputs = {}
    for k = 1, 3 do outputs[k] = vim.fn.system({ vim.v.progpath, "--headless", "-u", "NONE", "-l", script }) end
    assert.equals(0, vim.v.shell_error)
    assert.is_true(#outputs[1] > 0)
    assert.equals(outputs[1], outputs[2])
    assert.equals(outputs[1], outputs[3])
  end)
end)

describe("cost", function()
  local function chain_with_long_edges(long_edges)
    local nodes, edges = ids(60, "c"), {}
    for i = 1, 59 do edges[#edges + 1] = { from = "c" .. i, to = "c" .. (i + 1) } end
    for _, p in ipairs(long_edges) do edges[#edges + 1] = { from = "c" .. p[1], to = "c" .. p[2] } end
    return nodes, edges
  end

  local function phases_cost(nodes, edges)
    collectgarbage("collect")
    local mem0, t0 = collectgarbage("count"), os.clock()
    local l = layout.prepare(comps_of(nodes, edges)[1])
    assert(layout.finish(l))
    return os.clock() - t0, collectgarbage("count") - mem0, l
  end

  it("lays out about 2000 dummies within the recorded CPU and memory ceilings", function()
    local long = {}
    for i = 1, 37 do long[i] = { 1 + (i % 5), 55 + (i % 5) } end
    local cpu, mem, l = phases_cost(chain_with_long_edges(long))
    assert.is_true(l.dummies >= 1900 and l.dummies <= 2000, tostring(l.dummies))
    assert.is_true(cpu <= 0.24, ("%.3f s against 0.048 s recorded"):format(cpu))
    assert.is_true(mem <= 28000, ("%.0f KiB against 5617 KiB recorded"):format(mem))
  end)

  it("lays out about 600 dummies within the recorded CPU ceiling", function()
    local long = {}
    for i = 1, 11 do long[i] = { 1 + (i % 4), 54 + (i % 4) } end
    local cpu, mem, l = phases_cost(chain_with_long_edges(long))
    assert.is_true(l.dummies >= 550 and l.dummies <= 600, tostring(l.dummies))
    assert.is_true(mem <= 10000, ("%.0f KiB against 1934 KiB recorded"):format(mem))
    assert.is_true(cpu <= 0.2, ("%.3f s against 0.012 s recorded"):format(cpu))
  end)

  it("refuses the review's worst case by max_dummies before crossing reduction runs", function()
    local long = {}
    for a = 1, 10 do for b = 50, 58 do long[#long + 1] = { a, b } end end
    local nodes, edges = chain_with_long_edges(long)
    local spec = assert(normalize.normalize({ kind = "flow", flow = { nodes = nodes, edges = edges } }, cfg))
    spec.limits = { max_dummies = 600, max_cells = 200000, max_route_steps = 1000000 }
    local order, calls = layout.order, 0
    layout.order = function(...) calls = calls + 1; return order(...) end
    local out, err = render.render(spec)
    layout.order = order
    assert.is_nil(out)
    assert.matches("over max_dummies %(600%)$", err)
    assert.equals(0, calls)
  end)
end)
