-- Completion UI (`blink.cmp`) and early LSP capabilities injection.
--
-- `blink.cmp` loads on `InsertEnter`/`CmdlineEnter`, whereas `nvim-lspconfig` starts
-- servers on `BufReadPre`. Merging `blink.get_lsp_capabilities()` into `servers["*"]`
-- ensures servers receive `snippetSupport`, `resolveSupport`, and `labelDetailsSupport`
-- during their initial handshake.

return {
  {
    "saghen/blink.cmp",
    opts = {
      completion = {
        menu = {
          border = "rounded",
          max_height = 12,
          min_width = 15,
          winblend = 0,
          scrollbar = true,
          draw = {
            columns = {
              { "kind_icon" },
              { "label", "label_description", gap = 1 },
              { "kind" },
              { "source_name" },
            },
          },
        },
        documentation = {
          auto_show = true,
          auto_show_delay_ms = 400,
          window = {
            border = "rounded",
          },
        },
        ghost_text = {
          enabled = true,
        },
      },
    },
  },
  {
    "neovim/nvim-lspconfig",
    opts = function(_, opts)
      local blink = require("blink.cmp")
      local all = opts.servers["*"] or {}
      all.capabilities = blink.get_lsp_capabilities(all.capabilities, true)
      opts.servers["*"] = all
    end,
  },
}
