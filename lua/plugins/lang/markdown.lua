-- Browser-based Markdown / LaTeX (KaTeX) / Mermaid live reader (`live-preview.nvim`).
-- Pure Lua HTTP/WebSocket server with zero Node/Deno runtime dependencies.

return {
  {
    "brianhuster/live-preview.nvim",
    dependencies = {
      "folke/snacks.nvim",
    },
    cmd = { "LivePreview" },
    keys = {
      {
        "<leader>cp",
        "<cmd>LivePreview start<cr>",
        ft = { "markdown", "quarto", "rmd", "asciidoc" },
        desc = "Markdown Live Preview",
      },
      {
        "<leader>um",
        "<cmd>LivePreview start<cr>",
        ft = { "markdown", "quarto", "rmd", "asciidoc" },
        desc = "Start Live Preview (Browser)",
      },
      {
        "<leader>uM",
        "<cmd>LivePreview close<cr>",
        ft = { "markdown", "quarto", "rmd", "asciidoc" },
        desc = "Close Live Preview",
      },
    },
    opts = {
      sync_scroll = true,
      dynamic_root = true,
    },
    config = function(_, opts)
      local ok, lp = pcall(require, "live-preview")
      if ok and type(lp.setup) == "function" then
        lp.setup(opts)
      else
        require("livepreview.config").set(opts)
      end
    end,
  },
}
