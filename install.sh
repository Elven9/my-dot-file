#!/usr/bin/env bash
# Link the configs in this repo into place. Safe to run again.
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Required tools: stop before changing anything if one is missing.
missing=()
command -v brew >/dev/null 2>&1 || missing+=("brew (https://brew.sh)")
# nvm is a shell function, not a binary: load it from its install folder.
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [ -s "$NVM_DIR/nvm.sh" ]; then
  # shellcheck source=/dev/null
  . "$NVM_DIR/nvm.sh"
fi
command -v nvm >/dev/null 2>&1 || missing+=("nvm (https://github.com/nvm-sh/nvm)")
if [ ${#missing[@]} -gt 0 ]; then
  echo "error: missing required tools:" >&2
  printf '  - %s\n' "${missing[@]}" >&2
  exit 1
fi

# link <source in repo> <target path>
# An existing file/folder at the target (not a link) is moved to <target>.bak first.
link() {
  local src="$DOTFILES/$1" dst="$2"
  mkdir -p "$(dirname "$dst")"
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    echo "backup: $dst -> $dst.bak"
    mv "$dst" "$dst.bak"
  fi
  ln -sfn "$src" "$dst"
  echo "linked: $dst -> $src"
}

link nvim "$HOME/.config/nvim"
link default-packages "$NVM_DIR/default-packages"

# Homebrew packages (skip with NO_BREW=1)
if [ -z "${NO_BREW:-}" ]; then
  brew bundle --file="$DOTFILES/Brewfile"
fi
