-- WARN: load after 0004_mason and before other plugins call Config.ts.ensure_parser.
Config.ts = Config.ts or {}

-- Injection-only parsers (never primary; FileType autocmd never installs them).
-- Pulled in via `; inject` from stock and queries/. Sources:
--   sql ← go/python   bash ← yaml         css ← templ/svelte   promql ← yaml
--   js/ts ← svelte    md ← python md(...) html ← ecma/markdown luadoc ← lua ---@
--   jsdoc/comment/regex/markdown_inline ← stock injections
local INJECTION_PARSERS = {
  "jsdoc",
  "comment",
  "regex",
  "markdown_inline",
  "markdown",
  "html",
  "luadoc",
  "sql",
  "bash",
  "css",
  "promql",
  "javascript",
  "typescript",
}

---@param lang string
---@return string
local function parser_so_path(lang)
  return vim.fs.joinpath(vim.fn.stdpath("data"), "site", "parser", lang .. ".so")
end

---@param msg string
---@param level? integer
---@param opts? table
local function notify(msg, level, opts)
  -- fidget may not be loadable yet: this file sources before plugin/fidget.lua
  -- and fidget is skipped entirely in essential mode.
  local ok, fidget = pcall(require, "fidget.notification")
  if ok then
    return fidget.notify(msg, level, opts)
  end
  return vim.notify(msg, level, opts)
end

--- Sign parser .so on macOS to prevent code-signature crashes.
---@param parser_name string
local function sign_parser_macos(parser_name)
  if vim.fn.has("mac") ~= 1 then
    return
  end
  local parser_path = parser_so_path(parser_name)
  if vim.fn.filereadable(parser_path) ~= 1 then
    return
  end
  local out = vim.fn.system({ "codesign", "--force", "--sign", "-", parser_path })
  if vim.v.shell_error ~= 0 then
    notify(
      ("sign_parser_macos(%s): codesign failed (exit %d): %s"):format(parser_name, vim.v.shell_error, out),
      vim.log.levels.WARN
    )
  end
end

---@type table<string, { bufs: number[], cbs: (fun(ok: boolean))[] }>
local pending_install = {}

--- WARN + cb(false) for the sync error paths of ensure_parser. msg nil keeps
--- the failure silent (disabled-config path).
---@param cb? fun(ok: boolean)
---@param msg? string
local function fail_cb(cb, msg)
  if msg then
    notify(msg, vim.log.levels.WARN)
  end
  if cb then
    cb(false)
  end
end

local function buffer_uses_lang(buf, lang)
  return vim.api.nvim_buf_is_loaded(buf) and vim.treesitter.language.get_lang(vim.bo[buf].filetype) == lang
end

local function start_parser(buf, lang)
  if buffer_uses_lang(buf, lang) and pcall(vim.treesitter.start, buf, lang) then
    require("fold").refresh(buf)
  end
end

--- Strict post-install verification. The install Task "succeeds" even on
--- compile error (logged, not propagated): .so on disk, dlopens, queries parse.
---@param lang string
---@return boolean
local function verify_parser_ready(lang)
  local parser_path = parser_so_path(lang)
  if vim.fn.filereadable(parser_path) ~= 1 then
    notify(
      ("ensure_parser(%s): .so missing at %s after install (compile likely failed; :messages)"):format(
        lang,
        parser_path
      ),
      vim.log.levels.WARN
    )
    return false
  end

  local ok_add, loaded = pcall(vim.treesitter.language.add, lang)
  if not ok_add or not loaded then
    notify(("ensure_parser(%s): .so exists but failed to load (codesign/ABI?)"):format(lang), vim.log.levels.WARN)
    return false
  end

  -- Verify queries discoverable on rtp and parse (highlights is canonical).
  -- WARN: nvim_get_runtime_file caches; freshly-installed query symlinks may
  -- not appear until rtp cache is busted. Re-set rtp to fire OptionSet, which
  -- invalidates both treesitter's query cache and the runtime path scanner.
  local function find_query()
    return vim.treesitter.query.get_files(lang, "highlights")
  end
  local function query_ready()
    local ok, query = pcall(vim.treesitter.query.get, lang, "highlights")
    return ok and query ~= nil
  end
  local query_files = find_query()
  if #query_files == 0 then
    -- WARN: assigning rtp to its current value still fires OptionSet runtimepath.
    vim.opt.rtp = vim.opt.rtp:get()
    vim.wait(500, function()
      query_files = find_query()
      return #query_files > 0
    end, 50)
  end
  local ready = #query_files > 0 and query_ready()
  if not ready then
    local scm = vim.fs.joinpath(vim.fn.stdpath("data"), "site", "queries", lang, "highlights.scm")
    if vim.uv.fs_stat(scm) then
      vim.opt.rtp = vim.opt.rtp:get()
      ready = query_ready()
    end
    if not ready then
      local query_dir = vim.fs.joinpath(vim.fn.stdpath("data"), "site", "queries", lang)
      local on_disk = vim.uv.fs_stat(query_dir) ~= nil
      notify(
        ("ensure_parser(%s): no usable highlights.scm (queries dir on disk: %s)"):format(lang, tostring(on_disk)),
        vim.log.levels.WARN
      )
    end
  end
  return ready
end

--- Idempotent, non-blocking parser install. Returns immediately; when the
--- parser becomes loadable (or install fails) it codesigns on macOS, verifies,
--- then starts treesitter on `bufnr` and calls `cb(ok)`.
---@param lang string
---@param bufnr? number buffer to start treesitter on once ready
---@param cb? fun(ok: boolean)
---@return boolean true if already loadable (install may still be pending)
function Config.ts.ensure_parser(lang, bufnr, cb)
  if not Config.use_nvim_treesitter then
    fail_cb(cb)
    return false
  end

  -- WARN: `language.add` returns `nil, errmsg` on a missing parser (no throw),
  -- but THROWS when the .so exists and dlopen fails. pcall alone can't tell
  -- the cases apart, so discriminate on both pcall status and the return.
  local ok_add, loaded = pcall(vim.treesitter.language.add, lang)
  if ok_add and loaded then
    if bufnr then
      start_parser(bufnr, lang)
    end
    if cb then
      cb(true)
    end
    return true
  elseif not ok_add then
    fail_cb(cb, ("ensure_parser(%s): .so present but failed to load (codesign/ABI?)"):format(lang))
    return false
  end
  -- Missing parser (add returned nil, errmsg): fall through to install.

  local install = pending_install[lang]
  if install then
    if bufnr then
      install.bufs[#install.bufs + 1] = bufnr
    end
    if cb then
      install.cbs[#install.cbs + 1] = cb
    end
    return false
  end

  local ok_req, parsers = pcall(require, "nvim-treesitter.parsers")
  if not ok_req then
    fail_cb(cb, ("ensure_parser(%s): nvim-treesitter.parsers not loadable: %s"):format(lang, parsers))
    return false
  end
  if not parsers[lang] then
    fail_cb(cb, ("ensure_parser(%s): no parser config registered for language"):format(lang))
    return false
  end

  -- WARN: without tree-sitter CLI, install Task completes "successfully" and
  -- :wait returns normally, masking the compile failure. Pre-flight check.
  if vim.fn.executable("tree-sitter") ~= 1 then
    fail_cb(
      cb,
      ("ensure_parser(%s): `tree-sitter` CLI not on PATH; check mason installed `tree-sitter-cli`."):format(lang)
    )
    return false
  end

  install = { bufs = bufnr and { bufnr } or {}, cbs = cb and { cb } or {} }
  pending_install[lang] = install

  local function finish(err, ok)
    -- WARN: a stalled install still owns its waiters, even after a retry starts.
    if pending_install[lang] == install then
      pending_install[lang] = nil
    end
    local ready = false
    if err or not ok then
      notify(
        ("ensure_parser(%s): install failed: %s"):format(lang, tostring(err or "install returned failure")),
        vim.log.levels.WARN
      )
    else
      sign_parser_macos(lang)
      ready = verify_parser_ready(lang)
    end
    if ready then
      notify(("treesitter: %s parser ready"):format(lang), vim.log.levels.INFO)
      for _, buf in ipairs(install.bufs) do
        start_parser(buf, lang)
      end
    end
    for _, callback in ipairs(install.cbs) do
      pcall(callback, ready)
    end
  end

  notify(("treesitter: installing %s parser…"):format(lang), vim.log.levels.INFO)
  local ok_task, task = pcall(require("nvim-treesitter").install, { lang })
  if not ok_task then
    finish(task, false)
    return false
  end
  vim.defer_fn(function()
    if pending_install[lang] == install then
      pending_install[lang] = nil
      notify(("ensure_parser(%s): install exceeded 60s; will retry on next FileType"):format(lang), vim.log.levels.WARN)
    end
  end, 60000)
  task:await(vim.schedule_wrap(finish))
  return false
end

--- Rebuild installed parsers whose pinned revision changed.
local function update_parsers()
  if vim.fn.executable("tree-sitter") ~= 1 then
    notify("treesitter: `tree-sitter` CLI not on PATH; run :TSUpdate once installed", vim.log.levels.WARN)
    return
  end
  notify("treesitter: updating parsers…", vim.log.levels.INFO)
  require("nvim-treesitter").update():await(vim.schedule_wrap(function(err, ok)
    if err or not ok then
      notify(
        ("treesitter: parser update failed, run :TSUpdate (see :TSLog): %s"):format(tostring(err or "")),
        vim.log.levels.WARN
      )
      return
    end
    for _, lang in ipairs(require("nvim-treesitter").get_installed("parsers")) do
      sign_parser_macos(lang)
    end
    notify("treesitter: parsers updated; restart Neovim to load them", vim.log.levels.INFO)
  end))
end

if Config.use_nvim_treesitter then
  -- WARN: queries ship with the plugin and only match its pinned parser revisions.
  -- A plugin update without a parser update breaks highlighting ("Invalid node type").
  vim.api.nvim_create_autocmd("PackChanged", {
    group = vim.api.nvim_create_augroup("treesitter-update", { clear = true }),
    callback = function(event)
      if event.data.spec.name == "nvim-treesitter" and event.data.kind == "update" then
        update_parsers()
      end
    end,
  })

  vim.pack.add({
    { src = "https://github.com/nvim-treesitter/nvim-treesitter", version = "main" },
    { src = "https://github.com/nvim-treesitter/nvim-treesitter-textobjects", version = "main" },
  })

  -- HACK: silence nvim-treesitter's per-parser install chatter ("Installing
  -- parser", "Language installed", "Downloading ..."). Emitted via nvim_echo
  -- from log.lua's Logger:info — no config knob, so neuter the method.
  -- warn/error still surface.
  local ok_log, log = pcall(require, "nvim-treesitter.log")
  if ok_log and log and log.Logger then
    log.Logger.info = function() end
  end

  require("nvim-treesitter-textobjects").setup({
    select = { lookahead = true },
  })

  local select_map = {
    ["af"] = { "@function.outer", desc = "a function" },
    ["if"] = { "@function.inner", desc = "inner function" },
    ["al"] = { "@loop.outer", desc = "a loop" },
    ["il"] = { "@loop.inner", desc = "inner loop" },
    ["ac"] = { "@class.outer", desc = "a class" },
    ["ic"] = { "@class.inner", desc = "inner class" },
    ["ai"] = { "@conditional.outer", desc = "a conditional" },
    ["ii"] = { "@conditional.inner", desc = "inner conditional" },
    ["ak"] = { "@comment.outer", desc = "a comment" },
    ["ik"] = { "@comment.inner", desc = "inner comment" },
    ["aj"] = { "@cell", desc = "a cell" },
    ["ij"] = { "@cellcontent", desc = "inner cell" },
  }
  for lhs, spec in pairs(select_map) do
    vim.keymap.set({ "x", "o" }, lhs, function()
      require("nvim-treesitter-textobjects.select").select_textobject(spec[1], "textobjects")
    end, { desc = spec.desc })
  end

  -- Incremental selection via `n` (next sibling) textobject. Visual maps re-issue
  -- the textobject without leading `v`; nvim_feedkeys "v" is sync, treats keys as typed.
  -- WARN: don't bind <Tab>/<S-Tab> — <Tab> shares keycode 0x09 with <C-i> and
  -- shadows jumplist-forward even under CSI-u.
  vim.keymap.set("n", "<C-space>", ":normal van<CR>", { silent = true, desc = "TS: select around (expand)" })
  vim.keymap.set("x", "<C-space>", function()
    vim.api.nvim_feedkeys("an", "v", false)
  end, { desc = "TS: expand selection" })
  vim.keymap.set("n", "<BS>", ":normal vin<CR>", { silent = true, desc = "TS: select inside (shrink)" })
  vim.keymap.set("x", "<BS>", function()
    vim.api.nvim_feedkeys("in", "v", false)
  end, { desc = "TS: shrink selection" })

  -- Custom parsers not shipped with nvim-treesitter.
  local custom_parsers = {
    blood = {
      url = "https://github.com/anomalyco/tree-sitter-blood",
      revision = "53868306130cb4039580b2d12bf9d57684f93ab8",
    },
    fga = {
      url = "https://github.com/matoous/tree-sitter-fga",
      branch = "main",
      generate = false,
      queries = "queries",
    },
    godoc = {
      url = "https://github.com/fredrikaverpil/tree-sitter-godoc",
      branch = "main",
      generate = false,
      queries = "queries",
    },
  }

  local function inject_custom_parsers()
    local parsers = require("nvim-treesitter.parsers")
    for lang, info in pairs(custom_parsers) do
      parsers[lang] = { install_info = info }
    end
  end

  inject_custom_parsers()

  vim.api.nvim_create_autocmd("User", {
    pattern = "TSUpdate",
    callback = inject_custom_parsers,
  })

  require("lazyload").on_vim_enter(function()
    -- Async installs; cold bootstrap compiles run in the background, UI never
    -- blocks. See INJECTION_PARSERS above for why these exist.
    for _, lang in ipairs(INJECTION_PARSERS) do
      Config.ts.ensure_parser(lang)
    end
  end)

  -- WARN: registered at sourcing (not VimEnter) so it runs before LSP's FileType
  -- handlers — avoids races with plugins using treesitter on LspAttach.
  -- ensure_parser is async; a missing parser installs in the background and
  -- this buffer gets treesitter started when it lands.
  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("treesitter-start", { clear = true }),
    callback = function(event)
      local bufnr = event.buf
      local ft = event.match
      if ft == "" then
        return
      end

      local lang = vim.treesitter.language.get_lang(ft)
      if not lang then
        return
      end

      local ok = pcall(vim.treesitter.start, bufnr, lang)
      if ok then
        return
      end

      -- get_lang() falls back to ft for unmapped FTs (plugin floats: blink-cmp-menu,
      -- msg, ...). Skip langs nvim-treesitter doesn't know to avoid :messages spam.
      local parsers = require("nvim-treesitter.parsers")
      if not parsers[lang] then
        return
      end

      Config.ts.ensure_parser(lang, bufnr)
    end,
  })
end
