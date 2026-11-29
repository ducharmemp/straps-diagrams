local M = {}

M.GLYPHS = { "│", "─", "┌", "┐", "└", "┘", "├", "┤", "┬", "┴", "┼", "┆", "┄", "▼", "▲", "▶", "◀", "↻" }

function M.wide_glyphs()
  local wide = {}
  for _, glyph in ipairs(M.GLYPHS) do
    if vim.fn.strdisplaywidth(glyph) ~= 1 then wide[#wide + 1] = glyph end
  end
  return wide, vim.o.ambiwidth == "double" and "ambiwidth=double" or "setcellwidths()"
end

function M.check()
  vim.health.start("straps_diagrams")
  local ok, registry = pcall(require, "straps.registry")
  if not ok then
    vim.health.error("Straps is missing from runtimepath")
    return
  end
  local status = require("straps_diagrams").status()
  if registry.get("tool.show_diagram") then vim.health.ok("show_diagram registered")
  else vim.health.warn("show_diagram is not registered; run setup() after Straps setup()") end
  vim.health.info("prompt layer: " .. status.prompt_layer)
  local wide, cause = M.wide_glyphs()
  if #wide > 0 then
    vim.health.warn(("%s makes these diagram glyphs wider than one cell, which misaligns diagrams: %s")
      :format(cause, table.concat(wide, " ")))
  else
    vim.health.ok("diagram glyphs are one cell wide")
  end
end

return M
