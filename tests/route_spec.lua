dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local route = require("straps_diagrams.route")

local function budget(limit) return { used = 0, limit = limit or 1000000 } end

local function crossings(W, paths)
  local seen, n = {}, 0
  for si, cells in pairs(paths) do
    for k = 2, #cells - 1 do
      local i = cells[k].r * W + cells[k].c
      if seen[i] and seen[i] ~= si then n = n + 1 end
      seen[i] = si
    end
  end
  return n
end

local function shared_runs(W, paths)
  local owner = {}
  for si, cells in pairs(paths) do
    for k = 2, #cells - 1 do
      local c, nx = cells[k], cells[k + 1]
      local i = c.r * W + c.c
      local straight = c.d == nx.d
      if owner[i] then
        local o = owner[i]
        if o.si ~= si and (not o.straight or not straight or o.vertical == (c.d == route.DOWN or c.d == route.UP)) then
          return true
        end
      end
      owner[i] = { si = si, straight = straight, vertical = c.d == route.DOWN or c.d == route.UP }
    end
  end
  return false
end

describe("route_channel", function()
  it("routes straight segments in height 2", function()
    local h, paths = route.route_channel(10, { { s = 1, t = 1 }, { s = 5, t = 5 } }, budget())
    assert.equals(2, h)
    assert.equals(2, #paths[1])
  end)

  it("starts at density + 2 and routes two crossing segments with one crossing", function()
    local segs = { { s = 1, t = 8 }, { s = 7, t = 2 } }
    assert.equals(4, route.initial_height(segs))
    local h, paths = route.route_channel(12, segs, budget())
    assert.is_number(h, paths)
    assert.equals(1, crossings(12, paths))
    assert.is_false(shared_runs(12, paths))
  end)

  it("touches the first and last rows only at each segment's own terminals and ends moving down", function()
    for _, f in ipairs({ { 12, { { s = 0, t = 8 }, { s = 3, t = 3 }, { s = 9, t = 1 } } },
      { 7, { { s = 6, t = 1 }, { s = 2, t = 5 }, { s = 3, t = 0 } } } }) do
      local W, segs = f[1], f[2]
      local h, paths = route.route_channel(W, segs, budget())
      assert.is_number(h, paths)
      for si, cells in pairs(paths) do
        for k, c in ipairs(cells) do
          if c.r == 0 then assert.equals(segs[si].s, c.c) end
          if c.r == h - 1 then assert.equals(segs[si].t, c.c) end
          if k == #cells then assert.equals(route.DOWN, c.d) end
        end
      end
    end
  end)

  it("refuses a column shared by one segment's start and another's end", function()
    local _, err = route.route_channel(10, { { s = 2, t = 4 }, { s = 4, t = 6 } }, budget())
    assert.equals("internal layout error: shared terminal column", err)
  end)

  it("refuses with max_route_steps when the budget runs out", function()
    local segs = {}
    for i = 0, 5 do segs[#segs + 1] = { s = i * 3, t = 15 - i * 3 + 1 } end
    local _, err = route.route_channel(24, segs, budget(20))
    assert.equals("max_route_steps (20) exceeded", err)
  end)

  it("routes 500 random channels without failure or shared runs, with the bend count measured at BEND = 6", function()
    math.randomseed(7)
    local bends = 0
    for _ = 1, 500 do
      local n = math.random(1, 8)
      local cols = {}
      for c = 0, 39 do cols[#cols + 1] = c end
      for i = #cols, 2, -1 do
        local j = math.random(1, i)
        cols[i], cols[j] = cols[j], cols[i]
      end
      local segs = {}
      for i = 1, n do segs[i] = { s = cols[i], t = cols[n + i] } end
      local h, paths = route.route_channel(44, segs, budget(3000000))
      assert.is_number(h, paths)
      assert.is_false(shared_runs(44, paths))
      for si, cells in ipairs(paths) do
        for k = 2, #cells - 1 do assert.is_true(cells[k].r > 0 and cells[k].r < h - 1, "segment " .. si) end
      end
      for _, cells in ipairs(paths) do
        for k = 2, #cells do if cells[k].d ~= cells[k - 1].d then bends = bends + 1 end end
      end
    end
    assert.equals(4586, bends)
  end)


  local function bends_of(paths)
    local n = 0
    for _, cells in ipairs(paths) do
      for k = 2, #cells do if cells[k].d ~= cells[k - 1].d then n = n + 1 end end
    end
    return n
  end

  local function with(field, value, fn)
    local old = route[field]
    route[field] = value
    local ok, err = pcall(fn)
    route[field] = old
    if not ok then error(err, 0) end
  end

  it("starts h at density + 2 on a density-4 fixture", function()
    local segs = { { s = 0, t = 9 }, { s = 1, t = 8 }, { s = 2, t = 7 }, { s = 3, t = 6 } }
    assert.equals(4, route.density(segs))
    assert.equals(6, route.initial_height(segs))
  end)

  it("promotes failing segments before growing h", function()
    local b = budget()
    local h = route.route_channel(15, { { s = 5, t = 0 }, { s = 3, t = 12 }, { s = 2, t = 9 }, { s = 10, t = 14 }, { s = 13, t = 6 } }, b)
    assert.equals(5, h)
    assert.equals(2, b.promotions)
    assert.is_nil(b.growths)
  end)

  it("grows h from 3 to 4 after two promotions fail", function()
    local segs = { { s = 7, t = 8 }, { s = 9, t = 3 }, { s = 15, t = 14 }, { s = 5, t = 4 } }
    assert.equals(3, route.initial_height(segs))
    local b = budget()
    local h, paths = route.route_channel(17, segs, b)
    assert.equals(4, h)
    assert.equals(1, b.growths)
    assert.equals(2, b.promotions)
    assert.is_false(shared_runs(17, paths))
  end)

  it("draws at least as many crossings as the ports' order forces", function()
    for _, segs in ipairs({ { { s = 1, t = 8 }, { s = 7, t = 2 } }, { { s = 0, t = 9 }, { s = 3, t = 1 }, { s = 6, t = 4 } },
      { { s = 2, t = 10 }, { s = 4, t = 8 }, { s = 6, t = 0 }, { s = 9, t = 3 } } }) do
      local forced = 0
      for i = 1, #segs do
        for j = i + 1, #segs do
          if (segs[i].s - segs[j].s) * (segs[i].t - segs[j].t) < 0 then forced = forced + 1 end
        end
      end
      local _, paths = route.route_channel(14, segs, budget())
      assert.is_true(crossings(14, paths) >= forced)
    end
  end)

  it("the bend penalty decides between equal-crossing routes", function()
    local segs = { { s = 4, t = 14 }, { s = 6, t = 17 } }
    local _, paths = route.route_channel(19, segs, budget())
    assert.equals(4, bends_of(paths))
    with("BEND", 0, function()
      local _, flat = route.route_channel(19, segs, budget())
      assert.equals(6, bends_of(flat))
    end)
  end)

  it("the crossing penalty lowers the crossing count at the same height", function()
    local segs = { { s = 13, t = 4 }, { s = 12, t = 7 }, { s = 8, t = 14 }, { s = 5, t = 0 } }
    local h, paths = route.route_channel(15, segs, budget())
    assert.equals(3, crossings(15, paths))
    with("CROSS", 0, function()
      local h0, flat = route.route_channel(15, segs, budget())
      assert.equals(h, h0)
      assert.equals(5, crossings(15, flat))
    end)
  end)

  local function counts(W, segs)
    local h, paths = route.route_channel(W, segs, budget())
    assert.is_number(h, paths)
    assert.is_false(shared_runs(W, paths))
    return { h, crossings(W, paths), bends_of(paths) }
  end

  it("draws no crossing on the two track-assignment fixtures; the second needs the edge-index key", function()
    assert.same({ 4, 0, 4 }, counts(16, { { s = 2, t = 8, key = 1 }, { s = 4, t = 10, key = 2 } }))
    assert.same({ 4, 0, 6 }, counts(18, { { s = 11, t = 14, key = 4 }, { s = 4, t = 10, key = 2 }, { s = 2, t = 8, key = 1 } }))
    with("forced_crossings", function() return math.huge end, function()
      assert.same({ 4, 0, 6 }, counts(18, { { s = 11, t = 14, key = 4 }, { s = 4, t = 10, key = 2 }, { s = 2, t = 8, key = 1 } }))
      assert.same({ 4, 2, 6 }, counts(18, { { s = 11, t = 14 }, { s = 4, t = 10 }, { s = 2, t = 8 } }))
    end)
  end)

  it("refuses the a: 5→10, b: 10→5 channel", function()
    local _, err = route.route_channel(16, { { s = 5, t = 10 }, { s = 10, t = 5 } }, budget())
    assert.equals("internal layout error: shared terminal column", err)
  end)

  it("records height, crossings, bends and expansions on every fixture, with expansions capped at 4 × recorded", function()
    local fixtures = {
      { 10, { { s = 1, t = 1 }, { s = 5, t = 5 } }, { 2, 0, 0 }, 4 },
      { 12, { { s = 1, t = 8 }, { s = 7, t = 2 } }, { 4, 1, 4 }, 53 },
      { 12, { { s = 0, t = 8 }, { s = 3, t = 3 }, { s = 9, t = 1 } }, { 4, 3, 4 }, 74 },
      { 14, { { s = 0, t = 9 }, { s = 3, t = 1 }, { s = 6, t = 4 } }, { 4, 2, 6 }, 51 },
      { 14, { { s = 2, t = 10 }, { s = 4, t = 8 }, { s = 6, t = 0 }, { s = 9, t = 3 } }, { 6, 5, 8 }, 637 },
      { 16, { { s = 2, t = 8, key = 1 }, { s = 4, t = 10, key = 2 } }, { 4, 0, 4 }, 45 },
      { 18, { { s = 11, t = 14, key = 4 }, { s = 4, t = 10, key = 2 }, { s = 2, t = 8, key = 1 } }, { 4, 0, 6 }, 63 },
      { 15, { { s = 5, t = 0 }, { s = 3, t = 12 }, { s = 2, t = 9 }, { s = 10, t = 14 }, { s = 13, t = 6 } }, { 5, 7, 10 }, 749 },
      { 17, { { s = 7, t = 8 }, { s = 9, t = 3 }, { s = 15, t = 14 }, { s = 5, t = 4 } }, { 4, 2, 8 }, 150 },
      { 11, { { s = 9, t = 1 }, { s = 7, t = 0 }, { s = 3, t = 6 }, { s = 5, t = 10 }, { s = 4, t = 2 } }, { 6, 7, 10 }, 782 },
      { 19, { { s = 4, t = 14 }, { s = 6, t = 17 } }, { 4, 0, 4 }, 61 },
      { 12, { { s = 0, t = 9 }, { s = 1, t = 8 }, { s = 2, t = 7 }, { s = 3, t = 6 } }, { 6, 6, 8 }, 194 },
      { 15, { { s = 13, t = 4 }, { s = 12, t = 7 }, { s = 8, t = 14 }, { s = 5, t = 0 } }, { 5, 3, 8 }, 341 },
    }
    for k, f in ipairs(fixtures) do
      local b = budget()
      local h, paths = route.route_channel(f[1], f[2], b)
      assert.is_number(h, paths)
      assert.is_false(shared_runs(f[1], paths))
      assert.same(f[3], { h, crossings(f[1], paths), bends_of(paths) }, "fixture " .. k)
      assert.is_true(b.used <= 4 * f[4], ("fixture %d: %d expansions"):format(k, b.used))
    end
  end)

  it("keeps the first routing when the second order runs out of budget", function()
    local segs = { { s = 2, t = 10 }, { s = 4, t = 8 }, { s = 6, t = 0 }, { s = 9, t = 3 } }
    local probe = budget()
    with("forced_crossings", function() return math.huge end, function() route.route_channel(14, segs, probe) end)
    local first
    with("forced_crossings", function() return math.huge end, function() first = select(2, route.route_channel(14, segs, budget())) end)
    local b = budget(probe.used)
    local h, paths = route.route_channel(14, segs, b)
    assert.equals(6, h, paths)
    assert.equals(probe.used, b.used)
    assert.same(first, paths)
  end)
end)
