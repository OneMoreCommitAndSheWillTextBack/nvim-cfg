local M = {}

local state = {
  picker = nil,
}

local function snacks()
  if _G.Snacks then
    return _G.Snacks
  end
  local ok, mod = pcall(require, "snacks")
  if ok then
    return mod
  end
  return nil
end

function M.format_item(entry, current_root)
  local mark = " "
  if entry.root ~= nil and entry.root == current_root then
    mark = "*"
  elseif not entry.exists or entry.root == nil then
    mark = "!"
  end

  local loc
  if entry.root == nil then
    loc = "(快照重建)"
  elseif not entry.exists then
    loc = entry.root .. "（缺失，回车将重建）"
  else
    loc = entry.root
  end

  return string.format("%s %-20s %s", mark, entry.name, loc)
end

function M.build_items(entries, current_root)
  local items = {
    { text = "+ New workspace", is_new = true },
  }
  for _, entry in ipairs(entries or {}) do
    items[#items + 1] = {
      text = M.format_item(entry, current_root),
      entry = entry,
    }
  end
  return items
end

function M.is_open()
  return state.picker ~= nil
end

function M.close()
  if state.picker then
    local p = state.picker
    state.picker = nil
    pcall(function()
      p:close()
    end)
  end
  return true
end

function M.open(opts)
  if type(opts) ~= "table" or type(opts.entries) ~= "table" then
    return nil, "workspace ui 需要有效的 entries 列表"
  end
  if type(opts.on_open) ~= "function" or type(opts.on_new) ~= "function" then
    return nil, "workspace ui 需要 on_open 与 on_new 回调"
  end

  if M.is_open() then
    M.close()
  end

  local items = M.build_items(opts.entries, opts.current_root)
  local s = snacks()
  if not (s and s.picker) then
    -- Fallback to native `vim.ui.select` when Snacks is unavailable.
    vim.ui.select(items, {
      prompt = "Workspaces: ",
      format_item = function(item)
        return item.text
      end,
    }, function(item)
      if not item then
        return
      end
      if item.is_new then
        vim.ui.input({ prompt = "Workspace name: " }, function(name)
          if not name or name == "" then
            return
          end
          local ok, err = opts.on_new(name)
          if ok then
            vim.notify(opts.new_hint or ("已创建并打开工作区：" .. name), vim.log.levels.INFO)
          elseif err then
            vim.notify(err, vim.log.levels.ERROR)
          end
        end)
      elseif item.entry then
        local ok, err = opts.on_open(item.entry)
        if not ok and err then
          vim.notify(err, vim.log.levels.ERROR)
        end
      end
    end)
    return true
  end

  local function new_workspace(picker)
    s.input({ prompt = "Workspace name: " }, function(name)
      if not name or name == "" then
        return
      end
      local ok, err = opts.on_new(name)
      if ok then
        picker:close()
        vim.notify(opts.new_hint or ("已创建并打开工作区：" .. name .. "（用 :CinderWorkspace attach 挂载目录）"), vim.log.levels.INFO)
      elseif err then
        vim.notify(err, vim.log.levels.ERROR)
      end
    end)
  end

  local function run_open(picker, entry)
    local ok, err = opts.on_open(entry)
    if ok then
      picker:close()
    elseif err then
      vim.notify(err, vim.log.levels.ERROR)
    end
  end

  local ok_p, picker = pcall(s.picker, {
    title = " Workspaces ",
    items = items,
    format = "text",
    focus = "list",
    show_empty = true,
    auto_close = false,
    on_close = function()
      state.picker = nil
    end,
    confirm = function(p, item)
      if not item then
        return
      end
      if item.is_new then
        new_workspace(p)
      elseif item.entry then
        run_open(p, item.entry)
      end
    end,
  })
  if not ok_p then
    return nil, "无法打开工作区面板：" .. tostring(picker)
  end

  state.picker = picker
  return picker
end

return M
