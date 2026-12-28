vim.pack.add({
  { src = "https://github.com/stevearc/oil.nvim" },
})

require("oil").setup({
  win_options = { signcolumn = "yes:2" },
  watch_for_changes = true,
})
