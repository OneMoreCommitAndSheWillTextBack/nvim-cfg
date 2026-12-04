-- Neovim 0.11+ LSP diagnostic rendering:
--   * Cursor line: `virtual_lines` shows every diagnostic wrapped to window width
--     (CJK-aware via `strdisplaywidth`) while preserving column alignment up to a
--     readable indent cap.
--   * Other lines: `virtual_text` keeps a compact single-line summary.

local MIN_MESSAGE_WIDTH = 20
local wrapped_handler = false

local function wrap(text, width)
  local out = {}
  for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
    while vim.fn.strdisplaywidth(line) > width do
      local n = vim.fn.strchars(line)
      while n > 0 and vim.fn.strdisplaywidth(vim.fn.strcharpart(line, 0, n)) > width do
        n = n - 1
      end
      local head = vim.fn.strcharpart(line, 0, n)
      local space = head:match("^.*%s")
      local cut = space and vim.fn.strchars(space) or n
      if cut < 1 then
        cut = 1
      end
      table.insert(out, (vim.fn.strcharpart(line, 0, cut):gsub("%s+$", "")))
      line = vim.fn.strcharpart(line, cut):gsub("^%s+", "")
    end
    table.insert(out, line)
  end
  return table.concat(out, "\n")
end

local function display_window(bufnr)
  local win = vim.api.nvim_get_current_win()
  if bufnr and bufnr ~= 0 and vim.api.nvim_win_get_buf(win) ~= bufnr then
    local bufwin = vim.fn.bufwinid(bufnr)
    if bufwin ~= -1 then
      win = bufwin
    end
  end
  local info = vim.fn.getwininfo(win)[1]
  return win, info and info.textoff or 4
end

local function safe_get_line(bufnr, lnum)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  if type(lnum) ~= "number" or lnum < 0 or lnum >= vim.api.nvim_buf_line_count(bufnr) then
    return nil
  end
  return vim.api.nvim_buf_get_lines(bufnr, lnum, lnum + 1, false)[1]
end

local function col_display_width(bufnr, lnum, col)
  local line = safe_get_line(bufnr, lnum)
  if not line then
    return 0
  end
  return vim.fn.strdisplaywidth(line:sub(1, col))
end

local function byte_for_screen_col(bufnr, lnum, target)
  if target <= 0 then
    return 0
  end
  local line = safe_get_line(bufnr, lnum)
  if not line then
    return 0
  end
  local acc = 0
  for i = 0, vim.fn.strchars(line) - 1 do
    local w = vim.fn.strdisplaywidth(vim.fn.strcharpart(line, i, 1), acc)
    if acc + w > target then
      return vim.fn.byteidx(line, i)
    end
    acc = acc + w
  end
  return #line
end

local function wrap_width(diagnostic)
  local bufnr = diagnostic.bufnr or vim.api.nvim_get_current_buf()
  local win, textoff = display_window(bufnr)
  local prefix = col_display_width(bufnr, diagnostic.lnum, diagnostic.col or 0)
  local stack = diagnostic._stack_extra or 0
  local width = vim.api.nvim_win_get_width(win) - textoff - 6 - 2 - prefix - stack
  return math.max(MIN_MESSAGE_WIDTH, width)
end

local function format_virtual_lines(diagnostic)
  local text = diagnostic.code and string.format("%s: %s", diagnostic.code, diagnostic.message) or diagnostic.message
  return wrap(text, wrap_width(diagnostic))
end

local function prepare_diagnostics(target_bufnr, diagnostics)
  local counts = {}
  local flat = {}
  for _, diagnostic in ipairs(diagnostics) do
    local stack = counts[diagnostic.lnum] or 0
    counts[diagnostic.lnum] = stack + 1

    local copy = {}
    for key, value in pairs(diagnostic) do
      copy[key] = value
    end
    local bufnr = (copy.bufnr and copy.bufnr ~= 0) and copy.bufnr or target_bufnr
    copy.bufnr = bufnr
    local win, textoff = display_window(bufnr)
    local avail = vim.api.nvim_win_get_width(win) - textoff - 6 - 2
    copy._stack_extra = stack
    local prefix = col_display_width(bufnr, diagnostic.lnum, copy.col or 0)
    local limit = avail - stack - MIN_MESSAGE_WIDTH
    if prefix > limit then
      copy.col = byte_for_screen_col(bufnr, diagnostic.lnum, math.max(0, limit))
    end
    flat[#flat + 1] = copy
  end
  return flat
end

local function flatten_virtual_lines()
  if wrapped_handler then
    return
  end
  local original = vim.diagnostic.handlers.virtual_lines
  if not original or not original.show then
    return
  end
  wrapped_handler = true
  vim.diagnostic.handlers.virtual_lines = {
    show = function(namespace, bufnr, diagnostics, opts)
      return original.show(namespace, bufnr, prepare_diagnostics(bufnr, diagnostics), opts)
    end,
    hide = original.hide,
  }
end

local function refresh(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    vim.diagnostic.show(nil, bufnr)
  end
end

return {
  {
    "neovim/nvim-lspconfig",
    cond = vim.fn.has("nvim-0.11") == 1,
    opts = function(_, opts)
      flatten_virtual_lines()

      local group = vim.api.nvim_create_augroup("diag_rewrap", { clear = true })
      vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
        group = group,
        callback = function()
          local wins = vim.v.event.windows
          if type(wins) == "table" and #wins > 0 then
            for _, win in ipairs(wins) do
              if vim.api.nvim_win_is_valid(win) then
                refresh(vim.api.nvim_win_get_buf(win))
              end
            end
          else
            refresh(vim.api.nvim_get_current_buf())
          end
        end,
      })

      vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
        group = group,
        callback = function(args)
          refresh(args.buf)
        end,
      })

      opts.diagnostics = opts.diagnostics or {}
      opts.diagnostics.virtual_text =
        vim.tbl_extend("force", opts.diagnostics.virtual_text or {}, { current_line = false })
      opts.diagnostics.virtual_lines = { current_line = true, format = format_virtual_lines }
    end,
  },
}
