-- Open-source icon pack and palette system (`local/cinder-icons`), backed by `mini.icons`.
-- Open the Mason-style interactive manager anytime with `<leader>uI` or `:CinderIcons`.

local env = require("config.env")
local plugin_dir = vim.fn.stdpath("config") .. "/local/cinder-icons"

return {
  {
    dir = plugin_dir,
    name = "cinder-icons.nvim",
    main = "cinder_icons",
    dependencies = {
      "nvim-mini/mini.icons",
      { "cinder-ui.nvim", lazy = true },
    },
    event = "UIEnter",
    cmd = { "CinderIcons" },
    keys = {
      { "<leader>uI", "<cmd>CinderIcons<cr>", desc = "Icon Pack & Palette Manager" },
    },
    opts = env.ui.icons,
    config = function(_, opts)
      require("cinder_icons").setup(opts)
    end,
  },
}
