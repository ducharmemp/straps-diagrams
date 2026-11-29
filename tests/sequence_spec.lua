dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local normalize = require("straps_diagrams.normalize")
local render = require("straps_diagrams.render")
local cfg = require("straps_diagrams").config
local LIMITS = { max_dummies = 600, max_cells = 200000, max_route_steps = 1000000 }

local function draw(participants, messages)
  local spec = assert(normalize.normalize({ kind = "sequence", sequence = { participants = participants, messages = messages } }, cfg))
  spec.limits = LIMITS
  return render.render(spec)
end

local function cells(line)
  local out = {}
  for k = 0, vim.fn.strcharlen(line) - 1 do
    local ch = vim.fn.strcharpart(line, k, 1, 1)
    out[#out + 1] = ch
    if vim.fn.strdisplaywidth(ch) == 2 then out[#out + 1] = "" end
  end
  return out
end

local function grid(lines)
  local g = {}
  for i, line in ipairs(lines) do g[i] = cells(line) end
  return g
end

describe("sequence goldens", function()
  it("request and dashed reply", function()
    assert.same({
      "┌───┐    ┌───┐",
      "│ a │    │ b │",
      "└─┬─┘    └─┬─┘",
      "  ┆        ┆",
      "  ┆ go     ┆",
      "  ├───────▶┆",
      "  ┆        ┆",
      "  ┆     ok ┆",
      "  ┆◀┄┄┄┄┄┄┄┤",
      "  ┆        ┆",
    }, assert(draw({ { id = "a" }, { id = "b" } },
      { { from = "a", to = "b", text = "go" }, { from = "b", to = "a", text = "ok", reply = true } })).lines)
  end)

  it("self-message", function()
    assert.same({
      "┌───┐    ┌───┐",
      "│ a │    │ b │",
      "└─┬─┘    └─┬─┘",
      "  ┆        ┆",
      "  ┆ think  ┆",
      "  ├──┐     ┆",
      "  ┆  │     ┆",
      "  ┆◀─┘     ┆",
      "  ┆        ┆",
    }, assert(draw({ { id = "a" }, { id = "b" } }, { { from = "a", to = "a", text = "think" } })).lines)
  end)

  it("reply self-message on a single participant widens the canvas", function()
    assert.same({ "┌───┐", "│ a │", "└─┬─┘", "  ┆", "  ┆ done", "  ├┄┄┐", "  ┆  ┆", "  ┆◀┄┘", "  ┆" },
      assert(draw({ { id = "a" } }, { { from = "a", to = "a", text = "done", reply = true } })).lines)
  end)

  it("solid and dashed arrows own the lifeline cells they cross", function()
    assert.same({
      "┌───┐    ┌───┐    ┌───┐",
      "│ a │    │ b │    │ c │",
      "└─┬─┘    └─┬─┘    └─┬─┘",
      "  ┆        ┆        ┆",
      "  ┆ x      ┆        ┆",
      "  ├────────────────▶┆",
      "  ┆        ┆        ┆",
      "  ┆        ┆      y ┆",
      "  ┆◀┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┤",
      "  ┆        ┆        ┆",
    }, assert(draw({ { id = "a" }, { id = "b" }, { id = "c" } },
      { { from = "a", to = "c", text = "x" }, { from = "c", to = "a", text = "y", reply = true } })).lines)
  end)

  it("long wrapped text widens the gap, rightward and leftward", function()
    assert.same({
      "┌───┐                     ┌───┐",
      "│ a │                     │ b │",
      "└─┬─┘                     └─┬─┘",
      "  ┆                         ┆",
      "  ┆ one two three four five ┆",
      "  ┆ six seven               ┆",
      "  ├────────────────────────▶┆",
      "  ┆                         ┆",
      "  ┆   eight nine ten eleven ┆",
      "  ┆         twelve thirteen ┆",
      "  ┆◀────────────────────────┤",
      "  ┆                         ┆",
    }, assert(draw({ { id = "a" }, { id = "b" } }, { { from = "a", to = "b", text = "one two three four five six seven" },
      { from = "b", to = "a", text = "eight nine ten eleven twelve thirteen" } })).lines)
  end)

  it("pads participant boxes with labels of different line counts to one height", function()
    assert.same({
      "┌───────┐    ┌─────────────────────────┐",
      "│ short │    │ a label that wraps over │",
      "│       │    │ two lines               │",
      "└───┬───┘    └────────────┬────────────┘",
      "    ┆                     ┆",
      "    ┆ m                   ┆",
      "    ├────────────────────▶┆",
      "    ┆                     ┆",
    }, assert(draw({ { id = "a", label = "short" }, { id = "b", label = "a label that wraps over two lines" } },
      { { from = "a", to = "b", text = "m" } })).lines)
  end)

  it("measures wide characters in cells", function()
    assert.same({
      "┌──────┐    ┌───┐",
      "│ 日本 │    │ b │",
      "└───┬──┘    └─┬─┘",
      "    ┆         ┆",
      "    ┆ 語です  ┆",
      "    ├────────▶┆",
      "    ┆         ┆",
    }, assert(draw({ { id = "日本" }, { id = "b" } }, { { from = "日本", to = "b", text = "語です" } })).lines)
  end)

  it("draws boxes and one lifeline row when there are no messages", function()
    assert.same({ "┌───┐    ┌───┐", "│ a │    │ b │", "└─┬─┘    └─┬─┘", "  ┆        ┆" },
      assert(draw({ { id = "a" }, { id = "b" } })).lines)
  end)

  it("repeats the participant row at 21 messages and not at 20", function()
    local m = {}
    for i = 1, 20 do m[i] = { from = "a", to = "b", text = "m" .. i } end
    local out = assert(draw({ { id = "a" }, { id = "b" } }, m))
    assert.equals("  ┆        ┆", out.lines[#out.lines])
    m[21] = { from = "a", to = "b", text = "m21" }
    out = assert(draw({ { id = "a" }, { id = "b" } }, m))
    assert.same({ "┌─┴─┐    ┌─┴─┐", "│ a │    │ b │", "└───┘    └───┘" }, { unpack(out.lines, #out.lines - 2) })
  end)
end)

describe("sequence regions", function()
  it("gives each element one shared element table and the plan's text", function()
    local out = assert(draw({ { id = "a", label = "a label that wraps over two lines" }, { id = "b" } },
      { { from = "a", to = "b", text = "go" }, { from = "b", to = "b", text = "loop" } }))
    local by_text = {}
    for _, r in ipairs(out.regions) do
      by_text[r.text] = by_text[r.text] or {}
      table.insert(by_text[r.text], r)
    end
    assert.equals(2, #by_text["a label that wraps over two lines"])
    assert.equals(by_text["a label that wraps over two lines"][1].element, by_text["a label that wraps over two lines"][2].element)
    assert.same({ kind = "participant", id = "a" }, by_text["a label that wraps over two lines"][1].element)
    assert.equals(2, #by_text["a → b: go"])
    assert.same({ kind = "message", id = 1 }, by_text["a → b: go"][1].element)
    assert.equals(2, #by_text["b ↻: loop"])
    assert.same({ kind = "message", id = 2 }, by_text["b ↻: loop"][2].element)
  end)
end)

describe("sequence properties", function()
  local function generated(seed)
    math.randomseed(seed)
    local n = math.random(1, 6)
    local ps, ms = {}, {}
    for i = 1, n do ps[i] = { id = "p" .. i, label = math.random() < 0.3 and ("participant " .. i .. " with a long name") or nil } end
    for i = 1, math.random(0, 25) do
      local words = {}
      for w = 1, math.random(1, 6) do words[w] = ({ "call", "日本", "reply", "x", "éclair", "data" })[math.random(1, 6)] end
      ms[i] = { from = "p" .. math.random(1, n), to = "p" .. math.random(1, n), text = table.concat(words, " "), reply = math.random() < 0.4 }
    end
    return ps, ms
  end

  it("connects every arrow to its two lifelines and keeps text off lifelines, over 200 generated diagrams", function()
    for seed = 1, 200 do
      local ps, ms = generated(seed)
      local out = assert(draw(ps, ms))
      local g = grid(out.lines)
      local box_h = 0
      for _, p in ipairs(ps) do
        local spec = normalize.normalize({ kind = "sequence", sequence = { participants = { p } } }, cfg)
        box_h = math.max(box_h, #spec.participants[1].lines + 2)
      end
      local lifelines = {}
      for col, ch in ipairs(g[box_h + 1]) do if ch == "┆" then lifelines[#lifelines + 1] = col end end
      assert.equals(#ps, #lifelines, "seed " .. seed)
      local spec = assert(normalize.normalize({ kind = "sequence", sequence = { participants = ps, messages = ms } }, cfg))
      local col_of = {}
      for i, p in ipairs(ps) do col_of[p.id] = lifelines[i] end
      local heads, y = 0, box_h
      for _, row in ipairs(g) do
        for _, ch in ipairs(row) do if ch == "▶" or ch == "◀" then heads = heads + 1 end end
      end
      assert.equals(#ms, heads, "seed " .. seed)
      for i, m in ipairs(spec.messages) do
        y = y + 1
        local a, b, n = col_of[m.from], col_of[m.to], #m.lines
        local label = ("seed %d message %d"):format(seed, i)
        if a == b then
          assert.equals("├", g[y + n + 1][a], label)
          assert.equals("◀", g[y + n + 3][a + 1], label)
          y = y + n + 3
        else
          local row = g[y + n + 1]
          if b > a then
            assert.equals("├", row[a], label)
            assert.equals("▶", row[b - 1], label)
          else
            assert.equals("┤", row[a], label)
            assert.equals("◀", row[b + 1], label)
          end
          y = y + n + 1
        end
      end
      local last = #ms >= 21 and #g - box_h or #g
      for row = box_h + 1, last do
        for _, col in ipairs(lifelines) do
          local ch = g[row][col]
          assert.is_truthy(({ ["┆"] = true, ["├"] = true, ["┤"] = true, ["─"] = true, ["┄"] = true })[ch],
            ("seed %d row %d col %d: %s"):format(seed, row, col, tostring(ch)))
        end
        for col, ch in ipairs(g[row]) do
          if ch == "▶" then
            assert.equals("┆", g[row][col + 1], "seed " .. seed)
            local k = col - 1
            while g[row][k] == "─" or g[row][k] == "┄" do k = k - 1 end
            assert.is_truthy(g[row][k] == "├" and vim.tbl_contains(lifelines, k), "seed " .. seed)
          elseif ch == "◀" then
            assert.equals("┆", g[row][col - 1], "seed " .. seed)
            local k = col + 1
            while g[row][k] == "─" or g[row][k] == "┄" do k = k + 1 end
            assert.is_truthy((g[row][k] == "┤" and vim.tbl_contains(lifelines, k)) or g[row][k] == "┘", "seed " .. seed)
          end
        end
      end
    end
  end)
end)

describe("sequence round 2 additions", function()
  local sequence = require("straps_diagrams.sequence")
  local function columns(participants, messages)
    local spec = assert(normalize.normalize({ kind = "sequence", sequence = { participants = participants, messages = messages } }, cfg))
    return sequence.columns(spec)
  end
  local ab = { { id = "a" }, { id = "b" } }

  it("sets a gap to text width + 3 for rightward, leftward and self messages, and a last self-message's tail to at least 5", function()
    local text = "0123456789"
    assert.equals(13, (function() local l = columns(ab, { { from = "a", to = "b", text = text } }); return l[2] - l[1] end)())
    assert.equals(13, (function() local l = columns(ab, { { from = "b", to = "a", text = text } }); return l[2] - l[1] end)())
    assert.equals(13, (function() local l = columns(ab, { { from = "a", to = "a", text = text } }); return l[2] - l[1] end)())
    local life, width = columns({ { id = "a" } }, { { from = "a", to = "a", text = "x" } })
    assert.equals(life[1] + 5, width)
    life, width = columns({ { id = "a" } }, { { from = "a", to = "a", text = "xyz" } })
    assert.equals(life[1] + 6, width)
  end)

  it("refuses a sequence diagram over max_cells", function()
    local spec = assert(normalize.normalize({ kind = "sequence", sequence = { participants = ab,
      messages = { { from = "a", to = "b", text = "hi" } } } }, cfg))
    spec.limits = { max_dummies = 600, max_cells = 20, max_route_steps = 1000000 }
    assert.same({ nil, "diagram exceeds max_cells (20)" }, { render.render(spec) })
  end)

  local function group_at(out, row, byte)
    for _, s in ipairs(out.spans) do
      if s.row == row and s.col_start <= byte and byte < s.col_end then return s.group end
    end
  end

  it("gives the leftward arrowhead a region and each glyph kind its highlight group", function()
    local out = assert(draw(ab, { { from = "a", to = "b", text = "go" }, { from = "b", to = "a", text = "back" } }))
    local found = {}
    for row, line in ipairs(out.lines) do
      for _, g in ipairs({ "▶", "◀", "┆", "a" }) do
        local byte = line:find(g, 1, true)
        if byte and not found[g] then found[g] = { row - 1, byte - 1 } end
      end
    end
    assert.equals("StrapsDiagramArrow", group_at(out, unpack(found["▶"])))
    assert.equals("StrapsDiagramArrow", group_at(out, unpack(found["◀"])))
    assert.equals("StrapsDiagramEdge", group_at(out, unpack(found["┆"])))
    assert.equals("StrapsDiagramBox", group_at(out, unpack(found["a"])))
    local left
    for _, r in ipairs(out.regions) do
      if r.row == found["◀"][1] and r.col_start == found["◀"][2] then left = r end
    end
    assert.is_not_nil(left)
    assert.same({ kind = "message", id = 2 }, left.element)
  end)
end)
