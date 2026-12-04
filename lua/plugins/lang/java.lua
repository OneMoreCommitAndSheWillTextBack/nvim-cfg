-- Java (`nvim-jdtls`) with dynamic multi-machine JDK resolution via `config.env`.
--   * Runs the `jdtls` server on JDK 21+ when available (`env.paths.jdk21`).
--   * Configures project & Gradle import toolchain for JDK 17 (`env.paths.jdk17`) when available
--     so Gradle 7.x projects (such as Tai-e) import cleanly without crashing on JDK 21.
--   * Gracefully degrades with a single warning on machines without a local JDK.

local env = require("config.env")

if not env.langs.java then
  return {}
end

local project_jdk = env.paths.jdk17
local server_jdk = env.paths.jdk21
local has_any_java = server_jdk ~= nil or project_jdk ~= nil or vim.fn.executable("java") == 1

if not has_any_java then
  vim.api.nvim_create_autocmd("FileType", {
    pattern = "java",
    once = true,
    callback = function()
      vim.notify(
        "Java LSP skipped: no JDK detected (set `paths.jdk21` in `lua/config/local.lua` or `JDK21_HOME`).",
        vim.log.levels.WARN
      )
    end,
  })
  return {
    { "mfussenegger/nvim-jdtls", enabled = false },
  }
end

return {
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        java_language_server = { enabled = false },
      },
    },
  },
  {
    "mfussenegger/nvim-jdtls",
    opts = function(_, opts)
      -- Qualify duplicate assignment directories (e.g. A1/tai-e, A2/tai-e) with parent folder name.
      opts.project_name = function(root_dir)
        if not root_dir then
          return nil
        end
        return vim.fs.basename(vim.fs.dirname(root_dir)) .. "-" .. vim.fs.basename(root_dir)
      end

      local java_settings = {
        signatureHelp = { enabled = true },
      }
      if project_jdk then
        java_settings.configuration = {
          runtimes = {
            { name = "JavaSE-17", path = project_jdk, default = true },
          },
        }
        java_settings.import = {
          gradle = {
            java = { home = project_jdk },
          },
        }
      end

      opts.settings = vim.tbl_deep_extend("force", opts.settings or {}, {
        java = java_settings,
      })

      local jdtls_extra = {
        init_options = { settings = opts.settings },
      }
      if server_jdk then
        jdtls_extra.cmd_env = { JAVA_HOME = server_jdk }
      end
      opts.jdtls = vim.tbl_deep_extend("force", opts.jdtls or {}, jdtls_extra)

      return opts
    end,
  },
}
