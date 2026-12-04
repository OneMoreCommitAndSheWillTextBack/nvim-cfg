-- Guard against older distro Neovim packages (0.9 / 0.10) so startup degrades
-- with a clear message instead of crashing on 0.11+ options and diagnostic APIs.
if vim.fn.has("nvim-0.11") == 0 then
  vim.schedule(function()
    vim.notify(
      "当前配置面向 Neovim >= 0.11（当前版本不支持 winborder / virtual_lines），建议运行 scripts/bootstrap.sh 升级。",
      vim.log.levels.WARN
    )
  end)
end

-- Bootstrap lazy.nvim, LazyVim and categorized plugins
require("config.lazy")
