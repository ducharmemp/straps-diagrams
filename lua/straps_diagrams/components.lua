local M = {}

function M.split(nodes, edges)
  local index_of = {}
  for i, n in ipairs(nodes) do index_of[n.id] = i end
  local parent = {}
  for i = 1, #nodes do parent[i] = i end
  local function find(i)
    while parent[i] ~= i do
      parent[i] = parent[parent[i]]
      i = parent[i]
    end
    return i
  end
  for _, e in ipairs(edges) do
    local a, b = find(index_of[e.from]), find(index_of[e.to])
    if a ~= b then
      if a < b then parent[b] = a else parent[a] = b end
    end
  end
  local comps, comp_of = {}, {}
  for i = 1, #nodes do
    local r = find(i)
    if not comp_of[r] then
      comps[#comps + 1] = { nodes = {}, edges = {} }
      comp_of[r] = comps[#comps]
    end
    local c = comp_of[r]
    c.nodes[#c.nodes + 1] = nodes[i]
  end
  for _, e in ipairs(edges) do
    local c = comp_of[find(index_of[e.from])]
    c.edges[#c.edges + 1] = e
  end
  return comps
end

return M
