local python_lsp = require("python_lsp")

---@type vim.lsp.Config
return {
  root_dir = function(bufnr, on_dir)
    if python_lsp.prefer_ty(bufnr) then
      on_dir(python_lsp.root(bufnr))
    end
  end,
}
