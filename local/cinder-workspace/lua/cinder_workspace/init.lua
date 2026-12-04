local view = require("cinder_workspace.view")
local config = require("cinder_workspace.config")

local M = {}
local state = {
  configured = false,
  current_root = nil,
  has_custom_base = false,
}

local function fail(message)
  return nil, message
end

local function current_root()
  if not state.current_root then
    return fail("当前没有打开的工作区")
  end
  return state.current_root
end

---@param opts? { default_base?: string }
function M.setup(opts)
  if opts and opts.default_base ~= nil then
    view.set_default_base(opts.default_base)
    config.set_default_registry_dir(opts.default_base)
    state.has_custom_base = opts.default_base ~= nil
  end
  if state.configured then
    return M
  end
  require("cinder_workspace.commands").setup(M)
  state.configured = true
  return M
end

function M.new(name)
  local root, err = view.create(name)
  if not root then
    return nil, err
  end
  state.current_root = root
  return root
end

function M.open(root)
  local snapshot, err = view.read(root)
  if not snapshot then
    return nil, err
  end
  state.current_root = snapshot.root
  return snapshot.root
end

function M.current()
  if not state.current_root then
    return nil
  end
  return view.read(state.current_root)
end

function M.attach(path, opts)
  local root, err = current_root()
  if not root then
    return nil, err
  end
  return view.attach(root, path, opts)
end

function M.detach(name)
  local root, err = current_root()
  if not root then
    return nil, err
  end
  return view.detach(root, name)
end

function M.close()
  state.current_root = nil
  return true
end

function M.export(path)
  local root, err = current_root()
  if not root then
    return nil, err
  end
  local snapshot, read_err = view.read(root)
  if not snapshot then
    return nil, read_err
  end
  local folders, folders_err = view.validate_folders(snapshot.folders)
  if not folders then
    return nil, folders_err
  end

  if path == nil then
    local env_ws = vim.env.CINDER_WORKSPACE
    if type(env_ws) == "string" and env_ws ~= "" then
      path = vim.fs.joinpath(env_ws, snapshot.name .. ".json")
    elseif state.has_custom_base then
      path = vim.fs.joinpath(view.get_default_base(), "snapshots", snapshot.name .. ".json")
    end
  end

  local written, write_err = config.write(path, {
    version = 1,
    name = snapshot.name,
    folders = folders,
  })
  if not written then
    return nil, write_err
  end

  local recorded, rec_err = config.record_entry({
    name = snapshot.name,
    root = state.current_root,
    snapshot = written,
  })
  if not recorded and rec_err then
    vim.notify(rec_err, vim.log.levels.WARN)
  end

  return written
end

function M.import(path)
  local document, err = config.read(path)
  if not document then
    return nil, err
  end
  local root, create_err = view.create(document.name, document.folders)
  if not root then
    return nil, create_err
  end
  state.current_root = root
  return root
end

return M
