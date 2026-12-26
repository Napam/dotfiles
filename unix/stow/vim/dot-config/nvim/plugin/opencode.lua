---@diagnostic disable: need-check-nil
-- WARN: no essentials gate — whichkey calls require("opencode") from keymap callbacks.
require("lazyload").on_vim_enter(function()
  vim.pack.add({
    { src = "https://github.com/nickjvandyke/opencode.nvim" },
  })

  ---@type opencode.Opts
  vim.g.opencode_opts = {}
end)
