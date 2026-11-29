local M = {}

M.MAX_BYTES = 4 * 1024 * 1024
local uv = vim.uv or vim.loop

function M.loaded_buffer(real)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and uv.fs_realpath(vim.api.nvim_buf_get_name(b)) == real then return b end
  end
end

M.READER_GROUPS = { "gzip", "zip", "tar" }

function M.reader_plugin(real)
  local autocmds = {}
  for _, group in ipairs(M.READER_GROUPS) do
    local ok, list = pcall(vim.api.nvim_get_autocmds, { group = group })
    if ok then vim.list_extend(autocmds, list) end
  end
  vim.list_extend(autocmds, vim.api.nvim_get_autocmds({ event = { "BufReadCmd", "FileReadCmd" } }))
  for _, a in ipairs(autocmds) do
    if a.pattern and a.pattern ~= "" and vim.fn.match(real, vim.fn.glob2regpat(a.pattern)) >= 0 then return a.pattern end
  end
end

function M.check_file(real, shown)
  local st = uv.fs_lstat(real)
  if not st or st.type ~= "file" then return nil, "not a regular file: " .. shown end
  if st.size > M.MAX_BYTES then return nil, ("%s exceeds %d bytes"):format(shown, M.MAX_BYTES) end
  if not uv.fs_access(real, "R") then return nil, "not readable: " .. shown end
  local pattern = M.reader_plugin(real)
  if pattern then return nil, ("%s is read through an autocommand for %s"):format(shown, pattern) end
  return st
end

function M.check_jump(path)
  local real = uv.fs_realpath(vim.fs.normalize(path, { expand_env = false }))
  if not real then return nil, "no such file: " .. path end
  local b = M.loaded_buffer(real)
  if b then return real, b end
  local ok, err = M.check_file(real, path)
  if not ok then return nil, err end
  return real
end

return M
