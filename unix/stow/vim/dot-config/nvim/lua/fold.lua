local M = {}

function M.foldtext()
  local line = vim.fn.getline(vim.v.foldstart)
  local line_count = vim.v.foldend - vim.v.foldstart + 1
  local line_text = vim.fn.substitute(line, "\t", " ", "g")
  return string.format("%s (%d lines)", line_text, line_count)
end

local TS_FOLD = "v:lua.vim.treesitter.foldexpr()"
local LSP_FOLD = "v:lua.vim.lsp.foldexpr()"

local function set(win, expr)
  vim.wo[win][0].foldexpr = expr
  vim.wo[win][0].foldmethod = "expr"
end

local function has_lsp_folding(buf)
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
    if client:supports_method("textDocument/foldingRange", buf) then
      return true
    end
  end
  return false
end

--- Pick LSP folds when available, else Tree-sitter folds.
---@param buf integer buffer handle
function M.refresh(buf)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
    return
  end
  local wins = vim.fn.win_findbuf(buf)
  if #wins == 0 then
    return
  end
  local lsp = has_lsp_folding(buf)
  local ok_ts, parser = pcall(vim.treesitter.get_parser, buf)
  local ts = not lsp and ok_ts and parser ~= nil
  for _, win in ipairs(wins) do
    if lsp then
      set(win, LSP_FOLD)
    elseif ts then
      set(win, TS_FOLD)
    elseif vim.wo[win][0].foldmethod == "expr" then
      local expr = vim.wo[win][0].foldexpr
      if expr == TS_FOLD or expr == LSP_FOLD then
        vim.wo[win][0].foldexpr = ""
        vim.wo[win][0].foldmethod = "manual"
      end
    end
  end
end

return M
