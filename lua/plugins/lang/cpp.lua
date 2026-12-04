-- C/C++ (`clangd`) toolchain configuration.
-- Uses `env.paths.cc_drivers` so `clangd` queries the real compiler driver (including
-- RISC-V / ARM cross-compilers and partial distro GCC installs) for system headers.

local env = require("config.env")

if not env.langs.cpp then
  return {}
end

return {
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        clangd = {
          cmd = {
            "clangd",
            "--background-index",
            "--clang-tidy",
            "--header-insertion=iwyu",
            "--completion-style=detailed",
            "--function-arg-placeholders",
            "--fallback-style=llvm",
            "--query-driver=" .. env.paths.cc_drivers,
          },
        },
      },
    },
  },
}
