-- Workspace-aware navigation helpers connecting `cinder-workspace` with `Snacks`.
-- Because `cinder-workspace` aggregates projects via directory symlinks, file and grep
-- pickers automatically enable `follow = true` (`-L`) whenever a workspace is active.

local M = {}

---@return { name: string, root: string, folders: table[] }?
function M.active_workspace()
  local ok, workspace = pcall(require, "cinder_workspace")
  if not ok then
    return nil
  end
  local snapshot, err = workspace.current()
  if err then
    vim.notify(err, vim.log.levels.ERROR)
    return nil
  end
  return snapshot
end

---@param mode? "project"|"cwd"
---@return string root, boolean is_workspace
function M.resolve_root(mode)
  local snapshot = M.active_workspace()
  if snapshot then
    return snapshot.root, true
  end
  if mode == "cwd" then
    return vim.fn.getcwd(), false
  end
  return LazyVim.root(), false
end

---@param mode? "project"|"cwd"
function M.open(mode)
  mode = mode or "project"
  if mode ~= "project" and mode ~= "cwd" then
    vim.notify("未知 explorer 模式: " .. tostring(mode), vim.log.levels.ERROR)
    return nil
  end
  local root = M.resolve_root(mode)
  return Snacks.explorer({ cwd = root })
end

---@param mode? "project"|"cwd"
function M.find_files(mode)
  local root, is_ws = M.resolve_root(mode)
  return Snacks.picker.files({
    cwd = root,
    follow = is_ws or nil,
  })
end

---@param mode? "project"|"cwd"
function M.grep(mode)
  local root, is_ws = M.resolve_root(mode)
  return Snacks.picker.grep({
    cwd = root,
    follow = is_ws or nil,
  })
end

return M
