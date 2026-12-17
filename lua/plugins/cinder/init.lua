-- Integration layer for the in-tree `local/cinder-*` suite:
--   * `cinder-ui`        — card-based floating TUI library (lazy-loaded on demand)
--   * `cinder-terminal`  — terminal & tmux workspace (lazy-loaded on cmd/keys)
--   * `cinder-workspace` — symlink multi-project workspace manager + Snacks picker bridge
--                          and dashboard entry

local env = require("config.env")
local cfg_root = vim.fn.stdpath("config")

local function terminal()
  return require("cinder_terminal")
end

return {
  {
    dir = cfg_root .. "/local/cinder-ui",
    name = "cinder-ui.nvim",
    main = "cinder_ui",
    lazy = true,
    opts = {},
    config = function(_, opts)
      require("cinder_ui").setup(opts)
    end,
  },

  {
    dir = cfg_root .. "/local/cinder-terminal",
    name = "cinder-terminal.nvim",
    main = "cinder_terminal",
    dependencies = { "cinder-ui.nvim" },
    cmd = {
      "CinderTerminalToggle",
      "CinderTerminalSidebar",
      "CinderTerminalFloat",
      "CinderTerminalFocus",
      "CinderTerminalFocusSidebar",
      "CinderTerminalSelect",
      "CinderTerminalClose",
      "CinderTerminalNew",
      "CinderTerminalTmux",
      "CinderTerminalRefresh",
      "CinderTerminalNext",
      "CinderTerminalPrev",
    },
    keys = {
      { "<C-/>", function() terminal().toggle() end, mode = { "n", "t" }, desc = "Terminal Workspace" },
      { "<C-_>", function() terminal().toggle() end, mode = { "n", "t" }, desc = "which_key_ignore" },
      { "<leader>ft", function() terminal().toggle("float") end, desc = "Floating Terminal Workspace" },
      { "<leader>tv", function() terminal().toggle("right") end, desc = "Terminal Sidebar" },
      { "<leader>fT", function() terminal().focus() end, desc = "Focus Terminal Workspace" },
      { "<leader>ts", function() terminal().select() end, desc = "Select Terminal" },
      { "<leader>tf", function() terminal().open() end, desc = "New Terminal Session" },
      { "<leader>ta", function() terminal().add() end, desc = "Add Terminal Session" },
      { "<leader>tc", function() terminal().copy_current() end, desc = "Copy Current Session" },
      { "<leader>tr", function() terminal().restart_current() end, desc = "Restart Terminal Session" },
      { "<leader>tm", function() terminal().open_tmux() end, desc = "tmux Manager" },
      { "<leader>tx", function() terminal().close_current() end, desc = "Close Terminal Session" },
      { "<leader>tn", function() terminal().next() end, desc = "Next Terminal" },
      { "<C-S-Right>", function() terminal().next() end, mode = { "n", "t" }, desc = "Next Terminal" },
      { "<leader>tp", function() terminal().prev() end, desc = "Previous Terminal" },
      { "<C-S-Left>", function() terminal().prev() end, mode = { "n", "t" }, desc = "Previous Terminal" },
    },
    opts = {
      cwd = function()
        local root = require("config.explorer").resolve_root("project")
        return root
      end,
    },
    config = function(_, opts)
      local term = require("cinder_terminal")
      term.setup(opts)
      require("config.cinder_terminal_themes").apply(term)
    end,
  },

  {
    dir = cfg_root .. "/local/cinder-workspace",
    name = "cinder-workspace.nvim",
    main = "cinder_workspace",
    dependencies = { "cinder-ui.nvim" },
    event = "VeryLazy",
    cmd = { "CinderWorkspace" },
    keys = {
      { "<leader>Wo", "<cmd>CinderWorkspace list<cr>", desc = "Open / Manage Workspaces" },
      { "<leader>Wc", "<cmd>CinderWorkspace current<cr>", desc = "Current Workspace Info" },
      { "<leader>Wa", "<cmd>CinderWorkspace attach<cr>", desc = "Attach CWD to Workspace" },
      { "<leader>Wx", "<cmd>CinderWorkspace close<cr>", desc = "Close Active Workspace" },
    },
    opts = {
      default_base = env.paths.workspace_base,
    },
    config = function(_, opts)
      require("cinder_workspace").setup(opts)
    end,
  },

  {
    "folke/which-key.nvim",
    optional = true,
    opts = {
      spec = {
        { "<leader>W", group = "workspace" },
        { "<leader>t", group = "terminal" },
      },
    },
  },

  {
    "folke/snacks.nvim",
    optional = true,
    opts = function(_, opts)
      opts.explorer = opts.explorer or {}
      -- Right below LazyVim's "Projects" entry.
      table.insert(opts.dashboard.preset.keys, 4, {
        icon = env.ui.icons.pack == "ascii" and "[W] " or "󰉋 ",
        key = "w",
        desc = "Workspaces",
        action = ":CinderWorkspace list",
      })
    end,
    keys = {
      {
        "<leader>e",
        function()
          require("config.explorer").open("project")
        end,
        desc = "Explorer (workspace or project)",
      },
      {
        "<leader>E",
        function()
          require("config.explorer").open("cwd")
        end,
        desc = "Explorer (workspace or cwd)",
      },
      {
        "<leader><space>",
        function()
          require("config.explorer").find_files("project")
        end,
        desc = "Find Files (workspace or project)",
      },
      {
        "<leader>ff",
        function()
          require("config.explorer").find_files("project")
        end,
        desc = "Find Files (workspace or project)",
      },
      {
        "<leader>/",
        function()
          require("config.explorer").grep("project")
        end,
        desc = "Grep (workspace or project)",
      },
      {
        "<leader>sg",
        function()
          require("config.explorer").grep("project")
        end,
        desc = "Grep (workspace or project)",
      },
    },
  },
}
