if Config.only_essential_plugins() then
  return
end

require("lazyload").on_vim_enter(function()
  vim.pack.add({
    { src = "https://github.com/neovim/nvim-lspconfig" },
    { src = "https://github.com/artemave/workspace-diagnostics.nvim" },
    { src = "https://github.com/b0o/SchemaStore.nvim" },
  })

  -- WARN: must run BEFORE vim.lsp.enable() so merged config is used at attach.
  vim.lsp.config("*", {
    capabilities = require("blink.cmp").get_lsp_capabilities(),
  })

  -- HACK: workspace-diagnostics.nvim's populate_workspace_diagnostics() raw-notifies
  -- textDocument/didOpen for every workspace file on attach (our fallback for clients
  -- lacking workspace/diagnostic at attach time — roslyn registers pull diagnostics
  -- only after attach). The server then holds those docs open, but nvim tracks nothing,
  -- so opening the file for real (e.g. gd) sends a second didOpen with no didClose and
  -- roslyn-language-server Contract.Fails (process death). Server-side, arguably bad
  -- behavior; client-side we just dedup. Upstream nvim fix closed unmerged:
  -- https://github.com/neovim/neovim/pull/38301
  -- Guard at notify level so raw plugin notifies and core sends share one dedup set;
  -- a handler-level guard misses the plugin's bypass.
  -- WARN: patches ALL clients; must run before any client attaches (sits above
  -- mason-lspconfig.setup for that reason). Remove once nvim guards didOpen itself.
  local Client = require("vim.lsp.client")
  local orig_notify = Client.notify
  ---@diagnostic disable-next-line: duplicate-set-field
  function Client:notify(method, params, ...)
    if method == "textDocument/didOpen" then
      local uri = params and params.textDocument and params.textDocument.uri
      self._didopen_uris = self._didopen_uris or {}
      if uri then
        if self._didopen_uris[uri] then
          return false
        end
        local sent = orig_notify(self, method, params, ...)
        -- WARN: unmark on failed send so a later legit attempt isn't swallowed.
        if not sent then
          self._didopen_uris[uri] = nil
        end
        return sent
      end
    elseif method == "textDocument/didClose" then
      local uri = params and params.textDocument and params.textDocument.uri
      if uri and self._didopen_uris then
        self._didopen_uris[uri] = nil
      end
    end
    return orig_notify(self, method, params, ...)
  end

  -- LSP allowlist derived from 0004_mason.lua's install lists — single source of truth.
  -- Exclusions live in Config.mason_lsp_exclude (server names, next to the data they guard).
  -- Allowlist form: bare `true` enables every installed pkg with a registry mapping,
  -- listed or not; a table WITH an `exclude` key flips to exclude-list semantics.
  -- WARN: must stay after the pack.add above — init() resolves lsp/<name>.lua
  -- immediately, and after/lsp/yamlls.lua requires schemastore from SchemaStore.nvim.
  local excluded_servers = {}
  for _, name in ipairs(Config.mason_lsp_exclude) do
    excluded_servers[name] = true
  end
  local lsp_name_of = require("mason-lspconfig").get_mappings().package_to_lspconfig
  local seen, servers = {}, {}
  local function add_pkg(pkg)
    local name = lsp_name_of[pkg]
    if name and not excluded_servers[name] and not seen[name] then
      seen[name] = true
      servers[#servers + 1] = name
    end
  end
  for _, pkg in ipairs(Config.mason_essential_pkgs) do
    add_pkg(pkg)
  end
  for _, pkgs in pairs(Config.mason_lazy_by_ft) do
    for _, pkg in ipairs(pkgs) do
      add_pkg(pkg)
    end
  end
  table.sort(servers)
  if #servers == 0 then
    vim.notify(
      "lsp.lua: derived empty server list (mason registry cache missing?) — no LSPs enabled",
      vim.log.levels.WARN
    )
  end
  require("mason-lspconfig").setup({ automatic_enable = servers })

  -- Codelens opt-in per-buffer; enable globally so attached clients render it.
  vim.lsp.codelens.enable(true)

  -- WARN: per-client guard — LspAttach fires per (client, buf); without this every buffer re-scans.
  local ws_diag_done = {} ---@type table<integer, boolean>

  vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("lsp-attach", { clear = true }),
    callback = function(args)
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      local buf = args.buf

      -- Both Python checkers are enabled; root_dir gates pick one. A client that
      -- attached before the other installed (or before a marker changed) lingers,
      -- so drop the unselected checker for this buffer.
      if client and (client.name == "ty" or client.name == "basedpyright") then
        local want = require("python_lsp").prefer_ty(buf) and "ty" or "basedpyright"
        if client.name ~= want then
          -- WARN: on_attach() re-adds the buffer to attached_buffers after LspAttach
          -- returns, so detaching the attaching client now would be undone.
          vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(buf) or not client.attached_buffers[buf] then
              return
            end
            vim.lsp.buf_detach_client(buf, client.id)
            if next(client.attached_buffers) == nil then
              client:stop()
            end
          end)
          return
        end
        for _, c in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
          if (c.name == "ty" or c.name == "basedpyright") and c.name ~= want then
            vim.lsp.buf_detach_client(buf, c.id)
            if next(c.attached_buffers) == nil then
              c:stop()
            end
          end
        end
      end

      if client then
        if client:supports_method("textDocument/foldingRange", buf) then
          -- WARN: async attach — buf may be in 0+ windows, none current.
          for _, win in ipairs(vim.fn.win_findbuf(buf)) do
            require("fold").lsp_foldexpr(win)
          end
        end

        -- Native pull (LSP 3.17) if supported, else simulate via didOpen-per-file (slow).
        -- WARN: basedpyright scans natively; simulated didOpen for open bufs makes it complain.
        local ws_diag_native = { basedpyright = true, pyright = true }
        if not ws_diag_done[client.id] and not ws_diag_native[client.name] then
          ws_diag_done[client.id] = true
          if client:supports_method("workspace/diagnostic", buf) then
            vim.lsp.buf.workspace_diagnostics({ client_id = client.id })
          elseif client.config.filetypes then
            require("workspace-diagnostics").populate_workspace_diagnostics(client, buf)
          end
        end

        if client:supports_method("textDocument/inlineCompletion", buf) then
          vim.lsp.inline_completion.enable(true, { bufnr = buf })
        end

        if client:supports_method("textDocument/linkedEditingRange", buf) then
          vim.lsp.linked_editing_range.enable(true, { bufnr = buf })
        end

        if client:supports_method("textDocument/documentColor", buf) then
          vim.lsp.document_color.enable(true, { bufnr = buf })
        end
      end

      -- Keymaps once per buf (LspAttach fires per client). gd/gD/gr/gI/gy in whichkey.lua.
      if vim.b[buf].lsp_keymaps_set then
        return
      end
      vim.b[buf].lsp_keymaps_set = true

      vim.keymap.set("n", "K", vim.lsp.buf.hover, { buffer = buf, desc = "Hover" })
      vim.keymap.set({ "n", "v" }, "<leader>ca", vim.lsp.buf.code_action, { buffer = buf, desc = "Code action" })
      vim.keymap.set("n", "<leader>cc", vim.lsp.codelens.run, { buffer = buf, desc = "Run codelens" })
      vim.keymap.set({ "n", "x" }, "<M-o>", function()
        vim.lsp.buf.selection_range(1)
      end, { buffer = buf, desc = "Expand selection (LSP)" })
      vim.keymap.set("x", "<M-i>", function()
        vim.lsp.buf.selection_range(-1)
      end, { buffer = buf, desc = "Shrink selection (LSP)" })
      vim.keymap.set("n", "<leader>uh", function()
        vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({}))
      end, { buffer = buf, desc = "Toggle inlay hints" })
      vim.keymap.set("n", "<leader>ul", function()
        local enabled = not vim.lsp.codelens.is_enabled()
        vim.lsp.codelens.enable(enabled)
        vim.notify("Codelens: " .. (enabled and "on" or "off"))
      end, { buffer = buf, desc = "Toggle codelens" })
      vim.keymap.set("n", "[d", function()
        vim.diagnostic.jump({ count = -1 })
      end, { buffer = buf, desc = "Prev diagnostic" })
      vim.keymap.set("n", "]d", function()
        vim.diagnostic.jump({ count = 1 })
      end, { buffer = buf, desc = "Next diagnostic" })
    end,
  })

  -- Clear per-client state on detach so a later reattach reruns workspace diagnostics.
  -- WARN: core resets only the push namespace. Pull diagnostics live under
  -- nvim.lsp.<name>.<id>.<source>, so reset every matching namespace for this
  -- buffer, not the whole namespace (other buffers still use the client).
  vim.api.nvim_create_autocmd("LspDetach", {
    group = vim.api.nvim_create_augroup("lsp-detach-cleanup", { clear = true }),
    callback = function(args)
      ws_diag_done[args.data.client_id] = nil
      local client = vim.lsp.get_client_by_id(args.data.client_id)
      if not client then
        return
      end
      local prefix = ("nvim.lsp.%s.%d"):format(client.name, client.id)
      local reset = function(buf)
        for namespace, metadata in pairs(vim.diagnostic.get_namespaces()) do
          local ns_name = metadata.name or ""
          if ns_name == prefix or vim.startswith(ns_name, prefix .. ".") then
            vim.diagnostic.reset(namespace, buf)
          end
        end
      end
      reset(args.buf)
      -- Workspace diagnostics for unopened buffers get no LspDetach; clear them
      -- once the client has no buffers left (stop/restart).
      vim.schedule(function()
        local live = vim.lsp.get_client_by_id(client.id)
        if not live or next(live.attached_buffers) == nil then
          reset(nil)
        end
      end)
    end,
  })

  -- lspconfig has no rust filetype for Tailwind. Attach it per buffer for maud
  -- views in projects that use Tailwind; see lua/tailwind.lua.
  local tailwind = require("tailwind")
  local group = vim.api.nvim_create_augroup("tailwind-maud", { clear = true })
  local attach = function(args)
    tailwind.attach(args.buf)
  end
  vim.api.nvim_create_autocmd("FileType", { group = group, pattern = "rust", callback = attach })
  -- BufWritePost matches the file name, not the filetype, so it needs a glob.
  vim.api.nvim_create_autocmd("BufWritePost", { group = group, pattern = "*.rs", callback = attach })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "rust" then
      tailwind.attach(buf)
    end
  end
end)
