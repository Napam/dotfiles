if Config.only_essential_plugins() then
  return
end

require("lazyload").on_vim_enter(function()
  vim.pack.add({
    { src = "https://github.com/folke/lazydev.nvim" },
  })

  require("lazydev").setup({
    library = {
      { path = "${3rd}/luv/library", words = { "vim%.uv" } },
      -- Load snacks.nvim's type defs when `Snacks` is seen (it sets the global
      -- at runtime, so lua_ls can't infer it statically otherwise).
      { path = "snacks.nvim", words = { "Snacks" } },
    },
  })
end)
