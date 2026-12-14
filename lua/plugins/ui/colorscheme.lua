-- Unified colorscheme registry and `cinder-terminal` theme adapters.
-- Only the active colorscheme configured in `config.env` loads eagerly on startup;
-- alternative themes stay `lazy = true` and load automatically on `:colorscheme <name>`.

local env = require("config.env")
local term_themes = require("config.cinder_terminal_themes")

-- Backward-compatible normalization for legacy `local.lua` configs across machines
-- (`monokai_pro` / `monokai_ristretto` / `monokai-pro` + `monokai_filter`).
local LEGACY_MONOKAI = {
  monokai = "pro",
  monokai_pro = "pro",
  monokai_ristretto = "ristretto",
  monokai_classic = "classic",
  monokai_soda = "spectrum",
}

local VALID_FILTERS = {
  classic = true,
  octagon = true,
  pro = true,
  machine = true,
  ristretto = true,
  spectrum = true,
  light = true,
}

local function monokai_scheme_name(filter)
  if filter == "pro" then
    return "monokai-pro"
  end
  return "monokai-pro-" .. filter
end

local raw_scheme = env.ui.colorscheme or "monokai-pro-ristretto"
local monokai_filter = env.ui.monokai_filter or "ristretto"
if not VALID_FILTERS[monokai_filter] then
  monokai_filter = "ristretto"
end

local active = raw_scheme
if LEGACY_MONOKAI[raw_scheme] then
  monokai_filter = env.ui.monokai_filter and VALID_FILTERS[env.ui.monokai_filter] and env.ui.monokai_filter
    or LEGACY_MONOKAI[raw_scheme]
  active = monokai_scheme_name(monokai_filter)
elseif raw_scheme == "monokai-pro" then
  active = monokai_scheme_name(monokai_filter)
else
  local suffix = raw_scheme:match("^monokai%-pro%-(%w+)$")
  if suffix then
    monokai_filter = VALID_FILTERS[suffix] and suffix or "ristretto"
    active = monokai_scheme_name(monokai_filter)
  end
end

local function is_active(patterns)
  for _, pat in ipairs(patterns) do
    if active == pat or active:find(pat, 1, true) then
      return true
    end
  end
  return false
end

-- Dynamic Monokai Pro (Ristretto / Pro / Classic / Octagon / Machine / Spectrum / Light) adapter.
-- Unfocused card borders (`hl.border`) stay muted (`dimmed4`) so the active focused card
-- (`hl.title` -> `CinderUiBorderFocus`) clearly pops out in Monokai's signature warm yellow.
local function apply_monokai_pro_terminal(hl)
  local ok_mp, mp = pcall(require, "monokai-pro")
  local pal = (ok_mp and type(mp.get_palette) == "function" and mp.get_palette()) or {}

  local fg = pal.text or "#fff1f3"
  local normal_bg = pal.dark1 or "#211c1c"
  local sidebar_bg = pal.background or "#2c2525"
  local selected_bg = pal.dimmed5 or "#403838"
  local border_fg = pal.dimmed4 or "#5b5353"
  local accent_fg = pal.accent3 or "#f9cc6c"

  vim.api.nvim_set_hl(0, hl.normal, { fg = fg, bg = normal_bg })
  vim.api.nvim_set_hl(0, hl.sidebar, { fg = fg, bg = sidebar_bg })
  vim.api.nvim_set_hl(0, hl.selected, { fg = fg, bg = selected_bg, bold = true })
  vim.api.nvim_set_hl(0, hl.border, { fg = border_fg, bg = normal_bg })
  vim.api.nvim_set_hl(0, hl.title, { fg = accent_fg, bg = normal_bg, bold = true })
end

for _, scheme in ipairs({
  "monokai-pro",
  "monokai-pro-ristretto",
  "monokai-pro-classic",
  "monokai-pro-octagon",
  "monokai-pro-machine",
  "monokai-pro-spectrum",
  "monokai-pro-light",
}) do
  term_themes.register(scheme, apply_monokai_pro_terminal)
end

-- Gruvbox terminal workspace adapter with dimmed unfocused borders
term_themes.register("gruvbox", function(hl)
  vim.api.nvim_set_hl(0, hl.normal, { fg = "#ebdbb2", bg = "#1d2021" })
  vim.api.nvim_set_hl(0, hl.sidebar, { fg = "#ebdbb2", bg = "#282828" })
  vim.api.nvim_set_hl(0, hl.selected, { fg = "#ebdbb2", bg = "#3c3836", bold = true })
  vim.api.nvim_set_hl(0, hl.border, { fg = "#504945", bg = "#1d2021" })
  vim.api.nvim_set_hl(0, hl.title, { fg = "#fabd2f", bg = "#1d2021", bold = true })
end)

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
    "loctvl842/monokai-pro.nvim",
    name = "monokai-pro.nvim",
    main = "monokai-pro",
    lazy = not is_active({ "monokai" }),
    priority = is_active({ "monokai" }) and 1000 or nil,
    cmd = { "Monokai", "MonokaiCache" },
    opts = {
      filter = monokai_filter,
      transparent_background = false,
      terminal_colors = true,
      devicons = false, -- Managed by `cinder-icons` + `mini.icons`
      inc_search = "background",
      background_clear = {}, -- Keep rich darker float surfaces for card depth
      override = function(c)
        local base = c.base or {}
        local float_bg = base.black or "#211c1c"
        local border_fg = base.dimmed4 or "#5b5353"
        local accent_fg = base.yellow or "#f9cc6c"
        local indent_fg = base.dimmed5 or "#403838"
        local split_fg = base.dimmed4 or "#403838"

        return {
          NormalFloat = { fg = base.white, bg = float_bg },
          FloatBorder = { fg = border_fg, bg = float_bg },
          FloatTitle = { fg = accent_fg, bg = float_bg, bold = true },
          FloatFooter = { fg = base.dimmed2, bg = float_bg },
          WinSeparator = { fg = split_fg, bg = "NONE" },
          SnacksIndent = { fg = indent_fg, nocombine = true },
          SnacksIndentScope = { fg = accent_fg, nocombine = true },
          SnacksIndentChunk = { fg = accent_fg, nocombine = true },
          SnacksPickerBorder = { fg = border_fg, bg = float_bg },
          SnacksPickerTitle = { fg = accent_fg, bg = float_bg, bold = true },
        }
      end,
    },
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
        vim.api.nvim_set_hl(0, hl.border, { fg = color("bg4"), bg = color("bg_dim") })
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
