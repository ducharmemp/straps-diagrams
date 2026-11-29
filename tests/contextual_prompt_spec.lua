dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

require("straps").setup({ session_dir = vim.fn.tempname() })
local registry = require("straps.registry")
local provider = require("straps.provider")
local diagrams = require("straps_diagrams")
local entries = require("straps_diagrams.entries")

assert.is_true(diagrams.register())
local receipts
provider.install_prompt_receipts(function(callbacks) receipts = callbacks end)

local original = vim.fn.getcwd()
local temporary = vim.fn.tempname()
vim.fn.mkdir(temporary, "p")
before_each(function() vim.cmd.cd(temporary); registry.set_active_scope(nil) end)
after_each(function() registry.set_active_scope(nil); vim.cmd.cd(original) end)

local function notify_quietly(fn)
  local notify = vim.notify
  local seen = {}
  vim.notify = function(msg) seen[#seen + 1] = msg end
  fn()
  vim.notify = notify
  return seen
end

describe("contextual session construction", function()
  it("is refused while the diagrams prompt layer is registered", function()
    assert.is_not_nil(registry.get(entries.LAYER_NAME))
    local session, why = receipts.construct()
    assert.is_nil(session)
    assert.equals("unattested prompt layer: " .. entries.LAYER_NAME, why)
  end)

  it("succeeds after setup({ prompt_layer = false }) runs after load-time registration", function()
    notify_quietly(function() diagrams.setup({ prompt_layer = false }) end)
    assert.is_nil(registry.get(entries.LAYER_NAME))
    assert.is_not_nil(registry.get("tool.show_diagram"))
    local session, token = receipts.construct()
    assert.is_number(session, token)
  end)

  it("keeps a user's global redefinition of the layer, which still blocks construction", function()
    local user_src = [[return function() return "# Mine" end]]
    registry.define({ name = entries.LAYER_NAME, kind = "fn", source = user_src }, { scope = "global" })
    notify_quietly(function() diagrams.setup({ prompt_layer = false }) end)
    assert.equals(user_src, registry.get(entries.LAYER_NAME).source)
    local session, why = receipts.construct()
    assert.is_nil(session)
    assert.equals("unattested prompt layer: " .. entries.LAYER_NAME, why)
  end)
end)
