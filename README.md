# Neovim Configuration

Modular, multi-machine portable Neovim IDE built on **LazyVim** (Neovim `>= 0.11`) for **C/C++ (CMake)**, **SystemVerilog / RTL**, **Scala / Chisel**, and **Java (Gradle)** development, powered by the in-tree `cinder-*` plugin suite.

## Directory Layout

```text
~/.config/nvim/
├── init.lua                     # Neovim >= 0.11 guard & Lazy bootstrap
├── lazyvim.json                 # Universal LazyVim extras (yanky, dial, dap.core)
├── lazy-lock.json               # Exact plugin commit lockfile
├── scripts/
│   ├── bootstrap.sh             # Zero-root multi-machine installer & plugin sync
│   └── icons-font.py            # Pure-Python stdlib WOFF/TTF PUA font builder
├── local/                       # Self-contained local plugins (with standalone tests)
│   ├── cinder-ui/               # Declarative card-based floating TUI library
│   ├── cinder-terminal/         # Floating or docked terminal & embedded tmux manager
│   ├── cinder-workspace/        # Symlink multi-repo workspace aggregator
│   └── cinder-icons/            # Open-source icon downloader & Mason-style manager
└── lua/
    ├── config/
    │   ├── env.lua              # Single source of truth for paths, flags & UI defaults
    │   ├── local.lua.example    # Machine-local override template (`local.lua` is gitignored)
    │   ├── lazy.lua             # Lazy.nvim bootstrap & conditional language extra imports
    │   ├── options.lua          # Core editor options
    │   ├── keymaps.lua          # Global editor keymaps
    │   ├── autocmds.lua         # Checktime, float-safe resize & debounced which-key fix
    │   └── explorer.lua         # Symlink-aware Snacks explorer/picker workspace bridge
    └── plugins/
        ├── core/                # Completion (blink.cmp), 0.11 virtual_lines, git, Mason
        ├── ui/                  # Lazy-loaded colorschemes, cinder-icons, Snacks & Noice
        ├── cinder/              # Wiring & keymaps for local/cinder-{ui,terminal,workspace}
        ├── lang/                # Per-language stacks: cpp, verilog, scala, java
        └── ai/                  # DeepSeek FIM / Duet completion (`minuet-ai.nvim`)
```

## Multi-Machine Deployment

### 1. First-time setup on a new machine

```bash
git clone https://github.com/OneMoreCommitAndSheWillTextBack/nvim-cfg.git ~/.config/nvim
~/.config/nvim/scripts/bootstrap.sh
```

- **Lightweight remote / SSH server** (skip JVM/HDL toolchains and local `.ttf` fonts):
  ```bash
  ~/.config/nvim/scripts/bootstrap.sh --minimal --no-fonts
  ```
- **Behind restricted networks**:
  ```bash
  ~/.config/nvim/scripts/bootstrap.sh --mirror https://ghfast.top
  ```

### 2. Machine-specific overrides (`lua/config/local.lua`)

Copy `lua/config/local.lua.example` to `lua/config/local.lua` (ignored by Git) to customize JDK paths, cross-compiler `--query-driver` globs, default colorscheme/icon pack, or disable heavy language stacks on a specific machine.

### 3. Daily multi-machine sync discipline

- **Primary machine** (when intentionally upgrading plugins): `:Lazy update` → commit `lazy-lock.json` → `git push`.
- **Secondary machines**:
  ```bash
  git -C ~/.config/nvim pull && nvim --headless "+Lazy! restore" +qa
  ```

## Key Workflows

| Key / Command | Action |
| :--- | :--- |
| `<leader>uI` / `:CinderIcons` | Open **Mason-style Icon Pack & Palette Manager** (`<CR>` apply, `i` cache, `I` cache+TTF, `y` copy Ghostty config) |
| `<C-/>` | Hide or resume `cinder-terminal` in its last layout, including the scrollback position |
| `<leader>tv` / `<leader>ft` | Show the selected terminal beside the editor / in the floating manager; repeat to hide (`<leader>tm` for tmux sessions) |
| `<leader>Wo` / `:CinderWorkspace list` / dashboard `w` | Open the **Workspace Manager** (`<CR>` open, `n` new, `a` attach, `x` detach, `D` delete); `<leader>Wa` attaches the CWD to the current workspace |
| `<leader>e` / `<leader>ff` / `<leader>sg` | Workspace-aware Explorer, Find Files & Live Grep (`follow = true` traverses workspace symlinks automatically) |
| `<leader>cL` / `<leader>cV` | Run Verilator `make lint` asynchronously into Trouble/Quickfix (`<leader>cL`) or interactive terminal (`<leader>cV`) |
| `<leader>as` / `<leader>ad` / `<leader>ap` | Toggle Minuet AI auto-trigger / Duet mode / select profile (requires `$MINUET_DEEPSEEK_API`) |

## Running Local Plugin Tests

```bash
nvim --headless -u NONE -i NONE -l local/cinder-ui/tests/run.lua
nvim --headless -u NONE -i NONE -l local/cinder-terminal/tests/run.lua
nvim --headless -u NONE -i NONE -l local/cinder-workspace/tests/run.lua
nvim --headless -u NONE -i NONE -l local/cinder-icons/tests/run.lua
```
