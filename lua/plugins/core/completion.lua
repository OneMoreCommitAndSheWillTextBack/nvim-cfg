-- Completion UI (`blink.cmp`) and early LSP capabilities injection.
--
-- `blink.cmp` loads on `InsertEnter`/`CmdlineEnter`, whereas `nvim-lspconfig` starts
-- servers on `BufReadPre`. Merging `blink.get_lsp_capabilities()` into `servers["*"]`
-- ensures servers receive `snippetSupport`, `resolveSupport`, and `labelDetailsSupport`
-- during their initial handshake.

local SOURCE_LABELS = {
  LSP = "[LSP]",
  Snippets = "[Snip]",
  Path = "[Path]",
  Buffer = "[Buf]",
  minuet = "[AI]",
  Cmdline = "[Cmd]",
}

local function is_minuet(ctx)
  return ctx.source_id == "minuet" or ctx.source_name == "minuet"
end

local function is_path(ctx)
  return ctx.source_id == "path" or ctx.source_name == "Path"
end

local function is_ascii_pack()
  local icons = package.loaded["cinder_icons"]
  return icons and type(icons.get_active_pack) == "function" and icons.get_active_pack() == "ascii"
end

local function resolve_mini_icon(ctx)
  local ok, mini = pcall(require, "mini.icons")
  if not ok then
    return nil, nil
  end
  if is_path(ctx) and type(ctx.label) == "string" and ctx.label ~= "" then
    if ctx.kind == "Folder" or ctx.label:sub(-1) == "/" then
      return mini.get("directory", (ctx.label:gsub("/+$", "")))
    end
    return mini.get("file", ctx.label)
  end
  return mini.get("lsp", ctx.kind)
end

return {
  {
    "saghen/blink.cmp",
    opts = {
      completion = {
        menu = {
          border = "rounded",
          max_height = 12,
          min_width = 18,
          winblend = 0,
          scrollbar = true,
          draw = {
            treesitter = { "lsp" },
            columns = {
              { "kind_icon" },
              { "label", "label_description", gap = 1 },
              { "source_name" },
            },
            components = {
              kind_icon = {
                ellipsis = false,
                text = function(ctx)
                  local gap = ctx.icon_gap or " "
                  if is_minuet(ctx) then
                    return (is_ascii_pack() and "*" or "󰚩") .. gap
                  end
                  local icon = resolve_mini_icon(ctx)
                  return (icon or ctx.kind_icon) .. gap
                end,
                highlight = function(ctx)
                  if is_minuet(ctx) then
                    return "CinderIconPurple"
                  end
                  local _, hl = resolve_mini_icon(ctx)
                  return hl or ctx.kind_hl
                end,
              },
              source_name = {
                width = { max = 8 },
                text = function(ctx)
                  local raw = tostring(ctx.source_name or "")
                  return SOURCE_LABELS[raw] or ("[" .. raw .. "]")
                end,
                highlight = function(ctx)
                  if is_minuet(ctx) then
                    return "CinderIconPurple"
                  end
                  return "Comment"
                end,
              },
            },
          },
        },
        documentation = {
          auto_show = true,
          auto_show_delay_ms = 220,
          window = {
            border = "rounded",
            winblend = 0,
          },
        },
        ghost_text = {
          enabled = true,
        },
      },
      signature = {
        window = {
          border = "rounded",
          winblend = 0,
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
