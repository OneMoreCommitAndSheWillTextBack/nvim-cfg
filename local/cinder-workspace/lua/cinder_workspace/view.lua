local uv = vim.uv

local M = {}

local MARKER_NAME = ".cinder-workspace"
local MARKER_PLUGIN = "cinder-workspace"
local MARKER_VERSION = 1
local DIRECTORY_MODE = 493 -- 0755
local FILE_MODE = 420 -- 0644
local configured_default_base = nil

local function fail(message, ...)
  return nil, message:format(...)
end

local function is_missing(err)
  return tostring(err):find("ENOENT", 1, true) ~= nil
end

local function is_absolute(path)
  return path:sub(1, 1) == "/"
end

local function expand_home(path)
  if path == "~" or vim.startswith(path, "~/") then
    local home = vim.env.HOME
    if type(home) ~= "string" or home == "" then
      return fail("无法展开 ~：HOME 未设置")
    end
    return home .. path:sub(2)
  end
  return path
end

local function normalize_path(path, base)
  if type(path) ~= "string" or path == "" then
    return fail("路径必须是非空字符串")
  end
  if path:find("\0", 1, true) then
    return fail("路径不能包含 NUL 字符")
  end

  local expanded, err = expand_home(path)
  if not expanded then
    return nil, err
  end
  if not is_absolute(expanded) then
    base = base or vim.fn.getcwd()
    expanded = vim.fs.joinpath(base, expanded)
  end
  return vim.fs.normalize(expanded)
end

local function lstat(path)
  local stat, err = uv.fs_lstat(path)
  return stat, err
end

local function read_file(path)
  local fd, open_err = uv.fs_open(path, "r", 0)
  if not fd then
    return fail("无法读取 %s：%s", path, tostring(open_err))
  end

  local stat, stat_err = uv.fs_fstat(fd)
  if not stat then
    uv.fs_close(fd)
    return fail("无法读取 %s：%s", path, tostring(stat_err))
  end

  local content, read_err = uv.fs_read(fd, stat.size, 0)
  local closed, close_err = uv.fs_close(fd)
  if not content then
    return fail("无法读取 %s：%s", path, tostring(read_err))
  end
  if not closed then
    return fail("无法关闭 %s：%s", path, tostring(close_err))
  end
  return content
end

-- 独占创建并写入文件。失败时第三个返回值说明文件是否已由本次调用创建，
-- 调用者据此决定能否撤销它。
local function write_file(path, content)
  local fd, open_err = uv.fs_open(path, "wx", FILE_MODE)
  if not fd then
    local _, message = fail("无法写入 %s：%s", path, tostring(open_err))
    return nil, message, false
  end

  local written, write_err = uv.fs_write(fd, content, 0)
  local closed, close_err = uv.fs_close(fd)
  if not written or written ~= #content then
    local _, message = fail("无法写入 %s：%s", path, tostring(write_err))
    return nil, message, true
  end
  if not closed then
    local _, message = fail("无法关闭 %s：%s", path, tostring(close_err))
    return nil, message, true
  end
  return true
end

local function validate_name(name, is_alias)
  if type(name) ~= "string" or name == "" then
    return fail("名称必须是非空字符串")
  end
  if name == "." or name == ".." then
    return fail("名称不能是 %s", name)
  end
  if name:find("\0", 1, true) or name:find("/", 1, true) or name:find("\\", 1, true) then
    return fail("名称必须是单层目录名：%s", name)
  end
  if is_alias and name == MARKER_NAME then
    return fail("%s 是工作区保留名称", MARKER_NAME)
  end
  return true
end

local function validate_base(path, variable_name)
  if not is_absolute(path) then
    return fail("%s 必须是绝对路径：%s", variable_name, path)
  end

  local normalized = vim.fs.normalize(path)
  local stat, stat_err = uv.fs_stat(normalized)
  if not stat then
    return fail("%s 不可访问：%s", variable_name, tostring(stat_err))
  end
  if stat.type ~= "directory" then
    return fail("%s 必须指向目录：%s", variable_name, normalized)
  end
  if not uv.fs_access(normalized, "R") or not uv.fs_access(normalized, "X") then
    return fail("%s 当前不可访问：%s", variable_name, normalized)
  end
  return normalized
end

function M.set_default_base(path)
  if type(path) == "string" and path ~= "" then
    configured_default_base = vim.fs.normalize(path)
  else
    configured_default_base = nil
  end
end

local function default_base()
  return configured_default_base or vim.fs.joinpath(vim.fn.stdpath("state"), "cinder-workspace")
end

local function mkdir_p(path)
  local stat = uv.fs_stat(path)
  if stat then
    if stat.type ~= "directory" then
      return fail("默认工作区路径不是目录：%s", path)
    end
    return true
  end
  local parent = vim.fs.dirname(path)
  if parent ~= path and parent ~= "" then
    local ok, err = mkdir_p(parent)
    if not ok then
      return nil, err
    end
  end
  local made, mkdir_err = uv.fs_mkdir(path, DIRECTORY_MODE)
  if not made then
    local existing = uv.fs_stat(path)
    if not existing or existing.type ~= "directory" then
      return fail("无法创建默认工作区目录 %s：%s", path, tostring(mkdir_err))
    end
  end
  return true
end

-- base 的唯一解析点。`create` 为真时按需创建默认 base；只读调用者传 false，
-- 此时尚未创建的默认 base 原样返回，由调用者把“目录不存在”当作空清单处理。
-- CINDER_WORKSPACE 指定的 base 从不创建，无效即报错。
local function resolve_base(create)
  local env_base = vim.env.CINDER_WORKSPACE
  if type(env_base) == "string" and env_base ~= "" then
    return validate_base(env_base, "CINDER_WORKSPACE")
  end

  local target = default_base()
  if not is_absolute(target) then
    return fail("默认工作区目录必须是绝对路径：%s", target)
  end
  if create then
    local ok, err = mkdir_p(target)
    if not ok then
      return nil, err
    end
  elseif not uv.fs_stat(target) then
    return target
  end
  return validate_base(target, "默认工作区目录")
end

function M.base()
  return resolve_base(false)
end

local function marker_content()
  return vim.json.encode({ plugin = MARKER_PLUGIN, version = MARKER_VERSION }) .. "\n"
end

local function marker_is_valid(path)
  local stat, stat_err = lstat(path)
  if not stat then
    return fail("工作区 marker 不存在：%s", tostring(stat_err))
  end
  if stat.type ~= "file" then
    return fail("工作区 marker 必须是普通文件：%s", path)
  end

  local content, read_err = read_file(path)
  if not content then
    return nil, read_err
  end
  local ok, marker = pcall(vim.json.decode, content)
  if not ok or type(marker) ~= "table" then
    return fail("工作区 marker 格式无效：%s", path)
  end
  if marker.plugin ~= MARKER_PLUGIN or marker.version ~= MARKER_VERSION then
    return fail("工作区 marker 不属于 cinder-workspace：%s", path)
  end
  return true
end

local function validate_workspace(root)
  local normalized, normalize_err = normalize_path(root)
  if not normalized then
    return nil, normalize_err
  end

  local stat, stat_err = lstat(normalized)
  if not stat then
    return fail("工作区目录不存在：%s", tostring(stat_err))
  end
  if stat.type ~= "directory" then
    return fail("工作区 root 必须是实际目录：%s", normalized)
  end
  if not uv.fs_access(normalized, "R") or not uv.fs_access(normalized, "X") then
    return fail("工作区目录当前不可访问：%s", normalized)
  end

  local valid_name, name_err = validate_name(vim.fs.basename(normalized), false)
  if not valid_name then
    return nil, name_err
  end

  local marker_ok, marker_err = marker_is_valid(vim.fs.joinpath(normalized, MARKER_NAME))
  if not marker_ok then
    return nil, marker_err
  end
  return normalized
end

local function resolve_link_target(link_path, target)
  return normalize_path(target, vim.fs.dirname(link_path))
end

-- root 的直接子项（不含 marker）：{ name, path, type }，type 取自 lstat。
local function scan_entries(root)
  local scan, scan_err = uv.fs_scandir(root)
  if not scan then
    return fail("无法读取工作区目录 %s：%s", root, tostring(scan_err))
  end

  local entries = {}
  while true do
    local name = uv.fs_scandir_next(scan)
    if not name then
      break
    end
    if name ~= MARKER_NAME then
      local path = vim.fs.joinpath(root, name)
      local stat, stat_err = lstat(path)
      if not stat then
        return fail("无法读取工作区条目 %s：%s", path, tostring(stat_err))
      end
      entries[#entries + 1] = { name = name, path = path, type = stat.type }
    end
  end
  return entries
end

local function read_folders(root)
  local entries, entries_err = scan_entries(root)
  if not entries then
    return nil, entries_err
  end

  local folders = {}
  for _, entry in ipairs(entries) do
    if entry.type == "link" then
      local target, link_err = uv.fs_readlink(entry.path)
      if not target then
        return fail("无法读取链接 %s：%s", entry.path, tostring(link_err))
      end
      local resolved, resolve_err = resolve_link_target(entry.path, target)
      if not resolved then
        return nil, resolve_err
      end
      folders[#folders + 1] = { name = entry.name, path = resolved }
    end
  end

  table.sort(folders, function(left, right)
    return left.name < right.name
  end)
  return folders
end

local function resolve_target(path, alias)
  local normalized, normalize_err = normalize_path(path)
  if not normalized then
    return nil, normalize_err
  end
  alias = alias or vim.fs.basename(normalized)
  local valid_name, name_err = validate_name(alias, true)
  if not valid_name then
    return nil, name_err
  end

  local real_path, real_err = uv.fs_realpath(normalized)
  if not real_path then
    return fail("绑定目标不存在或不可访问：%s（%s）", normalized, tostring(real_err))
  end
  local stat, stat_err = uv.fs_stat(real_path)
  if not stat then
    return fail("无法检查绑定目标 %s：%s", real_path, tostring(stat_err))
  end
  if stat.type == "directory" then
    if not uv.fs_access(real_path, "R") or not uv.fs_access(real_path, "X") then
      return fail("绑定目录当前不可访问：%s", real_path)
    end
  elseif stat.type == "file" then
    if not uv.fs_access(real_path, "R") then
      return fail("绑定文件当前不可访问：%s", real_path)
    end
  else
    return fail("绑定目标必须是目录或文件：%s", normalized)
  end
  return { name = alias, path = real_path, type = stat.type }
end

function M.read(root)
  local normalized, workspace_err = validate_workspace(root)
  if not normalized then
    return nil, workspace_err
  end
  local folders, folders_err = read_folders(normalized)
  if not folders then
    return nil, folders_err
  end
  return {
    name = vim.fs.basename(normalized),
    root = normalized,
    folders = folders,
  }
end

-- base 目录就是清单：其下每个带有效 marker 的真实目录是一个工作区，
-- 其余条目（普通文件、陌生目录、读取失败的目录）被忽略。
function M.list()
  local base, base_err = resolve_base(false)
  if not base then
    return nil, base_err
  end
  local scan, scan_err = uv.fs_scandir(base)
  if not scan then
    if is_missing(scan_err) then
      return {}
    end
    return fail("无法读取工作区 base %s：%s", base, tostring(scan_err))
  end

  local workspaces = {}
  while true do
    local name = uv.fs_scandir_next(scan)
    if not name then
      break
    end
    local workspace = M.read(vim.fs.joinpath(base, name))
    if workspace then
      workspaces[#workspaces + 1] = workspace
    end
  end
  table.sort(workspaces, function(left, right)
    return left.name < right.name
  end)
  return workspaces
end

function M.locate(name)
  local valid_name, name_err = validate_name(name, false)
  if not valid_name then
    return nil, name_err
  end
  local base, base_err = resolve_base(false)
  if not base then
    return nil, base_err
  end
  local root = vim.fs.joinpath(base, name)
  if not lstat(root) then
    return fail("工作区不存在：%s（%s）", name, root)
  end
  return root
end

function M.find(name)
  local root, root_err = M.locate(name)
  if not root then
    return nil, root_err
  end
  return M.read(root)
end

function M.create(name)
  local valid_name, name_err = validate_name(name, false)
  if not valid_name then
    return nil, name_err
  end

  local base, base_err = resolve_base(true)
  if not base then
    return nil, base_err
  end
  local root = vim.fs.joinpath(base, name)
  local existing, existing_err = lstat(root)
  if existing then
    -- 已存在的对象一律不动：new 不覆盖，重建请先 delete 或换一个名称。
    if existing.type == "directory" then
      if marker_is_valid(vim.fs.joinpath(root, MARKER_NAME)) then
        return fail("工作区已存在：%s（用 open 打开，或换一个名称）", root)
      end
      return fail("base 目录中存在同名非工作区文件夹，拒绝创建：%s", root)
    end
    return fail("base 目录中存在同名文件，无法创建工作区：%s", root)
  end
  if not is_missing(existing_err) then
    return fail("无法检查工作区 root %s：%s", root, tostring(existing_err))
  end

  local made_root, mkdir_err = uv.fs_mkdir(root, DIRECTORY_MODE)
  if not made_root then
    return fail("无法创建工作区 root %s：%s", root, tostring(mkdir_err))
  end

  local marker_path = vim.fs.joinpath(root, MARKER_NAME)
  local marker_ok, marker_err, marker_created = write_file(marker_path, marker_content())
  if not marker_ok then
    -- 只撤销本次创建的对象；rmdir 在 root 非空时自然失败，不会删除陌生内容。
    if marker_created then
      uv.fs_unlink(marker_path)
    end
    local removed, remove_err = uv.fs_rmdir(root)
    if not removed then
      return fail("%s；回滚未完成：%s（%s）", marker_err, root, tostring(remove_err))
    end
    return nil, marker_err
  end
  return root
end

function M.attach(root, path, alias)
  local workspace, workspace_err = M.read(root)
  if not workspace then
    return nil, workspace_err
  end
  path = path or vim.fn.getcwd()
  local folder, folder_err = resolve_target(path, alias)
  if not folder then
    return nil, folder_err
  end

  for _, existing in ipairs(workspace.folders) do
    if existing.name == folder.name then
      local existing_real = uv.fs_realpath(existing.path)
      if existing_real == folder.path then
        return existing
      end
      return fail("folder 名称已被其他目标使用：%s", folder.name)
    end
  end
  for _, existing in ipairs(workspace.folders) do
    local existing_real = uv.fs_realpath(existing.path)
    if existing_real == folder.path then
      return existing
    end
  end

  local link_path = vim.fs.joinpath(workspace.root, folder.name)
  local existing, existing_err = lstat(link_path)
  if existing then
    return fail("目标位置已被占用，拒绝覆盖：%s", link_path)
  end
  if not is_missing(existing_err) then
    return fail("无法检查链接位置 %s：%s", link_path, tostring(existing_err))
  end

  local linked, link_err = uv.fs_symlink(folder.path, link_path)
  if not linked then
    return fail("无法创建链接 %s：%s", link_path, tostring(link_err))
  end
  return folder
end

function M.detach(root, name)
  local valid_name, name_err = validate_name(name, true)
  if not valid_name then
    return nil, name_err
  end
  local workspace_root, workspace_err = validate_workspace(root)
  if not workspace_root then
    return nil, workspace_err
  end

  local link_path = vim.fs.joinpath(workspace_root, name)
  local stat, stat_err = lstat(link_path)
  if not stat then
    if is_missing(stat_err) then
      return true
    end
    return fail("无法检查链接 %s：%s", link_path, tostring(stat_err))
  end
  if stat.type ~= "link" then
    return fail("只能删除工作区链接，拒绝删除 %s", link_path)
  end
  local removed, remove_err = uv.fs_unlink(link_path)
  if not removed then
    return fail("无法删除链接 %s：%s", link_path, tostring(remove_err))
  end
  return true
end

-- 删除工作区：unlink 全部链接和 marker，再 rmdir 根目录。从不递归、从不跟随链接。
-- 根目录里只要有一个非链接条目就在动手之前整体拒绝；先删链接后删 marker，
-- 因此中途失败时目录仍是有效工作区，可以重试。
function M.delete(name)
  local located, locate_err = M.locate(name)
  if not located then
    return nil, locate_err
  end
  local root, workspace_err = validate_workspace(located)
  if not root then
    return nil, workspace_err
  end

  local entries, entries_err = scan_entries(root)
  if not entries then
    return nil, entries_err
  end
  local foreign = {}
  for _, entry in ipairs(entries) do
    if entry.type ~= "link" then
      foreign[#foreign + 1] = entry.name
    end
  end
  if #foreign > 0 then
    table.sort(foreign)
    return fail("工作区内有非链接内容，拒绝删除 %s：%s", root, table.concat(foreign, ", "))
  end

  for _, entry in ipairs(entries) do
    local removed, remove_err = uv.fs_unlink(entry.path)
    if not removed then
      return fail("无法删除链接 %s：%s", entry.path, tostring(remove_err))
    end
  end
  local marker_path = vim.fs.joinpath(root, MARKER_NAME)
  local marker_removed, marker_err = uv.fs_unlink(marker_path)
  if not marker_removed then
    return fail("无法删除工作区 marker %s：%s", marker_path, tostring(marker_err))
  end
  local root_removed, root_err = uv.fs_rmdir(root)
  if not root_removed then
    return fail("无法删除工作区目录 %s：%s", root, tostring(root_err))
  end
  return root
end

return M
