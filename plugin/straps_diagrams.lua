if vim.g.loaded_straps_diagrams then
  return
end
vim.g.loaded_straps_diagrams = true

local function register()
  require("straps_diagrams").register()
end

register()
local group = vim.api.nvim_create_augroup("straps_diagrams", { clear = true })
vim.api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = register })
