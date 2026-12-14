-- Keep `<leader>lg` as an alias to Snacks' built-in Lazygit float alongside `<leader>gg`.

return {
  {
    "folke/snacks.nvim",
    optional = true,
    keys = {
      {
        "<leader>lg",
        function()
          Snacks.lazygit({ cwd = LazyVim.root.git() })
        end,
        desc = "Lazygit (Root Dir)",
      },
    },
  },
  {
    "lewis6991/gitsigns.nvim",
    optional = true,
    opts = {
      preview_config = {
        border = "rounded",
      },
    },
  },
}
