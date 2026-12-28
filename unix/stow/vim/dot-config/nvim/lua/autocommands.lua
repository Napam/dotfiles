local UserGroup = vim.api.nvim_create_augroup("UserGroup", {})
local highlight_yank = vim.hl.hl_op

vim.api.nvim_create_autocmd("TextYankPost", {
  group = UserGroup,
  desc = "Highlight selection on yank",
  pattern = "*",
  callback = function()
    highlight_yank({ higroup = "Search", timeout = 100 })
  end,
})

vim.api.nvim_create_autocmd("BufWritePre", {
  group = UserGroup,
  desc = "Trim trailing whitespace before save",
  pattern = "*",
  callback = function(args)
    -- Two trailing spaces are a Markdown hard break.
    if vim.bo[args.buf].filetype == "markdown" then
      return
    end
    local view = vim.fn.winsaveview()
    vim.cmd([[silent! keepjumps keeppatterns %s/\s\+$//e]])
    vim.fn.winrestview(view)
  end,
})

vim.api.nvim_create_autocmd({ "VimEnter", "FocusGained" }, {
  group = UserGroup,
  desc = "Advertise server socket so external programs can target the latest-focused nvim",
  callback = function()
    -- Skip empty names so a server-less instance can't clobber a live pointer.
    if vim.v.servername ~= "" then
      pcall(vim.fn.writefile, { vim.v.servername }, vim.fn.stdpath("cache") .. "/server")
    end
  end,
})

vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
  pattern = {
    ".zshrc",
    ".bashrc",
    "*.zsh",
    "*.bash",
    "dot-zshrc",
    "dot-bashrc",
    ".env",
    ".env.*",
    ".localrc",
  },
  callback = function()
    vim.bo.filetype = "sh"
  end,
})

vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
  pattern = {
    "**/.vscode/launch.json",
  },
  callback = function()
    vim.bo.filetype = "json5"
  end,
})

-- Re-evaluate the fold provider when a buffer first gets a filetype or window.
vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, {
  group = UserGroup,
  desc = "Refresh Tree-sitter or LSP folds",
  callback = function(args)
    require("fold").refresh(args.buf)
  end,
})

local root_cache = {}
local home = vim.uv.os_homedir() or vim.fn.expand("~")

-- A VCS root takes priority over nested package markers.
local root_markers = {
  ".git",
  ".hg",
  ".svn",
  ".root",
  "go.mod",
  "pyproject.toml",
  "package.json",
  "Cargo.toml",
  "typst.toml",
  "Makefile",
  ".editorconfig",
}

local function find_root(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local name = vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) or ""
  local origin = name ~= "" and name or vim.uv.cwd()
  if not origin then
    return
  end

  -- Resolve symlinks when possible. New files have no realpath yet.
  origin = vim.uv.fs_realpath(origin) or origin
  if root_cache[origin] then
    return root_cache[origin]
  end

  local root = vim.fs.root(origin, root_markers)
  -- WARN: ~/.editorconfig would make pickers scan all of home.
  if not root or vim.fs.relpath(root, home) then
    root = vim.fn.isdirectory(origin) == 1 and origin or vim.fs.dirname(origin)
  end
  if not root then
    return
  end

  root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))
  if vim.fn.isdirectory(root) == 0 then
    return
  end

  root_cache[origin] = root
  return root
end

vim.o.autochdir = false

vim.api.nvim_create_autocmd("BufEnter", {
  group = vim.api.nvim_create_augroup("AutoRoot", {}),
  nested = true,
  desc = "Find root and change current directory",
  callback = function(data)
    local root = find_root(data.buf)
    -- WARN: avoid firing DirChanged on every BufEnter within the same project.
    if root and root ~= vim.uv.cwd() then
      vim.fn.chdir(root)
    end
  end,
})
