local view = require("cinder_workspace.view")

local M = {}

local state = {
  configured = false,
  current_root = nil,
}

local ATTACH_OPTS = { name = true, workspace = true }
local DETACH_OPTS = { workspace = true }

local function fail(message, ...)
  return nil, message:format(...)
end

local function check_opts(operation, opts, allowed)
  if opts == nil then
    return {}
  end
  if type(opts) ~= "table" then
    return fail("%s 的 opts 必须是 table", operation)
  end
  for key in pairs(opts) do
    if not allowed[key] then
      return fail("%s 不支持 opts.%s", operation, tostring(key))
    end
  end
  return opts
end

-- attach/detach 的目标：指定名称的工作区，否则当前工作区。
local function target_root(name)
  if name ~= nil then
    return view.locate(name)
  end
  if not state.current_root then
    return fail("当前没有打开的工作区")
  end
  return state.current_root
end

---@param opts? { default_base?: string }
function M.setup(opts)
  if opts and opts.default_base ~= nil then
    view.set_default_base(opts.default_base)
  end
  if not state.configured then
    require("cinder_workspace.commands").setup(M)
    state.configured = true
  end
  return M
end

function M.base()
  return view.base()
end

function M.list()
  return view.list()
end

function M.new(name)
  local root, err = view.create(name)
  if not root then
    return nil, err
  end
  state.current_root = root
  return root
end

function M.open(name)
  local snapshot, err = view.find(name)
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

---O(1) zero-I/O accessor for statuslines and UI indicators.
---@return string?
function M.current_name()
  if not state.current_root then
    return nil
  end
  return vim.fs.basename(state.current_root)
end

---@param path? string
---@param opts? { name?: string, workspace?: string }
function M.attach(path, opts)
  local checked, opts_err = check_opts("attach", opts, ATTACH_OPTS)
  if not checked then
    return nil, opts_err
  end
  local root, err = target_root(checked.workspace)
  if not root then
    return nil, err
  end
  return view.attach(root, path, checked.name)
end

---@param name string
---@param opts? { workspace?: string }
function M.detach(name, opts)
  local checked, opts_err = check_opts("detach", opts, DETACH_OPTS)
  if not checked then
    return nil, opts_err
  end
  local root, err = target_root(checked.workspace)
  if not root then
    return nil, err
  end
  return view.detach(root, name)
end

function M.close()
  state.current_root = nil
  return true
end

function M.delete(name)
  local root, err = view.delete(name)
  if not root then
    return nil, err
  end
  if state.current_root == root then
    state.current_root = nil
  end
  return true
end

return M
