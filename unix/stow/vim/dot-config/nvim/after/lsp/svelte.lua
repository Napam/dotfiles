---@brief
--- https://github.com/sveltejs/language-tools/tree/master/packages/language-server
--- Cross-file refs (.ts ↔ .svelte) need typescript-svelte-plugin in vtsls;
--- see after/lsp/vtsls.lua. Upstream lspconfig owns cmd, settings and root.

-- WARN: upstream on_attach creates one global BufWritePost autocmd per Svelte
-- buffer. Register once and notify only clients whose workspace contains the file.
local augroup = vim.api.nvim_create_augroup("svelte-ts-reload", { clear = true })
vim.api.nvim_create_autocmd("BufWritePost", {
  pattern = { "*.js", "*.ts" },
  group = augroup,
  callback = function(ctx)
    local file = vim.fs.normalize(vim.api.nvim_buf_get_name(ctx.buf))
    local uri = vim.uri.from_buf(ctx.buf)
    for _, client in ipairs(vim.lsp.get_clients({ name = "svelte" })) do
      local root_dir = client.root_dir and vim.fs.normalize(client.root_dir)
      if root_dir then
        local prefix = root_dir:sub(-1) == "/" and root_dir or root_dir .. "/"
        if file == root_dir or vim.startswith(file, prefix) then
          client:notify("$/onDidChangeTsOrJsFile", { uri = uri })
        end
      end
    end
  end,
})

---@type vim.lsp.Config
return {
  on_attach = function(client, bufnr)
    vim.api.nvim_buf_create_user_command(bufnr, "LspMigrateToSvelte5", function()
      client:exec_cmd({
        title = "Migrate Component to Svelte 5 Syntax",
        command = "migrate_to_svelte_5",
        arguments = { vim.uri.from_buf(bufnr) },
      })
    end, { desc = "Migrate Component to Svelte 5 Syntax" })
  end,
}
