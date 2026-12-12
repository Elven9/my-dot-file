#!/usr/bin/env bash
#
# install.sh: set up this machine (macOS or Linux) from the dotfiles repo.
#
# REENTRANT: this script must be safe to run any number of times. Running it
# again only fixes what is missing or wrong and never loses data:
#   - links that already point to the repo are left alone;
#   - a real file/folder in the way is moved to <target>.bak.<timestamp>
#     (a new name every time, so an older backup is never overwritten);
#   - a link pointing anywhere else is replaced;
#   - git clones that already exist are left alone (update them with
#     `omz update` / git pull, not with this script);
#   - brew bundle only installs what is missing;
#   - the login shell is only switched when it is not zsh yet;
#   - nvm and node are only installed when missing (upgrade nvm by running
#     its installer again, see install_nvm below).
# Keep it this way when adding steps: check before you change.
#
# Requires brew, git and curl; fails before changing anything if one is missing.
# zsh comes from the Brewfile; nvm and node are installed by this script.
# Usage: ./install.sh          (NO_BREW=1 ./install.sh skips brew bundle)
#
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

NVM_VERSION=v0.42.0                      # https://github.com/nvm-sh/nvm/releases
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"

# Required tools: stop before changing anything if one is missing.
missing=()
command -v brew >/dev/null 2>&1 || missing+=("brew (https://brew.sh)")
command -v git >/dev/null 2>&1 || missing+=("git")
command -v curl >/dev/null 2>&1 || missing+=("curl")
if [ ${#missing[@]} -gt 0 ]; then
  echo "error: missing required tools:" >&2
  printf '  - %s\n' "${missing[@]}" >&2
  exit 1
fi

# backup <path>: move a real file/folder out of the way to <path>.bak.<timestamp>
backup() {
  local bak
  bak="$1.bak.$(date +%Y%m%d-%H%M%S)"
  while [ -e "$bak" ] || [ -L "$bak" ]; do bak="$bak.1"; done
  echo "backup: $1 -> $bak"
  mv "$1" "$bak"
}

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
    backup "$dst"
  fi
  ln -sfn "$src" "$dst"
  echo "linked: $dst -> $src"
}

# clone <git url> <target folder>: shallow clone when the target is not a clone yet
clone() {
  local url="$1" dst="$2"
  if [ -d "$dst/.git" ]; then
    echo "ok:     $dst"
    return
  fi
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    backup "$dst"
  fi
  mkdir -p "$(dirname "$dst")"
  git clone --quiet --depth=1 "$url" "$dst"
  echo "cloned: $dst"
}

# Oh My Zsh, its plugins and the prompt theme (not kept in this repo)
ZSH_DIR="$HOME/.oh-my-zsh"
clone https://github.com/ohmyzsh/ohmyzsh.git "$ZSH_DIR"
clone https://github.com/zsh-users/zsh-autosuggestions.git "$ZSH_DIR/custom/plugins/zsh-autosuggestions"
clone https://github.com/zsh-users/zsh-syntax-highlighting.git "$ZSH_DIR/custom/plugins/zsh-syntax-highlighting"
clone https://github.com/romkatv/powerlevel10k.git "$ZSH_DIR/custom/themes/powerlevel10k"

link zsh/.zshenv "$HOME/.zshenv"
link zsh/.zprofile "$HOME/.zprofile"
link zsh/.zshrc "$HOME/.zshrc"
link zsh/.p10k.zsh "$HOME/.p10k.zsh"
link nvim "$HOME/.config/nvim"

# Homebrew packages (skip with NO_BREW=1)
if [ -z "${NO_BREW:-}" ]; then
  brew bundle --file="$DOTFILES/Brewfile"
fi

# --- Login shell -------------------------------------------------------------
# zsh comes from the Brewfile, so it can only be missing when brew bundle was skipped.
if ! command -v zsh >/dev/null 2>&1; then
  echo "note: zsh is not installed; run ./install.sh without NO_BREW=1 to install it"
else
  # Switch to zsh unless the login shell already is a zsh (any zsh: macOS keeps /bin/zsh).
  # Read from the user database: $SHELL only changes after logging in again.
  if [ "$(uname)" = Darwin ]; then
    login_shell="$(dscl . -read "/Users/$USER" UserShell 2>/dev/null | awk '{print $2}')"
  else
    login_shell="$(getent passwd "$USER" | cut -d: -f7)"
  fi
  case "$login_shell" in
    */zsh) echo "ok:     login shell $login_shell" ;;
    *)
      zsh_path="$(command -v zsh)"
      if [ ! -t 0 ]; then
        # No terminal to type the sudo password into: leave it to a manual run.
        echo "note: login shell is ${login_shell:-unknown}; run ./install.sh in a terminal to switch to $zsh_path"
      else
        echo "login shell is ${login_shell:-unknown}; switching to $zsh_path (sudo asks for your password)"
        # chsh only accepts shells listed in /etc/shells; brew's zsh is not there yet.
        if ! grep -qx "$zsh_path" /etc/shells; then
          echo "$zsh_path" | sudo tee -a /etc/shells >/dev/null
        fi
        sudo chsh -s "$zsh_path" "$USER"
        echo "switched: login shell -> $zsh_path (takes effect at your next login)"
      fi
      ;;
  esac
fi

# --- nvm and node ----------------------------------------------------------------
# install_nvm: run nvm's installer (also upgrades an existing install to NVM_VERSION).
# PROFILE=/dev/null: the installer must not edit shell files; .zshrc is a link into
# this repo and already sets nvm up (.zshenv: node on PATH, .zshrc: lazy nvm).
install_nvm() {
  curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/$NVM_VERSION/install.sh" \
    | PROFILE=/dev/null NVM_DIR="$NVM_DIR" bash
}
if [ -s "$NVM_DIR/nvm.sh" ]; then
  echo "ok:     $NVM_DIR (nvm $(sed -n 's/.*"version": *"\(.*\)".*/\1/p' "$NVM_DIR/package.json"))"
else
  echo "installing nvm $NVM_VERSION into $NVM_DIR"
  install_nvm
  echo "note: ignore nvm's \"add these lines\" hint above: .zshenv and .zshrc already set nvm up"
fi

# Global npm packages for every node version: must be in place before node is installed.
link default-packages "$NVM_DIR/default-packages"

# Node: install the current LTS when no version is installed yet. The first version
# becomes nvm's default, which .zshenv puts on PATH. default-packages come with it.
if compgen -G "$NVM_DIR/versions/node/v*" >/dev/null; then
  echo "ok:     node $(ls "$NVM_DIR/versions/node" | tr '\n' ' ')"
else
  echo "installing node (LTS) with nvm"
  # nvm.sh is not written for set -eu, so load and run it with those off.
  set +eu
  # shellcheck source=/dev/null
  . "$NVM_DIR/nvm.sh" --no-use
  nvm install --lts
  status=$?
  set -eu
  [ "$status" -eq 0 ] || { echo "error: nvm install --lts failed" >&2; exit 1; }
fi
