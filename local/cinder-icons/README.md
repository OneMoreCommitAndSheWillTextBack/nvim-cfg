# cinder-icons.nvim

Open-source icon pack downloader, color palette engine, and Mason-style floating manager for Neovim (`mini.icons`), built on `local/cinder-ui`.

## Highlights

- **100% MIT open-source upstream packs**: `nerd` (built-in zero-install fallback), `seti` (`microsoft/vscode`), `nonicons` (`ya2s/nonicons`), `codicons` (`microsoft/vscode-codicons`), and `ascii`.
- **Partitioned Plane-16 PUA slots (`U+100000`–`U+10069F`)**: Each font pack uses its own non-overlapping codepoint slot and font family, enabling instant live pack switching without restarting the terminal emulator.
- **Decoupled Glyphs & Palettes**: Pair any glyph pack with `ristretto`, `classic`, `everforest`, `gruvbox`, `nord`, `catppuccin`, or `auto` (tracks active `:colorscheme`).
- **SSH & Bare-Server Friendly**:
  - Remote SSH hosts compile upstream JSON into cached Lua tables (`~/.local/share/nvim/cinder-icons/<pack>.lua`) using `curl` + pure Lua (no Python or `fontTools` required).
  - Local GUI workstations build `.ttf` fonts via zero-dependency `scripts/icons-font.py` (pure Python 3 stdlib).
  - Automatic fallback to `nerd` when a remote pack has not been cached yet — never renders missing-glyph tofu.

## Mason-Style Manager UI

Run `:CinderIcons` (or press `<leader>uI`):

- `1` / `2` / `<Tab>`: Switch between **Icon Packs** and **Color Palettes**
- `j` / `k` / `gg` / `G`: Navigate items with live inspector & sample glyph preview
- `<CR>`: Activate & persist selected pack or palette
- `i`: Install/update Lua mapping cache (`curl` + pure Lua, SSH safe)
- `I`: Install/update Lua mapping cache + local `.ttf` font (`fc-cache`)
- `U`: Update all remote packs
- `X`: Uninstall selected pack's cache and local font
- `y` / `Y`: Copy Ghostty `font-codepoint-map` / Kitty `symbol_map` snippet to clipboard
- `R`: Reset persisted UI selection back to `env.lua` defaults

## Tests

```sh
nvim --headless -u NONE -i NONE -l local/cinder-icons/tests/run.lua
```
