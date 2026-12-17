---The terminal pane: the real window that covers the terminal card content,
---its two modes (the job gets the keys, or the plugin does) and the attach
---dance that binds a provider session to that window.
local util = require("cinder_terminal.ui.util")
local providers = require("cinder_terminal.providers")

local api = vim.api

local scratch = util.scratch
local valid_buf = util.valid_buf
local valid_win = util.valid_win

---How long a second `<Esc>` may take to count as `<Esc><Esc>` in the pane.
---Only the gesture uses it: the first `<Esc>` is already on its way to the job
---when the window starts, so a lone one never waits.
local ESCAPE_WINDOW_MS = 300
local ATTACH_DEBOUNCE = 60

---Strip ANSI CSI/OSC/DCS/APC/charset sequences to measure the visible width of a captured line.
---@param text string
---@return string
local function strip_ansi(text)
  return (
    text
      :gsub("\27%].-\7", "")
      :gsub("\27[%][_P^].-\27\\", "")
      :gsub("\27%[[0-9;:?]*[ -/]*[@-~]", "")
      :gsub("\27[()][0-9A-Za-z]", "")
  )
end

---0-based byte offset corresponding to a 0-based display column on `text`.
---@param text string
---@param target_col number
---@return number
local function byte_col_at_display_col(text, target_col)
  if not text or text == "" or target_col <= 0 then
    return 0
  end
  local chars = vim.fn.strchars(text)
  local width, byte_offset = 0, 0
  for idx = 0, chars - 1 do
    local ch = vim.fn.strcharpart(text, idx, 1)
    local ch_w = vim.fn.strdisplaywidth(ch)
    if width + ch_w > target_col then
      break
    end
    width = width + ch_w
    byte_offset = byte_offset + #ch
  end
  return byte_offset
end

---@class CinderTerminal.UI
local M = {}

---The terminal card is chrome: keep the real terminal window exactly on its
---content area, so the card border and title stay visible around the job.
function M:sync_terminal_window()
  local state = self.state
  local win = state.win.terminal
  if not valid_win(win) or not state.app then
    return
  end
  local placement = state.app:placement("terminal")
  local inner = placement and placement.inner
  if not inner or inner.width < 1 or inner.height < 1 then
    return
  end
  pcall(api.nvim_win_set_config, win, {
    relative = "win",
    win = state.win.app,
    row = inner.row - 1,
    col = inner.col - 1,
    width = inner.width,
    height = inner.height,
    style = "minimal",
    border = "none",
    zindex = 45,
  })
end

---Hand the keyboard to the job. Headless Neovim cannot reach Terminal-Job
---mode, so the tests spy on this instead of asserting the mode itself.
function M:enter_terminal_insert()
  pcall(vim.cmd.startinsert)
end

---Leave the job for normal mode, the way Neovim's own `<C-\><C-n>` does.
function M:enter_terminal_normal()
  local keys = api.nvim_replace_termcodes("<C-\\><C-n>", true, false, true)
  pcall(api.nvim_feedkeys, keys, "n", false)
end

---Send raw bytes to the job. The mapping that calls this is buffer-local, so
---the job is the one in the buffer the keys arrived in, not necessarily the
---one on screen in the pane. A send that fails means the job is gone; saying
---so beats dropping the user's keystrokes without a trace.
---@param text string
function M:send_to_job(text)
  local buf = api.nvim_get_current_buf()
  if vim.bo[buf].buftype ~= "terminal" then
    local win = self.state.win.terminal
    buf = valid_win(win) and api.nvim_win_get_buf(win) or nil
  end
  local channel = buf and vim.bo[buf].channel or nil
  if channel and channel > 0 then
    local ok, err = pcall(api.nvim_chan_send, channel, text)
    if not ok then
      self:notify_failure(err, "could not send the keys to the terminal")
    end
  end
end

---The `<Esc><Esc>` gesture, implemented through one `<Esc>`.
---
---Bound literally, `<Esc><Esc>` makes Neovim hold every lone `<Esc>` for
---'timeoutlen' before the job receives it, and `<Esc>` is the key a TUI waits
---for. The pane maps a single `<Esc>` instead: it forwards the byte right away
---and only a second press inside `escape_window` leaves the job.
---@see CinderTerminal.Interaction.Translation
function M:terminal_escape()
  local state = self.state
  local now = (vim.uv or vim.loop).now()
  local last = state.escape_at
  if last and now - last <= (self.opts.escape_window or ESCAPE_WINDOW_MS) then
    state.escape_at = nil
    self:enter_terminal_normal()
    return
  end
  state.escape_at = now
  self:send_to_job("\27")
end

---Only the currently displayed terminal owns a view. In particular the tmux
---client buffer is shared by many windows, so its buffer number alone is not
---an identity. Keep the one frozen history buffer while the pane is hidden.
function M:save_terminal_view()
  local state = self.state
  if not self:pane_normal_mode() then
    return
  end
  local win = state.win.terminal
  state.saved_view = {
    item = state.displayed_item_id,
    buf = api.nvim_win_get_buf(win),
    view = api.nvim_win_call(win, vim.fn.winsaveview),
  }
end

---Delete any temporary scrollback snapshot buffer and forget its pairing.
function M:clear_scrollback()
  local state = self.state
  local sbuf = state.scrollback_buf
  state.scrollback_buf = nil
  state.live_buf = nil
  if sbuf then
    state.mapped_buffers[sbuf] = nil
    if valid_buf(sbuf) then
      pcall(api.nvim_buf_delete, sbuf, { force = true })
    end
  end
end

---Replace the live embedded client buffer with a read-only virtual terminal
---buffer populated with the provider's full ANSI scrollback, aligned to the
---exact screen topline and cursor cell the user just left.
function M:enter_scrollback()
  local state = self.state
  local win = state.win.terminal
  if state.swapping_scrollback or not valid_win(win) then
    return
  end
  local live_buf = api.nvim_win_get_buf(win)
  if not valid_buf(live_buf) or vim.bo[live_buf].buftype ~= "terminal" or live_buf == state.scrollback_buf then
    return
  end
  local node = self:selected_item()
  local provider = self:provider(node)
  if not provider or type(provider.capture_scrollback) ~= "function" then
    return
  end
  local captured = provider:capture_scrollback(node)
  if not captured then
    return
  end

  state.swapping_scrollback = true
  local ok = pcall(function()
    self:clear_scrollback()
    local sbuf = api.nvim_create_buf(false, true)
    vim.bo[sbuf].bufhidden = "hide"
    vim.bo[sbuf].buflisted = false
    vim.bo[sbuf].swapfile = false
    vim.bo[sbuf].scrollback = 50000
    vim.bo[sbuf].filetype = "cinder_tmux_scrollback"

    -- Attach `sbuf` to `win` before `nvim_open_term` so vterm inherits the
    -- exact inner width and height of the terminal card without extra wrapping.
    vim.wo[win].winfixbuf = false
    api.nvim_win_set_buf(win, sbuf)
    vim.wo[win].winfixbuf = true

    local initializing = true
    local ack = false
    local chan = api.nvim_open_term(sbuf, {
      on_input = function(_, _, _, data)
        if initializing then
          if type(data) == "string" and data:find("\27%[0n") then
            ack = true
          end
          return
        end
        if data and data ~= "" and valid_buf(live_buf) then
          local live_chan = vim.bo[live_buf].channel
          if live_chan and live_chan > 0 then
            pcall(api.nvim_chan_send, live_chan, data)
          end
        end
        vim.schedule(function()
          if self:is_open() and self.state.scrollback_buf == sbuf then
            self:exit_scrollback({ insert = true })
          end
        end)
      end,
    })

    local lines = vim.list_slice(captured.lines or {})
    if #lines == 0 then
      lines = { "" }
    end
    local pane_h = math.max(1, captured.pane_height or api.nvim_win_get_height(win))
    local screen_top = math.max(1, #lines - pane_h + 1)
    local cursor_idx = math.max(1, math.min(#lines, screen_top + (captured.cursor_y or 0)))
    local cursor_x = captured.cursor_x or 0
    if cursor_x > 0 then
      local vis_w = vim.fn.strdisplaywidth(strip_ansi(lines[cursor_idx] or ""))
      if cursor_x > vis_w then
        lines[cursor_idx] = (lines[cursor_idx] or "") .. string.rep(" ", cursor_x - vis_w)
      end
    end

    -- Append SGR reset + DSR (`\27[5n`) sentinel: libvterm replies `\27[0n` to
    -- `on_input` once the entire payload is parsed, and `terminal.c`'s 10ms
    -- refresh timer increments `changedtick` as soon as cells flush into `sbuf`
    -- (even when `#lines <= win_h`).
    local tick0 = api.nvim_buf_get_changedtick(sbuf)
    local expected = #lines
    local target_lines = math.min(expected, vim.bo[sbuf].scrollback)
    local has_nonblank = false
    for _, l in ipairs(lines) do
      if l ~= "" then
        has_nonblank = true
        break
      end
    end
    api.nvim_chan_send(chan, table.concat(lines, "\r\n") .. "\27[0m\27[5n")
    vim.wait(has_nonblank and 400 or 30, function()
      if not ack then
        return false
      end
      return api.nvim_buf_get_changedtick(sbuf) > tick0 and api.nvim_buf_line_count(sbuf) >= target_lines
    end, 2)
    initializing = false

    state.scrollback_buf = sbuf
    state.live_buf = live_buf
    state.mapped_buffers[sbuf] = true
    self:map_terminal_buffer(sbuf)

    local total = api.nvim_buf_line_count(sbuf)
    local win_h = api.nvim_win_get_height(win)
    local written = (total > win_h) and total or math.min(total, expected)
    local final_screen_top = math.max(1, written - pane_h + 1)
    local topline = math.max(1, written - win_h + 1)
    local lnum = math.max(1, math.min(written, final_screen_top + (captured.cursor_y or 0)))
    local rendered = api.nvim_buf_get_lines(sbuf, lnum - 1, lnum, false)[1] or ""
    local col = byte_col_at_display_col(rendered, cursor_x)
    api.nvim_win_call(win, function()
      vim.fn.winrestview({ topline = topline, lnum = lnum, col = col })
    end)
  end)
  state.swapping_scrollback = false
  if not ok and valid_buf(live_buf) and valid_win(win) then
    vim.wo[win].winfixbuf = false
    pcall(api.nvim_win_set_buf, win, live_buf)
    vim.wo[win].winfixbuf = true
    self:clear_scrollback()
  end
end

---Swap the live terminal buffer back into the pane when leaving scrollback.
---@param opts? { insert?: boolean }
function M:exit_scrollback(opts)
  opts = opts or {}
  local state = self.state
  local sbuf = state.scrollback_buf
  local live_buf = state.live_buf
  if state.swapping_scrollback or not sbuf then
    return
  end
  state.swapping_scrollback = true
  local win = state.win.terminal
  if valid_win(win) and valid_buf(live_buf) and api.nvim_win_get_buf(win) == sbuf then
    vim.wo[win].winfixbuf = false
    pcall(api.nvim_win_set_buf, win, live_buf)
    vim.wo[win].winfixbuf = true
    if opts.insert then
      state.terminal_insert = true
      self:enter_terminal_insert()
    end
  end
  self:clear_scrollback()
  state.swapping_scrollback = false
end

---@param buf number
---@param title string
function M:set_terminal_buffer(buf, title)
  local state = self.state
  local win = state.win.terminal
  if not valid_win(win) then
    return
  end
  local saved = state.saved_view
  state.saved_view = nil
  if state.terminal_insert or (saved and saved.item ~= state.attached_item_id) then
    saved = nil
  end
  if saved and saved.buf == state.scrollback_buf and state.live_buf == buf and valid_buf(saved.buf) then
    buf = saved.buf
  end
  state.terminal_title = title or ""
  local previous = api.nvim_win_get_buf(win)
  local had_terminal = valid_buf(previous) and vim.bo[previous].buftype == "terminal"
  vim.wo[win].winfixbuf = false
  if valid_buf(buf) and api.nvim_win_get_buf(win) ~= buf then
    pcall(api.nvim_win_set_buf, win, buf)
  end
  vim.wo[win].winfixbuf = true
  state.displayed_item_id = state.attached_item_id
  if buf ~= state.scrollback_buf then
    self:clear_scrollback()
  end
  if saved and saved.buf == buf then
    api.nvim_win_call(win, function()
      vim.fn.winrestview(saved.view)
    end)
  end
  -- `show()` is asynchronous, so the pane can receive its first real terminal
  -- after `set_focus` already decided to type into it. Without this the pane
  -- would settle in normal mode and the first keystrokes would be commands
  -- instead of shell input. A pane that already held a terminal keeps the
  -- mode the user left it in.
  if
    not had_terminal
    and state.focus == "terminal"
    and api.nvim_get_current_win() == win
    and state.terminal_insert
    and valid_buf(buf)
    and vim.bo[buf].buftype == "terminal"
  then
    self:enter_terminal_insert()
  end
  if valid_buf(buf) and not state.mapped_buffers[buf] then
    state.mapped_buffers[buf] = true
    self:map_terminal_buffer(buf)
  end
  self:render()
end

---True while the pane holds a job that Neovim currently drives in normal
---mode, focused or not. The title uses it so the marker does not vanish when
---the cursor moves to a list — that is still the mode the pane comes back in.
---@return boolean
function M:pane_normal_mode()
  local state = self.state
  local win = state.win.terminal
  if not valid_win(win) then
    return false
  end
  local buf = api.nvim_win_get_buf(win)
  return vim.bo[buf].buftype == "terminal" and not state.terminal_insert
end

---True while the focused pane takes keys for the plugin instead of the job,
---which is what the hint row has to follow.
---@return boolean
function M:terminal_normal_mode()
  local state = self.state
  if state.focus ~= "terminal" then
    return false
  end
  local win = state.win.terminal
  if not valid_win(win) then
    return false
  end
  local buf = api.nvim_win_get_buf(win)
  return vim.bo[buf].buftype == "terminal" and api.nvim_get_mode().mode ~= "t"
end

---Force the next render to re-show the selected terminal. Called after the
---embedded tmux client exits.
function M:invalidate_terminal()
  self:exit_scrollback()
  self.state.attached_item_id = nil
  self.state.attach_generation = self.state.attach_generation + 1
  self:schedule_attach()
end

function M:schedule_attach()
  local state = self.state
  if state.attach_timer then
    pcall(state.attach_timer.stop, state.attach_timer)
    pcall(state.attach_timer.close, state.attach_timer)
    state.attach_timer = nil
  end
  local uv = vim.uv or vim.loop
  local timer = uv.new_timer()
  state.attach_timer = timer
  timer:start(
    ATTACH_DEBOUNCE,
    0,
    vim.schedule_wrap(function()
      pcall(timer.stop, timer)
      pcall(timer.close, timer)
      if state.attach_timer == timer then
        state.attach_timer = nil
      end
      if self:is_open() then
        self:attach_selected()
      end
    end)
  )
end

function M:render_terminal()
  local node = self:selected_item()
  local id = node and node.id or nil
  if id == self.state.attached_item_id then
    return
  end
  self:schedule_attach()
end

---Show placeholder text in the terminal pane (no session, attach failure).
---@param lines string[]
function M:show_hint(lines)
  local state = self.state
  local buf = state.buf.hint
  if not valid_buf(buf) then
    buf = scratch("cinder_terminal_terminal", "hide")
    state.buf.hint = buf
    vim.bo[buf].modifiable = true
  end
  self:set_terminal_buffer(buf, "")
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

function M:attach_selected()
  local state = self.state
  local node = self:selected_item()
  local generation = state.attach_generation + 1
  state.attach_generation = generation
  local force = state.attach_force
  state.attach_force = false

  state.attached_item_id = node and node.id or nil
  if not node then
    local hint = state.layout == "right" and "  No terminal. Press Tab for the list." or "  select a terminal with l"
    self:show_hint({ "", hint })
    return
  end

  local provider = self:provider(node)
  if not provider then
    return
  end
  provider:show(node, function(ok, buf, error)
    if not self:is_open() or state.attach_generation ~= generation then
      return
    end
    if not ok or not buf then
      if providers.is_silent(error) then
        -- Nothing to report: the pane keeps whatever it already shows while
        -- the provider waits out its own backoff.
        return
      end
      local fallback = "could not attach the terminal"
      local reason = error or fallback
      self:notify_failure(error, fallback)
      self:show_hint({ "", "  " .. reason })
      return
    end
    local label = node.label
    local container = self:selected_container()
    if container and container.id ~= node.id then
      label = container.label .. " › " .. node.label
    end
    self:set_terminal_buffer(buf, label)
  end, { force = force })
end

return M
