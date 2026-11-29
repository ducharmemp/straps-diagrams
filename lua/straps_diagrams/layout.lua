local M = {}

M.GAP = 2
M.SWEEPS = 12
M.TRANSPOSE_PASSES = 4
M.MEDIAN_PASSES = 6

local function strwidth(s) return vim.fn.strdisplaywidth(s) end

function M.loop_lines(loop)
  if not loop.lines then return { "↻" } end
  local out = {}
  for k, line in ipairs(loop.lines) do out[k] = (k == 1 and "↻ " or "  ") .. line end
  return out
end

local function remove_cycles(nodes, edges)
  local index_of = {}
  for i, n in ipairs(nodes) do index_of[n.id] = i end
  local out = {}
  for i = 1, #nodes do out[i] = {} end
  local loops, arcs = {}, {}
  for i = 1, #nodes do loops[i] = {} end
  for _, e in ipairs(edges) do
    local a, b = index_of[e.from], index_of[e.to]
    if a == b then
      loops[a][#loops[a] + 1] = e
    else
      local arc = { edge = e, u = a, v = b, reversed = false }
      arcs[#arcs + 1] = arc
      out[a][#out[a] + 1] = arc
    end
  end
  local state = {}
  for root = 1, #nodes do
    if not state[root] then
      local stack = { { root, 1 } }
      state[root] = 1
      while #stack > 0 do
        local top = stack[#stack]
        local u, k = top[1], top[2]
        local arc = out[u][k]
        if not arc then
          state[u] = 2
          stack[#stack] = nil
        else
          top[2] = k + 1
          if state[arc.v] == 1 then
            arc.reversed = true
          elseif not state[arc.v] then
            state[arc.v] = 1
            stack[#stack + 1] = { arc.v, 1 }
          end
        end
      end
    end
  end
  for _, arc in ipairs(arcs) do
    if arc.reversed then arc.u, arc.v = arc.v, arc.u end
    arc.minlen = arc.edge.lines and 2 or 1
  end
  return arcs, loops
end

local function assign_layers(n, arcs)
  local indeg, outs, ins = {}, {}, {}
  for i = 1, n do indeg[i], outs[i], ins[i] = 0, {}, {} end
  for _, arc in ipairs(arcs) do
    indeg[arc.v] = indeg[arc.v] + 1
    outs[arc.u][#outs[arc.u] + 1] = arc
    ins[arc.v][#ins[arc.v] + 1] = arc
  end
  local layer, queue, head = {}, {}, 1
  for i = 1, n do
    if indeg[i] == 0 then queue[#queue + 1] = i end
  end
  while head <= #queue do
    local u = queue[head]
    head = head + 1
    layer[u] = layer[u] or 0
    for _, arc in ipairs(outs[u]) do
      layer[arc.v] = math.max(layer[arc.v] or 0, layer[u] + arc.minlen)
      indeg[arc.v] = indeg[arc.v] - 1
      if indeg[arc.v] == 0 then queue[#queue + 1] = arc.v end
    end
  end
  for i = 1, n do
    if #ins[i] == 0 and #outs[i] > 0 then
      local best = math.huge
      for _, arc in ipairs(outs[i]) do best = math.min(best, layer[arc.v] - arc.minlen) end
      layer[i] = best
    end
  end
  return layer
end

local function count_inversions(a)
  local n = #a
  if n < 2 then return 0 end
  local buf = {}
  local function sort(lo, hi)
    if hi - lo < 1 then return 0 end
    local mid = math.floor((lo + hi) / 2)
    local inv = sort(lo, mid) + sort(mid + 1, hi)
    local i, j, k = lo, mid + 1, lo
    while i <= mid and j <= hi do
      if a[i] <= a[j] then
        buf[k] = a[i]
        i = i + 1
      else
        buf[k] = a[j]
        inv = inv + (mid - i + 1)
        j = j + 1
      end
      k = k + 1
    end
    while i <= mid do buf[k] = a[i]; i = i + 1; k = k + 1 end
    while j <= hi do buf[k] = a[j]; j = j + 1; k = k + 1 end
    for m = lo, hi do a[m] = buf[m] end
    return inv
  end
  return sort(1, n)
end

function M.crossings_between(segs)
  local pairs_ = {}
  for k, s in ipairs(segs) do pairs_[k] = { s.upper.pos, s.lower.pos } end
  table.sort(pairs_, function(x, y)
    if x[1] ~= y[1] then return x[1] < y[1] end
    return x[2] < y[2]
  end)
  local lows = {}
  for k, p in ipairs(pairs_) do lows[k] = p[2] end
  return count_inversions(lows)
end

M.count_inversions = count_inversions

local function set_positions(layer)
  for i, e in ipairs(layer) do e.pos = i end
end

local function sorted_positions(list)
  local out = {}
  for k, e in ipairs(list) do out[k] = e.pos end
  table.sort(out)
  return out
end

local function order_layers(layers, channels)
  for _, layer in ipairs(layers) do set_positions(layer) end
  local function total()
    local t = 0
    for _, segs in ipairs(channels) do t = t + M.crossings_between(segs) end
    return t
  end
  local function snapshot()
    local s = {}
    for L, layer in ipairs(layers) do
      s[L] = {}
      for i, e in ipairs(layer) do s[L][i] = e end
    end
    return s
  end
  local best, best_total = snapshot(), total()
  local function reorder(layer, neighbours)
    local key = {}
    for _, e in ipairs(layer) do
      local sum, n = 0, 0
      for _, other in ipairs(neighbours(e)) do
        sum = sum + other.pos
        n = n + 1
      end
      key[e] = n > 0 and sum / n or e.pos
    end
    table.sort(layer, function(a, b)
      if key[a] ~= key[b] then return key[a] < key[b] end
      return a.pos < b.pos
    end)
    set_positions(layer)
  end
  local function ups(e) return e.ups end
  local function downs(e) return e.downs end
  for sweep = 1, M.SWEEPS do
    if sweep % 2 == 1 then
      for L = 2, #layers do reorder(layers[L], ups) end
    else
      for L = #layers - 1, 1, -1 do reorder(layers[L], downs) end
    end
    local t = total()
    if t < best_total then best, best_total = snapshot(), t end
  end
  for L, list in ipairs(best) do
    for i, e in ipairs(list) do layers[L][i] = e end
    set_positions(layers[L])
  end
  local steps = {}
  for pass = 1, M.TRANSPOSE_PASSES do
    local improved = false
    steps[pass] = {}
    for L, layer in ipairs(layers) do
      local before = M.merge_steps
      local sorted = {}
      for _, e in ipairs(layer) do sorted[e] = { ups = sorted_positions(e.ups), downs = sorted_positions(e.downs) } end
      for i = 1, #layer - 1 do
        local u, v = layer[i], layer[i + 1]
        local now, swapped = M.pair_crossings(sorted[u], sorted[v])
        if swapped < now then
          layer[i], layer[i + 1] = v, u
          u.pos, v.pos = i + 1, i
          improved = true
        end
      end
      steps[pass][L] = M.merge_steps - before
    end
    if not improved then break end
  end
  return steps
end

M.merge_steps = 0

function M.count_pairs(a, b)
  local greater, less = 0, 0
  local i, j = 1, 1
  while i <= #a and j <= #b do
    if a[i] > b[j] then
      M.merge_steps = M.merge_steps + 1
      greater = greater + (#a - i + 1)
      j = j + 1
    elseif a[i] < b[j] then
      M.merge_steps = M.merge_steps + 1
      less = less + (#b - j + 1)
      i = i + 1
    else
      local x = a[i]
      local na, nb = 0, 0
      while i <= #a and a[i] == x do na = na + 1; i = i + 1 end
      while j <= #b and b[j] == x do nb = nb + 1; j = j + 1 end
      M.merge_steps = M.merge_steps + na + nb
      less = less + na * (#b - j + 1)
      greater = greater + nb * (#a - i + 1)
    end
  end
  return greater, less
end

function M.pair_crossings(left, right)
  local g1, l1 = M.count_pairs(left.ups, right.ups)
  local g2, l2 = M.count_pairs(left.downs, right.downs)
  return g1 + g2, l1 + l2
end

function M.centre(e)
  if e.kind == "node" then return e.x + math.floor(e.w / 2) end
  return e.x
end

local function centre_offset(e)
  if e.kind == "node" then return math.floor(e.w / 2) end
  return 0
end

local function median(values)
  table.sort(values)
  local n = #values
  if n % 2 == 1 then return values[(n + 1) / 2] end
  return math.floor((values[n / 2] + values[n / 2 + 1]) / 2)
end

local function place_layer(layer, desired)
  local n = #layer
  local left, right = {}, {}
  for i = 1, n do
    left[i] = desired[i]
    if i > 1 then left[i] = math.max(left[i], left[i - 1] + layer[i - 1].w + M.GAP) end
  end
  for i = n, 1, -1 do
    right[i] = desired[i]
    if i < n then right[i] = math.min(right[i], right[i + 1] - layer[i].w - M.GAP) end
  end
  for i, e in ipairs(layer) do
    local x = math.floor((left[i] + right[i]) / 2)
    if i > 1 then x = math.max(x, layer[i - 1].x + layer[i - 1].w + M.GAP) end
    e.x = x
  end
end

local function assign_x(layers)
  for _, layer in ipairs(layers) do
    local x = 0
    for _, e in ipairs(layer) do
      e.x = x
      x = x + e.w + M.GAP
    end
  end
  for pass = 1, M.MEDIAN_PASSES do
    local from, to, step, field
    if pass % 2 == 1 then from, to, step, field = 2, #layers, 1, "ups"
    else from, to, step, field = #layers - 1, 1, -1, "downs" end
    for L = from, to, step do
      local layer = layers[L]
      local desired = {}
      for i, e in ipairs(layer) do
        local cols = {}
        for _, other in ipairs(e[field]) do cols[#cols + 1] = M.centre(other) end
        desired[i] = #cols > 0 and (median(cols) - centre_offset(e)) or e.x
      end
      place_layer(layer, desired)
    end
  end
  local min_x = math.huge
  for _, layer in ipairs(layers) do
    for _, e in ipairs(layer) do min_x = math.min(min_x, e.x) end
  end
  for _, layer in ipairs(layers) do
    for _, e in ipairs(layer) do e.x = e.x - min_x + 2 end
  end
end

function M.start_col(seg)
  if seg.upper.kind == "node" then return seg.upper.x + seg.s_off end
  return seg.upper.x
end

function M.end_col(seg)
  if seg.lower.kind == "node" then return seg.lower.x + seg.t_off end
  return seg.lower.x
end

local function spread(k, w)
  local m = w - 2
  local out = {}
  for i = 1, k do out[i] = 1 + math.floor((2 * i - 1) * m / (2 * k)) end
  return out
end

local function assign_ports(elements)
  for _, e in ipairs(elements) do
    if e.kind == "node" then
      local function order(list, far)
        table.sort(list, function(a, b)
          local ca, cb = M.centre(far(a)), M.centre(far(b))
          if ca ~= cb then return ca < cb end
          return a.key < b.key
        end)
      end
      order(e.bottom, function(s) return s.lower end)
      order(e.top, function(s) return s.upper end)
      for i, off in ipairs(spread(#e.bottom, e.w)) do e.bottom[i].s_off = off end
      for i, off in ipairs(spread(#e.top, e.w)) do e.top[i].t_off = off end
    end
  end
end

local function shift_right(layer, i)
  layer[i].x = layer[i].x + 1
  for j = i + 1, #layer do
    if layer[j].x - (layer[j - 1].x + layer[j - 1].w) < M.GAP then
      layer[j].x = layer[j].x + 1
    else
      break
    end
  end
end

local function collision(segs, starts)
  for _, s in ipairs(segs) do
    local other = starts[M.end_col(s)]
    if other and other ~= s then return s end
  end
end

local function move_end_port(s, starts)
  local lower = s.lower
  if lower.kind ~= "node" then return false end
  local limit = lower.w - 2
  for k, t in ipairs(lower.top) do
    if t == s and lower.top[k + 1] then limit = lower.top[k + 1].t_off - 1 end
  end
  for off = s.t_off + 1, limit do
    if not starts[lower.x + off] then
      s.t_off = off
      return true
    end
  end
  return false
end

function M.separation_bound(segs)
  local max_start = -math.huge
  for _, s in ipairs(segs) do max_start = math.max(max_start, M.start_col(s)) end
  local bound = 0
  for _, s in ipairs(segs) do bound = bound + math.max(0, max_start - M.end_col(s) + 1) end
  return bound
end

local function separate_ports(layers, channels)
  local iterations, bounds = 0, 0
  for _, segs in ipairs(channels) do
    local cap = M.separation_bound(segs)
    bounds = bounds + cap
    local starts = {}
    for _, s in ipairs(segs) do starts[M.start_col(s)] = s end
    local count = 0
    while true do
      local s = collision(segs, starts)
      if not s then break end
      count = count + 1
      if count > cap then return nil, "internal layout error: port separation" end
      if not move_end_port(s, starts) then shift_right(layers[s.lower.layer + 1], s.lower.pos) end
    end
    iterations = iterations + count
  end
  return iterations, bounds
end

function M.prepare(comp)
  local nodes, edges = comp.nodes, comp.edges
  local arcs, loops = remove_cycles(nodes, edges)
  local layer_of = assign_layers(#nodes, arcs)
  local elements, reversed = {}, 0
  for i, n in ipairs(nodes) do
    local loop_texts = {}
    for _, loop in ipairs(loops[i]) do
      for _, line in ipairs(M.loop_lines(loop)) do loop_texts[#loop_texts + 1] = { text = line, edge = loop } end
    end
    elements[i] = { kind = "node", node = n, layer = layer_of[i], top = {}, bottom = {}, ups = {}, downs = {},
      loops = loop_texts }
  end
  local segments = {}
  local dummies = 0
  local function link(a, b, arc, first, last)
    local s = { upper = a, lower = b, edge = arc.edge, arc = arc, key = arc.edge.index, first = first, last = last }
    segments[#segments + 1] = s
    a.bottom[#a.bottom + 1] = s
    b.top[#b.top + 1] = s
    a.downs[#a.downs + 1] = b
    b.ups[#b.ups + 1] = a
    return s
  end
  for _, arc in ipairs(arcs) do
    if arc.reversed then reversed = reversed + 1 end
    local u, v = elements[arc.u], elements[arc.v]
    local prev = u
    arc.chain = {}
    for L = u.layer + 1, v.layer - 1 do
      local kind = (arc.edge.lines and L == u.layer + 1) and "label" or "dummy"
      local e = { kind = kind, layer = L, top = {}, bottom = {}, ups = {}, downs = {}, edge = arc.edge, arc = arc }
      dummies = dummies + 1
      elements[#elements + 1] = e
      arc.chain[#arc.chain + 1] = link(prev, e, arc, prev == u, false)
      prev = e
    end
    arc.chain[#arc.chain + 1] = link(prev, v, arc, prev == u, true)
  end
  local layers, channels = {}, {}
  for _, e in ipairs(elements) do
    local L = e.layer + 1
    layers[L] = layers[L] or {}
    layers[L][#layers[L] + 1] = e
  end
  for L = 1, #layers do layers[L] = layers[L] or {} end
  for L = 1, #layers - 1 do channels[L] = {} end
  for _, s in ipairs(segments) do
    local list = channels[s.upper.layer + 1]
    list[#list + 1] = s
  end
  return { elements = elements, layers = layers, channels = channels, segments = segments, arcs = arcs,
    dummies = dummies, reversed = reversed }
end

function M.order(lay)
  lay.transpose_steps = order_layers(lay.layers, lay.channels)
end

function M.position(lay)
  local elements, layers = lay.elements, lay.layers
  for _, e in ipairs(elements) do
    if e.kind == "node" then
      local n = e.node
      local w = n.width + 4
      for _, l in ipairs(e.loops) do w = math.max(w, strwidth(l.text) + 4) end
      w = math.max(w, #e.top + 2, #e.bottom + 2, 5)
      e.w, e.h = w, #n.lines + #e.loops + 2
    elseif e.kind == "label" then
      e.w, e.h = e.edge.width + 2, #e.edge.lines
    else
      e.w, e.h = 1, 1
    end
  end
  assign_x(layers)
  assign_ports(elements)
end

function M.separate(lay)
  local iterations, bound = separate_ports(lay.layers, lay.channels)
  if not iterations then return nil, bound end
  lay.separation_iterations, lay.separation_bound = iterations, bound
  return true
end

function M.measure(lay)
  local elements, layers = lay.elements, lay.layers
  local layer_h = {}
  for L, layer in ipairs(layers) do
    local h = 1
    for _, e in ipairs(layer) do h = math.max(h, e.h) end
    layer_h[L] = h
  end
  local left, right = math.huge, 0
  for _, e in ipairs(elements) do
    left = math.min(left, e.x)
    right = math.max(right, e.x + e.w - 1)
  end
  lay.layer_h, lay.width, lay.extent = layer_h, right + 3, right - left + 1
  return lay
end

function M.finish(lay)
  M.order(lay)
  M.position(lay)
  local ok, err = M.separate(lay)
  if not ok then return nil, err end
  return M.measure(lay)
end

function M.layout(comp)
  local lay = M.prepare(comp)
  local ok, err = M.finish(lay)
  if not ok then return nil, err end
  return lay
end

function M.route(lay, budget)
  local route = require("straps_diagrams.route")
  lay.channel_h = {}
  for L, segs in ipairs(lay.channels) do
    local rsegs = {}
    for k, s in ipairs(segs) do rsegs[k] = { s = M.start_col(s), t = M.end_col(s), key = s.key } end
    local h, paths = route.route_channel(lay.width, rsegs, budget)
    if not h then return nil, paths end
    lay.channel_h[L] = h
    for k, s in ipairs(segs) do s.path = paths[k] end
  end
  local y = 0
  lay.layer_y = {}
  for L = 1, #lay.layers do
    lay.layer_y[L] = y
    y = y + lay.layer_h[L] + (lay.channel_h[L] or 0)
  end
  lay.height = y
  return true
end

function M.min_height(lay)
  local route = require("straps_diagrams.route")
  local y = 0
  for L = 1, #lay.layers do
    y = y + lay.layer_h[L]
    if lay.channels[L] then
      local rsegs = {}
      for k, s in ipairs(lay.channels[L]) do rsegs[k] = { s = M.start_col(s), t = M.end_col(s) } end
      y = y + (#rsegs > 0 and route.initial_height(rsegs) or 2)
    end
  end
  return y
end

return M
