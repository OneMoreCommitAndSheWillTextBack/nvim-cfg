-- Single source of truth for machine-specific paths, feature flags and UI preferences.
-- Override any field per machine in untracked `lua/config/local.lua` (see `local.lua.example`).

---@class CinderConfig.Env.Langs
---@field cpp boolean
---@field verilog boolean
---@field scala boolean
---@field java boolean

---@class CinderConfig.Env.Paths
---@field jdk17? string
---@field jdk21? string
---@field cc_drivers string
---@field extra_cc_drivers string[]
---@field workspace_base string

---@class CinderConfig.Env.Icons
---@field pack string
---@field palette string
---@field fallback string

---@class CinderConfig.Env.UI
---@field colorscheme string
---@field monokai_filter? string
---@field icons CinderConfig.Env.Icons

---@class CinderConfig.Env.Net
---@field github_url_format string

---@class CinderConfig.Env.AI
---@field enabled boolean
---@field default_profile string
---@field deepseek_key_env string

---@class CinderConfig.Env
---@field langs CinderConfig.Env.Langs
---@field paths CinderConfig.Env.Paths
---@field ui CinderConfig.Env.UI
---@field net CinderConfig.Env.Net
---@field ai CinderConfig.Env.AI

local uv = vim.uv or vim.loop

local function non_empty(value)
  if type(value) == "string" and value ~= "" then
    return value
  end
  return nil
end

local function is_dir(path)
  if not non_empty(path) then
    return false
  end
  local stat = uv.fs_stat(path)
  return stat ~= nil and stat.type == "directory"
end

local function expand_path(path)
  if not non_empty(path) then
    return nil
  end
  if path == "~" or vim.startswith(path, "~/") then
    local home = non_empty(vim.env.HOME)
    if not home then
      return nil
    end
    path = home .. path:sub(2)
  end
  return vim.fs.normalize(path)
end

local function valid_jdk_home(path)
  local expanded = expand_path(path)
  if not expanded or not is_dir(expanded) then
    return nil
  end
  -- macOS `.jdk` bundles keep binaries under Contents/Home.
  local macos_home = expanded .. "/Contents/Home"
  if is_dir(macos_home) and uv.fs_stat(macos_home .. "/bin/java") then
    return macos_home
  end
  if uv.fs_stat(expanded .. "/bin/java") then
    return expanded
  end
  return nil
end

local function match_jdk_in_parent(parent, major)
  local root = expand_path(parent)
  if not root or not is_dir(root) then
    return nil
  end
  local scan = uv.fs_scandir(root)
  if not scan then
    return nil
  end
  local matches = {}
  local pattern_a = "^" .. major .. "[%.%-_]"
  local pattern_b = "[%-_]" .. major .. "$"
  local pattern_c = "[%-_]" .. major .. "[%.%-_]"
  while true do
    local name = uv.fs_scandir_next(scan)
    if not name then
      break
    end
    if name == tostring(major) or name:match(pattern_a) or name:match(pattern_b) or name:match(pattern_c) then
      local candidate = valid_jdk_home(root .. "/" .. name)
      if candidate then
        matches[#matches + 1] = candidate
      end
    end
  end
  table.sort(matches)
  return matches[#matches]
end

---@param major integer
---@param explicit? string
---@return string?
local function probe_jdk(major, explicit)
  local direct = valid_jdk_home(explicit)
  if direct then
    return direct
  end

  local env_specific = valid_jdk_home(vim.env["JDK" .. major .. "_HOME"])
  if env_specific then
    return env_specific
  end

  local java_home = valid_jdk_home(vim.env.JAVA_HOME)
  if java_home and java_home:find(tostring(major), 1, true) then
    return java_home
  end

  local parents = {
    "~/.sdkman/candidates/java",
    "~/.local/share/mise/installs/java",
    "/usr/lib/jvm",
    "/Library/Java/JavaVirtualMachines",
    "~/Repo/app",
  }
  for _, parent in ipairs(parents) do
    local found = match_jdk_in_parent(parent, major)
    if found then
      return found
    end
  end
  return nil
end

---@param extra? string[]
---@return string
local function build_cc_drivers(extra)
  local drivers = {
    "/usr/bin/g++",
    "/usr/bin/gcc",
    "/usr/bin/c++",
    "/usr/bin/cc",
    "/usr/bin/*-gcc",
    "/usr/bin/*-g++",
  }
  local optional_bins = {
    "/usr/local/bin",
    "/usr/local/riscv/bin",
    "/opt/homebrew/bin",
  }
  for _, dir in ipairs(optional_bins) do
    if is_dir(dir) then
      drivers[#drivers + 1] = dir .. "/*gcc*"
      drivers[#drivers + 1] = dir .. "/*g++*"
    end
  end
  for _, pattern in ipairs(extra or {}) do
    if non_empty(pattern) then
      drivers[#drivers + 1] = pattern
    end
  end
  return table.concat(drivers, ",")
end

local defaults = {
  langs = {
    cpp = true,
    verilog = true,
    scala = true,
    java = true,
  },
  paths = {
    jdk17 = nil,
    jdk21 = nil,
    cc_drivers = nil,
    extra_cc_drivers = {},
    workspace_base = non_empty(vim.env.CINDER_WORKSPACE) or (vim.fn.stdpath("state") .. "/cinder-workspace"),
  },
  ui = {
    colorscheme = "monokai-pro-ristretto",
    monokai_filter = "ristretto",
    icons = {
      -- Can be overridden per SSH session via `LC_NVIM_ICONS=nerd` when connecting
      -- from a terminal without custom icon fonts installed.
      pack = non_empty(vim.env.LC_NVIM_ICONS) or "seti",
      palette = non_empty(vim.env.LC_NVIM_ICON_PALETTE) or "ristretto",
      fallback = "nerd",
    },
  },
  net = {
    github_url_format = non_empty(vim.env.NVIM_GITHUB_URL_FORMAT) or "https://github.com/%s.git",
  },
  ai = {
    enabled = nil,
    default_profile = "deepseek",
    deepseek_key_env = "MINUET_DEEPSEEK_API",
  },
}

local function notify_local_error(msg)
  if #vim.api.nvim_list_uis() == 0 then
    vim.notify(msg, vim.log.levels.ERROR)
  else
    vim.schedule(function()
      vim.notify(msg, vim.log.levels.ERROR)
    end)
  end
end

local local_path = vim.fn.stdpath("config") .. "/lua/config/local.lua"
local merged = defaults
if uv.fs_stat(local_path) ~= nil then
  local ok_local, local_overrides = pcall(require, "config.local")
 
    if not ok_local then
    notify_local_error("加载 lua/config/local.lua 失败，已回退默认配置:\n" .. tostring(local_overrides))
  elseif type(local_overrides) ~= "table" then
    notify_local_error(
      string.format("lua/config/local.lua 必须返回 table（实际返回 %s），已回退默认配置。", type(local_overrides))
    )
  else
    merged = vim.tbl_deep_extend("force", defaults, local_overrides)
  end
end

merged.paths.workspace_base = expand_path(merged.paths.workspace_base)
  or (vim.fn.stdpath("state") .. "/cinder-workspace")
merged.paths.jdk17 = probe_jdk(17, merged.paths.jdk17)
merged.paths.jdk21 = probe_jdk(21, merged.paths.jdk21)
merged.paths.cc_drivers = non_empty(merged.paths.cc_drivers) or build_cc_drivers(merged.paths.extra_cc_drivers)

if merged.ai.enabled == nil then
  local key_env = merged.ai.deepseek_key_env or "MINUET_DEEPSEEK_API"
  merged.ai.enabled = non_empty(vim.env[key_env]) ~= nil
end

---Format a `owner/repo` slug using the configured GitHub URL template.
---@param repo string
---@return string
function merged.github_url(repo)
  return merged.net.github_url_format:format(repo)
end

return merged
