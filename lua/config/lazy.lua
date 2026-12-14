local env = require("config.env")

local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = env.github_url("folke/lazy.nvim")
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

-- Import order required by LazyVim:
--   1. LazyVim core (`lazyvim.plugins`, which also loads universal extras from `lazyvim.json`)
--   2. Conditional heavy language extras controlled by `config.env`
--   3. Categorized user plugin specs (`plugins.*`)
local spec = {
  { "LazyVim/LazyVim", import = "lazyvim.plugins" },
}

if env.langs.cpp then
  spec[#spec + 1] = { import = "lazyvim.plugins.extras.lang.clangd" }
  spec[#spec + 1] = { import = "lazyvim.plugins.extras.lang.cmake" }
end

if env.langs.java then
  spec[#spec + 1] = { import = "lazyvim.plugins.extras.lang.java" }
end

vim.list_extend(spec, {
  { import = "plugins.core" },
  { import = "plugins.ui" },
  { import = "plugins.cinder" },
  { import = "plugins.lang" },
  { import = "plugins.ai" },
})

require("lazy").setup({
  spec = spec,
  defaults = {
    lazy = false,
    version = false, -- always use pinned commits from lazy-lock.json
  },
  git = {
    url_format = env.net.github_url_format,
  },
  install = {
    colorscheme = { env.ui.colorscheme, "monokai-pro", "everforest", "habamax" },
  },
  ui = {
    border = "rounded",
  },
  checker = {
    -- Keep automatic update checks opt-in on secondary machines; run `:Lazy check`
    -- or `:Lazy update` intentionally on your primary machine.
    enabled = false,
    notify = false,
  },
  performance = {
    rtp = {
      disabled_plugins = {
        "gzip",
        "tarPlugin",
        "tohtml",
        "tutor",
        "zipPlugin",
      },
    },
  },
})
