#!/usr/bin/env bash
#
# install.sh: set up this machine from the dotfiles repo.
#
# REENTRANT: this script must be safe to run any number of times. Running it
# again only fixes what is missing or wrong and never loses data:
#   - links that already point to the repo are left alone;
#   - a real file/folder in the way is moved to <target>.bak.<timestamp>
#     (a new name every time, so an older backup is never overwritten);
#   - a link pointing anywhere else is replaced;
#   - brew bundle only installs what is missing.
# Keep it this way when adding steps: check before you change.
#
# Requires brew and nvm; fails before changing anything if one is missing.
# Usage: ./install.sh          (NO_BREW=1 ./install.sh skips brew bundle)
#
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Required tools: stop before changing anything if one is missing.
missing=()
command -v brew >/dev/null 2>&1 || missing+=("brew (https://brew.sh)")
# nvm is a shell function, not a binary: load it from its install folder.
# nvm.sh is not written for set -eu, so load it with those off.
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
if [ -s "$NVM_DIR/nvm.sh" ]; then
  set +eu
  # shellcheck source=/dev/null
  . "$NVM_DIR/nvm.sh" --no-use
  set -eu
fi
command -v nvm >/dev/null 2>&1 || missing+=("nvm (https://github.com/nvm-sh/nvm)")
if [ ${#missing[@]} -gt 0 ]; then
  echo "error: missing required tools:" >&2
  printf '  - %s\n' "${missing[@]}" >&2
  exit 1
fi

# link <source in repo> <target path>
link() {
  local src="$DOTFILES/$1" dst="$2"
  if [ ! -e "$src" ]; then
    echo "error: $src does not exist in the repo" >&2
    exit 1
  fi
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    echo "ok:     $dst"
    return
  fi
  mkdir -p "$(dirname "$dst")"
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    local bak
    bak="$dst.bak.$(date +%Y%m%d-%H%M%S)"
    while [ -e "$bak" ] || [ -L "$bak" ]; do bak="$bak.1"; done
    echo "backup: $dst -> $bak"
    mv "$dst" "$bak"
  fi
  ln -sfn "$src" "$dst"
  echo "linked: $dst -> $src"
}

link zsh/.zshenv "$HOME/.zshenv"
link zsh/.zprofile "$HOME/.zprofile"
link nvim "$HOME/.config/nvim"
link default-packages "$NVM_DIR/default-packages"

# Homebrew packages (skip with NO_BREW=1)
if [ -z "${NO_BREW:-}" ]; then
  brew bundle --file="$DOTFILES/Brewfile"
fi
