# nvim-013

Personal Neovim 0.13+ config. Built on `vim.pack`. No plugin manager.

## Profiles

Two: `essentials` (default), `full`. Set via env:

```sh
LOCAL_NVIM_PLUGIN_MODE=ALL nvim   # full
nvim                              # essentials
```

`essentials` boots bare machine. No node/cargo/go/python need. LSP, lang plugins, debug stack skipped.
`full` loads everything.

Files gate via `Config.only_essential_plugins()`. Top of file:

```lua
if Config.only_essential_plugins() then return end
```

## Python type checkers

`ty` and `basedpyright` are both enabled through mason, but only one attaches per
buffer. `lua/python_lsp.lua` picks; `root_dir` gates in `after/lsp/ty.lua` and
`after/lsp/basedpyright.lua` keep the loser from starting, and `plugin/lsp.lua`
detaches one that attached before the decision changed.

Marker wins:

- `ty.toml`, `.ty`, or `[tool.ty]` in `pyproject.toml` → ty
- `pyrightconfig.json`, `[tool.basedpyright]`, or `[tool.pyright]` → basedpyright
- no marker → ty

`.ty` is only a selection marker; ty itself reads `ty.toml` and `[tool.ty]`.

If the chosen binary is missing, the other one is used. `ruff` stays on for lint
and format either way.

WARN: mason's registry still pins `ty` at `0.0.115` (v1 is on PyPI). The python
group installs that build until mason updates.

## Blood

Both profiles detect `.blood` files and use Blood's indentation and comment
settings. The pinned Tree-sitter parser installs on first open and provides
highlighting and folds. With `blood` on `PATH`, the full profile starts
`blood lsp` for diagnostics, hover, and go-to-definition inside a Blood
workspace, package, or Git repository.

`vendor/blood/` contains the Neovim runtime files from Blood v0.0.24. When
updating them, pin the parser revision from the same release's
`editors/zed/extension.toml`. If the revision changes, run `:TSUpdate blood`
and restart Neovim. Opening a file only installs a missing parser.

## Database client

In the full profile, `:Sqmeow` opens the database drawer and result grid.
Use `:Sqmeow add` for personal connections or `.sqmeow/connections.toml`
for project connections. `:Sqmeow scratch` creates a query file. On first
launch, wait for the automatic engine download before querying. To build from
source, run `:Sqmeow install cargo`.
`:checkhealth sqmeow` shows engine status. Query history stays in memory
for the session.

## Lockfiles

Per-profile. Both committed:

```
nvim-pack-lock.full.json        53 plugins
nvim-pack-lock.essentials.json  25 plugins
nvim-pack-lock.json             runtime, gitignored
```

WARN: the lockfile is the profile's real plugin set. At the first
`vim.pack.add()` call, `vim.pack` installs every plugin in the lockfile, even
ones whose `plugin/` file was gated. A full-only entry left in the essentials
lock gets installed on a bare machine. `vim.pack.add()` gating only controls
what is loaded, not what the lockfile installs.

Init.lua shim (see `lua/packlock.lua`):

- **Startup**: build `nvim-pack-lock.json` from the active profile lock, then valid entries for already-installed plugins from the other profile lock, then from the previous runtime lock. Picks up profile switches without making `vim.pack` repair those extras on every startup.
- **`PackChanged`** (debounced 200ms): write the runtime entries that are in the committed profile lock or active this session to the current profile lock, then merge runtime revs into the other profile's lock. Cross-sync keeps shared plugins on identical revs across profiles.
- **`VimLeavePre`**: flush pending debounce + final sync. Catches anything missed.
- **Stale check**: 10s after `VimEnter`, warn about plugins in the profile lock that no `vim.pack.add()` registered. They still install on a fresh machine. `:Pack` tags installed ones `stale`; if no config adds them, `D` removes the directory and the lock entry. Uninstalled ones never show in `:Pack`; delete their entry from the committed lock by hand. Adds behind a callback that may never fire (parser install) register up front with `load = false` so they do not show up here.

Lock writes go through a temp file + rename, so a crash mid-write keeps the old lock.

Updating `nvim-treesitter` also rebuilds installed parsers in the background.
Wait for the "parsers updated" message, then restart Neovim.

WARN: `R` (restore) runs raw `git checkout` and skips plugin build hooks.
If it moves `nvim-treesitter`, run `:TSUpdate` and restart Neovim.
`vim.pack` keeps the pre-restore revs in memory, so the shim pins the restored
revs until `vim.pack` changes that plugin or Neovim restarts.

Result: `:Pack update` updates plugins → autocmd writes back → `git diff` shows lock change → commit.

Profile switch: just relaunch with/without `LOCAL_NVIM_PLUGIN_MODE=ALL`. Startup re-hydrates from the new profile's committed lockfile.

## Commands

```vim
:Pack             " open UI
:Pack check       " fetch remotes, show pending updates
:Pack update      " update all (opens confirm tab; :w to apply)
:Pack update-all  " synonym for :Pack update
:Pack! update     " update all, no confirm, write lock immediately
:PackLockSyncTo <profile>  " manually sync overlapping plugins from other profile's lock
```

UI keymaps: `U` update all, `u` update under cursor, `C` check remote, `R` restore all to lockfile revs, `X` clean non-active (skips plugins in the other profile's lock), `D` delete under cursor (extra confirm for other-profile plugins), `L` log, `<CR>` toggle details, `]]`/`[[` jump plugins, `?` help, `q`/`<Esc>` close.

The pack log is in `stdpath("state")/logs/nvim-pack.log`.

WARN: `vim.pack.update()` opens confirm tab. Lock written on `:w`. Close without `:w` → no checkout, no lock update. Use `:Pack!` variant to skip.

## stylua

Need `unzip` on PATH. Mason fetches pre-built binary as zip, no fallback.

```sh
brew install unzip   # mac
apt install unzip    # debian
```

## Layout

```
init.lua              entry, profile detect, lock shim
plugin/               auto-loaded files, vim.pack.add per plugin
plugin/0000_priority/ load before others (mason, treesitter)
plugin/lang/          per-language plugins (gated)
lua/                  shared modules (lazyload, packlock, etc.)
queries/              treesitter query overrides
after/                runtime overrides
```

## Bootstrap fresh machine

```sh
git clone <dotfiles>
cd dotfiles && stow -d unix/stow -t ~ vim
nvim                    # essentials hydrates from .essentials.json
# or
LOCAL_NVIM_PLUGIN_MODE=ALL nvim   # full hydrates from .full.json
```

First run installs all plugins at lockfile revs. Subsequent runs use cached.

If the profile locks changed since your last install, existing checkouts stay
at their old revisions. After opening the updated config, run
`:lua vim.pack.update(nil, { target = "lockfile" })`, review the changes, write
with `:w`, then relaunch Neovim. This applies the pinned revisions, including
Oil's fix for opening directories on Neovim 0.13.
