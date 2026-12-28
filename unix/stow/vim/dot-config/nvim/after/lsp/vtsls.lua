---@type vim.lsp.Config
return {
  before_init = function(params, config)
    -- WARN: runs once per client; the current buffer may have changed, so don't use it here.
    -- Neovim derives rootPath from the first workspace folder, or sets vim.NIL.
    local root = params.rootPath
    if type(root) ~= "string" or root == "" then
      return
    end
    local plugin = vim.fs.find("node_modules/typescript-svelte-plugin", {
      path = root,
      upward = true,
      type = "directory",
      follow = true,
    })[1]
    if not plugin then
      return
    end
    config.settings = config.settings or {}
    config.settings.vtsls = vim.tbl_deep_extend("force", config.settings.vtsls or {}, {
      tsserver = {
        globalPlugins = {
          {
            name = "typescript-svelte-plugin",
            location = plugin,
            enableForWorkspaceTypeScriptVersions = true,
          },
        },
      },
    })
  end,
  settings = {
    typescript = {
      inlayHints = {
        enumMemberValues = { enabled = true },
        parameterNames = { enabled = "all" },
      },
    },
    javascript = {
      inlayHints = {
        enumMemberValues = { enabled = true },
        parameterNames = { enabled = "all" },
      },
    },
  },
}
