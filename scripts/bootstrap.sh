#!/usr/bin/env bash
# Zero-root multi-machine bootstrap script for ~/.config/nvim.
#
# Features:
#   * Verifies (or installs into ~/.local/bin without sudo) Neovim >= 0.11,
#     ripgrep (`rg`), `fd`, `lazygit`, and `tree-sitter` CLI.
#   * Initializes untracked `lua/config/local.lua` when absent (`--minimal` disables heavy JVM/HDL stacks).
#   * Restores exact locked plugin commits via `nvim --headless "+Lazy! restore" +qa`.
#   * Pre-compiles `cinder-icons` caches (and builds local PUA `.ttf` fonts on GUI desktops).

set -euo pipefail

CONFIG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCAL_BIN="${HOME}/.local/bin"
LOCAL_OPT="${HOME}/.local/opt"

MINIMAL=0
INSTALL_FONTS="auto"
CHECK_ONLY=0
MIRROR_PREFIX=""

# Fallback release versions when GitHub's unauthenticated API is rate-limited on shared NATs
NVIM_FALLBACK_TAG="v0.11.4"
RG_VERSION="14.1.1"
FD_VERSION="10.2.0"
LAZYGIT_VERSION="0.48.0"
TREESITTER_VERSION="0.25.3"

usage() {
  cat <<'EOF'
Usage: ./scripts/bootstrap.sh [options]

Options:
  --minimal          Disable heavy JVM/HDL language stacks (Java, Scala, Verilog) in local.lua
  --fonts            Force building & installing open-source .ttf icon fonts into user font dir
  --no-fonts         Skip local .ttf icon font installation (cache-only, ideal for SSH servers)
  --mirror <prefix>  Prepend a GitHub mirror prefix (e.g. https://ghfast.top/)
  --check-only       Only inspect current environment without downloading or modifying anything
  -h, --help         Show this help message
EOF
}

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m  %s\n' "$*"; }
warn() { printf '\033[1;33m !\033[0m  %s\n' "$*" >&2; }
die()  { printf '\033[1;31m ✗\033[0m  %s\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --minimal)    MINIMAL=1; shift ;;
    --fonts)      INSTALL_FONTS="yes"; shift ;;
    --no-fonts)   INSTALL_FONTS="no"; shift ;;
    --mirror)     MIRROR_PREFIX="${2%/}/"; shift 2 ;;
    --check-only) CHECK_ONLY=1; shift ;;
    -h|--help)    usage; exit 0 ;;
    *)            die "Unknown option: $1 (see --help)" ;;
  esac
done

mkdir -p "${LOCAL_BIN}" "${LOCAL_OPT}"
export PATH="${LOCAL_BIN}:${PATH}"

OS="$(uname -s)"
ARCH="$(uname -m)"

case "${OS}" in
  Linux)  OS_SLUG="linux" ;;
  Darwin) OS_SLUG="macos" ;;
  *)      die "Unsupported OS: ${OS}" ;;
esac

case "${ARCH}" in
  x86_64|amd64)  ARCH_STD="x86_64"; ARCH_ALT="amd64" ;;
  aarch64|arm64) ARCH_STD="aarch64"; ARCH_ALT="arm64" ;;
  *)             die "Unsupported CPU architecture: ${ARCH}" ;;
esac

gh_url() {
  printf '%shttps://github.com/%s' "${MIRROR_PREFIX}" "$1"
}

fetch() {
  local url="$1" out="$2"
  curl -fL --retry 2 --connect-timeout 15 -o "${out}" "${url}"
}

nvim_meets_011() {
  command -v nvim >/dev/null 2>&1 || return 1
  local ver
  ver="$(nvim --version | head -n1 | sed -E 's/^NVIM v([0-9]+\.[0-9]+).*/\1/')"
  local major="${ver%%.*}"
  local minor="${ver#*.}"
  [[ "${major}" -gt 0 || ( "${major}" -eq 0 && "${minor}" -ge 11 ) ]]
}

install_nvim() {
  local nvim_arch="${ARCH_STD}"
  [[ "${ARCH_STD}" == "aarch64" ]] && nvim_arch="arm64"
  local archive="nvim-${OS_SLUG}-${nvim_arch}.tar.gz"
  local url
  url="$(gh_url "neovim/neovim/releases/download/${NVIM_FALLBACK_TAG}/${archive}")"

  log "Installing Neovim ${NVIM_FALLBACK_TAG} -> ${LOCAL_OPT}/nvim..."
  local tmp
  tmp="$(mktemp -d)"
  fetch "${url}" "${tmp}/${archive}"
  rm -rf "${LOCAL_OPT}/nvim"
  mkdir -p "${LOCAL_OPT}/nvim"
  tar -xzf "${tmp}/${archive}" -C "${LOCAL_OPT}/nvim" --strip-components=1
  ln -sf "${LOCAL_OPT}/nvim/bin/nvim" "${LOCAL_BIN}/nvim"
  rm -rf "${tmp}"
  ok "Installed $(nvim --version | head -n1)"
}

install_rg() {
  local target
  if [[ "${OS_SLUG}" == "linux" ]]; then
    [[ "${ARCH_STD}" == "x86_64" ]] && target="x86_64-unknown-linux-musl" || target="aarch64-unknown-linux-gnu"
  else
    [[ "${ARCH_STD}" == "x86_64" ]] && target="x86_64-apple-darwin" || target="aarch64-apple-darwin"
  fi
  local name="ripgrep-${RG_VERSION}-${target}"
  local url
  url="$(gh_url "BurntSushi/ripgrep/releases/download/${RG_VERSION}/${name}.tar.gz")"
  log "Installing ripgrep ${RG_VERSION} -> ${LOCAL_BIN}/rg..."
  local tmp
  tmp="$(mktemp -d)"
  fetch "${url}" "${tmp}/rg.tar.gz"
  tar -xzf "${tmp}/rg.tar.gz" -C "${tmp}"
  install -m 0755 "${tmp}/${name}/rg" "${LOCAL_BIN}/rg"
  rm -rf "${tmp}"
  ok "Installed $(rg --version | head -n1)"
}

install_fd() {
  if command -v fdfind >/dev/null 2>&1; then
    ln -sf "$(command -v fdfind)" "${LOCAL_BIN}/fd"
    ok "Linked fd -> $(command -v fdfind)"
    return 0
  fi
  local target
  if [[ "${OS_SLUG}" == "linux" ]]; then
    [[ "${ARCH_STD}" == "x86_64" ]] && target="x86_64-unknown-linux-musl" || target="aarch64-unknown-linux-gnu"
  else
    [[ "${ARCH_STD}" == "x86_64" ]] && target="x86_64-apple-darwin" || target="aarch64-apple-darwin"
  fi
  local name="fd-v${FD_VERSION}-${target}"
  local url
  url="$(gh_url "sharkdp/fd/releases/download/v${FD_VERSION}/${name}.tar.gz")"
  log "Installing fd v${FD_VERSION} -> ${LOCAL_BIN}/fd..."
  local tmp
  tmp="$(mktemp -d)"
  fetch "${url}" "${tmp}/fd.tar.gz"
  tar -xzf "${tmp}/fd.tar.gz" -C "${tmp}"
  install -m 0755 "${tmp}/${name}/fd" "${LOCAL_BIN}/fd"
  rm -rf "${tmp}"
  ok "Installed $(fd --version)"
}

install_lazygit() {
  local os_cap lg_arch="${ARCH_STD}"
  [[ "${OS_SLUG}" == "linux" ]] && os_cap="Linux" || os_cap="Darwin"
  [[ "${ARCH_STD}" == "aarch64" ]] && lg_arch="arm64"
  local archive="lazygit_${LAZYGIT_VERSION}_${os_cap}_${lg_arch}.tar.gz"
  local url
  url="$(gh_url "jesseduffield/lazygit/releases/download/v${LAZYGIT_VERSION}/${archive}")"
  log "Installing lazygit v${LAZYGIT_VERSION} -> ${LOCAL_BIN}/lazygit..."
  local tmp
  tmp="$(mktemp -d)"
  fetch "${url}" "${tmp}/lazygit.tar.gz"
  tar -xzf "${tmp}/lazygit.tar.gz" -C "${tmp}" lazygit
  install -m 0755 "${tmp}/lazygit" "${LOCAL_BIN}/lazygit"
  rm -rf "${tmp}"
  ok "Installed lazygit v${LAZYGIT_VERSION}"
}

install_treesitter_cli() {
  local ts_os ts_arch
  [[ "${OS_SLUG}" == "linux" ]] && ts_os="linux" || ts_os="macos"
  if [[ "${ARCH_STD}" == "x86_64" ]]; then
    ts_arch="x64"
  else
    ts_arch="arm64"
  fi
  local gz="tree-sitter-${ts_os}-${ts_arch}.gz"
  local url
  url="$(gh_url "tree-sitter/tree-sitter/releases/download/v${TREESITTER_VERSION}/${gz}")"
  log "Installing tree-sitter CLI v${TREESITTER_VERSION} -> ${LOCAL_BIN}/tree-sitter..."
  local tmp
  tmp="$(mktemp -d)"
  fetch "${url}" "${tmp}/tree-sitter.gz"
  gzip -dc "${tmp}/tree-sitter.gz" > "${LOCAL_BIN}/tree-sitter"
  chmod +x "${LOCAL_BIN}/tree-sitter"
  rm -rf "${tmp}"
  ok "Installed $(tree-sitter --version)"
}

log "Checking core prerequisites on ${OS} (${ARCH})..."
for req in git curl tar gzip; do
  command -v "${req}" >/dev/null 2>&1 || die "Required system binary '${req}' is missing."
done

if nvim_meets_011; then
  ok "Neovim $(nvim --version | head -n1) (>= 0.11)"
elif [[ "${CHECK_ONLY}" -eq 1 ]]; then
  warn "Neovim >= 0.11 missing"
else
  install_nvim
fi

for pair in "rg:install_rg" "fd:install_fd" "lazygit:install_lazygit" "tree-sitter:install_treesitter_cli"; do
  bin="${pair%%:*}"
  fn="${pair#*:}"
  if command -v "${bin}" >/dev/null 2>&1; then
    ok "Found ${bin} ($(command -v "${bin}"))"
  elif [[ "${CHECK_ONLY}" -eq 1 ]]; then
    warn "Missing ${bin}"
  else
    "${fn}"
  fi
done

if command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1 || command -v clang >/dev/null 2>&1; then
  ok "Found C compiler for Treesitter parsers"
else
  warn "No C compiler (gcc/clang) found — nvim-treesitter parser compilation will require one."
fi

if command -v tmux >/dev/null 2>&1; then
  ok "Found tmux ($(tmux -V))"
else
  warn "tmux not installed (optional; cinder-terminal local shells still work without tmux)."
fi

[[ "${CHECK_ONLY}" -eq 1 ]] && exit 0

LOCAL_LUA="${CONFIG_DIR}/lua/config/local.lua"
if [[ ! -f "${LOCAL_LUA}" ]]; then
  log "Generating machine-local ${LOCAL_LUA}..."
  {
    echo "-- Generated by scripts/bootstrap.sh (gitignored)."
    echo "return {"
    if [[ "${MINIMAL}" -eq 1 ]]; then
      cat <<'EOF'
  langs = {
    cpp = true,
    verilog = false,
    scala = false,
    java = false,
  },
EOF
    fi
    if [[ -n "${MIRROR_PREFIX}" ]]; then
      printf '  net = {\n    github_url_format = "%shttps://github.com/%%s.git",\n  },\n' "${MIRROR_PREFIX}"
    fi
    echo "}"
  } > "${LOCAL_LUA}"
  ok "Created ${LOCAL_LUA}"
else
  ok "Preserved existing ${LOCAL_LUA}"
fi

log "Restoring locked plugins from lazy-lock.json..."
nvim --headless "+Lazy! restore" +qa
ok "Lazy plugins synchronized"

WANT_FONTS=0
if [[ "${INSTALL_FONTS}" == "yes" ]]; then
  WANT_FONTS=1
elif [[ "${INSTALL_FONTS}" == "auto" ]]; then
  if [[ "${OS_SLUG}" == "macos" ]] || [[ -n "${DISPLAY:-}" || -n "${WAYLAND_DISPLAY:-}" ]]; then
    if [[ -z "${SSH_CONNECTION:-}" ]]; then
      WANT_FONTS=1
    fi
  fi
fi

if [[ "${WANT_FONTS}" -eq 1 ]] && command -v python3 >/dev/null 2>&1; then
  log "Installing open-source icon pack (seti cache + local .ttf font)..."
  nvim --headless -c 'lua require("cinder_icons").install("seti", { fonts = true, sync_timeout_ms = 60000 })' -c 'qa'
  printf '\n'
  nvim --headless -c 'lua print(require("cinder_icons.registry").ghostty_snippet("seti"))' -c 'qa'
  printf '\n'
else
  log "Installing open-source icon pack mapping cache (SSH / headless mode)..."
  nvim --headless -c 'lua require("cinder_icons").install("seti", { fonts = false, sync_timeout_ms = 60000 })' -c 'qa'
fi

if [[ ":${PATH}:" != *":${LOCAL_BIN}:"* ]]; then
  warn "Ensure ~/.local/bin is in your shell PATH: export PATH=\"\$HOME/.local/bin:\$PATH\""
fi

ok "Bootstrap complete! Launch Neovim and press <Space>uI (:CinderIcons) anytime to switch icon packs or palettes."
