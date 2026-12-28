---@type vim.lsp.Config
return {
  filetypes = { "jinja", "rust", "python", "htmldjango" },
  root_markers = { "jinja-lsp.toml", "pyproject.toml", ".git" },
  workspace_required = true,
  -- Resolve template includes and backend context relative to the project root.
  init_options = {
    templates = "./templates",
    backend = { "./src" },
    lang = "rust",
  },
  handlers = {
    ["textDocument/publishDiagnostics"] = function(_, result, ctx)
      -- jinja-lsp misses variables from Serialize structs. Strict render tests catch them.
      if result and result.diagnostics then
        result.diagnostics = vim.tbl_filter(function(d)
          return not d.message:match("Undefined variable")
        end, result.diagnostics)
      end
      vim.lsp.handlers["textDocument/publishDiagnostics"](_, result, ctx)
    end,
  },
}
