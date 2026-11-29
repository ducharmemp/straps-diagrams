dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local diagrams = require("straps_diagrams")
local view = require("straps_diagrams.view")
local api = vim.api
diagrams.register()

local uv = vim.uv or vim.loop
local root = uv.fs_realpath(vim.fn.tempname()) or vim.fn.tempname()
vim.fn.mkdir(root, "p")
root = uv.fs_realpath(root)
local src = root .. "/src.lua"
local lines = {}
for i = 1, 40 do lines[i] = "line " .. i end
vim.fn.writefile(lines, src)
teardown(function() vim.fn.delete(root, "rf") end)

local function reset()
  vim.cmd("silent! only!")
  vim.cmd("enew!")
  for _, b in ipairs(api.nvim_list_bufs()) do
    if b ~= api.nvim_get_current_buf() then pcall(api.nvim_buf_delete, b, { force = true }) end
  end
end
before_each(reset)

local function diagram_win()
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if vim.bo[api.nvim_win_get_buf(win)].filetype == "strapsdiagram" then return win end
  end
end

local function flow_input(extra)
  return vim.tbl_extend("force", { kind = "flow", flow = {
    nodes = { { id = "first", ref = { path = src, line = 10 } }, { id = "second", ref = { path = src, line = 30 } } },
    edges = { { from = "first", to = "second" } } } }, extra or {})
end

local function feed(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "x", false)
end

describe("diagram window", function()
  it("opens a right split without taking focus, with name, filetype and options", function()
    local start = api.nvim_get_current_win()
    assert.matches("^opened", diagrams.show_diagram(flow_input({ title = "100% done" }), {}))
    local win = diagram_win()
    assert.equals(start, api.nvim_get_current_win())
    local b = api.nvim_win_get_buf(win)
    assert.matches("^straps://diagram/%d+$", api.nvim_buf_get_name(b))
    assert.is_false(vim.bo[b].modifiable)
    assert.is_false(vim.wo[win].wrap)
    assert.equals("100%% done %=g? keys", vim.wo[win].winbar)
    local wins = api.nvim_tabpage_list_wins(0)
    assert.equals(2, #wins)
    assert.is_true(api.nvim_win_get_position(win)[2] > 0)
  end)

  it("reuses the diagram window for the next diagram and opens a horizontal split on request", function()
    diagrams.show_diagram(flow_input(), {})
    local win = diagram_win()
    diagrams.show_diagram(flow_input(), {})
    assert.equals(win, diagram_win())
    assert.equals(2, #api.nvim_tabpage_list_wins(0))
    reset()
    diagrams.show_diagram(flow_input({ split = "horizontal" }), {})
    assert.is_true(api.nvim_win_get_position(diagram_win())[1] > 0)
  end)

  it("applies the highlight groups as default links", function()
    diagrams.show_diagram(flow_input(), {})
    for group, target in pairs({ StrapsDiagramBox = "Function", StrapsDiagramEdge = "Comment",
      StrapsDiagramArrow = "Special", StrapsDiagramRef = "Underlined" }) do
      assert.equals(target, api.nvim_get_hl(0, { name = group }).link)
    end
    local b = api.nvim_win_get_buf(diagram_win())
    local marks = api.nvim_buf_get_extmarks(b, api.nvim_create_namespace(view.NAMESPACE), 0, -1, { details = true })
    local groups = {}
    for _, m in ipairs(marks) do groups[m[4].hl_group] = true end
    assert.is_true(groups.StrapsDiagramRef and groups.StrapsDiagramBox and groups.StrapsDiagramArrow and groups.StrapsDiagramEdge)
  end)

  it("keeps at most 20 diagrams", function()
    for _ = 1, 22 do diagrams.show_diagram(flow_input(), {}) end
    local n = 0
    for _, b in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_get_name(b):match("^straps://diagram/") then n = n + 1 end
    end
    assert.equals(20, n)
  end)
end)

describe("references", function()
  it("]e and [e step through refs and open them in a preview window, keeping focus", function()
    diagrams.show_diagram(flow_input(), {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    api.nvim_win_set_cursor(win, { 1, 0 })
    feed("]e")
    assert.equals(win, api.nvim_get_current_win())
    local preview
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_buf_get_name(api.nvim_win_get_buf(w)) == src then preview = w end
    end
    assert.is_not_nil(preview)
    assert.equals(10, api.nvim_win_get_cursor(preview)[1])
    feed("]e")
    assert.equals(30, api.nvim_win_get_cursor(preview)[1])
    feed("[e")
    assert.equals(10, api.nvim_win_get_cursor(preview)[1])
    assert.equals(3, #api.nvim_tabpage_list_wins(0))
  end)

  it("gf at the cursor opens the ref, skipping a winfixbuf window", function()
    vim.wo.winfixbuf = true
    diagrams.show_diagram(flow_input(), {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    local d = view.get(api.nvim_win_get_buf(win))
    local r = d.ordered[1]
    api.nvim_win_set_cursor(win, { r.row + 1, r.col_start })
    feed("gf")
    local shown = {}
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do shown[api.nvim_buf_get_name(api.nvim_win_get_buf(w))] = w end
    assert.is_not_nil(shown[src])
    assert.is_true(#api.nvim_tabpage_list_wins(0) == 3)
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if vim.wo[w].winfixbuf then assert.are_not.equal(src, api.nvim_buf_get_name(api.nvim_win_get_buf(w))) end
    end
  end)

  it("refuses at jump time when the ref file became a FIFO", function()
    local swap = root .. "/swap.lua"
    vim.fn.writefile({ "a", "b" }, swap)
    diagrams.show_diagram({ kind = "flow", flow = { nodes = { { id = "x", ref = { path = swap, line = 2 } } } } }, {})
    os.remove(swap)
    assert.equals(0, os.execute("mkfifo " .. vim.fn.shellescape(swap)))
    finally(function() os.remove(swap) end)
    local bufload, loads = vim.fn.bufload, 0
    vim.fn.bufload = function() loads = loads + 1; error("bufload called on a FIFO") end
    finally(function() vim.fn.bufload = bufload end)
    local seen, notify = {}, vim.notify
    vim.notify = function(msg) seen[#seen + 1] = msg end
    finally(function() vim.notify = notify end)
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    vim.notify, vim.fn.bufload = notify, bufload
    assert.equals(0, loads)
    assert.matches("not a regular file", seen[1])
  end)

  it("clamps the line to the file's current length", function()
    local short = root .. "/short.lua"
    vim.fn.writefile(lines, short)
    diagrams.show_diagram({ kind = "flow", flow = { nodes = { { id = "x", ref = { path = short, line = 40 } } } } }, {})
    vim.fn.writefile({ "1", "2", "3", "4", "5" }, short)
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    local found
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_buf_get_name(api.nvim_win_get_buf(w)) == short then found = api.nvim_win_get_cursor(w)[1] end
    end
    assert.equals(5, found)
  end)
end)

describe("preview window eligibility", function()
  before_each(reset)

  it("does not reuse a winfixbuf window that already shows the target", function()
    vim.cmd.edit(vim.fn.fnameescape(src))
    local fixed = api.nvim_get_current_win()
    vim.wo[fixed].winfixbuf = true
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    assert.equals(1, api.nvim_win_get_cursor(fixed)[1])
    assert.equals(3, #api.nvim_tabpage_list_wins(0))
    vim.wo[fixed].winfixbuf = false
  end)

  it("reuses an ordinary window that already shows the target", function()
    vim.cmd.edit(vim.fn.fnameescape(src))
    local plain = api.nvim_get_current_win()
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    assert.equals(10, api.nvim_win_get_cursor(plain)[1])
    assert.equals(2, #api.nvim_tabpage_list_wins(0))
  end)
end)

describe("preview window eligibility for views", function()
  before_each(reset)

  it("does not reuse a w:straps_view window that already shows the target", function()
    vim.cmd.edit(vim.fn.fnameescape(src))
    local tagged = api.nvim_get_current_win()
    vim.w[tagged].straps_view = "other"
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    assert.equals(1, api.nvim_win_get_cursor(tagged)[1])
    assert.equals(3, #api.nvim_tabpage_list_wins(0))
    vim.w[tagged].straps_view = nil
  end)
end)

local function window_showing(name)
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    if api.nvim_buf_get_name(api.nvim_win_get_buf(w)) == name then return w end
  end
end

local function capture_notify(fn)
  local seen, notify = {}, vim.notify
  vim.notify = function(msg) seen[#seen + 1] = msg end
  local ok, err = pcall(fn)
  vim.notify = notify
  if not ok then error(err, 0) end
  return seen
end

local function files(n)
  local out = {}
  for i = 1, n do
    out[i] = root .. "/file" .. i .. ".lua"
    vim.fn.writefile(lines, out[i])
  end
  return out
end

local function multi_input(paths)
  local nodes = {}
  for i, p in ipairs(paths) do nodes[i] = { id = "n" .. i, ref = { path = p, line = i } } end
  return { kind = "flow", flow = { nodes = nodes } }
end

local registry = require("straps.registry")
local entries = require("straps_diagrams.entries")
local function with_renderer(source, fn)
  registry.define({ name = "fn.diagrams_render", kind = "fn", source = source }, { scope = "global" })
  local ok, err = pcall(fn)
  registry.define({ name = "fn.diagrams_render", kind = "fn", source = entries.RENDER_SRC }, { scope = "global" })
  if not ok then error(err, 0) end
end

describe("stepping", function()
  it("visits each element once at its first region, in order, and wraps; three files use one preview window", function()
    local paths = files(3)
    local input = multi_input(paths)
    input.flow.nodes[2].label = "a label long enough to wrap over two lines"
    diagrams.show_diagram(input, {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    api.nvim_win_set_cursor(win, { 1, 0 })
    local d = view.get(api.nvim_win_get_buf(win))
    local firsts = {}
    for _, r in ipairs(d.ordered) do
      if r.ref and not firsts[r.element.id] then firsts[r.element.id] = r; firsts[#firsts + 1] = r end
    end
    assert.equals(3, #firsts)
    local visited = {}
    for k = 1, 4 do
      feed("]e")
      local pos = api.nvim_win_get_cursor(win)
      visited[k] = { pos[1] - 1, pos[2] }
      assert.equals(win, api.nvim_get_current_win())
      assert.equals(3, #api.nvim_tabpage_list_wins(0))
    end
    assert.same({ { firsts[1].row, firsts[1].col_start }, { firsts[2].row, firsts[2].col_start },
      { firsts[3].row, firsts[3].col_start }, { firsts[1].row, firsts[1].col_start } }, visited)
    feed("[e")
    local pos = api.nvim_win_get_cursor(win)
    assert.same({ firsts[3].row, firsts[3].col_start }, { pos[1] - 1, pos[2] })
  end)

  it("<CR> and gf open the ref and keep focus and the diagram", function()
    for _, key in ipairs({ "<CR>", "gf" }) do
      reset()
      diagrams.show_diagram(flow_input(), {})
      local win = diagram_win()
      local b = api.nvim_win_get_buf(win)
      api.nvim_set_current_win(win)
      local r = view.get(b).ordered[1]
      api.nvim_win_set_cursor(win, { r.row + 1, r.col_start })
      feed(key)
      assert.equals(win, api.nvim_get_current_win())
      assert.equals(b, api.nvim_win_get_buf(win))
      assert.equals(10, api.nvim_win_get_cursor(window_showing(src))[1])
    end
  end)
end)

describe("preview window choice", function()
  it("skips a session window and a float that show the session buffer", function()
    vim.cmd.edit(vim.fn.fnameescape(src))
    local session = api.nvim_get_current_win()
    vim.b.straps_session = true
    local float = api.nvim_open_win(api.nvim_get_current_buf(), false, { relative = "editor", row = 1, col = 1, width = 20, height = 3 })
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    assert.equals(1, api.nvim_win_get_cursor(session)[1])
    assert.equals(1, api.nvim_win_get_cursor(float)[1])
    vim.b[api.nvim_win_get_buf(session)].straps_session = nil
    api.nvim_win_close(float, true)
  end)

  it("skips a floating window that shows the target", function()
    local b = vim.fn.bufadd(src)
    vim.fn.bufload(b)
    local float = api.nvim_open_win(b, false, { relative = "editor", row = 1, col = 1, width = 20, height = 3 })
    assert.is_false(view.eligible(float))
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    assert.equals(1, api.nvim_win_get_cursor(float)[1])
    api.nvim_win_close(float, true)
  end)

  it("gives a tab holding only the session and diagram windows a preview split below the diagram, with global options", function()
    vim.b.straps_session = true
    vim.o.number, vim.o.list, vim.o.conceallevel, vim.o.winbar = true, true, 1, "GLOBALBAR"
    diagrams.show_diagram(flow_input(), {})
    assert.equals("GLOBALBAR", vim.go.winbar)
    local win = diagram_win()
    api.nvim_set_current_win(win)
    feed("]e")
    local preview = window_showing(src)
    assert.equals(api.nvim_win_get_position(win)[2], api.nvim_win_get_position(preview)[2])
    assert.is_true(api.nvim_win_get_position(preview)[1] > api.nvim_win_get_position(win)[1])
    assert.is_false(vim.wo[preview].winfixbuf)
    assert.same({ true, true, true, 1, "GLOBALBAR" },
      { vim.wo[preview].number, vim.wo[preview].list, vim.wo[preview].wrap, vim.wo[preview].conceallevel, vim.wo[preview].winbar })
    api.nvim_win_call(win, function() vim.cmd("enew") end)
    assert.equals("GLOBALBAR", vim.wo[win].winbar)
    vim.o.number, vim.o.list, vim.o.conceallevel, vim.o.winbar = false, false, 0, ""
    vim.b[api.nvim_get_current_buf()].straps_session = nil
  end)

  it("skips the last preview window when it holds a modified buffer that cannot be hidden", function()
    local paths = files(2)
    local hidden = vim.o.hidden
    vim.o.hidden = false
    diagrams.show_diagram(multi_input(paths), {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    api.nvim_win_set_cursor(win, { 1, 0 })
    feed("]e")
    local first = window_showing(paths[1])
    api.nvim_buf_set_lines(api.nvim_win_get_buf(first), 0, 1, false, { "edited" })
    assert.is_false(view.eligible(first))
    feed("]e")
    vim.o.hidden = hidden
    assert.equals(paths[1], api.nvim_buf_get_name(api.nvim_win_get_buf(first)))
    assert.are_not.equal(first, window_showing(paths[2]))
    vim.bo[api.nvim_win_get_buf(first)].modified = false
  end)

  it("falls through to the next window when nvim_win_set_buf fails", function()
    local paths = files(2)
    diagrams.show_diagram(multi_input(paths), {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    api.nvim_win_set_cursor(win, { 1, 0 })
    feed("]e")
    local first = window_showing(paths[1])
    local set_buf = api.nvim_win_set_buf
    api.nvim_win_set_buf = function(w, b)
      if w == first then error("forced failure") end
      return set_buf(w, b)
    end
    local ok, err = pcall(feed, "]e")
    api.nvim_win_set_buf = set_buf
    assert(ok, err)
    local second = window_showing(paths[2])
    assert.is_not_nil(second)
    assert.are_not.equal(first, second)
  end)

  it("keeps one preview window per tab", function()
    local paths = files(2)
    diagrams.show_diagram(multi_input(paths), {})
    api.nvim_set_current_win(diagram_win())
    api.nvim_win_set_cursor(0, { 1, 0 })
    feed("]e")
    local tab1_preview = window_showing(paths[1])
    vim.cmd("tabnew")
    diagrams.show_diagram(multi_input(paths), {})
    api.nvim_set_current_win(diagram_win())
    api.nvim_win_set_cursor(0, { 1, 0 })
    feed("]e")
    feed("]e")
    assert.equals(3, #api.nvim_tabpage_list_wins(0))
    assert.is_not_nil(window_showing(paths[2]))
    vim.cmd("tabclose!")
    assert.equals(paths[1], api.nvim_buf_get_name(api.nvim_win_get_buf(tab1_preview)))
  end)

  it("previews the buffer the user opened through a symlink with unsaved edits", function()
    local link = root .. "/link.lua"
    vim.fn.delete(link)
    assert(uv.fs_symlink(src, link))
    vim.cmd.edit(vim.fn.fnameescape(link))
    local user_buf = api.nvim_get_current_buf()
    api.nvim_buf_set_lines(user_buf, 0, 1, false, { "unsaved" })
    vim.cmd("enew")
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    api.nvim_win_set_cursor(0, { 1, 0 })
    feed("]e")
    local shown = false
    for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
      if api.nvim_win_get_buf(w) == user_buf then shown = true end
    end
    assert.is_true(shown)
    vim.bo[user_buf].modified = false
  end)
end)

describe("highlights and inspection", function()
  it("marks a ref-bearing label cell StrapsDiagramRef and an unreferenced label StrapsDiagramBox", function()
    diagrams.show_diagram({ kind = "flow", flow = { nodes = { { id = "first", ref = { path = src, line = 1 } }, { id = "other" } } } }, {})
    local b = api.nvim_win_get_buf(diagram_win())
    local d = view.get(b)
    local ns = api.nvim_create_namespace(view.NAMESPACE)
    for _, r in ipairs(d.ordered) do
      local marks = api.nvim_buf_get_extmarks(b, ns, { r.row, r.col_start }, { r.row, r.col_start }, { details = true, overlap = true })
      local groups = {}
      for _, m in ipairs(marks) do groups[m[4].hl_group] = true end
      assert.is_true(groups[r.ref and "StrapsDiagramRef" or "StrapsDiagramBox"], r.text)
    end
  end)

  it("places no highlight extmarks with highlight = false", function()
    local saved = diagrams.config.highlight
    diagrams.config.highlight = false
    diagrams.show_diagram(flow_input(), {})
    diagrams.config.highlight = saved
    local b = api.nvim_win_get_buf(diagram_win())
    assert.same({}, api.nvim_buf_get_extmarks(b, api.nvim_create_namespace(view.NAMESPACE), 0, -1, {}))
  end)

  it("g? lists the keys", function()
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    local seen = capture_notify(function() feed("g?") end)
    for _, key in ipairs({ "gf / Enter", "]e / [e", ":ls" }) do assert.is_truthy(seen[1]:find(key, 1, true)) end
  end)

  it("lists every region under the cursor, two at one cell included", function()
    local source = [[return function(spec)
  local out = require("straps_diagrams.render").render(spec)
  local r = out.regions[1]
  out.regions[#out.regions + 1] = { row = r.row, col_start = r.col_start, col_end = r.col_end, text = "second region",
    element = { kind = "node", id = "extra" } }
  return out
end]]
    with_renderer(source, function() diagrams.show_diagram(flow_input(), {}) end)
    local win = diagram_win()
    api.nvim_set_current_win(win)
    local b = api.nvim_win_get_buf(win)
    local r = view.get(b).ordered[1]
    api.nvim_win_set_cursor(win, { r.row + 1, r.col_start })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b })
    local marks = api.nvim_buf_get_extmarks(b, api.nvim_create_namespace(view.INSPECTION_NAMESPACE), 0, -1, { details = true })
    assert.equals(1, #marks)
    local texts = {}
    for i, l in ipairs(marks[1][4].virt_lines) do texts[i] = l[1][1] end
    assert.equals(2, #texts)
    assert.equals(("first  (%s:10)"):format(vim.fn.fnamemodify(src, ":~:.")), texts[1])
    assert.equals("second region", texts[2])
  end)
end)

describe("history", function()
  it("refuses a new diagram when all 20 retained diagrams are on screen", function()
    for _ = 1, 20 do
      vim.cmd("tabnew")
      assert.matches("^opened", diagrams.show_diagram(flow_input(), {}))
    end
    vim.cmd("tabnew")
    local result = diagrams.show_diagram(flow_input(), {})
    assert.equals("show_diagram: diagram history is full; close a diagram window before opening a new diagram", result)
    vim.cmd("silent! tabonly!")
  end)
end)

describe("review additions", function()
  it("skips a nofile window and a location-list window that show the target", function()
    vim.cmd.edit(vim.fn.fnameescape(src))
    local plain = api.nvim_get_current_win()
    vim.fn.setloclist(plain, { { filename = src, lnum = 3 } })
    vim.cmd("lopen")
    local loclist = api.nvim_get_current_win()
    vim.cmd("new")
    local scratch = api.nvim_get_current_win()
    vim.bo.buftype = "nofile"
    assert.is_false(view.eligible(loclist))
    assert.is_false(view.eligible(scratch))
    vim.bo[api.nvim_win_get_buf(plain)].buftype = ""
    api.nvim_win_close(plain, true)
    diagrams.show_diagram(flow_input(), {})
    api.nvim_set_current_win(diagram_win())
    feed("]e")
    local preview = window_showing(src)
    assert.is_not_nil(preview)
    assert.are_not.equal(loclist, preview)
    assert.are_not.equal(scratch, preview)
  end)

  it("deletes a buffer it added when bufload fails, and notifies", function()
    diagrams.show_diagram(flow_input(), {})
    if vim.fn.bufexists(src) == 1 then vim.cmd("bwipeout! " .. vim.fn.fnameescape(src)) end
    local id = api.nvim_create_autocmd("BufReadPre", { pattern = "*", callback = function() error("boom") end })
    api.nvim_set_current_win(diagram_win())
    local seen = capture_notify(function() feed("]e") end)
    api.nvim_del_autocmd(id)
    assert.matches("^straps_diagrams: cannot load " .. vim.pesc(src) .. ": .*boom", seen[1])
    assert.equals(0, vim.fn.bufexists(src))
  end)

  it("sets the diagram window's options locally and gives a split preview the user's global options", function()
    vim.o.number, vim.o.wrap, vim.o.spell = true, true, false
    vim.wo[0][0].spell = true
    vim.b.straps_session = true
    diagrams.show_diagram(flow_input(), {})
    local win = diagram_win()
    assert.is_false(vim.wo[win].number)
    assert.is_false(vim.wo[win].spell)
    assert.is_true(vim.go.number)
    assert.is_true(vim.go.wrap)
    api.nvim_set_current_win(win)
    feed("]e")
    local preview = window_showing(src)
    assert.is_true(vim.wo[preview].number)
    assert.is_true(vim.wo[preview].wrap)
    assert.is_false(vim.wo[preview].spell)
    vim.b[api.nvim_win_get_buf(api.nvim_tabpage_list_wins(0)[1])].straps_session = nil
    vim.o.number, vim.o.spell = false, false
  end)
end)

describe("round 2 additions", function()
  it("evicts the oldest hidden diagram before the one in the reused window", function()
    local bufs = {}
    for i = 1, 20 do
      vim.cmd("tabnew")
      assert.matches("^opened", diagrams.show_diagram(flow_input(), {}))
      bufs[i] = api.nvim_win_get_buf(diagram_win())
    end
    vim.cmd("tabnext 6")
    assert.equals(bufs[5], api.nvim_win_get_buf(diagram_win()))
    vim.cmd("tabclose")
    vim.cmd("tablast")
    assert.matches("^opened", diagrams.show_diagram(flow_input(), {}))
    assert.is_false(api.nvim_buf_is_valid(bufs[5]))
    assert.is_true(api.nvim_buf_is_valid(bufs[20]))
    vim.cmd("silent! tabonly!")
  end)

  it("uses a window whose modified buffer has bufhidden=hide or is shown twice, and skips another tab's window", function()
    local hidden = vim.o.hidden
    vim.o.hidden = false
    vim.cmd("enew")
    local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
    api.nvim_buf_set_lines(0, 0, -1, false, { "edit" })
    assert.is_false(view.eligible(win))
    vim.bo.bufhidden = "hide"
    assert.is_true(view.eligible(win))
    vim.bo.bufhidden = ""
    vim.cmd("split")
    assert.is_true(view.eligible(win))
    vim.cmd("tabnew")
    assert.is_false(view.eligible(win))
    vim.o.hidden = hidden
    vim.bo[buf].modified = false
    vim.cmd("silent! tabonly!")
  end)

  it("refuses a renderer region whose ref path is relative", function()
    local source = [[return function(spec)
  local out = require("straps_diagrams.render").render(spec)
  for _, r in ipairs(out.regions) do if r.ref then r.ref = { path = "src.lua", line = 1 } end end
  return out
end]]
    with_renderer(source, function()
      assert.matches("^show_diagram: invalid diagram region %d+$", diagrams.show_diagram(flow_input(), {}))
    end)
  end)

  it("lists a loaded target and centres the ref line in the preview after a short jump", function()
    diagrams.show_diagram({ kind = "flow", flow = { nodes = { { id = "first", ref = { path = src, line = 10 } },
      { id = "second", ref = { path = src, line = 13 } } }, edges = { { from = "first", to = "second" } } } }, {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    api.nvim_win_set_cursor(win, { 1, 0 })
    feed("]e")
    local preview = window_showing(src)
    assert.is_true(vim.bo[api.nvim_win_get_buf(preview)].buflisted)
    api.nvim_win_set_height(preview, 7)
    api.nvim_win_call(preview, function() vim.cmd("normal! zz") end)
    assert.equals(7, vim.fn.getwininfo(preview)[1].topline)
    feed("]e")
    assert.equals(13, api.nvim_win_get_cursor(preview)[1])
    assert.equals(10, vim.fn.getwininfo(preview)[1].topline)
  end)
end)

describe("unchecked refs", function()
  it("notifies no such file when opening a ref to a missing file", function()
    diagrams.show_diagram({ kind = "flow", flow = { nodes = { { id = "gone", ref = { path = root .. "/gone.lua", line = 3 } } } } }, {})
    api.nvim_set_current_win(diagram_win())
    local seen = capture_notify(function() feed("]e") end)
    assert.equals("straps_diagrams: no such file: " .. root .. "/gone.lua", seen[1])
    assert.equals(1, #api.nvim_tabpage_list_wins(0) - 1)
  end)

  it("opens a renderer's absolute ref containing .. at its line", function()
    local source = ([[return function(spec)
  local out = require("straps_diagrams.render").render(spec)
  for _, r in ipairs(out.regions) do if r.ref then r.ref = { path = %q, line = 7 } end end
  return out
end]]):format(root .. "/nothing/../src.lua")
    with_renderer(source, function() diagrams.show_diagram(flow_input(), {}) end)
    api.nvim_set_current_win(diagram_win())
    local seen = capture_notify(function() feed("]e") end)
    assert.same({}, seen)
    assert.equals(7, api.nvim_win_get_cursor(window_showing(src))[1])
  end)

  it("shows the given path through a symlinked directory and opens its target", function()
    local link = root .. "/linkdir"
    assert(uv.fs_symlink(root, link))
    finally(function() uv.fs_unlink(link) end)
    diagrams.show_diagram({ kind = "flow", flow = { nodes = { { id = "first", ref = { path = link .. "/src.lua", line = 10 } } } } }, {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    local b = api.nvim_win_get_buf(win)
    local r = view.get(b).ordered[1]
    api.nvim_win_set_cursor(win, { r.row + 1, r.col_start })
    api.nvim_exec_autocmds("CursorMoved", { buffer = b })
    local marks = api.nvim_buf_get_extmarks(b, api.nvim_create_namespace(view.INSPECTION_NAMESPACE), 0, -1, { details = true })
    local text = marks[1][4].virt_lines[1][1][1]
    feed("]e")
    assert.equals(("first  (%s:10)"):format(vim.fn.fnamemodify(link .. "/src.lua", ":~:.")), text)
    assert.equals(10, api.nvim_win_get_cursor(window_showing(src))[1])
  end)
end)

describe("reopened diagrams", function()
  it("keeps the diagram options when a retained diagram is reopened with :buffer, and restores the window's own on leaving", function()
    local saved_number, saved_wrap = vim.o.number, vim.o.wrap
    finally(function() vim.o.number, vim.o.wrap = saved_number, saved_wrap end)
    vim.o.number, vim.o.wrap = true, true
    diagrams.show_diagram(flow_input(), {})
    local b = api.nvim_win_get_buf(diagram_win())
    api.nvim_win_close(diagram_win(), true)
    vim.cmd("enew")
    local user = api.nvim_get_current_win()
    assert.is_true(vim.wo[user].number)
    vim.cmd("buffer " .. b)
    local shown = { vim.wo[user].number, vim.wo[user].wrap, vim.wo[user].signcolumn }
    vim.cmd("buffer #")
    local back = { vim.wo[user].number, vim.wo[user].wrap }
    assert.same({ false, false, "no" }, shown)
    assert.same({ true, true }, back)
  end)
end)

describe("round 3 view additions", function()
  it("deletes the buffer it added when no window can show the target", function()
    diagrams.show_diagram(flow_input(), {})
    if vim.fn.bufexists(src) == 1 then vim.cmd("bwipeout! " .. vim.fn.fnameescape(src)) end
    api.nvim_set_current_win(diagram_win())
    local show = view.show_in_preview
    view.show_in_preview = function() return nil, "no window" end
    finally(function() view.show_in_preview = show end)
    local seen = capture_notify(function() feed("]e") end)
    view.show_in_preview = show
    assert.equals("straps_diagrams: no window", seen[1])
    assert.equals(0, vim.fn.bufexists(src))
  end)

  it("closes a split it created when showing the target there fails, and reports the failure", function()
    vim.b.straps_session = true
    diagrams.show_diagram(flow_input(), {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    local before = #api.nvim_tabpage_list_wins(0)
    local set_buf = api.nvim_win_set_buf
    finally(function() api.nvim_win_set_buf = set_buf end)
    api.nvim_win_set_buf = function() error("forced failure") end
    local seen = capture_notify(function() feed("]e") end)
    api.nvim_win_set_buf = set_buf
    vim.b[api.nvim_win_get_buf(api.nvim_tabpage_list_wins(0)[1])].straps_session = nil
    assert.equals(before, #api.nvim_tabpage_list_wins(0))
    assert.matches("^straps_diagrams: cannot show the reference: .*forced failure", seen[1])
  end)

  it("treats a window with a modified buffer as eligible when 'hidden' is set", function()
    local hidden = vim.o.hidden
    finally(function() vim.o.hidden = hidden end)
    vim.o.hidden = true
    vim.cmd("enew")
    api.nvim_buf_set_lines(0, 0, -1, false, { "edit" })
    local eligible = view.eligible(api.nvim_get_current_win())
    vim.bo.modified = false
    assert.is_true(eligible)
  end)

  local function inspection_marks(b)
    return api.nvim_buf_get_extmarks(b, api.nvim_create_namespace(view.INSPECTION_NAMESPACE), 0, -1, {})
  end

  it("scopes inspection lines to the diagram window and clears them on leaving it", function()
    diagrams.show_diagram(flow_input(), {})
    local win = diagram_win()
    api.nvim_set_current_win(win)
    local b = api.nvim_win_get_buf(win)
    local r = view.get(b).ordered[1]
    api.nvim_win_set_cursor(win, { r.row + 1, r.col_start })
    api.nvim_exec_autocmds("CursorMoved", { buffer = b })
    assert.equals(1, #inspection_marks(b))
    if api.nvim__ns_get then
      assert.same({ win }, api.nvim__ns_get(api.nvim_create_namespace(view.INSPECTION_NAMESPACE)).wins)
    end
    vim.cmd("wincmd p")
    assert.equals(0, #inspection_marks(b))
  end)

  it("closes a window it created and restores a reused window's buffer when filling it fails", function()
    local set_name = api.nvim_buf_set_name
    local function failing(fn)
      api.nvim_buf_set_name = function() error("fill failure") end
      local ok, result = pcall(fn)
      api.nvim_buf_set_name = set_name
      assert(ok, result)
      return result
    end
    local wins = #api.nvim_tabpage_list_wins(0)
    local first = failing(function() return diagrams.show_diagram(flow_input(), {}) end)
    assert.matches("^show_diagram: .*fill failure", first)
    assert.equals(wins, #api.nvim_tabpage_list_wins(0))
    assert.matches("^opened", diagrams.show_diagram(flow_input(), {}))
    local win = diagram_win()
    local shown = api.nvim_win_get_buf(win)
    local second = failing(function() return diagrams.show_diagram(flow_input(), {}) end)
    assert.matches("^show_diagram: .*fill failure", second)
    assert.equals(shown, api.nvim_win_get_buf(win))
    local set_buf, calls = api.nvim_win_set_buf, 0
    api.nvim_win_set_buf = function(w, b)
      calls = calls + 1
      set_buf(w, b)
      if calls == 1 then error("fill failure after set_buf") end
    end
    local ok, third = pcall(diagrams.show_diagram, flow_input(), {})
    api.nvim_win_set_buf = set_buf
    assert(ok, third)
    assert.matches("^show_diagram: .*fill failure after set_buf", third)
    assert.equals(shown, api.nvim_win_get_buf(win))
  end)
end)
