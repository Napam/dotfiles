-- WARN: build hook runs upstream app/install.sh to fetch a pre-built binary.
-- Without it, plugin falls back to `node app/index.js` which needs `tslib` that
-- install.sh does not provide.
if Config.only_essential_plugins() then return end

local pack_build = require("pack_build")

local PACK_NAME = "markdown-preview.nvim"
local BIN_GLOB = "bin/markdown-preview-*"

local ensure = pack_build.setup(PACK_NAME, "app", { check_binary = BIN_GLOB })

-- WARN: set g:mkdp_filetypes BEFORE vim.pack.add. mkdp.vim guards with
-- `if !exists(...)` so a later assignment is ignored.
vim.g.mkdp_filetypes = { "markdown" }

require("lazyload").on_vim_enter(function()
  vim.pack.add({
    { src = "https://github.com/iamcco/markdown-preview.nvim" },
  })

  ensure()

  -- WARN: mkdp registers `:MarkdownPreview` via its `mkdp_init` autocmd group.
  -- It loads at VimEnter, after the startup buffer's FileType/BufEnter, so fire
  -- only that group for already-open Markdown buffers.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
      vim.api.nvim_exec_autocmds("BufEnter", {
        buffer = buf,
        group = "mkdp_init",
        modeline = false,
      })
    end
  end
end)
