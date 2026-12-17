---@class CinderTerminal.Tmux.Session
---@field id string Stable `$n` id.
---@field name string
---@field attached number Number of attached clients.
---@field windows_count number

---@class CinderTerminal.Tmux.Window
---@field session_id string
---@field id string Stable `@n` id.
---@field index number
---@field name string
---@field active boolean
---@field panes_count number
---@field active_pane_id string
---@field active_pane_command string
---@field active_pane_path string

---@class CinderTerminal.Tmux.Client
---@field pid number
---@field tty string
---@field session string

---@class CinderTerminal.Tmux.CapturedPane
---@field alternate_on boolean
---@field cursor_x number 0-based display column in the visible pane.
---@field cursor_y number 0-based row in the visible pane.
---@field pane_width number
---@field pane_height number
---@field history_size number
---@field mouse_any? boolean
---@field keypad_cursor? boolean
---@field cursor_visible? boolean
---@field lines string[] ANSI-styled lines from the top of history to the bottom of the pane.

---@class CinderTerminal.Tmux
---Shell-free tmux adapter. All commands go through `vim.system`; parsing is
---kept in pure functions so it can be tested without a running server.
local M = {}
M.__index = M

local uv = vim.uv or vim.loop

local CAPTURE_META_PREFIX = "__CINDER_PANE__"
local CAPTURE_META_FORMAT = table.concat({
  CAPTURE_META_PREFIX,
  "#{alternate_on}",
  "#{cursor_x}",
  "#{cursor_y}",
  "#{pane_width}",
  "#{pane_height}",
  "#{history_size}",
  "#{mouse_any_flag}",
  "#{keypad_cursor_flag}",
  "#{cursor_flag}",
}, "\t")

local SESSION_FORMAT = table.concat({
  "#{session_id}",
  "#{session_name}",
  "#{session_attached}",
  "#{session_windows}",
}, "\t")

-- `list-windows` runs in a window context: pane_* fields describe the active
-- pane of that window and are only used for window-level metadata.
local WINDOW_FORMAT = table.concat({
  "#{session_id}",
  "#{window_id}",
  "#{window_index}",
  "#{window_name}",
  "#{window_active}",
  "#{window_panes}",
  "#{pane_id}",
  "#{pane_current_command}",
  "#{pane_current_path}",
}, "\t")

local CLIENT_FORMAT = table.concat({
  "#{client_pid}",
  "#{client_tty}",
  "#{client_session}",
}, "\t")

---@param text string
---@return string[]
local function lines_from(text)
  text = (text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  if text == "" then
    return {}
  end
  local lines = vim.split(text, "\n", { plain = true, trimempty = false })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  return lines
end

---@param line string
---@return string[]
local function fields_from(line)
  return vim.split(line, "\t", { plain = true, trimempty = false })
end

---@param value string?
---@return boolean
local function bool(value)
  return value == "1" or value == "on" or value == "true" or value == "yes"
end

---@param value string?
---@param fallback number
---@return number
local function number(value, fallback)
  local parsed = tonumber(value)
  return parsed == nil and fallback or parsed
end

---@param text string
---@return CinderTerminal.Tmux.Session[]
function M.parse_sessions(text)
  local sessions = {}
  for _, line in ipairs(lines_from(text)) do
    local fields = fields_from(line)
    if fields[1] and fields[1] ~= "" then
      sessions[#sessions + 1] = {
        id = fields[1],
        name = fields[2] or fields[1],
        attached = number(fields[3], 0),
        windows_count = number(fields[4], 0),
      }
    end
  end
  return sessions
end

---@param text string
---@return CinderTerminal.Tmux.Window[]
function M.parse_windows(text)
  local windows = {}
  for _, line in ipairs(lines_from(text)) do
    local fields = fields_from(line)
    if fields[1] and fields[2] then
      windows[#windows + 1] = {
        session_id = fields[1],
        id = fields[2],
        index = number(fields[3], 0),
        name = fields[4] or fields[2],
        active = bool(fields[5]),
        panes_count = number(fields[6], 0),
        active_pane_id = fields[7] or "",
        active_pane_command = fields[8] or "",
        active_pane_path = fields[9] or "",
      }
    end
  end
  return windows
end

---@param text string
---@return CinderTerminal.Tmux.Client[]
function M.parse_clients(text)
  local clients = {}
  for _, line in ipairs(lines_from(text)) do
    local fields = fields_from(line)
    local pid = tonumber(fields[1])
    if pid and fields[2] and fields[2] ~= "" then
      clients[#clients + 1] = {
        pid = pid,
        tty = fields[2],
        session = fields[3] or "",
      }
    end
  end
  return clients
end

---Parse the combined `display-message ; capture-pane` payload into cursor/screen
---metadata plus the full ANSI scrollback lines.
---@param text string?
---@return CinderTerminal.Tmux.CapturedPane?
function M.parse_captured_pane(text)
  if type(text) ~= "string" or text == "" then
    return nil
  end
  text = text:gsub("\r\n", "\n")
  local nl = text:find("\n", 1, true)
  local header = nl and text:sub(1, nl - 1) or text
  local fields = fields_from(header)
  if fields[1] ~= CAPTURE_META_PREFIX then
    return nil
  end
  local body = nl and text:sub(nl + 1) or ""
  local lines = {}
  if body ~= "" then
    lines = vim.split(body, "\n", { plain = true, trimempty = false })
    if lines[#lines] == "" then
      table.remove(lines)
    end
  end
  return {
    alternate_on = bool(fields[2]),
    cursor_x = number(fields[3], 0),
    cursor_y = number(fields[4], 0),
    pane_width = number(fields[5], 80),
    pane_height = number(fields[6], 24),
    history_size = number(fields[7], 0),
    mouse_any = fields[8] ~= nil and bool(fields[8]) or false,
    keypad_cursor = fields[9] ~= nil and bool(fields[9]) or false,
    cursor_visible = fields[10] == nil or fields[10] == "" or bool(fields[10]),
    lines = lines,
  }
end

---@param message string?
---@return boolean
function M.is_no_server_error(message)
  message = message or ""
  return message:match("no server running") ~= nil
    or message:match("failed to connect") ~= nil
    or message:match("error connecting") ~= nil
    or message:match("No such file or directory") ~= nil
end

---Socket of the server Neovim itself is attached to, if any. `TMUX` is
---`<socket>,<pid>,<session>`.
---@return string?
function M.socket_from_env()
  local value = vim.env.TMUX
  if not value or value == "" then
    return nil
  end
  return value:match("^([^,]+),") or nil
end

---Session id (`$n`) that hosts this Neovim, if any. The third field of `TMUX`
---is the session id without its `$` prefix.
---@return string?
function M.session_from_env()
  local value = vim.env.TMUX
  if not value or value == "" then
    return nil
  end
  local id = value:match(",([^,]+)$")
  if not id or id == "" then
    return nil
  end
  return "$" .. id
end

local cached_default_terminal

---Check whether `term` exists in local terminfo directories (both standard
---`t/tmux-256color` Linux layout and `74/tmux-256color` macOS hex layout) or
---via `infocmp`, so minimal remote servers without `ncurses-term` never receive
---an unknown `$TERM`.
---@param term string
---@param dirs? string[]
---@param allow_infocmp? boolean
---@return boolean
function M.has_terminfo(term, dirs, allow_infocmp)
  if type(term) ~= "string" or term == "" then
    return false
  end
  local first = term:sub(1, 1)
  local hex = string.format("%02x", first:byte())
  local search = dirs
  if not search then
    search = {}
    local function add(p)
      if type(p) == "string" and p ~= "" then
        search[#search + 1] = p
      end
    end
    add(vim.env.TERMINFO)
    if vim.env.HOME and vim.env.HOME ~= "" then
      add(vim.env.HOME .. "/.terminfo")
      add(vim.env.HOME .. "/.nix-profile/share/terminfo")
    end
    if type(vim.env.TERMINFO_DIRS) == "string" and vim.env.TERMINFO_DIRS ~= "" then
      for _, d in ipairs(vim.split(vim.env.TERMINFO_DIRS, ":", { plain = true, trimempty = true })) do
        add(d)
      end
    end
    for _, d in ipairs({
      "/etc/terminfo",
      "/lib/terminfo",
      "/usr/share/terminfo",
      "/usr/local/share/terminfo",
      "/opt/homebrew/share/terminfo",
      "/nix/var/nix/profiles/default/share/terminfo",
    }) do
      add(d)
    end
  end

  for _, base in ipairs(search) do
    if uv.fs_stat(base .. "/" .. first .. "/" .. term) or uv.fs_stat(base .. "/" .. hex .. "/" .. term) then
      return true
    end
  end

  if allow_infocmp ~= false and dirs == nil and vim.fn.executable("infocmp") == 1 then
    vim.fn.system({ "infocmp", term })
    return vim.v.shell_error == 0
  end
  return false
end

---Resolve the richest portable `default-terminal` supported on this machine:
---`tmux-256color` (256-color + italics) -> `screen-256color` -> `screen`.
---@param explicit? string
---@return string
function M.resolve_default_terminal(explicit)
  if type(explicit) == "string" and explicit ~= "" then
    return explicit
  end
  if cached_default_terminal then
    return cached_default_terminal
  end
  if M.has_terminfo("tmux-256color") then
    cached_default_terminal = "tmux-256color"
  elseif M.has_terminfo("screen-256color") then
    cached_default_terminal = "screen-256color"
  else
    cached_default_terminal = "screen"
  end
  return cached_default_terminal
end

---@param opts? table
---@return CinderTerminal.Tmux
function M.new(opts)
  opts = opts or {}
  local socket_name = opts.socket_name or nil
  local socket_path = opts.socket_path or (not socket_name and M.socket_from_env() or nil)
  -- Dedicated named sockets (such as `-L cinder`) default to `-f /dev/null` so
  -- user status-bar plugins and prefix hooks in `~/.tmux.conf` never leak into
  -- the embedded daemon; `config_file = false` opts back into `~/.tmux.conf`.
  local config_file = opts.config_file
  if config_file == nil and socket_name ~= nil then
    config_file = "/dev/null"
  elseif config_file == false then
    config_file = nil
  end
  -- An isolated socket (`-L cinder`) is owned by Neovim, so its windows must
  -- track the embedded client's size (`ignore_size = false`); sharing an outer
  -- server defaults to `ignore_size = true` so browsing does not shrink external
  -- terminal windows attached to the same session.
  local ignore_size = opts.ignore_size
  if ignore_size == nil then
    ignore_size = (socket_name == nil or socket_name == "")
  end
  return setmetatable({
    binary = opts.tmux_binary or "tmux",
    socket_name = socket_name,
    -- Adopting the socket of the surrounding tmux when no private socket is
    -- configured keeps every command and the embedded client on one server.
    socket_path = socket_path,
    config_file = config_file,
    status = opts.status,
    utf8 = opts.utf8 ~= false,
    ignore_size = ignore_size,
    default_terminal = opts.default_terminal,
    truecolor = opts.truecolor,
    history_limit = tonumber(opts.history_limit) or 50000,
  }, M)
end

---@return boolean
function M:truecolor_enabled()
  if self.truecolor ~= nil then
    return self.truecolor == true
  end
  local ct = (vim.env.COLORTERM or ""):lower()
  if ct == "truecolor" or ct == "24bit" then
    return true
  end
  return vim.o.termguicolors == true
end

---@return string[]
function M:server_flags()
  local flags = {}
  if self.utf8 then
    flags[#flags + 1] = "-u"
  end
  if self.socket_path and self.socket_path ~= "" then
    vim.list_extend(flags, { "-S", self.socket_path })
  elseif self.socket_name and self.socket_name ~= "" then
    vim.list_extend(flags, { "-L", self.socket_name })
  end
  if self.config_file and self.config_file ~= "" then
    vim.list_extend(flags, { "-f", self.config_file })
  end
  return flags
end

---@param session_id? string
---@return string[]
function M:quiet_server_args(session_id)
  if self.status ~= false and self.config_file ~= "/dev/null" then
    return {}
  end
  local args = {}
  local function append(cmd)
    if #args > 0 then
      args[#args + 1] = ";"
    end
    vim.list_extend(args, cmd)
  end

  if self.config_file == "/dev/null" then
    -- `-f /dev/null` otherwise leaves `default-terminal = screen` without RGB/Tc,
    -- downgrading modern TUIs (such as `omp`) to 16-color non-italic mode.
    -- `-q` keeps every option forward/backward compatible across tmux 2.x–3.5+.
    append({ "set-option", "-sq", "default-terminal", M.resolve_default_terminal(self.default_terminal) })
    append({ "set-option", "-sq", "terminal-overrides", ",*256col*:Tc,xterm*:Tc" })
    append({
      "set-option",
      "-sq",
      "terminal-features",
      "xterm*:clipboard:ccolour:cstyle:focus:title:RGB,*256col*:RGB",
    })
    append({ "set-option", "-sq", "focus-events", "on" })
  end

  if self:truecolor_enabled() then
    -- SSH daemons typically drop `COLORTERM`; mirror Neovim's `local` terminal
    -- behavior by publishing `COLORTERM=truecolor` into the tmux server env.
    append({ "set-environment", "-g", "COLORTERM", "truecolor" })
  end

  if not self.ignore_size then
    append({ "set-window-option", "-gq", "window-size", "latest" })
  end

  if self.status == false then
    append({ "set-option", "-g", "status", "off" })
    if session_id and session_id ~= "" then
      append({ "set-option", "-t", session_id, "status", "off" })
    end
    append({ "set-option", "-sq", "escape-time", "0" })
    append({ "set-option", "-gq", "history-limit", tostring(self.history_limit) })
  end

  return args
end

---@param args string[]
---@return string[]
function M:command(args)
  local command = { self.binary }
  vim.list_extend(command, self:server_flags())
  vim.list_extend(command, args)
  return command
end

---@param args string[]
---@param callback? fun(ok: boolean, stdout: string, stderr: string, code: number)
---@return any
function M:run(args, callback)
  local command = self:command(args)
  local done = callback or function() end
  if vim.system then
    return vim.system(command, { text = true }, function(result)
      vim.schedule(function()
        done(result.code == 0, result.stdout or "", result.stderr or "", result.code or 1)
      end)
    end)
  end

  local stdout, stderr, finished = {}, {}, false
  local function finish(code)
    if finished then
      return
    end
    finished = true
    vim.schedule(function()
      done(code == 0, table.concat(stdout, "\n"), table.concat(stderr, "\n"), code or 1)
    end)
  end

  local job = vim.fn.jobstart(command, {
    stdout_buffered = true,
    stderr_buffered = true,
    on_stdout = function(_, data)
      if data then
        vim.list_extend(stdout, data)
      end
    end,
    on_stderr = function(_, data)
      if data then
        vim.list_extend(stderr, data)
      end
    end,
    on_exit = function(_, code)
      finish(code)
    end,
  })
  if job <= 0 then
    finish(127)
  end
  return job
end

---@param callback fun(ok: boolean, sessions: CinderTerminal.Tmux.Session[], error?: string)
function M:list_sessions(callback)
  self:run({ "list-sessions", "-F", SESSION_FORMAT }, function(ok, stdout, stderr)
    if not ok then
      callback(false, {}, stderr ~= "" and stderr or stdout)
      return
    end
    callback(true, M.parse_sessions(stdout))
  end)
end

---@param callback fun(ok: boolean, windows: CinderTerminal.Tmux.Window[], error?: string)
function M:list_windows(callback, session_id)
  local args = { "list-windows" }
  if session_id then
    vim.list_extend(args, { "-t", session_id })
  else
    vim.list_extend(args, { "-a" })
  end
  vim.list_extend(args, { "-F", WINDOW_FORMAT })
  self:run(args, function(ok, stdout, stderr)
    if not ok then
      callback(false, {}, stderr ~= "" and stderr or stdout)
      return
    end
    callback(true, M.parse_windows(stdout))
  end)
end

---@param callback fun(ok: boolean, sessions: table[], error?: string)
function M:snapshot(callback)
  self:list_sessions(function(ok, sessions, error)
    if not ok then
      if M.is_no_server_error(error) then
        callback(true, {})
      else
        callback(false, {}, error)
      end
      return
    end
    if #sessions == 0 then
      callback(true, sessions)
      return
    end

    self:list_windows(function(windows_ok, windows, windows_error)
      if not windows_ok then
        if M.is_no_server_error(windows_error) then
          callback(true, sessions)
        else
          callback(false, {}, windows_error)
        end
        return
      end

      local by_session = {}
      for _, session in ipairs(sessions) do
        session.windows = {}
        by_session[session.id] = session
      end
      for _, window in ipairs(windows) do
        local session = by_session[window.session_id]
        if session then
          session.windows[#session.windows + 1] = window
        end
      end
      for _, session in ipairs(sessions) do
        table.sort(session.windows, function(a, b)
          return a.index < b.index
        end)
      end
      callback(true, sessions)
    end)
  end)
end

---@param callback fun(ok: boolean, clients: CinderTerminal.Tmux.Client[], error?: string)
function M:list_clients(callback)
  self:run({ "list-clients", "-F", CLIENT_FORMAT }, function(ok, stdout, stderr)
    if not ok then
      callback(false, {}, stderr ~= "" and stderr or stdout)
      return
    end
    callback(true, M.parse_clients(stdout))
  end)
end

---Find the tty of the client owned by `pid`.
---@param pid number
---@param callback fun(tty: string?)
function M:client_tty(pid, callback)
  if not pid or pid <= 0 then
    callback(nil)
    return
  end
  self:list_clients(function(ok, clients)
    if not ok then
      callback(nil)
      return
    end
    for _, client in ipairs(clients) do
      if client.pid == pid then
        callback(client.tty)
        return
      end
    end
    callback(nil)
  end)
end

---Move one client to a session/window without touching other clients.
---@param tty string
---@param session_id string
---@param window_id? string
---@param callback fun(ok: boolean, error: string)
function M:switch_client(tty, session_id, window_id, callback)
  local target = session_id
  if window_id and window_id ~= "" then
    target = session_id .. ":" .. window_id
  end
  self:run({ "switch-client", "-c", tty, "-t", target }, function(ok, stdout, stderr)
    callback(ok, stderr ~= "" and stderr or stdout)
  end)
end

---@param window_id string
---@param callback fun(ok: boolean, error: string)
function M:select_window(window_id, callback)
  self:run({ "select-window", "-t", window_id }, function(ok, stdout, stderr)
    callback(ok, stderr ~= "" and stderr or stdout)
  end)
end

---Command that attaches a fresh client to `session_id`. `TMUX` is cleared so
---the client is a real client of the target server instead of a nested session.
---When `status = false` or `-f /dev/null` is active, daemon options (`status off`,
---`default-terminal`, `Tc`/`RGB`, `COLORTERM`, `escape-time 0`, `history-limit`)
---are applied atomically before the first frame is drawn.
---@param session_id string
---@return string[]
function M:attach_command(session_id)
  local command = { "env", "-u", "TMUX" }
  if self:truecolor_enabled() then
    command[#command + 1] = "COLORTERM=truecolor"
  end
  command[#command + 1] = self.binary
  vim.list_extend(command, self:server_flags())
  local quiet = self:quiet_server_args(session_id)
  if #quiet > 0 then
    vim.list_extend(command, quiet)
    command[#command + 1] = ";"
  end
  local attach = { "attach-session" }
  if self.ignore_size then
    vim.list_extend(attach, { "-f", "ignore-size" })
  end
  vim.list_extend(attach, { "-t", session_id })
  vim.list_extend(command, attach)
  return command
end

---Capture pane metadata and full ANSI scrollback in a single `tmux` round-trip.
---@param target string Pane, window or session target (`%n`, `@n`, `$n`).
---@param timeout_ms? number
---@return CinderTerminal.Tmux.CapturedPane?
function M:capture_pane(target, timeout_ms)
  if not target or target == "" then
    return nil
  end
  local command = self:command({
    "display-message",
    "-p",
    "-t",
    target,
    CAPTURE_META_FORMAT,
    ";",
    "capture-pane",
    "-p",
    "-e",
    "-S",
    "-",
    "-E",
    "-",
    "-t",
    target,
  })
  if vim.system then
    local ok, proc = pcall(vim.system, command, { text = true, timeout = timeout_ms or 1000 })
    if not ok or not proc then
      return nil
    end
    local done_ok, result = pcall(proc.wait, proc)
    if not done_ok or not result or result.code ~= 0 then
      return nil
    end
    return M.parse_captured_pane(result.stdout)
  end
  local out = vim.fn.system(command)
  if vim.v.shell_error ~= 0 then
    return nil
  end
  return M.parse_captured_pane(out)
end

---@param session_id string
---@param callback fun(ok: boolean, session_id: string, error: string)
---@param cwd? string
---@param size? { width?: number, height?: number }
function M:new_session(session_id, callback, cwd, size)
  local args = {}
  local quiet = self:quiet_server_args()
  if #quiet > 0 then
    -- Apply `default-terminal`, `COLORTERM` and `status off` BEFORE `new-session`
    -- spawns window 0's shell; running them after `new-session` would leave the
    -- initial window with `TERM=screen` and no `COLORTERM`.
    vim.list_extend(args, { "start-server", ";" })
    vim.list_extend(args, quiet)
    args[#args + 1] = ";"
  end
  vim.list_extend(args, { "new-session", "-d", "-P", "-F", "#{session_id}" })
  if size and type(size.width) == "number" and size.width > 0 and type(size.height) == "number" and size.height > 0 then
    vim.list_extend(args, { "-x", tostring(math.floor(size.width)), "-y", tostring(math.floor(size.height)) })
  end
  if type(cwd) == "string" and cwd ~= "" then
    vim.list_extend(args, { "-c", cwd })
  end
  vim.list_extend(args, { "-s", session_id })
  self:run(args, function(ok, stdout, stderr)
    callback(ok, (stdout or ""):gsub("%s+$", ""), stderr ~= "" and stderr or stdout)
  end)
end

---@param session_id string
---@param callback fun(ok: boolean, error: string)
function M:kill_session(session_id, callback)
  self:run({ "kill-session", "-t", session_id }, function(ok, stdout, stderr)
    callback(ok, stderr ~= "" and stderr or stdout)
  end)
end

---@param session_id string
---@param name string
---@param callback fun(ok: boolean, error: string)
function M:rename_session(session_id, name, callback)
  self:run({ "rename-session", "-t", session_id, name }, function(ok, stdout, stderr)
    callback(ok, stderr ~= "" and stderr or stdout)
  end)
end

---@param session_id string
---@param callback fun(ok: boolean, window_id: string, error: string)
---@param cwd? string
function M:new_window(session_id, callback, cwd)
  local args = { "new-window", "-d", "-P", "-F", "#{window_id}" }
  if type(cwd) == "string" and cwd ~= "" then
    vim.list_extend(args, { "-c", cwd })
  end
  vim.list_extend(args, { "-t", session_id })
  self:run(args, function(ok, stdout, stderr)
    callback(ok, (stdout or ""):gsub("%s+$", ""), stderr ~= "" and stderr or stdout)
  end)
end

---@param window_id string
---@param callback fun(ok: boolean, error: string)
function M:kill_window(window_id, callback)
  self:run({ "kill-window", "-t", window_id }, function(ok, stdout, stderr)
    callback(ok, stderr ~= "" and stderr or stdout)
  end)
end

---@param window_id string
---@param name string
---@param callback fun(ok: boolean, error: string)
function M:rename_window(window_id, name, callback)
  self:run({ "rename-window", "-t", window_id, name }, function(ok, stdout, stderr)
    callback(ok, stderr ~= "" and stderr or stdout)
  end)
end

return M
