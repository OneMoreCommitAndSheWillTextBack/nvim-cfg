-- Global editor keymaps (loaded on VeryLazy).
-- Plugin-specific keymaps belong in their respective `lua/plugins/` specs so Lazy can lazy-load them.

local map = vim.keymap.set

-- Ctrl+Z = Redo across normal, visual and insert modes
map("n", "<C-z>", "<C-r>", { desc = "Redo" })
map("x", "<C-z>", "<Esc><C-r>", { desc = "Redo" })
map("i", "<C-z>", "<C-g>u<C-o><C-r>", { desc = "Redo" })

-- Alias <leader>ll -> :Lazy alongside LazyVim's default <leader>l
map("n", "<leader>ll", "<cmd>Lazy<cr>", { desc = "Lazy" })
