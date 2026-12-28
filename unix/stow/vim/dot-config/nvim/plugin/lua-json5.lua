-- Native module: install.sh needs a C/C++ compiler. Full profile only.
if Config.only_essential_plugins() then
  return
end

local ensure = require("pack_build").setup("lua-json5", "", "lua/json5.so")

require("lazyload").on_vim_enter(function()
  vim.pack.add({
    { src = "https://github.com/Joakker/lua-json5" },
  })

  ensure()
end)
