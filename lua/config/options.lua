-- Options are automatically loaded before lazy.nvim startup.
-- Default options set by LazyVim: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/options.lua

vim.opt.expandtab = true
vim.opt.shiftwidth = 4

-- Format only when explicitly requested with <leader>cf.
vim.g.autoformat = false

vim.opt.autoread = true

-- Unified rounded borders for LSP hover, diagnostic, mason and other native floats (Neovim 0.11+).
if vim.fn.has("nvim-0.11") == 1 then
  vim.o.winborder = "rounded"
end

-- disable mouse scrolling and click-to-focus in every case.
vim.opt.mouse = ""

-- Native popupmenu behavior (used by command-line / Snacks input dir completion).
vim.opt.completeopt = { "menuone", "noinsert", "noselect" }

-- Keep popups and floats opaque so rounded borders blend cleanly without grey haze.
vim.opt.pumblend = 0
vim.opt.winblend = 0
