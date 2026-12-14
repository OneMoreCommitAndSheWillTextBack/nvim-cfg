-- Semantic 8-color icon palettes and highlight synchronization.
-- All icon packs (both built-in Nerd Font mode and custom PUA packs) reference
-- the same `CinderIcon*` groups, and `MiniIcons*` groups link to them so switching
-- palettes recolors every icon in 0.1ms without recompiling caches.

local M = {}

M.ROLES = {
  "Red",
  "Orange",
  "Yellow",
  "Green",
  "Cyan",
  "Blue",
  "Purple",
  "Grey",
}

---@type table<string, { label: string, desc: string, colors?: table<string, string> }>
M.PALETTES = {
  ristretto = {
    label = "ristretto",
    desc = "Monokai Ristretto warm muted",
    colors = {
      Red = "#fd6883",
      Orange = "#f38d70",
      Yellow = "#f9cc6c",
      Green = "#adda78",
      Cyan = "#85dacc",
      Blue = "#78dce8",
      Purple = "#a8a9eb",
      Grey = "#948a8b",
    },
  },
  classic = {
    label = "classic",
    desc = "Monokai Classic crisp",
    colors = {
      Red = "#ff6188",
      Orange = "#fc9867",
      Yellow = "#ffd866",
      Green = "#a9dc76",
      Cyan = "#78dce8",
      Blue = "#66d9ef",
      Purple = "#ab9df2",
      Grey = "#939293",
    },
  },
  everforest = {
    label = "everforest",
    desc = "Everforest organic sage",
    colors = {
      Red = "#e67e80",
      Orange = "#e69875",
      Yellow = "#dbbc7f",
      Green = "#a7c080",
      Cyan = "#83c092",
      Blue = "#7fbbb3",
      Purple = "#d699b6",
      Grey = "#859289",
    },
  },
  gruvbox = {
    label = "gruvbox",
    desc = "Gruvbox retro earth",
    colors = {
      Red = "#fb4934",
      Orange = "#fe8019",
      Yellow = "#fabd2f",
      Green = "#b8bb26",
      Cyan = "#8ec07c",
      Blue = "#83a598",
      Purple = "#d3869b",
      Grey = "#928374",
    },
  },
  nord = {
    label = "nord",
    desc = "Nord arctic frost",
    colors = {
      Red = "#bf616a",
      Orange = "#d08770",
      Yellow = "#ebcb8b",
      Green = "#a3be8c",
      Cyan = "#88c0d0",
      Blue = "#81a1c1",
      Purple = "#b48ead",
      Grey = "#7b88a1",
    },
  },
  catppuccin = {
    label = "catppuccin",
    desc = "Catppuccin Mocha pastel",
    colors = {
      Red = "#f38ba8",
      Orange = "#fab387",
      Yellow = "#f9e2af",
      Green = "#a6e3a1",
      Cyan = "#94e2d5",
      Blue = "#89b4fa",
      Purple = "#cba6f7",
      Grey = "#7f849c",
    },
  },
  auto = {
    label = "auto",
    desc = "Follow active colorscheme",
  },
}

M.ORDER = {
  "ristretto",
  "classic",
  "everforest",
  "gruvbox",
  "nord",
  "catppuccin",
  "auto",
}

function M.group_name(role)
  return "CinderIcon" .. role
end

function M.preview_group_name(palette_id, role)
  return "CinderIconPreview_" .. palette_id .. "_" .. role
end

local function hex_from_hl(group_names, fallback)
  for _, name in ipairs(group_names) do
    local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
    if ok and hl and type(hl.fg) == "number" then
      return string.format("#%06x", hl.fg)
    end
  end
  return fallback
end

local function derive_from_colorscheme()
  local cs = (vim.g.colors_name or ""):lower()
  if cs:find("ristretto", 1, true) then
    return M.PALETTES.ristretto.colors
  elseif cs:find("classic", 1, true) then
    return M.PALETTES.classic.colors
  elseif cs:find("monokai", 1, true) then
    local ok, mp = pcall(require, "monokai-pro")
    local cfg = ok and type(mp.get_config) == "function" and mp.get_config() or nil
    if cfg and cfg.filter == "classic" then
      return M.PALETTES.classic.colors
    end
    return M.PALETTES.ristretto.colors
  elseif cs:find("everforest", 1, true) then
    return M.PALETTES.everforest.colors
  elseif cs:find("gruvbox", 1, true) then
    return M.PALETTES.gruvbox.colors
  elseif cs:find("nord", 1, true) then
    return M.PALETTES.nord.colors
  elseif cs:find("catppuccin", 1, true) then
    return M.PALETTES.catppuccin.colors
  end

  local base = M.PALETTES.ristretto.colors
  return {
    Red = hex_from_hl({ "DiagnosticError", "ErrorMsg" }, base.Red),
    Orange = hex_from_hl({ "Constant", "Number" }, base.Orange),
    Yellow = hex_from_hl({ "DiagnosticWarn", "WarningMsg" }, base.Yellow),
    Green = hex_from_hl({ "String", "DiagnosticOk" }, base.Green),
    Cyan = hex_from_hl({ "DiagnosticHint", "Special" }, base.Cyan),
    Blue = hex_from_hl({ "Function", "DiagnosticInfo" }, base.Blue),
    Purple = hex_from_hl({ "Statement", "Keyword" }, base.Purple),
    Grey = hex_from_hl({ "Comment", "NonText" }, base.Grey),
  }
end

---@param palette_id? string
---@return table<string, string>
function M.resolve_colors(palette_id)
  local def = M.PALETTES[palette_id or "ristretto"]
  if def and def.colors then
    return def.colors
  end
  return derive_from_colorscheme()
end

---Apply `CinderIcon*` and `MiniIcons*` highlight groups for `palette_id`.
---@param palette_id? string
function M.apply(palette_id)
  local colors = M.resolve_colors(palette_id)
  for _, role in ipairs(M.ROLES) do
    local group = M.group_name(role)
    vim.api.nvim_set_hl(0, group, { fg = colors[role] })
  end

  -- Link all 9 `mini.icons` semantic groups so Nerd Font & ASCII modes wear the same palette.
  local mini_links = {
    MiniIconsRed = "CinderIconRed",
    MiniIconsOrange = "CinderIconOrange",
    MiniIconsYellow = "CinderIconYellow",
    MiniIconsGreen = "CinderIconGreen",
    MiniIconsCyan = "CinderIconCyan",
    MiniIconsBlue = "CinderIconBlue",
    MiniIconsAzure = "CinderIconBlue",
    MiniIconsPurple = "CinderIconPurple",
    MiniIconsGrey = "CinderIconGrey",
  }
  for mini_group, target in pairs(mini_links) do
    vim.api.nvim_set_hl(0, mini_group, { link = target })
  end
end

---Define per-palette preview swatch groups used inside the Mason-style UI.
function M.ensure_preview_highlights()
  for _, id in ipairs(M.ORDER) do
    local colors = M.resolve_colors(id)
    for _, role in ipairs(M.ROLES) do
      vim.api.nvim_set_hl(0, M.preview_group_name(id, role), { fg = colors[role] })
    end
  end
end

return M
