-- Picks the Python type checker per project. Both ty and basedpyright are
-- enabled through mason; their root_dir gates in after/lsp/* consult this module
-- so exactly one attaches to a buffer.
--
-- Markers win. No marker means ty.

local M = {}

--- Markers for both the checker decision and the LSP root, so the two agree.
local root_markers = {
  "ty.toml",
  ".ty",
  "pyrightconfig.json",
  "pyproject.toml",
  "setup.py",
  "setup.cfg",
  "requirements.txt",
  "Pipfile",
  ".git",
}

---@param path string
---@return string|nil
local function read_file(path)
  local fd = io.open(path, "r")
  if not fd then
    return nil
  end
  local content = fd:read("*a")
  fd:close()
  return content
end

--- True for "[tool.<section>]" and "[tool.<section>.x]" table headers.
---@param content string
---@param section string
---@return boolean
local function has_toml_section(content, section)
  -- WARN: match whole lines; a commented-out header must not select a checker.
  local exact = "^%s*%[tool%." .. section .. "%]"
  local nested = "^%s*%[tool%." .. section .. "%."
  for line in content:gmatch("[^\n]+") do
    if line:find(exact) or line:find(nested) then
      return true
    end
  end
  return false
end

---@param root string
---@return "ty"|"basedpyright"|nil
local function checker_at(root)
  if vim.fn.filereadable(root .. "/ty.toml") == 1 or vim.fn.filereadable(root .. "/.ty") == 1 then
    return "ty"
  end
  if vim.fn.filereadable(root .. "/pyrightconfig.json") == 1 then
    return "basedpyright"
  end
  local pyproject = read_file(root .. "/pyproject.toml")
  if pyproject then
    if has_toml_section(pyproject, "ty") then
      return "ty"
    end
    if has_toml_section(pyproject, "basedpyright") or has_toml_section(pyproject, "pyright") then
      return "basedpyright"
    end
  end
  return nil
end

---@param bufnr integer
---@return string|nil
function M.root(bufnr)
  return vim.fs.root(bufnr, root_markers)
end

---@param bufnr integer
---@return boolean
function M.prefer_ty(bufnr)
  if vim.fn.executable("ty") == 0 then
    return false
  end
  local root = M.root(bufnr)
  if root and checker_at(root) == "basedpyright" then
    -- Fall back only while basedpyright is actually installed.
    return vim.fn.executable("basedpyright-langserver") == 0
  end
  return true
end

return M
