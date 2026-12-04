-- Scala / Chisel / sbt development (`nvim-metals` + `.scalafmt.conf`-aware formatting).
-- Integrates with LazyVim's `dap.core` extra and `noice.nvim` LSP progress (no duplicate `fidget.nvim`).

local env = require("config.env")

if not env.langs.scala then
  return {}
end

local function has_scalafmt_conf(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return false
  end
  local root = vim.fs.root(path, { ".git", "build.sbt", "build.sc", "pom.xml", "mvnw", "mill" })
  if not root then
    return false
  end
  return (vim.uv or vim.loop).fs_stat(root .. "/.scalafmt.conf") ~= nil
end

local function scala_formatters(bufnr)
  if has_scalafmt_conf(bufnr) then
    return {}
  end
  return {
    lsp_format = "never",
    quiet = true,
  }
end

return {
  {
    "scalameta/nvim-metals",
    ft = { "scala", "sbt" },
    dependencies = {
      "saghen/blink.cmp",
      {
        "mfussenegger/nvim-dap",
        optional = true,
        opts = function()
          local dap = require("dap")
          dap.configurations.scala = {
            {
              type = "scala",
              request = "launch",
              name = "RunOrTest",
              metals = { runType = "runOrTestFile" },
            },
            {
              type = "scala",
              request = "launch",
              name = "Test Target",
              metals = { runType = "testTarget" },
            },
          }
        end,
      },
    },
    opts = function()
      local metals_config = require("metals").bare_config()
      metals_config.settings = {
        showImplicitArguments = true,
        excludedPackages = { "akka.actor.typed.javadsl", "com.github.swagger.akka.javadsl" },
      }
      -- Let LazyVim's `noice.nvim` render `$progress` notifications cleanly.
      metals_config.init_options.statusBarProvider = "off"
      metals_config.capabilities = require("blink.cmp").get_lsp_capabilities(nil, true)

      metals_config.on_attach = function(_, bufnr)
        if pcall(require, "dap") then
          require("metals").setup_dap()
        end
        vim.keymap.set("n", "<leader>cW", function()
          require("metals").hover_worksheet()
        end, { buffer = bufnr, desc = "Metals Hover Worksheet" })
      end

      return metals_config
    end,
    config = function(self, metals_config)
      local group = vim.api.nvim_create_augroup("nvim-metals", { clear = true })
      vim.api.nvim_create_autocmd("FileType", {
        pattern = self.ft,
        group = group,
        callback = function()
          require("metals").initialize_or_attach(metals_config)
        end,
      })
    end,
  },
  {
    "stevearc/conform.nvim",
    optional = true,
    opts = function(_, opts)
      opts.formatters_by_ft = opts.formatters_by_ft or {}
      opts.formatters_by_ft.scala = scala_formatters
      opts.formatters_by_ft.sbt = scala_formatters
      return opts
    end,
  },
  {
    "nvim-treesitter/nvim-treesitter",
    opts = {
      ensure_installed = { "scala" },
    },
  },
}
