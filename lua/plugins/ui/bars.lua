-- Rounded statusline (`lualine.nvim`) and clean mouseless tabline (`bufferline.nvim`).
-- Integrates `cinder-workspace` and `minuet-ai` status while degrading cleanly in ASCII SSH mode.

local env = require("config.env")

local function is_ascii_icons()
  local mb_ok, icons = pcall(require, "cinder_icons")
  if mb_ok and type(icons.get_active_pack) == "function" then
    return icons.get_active_pack() == "ascii"
  end
  return env.ui.icons.pack == "ascii"
end

local function hl_fg(names, fallback)
  for _, name in ipairs(names) do
    local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
    if ok and hl and type(hl.fg) == "number" then
      return string.format("#%06x", hl.fg)
    end
  end
  return fallback
end

local function active_workspace_name()
  local ws = package.loaded["cinder_workspace"]
  if not ws then
    return nil
  end
  if type(ws.current_name) == "function" then
    return ws.current_name()
  end
  local cur = type(ws.current) == "function" and ws.current() or nil
  return cur and cur.name or nil
end

return {
  {
    "akinsho/bufferline.nvim",
    optional = true,
    opts = {
      options = {
        -- Mouse is disabled globally (`vim.opt.mouse = ""`), so strip unclickable close buttons.
        show_buffer_close_icons = false,
        show_close_icon = false,
        separator_style = "thin",
      },
    },
  },

  {
    "nvim-lualine/lualine.nvim",
    optional = true,
    event = "VeryLazy",
    opts = function(_, opts)
      opts.options = opts.options or {}
      opts.sections = opts.sections or {}

      local ascii = is_ascii_icons()
      if ascii then
        opts.options.section_separators = { left = "", right = "" }
        opts.options.component_separators = { left = "|", right = "|" }
      else
        opts.options.section_separators = { left = "", right = "" }
        opts.options.component_separators = { left = "│", right = "│" }
        opts.sections.lualine_a = {
          { "mode", separator = { left = "", right = "" }, right_padding = 2 },
        }
      end

      -- Active `cinder-workspace` badge right before the file path (hidden when no workspace is open).
      opts.sections.lualine_c = opts.sections.lualine_c or {}
      table.insert(opts.sections.lualine_c, 1, {
        function()
          local name = active_workspace_name()
          if not name then
            return ""
          end
          local prefix = is_ascii_icons() and "WS:" or "󰉋 "
          return prefix .. name
        end,
        cond = function()
          return active_workspace_name() ~= nil
        end,
        color = function()
          return { fg = hl_fg({ "CinderIconYellow", "Special" }, "#f9cc6c"), gui = "bold" }
        end,
      })

      -- `minuet-ai` profile & auto-trigger status badge (only on machines with API key configured).
      opts.sections.lualine_x = opts.sections.lualine_x or {}
      table.insert(opts.sections.lualine_x, 1, {
        function()
          local profile = tostring(vim.g.minuet_active_profile or env.ai.default_profile or "deepseek")
          local short = profile:gsub("%-duet$", ":duet")
          local minuet = package.loaded["minuet"]
          local auto = minuet
            and minuet.config
            and minuet.config.blink
            and minuet.config.blink.enable_auto_complete == true

          if is_ascii_icons() then
            return "AI:" .. short .. (auto and "*" or "")
          end
          return "󰚩 " .. short .. (auto and " ●" or "")
        end,
        cond = function()
          return env.ai.enabled == true
        end,
        color = function()
          local profile = tostring(vim.g.minuet_active_profile or "")
          local minuet = package.loaded["minuet"]
          local auto = minuet
            and minuet.config
            and minuet.config.blink
            and minuet.config.blink.enable_auto_complete == true
          if auto then
            return { fg = hl_fg({ "CinderIconGreen", "DiagnosticOk" }, "#adda78"), gui = "bold" }
          elseif profile:sub(-5) == "-duet" then
            return { fg = hl_fg({ "CinderIconPurple", "Special" }, "#a8a9eb") }
          end
          return { fg = hl_fg({ "Comment" }, "#948a8b") }
        end,
      })

      -- Replace redundant system clock on the far right with balanced progress + rounded location pill.
      opts.sections.lualine_y = {
        { "progress", padding = { left = 1, right = 1 } },
      }
      if ascii then
        opts.sections.lualine_z = { "location" }
      else
        opts.sections.lualine_z = {
          { "location", separator = { left = "", right = "" }, left_padding = 2 },
        }
      end

      return opts
    end,
  },
}
