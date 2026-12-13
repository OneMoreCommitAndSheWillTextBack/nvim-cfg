-- Workspace manager float, built on `cinder_ui`: the workspaces and the links of
-- the one under the cursor side by side, between a header line and a status
-- area. The float takes a fixed share of the editor.

local uv = vim.uv

local M = {}

local FOOTER = "  <CR> open · n new · a attach · x detach · D delete · c close · ? keys  "
local KEY_HELP = "1/2/<Tab> 面板 · j/k/gg/G 移动 · <CR> 打开 · n 新建 · a 挂载\n"
  .. "x 卸载链接 · D 删除工作区 · c 关闭当前 · r 重新扫描 · q 退出"

-- The float takes this share of the editor on both axes, but is never narrower
-- than the footer on its bottom border.
local SCALE = 0.8
local MIN_WIDTH = vim.fn.strdisplaywidth(FOOTER) + 2
local STATUS_ROWS = 2
local CHROME_ROWS = 1 + 2 + STATUS_ROWS -- header line, list borders, status area

local HL = {
  active = "CinderWorkspaceActive",
  warn = "CinderWorkspaceWarn",
  muted = "CinderWorkspaceMuted",
  key = "CinderWorkspaceKey",
  error = "CinderWorkspaceError",
}

local HL_LINKS = {
  active = "DiagnosticOk",
  warn = "DiagnosticWarn",
  muted = "Comment",
  key = "Special",
  error = "DiagnosticError",
}

local function ensure_highlights()
  for role, target in pairs(HL_LINKS) do
    vim.api.nvim_set_hl(0, HL[role], { link = target, default = true })
  end
end

local function pad_right(str, width)
  local w = vim.fn.strdisplaywidth(str)
  if w >= width then
    return str
  end
  return str .. string.rep(" ", width - w)
end

local function short(path)
  return vim.fn.fnamemodify(path, ":~")
end

local function column_width(items, min, max)
  local width = min
  for _, item in ipairs(items) do
    width = math.max(width, vim.fn.strdisplaywidth(item.name))
  end
  return math.min(width, max)
end

-- Interior of the float, in cells.
local function float_size()
  local columns, rows = vim.o.columns, vim.o.lines - vim.o.cmdheight
  local width = math.max(MIN_WIDTH, math.floor(columns * SCALE + 0.5))
  local height = math.floor(rows * SCALE + 0.5)
  -- Keep the border on the screen; `cinder_ui` reads a size <= 1 as a fraction.
  return math.max(2, math.min(width, columns - 2)), math.max(2, height)
end

-- Break `text` into at most `rows` lines of `width` display cells: always at a
-- newline, otherwise at the last space of an overlong line when it has one.
local function wrap(text, width, rows)
  local lines = {}
  for _, paragraph in ipairs(vim.split(text, "\n", { plain = true })) do
    local chars = vim.fn.split(paragraph, [[\zs]])
    local first = 1
    while first <= #chars do
      if #lines == rows then
        return lines
      end
      local last, used, space = first - 1, 0, nil
      while last < #chars do
        local cells = vim.fn.strdisplaywidth(chars[last + 1])
        if used + cells > width and last >= first then
          break
        end
        last = last + 1
        used = used + cells
        if chars[last] == " " and last > first then
          space = last
        end
      end
      if last < #chars and space then
        last = space
      end
      lines[#lines + 1] = vim.trim(table.concat(chars, "", first, last))
      first = last + 1
    end
  end
  return lines
end

local function index_of(items, name)
  if name == nil then
    return nil
  end
  for index, item in ipairs(items) do
    if item.name == name then
      return index
    end
  end
  return nil
end

-- 把 api.list() 的结果变成渲染用的缓存：链接目标是否还在只在这里检查一次，
-- 之后移动光标、重绘都不再访问磁盘。
local function snapshot_items(workspaces)
  local items = {}
  for _, workspace in ipairs(workspaces) do
    local links, broken = {}, 0
    for _, folder in ipairs(workspace.folders) do
      local stat = uv.fs_stat(folder.path)
      if not stat then
        broken = broken + 1
      end
      links[#links + 1] = { name = folder.name, path = folder.path, type = stat and stat.type or nil }
    end
    items[#items + 1] = { name = workspace.name, root = workspace.root, links = links, broken = broken }
  end
  return items
end

---Build the card tree and state controller. No window, keymaps or prompts here,
---so headless tests can drive every operation directly.
---@param api table `cinder_workspace` public module
---@return table controller
function M.create_controller(api)
  local ui = require("cinder_ui")
  ui.setup()
  ensure_highlights()

  local state = {
    focus = "workspaces",
    workspaces = { cursor = 1, top = 0 },
    links = { cursor = 1, top = 0 },
    items = {},
    base = nil,
    error = nil,
    current_root = nil,
    current_err = nil,
    status = nil, -- { text, hl }: outcome of the last operation
  }

  local ctrl = { state = state, app = nil, root = nil }

  function ctrl.refresh()
    if ctrl.app and ctrl.app.is_open then
      ctrl.app:invalidate()
    end
  end

  function ctrl.log(message, hl)
    state.status = { text = tostring(message), hl = hl }
    ctrl.refresh()
  end

  local function failed(err, hl)
    ctrl.log(err, hl or HL.error)
    return nil, err
  end

  function ctrl.selected_workspace()
    return state.items[state.workspaces.cursor]
  end

  function ctrl.selected_link()
    local workspace = ctrl.selected_workspace()
    return workspace and workspace.links[state.links.cursor] or nil
  end

  local function total(id)
    if id == "workspaces" then
      return #state.items
    end
    local workspace = ctrl.selected_workspace()
    return workspace and #workspace.links or 0
  end

  -- Interior size of the float: the real window once it is open (the editor
  -- may clamp it), the size it is going to ask for before that.
  local function window_size()
    local app = ctrl.app
    if app and app.is_open and app.win and vim.api.nvim_win_is_valid(app.win) then
      return vim.api.nvim_win_get_width(app.win), vim.api.nvim_win_get_height(app.win)
    end
    return float_size()
  end

  local function workspace_rows()
    local rows = {}
    local width = column_width(state.items, 8, 24)
    for _, workspace in ipairs(state.items) do
      local is_current = workspace.root == state.current_root
      local count = #workspace.links
      local segments = {
        { text = is_current and "● " or "  ", hl = is_current and HL.active or HL.muted },
        { text = pad_right(workspace.name, width) },
        { text = ("  %d %s"):format(count, count == 1 and "link" or "links"), hl = HL.muted },
      }
      if workspace.broken > 0 then
        segments[#segments + 1] = { text = (" · %d broken"):format(workspace.broken), hl = HL.warn }
      end
      rows[#rows + 1] = { segments = segments }
    end
    return rows
  end

  local function link_rows(workspace)
    local rows = {}
    local width = column_width(workspace.links, 6, 20)
    for _, link in ipairs(workspace.links) do
      local broken = link.type == nil
      local target = short(link.path)
      if link.type == "directory" and target:sub(-1) ~= "/" then
        target = target .. "/"
      end
      local segments = {
        { text = broken and "! " or "  ", hl = HL.warn },
        { text = pad_right(link.name, width), hl = broken and HL.warn or nil },
        { text = " → " .. target, hl = HL.muted },
      }
      if broken then
        segments[#segments + 1] = { text = "  目标不存在", hl = HL.warn }
      end
      rows[#rows + 1] = { segments = segments }
    end
    return rows
  end

  -- What stays true between operations; their outcomes go to the status area.
  local function header_line()
    local line = { { text = " Base ", hl = HL.muted } }
    if state.error then
      line[#line + 1] = { text = state.error, hl = HL.error }
    else
      line[#line + 1] = { text = short(state.base) }
    end
    line[#line + 1] = { text = "  ·  Current ", hl = HL.muted }
    if state.current_err then
      line[#line + 1] = { text = state.current_err, hl = HL.error }
    elseif state.current_root then
      line[#line + 1] = { text = vim.fs.basename(state.current_root), hl = HL.active }
    else
      line[#line + 1] = { text = "(none)", hl = HL.muted }
    end
    return line
  end

  local function status_lines()
    local status = state.status
    if not status then
      return {}
    end
    local width = window_size()
    local lines = {}
    for index, chunk in ipairs(wrap(status.text, width - 3, STATUS_ROWS)) do
      lines[index] = {
        { text = index == 1 and " › " or "   ", hl = status.hl or HL.key },
        { text = chunk, hl = status.hl },
      }
    end
    return lines
  end

  local function build_root()
    return ui.card({
      title = " Cinder Workspace Manager ",
      layout = "column",
      children = {
        ui.card({
          border = false,
          height = 1,
          body = ui.text({
            get = function()
              return { header_line() }
            end,
          }),
        }),
        ui.card({
          layout = "row",
          border = false,
          height = ui.flex(1, { min = 3 }),
          children = {
            ui.card({
              id = "workspaces",
              tag = "1",
              title = "Workspaces",
              width = ui.flex(2, { min = 34, max = 52 }),
              body = ui.list({
                get = function()
                  return {
                    items = workspace_rows(),
                    cursor = state.workspaces.cursor,
                    top = state.workspaces.top,
                    empty = "没有工作区 · 按 n 新建",
                  }
                end,
              }),
            }),
            ui.card({
              id = "links",
              tag = "2",
              title = "Links",
              width = ui.flex(3, { min = 24 }),
              body = ui.list({
                get = function()
                  local workspace = ctrl.selected_workspace()
                  return {
                    items = workspace and link_rows(workspace) or {},
                    cursor = state.links.cursor,
                    top = state.links.top,
                    empty = workspace and "没有链接 · 按 a 挂载" or "",
                  }
                end,
              }),
            }),
          },
        }),
        ui.card({
          border = false,
          height = STATUS_ROWS,
          body = ui.text({ get = status_lines }),
        }),
      },
    })
  end

  -- Clamp the cursor of one list and keep it inside the visible rows.
  local function settle(id)
    local list, count = state[id], total(id)
    list.cursor = math.max(1, math.min(list.cursor, math.max(count, 1)))
    local _, height = window_size()
    list.top = ui.ensure_visible(list.cursor, list.top, math.max(1, height - CHROME_ROWS), count)
  end

  ---Re-read the base and keep the cursors on the same workspace/link by name.
  ---@param select? { workspace?: string, link?: string } entries to move the cursors to
  function ctrl.reload(select)
    select = select or {}
    local previous_workspace = ctrl.selected_workspace()
    local previous_link = ctrl.selected_link()
    local want_workspace = select.workspace or (previous_workspace and previous_workspace.name)
    local want_link = select.link or (previous_link and previous_link.name)

    local base, base_err = api.base()
    local workspaces, list_err = api.list()
    local current, current_err = api.current()
    state.base = base
    state.error = base_err or list_err
    state.items = snapshot_items(workspaces or {})
    state.current_root = current and current.root or nil
    state.current_err = current_err

    state.workspaces.cursor = index_of(state.items, want_workspace) or state.workspaces.cursor
    settle("workspaces")
    local workspace = ctrl.selected_workspace()
    if workspace and workspace.name == want_workspace then
      state.links.cursor = index_of(workspace.links, want_link) or state.links.cursor
    else
      state.links.cursor, state.links.top = 1, 0
    end
    settle("links")
    ctrl.refresh()
  end

  ---@param delta integer rows to move by; ignored when `edge` is given
  ---@param edge? "top"|"bottom"
  function ctrl.move(delta, edge)
    local id = state.focus
    local list, count = state[id], total(id)
    if count == 0 then
      return
    end
    local before = list.cursor
    if edge == "top" then
      list.cursor = 1
    elseif edge == "bottom" then
      list.cursor = count
    else
      list.cursor = list.cursor + delta
    end
    settle(id)
    if id == "workspaces" and list.cursor ~= before then
      state.links.cursor, state.links.top = 1, 0
    end
    ctrl.refresh()
  end

  function ctrl.focus(id)
    if id ~= "workspaces" and id ~= "links" then
      return
    end
    state.focus = id
    if ctrl.app and ctrl.app.is_open then
      ctrl.app:focus(id)
    end
  end

  -- Every operation re-reads the base afterwards, failures included: a stale
  -- list is the usual reason an operation fails.

  function ctrl.open_selected()
    local workspace = ctrl.selected_workspace()
    if not workspace then
      return failed("没有可打开的工作区，按 n 新建", HL.warn)
    end
    local root, err = api.open(workspace.name)
    ctrl.reload()
    if not root then
      return failed(err)
    end
    ctrl.log("已打开工作区 " .. workspace.name, HL.active)
    return workspace.name
  end

  function ctrl.create(name)
    local root, err = api.new(name)
    if not root then
      ctrl.reload()
      return failed(err)
    end
    ctrl.reload({ workspace = vim.fs.basename(root) })
    ctrl.log(("已创建工作区 %s（已设为当前工作区）"):format(name), HL.active)
    return root
  end

  ---@param path? string nil attaches the cwd
  function ctrl.attach(path)
    local workspace = ctrl.selected_workspace()
    if not workspace then
      return failed("没有可挂载的工作区，按 n 新建", HL.warn)
    end
    local folder, err = api.attach(path, { workspace = workspace.name })
    if not folder then
      ctrl.reload()
      return failed(err)
    end
    ctrl.reload({ link = folder.name })
    ctrl.log(("已挂载 %s → %s"):format(folder.name, short(folder.path)), HL.active)
    return folder
  end

  function ctrl.detach_selected()
    if state.focus ~= "links" then
      return failed("卸载链接前先切到 Links 面板（按 2）", HL.warn)
    end
    local workspace, link = ctrl.selected_workspace(), ctrl.selected_link()
    if not workspace or not link then
      return failed("没有可卸载的链接", HL.warn)
    end
    local detached, err = api.detach(link.name, { workspace = workspace.name })
    ctrl.reload()
    if not detached then
      return failed(err)
    end
    ctrl.log(("已从 %s 卸载 %s"):format(workspace.name, link.name), HL.active)
    return true
  end

  function ctrl.delete_selected()
    local workspace = ctrl.selected_workspace()
    if not workspace then
      return failed("没有可删除的工作区", HL.warn)
    end
    local deleted, err = api.delete(workspace.name)
    ctrl.reload()
    if not deleted then
      return failed(err)
    end
    ctrl.log("已删除工作区 " .. workspace.name, HL.warn)
    return true
  end

  function ctrl.close_current()
    local had_current = state.current_root ~= nil or state.current_err ~= nil
    api.close()
    ctrl.reload()
    if had_current then
      ctrl.log("已关闭当前工作区", HL.active)
    else
      ctrl.log("当前没有打开的工作区", HL.muted)
    end
    return true
  end

  function ctrl.help()
    ctrl.log(KEY_HELP)
  end

  ctrl.root = build_root()
  -- Start on the current workspace when there is one.
  local current = api.current()
  ctrl.reload({ workspace = current and current.name or nil })
  return ctrl
end

local singleton

function M.is_open()
  return singleton ~= nil and singleton.app ~= nil and singleton.app.is_open == true
end

function M.close()
  if singleton and singleton.app then
    singleton.app:close()
  end
  return true
end

---Open (or refresh and focus) the workspace manager.
---@param api table `cinder_workspace` public module
---@return table? app
---@return string? err
function M.open(api)
  if M.is_open() then
    singleton.reload()
    pcall(vim.api.nvim_set_current_win, singleton.app.win)
    return singleton.app
  end

  local ok, ui = pcall(require, "cinder_ui")
  if not ok then
    return nil, "无法打开工作区管理器：找不到 cinder_ui（需要 cinder-ui 插件）"
  end

  local ctrl = M.create_controller(api)
  local width, height = float_size()
  local app = ui.App.new({ width = width, height = height, focus = ctrl.state.focus })
  ctrl.app = app
  singleton = ctrl

  app:open(ctrl.root)
  app:set_footer(FOOTER)

  -- The float asks for absolute cells, so a resized editor needs them computed
  -- again; the scroll offsets then follow the new height.
  vim.api.nvim_create_autocmd("VimResized", {
    group = vim.api.nvim_create_augroup("CinderWorkspaceManager", { clear = true }),
    callback = function()
      if not app.is_open then
        return true
      end
      local new_width, new_height = float_size()
      app:set_geometry({ width = new_width, height = new_height })
      ctrl.reload()
    end,
  })

  local function map(lhs, rhs)
    vim.keymap.set("n", lhs, rhs, { buffer = app.buf, nowait = true, silent = true })
  end

  local function toggle_focus()
    ctrl.focus(ctrl.state.focus == "workspaces" and "links" or "workspaces")
  end

  map("q", function()
    app:close()
  end)
  map("<Esc>", function()
    app:close()
  end)
  map("<Tab>", toggle_focus)
  map("<S-Tab>", toggle_focus)
  map("1", function()
    ctrl.focus("workspaces")
  end)
  map("2", function()
    ctrl.focus("links")
  end)
  map("j", function()
    ctrl.move(vim.v.count1)
  end)
  map("<Down>", function()
    ctrl.move(vim.v.count1)
  end)
  map("k", function()
    ctrl.move(-vim.v.count1)
  end)
  map("<Up>", function()
    ctrl.move(-vim.v.count1)
  end)
  map("gg", function()
    ctrl.move(0, "top")
  end)
  map("G", function()
    ctrl.move(0, "bottom")
  end)

  map("<CR>", function()
    local name = ctrl.open_selected()
    if name then
      app:close()
      vim.notify("已打开工作区：" .. name, vim.log.levels.INFO)
    end
  end)

  map("n", function()
    vim.ui.input({ prompt = "New workspace name: " }, function(value)
      if value == nil or not app.is_open then
        return
      end
      value = vim.trim(value)
      if value ~= "" then
        ctrl.create(value)
      end
    end)
  end)

  map("a", function()
    local workspace = ctrl.selected_workspace()
    if not workspace then
      ctrl.attach()
      return
    end
    vim.ui.input({
      prompt = ("Attach to %s: "):format(workspace.name),
      default = vim.fn.getcwd(),
      completion = "file",
    }, function(value)
      if value == nil or not app.is_open then
        return
      end
      value = vim.trim(value)
      ctrl.attach(value ~= "" and value or nil)
    end)
  end)

  map("x", ctrl.detach_selected)

  map("D", function()
    local workspace = ctrl.selected_workspace()
    if not workspace then
      ctrl.delete_selected()
      return
    end
    local prompt = ("删除工作区 %s？\n将移除 %d 个链接和工作区目录，链接目标不会被触碰。"):format(
      workspace.name,
      #workspace.links
    )
    if vim.fn.confirm(prompt, "&Delete\n&Cancel", 2) == 1 then
      ctrl.delete_selected()
    end
  end)

  map("c", ctrl.close_current)
  map("r", function()
    ctrl.reload()
    ctrl.log("已重新扫描 " .. (ctrl.state.base and short(ctrl.state.base) or "base"), HL.key)
  end)
  map("?", ctrl.help)

  return app
end

return M
