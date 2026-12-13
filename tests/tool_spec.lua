dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local diagrams = require("straps_diagrams")
local normalize = require("straps_diagrams.normalize")
diagrams.register()

local path = vim.fn.tempname()
assert.equals(0, vim.fn.writefile({ "local function parse() end", "local function check() end" }, path))

local function close_diagrams()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "strapsdiagram" and #vim.api.nvim_list_wins() > 1 then
      vim.api.nvim_win_close(win, true)
    end
  end
end
after_each(close_diagrams)

local function flow(nodes, edges, extra)
  return vim.tbl_extend("force", { kind = "flow", flow = { nodes = nodes, edges = edges } }, extra or {})
end

local cfg = diagrams.config

describe("normalize refusals", function()
  local long = string.rep("word ", 40)
  local cases = {
    { "unknown kind", { kind = "pie" }, 'kind must be "flow" or "sequence"' },
    { "missing section", { kind = "flow" }, "a flow diagram needs a flow section or a source" },
    { "other kind's section", { kind = "flow", flow = { nodes = { { id = "a" } } }, sequence = {} },
      "a flow diagram must not carry a sequence section" },
    { "unknown top-level key", { kind = "flow", flow = { nodes = { { id = "a" } } }, colour = 1 }, "input has unknown key colour" },
    { "empty nodes", flow({}), "flow.nodes must be a non-empty array" },
    { "empty id", flow({ { id = " " } }), "flow.nodes[1].id must not be empty" },
    { "tab in label", flow({ { id = "a", label = "x\ty" } }), "flow.nodes[1].label must not contain tabs or control characters" },
    { "label too long", flow({ { id = "a", label = long } }), "flow.nodes[1].label is longer than 3 lines of 24 cells" },
    { "duplicate id", flow({ { id = "a" }, { id = "a" } }), 'flow.nodes[2]: duplicate id "a"' },
    { "unknown from", flow({ { id = "a" } }, { { from = "z", to = "a" } }), 'flow.edges[1].from names unknown id "z"' },
    { "match in a ref", flow({ { id = "a", ref = { path = path, line = 1, match = "x" } } }),
      "flow.nodes[1].ref has unknown key match" },
    { "~user path", flow({ { id = "a", ref = { path = "~root/x", line = 1 } } }),
      "flow.nodes[1].ref.path must not start with ~ followed by a character other than /" },
    { "fractional line", flow({ { id = "a", ref = { path = path, line = 1.5 } } }), "flow.nodes[1].ref.line must be an integer from 1 to 2147483647" },
    { "title with newline", flow({ { id = "a" } }, nil, { title = "a\nb" }),
      "title must be a non-empty single-line string without control characters" },
    { "title too wide", flow({ { id = "a" } }, nil, { title = string.rep("x", 201) }), "title exceeds 200 cells" },
    { "bad split", flow({ { id = "a" } }, nil, { split = "tab" }), 'split must be "vertical" or "horizontal"' },
    { "message without text", { kind = "sequence", sequence = { participants = { { id = "a" } }, messages = { { from = "a", to = "a" } } } },
      "sequence.messages[1].text must be a string" },
    { "reply not boolean", { kind = "sequence", sequence = { participants = { { id = "a" } },
      messages = { { from = "a", to = "a", text = "x", reply = "yes" } } } }, "sequence.messages[1].reply must be a boolean" },
  }
  for _, case in ipairs(cases) do
    it("refuses " .. case[1], function()
      local spec, err = normalize.normalize(case[2], cfg)
      assert.is_nil(spec)
      assert.equals(case[3], err)
    end)
  end

  local limits = {
    { "max_nodes", function(n) local t = {} for i = 1, n do t[i] = { id = "n" .. i } end return flow(t) end, "flow.nodes exceeds max_nodes (%d)" },
    { "max_edges", function(n) local e = {} for i = 1, n do e[i] = { from = "a", to = "a" } end return flow({ { id = "a" } }, e) end,
      "flow.edges exceeds max_edges (%d)" },
    { "max_participants", function(n) local t = {} for i = 1, n do t[i] = { id = "p" .. i } end
      return { kind = "sequence", sequence = { participants = t } } end, "sequence.participants exceeds max_participants (%d)" },
    { "max_messages", function(n) local m = {} for i = 1, n do m[i] = { from = "a", to = "a", text = "x" } end
      return { kind = "sequence", sequence = { participants = { { id = "a" } }, messages = m } } end,
      "sequence.messages exceeds max_messages (%d)" },
  }
  for _, case in ipairs(limits) do
    it("accepts " .. case[1] .. " items and refuses one more", function()
      local n = cfg[case[1]]
      assert.is_not_nil(normalize.normalize(case[2](n), cfg))
      local _, err = normalize.normalize(case[2](n + 1), cfg)
      assert.equals(case[3]:format(n), err)
    end)
  end

  it("wraps labels at label_width and breaks words longer than the width", function()
    assert.same({ "aaa bbb", "ccc" }, normalize.wrap("aaa bbb ccc", 7))
    assert.same({ "abcde", "fg" }, normalize.wrap("abcdefg", 5))
    assert.same({ "日本", "語" }, normalize.wrap("日本語", 5))
  end)
end)

describe("show_diagram", function()
  it("reports the flow result string with title, counts, size and refs", function()
    local result = diagrams.show_diagram(flow({ { id = "parse", ref = { path = path, line = 1 } }, { id = "check" } },
      { { from = "parse", to = "check", ref = { path = path, line = 2 } } }, { title = "Pipeline" }), {})
    assert.matches("^opened a flow diagram — Pipeline %(2 nodes, 1 edges, %d+×%d+ cells; 2 references%)$", result)
  end)

  it("omits the title part and appends notes after '; '", function()
    local result = diagrams.show_diagram(flow({ { id = "a" }, { id = "b" } }, { { from = "a", to = "b" }, { from = "b", to = "a" } }), {})
    assert.matches("^opened a flow diagram %(2 nodes, 2 edges, %d+×%d+ cells; 0 references%); 1 edge drawn upward to close cycles", result)
  end)

  it("counts the refs of participants and messages in a sequence diagram", function()
    local result = diagrams.show_diagram({ kind = "sequence", sequence = { participants = { { id = "a", ref = { path = path, line = 1 } },
      { id = "b" } }, messages = { { from = "a", to = "b", text = "hi", ref = { path = path, line = 2 } } } } }, {})
    assert.matches("^opened a sequence diagram %(2 participants, 1 messages, %d+×%d+ cells; 2 references%)", result)
  end)

  it("reports the sequence result string", function()
    local result = diagrams.show_diagram({ kind = "sequence", sequence = { participants = { { id = "a" }, { id = "b" } },
      messages = { { from = "a", to = "b", text = "hi" } } } }, {})
    assert.matches("^opened a sequence diagram %(2 participants, 1 messages, %d+×%d+ cells; 0 references%)", result)
  end)

  it("draws refs to a missing file and a line past the end without refusing", function()
    local result = diagrams.show_diagram(flow({ { id = "a", ref = { path = "/no/such/file", line = 1 } },
      { id = "b", ref = { path = path, line = 999999 } } }), {})
    assert.matches("^opened a flow diagram %(2 nodes, 0 edges, %d+×%d+ cells; 2 references%)", result)
  end)

  it("refuses a diagram over max_cells", function()
    local saved = cfg.max_cells
    cfg.max_cells = 1000
    local nodes = {}
    for i = 1, 40 do nodes[i] = { id = "node number " .. i } end
    local result = diagrams.show_diagram(flow(nodes), {})
    cfg.max_cells = saved
    assert.equals("show_diagram: diagram exceeds max_cells (1000)", result)
  end)

  it("refuses over max_dummies", function()
    local saved = cfg.max_dummies
    cfg.max_dummies = 0
    local result = diagrams.show_diagram(flow({ { id = "a" }, { id = "b" }, { id = "c" } },
      { { from = "a", to = "b" }, { from = "b", to = "c" }, { from = "a", to = "c" } }), {})
    cfg.max_dummies = saved
    assert.equals("show_diagram: diagram needs 1 dummy and label nodes, over max_dummies (0)", result)
  end)

  it("refuses a dense graph over max_route_steps", function()
    local saved = cfg.max_route_steps
    cfg.max_route_steps = 10000
    local nodes, edges = {}, {}
    for i = 1, 6 do nodes[#nodes + 1] = { id = "s" .. i }; nodes[#nodes + 1] = { id = "t" .. i } end
    for i = 1, 6 do for j = 1, 6 do edges[#edges + 1] = { from = "s" .. i, to = "t" .. j } end end
    local result = diagrams.show_diagram(flow(nodes, edges), {})
    cfg.max_route_steps = saved
    assert.equals("show_diagram: max_route_steps (10000) exceeded", result)
  end)

  it("refuses a non-table input", function()
    assert.equals("show_diagram: input must be an object", diagrams.show_diagram("x", {}))
  end)
end)

describe("show_diagram additions", function()
  local registry = require("straps.registry")
  local entries = require("straps_diagrams.entries")
  local api = vim.api

  local function diagram_win()
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if vim.bo[api.nvim_win_get_buf(win)].filetype == "strapsdiagram" then return win end
    end
  end

  local function with_renderer(source, fn)
    registry.define({ name = "fn.diagrams_render", kind = "fn", source = source }, { scope = "global" })
    local ok, err = pcall(fn)
    registry.define({ name = "fn.diagrams_render", kind = "fn", source = entries.RENDER_SRC }, { scope = "global" })
    if not ok then error(err, 0) end
  end

  it("registers fn.diagrams_render and skill.diagramming", function()
    assert.is_not_nil(registry.get("fn.diagrams_render"))
    assert.is_not_nil(registry.get("skill.diagramming"))
  end)

  it("refuses renderer notes that are not an array of single-line strings", function()
    for _, notes in ipairs({ "{ 1 }", '{ "a\\nb" }', '{ x = "a" }' }) do
      local source = ([[return function(spec)
  local out = require("straps_diagrams.render").render(spec)
  out.notes = %s
  return out
end]]):format(notes)
      with_renderer(source, function()
        local result = diagrams.show_diagram(flow({ { id = "a" } }), {})
        assert.matches("^show_diagram: renderer notes must be", result, notes)
      end)
    end
  end)

  it("adds the wider-than-the-window note at one cell over the window width and not at the width", function()
    vim.cmd("silent! only!")
    diagrams.show_diagram(flow({ { id = "a" } }), {})
    local width = require("straps_diagrams.view").text_width(diagram_win())
    for _, extra in ipairs({ 0, 1 }) do
      close_diagrams()
      local source = ([[return function(spec)
  local out = require("straps_diagrams.render").render(spec)
  out.lines[1] = out.lines[1] .. string.rep(" ", %d - vim.api.nvim_strwidth(out.lines[1]))
  return out
end]]):format(width + extra)
      with_renderer(source, function()
        local result = diagrams.show_diagram(flow({ { id = "a" } }), {})
        assert.equals(extra == 1, result:find("wider than the window", 1, true) ~= nil, result)
      end)
    end
  end)

  it("passes a renderer's error string through", function()
    with_renderer([[return function() return nil, "x" end]], function()
      assert.equals("show_diagram: x", diagrams.show_diagram(flow({ { id = "a" } }), {}))
    end)
  end)

  it("refuses two components that each fit max_dummies and together exceed it", function()
    local saved = cfg.max_dummies
    cfg.max_dummies = 1
    local nodes = { { id = "a" }, { id = "b" }, { id = "c" }, { id = "x" }, { id = "y" }, { id = "z" } }
    local edges = { { from = "a", to = "b" }, { from = "b", to = "c" }, { from = "a", to = "c" },
      { from = "x", to = "y" }, { from = "y", to = "z" }, { from = "x", to = "z" } }
    local one = diagrams.show_diagram(flow({ nodes[1], nodes[2], nodes[3] }, { edges[1], edges[2], edges[3] }), {})
    local both = diagrams.show_diagram(flow(nodes, edges), {})
    cfg.max_dummies = saved
    assert.matches("^opened a flow diagram", one)
    assert.equals("show_diagram: diagram needs 2 dummy and label nodes, over max_dummies (1)", both)
  end)

  it("refuses fully connected 10-by-10 adjacent layers with max_route_steps", function()
    local nodes, edges = {}, {}
    for i = 1, 10 do nodes[#nodes + 1] = { id = "s" .. i } end
    for j = 1, 10 do nodes[#nodes + 1] = { id = "t" .. j } end
    for i = 1, 10 do for j = 1, 10 do edges[#edges + 1] = { from = "s" .. i, to = "t" .. j } end end
    assert.equals(("show_diagram: max_route_steps (%d) exceeded"):format(cfg.max_route_steps), diagrams.show_diagram(flow(nodes, edges), {}))
  end)

  it("shows a title containing % literally in the result and the winbar", function()
    local result = diagrams.show_diagram(flow({ { id = "a" } }, nil, { title = "100% done" }), {})
    assert.matches("^opened a flow diagram — 100%% done %(", result)
    assert.equals("100%% done %=g? keys", vim.wo[diagram_win()].winbar)
  end)

  it("refuses a control character in a title and a tab in a message", function()
    assert.equals("show_diagram: title must be a non-empty single-line string without control characters",
      diagrams.show_diagram(flow({ { id = "a" } }, nil, { title = "a\027b" }), {}))
    assert.equals("show_diagram: sequence.messages[1].text must not contain tabs or control characters",
      diagrams.show_diagram({ kind = "sequence", sequence = { participants = { { id = "a" } },
        messages = { { from = "a", to = "a", text = "x\ty" } } } }, {}))
  end)

  it("refuses an unknown to, a duplicate participant, sparse nodes and unknown nested keys", function()
    local cases = {
      { flow({ { id = "a" } }, { { from = "a", to = "q" } }), 'show_diagram: flow.edges[1].to names unknown id "q"' },
      { { kind = "sequence", sequence = { participants = { { id = "p" }, { id = "p" } } } },
        'show_diagram: sequence.participants[2]: duplicate id "p"' },
      { flow({ [1] = { id = "a" }, [3] = { id = "c" } }), "show_diagram: flow.nodes must be a non-empty array" },
      { flow({ { id = "a", shape = "round" } }), "show_diagram: flow.nodes[1] has unknown key shape" },
      { flow({ { id = "a", ref = { path = path, line = 1, column = 2 } } }), "show_diagram: flow.nodes[1].ref has unknown key column" },
      { { kind = "flow", flow = { nodes = { { id = "a" } }, direction = "LR" } }, "show_diagram: flow has unknown key direction" },
    }
    for _, case in ipairs(cases) do assert.equals(case[2], diagrams.show_diagram(case[1], {})) end
  end)

  it("chooses the split direction from input, then from config", function()
    vim.cmd("silent! only!")
    diagrams.show_diagram(flow({ { id = "a" } }, nil, { split = "horizontal" }), {})
    local layout = vim.fn.winlayout()
    assert.equals("col", layout[1])
    close_diagrams()
    vim.cmd("silent! only!")
    local saved = cfg.split
    cfg.split = "horizontal"
    diagrams.show_diagram(flow({ { id = "a" } }), {})
    cfg.split = saved
    assert.equals("col", vim.fn.winlayout()[1])
    close_diagrams()
    vim.cmd("silent! only!")
    diagrams.show_diagram(flow({ { id = "a" } }), {})
    assert.equals("row", vim.fn.winlayout()[1])
  end)

  it("adds the wider-than-the-window note only when the drawing is wider", function()
    vim.cmd("silent! only!")
    local nodes = {}
    for i = 1, 12 do nodes[i] = { id = "a wide node label " .. i } end
    local result = diagrams.show_diagram(flow(nodes), {})
    local width = require("straps_diagrams.view").text_width(diagram_win())
    assert.matches(("; wider than the window %%(%%d+ > %d cells%%)$"):format(width), result)
    close_diagrams()
    assert.is_nil(diagrams.show_diagram(flow({ { id = "a" } }), {}):find("wider", 1, true))
  end)

  it("puts regions on the same rows with and without a title", function()
    local input = flow({ { id = "a", ref = { path = path, line = 1 } }, { id = "b" } }, { { from = "a", to = "b" } })
    local function rows()
      diagrams.show_diagram(input, {})
      local d = require("straps_diagrams.view").get(api.nvim_win_get_buf(diagram_win()))
      local out = {}
      for row, list in pairs(d.regions) do out[#out + 1] = row .. ":" .. #list end
      table.sort(out)
      return out
    end
    local plain = rows()
    assert.is_true(#plain >= 3)
    input.title = "Titled"
    assert.same(plain, rows())
  end)

  it("refuses the sequence counterparts: missing section, the flow section, unknown from and to", function()
    local seq = { participants = { { id = "a" } }, messages = { { from = "a", to = "a", text = "x" } } }
    assert.equals("show_diagram: a sequence diagram needs a sequence section", diagrams.show_diagram({ kind = "sequence" }, {}))
    assert.equals("show_diagram: a sequence diagram must not carry a flow section",
      diagrams.show_diagram({ kind = "sequence", sequence = seq, flow = {} }, {}))
    assert.equals('show_diagram: sequence.messages[1].from names unknown id "z"', diagrams.show_diagram({ kind = "sequence",
      sequence = { participants = { { id = "a" } }, messages = { { from = "z", to = "a", text = "x" } } } }, {}))
    assert.equals('show_diagram: sequence.messages[1].to names unknown id "z"', diagrams.show_diagram({ kind = "sequence",
      sequence = { participants = { { id = "a" } }, messages = { { from = "a", to = "z", text = "x" } } } }, {}))
  end)

  it("refuses at the max_cells lower bound without calling route.lua", function()
    local route = require("straps_diagrams.route")
    local original, calls = route.route_channel, 0
    route.route_channel = function(...) calls = calls + 1; return original(...) end
    local saved = cfg.max_cells
    cfg.max_cells = 1000
    local nodes, edges = {}, {}
    for i = 1, 30 do nodes[i] = { id = "n" .. i } end
    for i = 1, 29 do edges[i] = { from = "n" .. i, to = "n" .. (i + 1) } end
    local result = diagrams.show_diagram(flow(nodes, edges), {})
    cfg.max_cells = saved
    route.route_channel = original
    assert.equals("show_diagram: diagram exceeds max_cells (1000)", result)
    assert.equals(0, calls)
  end)
end)

describe("text refusals from review", function()
  local cases = {
    { "a leading combining mark", flow({ { id = "\204\129ab" } }), "flow.nodes[1].id must not start a word with a combining character" },
    { "a word starting with a combining mark", flow({ { id = "a", label = "x \204\129bc" } }),
      "flow.nodes[1].label must not start a word with a combining character" },
    { "a no-break space id", flow({ { id = "\194\160" } }), "flow.nodes[1].id must not be empty" },
    { "an ideographic space id", flow({ { id = "\227\128\128" } }), "flow.nodes[1].id must not be empty" },
    { "a language tag character", flow({ { id = "a" .. vim.fn.nr2char(0xE0001) .. "b" } }),
      "flow.nodes[1].id must not contain tabs or control characters" },
    { "an Arabic letter mark", flow({ { id = "a" .. vim.fn.nr2char(0x61C) } }), "flow.nodes[1].id must not contain tabs or control characters" },
    { "a C1 control in a path", flow({ { id = "a", ref = { path = "/x\194\133", line = 1 } } }),
      "flow.nodes[1].ref.path must be a non-empty single-line string" },
    { "line 0", flow({ { id = "a", ref = { path = path, line = 0 } } }), "flow.nodes[1].ref.line must be an integer from 1 to 2147483647" },
    { "line 1e20", flow({ { id = "a", ref = { path = path, line = 1e20 } } }), "flow.nodes[1].ref.line must be an integer from 1 to 2147483647" },
  }
  for _, case in ipairs(cases) do
    it("refuses " .. case[1], function()
      local spec, err = normalize.normalize(case[2], cfg)
      assert.is_nil(spec)
      assert.equals(case[3], err)
    end)
  end

  it("accepts a combining mark after a base character", function()
    assert.is_not_nil(normalize.normalize(flow({ { id = "e\204\129clair" } }), cfg))
  end)

  it("measures text the same in a narrow wrapped window", function()
    vim.cmd("silent! only!")
    local wide = normalize.normalize(flow({ { id = "a日本語日本語" } }), cfg).nodes[1].width
    vim.cmd("vsplit")
    vim.cmd("vertical resize 6")
    vim.wo.wrap = true
    local narrow = normalize.normalize(flow({ { id = "a日本語日本語" } }), cfg).nodes[1].width
    vim.cmd("silent! only!")
    assert.equals(13, wide)
    assert.equals(13, narrow)
  end)
end)

describe("render error handling", function()
  it("returns an internal canvas error as nil and a reason", function()
    local canvas = require("straps_diagrams.canvas")
    local render = require("straps_diagrams.render")
    local new = canvas.new
    canvas.new = function(w, h) return new(w - 1, h) end
    for _, input in ipairs({ flow({ { id = "a" } }), { kind = "sequence", sequence = { participants = { { id = "a" } } } } }) do
      local spec = assert(normalize.normalize(input, cfg))
      spec.limits = { max_dummies = 600, max_cells = 200000, max_route_steps = 1000000 }
      local ok, out, err = pcall(render.render, spec)
      assert.is_true(ok)
      assert.is_nil(out)
      assert.matches("^internal layout error at row %d+ col %d+$", err)
    end
    canvas.new = new
  end)
end)

describe("format characters", function()
  local ranges = { 0xAD, 0x600, 0x605, 0x61C, 0x6DD, 0x70F, 0x890, 0x891, 0x8E2, 0x180E, 0x200B, 0x200F, 0x2028, 0x202E,
    0x2060, 0x2064, 0x2066, 0x206F, 0xFEFF, 0xFFF9, 0xFFFB, 0x110BD, 0x110CD, 0x13430, 0x1343F, 0x1BCA0, 0x1BCA3,
    0x1D173, 0x1D17A, 0xE0001, 0xE0020, 0xE007F }
  it("refuses the first and last code point of every format range", function()
    for _, code in ipairs(ranges) do
      local _, err = normalize.normalize(flow({ { id = "a" .. vim.fn.nr2char(code) .. "b" } }), cfg)
      assert.equals("flow.nodes[1].id must not contain tabs or control characters", err, ("U+%X"):format(code))
    end
  end)
end)

describe("normalize round 2 additions", function()
  local function node_err(node) return select(2, normalize.normalize(flow({ node }), cfg)) end

  it("accepts ref.line 2147483647 and refuses 2147483648", function()
    assert.is_not_nil(normalize.normalize(flow({ { id = "a", ref = { path = "/x", line = 2147483647 } } }), cfg))
    assert.equals("flow.nodes[1].ref.line must be an integer from 1 to 2147483647",
      node_err({ id = "a", ref = { path = "/x", line = 2147483648 } }))
  end)

  it("refuses a character that is not 1 or 2 cells wide", function()
    assert.equals("flow.nodes[1].id contains a character that is not 1 or 2 cells wide", node_err({ id = "a\255b" }))
  end)

  it("stores a ref path absolute and normalized", function()
    local cwd, home = vim.fn.getcwd(), vim.fs.normalize("~")
    local function stored(p)
      local spec = assert(normalize.normalize(flow({ { id = "a", ref = { path = p, line = 1 } } }), cfg))
      return spec.nodes[1].ref.path
    end
    local parent = vim.fs.dirname(cwd)
    assert.same({
      home, home .. "/x", cwd .. "/a", parent .. "/a", cwd .. "/b", "/abs/y", cwd .. "/$HOME/z", cwd .. "/~/x", cwd .. "/~root",
    }, { stored("~"), stored("~/x"), stored("./a"), stored("../a"), stored("a/../b"), stored("/abs/./x/../y"),
      stored("$HOME/z"), stored("./~/x"), stored("./~root") })
  end)

  it("counts the joining space when two words fill the width", function()
    assert.same({ "aaa bbb" }, normalize.wrap("aaa bbb", 7))
    assert.same({ "aaa", "bbbb" }, normalize.wrap("aaa bbbb", 7))
  end)

  it("truncates an unknown id to 60 characters in the refusal", function()
    local long = string.rep("x", 100)
    local _, err = normalize.normalize(flow({ { id = "a" } }, { { from = "a", to = long } }), cfg)
    assert.equals(("flow.edges[1].to names unknown id %q"):format(string.rep("x", 60)), err)
  end)

  it("refuses a title made only of Unicode spaces and an overlong NUL as a control character", function()
    for _, t in ipairs({ "\u{3000}", "\u{A0}\u{A0}", "\u{2003}", " " }) do
      assert.equals("title must be a non-empty single-line string without control characters",
        select(2, normalize.normalize(flow({ { id = "a" } }, nil, { title = t }), cfg)), t)
    end
    assert.equals("flow.nodes[1].id must not contain tabs or control characters", node_err({ id = "a\192\128" }))
  end)
end)

describe("normalize round 3 additions", function()
  local function node_err(node) return select(2, normalize.normalize(flow({ node }), cfg)) end
  local function title_err(t) return select(2, normalize.normalize(flow({ { id = "a" } }, nil, { title = t }), cfg)) end
  local CONTROL = "flow.nodes[1].id must not contain tabs or control characters"
  local TITLE_CONTROL = "title must be a non-empty single-line string without control characters"

  it("refuses overlong encodings of C0 controls and DEL, surrogates and code points above U+10FFFF", function()
    for _, s in ipairs({ "a\192\138b", "c\192\155[2Jd", "a\192\137", "a\224\128\137", "a\193\191", "a\237\160\128",
      "c\244\144\128\128d" }) do
      assert.equals(CONTROL, node_err({ id = s }), vim.inspect(s))
      assert.equals(TITLE_CONTROL, title_err(s), vim.inspect(s))
      assert.equals("flow.nodes[1].ref.path must be a non-empty single-line string",
        node_err({ id = "a", ref = { path = "/x" .. s, line = 1 } }), vim.inspect(s))
    end
  end)

  it("applies the per-character rules to the title", function()
    assert.equals("title contains a character that is not 1 or 2 cells wide", title_err("\255"))
    assert.equals("title must not start a word with a combining character", title_err("\204\129"))
    assert.equals("title must not start a word with a combining character", title_err("\239\184\143"))
    assert.equals("title must not start a word with a combining character", title_err("ok \204\129x"))
    assert.is_not_nil(normalize.normalize(flow({ { id = "a" } }, nil, { title = "café" }), cfg))
  end)

  it("treats every blank character alone as empty, in ids and titles", function()
    for _, code in ipairs({ 0xA0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009,
      0x200A, 0x202F, 0x205F, 0x3000, 0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0 }) do
      local s = vim.fn.nr2char(code)
      assert.equals("flow.nodes[1].id must not be empty", node_err({ id = s }), ("U+%X"):format(code))
      assert.equals(TITLE_CONTROL, title_err(s), ("U+%X"):format(code))
    end
  end)
end)

describe("normalize.absolute leading slashes", function()
  it("collapses a leading // from the path or from joining a relative path to the root directory", function()
    local cwd = vim.fn.getcwd()
    finally(function() vim.fn.chdir(cwd) end)
    vim.fn.chdir("/")
    local joined = normalize.absolute("tmp/x")
    assert.same({ "/tmp/x", "/a/b", "/a" }, { joined, normalize.absolute("//a/b"), normalize.absolute("///a") })
  end)
end)

describe("normalize overlong encodings of printable characters", function()
  it("refuses overlong two-, three- and four-byte encodings in ids and titles", function()
    for _, s in ipairs({ "a\193\129b", "x\192\160y", "\224\129\129", "\240\130\130\172", "x\248\128\128\129\129y",
      "x\252\128\128\128\129\129y", "x\245\128\128\128y" }) do
      assert.equals("flow.nodes[1].id must not contain tabs or control characters",
        select(2, normalize.normalize(flow({ { id = s } }), cfg)), vim.inspect(s))
      assert.equals("title must be a non-empty single-line string without control characters",
        select(2, normalize.normalize(flow({ { id = "a" } }, nil, { title = s }), cfg)), vim.inspect(s))
    end
    assert.is_not_nil(normalize.normalize(flow({ { id = "€ ࠀ 𐀀 ÿ" } }), cfg))
  end)
end)

describe("normalize ref.path encoding", function()
  it("refuses a ref path that is not valid UTF-8 and accepts one that is", function()
    for _, p in ipairs({ "/xa\195", "/xa\254b", "/xa\255b", "/x\191y" }) do
      assert.equals("flow.nodes[1].ref.path must be valid UTF-8",
        select(2, normalize.normalize(flow({ { id = "a", ref = { path = p, line = 1 } } }), cfg)), vim.inspect(p))
    end
    assert.is_not_nil(normalize.normalize(flow({ { id = "a", ref = { path = "/données/日本/😀.lua", line = 1 } } }), cfg))
  end)
end)
