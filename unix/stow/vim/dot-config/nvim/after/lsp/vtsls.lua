-- vtsls: ts_ls successor. Inlay hints schema differs from ts_ls.

--- WARN: before_init runs once per client, not per buffer. Don't use
--- nvim_get_current_buf() — buffer may have switched before init RPC.
---@param params lsp.InitializeParams
---@return string?
local function root_from_params(params)
  local to_fname = vim.uri and vim.uri.to_fname or vim.uri_to_fname
  if params.workspaceFolders and params.workspaceFolders[1] then
    return to_fname(params.workspaceFolders[1].uri)
  end
  if params.rootUri then
    return to_fname(params.rootUri)
  end
  return params.rootPath
end

---@type vim.lsp.Config
return {
  before_init = function(params, config)
    local root = root_from_params(params)
    if not root or root == "" then return end
    local plugin = vim.fs.find("node_modules/typescript-svelte-plugin", {
      path = root,
      upward = true,
      type = "directory",
      follow = true,
    })[1]
    if not plugin then return end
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
