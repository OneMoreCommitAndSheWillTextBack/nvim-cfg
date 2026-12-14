-- Declarative Mason package list gated by `config.env` language flags.
-- Lightweight remote servers with `langs.java = false` will never auto-download JVM servers.

local env = require("config.env")

local packages = {
  "stylua",
  "shfmt",
}

if env.langs.cpp then
  vim.list_extend(packages, { "clangd", "codelldb", "cmakelang" })
end

if env.langs.verilog then
  packages[#packages + 1] = "verible"
end

if env.langs.java and (env.paths.jdk21 or env.paths.jdk17) then
  vim.list_extend(packages, { "jdtls", "java-debug-adapter", "java-test" })
end

return {
  {
    "mason-org/mason.nvim",
    optional = true,
    opts = {
      ensure_installed = packages,
      ui = {
        border = "rounded",
      },
    },
  },
}
