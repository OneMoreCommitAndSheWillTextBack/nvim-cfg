-- Mason-style floating manager UI for cinder-icons, built on `cinder_ui`.

local installer = require("cinder_icons.installer")
local palettes = require("cinder_icons.palettes")
local registry = require("cinder_icons.registry")

local M = {}

local SAMPLE_FILES = {
  { label = "src/", category = "directory", name = "src" },
  { label = "init.lua", category = "file", name = "init.lua", ext = "lua", ft = "lua" },
  { label = "main.cpp", category = "file", name = "main.cpp", ext = "cpp", ft = "cpp" },
  { label = "alu.sv", category = "file", name = "alu.sv", ext = "sv", ft = "systemverilog" },
  { label = "Core.scala", category = "file", name = "Core.scala", ext = "scala", ft = "scala" },
  { label = "App.java", category = "file", name = "App.java", ext = "java", ft = "java" },
  { label = "CMakeLists.txt", category = "file", name = "CMakeLists.txt", ext = "txt", ft = "cmake" },
  { label = "Dockerfile", category = "file", name = "Dockerfile", ft = "dockerfile" },
}

local function ensure_ui_highlights()
  vim.api.nvim_set_hl(0, "CinderIconsActive", { link = "DiagnosticOk", default = true })
  vim.api.nvim_set_hl(0, "CinderIconsWarn", { link = "DiagnosticWarn", default = true })
  vim.api.nvim_set_hl(0, "CinderIconsMuted", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "CinderIconsHeading", { link = "Title", default = true })
  vim.api.nvim_set_hl(0, "CinderIconsKey", { link = "Special", default = true })
  palettes.ensure_preview_highlights()
end

local function pad_right(str, width)
  local w = vim.fn.strdisplaywidth(str)
  if w >= width then
    return str
  end
  return str .. string.rep(" ", width - w)
end

local function resolve_sample_glyph(api, pack_id, palette_id, sample)
  local pack = registry.get(pack_id)
  if not pack then
    return "?", "CinderIconsMuted"
  end

  local function remap_hl(hl)
    local role = type(hl) == "string" and hl:match("^CinderIcon(%w+)$") or nil
    if role then
      return palettes.preview_group_name(palette_id, role)
    end
    return hl or palettes.preview_group_name(palette_id, "Grey")
  end

  if pack.kind == "ascii" then
    local g = sample.category == "directory" and "+" or "#"
    return g, palettes.preview_group_name(palette_id, "Grey")
  end

  if pack.kind == "builtin" then
    if sample.category == "directory" then
      return "\u{ea83}", palettes.preview_group_name(palette_id, "Grey")
    end
    local ok_mini, mini = pcall(require, "mini.icons")
    if ok_mini and api.get_active_pack() == "nerd" then
      local g, hl = mini.get("file", sample.name)
      local role = type(hl) == "string" and hl:match("^MiniIcons(%w+)$") or nil
      if role == "Azure" then
        role = "Blue"
      end
      return g, palettes.preview_group_name(palette_id, role or "Cyan")
    end
    return "\u{ea7b}", palettes.preview_group_name(palette_id, "Cyan")
  end

  local cached = installer.load_cached(pack_id)
  if not cached then
    return "◌", "CinderIconsMuted"
  end
  if sample.category == "directory" then
    local d = (cached.directory and cached.directory[sample.name]) or cached.default.directory
    return d.glyph, remap_hl(d.hl)
  end
  local entry = (cached.file and cached.file[sample.name])
    or (sample.ext and cached.extension and cached.extension[sample.ext])
    or (sample.ft and cached.filetype and cached.filetype[sample.ft])
    or cached.default.file
  return entry.glyph, remap_hl(entry.hl)
end

---Build the card tree and state controller (exposed for both interactive App and headless tests).
---@param api table `cinder_icons` public module
---@return table controller
function M.create_controller(api)
  local ui = require("cinder_ui")
  ui.setup()
  ensure_ui_highlights()

  local packs = registry.list()
  local palette_ids = palettes.ORDER

  local pack_cursor = 1
  for idx, p in ipairs(packs) do
    if p.id == api.get_configured_pack() then
      pack_cursor = idx
      break
    end
  end

  local palette_cursor = 1
  for idx, pid in ipairs(palette_ids) do
    if pid == api.get_palette() then
      palette_cursor = idx
      break
    end
  end

  local state = {
    focus = "packs",
    packs = { cursor = pack_cursor, top = 0 },
    palettes = { cursor = palette_cursor, top = 0 },
    logs = {
      {
        { text = "› ", hl = "CinderIconsKey" },
        { text = "<CR> apply · i install cache (SSH safe) · I install cache+TTF · U update all · y yank Ghostty config · ? help" },
      },
    },
  }

  local ctrl = { state = state, app = nil }

  function ctrl.log(msg, hl)
    state.logs[#state.logs + 1] = {
      { text = "› ", hl = hl or "CinderIconsKey" },
      { text = msg, hl = hl },
    }
    while #state.logs > 6 do
      table.remove(state.logs, 1)
    end
    ctrl.refresh()
  end

  function ctrl.selected_pack()
    return packs[state.packs.cursor] or packs[1]
  end

  function ctrl.selected_palette()
    return palette_ids[state.palettes.cursor] or palette_ids[1]
  end

  local function pack_rows()
    local rows = {}
    local active_id = api.get_active_pack()
    local configured_id = api.get_configured_pack()

    for _, pack in ipairs(packs) do
      local st = installer.status(pack.id)
      local marker = "  "
      local marker_hl = "CinderIconsMuted"
      if pack.id == active_id then
        marker = "● "
        marker_hl = "CinderIconsActive"
      elseif pack.id == configured_id then
        marker = "◌ "
        marker_hl = "CinderIconsWarn"
      end

      local badge, badge_hl
      if st.installing then
        badge, badge_hl = "[installing…]", "CinderIconsWarn"
      elseif st.builtin then
        badge, badge_hl = "[built-in]", "CinderIconsMuted"
      elseif st.cached and st.has_font then
        badge, badge_hl = "[ready+ttf]", "CinderIconsActive"
      elseif st.cached then
        badge, badge_hl = "[cache]", "CinderIconsKey"
      else
        badge, badge_hl = "[not inst.]", "CinderIconsMuted"
      end

      rows[#rows + 1] = {
        segments = {
          { text = marker, hl = marker_hl },
          { text = pad_right(pack.id, 10) },
          { text = " " .. badge, hl = badge_hl },
        },
      }
    end
    return rows
  end

  local function palette_rows()
    local rows = {}
    local cur_pal = api.get_palette()
    for _, pid in ipairs(palette_ids) do
      local is_cur = pid == cur_pal
      local segs = {
        { text = is_cur and "● " or "  ", hl = is_cur and "CinderIconsActive" or "CinderIconsMuted" },
        { text = pad_right(pid, 12) },
      }
      for _, role in ipairs({ "Red", "Yellow", "Green", "Cyan", "Purple" }) do
        segs[#segs + 1] = { text = "● ", hl = palettes.preview_group_name(pid, role) }
      end
      rows[#rows + 1] = { segments = segs }
    end
    return rows
  end

  local function inspector_lines()
    local pack = ctrl.selected_pack()
    local pal_id = ctrl.selected_palette()
    local pal_def = palettes.PALETTES[pal_id] or palettes.PALETTES.ristretto
    local st = installer.status(pack.id)
    local active_id = api.get_active_pack()
    local configured_id = api.get_configured_pack()

    local status_text
    local status_hl
    if st.installing then
      status_text, status_hl = "Installing...", "CinderIconsWarn"
    elseif st.builtin then
      status_text, status_hl = "Built-in (zero download required)", "CinderIconsActive"
    elseif st.cached and st.has_font then
      status_text, status_hl = "Installed (Lua cache + local TTF font)", "CinderIconsActive"
    elseif st.cached then
      status_text, status_hl = "Cache ready (SSH/remote mode; press I on local GUI machine for TTF)", "CinderIconsKey"
    else
      status_text, status_hl = "Not installed (press i for cache, I for cache + local TTF)", "CinderIconsWarn"
    end

    local lines = {
      {
        { text = pack.label, hl = "CinderIconsHeading" },
        { text = string.format("  (%s · %s)", pack.license, pack.repo or "local"), hl = "CinderIconsMuted" },
      },
      { { text = pack.desc, hl = "CinderIconsMuted" } },
      {
        { text = "Active: ", hl = "CinderIconsMuted" },
        {
          text = active_id == configured_id and active_id or string.format("%s (fallback from %s)", active_id, configured_id),
          hl = active_id == configured_id and "CinderIconsActive" or "CinderIconsWarn",
        },
        { text = "  │  Palette: ", hl = "CinderIconsMuted" },
        { text = api.get_palette(), hl = "CinderIconsKey" },
      },
      {
        { text = "Status: ", hl = "CinderIconsMuted" },
        { text = status_text, hl = status_hl },
      },
    }

    if registry.is_remote(pack) then
      lines[#lines + 1] = {
        { text = "Slot:   ", hl = "CinderIconsMuted" },
        {
          text = string.format("U+%04X–U+%04X  ·  Family: %s", pack.slot_start, pack.slot_end, pack.family),
          hl = "CinderIconsKey",
        },
      }
    end

    lines[#lines + 1] = ""
    lines[#lines + 1] = {
      { text = string.format("Palette Preview — %s", pal_def.label), hl = "CinderIconsHeading" },
      { text = "  (" .. pal_def.desc .. ")", hl = "CinderIconsMuted" },
    }

    local swatch_row_a = { { text = "  " } }
    for _, role in ipairs({ "Red", "Orange", "Yellow", "Green" }) do
      swatch_row_a[#swatch_row_a + 1] = { text = "██ ", hl = palettes.preview_group_name(pal_id, role) }
      swatch_row_a[#swatch_row_a + 1] = { text = pad_right(role, 8), hl = "CinderIconsMuted" }
    end
    lines[#lines + 1] = swatch_row_a

    local swatch_row_b = { { text = "  " } }
    for _, role in ipairs({ "Cyan", "Blue", "Purple", "Grey" }) do
      swatch_row_b[#swatch_row_b + 1] = { text = "██ ", hl = palettes.preview_group_name(pal_id, role) }
      swatch_row_b[#swatch_row_b + 1] = { text = pad_right(role, 8), hl = "CinderIconsMuted" }
    end
    lines[#lines + 1] = swatch_row_b

    lines[#lines + 1] = ""
    lines[#lines + 1] = {
      { text = string.format("Sample Glyphs (%s + %s):", pack.id, pal_id), hl = "CinderIconsHeading" },
    }
    if registry.is_remote(pack) and not st.cached then
      lines[#lines + 1] = {
        { text = "  (Install this pack with `i` or `I` to preview its actual remapped glyphs)", hl = "CinderIconsMuted" },
      }
    else
      for row_idx = 1, #SAMPLE_FILES, 2 do
        local line = { { text = "  " } }
        for col_offset = 0, 1 do
          local sample = SAMPLE_FILES[row_idx + col_offset]
          if sample then
            local g, g_hl = resolve_sample_glyph(api, pack.id, pal_id, sample)
            line[#line + 1] = { text = g .. " ", hl = g_hl }
            line[#line + 1] = { text = pad_right(sample.label, 18) }
          end
        end
        lines[#lines + 1] = line
      end
    end

    if registry.is_remote(pack) then
      lines[#lines + 1] = ""
      lines[#lines + 1] = {
        { text = "Terminal Config (press `y` for Ghostty, `Y` for Kitty):", hl = "CinderIconsHeading" },
      }
      lines[#lines + 1] = {
        {
          text = string.format("  font-codepoint-map = U+%04X-U+%04X=%s", pack.slot_start, pack.slot_end, pack.family),
          hl = "CinderIconsMuted",
        },
      }
    end

    return lines
  end

  ctrl.root = ui.card({
    title = " Cinder Icons Manager ",
    layout = "column",
    children = {
      ui.card({
        layout = "row",
        border = false,
        height = ui.flex(1, { min = 10 }),
        children = {
          ui.card({
            layout = "column",
            border = false,
            width = ui.flex(2, { min = 28, max = 38 }),
            children = {
              ui.card({
                id = "packs",
                tag = "1",
                title = "Icon Packs",
                height = ui.flex(3, { min = 5 }),
                body = ui.list({
                  get = function()
                    return { items = pack_rows(), cursor = state.packs.cursor, top = state.packs.top }
                  end,
                }),
              }),
              ui.card({
                id = "palettes",
                tag = "2",
                title = "Color Palettes",
                height = ui.flex(3, { min = 5 }),
                body = ui.list({
                  get = function()
                    return { items = palette_rows(), cursor = state.palettes.cursor, top = state.palettes.top }
                  end,
                }),
              }),
            },
          }),
          ui.card({
            id = "inspector",
            tag = "0",
            title = "Inspector & Live Preview",
            width = ui.flex(4, { min = 38 }),
            focusable = false,
            body = ui.text({ get = inspector_lines }),
          }),
        },
      }),
      ui.card({
        id = "log",
        title = "Activity Log",
        height = 6,
        focusable = false,
        body = ui.text({
          get = function()
            return state.logs
          end,
        }),
      }),
    },
  })

  function ctrl.refresh()
    if ctrl.app and ctrl.app.is_open then
      palettes.ensure_preview_highlights()
      ctrl.app:set_footer("  <Tab>/1/2 switch · <CR> apply · i cache · I cache+TTF · U all · X remove · y yank · q quit  ")
      ctrl.app:invalidate()
    end
  end

  return ctrl
end

local singleton_ctrl

---Open (or focus) the interactive Mason-style Cinder Icons Manager window.
---@param api table `cinder_icons` public module
function M.open(api)
  if singleton_ctrl and singleton_ctrl.app and singleton_ctrl.app.is_open then
    singleton_ctrl.refresh()
    return singleton_ctrl.app
  end

  local ui = require("cinder_ui")
  local ctrl = M.create_controller(api)
  local app = ui.App.new({ width = 0.86, height = 0.84, focus = ctrl.state.focus })
  ctrl.app = app
  singleton_ctrl = ctrl

  app:open(ctrl.root)
  ctrl.refresh()

  local function view_height(id)
    local p = app:placement(id)
    return p and math.max(1, p.inner.height) or 1
  end

  local function total_items(id)
    return id == "packs" and #registry.ORDER or #palettes.ORDER
  end

  local function move(delta, to_edge)
    local id = ctrl.state.focus
    local st = ctrl.state[id]
    local total = total_items(id)
    if not st or total == 0 then
      return
    end
    if to_edge == "top" then
      st.cursor = 1
    elseif to_edge == "bottom" then
      st.cursor = total
    else
      local step = (vim.v.count1 or 1) * delta
      st.cursor = math.max(1, math.min(total, st.cursor + step))
    end
    st.top = ui.ensure_visible(st.cursor, st.top, view_height(id), total)
    ctrl.refresh()
  end

  local function focus_panel(id)
    ctrl.state.focus = id
    app:focus(id)
    ctrl.refresh()
  end

  local function run_install(pack_id, with_fonts, activate_after)
    installer.install(pack_id, { fonts = with_fonts }, function(msg)
      ctrl.log(msg)
    end, function(ok, msg)
      ctrl.log(msg, ok and "CinderIconsActive" or "DiagnosticError")
      if ok and (activate_after or pack_id == api.get_configured_pack()) then
        api.use_pack(pack_id, { persist = true, silent = true })
      end
      ctrl.refresh()
    end)
    ctrl.refresh()
  end

  local function apply_current()
    if ctrl.state.focus == "palettes" then
      local pid = ctrl.selected_palette()
      api.use_palette(pid, { persist = true })
      ctrl.log("Applied color palette: " .. pid, "CinderIconsActive")
      return
    end

    local pack = ctrl.selected_pack()
    local st = installer.status(pack.id)
    if registry.is_remote(pack) and not st.cached then
      ctrl.log(pack.label .. " is not cached yet — installing mapping cache now...", "CinderIconsWarn")
      run_install(pack.id, false, true)
      return
    end
    api.use_pack(pack.id, { persist = true })
    ctrl.log("Activated icon pack: " .. pack.id, "CinderIconsActive")
  end

  local function map(lhs, rhs)
    vim.keymap.set("n", lhs, rhs, { buffer = app.buf, nowait = true, silent = true })
  end

  map("q", function()
    app:close()
  end)
  map("<Esc>", function()
    app:close()
  end)
  map("<Tab>", function()
    app:cycle(1)
    ctrl.state.focus = app.focused_id
    ctrl.refresh()
  end)
  map("<S-Tab>", function()
    app:cycle(-1)
    ctrl.state.focus = app.focused_id
    ctrl.refresh()
  end)
  map("1", function()
    focus_panel("packs")
  end)
  map("2", function()
    focus_panel("palettes")
  end)
  map("j", function()
    move(1)
  end)
  map("<Down>", function()
    move(1)
  end)
  map("k", function()
    move(-1)
  end)
  map("<Up>", function()
    move(-1)
  end)
  map("gg", function()
    move(0, "top")
  end)
  map("G", function()
    move(0, "bottom")
  end)
  map("<CR>", apply_current)

  map("i", function()
    local pack = ctrl.selected_pack()
    run_install(pack.id, false, false)
  end)

  map("I", function()
    local pack = ctrl.selected_pack()
    run_install(pack.id, true, false)
  end)

  map("U", function()
    for _, pack in ipairs(registry.list()) do
      if registry.is_remote(pack) then
        run_install(pack.id, false, false)
      end
    end
  end)

  map("X", function()
    local pack = ctrl.selected_pack()
    local ok, msg = installer.uninstall(pack.id)
    if ok and api.get_active_pack() == pack.id then
      api.apply()
    end
    ctrl.log(msg, ok and "CinderIconsWarn" or "DiagnosticError")
  end)

  map("y", function()
    local snippet = registry.ghostty_snippet()
    pcall(vim.fn.setreg, "+", snippet)
    vim.fn.setreg('"', snippet)
    ctrl.log("Copied Ghostty font-codepoint-map snippet to clipboard!", "CinderIconsActive")
  end)

  map("Y", function()
    local snippet = registry.kitty_snippet()
    pcall(vim.fn.setreg, "+", snippet)
    vim.fn.setreg('"', snippet)
    ctrl.log("Copied Kitty symbol_map snippet to clipboard!", "CinderIconsActive")
  end)

  map("R", function()
    api.reset_persisted_state()
    ctrl.log("Reset persisted UI overrides back to config defaults.", "CinderIconsKey")
  end)

  map("?", function()
    ctrl.log("Keys: 1/2/<Tab> panels · j/k/gg/G move · <CR> activate · i cache · I cache+TTF · U update all · X uninstall · y/Y copy font map · R reset")
  end)

  return app
end

return M
