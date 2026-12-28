local M = {}

-- WARN: PackChanged and the post-add check can race on first install.
local inflight = {}

local function missing(dir, artifact)
  return #vim.fn.glob(vim.fs.joinpath(dir, artifact), false, true) == 0
end

local function build(name, dir, artifact)
  local installer = vim.fs.joinpath(dir, "install.sh")
  if vim.fn.filereadable(installer) ~= 1 then
    vim.notify(name .. ": install.sh not found at " .. installer, vim.log.levels.WARN)
    return
  end
  if inflight[installer] then
    vim.notify(name .. ": install already in progress", vim.log.levels.INFO)
    return
  end
  inflight[installer] = true
  vim.notify(name .. ": running install.sh ...", vim.log.levels.INFO)
  -- WARN: install.sh may lack the executable bit on a fresh clone.
  vim.system(
    { "sh", installer },
    { cwd = dir },
    vim.schedule_wrap(function(out)
      inflight[installer] = nil
      if out.code ~= 0 then
        local detail
        if out.stderr and #out.stderr > 0 then
          detail = out.stderr
        elseif out.stdout and #out.stdout > 0 then
          detail = out.stdout
        else
          detail = "exit " .. out.code
        end
        vim.notify(name .. ": install.sh failed: " .. detail, vim.log.levels.ERROR)
      elseif missing(dir, artifact) then
        vim.notify(name .. ": install.sh succeeded but no artifact found (unsupported platform?)", vim.log.levels.ERROR)
      else
        vim.notify(name .. ": build complete", vim.log.levels.INFO)
      end
    end)
  )
end

function M.on_pack_changed(name, fn)
  vim.api.nvim_create_autocmd("PackChanged", {
    callback = function(ev)
      if ev.data.spec.name == name and ev.data.kind ~= "delete" then
        fn(ev)
      end
    end,
  })
end

--- WARN: Register before vim.pack.add, then run the returned check after add.
---@param name string
---@param subdir string Directory containing install.sh, empty for the plugin root.
---@param artifact string Glob relative to the installer directory.
---@return fun()
function M.setup(name, subdir, artifact)
  assert(type(artifact) == "string" and artifact ~= "", "pack_build: expected an artifact glob")
  M.on_pack_changed(name, function(ev)
    build(name, vim.fs.joinpath(ev.data.path, subdir), artifact)
  end)

  return function()
    local plugin = vim.pack.get({ name }, { info = false })[1]
    local dir = vim.fs.joinpath(plugin.path, subdir)
    if missing(dir, artifact) then
      build(name, dir, artifact)
    end
  end
end

return M
