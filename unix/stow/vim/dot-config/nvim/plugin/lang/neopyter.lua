if Config.only_essential_plugins() then
  return
end

local map = vim.keymap.set
map("n", "<leader>jc", "<cmd>Neopyter execute notebook:run-cell<cr>", { desc = "Run selected cell" })
map("n", "<leader>js", "<cmd>Neopyter sync current<cr>", { desc = "Sync" })
map("n", "<leader>ja", "<cmd>Neopyter execute notebook:run-all-above<cr>", { desc = "Run all above" })
map("n", "<leader>jb", "<cmd>Neopyter execute notebook:run-all-below<cr>", { desc = "Run all below" })
map("n", "<leader>jA", "<cmd>Neopyter execute runmenu:run-all<cr>", { desc = "Run all" })
map("n", "<leader>jr", "<cmd>Neopyter execute kernelmenu:restart<cr>", { desc = "Restart" })
map("n", "<leader>jR", "<cmd>Neopyter execute notebook:restart-run-all<cr>", { desc = "Restart and run all" })
require("which-key").add({
  { "<leader>j", group = "Jupyter" },
})

require("lazyload").on_vim_enter(function()
  vim.pack.add({
    { src = "https://github.com/AbaoFromCUG/websocket.nvim" },
    { src = "https://github.com/SUSTech-data/neopyter" },
  })

  require("neopyter").setup({
    mode = "direct",
    remote_address = "127.0.0.1:9001",
    file_pattern = { "*.ju.*" },
    ---@diagnostic disable-next-line: unused-local
    on_attach = function(_bufnr) end,
  })
end)
