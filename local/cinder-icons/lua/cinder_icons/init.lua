-- cinder-icons: Open-source icon pack downloader, palette engine and Mason-style manager.

local installer = require("cinder_icons.installer")
local palettes = require("cinder_icons.palettes")
local registry = require("cinder_icons.registry")

local uv = vim.uv or vim.loop

local M = {}

local state = {
  configured = false,
  defaults = {
    pack = "seti",
    palette = "ristretto",
    fallback = "nerd",
  },
  pack = "seti",
  active_pack = "nerd",
  palette = "ristretto",
  fallback = "nerd",
  filled_cache = {},
}

local function non_empty(val)
  return (type(val) == "string" and val ~= "") and val or nil
end

local function read_persisted_state()
  local path = installer.state_file()
  if not uv.fs_stat(path) then
    return {}
  end
  local ok_r, lines = pcall(vim.fn.readfile, path)
  if not ok_r or not lines then
    return {}
  end
  local ok_j, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  if ok_j and type(data) == "table" then
    return data
  end
  return {}
end

local function write_persisted_state(tbl)
  local ok_j, encoded = pcall(vim.json.encode, tbl)
  if ok_j then
    installer.write_atomic(installer.state_file(), encoded .. "\n")
  end
end

local function nerd_curated_opts()
  -- Understated grey outline folder & file from Codicons (built into Nerd Fonts v3),
  -- while letting `mini.icons` provide language icons tinted with our 8-color palette.
  local grey_dir = { glyph = "\u{ea83}", hl = "CinderIconGrey" }
  local grey_file = { glyph = "\u{ea7b}", hl = "CinderIconGrey" }
  return {
    style = "glyph",
    default = {
      directory = grey_dir,
      file = grey_file,
    },
    directory = {
      [".git"] = grey_dir,
      [".github"] = grey_dir,
      ["src"] = grey_dir,
      ["lua"] = grey_dir,
      ["doc"] = grey_dir,
      ["docs"] = grey_dir,
      ["test"] = grey_dir,
      ["tests"] = grey_dir,
      ["config"] = grey_dir,
      ["scripts"] = grey_dir,
      ["local"] = grey_dir,
    },
  }
end

---Fill any keys known to `mini.icons` that are absent in `raw_opts` so Nerd Font
---glyphs do not mix into custom PUA icon packs. Memoized per pack id.
---@param pack_id string
---@param raw_opts table
---@param mini table
---@return table
local function build_complete_mini_opts(pack_id, raw_opts, mini)
  if state.filled_cache[pack_id] then
    return state.filled_cache[pack_id]
  end

  local opts = vim.deepcopy(raw_opts)
  opts.style = "glyph"

  local function by_ft(ft)
    return ft and opts.filetype[ft:lower()] or nil
  end

  local function by_ext(ext)
    ext = ext:lower()
    return opts.extension[ext] or by_ft(vim.filetype.match({ filename = "sample." .. ext }))
  end

  local function by_file(name)
    local ext = name:match("%.([^./]+)$")
    return opts.file[name]
      or opts.file[name:lower()]
      or by_ft(vim.filetype.match({ filename = name }))
      or (ext and by_ext(ext))
  end

  local function fill(category, resolver, fallback)
    local entries = {}
    for _, name in ipairs(mini.list(category)) do
      entries[name] = (resolver and resolver(name)) or opts[category][name] or opts[category][name:lower()] or fallback
    end
    for name, val in pairs(opts[category] or {}) do
      entries[name] = val
    end
    opts[category] = entries
  end

  fill("directory", nil, opts.default.directory)
  fill("filetype", by_ft, opts.default.file)
  fill("extension", by_ext, opts.default.file)
  fill("file", by_file, opts.default.file)

  state.filled_cache[pack_id] = opts
  return opts
end

---Resolve the effective pack (falling back cleanly to `state.fallback` when a remote
---pack has not been cached yet, so startup never displays missing-glyph tofu).
---@return string effective_pack_id, table mini_opts
function M.resolve_mini_opts()
  local wanted = state.pack
  local pack = registry.get(wanted)
  if not pack then
    wanted = state.fallback
    pack = registry.get(wanted) or registry.PACKS.nerd
  end

  if pack.kind == "ascii" then
    state.active_pack = "ascii"
    return "ascii", { style = "ascii" }
  end

  if pack.kind == "builtin" then
    state.active_pack = "nerd"
    return "nerd", nerd_curated_opts()
  end

  local cached = installer.load_cached(wanted)
  if not cached then
    state.active_pack = state.fallback
    if state.fallback == "ascii" then
      return "ascii", { style = "ascii" }
    end
    return "nerd", nerd_curated_opts()
  end

  state.active_pack = wanted
  local ok_mini, mini = pcall(require, "mini.icons")
  if ok_mini then
    return wanted, build_complete_mini_opts(wanted, cached, mini)
  end
  return wanted, vim.tbl_extend("force", { style = "glyph" }, cached)
end

---Apply both palette highlight groups and `mini.icons` configuration immediately.
function M.apply()
  palettes.apply(state.palette)
  local _, mini_opts = M.resolve_mini_opts()
  local ok_mini, mini = pcall(require, "mini.icons")
  if ok_mini then
    mini.setup(mini_opts)
    mini.mock_nvim_web_devicons()
  end
  pcall(vim.cmd, "redraw")
end

function M.get_configured_pack()
  return state.pack
end

function M.get_active_pack()
  return state.active_pack
end

function M.get_palette()
  return state.palette
end

---@param pack_id string
---@param opts? { persist?: boolean, silent?: boolean }
function M.use_pack(pack_id, opts)
  opts = opts or {}
  if not registry.get(pack_id) then
    vim.notify("Unknown icon pack: " .. tostring(pack_id), vim.log.levels.ERROR)
    return false
  end
  state.pack = pack_id
  state.filled_cache[pack_id] = nil
  if opts.persist then
    local saved = read_persisted_state()
    saved.pack = pack_id
    write_persisted_state(saved)
  end
  M.apply()
  if not opts.silent then
    if state.active_pack ~= pack_id then
      vim.notify(
        string.format("cinder-icons: %s not cached yet (using %s fallback; run :CinderIcons install %s)", pack_id, state.active_pack, pack_id),
        vim.log.levels.WARN
      )
    else
      vim.notify("cinder-icons pack: " .. pack_id, vim.log.levels.INFO)
    end
  end
  return true
end

---@param palette_id string
---@param opts? { persist?: boolean, silent?: boolean }
function M.use_palette(palette_id, opts)
  opts = opts or {}
  if not palettes.PALETTES[palette_id] then
    vim.notify("Unknown icon palette: " .. tostring(palette_id), vim.log.levels.ERROR)
    return false
  end
  state.palette = palette_id
  if opts.persist then
    local saved = read_persisted_state()
    saved.palette = palette_id
    write_persisted_state(saved)
  end
  palettes.apply(state.palette)
  pcall(vim.cmd, "redraw")
  if not opts.silent then
    vim.notify("cinder-icons palette: " .. palette_id, vim.log.levels.INFO)
  end
  return true
end

function M.reset_persisted_state()
  local path = installer.state_file()
  if uv.fs_stat(path) then
    pcall(uv.fs_unlink, path)
  end
  state.pack = state.defaults.pack
  state.palette = state.defaults.palette
  M.apply()
end

function M.open_ui()
  return require("cinder_icons.ui").open(M)
end

function M.select_pack_prompt()
  local items = registry.ORDER
  vim.ui.select(items, {
    prompt = "Select icon pack: ",
    format_item = function(id)
      local p = registry.get(id)
      local st = installer.status(id)
      local tag = st.builtin and "built-in" or (st.cached and "cached" or "not installed")
      local cur = id == state.active_pack and " (active)" or ""
      return string.format("%-10s [%s] — %s%s", id, tag, p and p.desc or "", cur)
    end,
  }, function(choice)
    if choice then
      M.use_pack(choice, { persist = true })
    end
  end)
end

function M.select_palette_prompt()
  vim.ui.select(palettes.ORDER, {
    prompt = "Select icon color palette: ",
    format_item = function(id)
      local def = palettes.PALETTES[id]
      local cur = id == state.palette and " (active)" or ""
      return string.format("%-12s — %s%s", id, def and def.desc or "", cur)
    end,
  }, function(choice)
    if choice then
      M.use_palette(choice, { persist = true })
    end
  end)
end

---Install one or `"all"` remote icon packs from CLI/command.
---@param target? string
---@param opts? { fonts?: boolean, sync_timeout_ms?: integer }
function M.install(target, opts)
  opts = opts or {}
  local targets = {}
  if not target or target == "" or target == "all" then
    for _, pack in ipairs(registry.list()) do
      if registry.is_remote(pack) then
        targets[#targets + 1] = pack.id
      end
    end
  else
    targets[#targets + 1] = target
  end

  local pending = #targets
  local any_failed = false
  for _, id in ipairs(targets) do
    installer.install(id, opts, function(msg)
      vim.notify("[cinder-icons] " .. msg, vim.log.levels.INFO)
    end, function(ok, msg)
      pending = pending - 1
      if not ok then
        any_failed = true
      end
      vim.notify("[cinder-icons] " .. msg, ok and vim.log.levels.INFO or vim.log.levels.ERROR)
      state.filled_cache[id] = nil
      if ok and id == state.pack then
        M.apply()
      end
    end)
  end

  if opts.sync_timeout_ms then
    vim.wait(opts.sync_timeout_ms, function()
      return pending == 0
    end, 50)
    return not any_failed
  end
  return true
end

local function define_commands()
  if vim.fn.exists(":CinderIcons") == 2 then
    return
  end

  local subcommands = {
    "ui",
    "select",
    "palette",
    "install",
    "install-fonts",
    "uninstall",
    "status",
    "ghostty-config",
    "reset",
  }

  vim.api.nvim_create_user_command("CinderIcons", function(cmd)
    local fargs = cmd.fargs or {}
    local sub = fargs[1] or "ui"
    if sub == "ui" then
      M.open_ui()
    elseif sub == "select" then
      if fargs[2] then
        M.use_pack(fargs[2], { persist = true })
      else
        M.select_pack_prompt()
      end
    elseif sub == "palette" then
      if fargs[2] then
        M.use_palette(fargs[2], { persist = true })
      else
        M.select_palette_prompt()
      end
    elseif sub == "install" then
      M.install(fargs[2] or state.pack, { fonts = false })
    elseif sub == "install-fonts" then
      M.install(fargs[2] or state.pack, { fonts = true })
    elseif sub == "uninstall" then
      if not fargs[2] then
        vim.notify("Usage: :CinderIcons uninstall <pack>", vim.log.levels.ERROR)
        return
      end
      local ok, msg = installer.uninstall(fargs[2])
      state.filled_cache[fargs[2]] = nil
      M.apply()
      vim.notify(msg, ok and vim.log.levels.INFO or vim.log.levels.ERROR)
    elseif sub == "status" then
      local lines = {
        string.format("Configured pack: %s  (active: %s)", state.pack, state.active_pack),
        string.format("Active palette:  %s", state.palette),
      }
      for _, p in ipairs(registry.list()) do
        local st = installer.status(p.id)
        lines[#lines + 1] = string.format(
          "  %-10s  builtin=%-5s cached=%-5s ttf=%-5s",
          p.id,
          tostring(st.builtin),
          tostring(st.cached),
          tostring(st.has_font)
        )
      end
      vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO)
    elseif sub == "ghostty-config" then
      local snippet = registry.ghostty_snippet(fargs[2])
      pcall(vim.fn.setreg, "+", snippet)
      vim.fn.setreg('"', snippet)
      vim.notify(snippet .. "\n(Copied to clipboard)", vim.log.levels.INFO)
    elseif sub == "reset" then
      M.reset_persisted_state()
      vim.notify("cinder-icons: reset to defaults", vim.log.levels.INFO)
    else
      vim.notify("Unknown :CinderIcons subcommand: " .. tostring(sub), vim.log.levels.ERROR)
    end
  end, {
    nargs = "*",
    desc = "Manage open-source icon packs and palettes",
    complete = function(arglead, cmdline, cursorpos)
      local parts = vim.split(cmdline:sub(1, cursorpos), "%s+", { trimempty = true })
      local trailing = cmdline:sub(1, cursorpos):match("%s$") ~= nil
      if #parts == 1 or (#parts == 2 and not trailing) then
        return vim.tbl_filter(function(s)
          return vim.startswith(s, arglead)
        end, subcommands)
      end
      local sub = parts[2]
      if sub == "select" or sub == "install" or sub == "install-fonts" or sub == "uninstall" or sub == "ghostty-config" then
        local choices = vim.deepcopy(registry.ORDER)
        if sub == "install" or sub == "install-fonts" then
          choices[#choices + 1] = "all"
        end
        return vim.tbl_filter(function(s)
          return vim.startswith(s, arglead)
        end, choices)
      elseif sub == "palette" then
        return vim.tbl_filter(function(s)
          return vim.startswith(s, arglead)
        end, palettes.ORDER)
      end
      return {}
    end,
  })
end

---@param opts? { pack?: string, palette?: string, fallback?: string }
function M.setup(opts)
  opts = opts or {}
  state.defaults = {
    pack = opts.pack or state.defaults.pack,
    palette = opts.palette or state.defaults.palette,
    fallback = opts.fallback or state.defaults.fallback,
  }
  state.fallback = state.defaults.fallback

  local saved = read_persisted_state()
  -- Priority: SSH session env override > UI persisted choice > config opts default.
  state.pack = non_empty(vim.env.LC_NVIM_ICONS) or saved.pack or state.defaults.pack
  state.palette = non_empty(vim.env.LC_NVIM_ICON_PALETTE) or saved.palette or state.defaults.palette

  local group = vim.api.nvim_create_augroup("CinderIconsHighlights", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      palettes.apply(state.palette)
    end,
  })

  define_commands()
  M.apply()
  state.configured = true
  return M
end

define_commands()

return M
