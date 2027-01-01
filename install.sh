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
#   - Debian/Ubuntu: only missing apt packages are installed;
#   - Homebrew is only installed when no brew is found;
#   - third-party formulae are only trusted when brew does not trust them yet;
#   - brew bundle only installs what is missing;
#   - the login shell is only switched when it is not zsh yet;
#   - nvm is only installed when missing (upgrade nvm by running its
#     installer again, see install_nvm below);
#   - node NODE_VERSION is only installed when missing, and nvm's default
#     alias is only changed when it is not NODE_VERSION yet;
#   - default-packages missing from the default node are installed;
#   - global skills (global-skills) are only added when missing;
#   - ~/.pi/agent/models.json is only rewritten when pi/models.base.json + the machine's
#     models.local.json give something different (see pi/sync-models.sh);
#   - ~/.pi/agent/settings.json is only rewritten when the shared settings in
#     pi/settings.base.json are not in it yet (see pi/sync-settings.sh);
#   - agent-browser's Chrome and its Linux libraries are only installed when missing.
# Keep it this way when adding steps: check before you change.
#
# Requires git and curl (installed with apt on Debian/Ubuntu); fails before
# changing anything else if one is missing.
# Installs Homebrew, nvm and node when missing; zsh comes from the Brewfile.
# Usage: ./install.sh          (NO_BREW=1 ./install.sh skips brew bundle)
#
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

NVM_VERSION=v0.42.0                      # https://github.com/nvm-sh/nvm/releases
NODE_VERSION=v26.15.1                    # nvm's default node on every machine
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"

# --- Debian/Ubuntu system packages ---------------------------------------------------
# Homebrew on Linux needs these (https://docs.brew.sh/Homebrew-on-Linux#requirements);
# git and curl are also used by this script. Other distros: install them by hand.
APT_PACKAGES=(build-essential procps curl file git)
if [ "$(uname)" = Linux ] && [ -f /etc/debian_version ]; then
  apt_missing=()
  for pkg in "${APT_PACKAGES[@]}"; do
    dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed" || apt_missing+=("$pkg")
  done
  if [ ${#apt_missing[@]} -eq 0 ]; then
    echo "ok:     apt packages ${APT_PACKAGES[*]}"
  else
    if [ "$(id -u)" -eq 0 ]; then
      sudo=()
    elif [ -t 0 ] || sudo -n true 2>/dev/null; then
      sudo=(sudo)
    else
      echo "error: missing apt packages: ${apt_missing[*]}; run ./install.sh in a terminal (sudo asks for your password)" >&2
      exit 1
    fi
    echo "installing apt packages: ${apt_missing[*]} (sudo may ask for your password)"
    "${sudo[@]}" apt update -qq
    "${sudo[@]}" env DEBIAN_FRONTEND=noninteractive apt install -y -qq "${apt_missing[@]}"
  fi
fi

# Required tools: stop before changing anything if one is missing.
missing=()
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

# --- Homebrew --------------------------------------------------------------------
# Same folders as .zshenv looks in: macOS Apple Silicon, macOS Intel, Linux.
BREW_CANDIDATES=(/opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew "$HOME/.linuxbrew/bin/brew")

# find_brew: print the brew command, also when it is installed but not on PATH yet
find_brew() {
  local b
  if command -v brew >/dev/null 2>&1; then command -v brew; return 0; fi
  for b in "${BREW_CANDIDATES[@]}"; do
    if [ -x "$b" ]; then echo "$b"; return 0; fi
  done
  return 1
}

if brew_cmd="$(find_brew)"; then
  echo "ok:     $brew_cmd"
else
  if [ ! -t 0 ]; then
    # The Homebrew installer asks for confirmation and the sudo password.
    echo "error: Homebrew is not installed; run ./install.sh in a terminal to install it" >&2
    exit 1
  fi
  echo "installing Homebrew (it asks for confirmation and your sudo password)"
  # Same installer on macOS and Linux. On macOS it also installs the Xcode Command
  # Line Tools, which provide the real git used below.
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  brew_cmd="$(find_brew)" || { echo "error: Homebrew install failed: no brew found" >&2; exit 1; }
fi
# Put brew on PATH for the rest of this script. Not written to ~/.bashrc or any
# other file: .zshenv sets up Homebrew for every zsh.
eval "$("$brew_cmd" shellenv)"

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
# Brew refuses formulae from third-party taps until they are trusted. Trust each formula
# the Brewfile takes from such a tap (not the whole tap), so brew bundle can install it.
BREW_TRUSTED_FORMULAE=(oven-sh/bun/bun)
if [ -z "${NO_BREW:-}" ]; then
  trusted="$(brew trust --json v1)"
  for formula in "${BREW_TRUSTED_FORMULAE[@]}"; do
    if grep -qF "\"$formula\"" <<<"$trusted"; then
      echo "ok:     brew trusts $formula"
    else
      brew trust --formula "$formula"
    fi
  done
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

# Node: install NODE_VERSION when missing (default-packages come with it) and make it
# nvm's default, which .zshenv puts on PATH. Older versions are left installed.
# nvm.sh is not written for set -eu, so load and run it with those off.
set +eu
# shellcheck source=/dev/null
. "$NVM_DIR/nvm.sh" --no-use
set -eu
if [ -d "$NVM_DIR/versions/node/$NODE_VERSION" ]; then
  echo "ok:     node $NODE_VERSION"
else
  echo "installing node $NODE_VERSION with nvm"
  set +eu
  nvm install "$NODE_VERSION"
  status=$?
  set -eu
  [ "$status" -eq 0 ] || { echo "error: nvm install $NODE_VERSION failed" >&2; exit 1; }
fi
if [ "$(cat "$NVM_DIR/alias/default" 2>/dev/null)" = "$NODE_VERSION" ]; then
  echo "ok:     nvm default $NODE_VERSION"
else
  set +eu
  nvm alias default "$NODE_VERSION" >/dev/null
  status=$?
  set -eu
  [ "$status" -eq 0 ] || { echo "error: nvm alias default $NODE_VERSION failed" >&2; exit 1; }
  echo "set:    nvm default -> $NODE_VERSION"
fi

# Put nvm's default node on PATH for the rest of this script (nvm is not loaded in bash).
set +eu
# shellcheck source=/dev/null
. "$NVM_DIR/nvm.sh" --no-use
nvm use --silent default
status=$?
set -eu
[ "$status" -eq 0 ] || { echo "error: nvm use default failed" >&2; exit 1; }

# default-packages only come with a new `nvm install`: add the ones the default node lacks.
pkg_missing=()
while read -r pkg _ || [ -n "$pkg" ]; do   # || ...: also read a last line without newline
  case "$pkg" in ''|'#'*) continue ;; esac
  npm ls -g --depth=0 "$pkg" >/dev/null 2>&1 || pkg_missing+=("$pkg")
done < "$DOTFILES/default-packages"
if [ ${#pkg_missing[@]} -eq 0 ]; then
  echo "ok:     default-packages in node $(node --version)"
else
  echo "installing global npm packages: ${pkg_missing[*]}"
  npm install -g "${pkg_missing[@]}"
fi

# --- Global agent skills (pi) ------------------------------------------------------
# global-skills lists them; the skills CLI has no restore for global skills.
# Installed = any global skill folder (tracked, modified or hand-made), so none is ever
# overwritten; "missing" (in the lock, folder gone) is added again. If the list cannot be
# read, stop: treating it as empty would reinstall every skill.
if ! skills_json="$(npx -y skills ls -g --json 2>/dev/null)" \
  || ! installed_skills="$(node -e '
      for (const k of JSON.parse(process.argv[1])) if (k.status !== "missing") console.log(k.name)
    ' "$skills_json")"; then
  echo "error: could not list global skills (npx skills ls -g --json); check network and npm" >&2
  exit 1
fi
listed_skills=()
while read -r src skill _ || [ -n "$src" ]; do   # || ...: also read a last line without newline
  case "$src" in ''|'#'*) continue ;; esac
  if [ -z "$skill" ]; then
    echo "error: global-skills: line '$src' has no skill name" >&2
    exit 1
  fi
  listed_skills+=("$skill")
  if grep -qxF "$skill" <<<"$installed_skills"; then
    echo "ok:     skill $skill"
  else
    echo "adding skill $skill from $src"
    npx -y skills add "$src" -g -y -a pi --skill "$skill"
  fi
done < "$DOTFILES/global-skills"
while read -r skill; do
  [ -n "$skill" ] || continue
  # ${a[@]+...}: an empty array is "unbound" under set -u in bash < 4.4 (macOS /bin/bash)
  printf '%s\n' ${listed_skills[@]+"${listed_skills[@]}"} | grep -qxF "$skill" \
    || echo "note: global skill $skill is not in global-skills (keep it there, or: npx skills rm -g $skill)"
done <<<"$installed_skills"

# --- pi models (models.json) -------------------------------------------------------
# Shared model list in pi/models.base.json, per-machine URL/keys in ~/.pi/agent/models.local.json.
"$DOTFILES/pi/sync-models.sh"

# --- pi settings (settings.json) ---------------------------------------------------
# Shared settings in pi/settings.base.json; pi's own state in the file is kept.
"$DOTFILES/pi/sync-settings.sh"

# --- agent-browser: Chrome for Testing and its Linux libraries ----------------------
# `agent-browser install` checks the network for the newest Chrome on every run, so only
# run it when no Chrome is downloaded yet.
AB_BROWSERS="$HOME/.agent-browser/browsers"
# agent-browser unpacks Chrome in place, so an interrupted download leaves a half Chrome
# that it (and find_ab_chrome) would take as installed. ab_install marks the download;
# a marker left behind means it was interrupted, and the next run removes what it unpacked
# (a re-downloadable cache, nothing of yours).
AB_MARKER="$AB_BROWSERS/.install-sh-downloading"
# ab_install [--with-deps]: run agent-browser install under the marker
ab_install() {
  mkdir -p "$AB_BROWSERS"
  touch "$AB_MARKER"
  agent-browser install "$@"
  rm -f "$AB_MARKER"
}
if [ -e "$AB_MARKER" ]; then
  while IFS= read -r partial; do
    echo "removing interrupted Chrome download: $partial"
    rm -rf "$partial"
  done < <(find "$AB_BROWSERS" -mindepth 1 -maxdepth 1 -type d -name 'chrome-*' -newer "$AB_MARKER")
  rm -f "$AB_MARKER"
fi
# find_ab_chrome: print the downloaded Chrome binary (same layouts agent-browser looks for)
find_ab_chrome() {
  [ -d "$AB_BROWSERS" ] || return 1
  find "$AB_BROWSERS" -maxdepth 6 -type f \
    \( -path '*/chrome' -o -name 'Google Chrome for Testing' \) -perm -u+x 2>/dev/null | head -1 | grep .
}
if ! command -v agent-browser >/dev/null 2>&1; then
  echo "note: agent-browser is not installed; it should come from default-packages"
else
  if ab_chrome="$(find_ab_chrome)"; then
    echo "ok:     agent-browser Chrome $ab_chrome"
  else
    echo "installing Chrome for agent-browser"
    ab_install
    ab_chrome="$(find_ab_chrome)" || { echo "error: agent-browser install left no Chrome" >&2; exit 1; }
  fi
  # Linux: Chrome needs system libraries; `install --with-deps` adds them with sudo.
  if [ "$(uname)" = Linux ]; then
    if ! ldd "$ab_chrome" 2>/dev/null | grep -q 'not found'; then
      echo "ok:     agent-browser Chrome libraries"
    elif [ "$(id -u)" -eq 0 ] || [ -t 0 ] || sudo -n true 2>/dev/null; then
      echo "installing Chrome libraries for agent-browser (sudo may ask for your password)"
      ab_install --with-deps   # also downloads a newer Chrome if there is one
    else
      echo "note: Chrome libraries for agent-browser are missing; run ./install.sh in a terminal (sudo asks for your password)"
    fi
  fi
fi
