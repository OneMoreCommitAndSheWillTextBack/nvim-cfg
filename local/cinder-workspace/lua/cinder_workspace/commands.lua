local M = {}

local SUBCOMMANDS = {
  "list",
  "new",
  "open",
  "delete",
  "attach",
  "detach",
  "close",
  "current",
}

local function notify_error(err)
  if err and err ~= "" then
    vim.notify(err, vim.log.levels.ERROR)
  end
end

local function require_arg(args, index, usage)
  local value = args[index]
  if not value or value == "" then
    vim.notify("用法：" .. usage, vim.log.levels.ERROR)
    return nil
  end
  return value
end

local function print_snapshot(snapshot)
  local lines = {
    ("工作区: %s"):format(snapshot.name),
    ("根目录: %s"):format(snapshot.root),
  }
  if #snapshot.folders == 0 then
    lines[#lines + 1] = "目录: (空)"
  else
    lines[#lines + 1] = "目录:"
    for _, folder in ipairs(snapshot.folders) do
      lines[#lines + 1] = ("  %s -> %s"):format(folder.name, folder.path)
    end
  end
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO)
end

local function execute(api, command)
  local args = command.fargs
  local subcommand = args[1]
  if subcommand == "list" then
    local _, err = require("cinder_workspace.ui").open(api)
    notify_error(err)
  elseif subcommand == "new" then
    local name = require_arg(args, 2, ":CinderWorkspace new {name}")
    if not name then
      return
    end
    local _, err = api.new(name)
    notify_error(err)
  elseif subcommand == "open" then
    local name = require_arg(args, 2, ":CinderWorkspace open {name}")
    if not name then
      return
    end
    local _, err = api.open(name)
    notify_error(err)
  elseif subcommand == "delete" then
    local name = require_arg(args, 2, ":CinderWorkspace delete {name}")
    if not name then
      return
    end
    local deleted, err = api.delete(name)
    if deleted then
      vim.notify("已删除工作区：" .. name, vim.log.levels.INFO)
    else
      notify_error(err)
    end
  elseif subcommand == "attach" then
    local path = args[2] ~= "" and args[2] or nil
    local opts = args[3] and { name = args[3] } or nil
    local _, err = api.attach(path, opts)
    notify_error(err)
  elseif subcommand == "detach" then
    local name = require_arg(args, 2, ":CinderWorkspace detach {alias}")
    if not name then
      return
    end
    local _, err = api.detach(name)
    notify_error(err)
  elseif subcommand == "close" then
    api.close()
  elseif subcommand == "current" then
    local snapshot, err = api.current()
    if err then
      notify_error(err)
    elseif snapshot then
      print_snapshot(snapshot)
    else
      vim.notify("当前没有打开的工作区", vim.log.levels.INFO)
    end
  else
    vim.notify("用法：:CinderWorkspace " .. table.concat(SUBCOMMANDS, "|") .. " ...", vim.log.levels.ERROR)
  end
end

local function matching_names(items, arglead)
  local names = {}
  for _, item in ipairs(items or {}) do
    if vim.startswith(item.name, arglead) then
      names[#names + 1] = item.name
    end
  end
  return names
end

local function complete(api, arglead, cmdline, cursorpos)
  local head = cmdline:sub(1, cursorpos)
  local parts = vim.split(head, "%s+", { trimempty = true })
  -- 已敲完的词数（含命令名）；正在补全的是下一个词。
  local done = head:match("%s$") and #parts or #parts - 1
  if done <= 1 then
    return vim.tbl_filter(function(value)
      return vim.startswith(value, arglead)
    end, SUBCOMMANDS)
  end
  if done > 2 then
    return {}
  end

  local subcommand = parts[2]
  if subcommand == "open" or subcommand == "delete" then
    return matching_names(api.list(), arglead)
  elseif subcommand == "detach" then
    local snapshot = api.current()
    return matching_names(snapshot and snapshot.folders, arglead)
  elseif subcommand == "attach" then
    return vim.fn.getcompletion(arglead, "file")
  end
  return {}
end

function M.setup(api)
  pcall(vim.api.nvim_del_user_command, "CinderWorkspace")
  vim.api.nvim_create_user_command("CinderWorkspace", function(command)
    execute(api, command)
  end, {
    nargs = "+",
    complete = function(arglead, cmdline, cursorpos)
      return complete(api, arglead, cmdline, cursorpos)
    end,
    desc = "Manage cinder workspaces",
  })
end

return M
