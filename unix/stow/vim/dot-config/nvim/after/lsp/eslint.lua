local config_files = {
  ".eslintrc",
  ".eslintrc.js",
  ".eslintrc.cjs",
  ".eslintrc.yaml",
  ".eslintrc.yml",
  ".eslintrc.json",
  "eslint.config.js",
  "eslint.config.mjs",
  "eslint.config.cjs",
  "eslint.config.ts",
  "eslint.config.mts",
  "eslint.config.cts",
}

local lockfiles = { "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock" }

---@type vim.lsp.Config
return {
  -- HACK: lspconfig's ESLint root search needs follow=true to find symlinks on 0.13.
  root_dir = function(bufnr, on_dir)
    if vim.fs.root(bufnr, { "deno.json", "deno.jsonc", "deno.lock" }) then
      return
    end
    local root = vim.fs.root(bufnr, { lockfiles, { ".git" } }) or vim.fn.getcwd()
    local search = {
      path = vim.api.nvim_buf_get_name(bufnr),
      upward = true,
      type = "file",
      follow = true,
      stop = vim.fs.dirname(root),
    }
    if vim.fs.find(config_files, search)[1] then
      on_dir(root)
      return
    end

    local package_json = vim.fs.find({ "package.json", "package.json5" }, search)[1]
    if not package_json then
      return
    end
    local ok, lines = pcall(vim.fn.readfile, package_json)
    if ok and table.concat(lines, "\n"):find("eslintConfig", 1, true) then
      on_dir(root)
    end
  end,
  -- WARN: conform.nvim handles JS/TS formatting via prettier/eslint_d.
  -- Disabling here prevents eslint-lsp from advertising formatting capability.
  settings = { format = false },
}
