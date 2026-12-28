local M = {}

function M.foldtext()
  local line = vim.fn.getline(vim.v.foldstart)
  local line_count = vim.v.foldend - vim.v.foldstart + 1
  local line_text = vim.fn.substitute(line, "\t", " ", "g")
  return string.format("%s (%d lines)", line_text, line_count)
end

local TS_FOLD = "v:lua.vim.treesitter.foldexpr()"
local LSP_FOLD = "v:lua.vim.lsp.foldexpr()"

local function foldexpr(buf)
  if #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/foldingRange" }) > 0 then
    return LSP_FOLD
  end
  local ok, parser = pcall(vim.treesitter.get_parser, buf)
  if ok and parser then
    return TS_FOLD
  end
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
  local expr = foldexpr(buf)
  for _, win in ipairs(wins) do
    local opts = vim.wo[win][0]
    if expr then
      opts.foldexpr = expr
      opts.foldmethod = "expr"
    elseif opts.foldmethod == "expr" and (opts.foldexpr == TS_FOLD or opts.foldexpr == LSP_FOLD) then
      opts.foldexpr = ""
      opts.foldmethod = "manual"
    end
  end
end

return M
