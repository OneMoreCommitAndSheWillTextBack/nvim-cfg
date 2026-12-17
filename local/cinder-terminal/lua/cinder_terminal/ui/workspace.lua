---One terminal pane, either inside the floating manager or in a native split.
local layout = require("cinder_terminal.layout")
local ui = require("cinder_ui")
local util = require("cinder_terminal.ui.util")

local api = vim.api

local scratch = util.scratch
local valid_buf = util.valid_buf
local valid_win = util.valid_win

---@class CinderTerminal.UI
---@field opts table
---@field state table
---@field providers CinderTerminal.Provider[]
---@field provider_by_name table<string, CinderTerminal.Provider>
local M = {}

---@param opts table
---@return table
function M.initial_state(opts)
  return {
    opts = opts,
    providers = {},
    provider_by_name = {},
    state = {
      opened = false,
      layout = "float",
      focus = "terminal",
      card_focus = "items",
      containers = {},
      items = {},
      selected_container_id = nil,
      selected_item_id = nil,
      memory = {},
      scroll = { containers = 0, items = 0 },
      app = nil,
      win = {},
      buf = {},
      metrics = nil,
      refreshing = false,
      refresh_queued = false,
      -- Rebuilt on every open by `keys.map_sidebar`: {[panel] = {[lhs] = binding}}.
      sidebar_bindings = nil,
      attach_generation = 0,
      attach_timer = nil,
      attached_item_id = nil,
      displayed_item_id = nil,
      attach_force = false,
      terminal_insert = true,
      saved_view = nil,
      escape_at = nil,
      shutting_down = false,
      pending_item = nil,
      pending_container = nil,
      pending_provider = nil,
      message = nil,
      message_level = nil,
      timer = nil,
      augroup = nil,
      terminal_title = "",
      mapped_buffers = {},
      scrollback_buf = nil,
      live_buf = nil,
      swapping_scrollback = false,
    },
  }
end

---@param providers CinderTerminal.Provider[]
function M:set_providers(providers)
  self.providers = providers
  self.provider_by_name = {}
  for _, provider in ipairs(providers) do
    self.provider_by_name[provider.name] = provider
  end
end

---@param node? CinderTerminal.Node
---@return CinderTerminal.Provider?
function M:provider(node)
  if not node then
    return nil
  end
  return self.provider_by_name[node.provider]
end

---@return CinderTerminal.HighlightGroups
function M:highlights()
  return self.opts.groups or require("cinder_terminal.highlights").groups
end

function M:is_open()
  local state = self.state
  return state.opened and valid_win(state.win.terminal) and (state.layout == "right" or valid_win(state.win.app))
end

function M:dimensions()
  return layout.compute({
    columns = vim.o.columns,
    lines = vim.o.lines,
    cmdheight = vim.o.cmdheight,
    width = self.opts.width,
    height = self.opts.height,
    left_ratio = self.opts.left_ratio,
    container_rows = #self.state.containers,
  })
end

---Exact inner cell dimensions of the right-hand terminal pane. Spawning a
---terminal job inside an undisplayed scratch buffer otherwise makes Neovim
---initialize the PTY to `vim.o.columns x 5`, crushing full-screen TUIs before
---the buffer is attached to `state.win.terminal`.
---@return { width: number, height: number }
function M:pane_size()
  local state = self.state
  local win = state.win.terminal
  if valid_win(win) then
    local w, h = api.nvim_win_get_width(win), api.nvim_win_get_height(win)
    if w > 1 and h > 1 then
      return { width = w, height = h }
    end
  end
  local placement = state.app and state.app:placement("terminal") or nil
  local inner = placement and placement.inner or nil
  if inner and inner.width >= 1 and inner.height >= 1 then
    return { width = inner.width, height = inner.height }
  end
  local d = state.metrics or self:dimensions()
  return {
    width = math.max(1, (d.terminal_width or 60) - util.CARD_BORDER),
    height = math.max(1, (d.body_height or 20) - util.CARD_BORDER),
  }
end

---@param win number
local function base_window_options(win)
  if not valid_win(win) then
    return
  end
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].wrap = false
  vim.wo[win].list = false
  vim.wo[win].spell = false
end

---Window chrome of the two real windows. Card borders, titles, the selection
---bar and the hint row are all drawn by cinder-ui into the app buffer, so no
---window carries a winbar or a cursorline any more.
function M:apply_window_options()
  local state = self.state
  local hl = self:highlights()
  local app = state.win.app
  if valid_win(app) then
    base_window_options(app)
    -- cinder-ui paints its floats with `Normal`/`Cursor`/`EndOfBuffer` and its
    -- own border and title groups. The cell groups are the one thing the
    -- workspace still overrides: the background has to follow `sidebar`, the
    -- group the terminal documents for the left column, instead of being left
    -- at the library's `NormalFloat`.
    -- The border and title need no entry any more: cinder-ui draws them with
    -- `CinderUiBorder`/`CinderUiTitle`, which `apply_card_theme` derives from
    -- the `border`/`title` groups.
    vim.wo[app].winhighlight = table.concat({
      "Normal:" .. hl.sidebar,
      "Cursor:" .. hl.sidebar,
      "NormalNC:" .. hl.sidebar,
      "EndOfBuffer:" .. hl.sidebar,
    }, ",")
  end
  local term = state.win.terminal
  if valid_win(term) then
    base_window_options(term)
    vim.wo[term].winfixbuf = true
    -- Both pane modes look identical, so the card title carries the marker.
    vim.wo[term].winhighlight = table.concat({
      "Normal:" .. hl.normal,
      "NormalNC:" .. hl.normal,
      "EndOfBuffer:" .. hl.normal,
    }, ",")
  end
end

local function open_float(self)
  local state = self.state
  local d = self:dimensions()
  state.metrics = d

  state.app = ui.App.new({
    width = d.frame.width,
    height = d.frame.height,
    row = d.frame.row,
    col = d.frame.col,
    border = self.opts.border,
    zindex = 40,
    focus = state.focus,
    enter = false,
  })
  state.app:open(self:build_tree())
  state.win.app = state.app.win
  state.buf.app = state.app.buf

  state.win.terminal = api.nvim_open_win(state.buf.hint, false, {
    relative = "win",
    win = state.win.app,
    row = 0,
    col = 0,
    width = 1,
    height = 1,
    style = "minimal",
    border = "none",
    zindex = 45,
  })
  self:sync_terminal_window()
end

function M:create_windows()
  local state = self.state
  state.buf.hint = scratch("cinder_terminal_terminal", "hide")
  if state.layout == "right" then
    state.win.terminal = api.nvim_open_win(state.buf.hint, false, {
      split = "right",
      win = -1,
      width = math.max(1, math.floor(vim.o.columns * (self.opts.sidebar_width or 0.4))),
      style = "minimal",
    })
    vim.wo[state.win.terminal].winfixwidth = true
  else
    open_float(self)
  end
  self:apply_window_options()
  self:map_buffers()
end

function M:reflow()
  if not self:is_open() or not self.state.app then
    return
  end
  local state = self.state
  local d = self:dimensions()
  state.metrics = d
  state.app:set_geometry({
    width = d.frame.width,
    height = d.frame.height,
    row = d.frame.row,
    col = d.frame.col,
  })
  self:render()
end

function M:setup_autocmds()
  local state = self.state
  if state.augroup then
    return
  end
  state.augroup = api.nvim_create_augroup("CinderTerminalUI", { clear = true })

  api.nvim_create_autocmd("WinEnter", {
    group = state.augroup,
    callback = function()
      self:sync_focus_from_window()
    end,
  })

  api.nvim_create_autocmd("ModeChanged", {
    group = state.augroup,
    callback = function()
      if not self:is_open() or state.swapping_scrollback then
        return
      end
      -- Track the pane's own mode, not the focus: the title has to keep
      -- saying `normal` after the cursor moves back to a list.
      local win = state.win.terminal
      if api.nvim_get_current_win() ~= win or vim.bo.buftype ~= "terminal" then
        return
      end
      local mode = api.nvim_get_mode().mode
      local was_insert = state.terminal_insert
      state.terminal_insert = mode == "t"
      if was_insert and mode ~= "t" and state.focus == "terminal" then
        self:enter_scrollback()
      elseif mode == "t" and api.nvim_win_get_buf(win) == state.scrollback_buf then
        self:exit_scrollback({ insert = true })
      end
      -- The terminal card title carries the mode and the hint row swaps
      -- between insert and normal keys, so both have to follow the mode.
      self:render()
    end,
  })

  api.nvim_create_autocmd("VimResized", {
    group = state.augroup,
    callback = function()
      if not self:is_open() then
        return
      end
      self:reflow()
    end,
  })

  api.nvim_create_autocmd("ColorScheme", {
    group = state.augroup,
    callback = function()
      if self:is_open() then
        self:render()
      end
    end,
  })

  -- Closing the workspace float or the terminal pane (`:q`, `:bd` on the
  -- terminal buffer, a window manager quirk) would otherwise leave the
  -- workspace half alive: `is_open()` turns false while the other window stays
  -- on screen. Hiding the workspace keeps every session alive and the next
  -- open rebuilds it.
  api.nvim_create_autocmd("VimLeavePre", {
    group = state.augroup,
    callback = function()
      state.shutting_down = true
    end,
  })

  api.nvim_create_autocmd("WinClosed", {
    group = state.augroup,
    callback = function(args)
      local win = tonumber(args.match)
      if not win or not state.opened or state.shutting_down then
        return
      end
      if win ~= state.win.app and win ~= state.win.terminal then
        return
      end
      -- :q removes the window before the scheduled cleanup can inspect it.
      if win == state.win.terminal then
        self:save_terminal_view()
      end
      vim.schedule(function()
        if state.opened and not self:is_open() then
          self:close()
        end
      end)
    end,
  })
end

function M:start_timer()
  local interval = self.opts.refresh_interval
  if self.state.timer or not interval or interval <= 0 then
    return
  end
  local uv = vim.uv or vim.loop
  self.state.timer = uv.new_timer()
  self.state.timer:start(
    interval,
    interval,
    vim.schedule_wrap(function()
      if self:is_open() then
        self:refresh()
      end
    end)
  )
end

function M:stop_timer()
  local timer = self.state.timer
  if not timer then
    return
  end
  pcall(timer.stop, timer)
  pcall(timer.close, timer)
  self.state.timer = nil
end

---Let every provider make sure the first snapshot has something to show.
---Providers are asked on every open and stay idempotent themselves, so a
---terminal the user killed is not resurrected by reopening the workspace.
function M:prepare_providers()
  for _, provider in ipairs(self.providers or {}) do
    if type(provider.prepare) == "function" then
      provider:prepare()
    end
  end
end

---@param layout? "float"|"right"
---@param focus? "containers"|"items"|"terminal" Explicit terminal focus requests typing.
function M:open(layout, focus)
  local state = self.state
  layout = layout or state.layout
  if state.opened and (layout ~= state.layout or not self:is_open()) then
    self:close()
  end
  if not state.opened then
    state.layout = layout
    state.message = nil
    -- nil means the empty-list hint is already displayed. A new window
    -- needs its first attach even when there are no terminals.
    state.attached_item_id = false
    self:create_windows()
    state.opened = true
    self:setup_autocmds()
    self:start_timer()
    self:prepare_providers()
    self:refresh()
  end
  -- Focus and typing intent survive hiding. A split only contains the pane.
  local target = focus or state.focus
  if layout == "right" then
    target = "terminal"
  elseif not focus and target == "terminal" and not state.refreshing and not self:selected_item() then
    target = "items"
  end
  self:set_focus(target, { insert = focus == "terminal" or state.terminal_insert })
end

function M:close()
  local state = self.state
  if not state.opened then
    return
  end
  self:save_terminal_view()
  state.opened = false
  state.escape_at = nil
  -- A provider that raised midway through a poll, or a poll that outlived the
  -- workspace, must not leave the door bolted: every later refresh would only
  -- queue itself behind a chain that is never going to finish.
  state.refreshing = false
  state.refresh_queued = false
  self:stop_timer()
  state.attach_generation = state.attach_generation + 1
  if state.attach_timer then
    pcall(state.attach_timer.stop, state.attach_timer)
    pcall(state.attach_timer.close, state.attach_timer)
    state.attach_timer = nil
  end
  if api.nvim_get_current_win() == state.win.terminal then
    pcall(vim.cmd.stopinsert)
  end
  -- After :only the sidebar may be the last split. Leave an editor window
  -- behind instead of losing track of a terminal Neovim cannot close.
  if state.layout == "right" and valid_win(state.win.terminal) and vim.fn.winlayout()[2] == state.win.terminal then
    api.nvim_open_win(api.nvim_create_buf(true, false), false, { split = "left", win = -1 })
  end
  for _, win in pairs({ state.win.terminal, state.win.help }) do
    if valid_win(win) then
      pcall(api.nvim_win_close, win, true)
    end
  end
  if state.app then
    state.app:close()
    state.app = nil
  end
  for _, buf in pairs(state.buf) do
    if valid_buf(buf) then
      pcall(api.nvim_buf_delete, buf, { force = true })
    end
  end
  state.win, state.buf = {}, {}
  state.metrics = nil
end

---@param layout? "float"|"right"
function M:toggle(layout)
  if self:is_open() and (not layout or layout == self.state.layout) then
    self:close()
  else
    self:open(layout)
  end
end

function M:sync_focus_from_window()
  local state = self.state
  if not self:is_open() then
    return
  end
  local win = api.nvim_get_current_win()
  local target
  if win == state.win.app then
    target = state.card_focus
  elseif win == state.win.terminal then
    target = "terminal"
  else
    return
  end
  if target == state.focus then
    return
  end
  state.focus = target
  if target == "terminal" then
    state.terminal_insert = api.nvim_get_mode().mode == "t"
  else
    state.card_focus = target
  end
  self:render()
end

---@param kind "containers"|"items"|"terminal"
---@param opts? { insert?: boolean }
function M:set_focus(kind, opts)
  opts = opts or {}
  local state = self.state
  if not self:is_open() then
    return
  end
  if kind ~= "terminal" and state.layout == "right" then
    self:open("float", kind)
    return
  end
  local win = kind == "terminal" and state.win.terminal or state.win.app
  if not valid_win(win) then
    return
  end
  state.focus = kind
  if kind ~= "terminal" then
    state.card_focus = kind
    pcall(vim.cmd.stopinsert)
  end
  self:render()
  api.nvim_set_current_win(win)

  if kind == "terminal" then
    state.terminal_insert = opts.insert ~= false
    if state.terminal_insert then
      self:exit_scrollback({ insert = false })
    end
    if state.terminal_insert and vim.bo[api.nvim_win_get_buf(win)].buftype == "terminal" then
      self:enter_terminal_insert()
    end
  end
end

return M
