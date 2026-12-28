-- WARN: source-time load — sibling 0000_priority/ files spawn mason bins.
vim.pack.add({
  { src = "https://github.com/mason-org/mason.nvim" },
  { src = "https://github.com/mason-org/mason-lspconfig.nvim" },
  { src = "https://github.com/zapling/mason-lock.nvim" },
})

-- WARN: prepend so mason bins shadow stale system bins (e.g. system tree-sitter). On
-- Termux mason's generic Linux binaries do not run (e_type, TLS alignment) and
-- lua-language-server has no Android build, so installs are off and mason/bin goes last
-- for the pkg tools.
local is_termux = vim.env.TERMUX_VERSION ~= nil

require("mason").setup({
  PATH = is_termux and "append" or "prepend",
  registries = {
    "github:Crashdummyy/mason-registry",
    "github:mason-org/mason-registry",
  },
})
require("mason-lock").setup({})

-- HACK: mason-lock notifies "Wrote Mason lockfile" per install (~40x cold). Silence success only.
do
  local ml = require("mason-lock")
  local orig = ml.write_lockfile
  ---@diagnostic disable-next-line: duplicate-set-field
  ml.write_lockfile = function(...)
    local notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg, level, opts)
      if type(msg) == "string" and msg:find("Wrote Mason lockfile", 1, true) then
        return
      end
      return notify(msg, level, opts)
    end
    local ok, err = pcall(orig, ...)
    vim.notify = notify
    if not ok then
      error(err)
    end
  end
end

local mason_registry = require("mason-registry")

--- `status` is nil for the caller that started the install; only that caller reports the package.
---@param on_done fun(success: boolean, result?: any, status?: "installed"|"joined")
---@return boolean? started
local function install_pkg(name, on_done)
  local ok, pkg = pcall(mason_registry.get_package, name)
  if not ok then
    on_done(false, "package not found")
    return
  end

  -- WARN: Mason creates the package directory before linking binaries and writing the receipt.
  if pkg:is_installing() then
    local failed
    local function installed()
      pkg:off("install:failed", failed)
      on_done(true, nil, "joined")
    end
    failed = function(err)
      pkg:off("install:success", installed)
      on_done(false, err, "joined")
    end
    pkg:once("install:success", installed)
    pkg:once("install:failed", failed)
  elseif pkg:is_installed() then
    on_done(true, nil, "installed")
  else
    local started, err = pcall(pkg.install, pkg, {}, on_done)
    if not started then
      on_done(false, err)
    end
    return started
  end
end

local report_failure = vim.schedule_wrap(function(source, name, err)
  vim.notify(("mason: %s install of %q failed: %s"):format(source, name, err or "unknown error"), vim.log.levels.WARN)
end)

local function install_async(names, source)
  mason_registry.refresh(function()
    for _, name in ipairs(names) do
      install_pkg(name, function(success, err, status)
        if not success and status ~= "joined" then
          report_failure(source, name, err)
        end
      end)
    end
  end)
end

-- WARN: tree-sitter-cli must exist before Config.ts.ensure_parser (0005_nvim-treesitter.lua).
-- PERF: file-on-disk sentinel skips the sync block (~13ms) on warm cache.
local ts_bin = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin", "tree-sitter")
if not is_termux and vim.uv.fs_stat(ts_bin) == nil then
  local refreshed = false
  mason_registry.refresh(function()
    refreshed = true
  end)
  if not vim.wait(15000, function()
    return refreshed
  end, 50) then
    vim.notify("mason: registry refresh timed out (15s)", vim.log.levels.WARN)
  end

  local done = false
  install_pkg("tree-sitter-cli", function(success, err)
    done = true
    if not success then
      vim.notify(("mason: failed to install tree-sitter-cli: %s"):format(err or "unknown error"), vim.log.levels.ERROR)
    end
  end)
  if not vim.wait(60000, function()
    return done
  end, 100) then
    vim.notify("mason: install of tree-sitter-cli timed out (60s); continuing", vim.log.levels.ERROR)
  end
end

-- lspconfig server names kept out of derived LSP enablement (plugin/lsp.lua):
-- roslyn is owned by roslyn.nvim (plugin/lang/csharp.lua); stylua/tflint are
-- non-LSPs that still have registry→lspconfig mappings.
Config.mason_lsp_exclude = { "roslyn", "stylua", "tflint" }

-- essentials = pre-built binaries only, so bare machines boot.
-- WARN: stylua needs `unzip` on PATH; kept in extras to avoid breaking essentials.
Config.mason_essential_pkgs = {
  "actionlint",
  "hadolint",
  "lua-language-server",
  "shellcheck",
  "shfmt",
  "taplo",
}

if not Config.only_essential_plugins() then
  local js_pkgs = { "vtsls", "eslint-lsp", "prettierd", "js-debug-adapter" }
  local json_pkgs = { "json-lsp", "prettierd" }
  local terraform_pkgs = { "terraform-ls", "tflint" }
  local bash_pkgs = { "bash-language-server" }

  -- WARN: stays defined on Termux (lsp.lua iterates it); only the installs are off there.
  Config.mason_lazy_by_ft = {
    python = { "basedpyright", "ruff", "debugpy", "ty" },
    go = { "gopls", "golangci-lint", "golangci-lint-langserver", "delve", "gotestsum", "impl" },
    javascript = js_pkgs,
    typescript = js_pkgs,
    javascriptreact = js_pkgs,
    typescriptreact = js_pkgs,
    rust = { "rust-analyzer", "codelldb" },
    cs = { "roslyn", "csharpier", "netcoredbg" },
    lua = { "stylua" },
    markdown = { "prettierd", "markdownlint", "codebook" },
    json = json_pkgs,
    jsonc = json_pkgs,
    json5 = { "prettierd" },
    yaml = { "yaml-language-server", "prettierd", "yamlfmt", "yamllint" },
    terraform = terraform_pkgs,
    ["terraform-vars"] = terraform_pkgs,
    dockerfile = { "dockerfile-language-server" },
    proto = { "buf", "api-linter", "protolint" },
    glsl = { "glsl_analyzer" },
    graphql = { "graphql-language-service-cli" },
    html = { "html-lsp", "prettierd", "superhtml", "tailwindcss-language-server" },
    css = { "css-lsp", "tailwindcss-language-server", "prettierd" },
    svelte = { "svelte-language-server", "prettierd", "tailwindcss-language-server" },
    typst = { "tinymist" },
    kotlin = { "kotlin-lsp" },
    sql = { "sql-formatter" },
    zig = { "zls" },
    sh = bash_pkgs,
    bash = bash_pkgs,
    bicep = { "bicep-lsp" },
    ["bicep-params"] = { "bicep-lsp" },
    templ = { "templ", "rustywind" },
    query = { "ts_query_ls" },
    htmldjango = { "djlint", "html-lsp", "jinja-lsp", "rustywind", "tailwindcss-language-server" },
    jinja = { "djlint", "html-lsp", "jinja-lsp", "rustywind", "tailwindcss-language-server" },
    powershell = { "powershell-editor-services" },
    ps1 = { "powershell-editor-services" },
    xml = { "lemminx" },
  }
  local lazy_by_ft = Config.mason_lazy_by_ft

  local triggered = {}

  vim.api.nvim_create_user_command("MasonEagerInstallAll", function()
    if is_termux then
      vim.notify("mason: installs are disabled on Termux (binaries do not run on Android)", vim.log.levels.WARN)
      return
    end
    local all_pkgs = vim.iter(vim.tbl_values(lazy_by_ft)):flatten():unique():totable()
    vim.notify(("mason: eager-installing %d packages…"):format(#all_pkgs), vim.log.levels.INFO)
    install_async(all_pkgs, "eager")
  end, { desc = "Install all lazy_by_ft mason packages" })

  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("mason-lazy-install", { clear = true }),
    callback = function(event)
      local ft = event.match
      local pkgs = lazy_by_ft[ft]
      if is_termux or triggered[ft] or not pkgs then
        return
      end
      triggered[ft] = true

      mason_registry.refresh(function()
        local pending = #pkgs
        local changed, failed = false, false
        for _, name in ipairs(pkgs) do
          local on_done = vim.schedule_wrap(function(success, err, status)
            if not success then
              failed = true
            elseif status ~= "installed" then
              changed = true
            end
            if not status then
              if success then
                vim.notify(("mason: installed %q"):format(name))
              else
                vim.notify(("mason: failed to install %q: %s"):format(name, err or "unknown"), vim.log.levels.WARN)
              end
            end
            pending = pending - 1
            if pending > 0 then
              return
            end
            if failed then
              triggered[ft] = nil
              vim.notify(("mason: some %s tools failed; reopen file to retry"):format(ft), vim.log.levels.WARN)
            elseif changed then
              vim.notify(("mason: %s tooling ready"):format(ft))
            end
          end)
          if install_pkg(name, on_done) then
            vim.notify(("mason: installing %q"):format(name), vim.log.levels.INFO)
          end
        end
      end)
    end,
  })
end

if not is_termux then
  install_async(Config.mason_essential_pkgs, "background")
end
