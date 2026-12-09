-- Headless unit and UI tests for cinder-icons.
-- Run: nvim --headless -u NONE -i NONE -l local/cinder-icons/tests/run.lua

local source = debug.getinfo(1, "S").source:sub(2)
local plugin_root = vim.fn.fnamemodify(source, ":p:h:h")
local ui_root = vim.fn.fnamemodify(plugin_root, ":h") .. "/cinder-ui"

vim.opt.rtp:prepend(ui_root)
vim.opt.rtp:prepend(plugin_root)

local passed = 0

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    error(string.format("[FAIL] %s: expected %s, got %s", label, vim.inspect(expected), vim.inspect(actual)), 2)
  end
  passed = passed + 1
end

local function assert_true(cond, label)
  if not cond then
    error("[FAIL] " .. label, 2)
  end
  passed = passed + 1
end

local compiler = require("cinder_icons.compiler")
local palettes = require("cinder_icons.palettes")
local registry = require("cinder_icons.registry")
local icons = require("cinder_icons")
local icons_ui = require("cinder_icons.ui")
local ui = require("cinder_ui")

-- 1. JSONC stripping & color classification
do
  local raw = [[
    {
      // line comment with "quotes"
      "url": "https://example.com//not-a-comment",
      /* block comment */
      "list": [1, 2, ],
    }
  ]]
  local decoded = vim.json.decode(compiler.strip_jsonc(raw))
  assert_eq(decoded.url, "https://example.com//not-a-comment", "preserves // inside strings")
  assert_eq(#decoded.list, 2, "strips trailing commas")

  assert_eq(compiler.color_to_hl("#cc3e44"), "CinderIconRed", "seti red -> Red")
  assert_eq(compiler.color_to_hl("#e37933"), "CinderIconOrange", "seti orange -> Orange")
  assert_eq(compiler.color_to_hl("#cbcb41"), "CinderIconYellow", "seti yellow -> Yellow")
  assert_eq(compiler.color_to_hl("#8dc149"), "CinderIconGreen", "seti green -> Green")
  assert_eq(compiler.color_to_hl("#519aba"), "CinderIconCyan", "seti blue-cyan -> Cyan")
  assert_eq(compiler.color_to_hl("#a074c4"), "CinderIconPurple", "seti purple -> Purple")
  assert_eq(compiler.color_to_hl("#6d8086"), "CinderIconGrey", "muted slate -> Grey")
end

-- 2. Deterministic PUA slot remapping & VS Code Seti theme compilation
do
  local seti = registry.get("seti")
  local mock_seti = [[
    {
      "file": "_default",
      "folder": "_folder",
      "iconDefinitions": {
        "_default": { "fontCharacter": "\\E001", "fontColor": "#6d8086" },
        "_folder": { "fontCharacter": "\\E002", "fontColor": "#519aba" },
        "_lua": { "fontCharacter": "\\E010", "fontColor": "#519aba" },
        "_scala": { "fontCharacter": "\\E020", "fontColor": "#cc3e44" }
      },
      "fileExtensions": { "lua": "_lua", "SCALA": "_scala" },
      "fileNames": { "init.lua": "_lua" },
      "languageIds": { "lua": "_lua", "scala": "_scala" }
    }
  ]]
  local compiled, err = compiler.compile(seti, mock_seti)
  assert_eq(err, nil, "seti compiles without error")
  assert_eq(vim.fn.char2nr(compiled.opts.default.file.glyph), 0x100001, "remaps E001 -> 100001")
  assert_eq(compiled.opts.default.directory.hl, "CinderIconGrey", "folders stay monochrome grey")
  assert_eq(vim.fn.char2nr(compiled.opts.extension.lua.glyph), 0x100010, "remaps E010 -> 100010")
  assert_eq(compiled.opts.extension.scala.hl, "CinderIconRed", "normalizes uppercase extension keys")
  assert_true(compiled.opts.extension.sv ~= nil, "injects SystemVerilog fallback rule")

  local chunk, load_err = loadstring(compiled.lua_source)
  assert_eq(load_err, nil, "serialized Lua cache is valid syntax")
  local roundtrip = chunk()
  assert_eq(roundtrip.extension.lua.hl, "CinderIconCyan", "roundtrips serialized cache table")
end

-- 3. Nonicons / Codicons glyph-map compilation & non-overlapping PUA slots
do
  local nonicons = registry.get("nonicons")
  local codicons = registry.get("codicons")
  assert_true(seti_end_ok ~= false and nonicons.slot_start > registry.get("seti").slot_end, "nonicons slot does not overlap seti")
  assert_true(codicons.slot_start > nonicons.slot_end, "codicons slot does not overlap nonicons")

  local mock_nonicons = vim.json.encode({
    ["file"] = 0xF101,
    ["file-directory"] = 0xF102,
    ["lua"] = 0xF120,
    ["c-plusplus"] = 0xF121,
    ["cpu"] = 0xF122,
  })
  local compiled, err = compiler.compile(nonicons, mock_nonicons)
  assert_eq(err, nil, "nonicons compiles without error")
  assert_eq(vim.fn.char2nr(compiled.opts.filetype.lua.glyph), 0x100220, "remaps F120 -> 100220")
  assert_eq(vim.fn.char2nr(compiled.opts.extension.sv.glyph), 0x100222, "maps .sv -> cpu glyph")

  local mock_fantasticon = [[
    module.exports = {
      name: 'nonicons',
      codepoints: {
        'file-16': 61784,
        'file-directory-16': 61791,
        'lua-16': 61860,
        'c-plusplus-16': 61737,
      },
    }
  ]]
  local compiled_js, err_js = compiler.compile(nonicons, mock_fantasticon)
  assert_eq(err_js, nil, "parses .fantasticonrc.js `-16` suffixed decimal codepoints")
  assert_eq(vim.fn.char2nr(compiled_js.opts.filetype.lua.glyph), 0x100200 + (61860 - 0xF100), "strips -16 suffix for lua-16")
  assert_true(
    compiled_js.opts.filetype.lua.glyph ~= compiled_js.opts.default.file.glyph,
    "nonicons lua glyph is distinct from default file glyph"
  )

  local mock_codicons = vim.json.encode({
    ["60000"] = { "add", "plus" },
    ["60027"] = { "file" },
    ["60035"] = { "folder" },
    ["60046"] = { "symbol-method" },
    ["60212"] = { "chip" },
  })
  local compiled_cod, err_cod = compiler.compile(codicons, mock_codicons)
  assert_eq(err_cod, nil, "parses codicons inverted `{ '60000': ['name'] }` schema")
  assert_eq(vim.fn.char2nr(compiled_cod.opts.filetype.lua.glyph), 0x100400 + (60046 - 0xEA60), "maps codicons symbol-method")
  assert_eq(vim.fn.char2nr(compiled_cod.opts.extension.sv.glyph), 0x100400 + (60212 - 0xEA60), "maps codicons chip for .sv")
  assert_true(
    compiled_cod.opts.filetype.lua.glyph ~= compiled_cod.opts.default.file.glyph,
    "codicons lua glyph is distinct from default file glyph"
  )
end

-- 4. Palette highlights & fallback when uncached
do
  icons.setup({ pack = "seti", palette = "everforest", fallback = "nerd" })
  local hl = vim.api.nvim_get_hl(0, { name = "CinderIconGreen", link = false })
  assert_eq(string.format("#%06x", hl.fg), palettes.PALETTES.everforest.colors.Green, "applies everforest green")
end

-- 5. Mason-style UI tree validation & offscreen rendering via cinder_ui
do
  local ctrl = icons_ui.create_controller(icons)
  assert_eq(ui.validate(ctrl.root), nil, "Mason-style UI card tree passes cinder_ui.validate")
  local rendered = ui.render_string(ctrl.root, { width = 104, height = 30, focused_id = "packs" })
  assert_true(rendered:find("Icon Packs", 1, true) ~= nil, "renders Icon Packs card")
  assert_true(rendered:find("Color Palettes", 1, true) ~= nil, "renders Color Palettes card")
  assert_true(rendered:find("Inspector & Live Preview", 1, true) ~= nil, "renders Inspector card")
end

print(string.format("cinder-icons: %d assertions passed", passed))
