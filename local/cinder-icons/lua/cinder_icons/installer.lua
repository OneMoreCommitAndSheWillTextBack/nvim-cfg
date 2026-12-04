-- Async downloader, cache manager and local font builder for cinder-icons.

local compiler = require("cinder_icons.compiler")
local registry = require("cinder_icons.registry")

local uv = vim.uv or vim.loop

local M = {}

---@type table<string, boolean>
local active_jobs = {}

function M.cache_dir()
  return vim.fn.stdpath("data") .. "/cinder-icons"
end

function M.state_file()
  return vim.fn.stdpath("state") .. "/cinder-icons/state.json"
end

function M.font_dir()
  local uname = uv.os_uname()
  if uname and uname.sysname == "Darwin" then
    return (vim.env.HOME or "~") .. "/Library/Fonts"
  end
  return (vim.env.HOME or "~") .. "/.local/share/fonts"
end

---@param pack_id string
---@return string
function M.cache_path(pack_id)
  return M.cache_dir() .. "/" .. pack_id .. ".lua"
end

---@param pack CinderIcons.Pack
---@return string?
function M.font_path(pack)
  if not pack or not pack.font_file then
    return nil
  end
  return M.font_dir() .. "/" .. pack.font_file
end

function M.font_script_path()
  return vim.fn.stdpath("config") .. "/scripts/icons-font.py"
end

function M.is_installing(pack_id)
  return active_jobs[pack_id] == true
end

---@param pack_id string
---@return { builtin: boolean, cached: boolean, has_font: boolean, installing: boolean }
function M.status(pack_id)
  local pack = registry.get(pack_id)
  if not pack then
    return { builtin = false, cached = false, has_font = false, installing = false }
  end
  if not registry.is_remote(pack) then
    return { builtin = true, cached = true, has_font = true, installing = false }
  end
  local cached = uv.fs_stat(M.cache_path(pack_id)) ~= nil
  local fpath = M.font_path(pack)
  local has_font = fpath ~= nil and uv.fs_stat(fpath) ~= nil
  return {
    builtin = false,
    cached = cached,
    has_font = has_font,
    installing = M.is_installing(pack_id),
  }
end

---@param path string
---@param content string
---@return boolean, string?
function M.write_atomic(path, content)
  local dir = vim.fs.dirname(path)
  vim.fn.mkdir(dir, "p")
  local tmp = string.format("%s.%d.tmp", path, uv.hrtime())
  local fd, open_err = uv.fs_open(tmp, "w", 420)
  if not fd then
    return false, tostring(open_err)
  end
  local ok_w, write_err = uv.fs_write(fd, content, 0)
  uv.fs_close(fd)
  if not ok_w then
    pcall(uv.fs_unlink, tmp)
    return false, tostring(write_err)
  end
  local ok_r, rename_err = uv.fs_rename(tmp, path)
  if not ok_r then
    pcall(uv.fs_unlink, tmp)
    return false, tostring(rename_err)
  end
  return true, nil
end

---@param pack_id string
---@return table? opts_table
function M.load_cached(pack_id)
  local path = M.cache_path(pack_id)
  if not uv.fs_stat(path) then
    return nil
  end
  local ok, data = pcall(dofile, path)
  if ok and type(data) == "table" and type(data.default) == "table" then
    return data
  end
  return nil
end

local function fetch_urls_async(urls, index, cb)
  if index > #urls then
    cb(nil, "all upstream URLs failed")
    return
  end
  local url = urls[index]
  if uv.fs_stat(url) then
    local ok, lines = pcall(vim.fn.readfile, url)
    if ok then
      cb(table.concat(lines, "\n"), nil)
      return
    end
  end
  if vim.fn.executable("curl") ~= 1 then
    cb(nil, "`curl` executable not found in PATH")
    return
  end
  vim.system(
    { "curl", "-fsSL", "--connect-timeout", "10", "--max-time", "30", url },
    { text = true },
    vim.schedule_wrap(function(res)
      if res.code == 0 and res.stdout and res.stdout ~= "" then
        cb(res.stdout, nil)
      elseif index < #urls then
        fetch_urls_async(urls, index + 1, cb)
      else
        local detail = (res.stderr and res.stderr ~= "") and res.stderr:gsub("%s+$", "") or ("exit " .. res.code)
        cb(nil, string.format("failed to fetch %s (%s)", url, detail))
      end
    end)
  )
end

local function install_font_async(pack, opts, cb)
  if vim.fn.executable("python3") ~= 1 then
    cb(false, "`python3` not found — skipped local .ttf build")
    return
  end
  local script = M.font_script_path()
  if not uv.fs_stat(script) then
    cb(false, "font builder script missing: " .. script)
    return
  end

  local out_path = opts.font_out or M.font_path(pack)
  local cmd = {
    "python3",
    "-B",
    script,
    "--family",
    pack.family,
    "--orig-start",
    string.format("0x%X", pack.orig_start),
    "--orig-end",
    string.format("0x%X", pack.orig_end),
    "--slot-start",
    string.format("0x%X", pack.slot_start),
    "--out",
    out_path,
  }
  for _, src in ipairs(pack.font_urls or {}) do
    cmd[#cmd + 1] = "--source"
    cmd[#cmd + 1] = src
  end
  if opts.no_fc_cache then
    cmd[#cmd + 1] = "--no-fc-cache"
  end

  vim.system(
    cmd,
    { text = true },
    vim.schedule_wrap(function(res)
      if res.code == 0 then
        cb(true, (res.stdout or ""):gsub("%s+$", ""))
      else
        cb(false, (res.stderr or res.stdout or "font build failed"):gsub("%s+$", ""))
      end
    end)
  )
end

---Install or update an open-source icon pack asynchronously.
---@param pack_id string
---@param opts? { fonts?: boolean, font_out?: string, no_fc_cache?: boolean }
---@param on_progress? fun(msg: string)
---@param on_done? fun(ok: boolean, msg: string)
function M.install(pack_id, opts, on_progress, on_done)
  opts = opts or {}
  local emit = on_progress or function() end
  local finish = on_done or function() end

  local pack = registry.get(pack_id)
  if not pack then
    finish(false, "unknown icon pack: " .. tostring(pack_id))
    return
  end
  if not registry.is_remote(pack) then
    finish(true, pack.label .. " is built-in (no download required)")
    return
  end
  if active_jobs[pack_id] then
    finish(false, pack.label .. " is already installing")
    return
  end

  active_jobs[pack_id] = true
  emit(string.format("Fetching %s manifest from %s...", pack.label, pack.repo or pack_id))

  fetch_urls_async(pack.json_urls or {}, 1, function(raw_json, fetch_err)
    if not raw_json then
      active_jobs[pack_id] = false
      finish(false, fetch_err or "download failed")
      return
    end

    local compiled, comp_err = compiler.compile(pack, raw_json)
    if not compiled then
      active_jobs[pack_id] = false
      finish(false, comp_err or "compile failed")
      return
    end

    local out_lua = M.cache_path(pack_id)
    local ok_w, write_err = M.write_atomic(out_lua, compiled.lua_source)
    if not ok_w then
      active_jobs[pack_id] = false
      finish(false, "failed to write cache: " .. tostring(write_err))
      return
    end

    emit(string.format("Cached %s (%d rules) -> %s", pack.id, compiled.rule_count, vim.fn.fnamemodify(out_lua, ":~")))

    if not opts.fonts then
      active_jobs[pack_id] = false
      finish(true, string.format("Installed %s mapping cache (%d rules)", pack.label, compiled.rule_count))
      return
    end

    emit(string.format("Building %s font -> %s...", pack.family, pack.font_file))
    install_font_async(pack, opts, function(font_ok, font_msg)
      active_jobs[pack_id] = false
      if not font_ok then
        finish(false, string.format("Cache saved, but TTF build failed: %s", font_msg))
        return
      end
      finish(true, string.format("Installed %s (cache + TTF %s)", pack.label, pack.font_file))
    end)
  end)
end

---Remove cached Lua table and local TTF font for `pack_id`.
---@param pack_id string
---@return boolean, string
function M.uninstall(pack_id)
  local pack = registry.get(pack_id)
  if not pack then
    return false, "unknown icon pack: " .. tostring(pack_id)
  end
  if not registry.is_remote(pack) then
    return false, pack.label .. " is built-in and cannot be uninstalled"
  end

  local removed = {}
  local cpath = M.cache_path(pack_id)
  if uv.fs_stat(cpath) and uv.fs_unlink(cpath) then
    removed[#removed + 1] = "cache"
  end
  local fpath = M.font_path(pack)
  if fpath and uv.fs_stat(fpath) and uv.fs_unlink(fpath) then
    removed[#removed + 1] = "ttf"
  end
  if #removed == 0 then
    return true, pack.label .. " was not installed"
  end
  return true, string.format("Removed %s (%s)", pack.label, table.concat(removed, " + "))
end

return M
