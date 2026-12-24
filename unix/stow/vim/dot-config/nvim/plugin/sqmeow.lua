if Config.only_essential_plugins() then
  return
end

vim.pack.add({
  { src = "https://github.com/MunifTanjim/nui.nvim" },
  { src = "https://github.com/2giosangmitom/sqmeow.nvim", version = vim.version.range("3.*") },
})

require("sqmeow").setup({ query = { persist_history = false } })

local function ensure_engine()
  local installer = require("sqmeow.server.install")
  if installer.installing() then
    return
  end

  local plugin = vim.pack.get({ "sqmeow.nvim" }, { info = false })[1]
  local path = plugin.path .. "/.release-please-manifest.json"
  local ok, manifest = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
  end)
  local version = ok and type(manifest) == "table" and manifest["."]
  if type(version) ~= "string" or version == "" then
    vim.notify("Sqmeow: could not read the engine version from " .. path, vim.log.levels.WARN)
    return
  end

  local engine = installer.resolve()
  if engine and installer.version(engine) == version then
    return
  end

  for _, method in ipairs({ "curl", "wget", "powershell" }) do
    if vim.fn.executable(method) == 1 then
      require("sqmeow").install({ method = method, callback = function() end })
      return
    end
  end
  vim.notify("Sqmeow: no download tool found; run :Sqmeow install cargo to build the engine", vim.log.levels.WARN)
end

require("pack_build").on_pack_changed("sqmeow.nvim", function()
  vim.schedule(ensure_engine)
end)
require("lazyload").on_vim_enter(ensure_engine)
