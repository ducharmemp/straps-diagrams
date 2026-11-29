local M = {}

M.BEND = 6
M.CROSS = 30
M.WINDOW = 4
M.PROMOTIONS = 2

local DOWN, RIGHT, LEFT, UP = 1, 2, 3, 4
M.DOWN, M.RIGHT, M.LEFT, M.UP = DOWN, RIGHT, LEFT, UP
local STEP = { { 1, 0 }, { 0, 1 }, { 0, -1 }, { -1, 0 } }
local VER, HOR, CORNER, END = 1, 2, 3, 4
local REVERSE = { UP, LEFT, RIGHT, DOWN }

local function orientation(d)
  return (d == DOWN or d == UP) and VER or HOR
end

local function heap_push(h, f, item)
  h.seq = h.seq + 1
  local e = { f, h.seq, item }
  h.n = h.n + 1
  local i = h.n
  h[i] = e
  while i > 1 do
    local p = math.floor(i / 2)
    local a, b = h[i], h[p]
    if a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]) then
      h[i], h[p] = b, a
      i = p
    else
      break
    end
  end
end

local function heap_pop(h)
  if h.n == 0 then return nil end
  local top = h[1]
  h[1] = h[h.n]
  h[h.n] = nil
  h.n = h.n - 1
  local i = 1
  while true do
    local l, r, m = 2 * i, 2 * i + 1, i
    local function less(x, y) return h[x][1] < h[y][1] or (h[x][1] == h[y][1] and h[x][2] < h[y][2]) end
    if l <= h.n and less(l, m) then m = l end
    if r <= h.n and less(r, m) then m = r end
    if m == i then break end
    h[i], h[m] = h[m], h[i]
    i = m
  end
  return top[3]
end

function M.density(segs)
  local best = 0
  local lo, hi = math.huge, -math.huge
  for _, s in ipairs(segs) do
    lo = math.min(lo, s.s, s.t)
    hi = math.max(hi, s.s, s.t)
  end
  for c = lo, hi do
    local n = 0
    for _, s in ipairs(segs) do
      if math.min(s.s, s.t) < c and c < math.max(s.s, s.t) then n = n + 1 end
    end
    best = math.max(best, n)
  end
  return best
end

function M.initial_height(segs)
  local straight = true
  for _, s in ipairs(segs) do
    if s.s ~= s.t then straight = false end
  end
  return math.max(M.density(segs) + 2, straight and 2 or 3)
end

local function check_terminals(segs)
  local starts, ends = {}, {}
  for i, s in ipairs(segs) do
    if starts[s.s] then return nil, "internal layout error: shared terminal column" end
    if ends[s.t] then return nil, "internal layout error: shared terminal column" end
    starts[s.s], ends[s.t] = i, i
  end
  for i, s in ipairs(segs) do
    if starts[s.t] and starts[s.t] ~= i then return nil, "internal layout error: shared terminal column" end
  end
  return true
end

local function search(W, h, s, kind, lo, hi, budget)
  local best = {}
  local heap = { n = 0, seq = 0 }
  local function key(r, c, d) return ((r * W) + c) * 4 + d end
  best[key(0, s.s, DOWN)] = 0
  heap_push(heap, 0, { r = 0, c = s.s, d = DOWN, g = 0 })
  local bend, cross = M.BEND, M.CROSS
  while true do
    local cur = heap_pop(heap)
    if not cur then return nil end
    budget.used = budget.used + 1
    if budget.used > budget.limit then return nil, "budget" end
    if cur.r == h - 1 and cur.c == s.t then return cur end
    if cur.g <= best[key(cur.r, cur.c, cur.d)] then
      for d = 1, 4 do
        if d ~= REVERSE[cur.d] then
          local nr, nc = cur.r + STEP[d][1], cur.c + STEP[d][2]
          local end_cell = nr == h - 1 and nc == s.t
          local edge_row = (nr == 0 or nr == h - 1) and not end_cell
          if nr >= 0 and nr < h and nc >= lo and nc <= hi and not edge_row then
            local i = nr * W + nc
            local nk = kind[i]
            local cost = 1 + (d ~= cur.d and bend or 0)
            local allowed = true
            if nk and not end_cell then
              if nk == VER and orientation(d) == HOR then cost = cost + cross
              elseif nk == HOR and orientation(d) == VER then cost = cost + cross
              else allowed = false end
            end
            if allowed then
              local g = cur.g + cost
              local k = key(nr, nc, d)
              if not best[k] or g < best[k] then
                best[k] = g
                local heuristic = math.abs(h - 1 - nr) + math.abs(s.t - nc)
                heap_push(heap, g + heuristic, { r = nr, c = nc, d = d, g = g, p = cur })
              end
            end
          end
        end
      end
    end
  end
end

local function attempt(W, h, segs, order, budget)
  local kind, own = {}, {}
  for i, s in ipairs(segs) do
    kind[s.s], own[s.s] = END, i
    kind[(h - 1) * W + s.t], own[(h - 1) * W + s.t] = END, i
  end
  local paths = {}
  for _, si in ipairs(order) do
    local s = segs[si]
    local lo, hi = math.max(0, math.min(s.s, s.t) - M.WINDOW), math.min(W - 1, math.max(s.s, s.t) + M.WINDOW)
    local found, why = search(W, h, s, kind, lo, hi, budget)
    if why then return nil, why end
    if not found and (lo > 0 or hi < W - 1) then
      found, why = search(W, h, s, kind, 0, W - 1, budget)
      if why then return nil, why end
    end
    if not found then return nil, "failed", si end
    local cells = {}
    local n = found
    while n do
      table.insert(cells, 1, n)
      n = n.p
    end
    for k = 2, #cells - 1 do
      local c, nx = cells[k], cells[k + 1]
      local i = c.r * W + c.c
      local mark = c.d == nx.d and orientation(c.d) or CORNER
      if kind[i] and own[i] ~= si then
        kind[i] = 5
      else
        kind[i], own[i] = mark, si
      end
    end
    paths[si] = cells
  end
  return paths
end

function M.crossings(W, paths)
  local seen, n = {}, 0
  for si, cells in ipairs(paths) do
    for k = 2, #cells - 1 do
      local i = cells[k].r * W + cells[k].c
      if seen[i] and seen[i] ~= si then n = n + 1 end
      seen[i] = si
    end
  end
  return n
end

function M.forced_crossings(segs)
  local n = 0
  for i = 1, #segs do
    for j = i + 1, #segs do
      if (segs[i].s - segs[j].s) * (segs[i].t - segs[j].t) < 0 then n = n + 1 end
    end
  end
  return n
end

function M.left_edge_order(segs)
  local order = {}
  for i = 1, #segs do order[i] = i end
  local function class(s) return s.t > s.s and 1 or (s.t < s.s and 2 or 0) end
  table.sort(order, function(a, b)
    local sa, sb = segs[a], segs[b]
    local ca, cb = class(sa), class(sb)
    if ca ~= cb then return ca < cb end
    if sa.s ~= sb.s then
      if ca == 2 then return sa.s > sb.s end
      return sa.s < sb.s
    end
    return a < b
  end)
  return order
end

function M.route_channel(W, segs, budget)
  local ok, err = check_terminals(segs)
  if not ok then return nil, err end
  if #segs == 0 then return 2, {} end
  local order = {}
  for i = 1, #segs do order[i] = i end
  table.sort(order, function(a, b)
    local da, db = math.abs(segs[a].s - segs[a].t), math.abs(segs[b].s - segs[b].t)
    if da ~= db then return da < db end
    local ka, kb = segs[a].key or a, segs[b].key or b
    if ka ~= kb then return ka < kb end
    return a < b
  end)
  local h = M.initial_height(segs)
  local limit = 2 + 3 * #segs
  local promoted = 0
  while h <= limit do
    local paths, why, failed = attempt(W, h, segs, order, budget)
    if paths then
      local drawn = M.crossings(W, paths)
      if drawn > M.forced_crossings(segs) then
        local other = attempt(W, h, segs, M.left_edge_order(segs), budget)
        if other and M.crossings(W, other) < drawn then return h, other end
        budget.used = math.min(budget.used, budget.limit)
      end
      return h, paths
    end
    if why == "budget" then return nil, ("max_route_steps (%d) exceeded"):format(budget.limit) end
    if promoted < M.PROMOTIONS then
      promoted = promoted + 1
      budget.promotions = (budget.promotions or 0) + 1
      for k, v in ipairs(order) do
        if v == failed then
          table.remove(order, k)
          break
        end
      end
      table.insert(order, 1, failed)
    else
      h = h + 1
      promoted = 0
      budget.growths = (budget.growths or 0) + 1
    end
  end
  return nil, "internal layout error: channel routing failed"
end

return M
