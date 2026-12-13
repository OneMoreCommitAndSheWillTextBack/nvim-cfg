-- UI polish for `snacks.nvim` (dashboard header/entries + picker indent guide bg) and `noice.nvim`.

return {
  {
    "folke/noice.nvim",
    optional = true,
    opts = {
      views = {
        popupmenu = {
          border = {
            style = "rounded",
            padding = { 0, 1 },
          },
        },
      },
    },
  },
  {
    "folke/snacks.nvim",
    optional = true,
    init = function()
      -- Let picker NormalFloat background show through indent guides instead of Normal's LineNr bg.
      local function fix_picker_tree_bg()
        local line_nr = vim.api.nvim_get_hl(0, { name = "LineNr", link = false })
        local non_text = vim.api.nvim_get_hl(0, { name = "NonText", link = false })
        vim.api.nvim_set_hl(0, "SnacksPickerTree", { fg = line_nr.fg or non_text.fg, bg = "NONE" })
      end
      fix_picker_tree_bg()
      vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("SnacksPickerTreeBackground", { clear = true }),
        callback = fix_picker_tree_bg,
      })
    end,
    opts = function(_, opts)
      local dashboard = opts.dashboard
      dashboard.enabled = true
      dashboard.preset.header = "██╗   ██╗███████╗ ██████╗ ██████╗ ██████╗ ███████╗\n"
        .. "██║   ██║██╔════╝██╔════╝██╔═══██╗██╔══██╗██╔════╝\n"
        .. "██║   ██║███████╗██║     ██║   ██║██║  ██║█████╗  \n"
        .. "╚██╗ ██╔╝╚════██║██║     ██║   ██║██║  ██║██╔══╝  \n"
        .. " ╚████╔╝ ███████║╚██████╗╚██████╔╝██████╔╝███████╗\n"
        .. "  ╚═══╝  ╚══════╝ ╚═════╝ ╚═════╝ ╚═════╝ ╚══════╝"
      dashboard.formats = vim.tbl_deep_extend("force", dashboard.formats or {}, { header = { align = "center" } })
      -- No "Recent Files" entry; `<leader>fr` still opens that picker.
      dashboard.preset.keys = vim.tbl_filter(function(item)
        return item.key ~= "r"
      end, dashboard.preset.keys)
    end,
  },
}
