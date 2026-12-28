-- Minimal vim.pack UI. :Pack opens a floating dashboard (update/clean/log/inspect).
-- Based on Andreas Schneider's pack-ui:
-- https://git.cryptomilk.org/users/asn/dotfiles.git/tree/dot_config/nvim/lua/plugins/pack-ui.lua

require("lazyload").on_vim_enter(function()
  local api = vim.api
  local ns = api.nvim_create_namespace("pack_ui")

  local MAX_COMMITS_PREVIEW = 10

  local function setup_highlights()
    local links = {
      PackUiHeader = "Title",
      PackUiButton = "Function",
      PackUiPluginLoaded = "String",
      PackUiPluginNotLoaded = "Comment",
      PackUiUpdateAvailable = "DiagnosticInfo",
      PackUiBreaking = "DiagnosticWarn",
      PackUiVersion = "Number",
      PackUiSectionHeader = "Label",
      PackUiSeparator = "FloatBorder",
      PackUiDetail = "Comment",
      PackUiHelp = "SpecialComment",
    }
    for group, target in pairs(links) do
      api.nvim_set_hl(0, group, { link = target, default = true })
    end
  end

  local state = {
    bufnr = nil,
    winid = nil,
    win_autocmd_id = nil,
    line_to_plugin = {}, -- 1-based line => plugin name
    plugin_lines = {}, -- plugin name => 1-based line
    expanded = {},
    show_help = false,
    results = {},
    checking = false,
    restoring = false,
    -- Invalidate pending callbacks on check, restore, or close.
    check_id = 0,
  }

  -- path => installed semver tag (false = none found). Session-cached.
  local tag_cache = {}
  -- path => resolved remote default branch (false = failed). Session-cached;
  -- the default branch never changes mid-session.
  local ref_cache = {}

  local function parse_semver(tag)
    return tag and vim.version.parse(tag, { strict = true })
  end

  -- Returns the installed semver tag (cached for the session).
  local function get_installed_tag(path)
    if not path then
      return nil
    end
    if tag_cache[path] ~= nil then
      return tag_cache[path] or nil
    end

    local result = vim.system({ "git", "-C", path, "tag", "--points-at", "HEAD" }, { text = true }):wait()
    if result.code == 0 then
      local latest_tag = nil
      local latest_ver = nil
      for tag in result.stdout:gmatch("[^\n]+") do
        local version = parse_semver(tag)
        if version and (not latest_ver or version > latest_ver) then
          latest_tag = tag
          latest_ver = version
        end
      end
      if latest_tag then
        tag_cache[path] = latest_tag
        return latest_tag
      end
    end

    tag_cache[path] = false
    return nil
  end

  local function git_log(path, range, callback)
    vim.system({ "git", "-C", path, "log", "--oneline", range }, { text = true }, function(res)
      local commits = {}
      if res.code == 0 and res.stdout then
        for line in res.stdout:gmatch("[^\n]+") do
          table.insert(commits, line)
        end
      end
      callback(commits, res.code == 0)
    end)
  end

  -- WARN: --oneline omits BREAKING CHANGE footers.
  local function is_breaking_commit(c)
    return c:match("%x+ %w+!:") or c:match("%x+ %w+%b()!:")
  end

  -- Forward decl: check_updates calls render() before render is defined.
  local render

  -- Resolve the remote default branch ref (cached per session).
  local function resolve_remote_ref(path, callback)
    if ref_cache[path] ~= nil then
      callback(ref_cache[path] or nil)
      return
    end
    vim.system({ "git", "-C", path, "symbolic-ref", "refs/remotes/origin/HEAD" }, { text = true }, function(result)
      if result.code == 0 then
        local ref = vim.trim(result.stdout)
        ref_cache[path] = ref
        callback(ref)
        return
      end
      local refs = { "origin/main", "origin/master" }
      local function try_ref(i)
        if i > #refs then
          ref_cache[path] = false
          callback(nil)
          return
        end
        vim.system({ "git", "-C", path, "rev-parse", "--verify", refs[i] }, { text = true }, function(r)
          if r.code == 0 then
            ref_cache[path] = refs[i]
            callback(refs[i])
          else
            try_ref(i + 1)
          end
        end)
      end
      try_ref(1)
    end)
  end

  -- Fetch all plugins and check for new commits on the remote
  local function check_updates()
    if state.checking or state.restoring then
      return
    end

    local plugins = vim.pack.get(nil, { info = false })
    if #plugins == 0 then
      return
    end

    state.check_id = state.check_id + 1
    local my_check_id = state.check_id
    state.checking = true
    state.results = {}
    render()

    local remaining = #plugins
    local failed = 0

    local function finish_one(name, result)
      vim.schedule(function()
        if state.check_id ~= my_check_id then
          return
        end
        remaining = remaining - 1
        if result then
          state.results[name] = result
        else
          failed = failed + 1
        end
        if remaining == 0 then
          state.checking = false
          if failed > 0 then
            vim.notify(string.format("vim.pack: %d plugin(s) failed to check", failed), vim.log.levels.WARN)
          end
          for plugin, check in pairs(state.results) do
            if #check.updates > 0 then
              state.expanded[plugin] = true
            end
          end
          render()
        end
      end)
    end

    for _, p in ipairs(plugins) do
      local path = p.path
      local name = p.spec.name
      local pinned_main = p.spec.version == "main"
      local range = type(p.spec.version) == "table" and p.spec.version or nil
      local current_tag = range and get_installed_tag(path) or nil

      local fetch_args = { "git", "-C", path, "fetch", "--quiet" }
      if range then
        table.insert(fetch_args, "--tags")
      end
      -- WARN: a stalled fetch blocks all further checks and restores.
      vim.system(fetch_args, { timeout = 30000 }, function(fetch_res)
        if fetch_res.code ~= 0 then
          finish_one(name, nil)
          return
        end

        local result = { updates = {} }
        local function set_updates(commits, tag)
          if #commits > 0 then
            result.updates = commits
            result.latest_ref = tag or commits[1]:match("^(%x+)")
            result.breaking = result.breaking or vim.iter(commits):any(is_breaking_commit)
          end
        end

        if range then
          vim.system(
            { "git", "-C", path, "tag", "--list", "--sort=-version:refname" },
            { text = true },
            function(tag_res)
              local cur_ver = parse_semver(current_tag)
              local latest_release_tag, latest_release
              local update_tag, update_version
              if tag_res.code == 0 then
                for tag in tag_res.stdout:gmatch("[^\n]+") do
                  local version = parse_semver(tag)
                  if version then
                    if not latest_release or version > latest_release then
                      latest_release_tag, latest_release = tag, version
                    end
                    if range:has(version) and (not update_version or version > update_version) then
                      update_tag, update_version = tag, version
                    end
                  end
                end
              end

              if cur_ver and update_version and update_version.major > cur_ver.major then
                result.breaking = true
              end

              -- Count from the latest release, even if it falls outside the requested range.
              local function after_released()
                if not latest_release_tag then
                  finish_one(name, result)
                  return
                end
                resolve_remote_ref(path, function(ref)
                  if not ref then
                    finish_one(name, result)
                    return
                  end
                  git_log(path, latest_release_tag .. ".." .. ref, function(unreleased)
                    result.unreleased_count = #unreleased
                    result.unreleased_breaking = vim.iter(unreleased):filter(is_breaking_commit):totable()
                    finish_one(name, result)
                  end)
                end)
              end

              if update_version and (not cur_ver or update_version > cur_ver) then
                git_log(path, "HEAD.." .. update_tag, function(commits)
                  set_updates(commits, update_tag)
                  after_released()
                end)
              else
                after_released()
              end
            end
          )
        else
          local function check_branch(ref)
            if not ref then
              finish_one(name, nil)
              return
            end
            git_log(path, "HEAD.." .. ref, function(commits, ok)
              if not ok and pinned_main then
                finish_one(name, nil)
                return
              end
              set_updates(commits)
              finish_one(name, result)
            end)
          end

          -- The Tree-sitter specs pin main even when origin/HEAD points elsewhere.
          if pinned_main then
            check_branch("refs/remotes/origin/main")
          else
            resolve_remote_ref(path, check_branch)
          end
        end
      end)
    end
  end

  -- Restore all plugins to revisions in the runtime lockfile.
  -- For each entry: install if missing, then `git checkout <rev>` (detached).
  -- Async via vim.system; reports a summary when all plugins finish.
  -- WARN: does not coordinate with an open vim.pack.update() confirm tab —
  -- if one is open, restoring concurrently can race on the lockfile write.
  local function restore_from_lock()
    if state.checking or state.restoring then
      vim.notify("vim.pack: busy, try again", vim.log.levels.WARN)
      return
    end

    local packlock = require("packlock")
    local lock_path = packlock.profile_lock()
    local lock, err = packlock.read_lock(lock_path)
    if not lock then
      vim.notify("vim.pack: lockfile read failed (" .. lock_path .. "): " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    if type(lock.plugins) ~= "table" then
      vim.notify("vim.pack: invalid lockfile (missing plugins table)", vim.log.levels.ERROR)
      return
    end

    local entries = {}
    for name, entry in pairs(lock.plugins) do
      if type(entry) == "table" and entry.rev then
        table.insert(entries, { name = name, rev = entry.rev, src = entry.src, version = entry.version })
      end
    end
    if #entries == 0 then
      vim.notify("vim.pack: lockfile has no plugins", vim.log.levels.INFO)
      return
    end

    local msg = string.format("Restore %d plugin(s) to lockfile revisions?", #entries)
    if vim.fn.confirm(msg, "&Yes\n&No", 2, "Question") ~= 1 then
      return
    end

    local installed = {}
    for _, p in ipairs(vim.pack.get(nil, { info = false })) do
      installed[p.spec.name] = p.path
    end

    state.restoring = true
    state.check_id = state.check_id + 1
    local my_check_id = state.check_id
    state.results = {}
    render()

    -- WARN: must pause BEFORE the first vim.pack.add (missing-plugin path) so
    -- the resulting PackChanged doesn't fire sync_back and clobber the
    -- committed lockfile with the still-stale runtime file.
    packlock.pause_sync()

    local remaining = #entries
    local restored, skipped, errors = 0, 0, 0
    local restored_revs = {}

    -- WARN: copy the committed lockfile verbatim to runtime rather than
    -- rebuilding from vim.pack.get(), so the runtime is byte-for-byte
    -- identical to what sync_back would propagate on VimLeavePre. A
    -- reconstructed lockfile may differ in field set/formatting (vim.pack's
    -- schema is not pinned), producing a false git diff.
    local function sync_runtime_from_committed()
      local ok, err = vim.uv.fs_copyfile(lock_path, packlock.runtime_path())
      if not ok then
        vim.notify("vim.pack: failed to sync runtime from lockfile: " .. tostring(err), vim.log.levels.ERROR)
      end
    end

    local function finish_all()
      local cancelled = state.check_id ~= my_check_id
      state.restoring = false
      -- HEAD changed; drop tag cache so re-renders re-resolve installed tags.
      tag_cache = {}
      -- WARN: resume_sync MUST run regardless of intermediate failures;
      -- otherwise pause_count stays >0 for the rest of the session and all
      -- sync_back/sync_to calls silently bail. sync_runtime_from_committed
      -- must still run BEFORE resume_sync to avoid the next PackChanged
      -- clobbering the committed lockfile with pre-restore runtime state.
      local sync_ok, sync_err = pcall(sync_runtime_from_committed)
      -- WARN: pin before resume_sync; vim.pack still holds the pre-restore revs
      -- and would write them back on its next lock write.
      packlock.pin_revs(restored_revs)
      packlock.resume_sync()
      local cross_ok, cross_err = pcall(packlock.sync_cross_profile)
      if not sync_ok then
        vim.notify("vim.pack: runtime sync failed: " .. tostring(sync_err), vim.log.levels.ERROR)
      end
      if not cross_ok then
        vim.notify("vim.pack: cross-profile sync failed: " .. tostring(cross_err), vim.log.levels.ERROR)
      end
      if cancelled then
        -- Window closed mid-restore; disk may be partially mutated.
        vim.notify(
          string.format(
            "vim.pack: restore cancelled (%d done, %d errors); lockfile is authoritative, re-run :Pack R to converge",
            restored,
            errors
          ),
          vim.log.levels.WARN
        )
        return
      end
      render()
      vim.notify(
        string.format("vim.pack: restored %d, skipped %d, errors %d", restored, skipped, errors),
        errors > 0 and vim.log.levels.WARN or vim.log.levels.INFO
      )
    end

    -- WARN: called both sync (skip/error path) and from vim.schedule (async
    -- path); safe because Lua for loop is single-threaded, so remaining only
    -- reaches 0 after all loop iterations have queued their callbacks.
    local function one_done()
      remaining = remaining - 1
      if remaining == 0 then
        finish_all()
      end
    end

    local function checkout(entry, path)
      vim.system({ "git", "-C", path, "checkout", "--quiet", entry.rev }, { text = true }, function(res)
        vim.schedule(function()
          -- Record before the cancel check: HEAD moved even if the UI closed.
          if res.code == 0 then
            restored_revs[entry.name] = entry.rev
          end
          if state.check_id ~= my_check_id then
            one_done()
            return
          end
          if res.code == 0 then
            restored = restored + 1
          else
            errors = errors + 1
            local git_err = vim.trim((res.stderr or "") ~= "" and res.stderr or (res.stdout or ""))
            vim.notify(
              string.format("vim.pack: %s checkout %s failed: %s", entry.name, entry.rev:sub(1, 7), git_err),
              vim.log.levels.ERROR
            )
          end
          one_done()
        end)
      end)
    end

    -- Check for uncommitted changes before checkout. Warn but proceed; git
    -- will refuse and surface a clear error if the working tree conflicts.
    -- WARN: --untracked-files=no — :helptags ALL generates doc/tags in every
    -- plugin and many upstreams don't .gitignore it, so untracked files are
    -- noise here. Only tracked-file modifications can be clobbered by checkout.
    local function with_dirty_check(entry, path)
      vim.system({ "git", "-C", path, "status", "--porcelain", "--untracked-files=no" }, { text = true }, function(res)
        vim.schedule(function()
          if state.check_id ~= my_check_id then
            one_done()
            return
          end
          if res.code == 0 and vim.trim(res.stdout) ~= "" then
            vim.notify(
              string.format("vim.pack: %s has uncommitted changes, attempting checkout anyway", entry.name),
              vim.log.levels.WARN
            )
          end
          checkout(entry, path)
        end)
      end)
    end

    for _, entry in ipairs(entries) do
      local path = installed[entry.name]
      if path and vim.uv.fs_stat(path) then
        with_dirty_check(entry, path)
      elseif entry.src then
        -- WARN: vim.pack.add is synchronous and runs inside this loop; with N
        -- missing plugins it blocks the UI for ~N clones. Acceptable since
        -- restores typically have 0–few missing entries (lockfile matches an
        -- already-installed set). If this changes, batch into a single add call.
        local spec = { src = entry.src, name = entry.name }
        if entry.version then
          spec.version = entry.version
        end
        local add_ok, add_err = pcall(vim.pack.add, { spec }, { load = false })
        if add_ok then
          -- WARN: get can throw after a successful add (same class of failure
          -- as add itself); uncaught it would abort mid-loop, leaving
          -- pause_count > 0 for the session.
          local get_ok, get_res = pcall(vim.pack.get, { entry.name }, { info = false })
          local p = get_ok and get_res[1]
          if p and p.path and vim.uv.fs_stat(p.path) then
            with_dirty_check(entry, p.path)
          else
            errors = errors + 1
            vim.notify(string.format("vim.pack: %s installed but path missing", entry.name), vim.log.levels.ERROR)
            one_done()
          end
        else
          errors = errors + 1
          vim.notify(
            string.format("vim.pack: %s install failed: %s", entry.name, tostring(add_err)),
            vim.log.levels.ERROR
          )
          one_done()
        end
      else
        skipped = skipped + 1
        vim.notify(
          string.format("vim.pack: %s not installed and no src in lock, skipping", entry.name),
          vim.log.levels.WARN
        )
        one_done()
      end
    end
  end

  --- Committed lock membership. `own` entries that are not active are stale
  --- (they still install on fresh machines); `other` entries are needed when
  --- the other profile runs. err is set when the other lock exists but cannot
  --- be read, so callers can refuse to treat its plugins as unowned.
  ---@return table own, table other, string|nil err
  local function lock_owners()
    local packlock = require("packlock")
    local own = packlock.read_lock(packlock.profile_lock())
    local other_path = packlock.other_profile_lock()
    local other, other_err = packlock.read_lock(other_path)
    local err = nil
    if not other and vim.uv.fs_lstat(other_path) then
      err = other_path .. ": " .. tostring(other_err)
    end
    return (own and own.plugins) or {}, (other and other.plugins) or {}, err
  end

  local function build_content()
    local plugins = vim.pack.get(nil, { info = false })
    local packlock = require("packlock")
    local own_lock, other_lock, lock_err = lock_owners()

    local loaded = {}
    local not_loaded = {}
    local max_name = 0
    for _, p in ipairs(plugins) do
      p.rev = packlock.pinned_rev(p.spec.name) or p.rev
      max_name = math.max(max_name, #p.spec.name)
      if p.active then
        table.insert(loaded, p)
      else
        table.insert(not_loaded, p)
      end
    end

    local function by_name(a, b)
      return a.spec.name < b.spec.name
    end
    table.sort(loaded, by_name)
    table.sort(not_loaded, by_name)

    local lines = {}
    local hls = {} -- { line, col_start, col_end, hl_group }
    local line_to_plugin = {}
    local plugin_lines = {}

    local function add(text, hl)
      local lnum = #lines
      lines[#lines + 1] = text
      if hl then
        table.insert(hls, { lnum, 0, #text, hl })
      end
    end

    local function add_hl(lnum, col_start, col_end, hl)
      table.insert(hls, { lnum, col_start, col_end, hl })
    end

    local status = state.checking and "  (checking...)" or (state.restoring and "  (restoring...)" or "")
    local header = string.format(" vim.pack -- %d plugins | %d loaded%s", #plugins, #loaded, status)
    add(header, "PackUiHeader")

    local win_width = state.winid and api.nvim_win_get_width(state.winid) or 80
    local sep = " " .. string.rep("─", win_width - 1)
    add(sep, "PackUiSeparator")

    local bar = " [U]pdate All  [u] Update  [C]heck  [R]estore  [X] Clean  [D]elete  [L] Log  [?] Help"
    add(bar)
    -- gmatch () captures are 1-based; the end capture points one past the
    -- match — exactly the exclusive end_col extmarks expect.
    local lnum = #lines - 1
    for s, e in bar:gmatch("()%[.-%]()") do
      add_hl(lnum, s - 1, e - 1, "PackUiButton")
    end

    if state.show_help then
      add("")
      add(" Keymaps:", "PackUiHelp")
      add("   U       Update all plugins (opens confirm tab; :w to apply)", "PackUiHelp")
      add("   u       Update plugin under cursor (opens confirm tab; :w to apply)", "PackUiHelp")
      add("   C       Check remote for new commits", "PackUiHelp")
      add("   R       Restore all plugins to revisions in lockfile", "PackUiHelp")
      add("   X       Clean non-active plugins (keeps other profile's lock entries)", "PackUiHelp")
      add("   D       Delete plugin under cursor (non-active only)", "PackUiHelp")
      add("   stale   Tag: in this profile's lock but not added (yet); installs on fresh machines", "PackUiHelp")
      add("   L       Open update log file", "PackUiHelp")
      add("   <CR>    Toggle plugin details", "PackUiHelp")
      add("   ]]      Jump to next plugin", "PackUiHelp")
      add("   [[      Jump to previous plugin", "PackUiHelp")
      add("   q/Esc   Close window", "PackUiHelp")
    end

    local function render_plugin(p, icon, hl_group, note, note_hl)
      local name = p.spec.name
      local result = state.results[name] or {}
      local commits = result.updates or {}
      local unreleased_count = result.unreleased_count or 0
      local unreleased_breaking = result.unreleased_breaking or {}
      local tag = type(p.spec.version) == "table" and get_installed_tag(p.path) or nil
      local ver_display = tag or (p.rev and p.rev:sub(1, 7)) or tostring(p.spec.version or "")
      local latest = result.latest_ref
      if latest then
        local latest_display = ver_display:match("^v?") .. latest:gsub("^v", "")
        if latest_display ~= ver_display then
          ver_display = ver_display .. " → " .. latest_display
        end
      end

      local line = "   "
      local function append(text, hl)
        local start = #line
        line = line .. text
        if hl and #text > 0 then
          add_hl(#lines, start, #line, hl)
        end
      end

      append(icon, hl_group)
      append(" ")
      append(name, hl_group)
      append(string.rep(" ", max_name - #name + 2))
      append(ver_display, result.breaking and "PackUiBreaking" or "PackUiVersion")
      if #commits > 0 then
        append(string.format("  ↑%d", #commits), result.breaking and "PackUiBreaking" or "PackUiUpdateAvailable")
      end
      if unreleased_count > 0 then
        append(string.format("  +%d unreleased", unreleased_count), "PackUiUpdateAvailable")
      end
      if #unreleased_breaking > 0 then
        append(string.format("  ⚠ %d breaking unreleased", #unreleased_breaking), "PackUiBreaking")
      end
      if note then
        append("  " .. note, note_hl or "PackUiDetail")
      end
      add(line)
      line_to_plugin[#lines] = name
      plugin_lines[name] = #lines

      if state.expanded[name] then
        local function detail(text, hl)
          add(text, hl)
          line_to_plugin[#lines] = name
        end

        detail(string.format("     Path:    %s", p.path), "PackUiDetail")
        detail(string.format("     Source:  %s", p.spec.src), "PackUiDetail")
        if p.rev then
          detail(string.format("     Rev:     %s", p.rev), "PackUiDetail")
        end
        if #commits > 0 then
          local limit = result.show_all and #commits or math.min(#commits, MAX_COMMITS_PREVIEW)
          for i = 1, limit do
            local c = commits[i]
            detail("     " .. c, is_breaking_commit(c) and "PackUiBreaking" or nil)
          end
          if limit < #commits then
            detail(string.format("     ... and %d more (Enter to expand)", #commits - limit), "PackUiDetail")
          end
          add("")
        end
        if unreleased_count > 0 then
          detail(string.format("     +%d unreleased commit(s) on main", unreleased_count), "PackUiUpdateAvailable")
          add("")
        end
        if #unreleased_breaking > 0 then
          detail(
            string.format("     ⚠ %d breaking change(s) unreleased on main:", #unreleased_breaking),
            "PackUiBreaking"
          )
          for _, c in ipairs(unreleased_breaking) do
            detail("       " .. c, "PackUiBreaking")
          end
          add("")
        end
      end
    end

    -- Loaded
    add("")
    add(string.format(" Loaded (%d)", #loaded), "PackUiSectionHeader")
    for _, p in ipairs(loaded) do
      render_plugin(p, "●", "PackUiPluginLoaded")
    end

    -- Not Loaded
    if #not_loaded > 0 then
      add("")
      add(string.format(" Not Loaded (%d)", #not_loaded), "PackUiSectionHeader")
      if lock_err then
        add("   cannot read " .. lock_err .. "; profile tags incomplete", "PackUiBreaking")
      end
      local other = packlock.other_profile()
      for _, p in ipairs(not_loaded) do
        local name = p.spec.name
        local tags = {}
        if own_lock[name] then
          tags[#tags + 1] = "stale: in " .. Config.profile .. " lock"
        end
        if other_lock[name] then
          tags[#tags + 1] = other
        end
        local note = #tags > 0 and ("[" .. table.concat(tags, ", ") .. "]") or nil
        render_plugin(p, "○", "PackUiPluginNotLoaded", note, own_lock[name] and "PackUiBreaking" or nil)
      end
    end

    state.line_to_plugin = line_to_plugin
    state.plugin_lines = plugin_lines

    return lines, hls
  end

  render = function()
    if not state.bufnr or not api.nvim_buf_is_valid(state.bufnr) then
      return
    end

    local lines, hls = build_content()

    vim.bo[state.bufnr].modifiable = true
    api.nvim_buf_set_lines(state.bufnr, 0, -1, false, lines)
    vim.bo[state.bufnr].modifiable = false
    vim.bo[state.bufnr].modified = false

    api.nvim_buf_clear_namespace(state.bufnr, ns, 0, -1)
    for _, hl in ipairs(hls) do
      api.nvim_buf_set_extmark(state.bufnr, ns, hl[1], hl[2], {
        end_col = hl[3],
        hl_group = hl[4],
      })
    end
  end

  local function plugin_at_cursor()
    if not state.winid or not api.nvim_win_is_valid(state.winid) then
      return nil
    end
    local row = api.nvim_win_get_cursor(state.winid)[1]
    return state.line_to_plugin[row]
  end

  -- Reset transient UI state (called by both close() and WinClosed)
  local function reset_state()
    state.winid = nil
    state.bufnr = nil
    state.expanded = {}
    state.show_help = false
    state.results = {}
    state.checking = false
    state.restoring = false
    -- Invalidate any in-flight check_updates callbacks
    state.check_id = state.check_id + 1
    -- WARN: drop tag_cache too. close() is called before vim.pack.update(),
    -- which moves HEADs without firing our restore path, leaving cached tags
    -- stale on next :Pack open.
    tag_cache = {}
  end

  local function close()
    -- WARN: remove autocmd first to prevent it from corrupting state on re-open.
    if state.win_autocmd_id then
      pcall(api.nvim_del_autocmd, state.win_autocmd_id)
      state.win_autocmd_id = nil
    end
    if state.winid and api.nvim_win_is_valid(state.winid) then
      api.nvim_win_close(state.winid, true)
    end
    -- Buffer has bufhidden=wipe — wiped automatically when window closes.
    reset_state()
  end

  local function jump_plugin(direction)
    if not state.winid or not api.nvim_win_is_valid(state.winid) then
      return
    end
    local row = api.nvim_win_get_cursor(state.winid)[1]

    -- WARN: navigate by plugin_lines (header lines only). line_to_plugin
    -- maps every rendered row (including expanded details) to its owning
    -- plugin, so iterating it would step through detail rows.
    local plines = {}
    for _, lnum in pairs(state.plugin_lines) do
      table.insert(plines, lnum)
    end
    table.sort(plines)

    if direction > 0 then
      for _, lnum in ipairs(plines) do
        if lnum > row then
          api.nvim_win_set_cursor(state.winid, { lnum, 0 })
          return
        end
      end
      if #plines > 0 then
        api.nvim_win_set_cursor(state.winid, { plines[1], 0 })
      end
    else
      for i = #plines, 1, -1 do
        if plines[i] < row then
          api.nvim_win_set_cursor(state.winid, { plines[i], 0 })
          return
        end
      end
      if #plines > 0 then
        api.nvim_win_set_cursor(state.winid, { plines[#plines], 0 })
      end
    end
  end

  -- Buffer-local keymaps; survive re-focus since buffer persists.
  local function setup_keymaps()
    local buf = state.bufnr
    local opts = { buffer = buf, silent = true, nowait = true }

    vim.keymap.set("n", "q", close, opts)
    vim.keymap.set("n", "<Esc>", close, opts)

    -- WARN: vim.pack.update() opens a confirm buffer; user must `:w` to apply
    -- AND write the lockfile. Closing the confirm tab without `:w` leaves the
    -- lockfile stale even if some plugins were checked out previously.
    vim.keymap.set("n", "U", function()
      close()
      vim.pack.update()
    end, opts)

    vim.keymap.set("n", "u", function()
      local name = plugin_at_cursor()
      if name then
        close()
        vim.pack.update({ name })
      end
    end, opts)

    -- WARN: skip plugins in the other profile's lock. On a machine that runs
    -- both profiles, cleaning them in essentials would delete full's plugins.
    vim.keymap.set("n", "X", function()
      local _, other_lock, lock_err = lock_owners()
      if lock_err then
        vim.notify("vim.pack: clean aborted, cannot read " .. lock_err, vim.log.levels.ERROR)
        return
      end
      local to_clean, kept = {}, {}
      for _, p in ipairs(vim.pack.get(nil, { info = false })) do
        if not p.active then
          table.insert(other_lock[p.spec.name] and kept or to_clean, p.spec.name)
        end
      end
      local kept_msg = #kept > 0
          and string.format("\n\nKeeping %d plugin(s) in the %s lock.", #kept, require("packlock").other_profile())
        or ""

      if #to_clean == 0 then
        vim.notify("vim.pack: nothing to clean" .. kept_msg, vim.log.levels.INFO)
        return
      end

      local msg =
        string.format("Remove %d non-active plugin(s)?\n\n%s%s", #to_clean, table.concat(to_clean, "\n"), kept_msg)
      local choice = vim.fn.confirm(msg, "&Yes\n&No", 2, "Question")
      if choice == 1 then
        close()
        local ok, err = pcall(vim.pack.del, to_clean)
        if ok then
          vim.notify(string.format("vim.pack: removed %d plugin(s)", #to_clean), vim.log.levels.INFO)
        else
          vim.notify("vim.pack: " .. tostring(err), vim.log.levels.ERROR)
        end
      end
    end, opts)

    -- Delete plugin under cursor
    vim.keymap.set("n", "D", function()
      local name = plugin_at_cursor()
      if not name then
        return
      end

      local pdata = vim.pack.get({ name }, { info = false })
      if #pdata == 0 then
        vim.notify(string.format("vim.pack: %s is not installed", name), vim.log.levels.WARN)
        return
      end
      if pdata[1].active then
        vim.notify(string.format("vim.pack: %s is active, remove from config first", name), vim.log.levels.WARN)
        return
      end

      local _, other_lock, lock_err = lock_owners()
      if lock_err then
        vim.notify("vim.pack: delete aborted, cannot read " .. lock_err, vim.log.levels.ERROR)
        return
      end
      local prompt = string.format("Delete plugin %s?", name)
      if other_lock[name] then
        prompt = string.format(
          "%s is in the %s lock; that profile will reinstall it. Delete anyway?",
          name,
          require("packlock").other_profile()
        )
      end
      local choice = vim.fn.confirm(prompt, "&Yes\n&No", 2, "Question")
      if choice == 1 then
        close()
        local del_ok, err = pcall(vim.pack.del, { name })
        if del_ok then
          vim.notify(string.format("vim.pack: removed %s", name), vim.log.levels.INFO)
        else
          vim.notify("vim.pack: " .. tostring(err), vim.log.levels.ERROR)
        end
      end
    end, opts)

    -- Open log
    vim.keymap.set("n", "L", function()
      close()
      local log_path = vim.fs.joinpath(vim.fn.stdpath("log"), "nvim-pack.log")
      if vim.uv.fs_stat(log_path) then
        vim.cmd.edit(log_path)
      else
        vim.notify("vim.pack: no log file yet", vim.log.levels.INFO)
      end
    end, opts)

    -- Toggle details: 3-state cycle when commits are truncated
    vim.keymap.set("n", "<CR>", function()
      local name = plugin_at_cursor()
      if name then
        local result = state.results[name]
        if not state.expanded[name] then
          state.expanded[name] = true
        elseif result and #result.updates > MAX_COMMITS_PREVIEW and not result.show_all then
          result.show_all = true
        else
          state.expanded[name] = false
          if result then
            result.show_all = nil
          end
        end
        render()
        if state.plugin_lines[name] then
          api.nvim_win_set_cursor(state.winid, { state.plugin_lines[name], 0 })
        end
      end
    end, opts)

    vim.keymap.set("n", "]]", function()
      jump_plugin(1)
    end, opts)
    vim.keymap.set("n", "[[", function()
      jump_plugin(-1)
    end, opts)

    vim.keymap.set("n", "C", check_updates, opts)

    vim.keymap.set("n", "R", restore_from_lock, opts)

    vim.keymap.set("n", "?", function()
      state.show_help = not state.show_help
      render()
    end, opts)
  end

  local function open()
    -- Already open: focus it
    if state.winid and api.nvim_win_is_valid(state.winid) then
      api.nvim_set_current_win(state.winid)
      return
    end

    state.bufnr = api.nvim_create_buf(false, true)
    vim.bo[state.bufnr].buftype = "nofile"
    vim.bo[state.bufnr].bufhidden = "wipe"
    vim.bo[state.bufnr].swapfile = false
    vim.bo[state.bufnr].filetype = "pack-ui"

    local cols = vim.o.columns
    local lines = vim.o.lines
    local width = math.min(cols - 4, math.max(math.floor(cols * 0.8), 60))
    local height = math.min(lines - 4, math.max(math.floor(lines * 0.7), 20))
    local row = math.floor((lines - height) / 2)
    local col = math.floor((cols - width) / 2)

    state.winid = api.nvim_open_win(state.bufnr, true, {
      relative = "editor",
      width = width,
      height = height,
      row = row,
      col = col,
      style = "minimal",
      border = "rounded",
      title = " vim.pack ",
      title_pos = "center",
    })

    vim.wo[state.winid].cursorline = true
    vim.wo[state.winid].wrap = false

    render()
    setup_keymaps()

    -- Track WinClosed for external closes (:quit, <C-w>c). Store the autocmd
    -- ID so close() can remove it; otherwise re-opening immediately after an
    -- explicit close races on state.
    local captured_winid = state.winid
    state.win_autocmd_id = api.nvim_create_autocmd("WinClosed", {
      buffer = state.bufnr,
      once = true,
      callback = function(ev)
        if tonumber(ev.match) ~= captured_winid then
          return
        end
        state.win_autocmd_id = nil
        reset_state()
      end,
    })
  end

  api.nvim_create_user_command("Pack", function(opts)
    -- WARN: vim.pack.update() (no force) opens a confirm tab. The lockfile
    -- is only written after the user `:w`s that buffer. With bang, force=true
    -- skips confirmation and writes the lockfile immediately.
    if opts.args == "update" or opts.args == "update-all" then
      vim.pack.update(nil, { force = opts.bang })
      return
    end
    open()
    if opts.args == "check" then
      check_updates()
    end
  end, {
    nargs = "?",
    bang = true,
    complete = function()
      return { "check", "update", "update-all" }
    end,
    desc = "Open vim.pack plugin manager UI (use ! to update without confirm)",
  })

  setup_highlights()
end)
