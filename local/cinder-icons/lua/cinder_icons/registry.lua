-- Open-source icon pack registry with partitioned Plane-16 PUA slots.
-- Each remote pack occupies a dedicated codepoint range so terminal emulators
-- load all installed icon fonts side-by-side and Neovim switches packs live
-- without restarting the terminal or flushing FreeType caches.

local M = {}

---@class CinderIcons.Pack
---@field id string
---@field label string
---@field kind "builtin"|"ascii"|"vscode_theme"|"glyph_map"
---@field license string
---@field repo? string
---@field desc string
---@field family? string
---@field font_file? string
---@field orig_start? integer
---@field orig_end? integer
---@field slot_start? integer
---@field slot_end? integer
---@field json_urls? string[]
---@field font_urls? string[]
---@field map_flavor? "nonicons"|"codicons"

---@type table<string, CinderIcons.Pack>
M.PACKS = {
  nerd = {
    id = "nerd",
    label = "Nerd Curated",
    kind = "builtin",
    license = "MIT",
    repo = "ryanoasis/nerd-fonts",
    desc = "Zero-install Nerd Font v3 glyphs + grey outline folders",
  },
  seti = {
    id = "seti",
    label = "VS Code Seti",
    kind = "vscode_theme",
    license = "MIT",
    repo = "microsoft/vscode",
    desc = "Minimal flat file silhouettes (closest to Monokai Pro)",
    family = "Cinder Icons Seti",
    font_file = "cinder-icons-seti.ttf",
    orig_start = 0xE000,
    orig_end = 0xE1FF,
    slot_start = 0x100000,
    slot_end = 0x1001FF,
    json_urls = {
      "https://raw.githubusercontent.com/microsoft/vscode/main/extensions/theme-seti/icons/vs-seti-icon-theme.json",
    },
    font_urls = {
      "https://raw.githubusercontent.com/microsoft/vscode/main/extensions/theme-seti/icons/seti.woff",
    },
  },
  nonicons = {
    id = "nonicons",
    label = "Nonicons",
    kind = "glyph_map",
    map_flavor = "nonicons",
    license = "MIT",
    repo = "ya2s/nonicons",
    desc = "Clean stroke-based GitHub Octicons-inspired programming icons",
    family = "Cinder Icons Nonicons",
    font_file = "cinder-icons-nonicons.ttf",
    orig_start = 0xF100,
    orig_end = 0xF2FF,
    slot_start = 0x100200,
    slot_end = 0x1003FF,
    json_urls = {
      "https://raw.githubusercontent.com/ya2s/nonicons/main/src/template/nonicon.json",
      "https://raw.githubusercontent.com/ya2s/nonicons/main/.fantasticonrc.js",
    },
    font_urls = {
      "https://raw.githubusercontent.com/ya2s/nonicons/main/dist/nonicons.ttf",
      "https://unpkg.com/nonicons/dist/nonicons.ttf",
    },
  },
  codicons = {
    id = "codicons",
    label = "VS Code Codicons",
    kind = "glyph_map",
    map_flavor = "codicons",
    license = "MIT",
    repo = "microsoft/vscode-codicons",
    desc = "Minimalist geometric outline icons from Visual Studio Code",
    family = "Cinder Icons Codicons",
    font_file = "cinder-icons-codicons.ttf",
    orig_start = 0xEA60,
    orig_end = 0xECFF,
    slot_start = 0x100400,
    slot_end = 0x10069F,
    json_urls = {
      "https://raw.githubusercontent.com/microsoft/vscode-codicons/main/src/template/mapping.json",
    },
    font_urls = {
      "https://unpkg.com/@vscode/codicons/dist/codicon.ttf",
      "https://github.com/microsoft/vscode-codicons/releases/latest/download/codicon.ttf",
    },
  },
  ascii = {
    id = "ascii",
    label = "ASCII Plain",
    kind = "ascii",
    license = "MIT",
    desc = "Pure ASCII fallback for raw Linux TTY / non-GUI consoles",
  },
}

M.ORDER = {
  "seti",
  "nerd",
  "nonicons",
  "codicons",
  "ascii",
}

---@param id string
---@return CinderIcons.Pack?
function M.get(id)
  return M.PACKS[id]
end

---@return CinderIcons.Pack[]
function M.list()
  local out = {}
  for _, id in ipairs(M.ORDER) do
    if M.PACKS[id] then
      out[#out + 1] = M.PACKS[id]
    end
  end
  return out
end

---@param pack CinderIcons.Pack
function M.register(pack)
  assert(type(pack) == "table" and type(pack.id) == "string" and pack.id ~= "", "pack.id is required")
  if not M.PACKS[pack.id] then
    M.ORDER[#M.ORDER + 1] = pack.id
  end
  M.PACKS[pack.id] = pack
end

---@param pack CinderIcons.Pack
---@return boolean
function M.is_remote(pack)
  return pack ~= nil and (pack.kind == "vscode_theme" or pack.kind == "glyph_map")
end

---Format the Ghostty `font-codepoint-map` configuration snippet for one or all remote packs.
---@param pack_id? string
---@return string
function M.ghostty_snippet(pack_id)
  local lines = { "# Paste into ~/.config/ghostty/config (or config.ghostty):" }
  for _, pack in ipairs(M.list()) do
    if M.is_remote(pack) and (pack_id == nil or pack.id == pack_id) then
      lines[#lines + 1] = string.format(
        "font-codepoint-map = U+%04X-U+%04X=%s",
        pack.slot_start,
        pack.slot_end,
        pack.family
      )
    end
  end
  return table.concat(lines, "\n")
end

---Format the Kitty `symbol_map` configuration snippet for one or all remote packs.
---@param pack_id? string
---@return string
function M.kitty_snippet(pack_id)
  local lines = { "# Paste into ~/.config/kitty/kitty.conf:" }
  for _, pack in ipairs(M.list()) do
    if M.is_remote(pack) and (pack_id == nil or pack.id == pack_id) then
      lines[#lines + 1] = string.format("symbol_map U+%04X-U+%04X %s", pack.slot_start, pack.slot_end, pack.family)
    end
  end
  return table.concat(lines, "\n")
end

return M
