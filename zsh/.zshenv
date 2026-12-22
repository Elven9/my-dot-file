# ~/.zshenv
#
# Loaded by EVERY zsh: login and interactive shells, scripts, `zsh -c`,
# `ssh host cmd`, scp/rsync. All environment variables live here, so every
# kind of shell on every machine sees the same environment.
#
# Rules for this file:
#   - same file on macOS and Linux: check the machine at runtime, never
#     hard-code one machine's layout;
#   - fast: no subprocesses (it runs for every shell and script);
#   - silent: never print anything (output breaks scp/rsync);
#   - environment only: aliases, prompt, plugins and nvm loading go in .zshrc.

# No duplicate entries, even when this file is loaded again (see .zprofile).
typeset -U path PATH
typeset -TUx INFOPATH infopath

# --- Homebrew (required on macOS and Linux) --------------------------------
# Same result as `eval "$(brew shellenv)"`, without starting brew every time.
unset HOMEBREW_PREFIX
for _prefix in /opt/homebrew /usr/local /home/linuxbrew/.linuxbrew "$HOME/.linuxbrew"; do
  if [[ -x $_prefix/bin/brew ]]; then
    export HOMEBREW_PREFIX=$_prefix
    break
  fi
done
unset _prefix
if [[ -n $HOMEBREW_PREFIX ]]; then
  export HOMEBREW_CELLAR=$HOMEBREW_PREFIX/Cellar
  # Apple Silicon keeps the brew repo in the prefix; Intel Mac and Linux in <prefix>/Homebrew
  if [[ -d $HOMEBREW_PREFIX/Homebrew ]]; then
    export HOMEBREW_REPOSITORY=$HOMEBREW_PREFIX/Homebrew
  else
    export HOMEBREW_REPOSITORY=$HOMEBREW_PREFIX
  fi
  infopath=($HOMEBREW_PREFIX/share/info $infopath)
fi

# --- Node (nvm) --------------------------------------------------------------
# Put nvm's default node version on PATH without loading nvm (slow): node, npm
# and global npm tools then work in every shell, also scripts and ssh commands.
# .zshrc loads nvm itself the first time `nvm` is run.
export NVM_DIR=$HOME/.nvm
_node_bin=()
if [[ -r $NVM_DIR/alias/default ]]; then
  _node_v=$(<$NVM_DIR/alias/default)                     # e.g. 26.3.0, 26, node, lts/*
  [[ -n $_node_v && -f $NVM_DIR/alias/$_node_v ]] && _node_v=$(<$NVM_DIR/alias/$_node_v)
  [[ $_node_v == (node|stable|lts/*) ]] && _node_v=      # newest installed version
  _node_bin=( $NVM_DIR/versions/node/v${_node_v#v}*/bin(N/nOn[1]) )
fi
unset _node_v

# --- pnpm --------------------------------------------------------------------
# pnpm itself is a global npm package (default-packages). PNPM_HOME is where
# `pnpm add -g` puts global packages; their commands go in $PNPM_HOME/bin
# (pnpm 12), which pnpm requires on PATH.
export PNPM_HOME=$HOME/.local/share/pnpm

# --- PATH ------------------------------------------------------------------
# First match wins. (N) drops a folder that does not exist on this machine.
path=(
  $_node_bin
  $PNPM_HOME/bin
  $HOME/.local/bin(N)
  $HOME/tools/bin(N)
  ${HOMEBREW_PREFIX:+$HOMEBREW_PREFIX/bin}
  ${HOMEBREW_PREFIX:+$HOMEBREW_PREFIX/sbin}
  $HOME/go/bin(N)
  $path
)
unset _node_bin

# --- Tools -----------------------------------------------------------------
export GPG_TTY=$TTY             # gpg asks for passphrases on this terminal

if (( $+commands[code] )); then
  export HOMEBREW_EDITOR="code -r"
fi

# --- Not in the repo ---------------------------------------------------------
# Settings for this machine only.
[[ -r $HOME/.zshenv.local ]] && source $HOME/.zshenv.local

return 0
