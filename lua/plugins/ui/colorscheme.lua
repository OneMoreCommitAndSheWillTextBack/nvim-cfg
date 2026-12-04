-- Unified colorscheme registry and `cinder-terminal` theme adapters.
-- Only the active colorscheme configured in `config.env` loads eagerly on startup;
-- alternative themes stay `lazy = true` and load automatically on `:colorscheme <name>`.

local env = require("config.env")
local active = env.ui.colorscheme
local term_themes = require("config.cinder_terminal_themes")

local function is_active(patterns)
  for _, pat in ipairs(patterns) do
    if active == pat or active:find(pat, 1, true) then
      return true
    end
  end
  return false
end

-- Monokai Pro / Ristretto / Classic terminal workspace adapter
for _, scheme in ipairs({ "monokai", "monokai_pro", "monokai_ristretto", "monokai_soda" }) do
  term_themes.register(scheme, function(hl)
    vim.api.nvim_set_hl(0, hl.normal, { fg = "#fcfcfa", bg = "#221f22" })
    vim.api.nvim_set_hl(0, hl.sidebar, { fg = "#fcfcfa", bg = "#2d2a2e" })
    vim.api.nvim_set_hl(0, hl.selected, { fg = "#fcfcfa", bg = "#403e41", bold = true })
    vim.api.nvim_set_hl(0, hl.border, { fg = "#ffd866", bg = "#221f22" })
    vim.api.nvim_set_hl(0, hl.title, { fg = "#ffd866", bg = "#221f22", bold = true })
  end)
end

-- Built-in `blue` colorscheme adapter
term_themes.register("blue", function()
  local visual = { fg = "#000000", bg = "#ffd75f", ctermfg = 16, ctermbg = 221 }
  local fix = { fg = "#d84e00", bg = "#d84e00", cterm = 131 }
  vim.api.nvim_set_hl(0, "Visual", visual)
  vim.api.nvim_set_hl(0, "VisualNOS", visual)
  vim.api.nvim_set_hl(0, "Pmenu", { link = "NormalFloat" })
  vim.api.nvim_set_hl(0, "PmenuSel", { link = "Visual" })
  vim.api.nvim_set_hl(0, "PmenuSbar", { link = "Pmenu" })
  vim.api.nvim_set_hl(0, "PmenuThumb", { link = "Visual" })
  vim.api.nvim_set_hl(0, "TodoBgFIX", { fg = "#ffffff", bg = fix.bg, ctermfg = 231, ctermbg = fix.cterm, bold = true })
  vim.api.nvim_set_hl(0, "TodoFgFIX", { fg = fix.fg, bg = "NONE", ctermfg = fix.cterm })
  vim.api.nvim_set_hl(0, "TodoSignFIX", { fg = fix.fg, bg = "NONE", ctermfg = fix.cterm })
end)

return {
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = active,
    },
  },
  {
    "tanvirtin/monokai.nvim",
    name = "monokai",
    lazy = not is_active({ "monokai" }),
    priority = is_active({ "monokai" }) and 1000 or nil,
  },
  {
    "sainnhe/everforest",
    lazy = not is_active({ "everforest" }),
    priority = is_active({ "everforest" }) and 1000 or nil,
    init = function()
      term_themes.register("everforest", function(hl)
        local colors_override = vim.g.everforest_colors_override
        if colors_override == nil then
          colors_override = vim.empty_dict()
        end
        local palette = vim.fn["everforest#get_palette"](vim.g.everforest_background or "medium", colors_override)
        local function color(name)
          return palette[name][1]
        end
        vim.api.nvim_set_hl(0, hl.normal, { fg = color("fg"), bg = color("bg_dim") })
        vim.api.nvim_set_hl(0, hl.sidebar, { fg = color("fg"), bg = color("bg1") })
        vim.api.nvim_set_hl(0, hl.selected, { fg = color("fg"), bg = color("bg2"), bold = true })
        vim.api.nvim_set_hl(0, hl.border, { fg = color("green"), bg = color("bg_dim") })
        vim.api.nvim_set_hl(0, hl.title, { fg = color("green"), bg = color("bg_dim"), bold = true })
      end)
    end,
  },
  {
    "ellisonleao/gruvbox.nvim",
    lazy = not is_active({ "gruvbox" }),
    priority = is_active({ "gruvbox" }) and 1000 or nil,
  },
  {
    "nordtheme/vim",
    lazy = not is_active({ "nord" }),
    priority = is_active({ "nord" }) and 1000 or nil,
  },
}
