-- Compiles upstream open-source icon JSON manifests into cached `mini.icons` Lua tables.
-- Pure Lua implementation (zero Python required for cache compilation on remote SSH hosts).

local M = {}

local FILETYPE_ALIASES = {
  ["asm-collection"] = { "asm" },
  ["bat"] = { "dosbatch" },
  ["c-plusplus"] = { "cpp", "cuda" },
  ["csharp"] = { "cs" },
  ["cuda-cpp"] = { "cuda" },
  ["dockercompose"] = { "yaml.docker-compose" },
  ["git-commit"] = { "gitcommit" },
  ["git-rebase"] = { "gitrebase" },
  ["ini"] = { "dosini" },
  ["javascriptreact"] = { "jsx" },
  ["latex"] = { "tex" },
  ["makefile"] = { "make" },
  ["objective-c"] = { "objc" },
  ["objective-cpp"] = { "objcpp" },
  ["plaintext"] = { "text" },
  ["powershell"] = { "ps1" },
  ["shellscript"] = { "sh", "bash", "zsh" },
  ["system-verilog"] = { "systemverilog", "verilog" },
  ["verilog"] = { "systemverilog" },
}

---Strip `//` and `/* ... */` comments plus trailing commas so VS Code JSONC files
---parse cleanly with `vim.json.decode`.
---@param raw string
---@return string
function M.strip_jsonc(raw)
  local out = {}
  local i = 1
  local n = #raw
  local in_str = false

  while i <= n do
    local ch = raw:sub(i, i)
    if in_str then
      out[#out + 1] = ch
      if ch == "\\" and i < n then
        out[#out + 1] = raw:sub(i + 1, i + 1)
        i = i + 2
      else
        if ch == '"' then
          in_str = false
        end
        i = i + 1
      end
    else
      local two = raw:sub(i, i + 1)
      if ch == '"' then
        in_str = true
        out[#out + 1] = ch
        i = i + 1
      elseif two == "//" then
        local nl = raw:find("\n", i + 2, true)
        i = nl or (n + 1)
      elseif two == "/*" then
        local close = raw:find("*/", i + 2, true)
        i = close and (close + 2) or (n + 1)
      else
        out[#out + 1] = ch
        i = i + 1
      end
    end
  end

  local cleaned = table.concat(out)
  -- Remove trailing commas before `}` or `]`.
  cleaned = cleaned:gsub(",(%s*[}%]])", "%1")
  return cleaned
end

---Convert a CSS hex color (`#rgb` or `#rrggbb`) to one of the 8 semantic `CinderIcon*` groups.
---@param hex? string
---@return string
function M.color_to_hl(hex)
  if type(hex) ~= "string" then
    return "CinderIconGrey"
  end
  local clean = hex:gsub("^#", "")
  if #clean == 3 then
    clean = clean:sub(1, 1):rep(2) .. clean:sub(2, 2):rep(2) .. clean:sub(3, 3):rep(2)
  end
  if #clean ~= 6 then
    return "CinderIconGrey"
  end

  local r = tonumber(clean:sub(1, 2), 16)
  local g = tonumber(clean:sub(3, 4), 16)
  local b = tonumber(clean:sub(5, 6), 16)
  if not (r and g and b) then
    return "CinderIconGrey"
  end
  r, g, b = r / 255, g / 255, b / 255

  local maxc = math.max(r, g, b)
  local minc = math.min(r, g, b)
  local l = (maxc + minc) / 2
  local d = maxc - minc
  if d < 0.08 or l < 0.18 or l > 0.92 then
    return "CinderIconGrey"
  end

  local sat = l > 0.5 and (d / (2 - maxc - minc)) or (d / (maxc + minc))
  if sat < 0.14 then
    return "CinderIconGrey"
  end

  local hue
  if maxc == r then
    hue = ((g - b) / d) % 6
  elseif maxc == g then
    hue = ((b - r) / d) + 2
  else
    hue = ((r - g) / d) + 4
  end
  hue = hue * 60

  if hue >= 345 or hue < 18 then
    return "CinderIconRed"
  elseif hue < 42 then
    return "CinderIconOrange"
  elseif hue < 72 then
    return "CinderIconYellow"
  elseif hue < 162 then
    return "CinderIconGreen"
  elseif hue < 204 then
    return "CinderIconCyan"
  elseif hue < 252 then
    return "CinderIconBlue"
  else
    return "CinderIconPurple"
  end
end

---@param pack CinderIcons.Pack
---@param cp integer
---@return string?
function M.remap_glyph(pack, cp)
  if type(cp) ~= "number" then
    return nil
  end
  if cp < pack.orig_start or cp > pack.orig_end then
    return nil
  end
  local target = pack.slot_start + (cp - pack.orig_start)
  return vim.fn.nr2char(target)
end

local function parse_font_character(val)
  if type(val) == "number" then
    return val
  end
  if type(val) ~= "string" or val == "" then
    return nil
  end
  local hex = val:match("^\\+u?([0-9a-fA-F]+)$") or val:match("^0x([0-9a-fA-F]+)$") or val:match("^([0-9a-fA-F]+)$")
  if hex then
    return tonumber(hex, 16)
  end
  return vim.fn.char2nr(val)
end

---@param pack CinderIcons.Pack
---@param decoded table
---@return table, integer
local function compile_vscode_theme(pack, decoded)
  local defs = decoded.iconDefinitions or {}
  local resolved_defs = {}
  for id, def in pairs(defs) do
    local cp = parse_font_character(def.fontCharacter)
    local glyph = cp and M.remap_glyph(pack, cp) or nil
    if glyph then
      resolved_defs[id] = {
        glyph = glyph,
        hl = M.color_to_hl(def.fontColor),
      }
    end
  end

  local default_file = resolved_defs[decoded.file or "_file"]
    or resolved_defs._default
    or { glyph = vim.fn.nr2char(pack.slot_start), hl = "CinderIconGrey" }
  -- Folders stay understated monochrome grey; if the upstream font omits a folder
  -- glyph (as VS Code Seti does), use Codicons' outline folder from Nerd Fonts v3.
  local raw_folder = decoded.folder and resolved_defs[decoded.folder] or resolved_defs._folder
  local default_dir = {
    glyph = (raw_folder and raw_folder.glyph) or "\u{ea83}",
    hl = "CinderIconGrey",
  }

  local extension = {}
  local ext_keys = vim.tbl_keys(decoded.fileExtensions or {})
  table.sort(ext_keys, function(a, b)
    local al, bl = a:lower() ~= a, b:lower() ~= b
    if al ~= bl then
      return not al
    end
    return a < b
  end)
  for _, ext in ipairs(ext_keys) do
    local entry = resolved_defs[decoded.fileExtensions[ext]]
    if entry then
      local lower = ext:lower()
      if not extension[lower] then
        extension[lower] = entry
      end
    end
  end

  local file = {}
  for name, def_id in pairs(decoded.fileNames or {}) do
    local entry = resolved_defs[def_id]
    if entry then
      file[name] = entry
      file[name:lower()] = file[name:lower()] or entry
    end
  end

  local filetype = {}
  for lang, def_id in pairs(decoded.languageIds or {}) do
    local entry = resolved_defs[def_id]
    if entry then
      local lower = lang:lower()
      filetype[lower] = entry
      for _, alias in ipairs(FILETYPE_ALIASES[lower] or {}) do
        filetype[alias] = filetype[alias] or entry
      end
    end
  end

  -- Hardware / HDL extensions frequently missing in general-purpose web themes:
  local hdl_entry = extension.sv or extension.v or filetype.verilog or { glyph = default_file.glyph, hl = "CinderIconCyan" }
  extension.v = extension.v or hdl_entry
  extension.vh = extension.vh or hdl_entry
  extension.sv = extension.sv or hdl_entry
  extension.svh = extension.svh or hdl_entry
  filetype.verilog = filetype.verilog or hdl_entry
  filetype.systemverilog = filetype.systemverilog or hdl_entry

  local rule_count = vim.tbl_count(extension) + vim.tbl_count(file) + vim.tbl_count(filetype)
  return {
    default = {
      file = default_file,
      extension = default_file,
      filetype = default_file,
      directory = default_dir,
      default = default_file,
    },
    extension = extension,
    file = file,
    filetype = filetype,
    directory = {},
  }, rule_count
end

-- Curated semantic lookup rules for stroke/outline icon fonts (`nonicons` and `codicons`).
local NONICONS_RULES = {
  default_file = { icon = "file", hl = "CinderIconGrey" },
  default_dir = { icon = "file-directory", hl = "CinderIconGrey" },
  filetype = {
    c = { "c", "CinderIconRed" },
    cpp = { "c-plusplus", "CinderIconBlue" },
    cs = { "c-sharp", "CinderIconPurple" },
    cuda = { "c-plusplus", "CinderIconGreen" },
    cmake = { "gear", "CinderIconCyan" },
    make = { "tools", "CinderIconOrange" },
    java = { "java", "CinderIconOrange" },
    kotlin = { "kotlin", "CinderIconPurple" },
    scala = { "scala", "CinderIconRed" },
    sbt = { "scala", "CinderIconRed" },
    lua = { "lua", "CinderIconCyan" },
    python = { "python", "CinderIconGreen" },
    rust = { "rust", "CinderIconOrange" },
    go = { "go", "CinderIconCyan" },
    ruby = { "ruby", "CinderIconRed" },
    php = { "php", "CinderIconPurple" },
    perl = { "perl", "CinderIconCyan" },
    r = { "r", "CinderIconBlue" },
    dart = { "dart", "CinderIconCyan" },
    swift = { "swift", "CinderIconOrange" },
    javascript = { "javascript", "CinderIconYellow" },
    typescript = { "typescript", "CinderIconBlue" },
    javascriptreact = { "react", "CinderIconCyan" },
    typescriptreact = { "react", "CinderIconCyan" },
    vue = { "vue", "CinderIconGreen" },
    svelte = { "svelte", "CinderIconRed" },
    angular = { "angular", "CinderIconRed" },
    html = { "html", "CinderIconOrange" },
    css = { "css", "CinderIconBlue" },
    graphql = { "graphql", "CinderIconRed" },
    json = { "json", "CinderIconPurple" },
    jsonc = { "json", "CinderIconPurple" },
    yaml = { "yaml", "CinderIconYellow" },
    toml = { "toml", "CinderIconPurple" },
    terraform = { "terraform", "CinderIconPurple" },
    markdown = { "markdown", "CinderIconGreen" },
    sh = { "terminal", "CinderIconGreen" },
    bash = { "terminal", "CinderIconGreen" },
    zsh = { "terminal", "CinderIconGreen" },
    dockerfile = { "container", "CinderIconCyan" },
    gitcommit = { "git-commit", "CinderIconOrange" },
    verilog = { "cpu", "CinderIconCyan" },
    systemverilog = { "cpu", "CinderIconCyan" },
    vim = { "vim", "CinderIconGreen" },
    sql = { "database", "CinderIconPurple" },
  },
  file = {
    ["Dockerfile"] = { "container", "CinderIconCyan" },
    ["docker-compose.yml"] = { "container", "CinderIconCyan" },
    ["docker-compose.yaml"] = { "container", "CinderIconCyan" },
    [".gitignore"] = { "git-branch", "CinderIconOrange" },
    [".gitattributes"] = { "git-branch", "CinderIconOrange" },
    ["Makefile"] = { "tools", "CinderIconOrange" },
    ["CMakeLists.txt"] = { "gear", "CinderIconCyan" },
    ["README.md"] = { "book", "CinderIconGreen" },
    ["LICENSE"] = { "law", "CinderIconYellow" },
    ["package.json"] = { "npm", "CinderIconRed" },
    ["yarn.lock"] = { "yarn", "CinderIconBlue" },
  },
}

local CODICONS_RULES = {
  default_file = { icon = "file", hl = "CinderIconGrey" },
  default_dir = { icon = "folder", hl = "CinderIconGrey" },
  filetype = {
    c = { "file-code", "CinderIconRed" },
    cpp = { "file-code", "CinderIconBlue" },
    cuda = { "file-code", "CinderIconGreen" },
    cmake = { "tools", "CinderIconCyan" },
    make = { "tools", "CinderIconOrange" },
    java = { "symbol-class", "CinderIconOrange" },
    scala = { "symbol-interface", "CinderIconRed" },
    sbt = { "package", "CinderIconRed" },
    lua = { "symbol-method", "CinderIconCyan" },
    python = { "symbol-namespace", "CinderIconGreen" },
    rust = { "gear", "CinderIconOrange" },
    go = { "symbol-module", "CinderIconCyan" },
    javascript = { "symbol-event", "CinderIconYellow" },
    typescript = { "symbol-parameter", "CinderIconBlue" },
    javascriptreact = { "symbol-event", "CinderIconCyan" },
    typescriptreact = { "symbol-parameter", "CinderIconCyan" },
    html = { "code", "CinderIconOrange" },
    css = { "symbol-color", "CinderIconBlue" },
    json = { "json", "CinderIconPurple" },
    jsonc = { "json", "CinderIconPurple" },
    yaml = { "settings-gear", "CinderIconYellow" },
    toml = { "settings-gear", "CinderIconPurple" },
    markdown = { "markdown", "CinderIconGreen" },
    sh = { "terminal-bash", "CinderIconGreen" },
    bash = { "terminal-bash", "CinderIconGreen" },
    zsh = { "terminal-bash", "CinderIconGreen" },
    dockerfile = { "vm", "CinderIconCyan" },
    gitcommit = { "git-commit", "CinderIconOrange" },
    verilog = { "chip", "CinderIconCyan" },
    systemverilog = { "chip", "CinderIconCyan" },
    vim = { "edit-code", "CinderIconGreen" },
    sql = { "database", "CinderIconPurple" },
  },
  file = {
    ["Dockerfile"] = { "vm", "CinderIconCyan" },
    [".gitignore"] = { "git-branch", "CinderIconOrange" },
    [".gitattributes"] = { "git-branch", "CinderIconOrange" },
    ["Makefile"] = { "tools", "CinderIconOrange" },
    ["CMakeLists.txt"] = { "tools", "CinderIconCyan" },
    ["README.md"] = { "book", "CinderIconGreen" },
    ["LICENSE"] = { "law", "CinderIconYellow" },
    ["package.json"] = { "package", "CinderIconRed" },
  },
}

local EXT_TO_FT = {
  c = "c",
  h = "c",
  cpp = "cpp",
  cc = "cpp",
  cxx = "cpp",
  hpp = "cpp",
  hh = "cpp",
  cu = "cuda",
  cmake = "cmake",
  mk = "make",
  java = "java",
  scala = "scala",
  sc = "scala",
  sbt = "sbt",
  lua = "lua",
  py = "python",
  rs = "rust",
  go = "go",
  js = "javascript",
  mjs = "javascript",
  cjs = "javascript",
  ts = "typescript",
  mts = "typescript",
  jsx = "javascriptreact",
  tsx = "typescriptreact",
  vue = "vue",
  html = "html",
  css = "css",
  json = "json",
  jsonc = "jsonc",
  yml = "yaml",
  yaml = "yaml",
  toml = "toml",
  md = "markdown",
  sh = "sh",
  bash = "bash",
  zsh = "zsh",
  v = "verilog",
  vh = "verilog",
  sv = "systemverilog",
  svh = "systemverilog",
  sql = "sql",
  vim = "vim",
}

local function parse_map_codepoint(val)
  if type(val) == "number" then
    return val
  end
  if type(val) ~= "string" or val == "" then
    return nil
  end
  -- Explicit `\e001` or `0xf101` hex strings vs decimal string keys like `"60000"` in codicons.
  local explicit_hex = val:match("^\\+u?([0-9a-fA-F]+)$") or val:match("^0[xX]([0-9a-fA-F]+)$")
  if explicit_hex then
    return tonumber(explicit_hex, 16)
  end
  if val:match("^%d+$") then
    return tonumber(val, 10)
  end
  local bare_hex = val:match("^([0-9a-fA-F]+)$")
  if bare_hex then
    return tonumber(bare_hex, 16)
  end
  return nil
end

---@param pack CinderIcons.Pack
---@param decoded table
---@return table? opts_table, integer? count
local function compile_glyph_map(pack, decoded)
  local glyph_by_name = {}
  local first_valid_glyph = nil
  local min_cp = math.huge

  local function register_alias(icon_name, cp)
    if type(icon_name) ~= "string" or icon_name == "" then
      return
    end
    local glyph = cp and M.remap_glyph(pack, cp) or nil
    if not glyph then
      return
    end
    if cp < min_cp then
      min_cp = cp
      first_valid_glyph = glyph
    end
    local lower = icon_name:lower()
    glyph_by_name[icon_name] = glyph_by_name[icon_name] or glyph
    glyph_by_name[lower] = glyph_by_name[lower] or glyph
    -- Strip size suffixes such as `-16` / `-24` used by `ya2s/nonicons`.
    local unsized = lower:gsub("%-%d+$", "")
    if unsized ~= lower and unsized ~= "" then
      glyph_by_name[unsized] = glyph_by_name[unsized] or glyph
    end
  end

  for k, v in pairs(decoded) do
    if type(v) == "table" then
      -- `microsoft/vscode-codicons` mapping.json: `{ "60000": ["add", "plus"], ... }`
      local cp = parse_map_codepoint(k)
      for _, alias in ipairs(v) do
        register_alias(alias, cp)
      end
    elseif type(v) == "string" and tonumber(k, 10) ~= nil and parse_map_codepoint(v) == nil then
      -- `{ "60000": "add" }`
      register_alias(v, parse_map_codepoint(k))
    else
      -- `{ "lua-16": 61790 }` or `{ "lua": "\\f120" }`
      register_alias(k, parse_map_codepoint(v))
    end
  end

  local rules = pack.map_flavor == "codicons" and CODICONS_RULES or NONICONS_RULES
  local fallback_glyph = glyph_by_name[rules.default_file.icon]
    or glyph_by_name["file"]
    or first_valid_glyph
    or vim.fn.nr2char(pack.slot_start + 1)
  local dir_glyph = glyph_by_name[rules.default_dir.icon]
    or (rules.default_dir.fallback_icon and glyph_by_name[rules.default_dir.fallback_icon])
    or glyph_by_name["folder"]
    or glyph_by_name["file-directory"]
    or fallback_glyph

  local default_file = { glyph = fallback_glyph, hl = rules.default_file.hl }
  local default_dir = { glyph = dir_glyph, hl = rules.default_dir.hl }

  local function pick(spec)
    local g = glyph_by_name[spec[1]] or glyph_by_name[spec[1]:lower()] or fallback_glyph
    return { glyph = g, hl = spec[2] }
  end

  local filetype = {}
  for ft, spec in pairs(rules.filetype) do
    filetype[ft] = pick(spec)
  end

  local extension = {}
  for ext, ft in pairs(EXT_TO_FT) do
    if filetype[ft] then
      extension[ext] = filetype[ft]
    end
  end

  local file = {}
  for fname, spec in pairs(rules.file) do
    file[fname] = pick(spec)
  end

  local rule_count = vim.tbl_count(extension) + vim.tbl_count(file) + vim.tbl_count(filetype)
  return {
    default = {
      file = default_file,
      extension = default_file,
      filetype = default_file,
      directory = default_dir,
      default = default_file,
    },
    extension = extension,
    file = file,
    filetype = filetype,
    directory = {},
  }, rule_count
end

local function lua_quote(str)
  local out = { '"' }
  for i = 1, vim.fn.strchars(str) do
    local ch = vim.fn.strcharpart(str, i - 1, 1)
    local cp = vim.fn.char2nr(ch)
    if ch == "\\" or ch == '"' then
      out[#out + 1] = "\\" .. ch
    elseif ch == "\n" then
      out[#out + 1] = "\\n"
    elseif cp >= 0x20 and cp < 0x7F then
      out[#out + 1] = ch
    else
      out[#out + 1] = string.format("\\u{%X}", cp)
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

---Serialize a compiled `mini.icons` opts table into a deterministic Lua source file.
---@param opts_table table
---@param pack CinderIcons.Pack
---@return string
function M.serialize_opts(opts_table, pack)
  local lines = {
    string.format("-- Cached mini.icons table for %s (%s). Auto-generated by cinder-icons.", pack.label, pack.id),
    "return {",
    "  default = {",
  }
  for _, key in ipairs({ "file", "extension", "filetype", "directory", "default" }) do
    local item = opts_table.default[key]
    lines[#lines + 1] = string.format(
      "    %s = { glyph = %s, hl = %s },",
      key,
      lua_quote(item.glyph),
      lua_quote(item.hl)
    )
  end
  lines[#lines + 1] = "  },"

  for _, category in ipairs({ "extension", "file", "filetype", "directory" }) do
    lines[#lines + 1] = string.format("  %s = {", category)
    local tbl = opts_table[category] or {}
    local keys = vim.tbl_keys(tbl)
    table.sort(keys)
    for _, key in ipairs(keys) do
      local item = tbl[key]
      lines[#lines + 1] = string.format(
        "    [%s] = { glyph = %s, hl = %s },",
        lua_quote(key),
        lua_quote(item.glyph),
        lua_quote(item.hl)
      )
    end
    lines[#lines + 1] = "  },"
  end

  lines[#lines + 1] = "}"
  lines[#lines + 1] = ""
  return table.concat(lines, "\n")
end

---Enrich `extension` and `file` tables using Neovim's `vim.filetype.match`
---so languages declared only under `languageIds` (like `.lua` -> `lua` in VS Code Seti)
---and special filenames in `mini.icons` (like `init.lua`) get their proper language icon
---instead of falling back to the generic file icon.
---@param opts_table table
local function enrich_with_filetype_matches(opts_table)
  local function by_ft(ft)
    return ft and opts_table.filetype[ft:lower()] or nil
  end

  local function by_ext(ext)
    ext = ext:lower()
    if opts_table.extension[ext] then
      return opts_table.extension[ext]
    end
    local ft = vim.filetype.match({ filename = "sample." .. ext })
    return by_ft(ft)
  end

  local function by_file(name)
    local direct = opts_table.file[name] or opts_table.file[name:lower()]
    if direct then
      return direct
    end
    local ft = vim.filetype.match({ filename = name })
    local from_ft = by_ft(ft)
    if from_ft then
      return from_ft
    end
    local ext = name:match("%.([^./]+)$")
    return ext and by_ext(ext) or nil
  end

  for ext, ft in pairs(EXT_TO_FT) do
    opts_table.extension[ext] = opts_table.extension[ext] or by_ft(ft) or by_ext(ext)
  end

  local common_files = {
    "init.lua",
    "CMakeLists.txt",
    "Makefile",
    "GNUmakefile",
    "Dockerfile",
    "build.sbt",
    "build.sc",
    "build.gradle",
    "build.gradle.kts",
    "settings.gradle",
    "settings.gradle.kts",
    ".gitignore",
    ".bashrc",
    ".zshrc",
  }
  for _, fname in ipairs(common_files) do
    local resolved = by_file(fname)
    if resolved then
      opts_table.file[fname] = resolved
    end
  end

  local ok_mini, mini = pcall(require, "mini.icons")
  if ok_mini then
    for _, ext in ipairs(mini.list("extension")) do
      local resolved = by_ext(ext)
      if resolved then
        opts_table.extension[ext] = resolved
      end
    end
    for _, fname in ipairs(mini.list("file")) do
      local resolved = by_file(fname)
      if resolved then
        opts_table.file[fname] = resolved
      end
    end
  end
end

---Extract `codepoints: { 'name': 0xf101, ... }` from JS config files such as `.fantasticonrc.js`.
---@param raw string
---@return table?
function M.parse_js_codepoints(raw)
  local body = raw:match("codepoints%s*:%s*(%b{})") or raw
  local map = {}
  local count = 0
  for key, hex in body:gmatch("['\"]?([%w_%-%+%.]+)['\"]?%s*:%s*(0x[0-9a-fA-F]+)") do
    map[key] = tonumber(hex, 16)
    count = count + 1
  end
  for key, dec in body:gmatch("['\"]?([%w_%-%+%.]+)['\"]?%s*:%s*(%d+)") do
    if map[key] == nil then
      map[key] = tonumber(dec, 10)
      count = count + 1
    end
  end
  return count > 0 and map or nil
end

---Compile raw upstream JSON/JSONC/JS string for `pack` into `{ opts, lua_source, rule_count }`.
---@param pack CinderIcons.Pack
---@param raw_json string
---@return table? result, string? err
function M.compile(pack, raw_json)
  if type(raw_json) ~= "string" or raw_json == "" then
    return nil, "empty JSON payload"
  end
  local ok, decoded = pcall(vim.json.decode, M.strip_jsonc(raw_json))
  if (not ok or type(decoded) ~= "table") and pack.kind == "glyph_map" then
    decoded = M.parse_js_codepoints(raw_json)
    ok = decoded ~= nil
  end
  if not ok or type(decoded) ~= "table" then
    return nil, "invalid JSON for " .. pack.id .. ": " .. tostring(decoded)
  end

  local opts_table
  if pack.kind == "vscode_theme" then
    opts_table = compile_vscode_theme(pack, decoded)
  elseif pack.kind == "glyph_map" then
    opts_table = compile_glyph_map(pack, decoded)
  else
    return nil, "pack " .. pack.id .. " does not require compilation"
  end

  enrich_with_filetype_matches(opts_table)
  local rule_count = vim.tbl_count(opts_table.extension)
    + vim.tbl_count(opts_table.file)
    + vim.tbl_count(opts_table.filetype)

  return {
    opts = opts_table,
    lua_source = M.serialize_opts(opts_table, pack),
    rule_count = rule_count,
  }, nil
end

return M
