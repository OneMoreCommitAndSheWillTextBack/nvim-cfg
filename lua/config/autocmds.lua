local uv = vim.uv or vim.loop

-- Complement LazyVim's FocusGained/TermClose checktime with BufEnter and CursorHold,
-- skipping special nofile buffers (dashboard, lazy, floating UIs) and the command-line
-- window: `:checktime` is an error there (E11), and its buffer is entered before it
-- gets `buftype=nofile`, so the buftype check alone does not cover it.
local checktime_group = vim.api.nvim_create_augroup("auto_read_external_files", { clear = true })

vim.api.nvim_create_autocmd({ "BufEnter", "CursorHold", "CursorHoldI" }, {
  group = checktime_group,
  callback = function()
    if vim.bo.buftype == "" and vim.fn.getcmdwintype() == "" then
      vim.cmd("checktime")
    end
  end,
})

-- Override LazyVim's `lazyvim_resize_splits`: running `tabdo wincmd =` while a floating
-- window (cinder-terminal, cinder-icons, picker, hover) holds focus steals keyboard focus
-- back to the underlying split on screen lock/unlock or terminal resize.
local resize_group = vim.api.nvim_create_augroup("lazyvim_resize_splits", { clear = true })

vim.api.nvim_create_autocmd("VimResized", {
  group = resize_group,
  callback = function()
    if vim.api.nvim_win_get_config(vim.api.nvim_get_current_win()).relative ~= "" then
      return
    end
    local tab = vim.fn.tabpagenr()
    vim.cmd("tabdo wincmd =")
    vim.cmd("tabnext " .. tab)
  end,
})

-- Workaround for folke/which-key.nvim#1071:
-- Async buffer-local `<Space>...` mappings added by gitsigns / LSP / nvim-jdtls after
-- which-key's initial `<Space>` trigger force Neovim to wait for `timeoutlen`.
-- Coalesce rapid attaches per buffer with a single libuv timer so each buffer rebuilds cleanly.
local wk_timers = {}

local function stop_wk_timer(buf)
  local timer = wk_timers[buf]
  if not timer then
    return
  end
  wk_timers[buf] = nil
  pcall(function()
    timer:stop()
    if not timer:is_closing() then
      timer:close()
    end
  end)
end

local function refresh_which_key_buf(buf)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  local ok_state, state = pcall(require, "which-key.state")
  if ok_state and state.state then
    -- Never interrupt an open which-key popup.
    return
  end
  local ok, wk = pcall(require, "which-key.buf")
  if ok then
    wk.clear({ buf = buf })
    wk.get({ buf = buf, mode = "n" })
  end
end

local function schedule_which_key_rearm(buf, delay_ms)
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  local timer = wk_timers[buf]
  if not timer or timer:is_closing() then
    timer = uv.new_timer()
    wk_timers[buf] = timer
  else
    timer:stop()
  end
  timer:start(
    delay_ms,
    0,
    vim.schedule_wrap(function()
      stop_wk_timer(buf)
      refresh_which_key_buf(buf)
    end)
  )
end

local wk_group = vim.api.nvim_create_augroup("which_key_late_maps", { clear = true })

vim.api.nvim_create_autocmd("LspAttach", {
  group = wk_group,
  callback = function(args)
    schedule_which_key_rearm(args.buf, 120)
    -- nvim-jdtls registers extra `<leader>c*` mappings asynchronously after ServiceReady.
    local client = args.data and vim.lsp.get_client_by_id(args.data.client_id)
    if client and client.name == "jdtls" then
      vim.defer_fn(function()
        refresh_which_key_buf(args.buf)
      end, 1500)
    end
  end,
})

vim.api.nvim_create_autocmd("BufReadPost", {
  group = wk_group,
  callback = function(args)
    schedule_which_key_rearm(args.buf, 220)
  end,
})

vim.api.nvim_create_autocmd("BufWipeout", {
  group = wk_group,
  callback = function(args)
    stop_wk_timer(args.buf)
  end,
})
