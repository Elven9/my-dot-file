# ~/.zshrc: interactive shells only, loaded after ~/.zshenv and ~/.zprofile.
#
# Environment variables live in .zshenv. This file is for the interactive
# shell: prompt, plugins, completion, aliases and shell tools.
#
# Same file on macOS and Linux: anything that may be missing on a machine is
# loaded only if it exists. Settings for one machine: ~/.zshrc.local.

# Powerlevel10k instant prompt. Keep close to the top: anything that may ask
# for input (passwords, [y/n]) must go above this block.
if [[ -r ${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh ]]; then
  source ${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh
fi

# --- Oh My Zsh (installed by install.sh) ------------------------------------
ZSH=$HOME/.oh-my-zsh
ZSH_THEME="powerlevel10k/powerlevel10k"
zstyle ':omz:update' mode reminder      # remind me to update; never update by itself

plugins=(
  # Built into Oh My Zsh (each does nothing if its tool is missing)
  git
  git-commit
  docker
  docker-compose
  npm

  # Cloned into $ZSH/custom/plugins by install.sh
  zsh-autosuggestions
  zsh-syntax-highlighting               # must stay last
)

ZSH_HIGHLIGHT_HIGHLIGHTERS=(main brackets pattern cursor)

if [[ -r $ZSH/oh-my-zsh.sh ]]; then
  source $ZSH/oh-my-zsh.sh              # also runs compinit
else
  print -u2 "zshrc: Oh My Zsh not found in $ZSH; run install.sh from the dotfiles repo"
fi

# Prompt settings (run `p10k configure` or edit .p10k.zsh in the dotfiles repo)
[[ -r ${ZDOTDIR:-$HOME}/.p10k.zsh ]] && source ${ZDOTDIR:-$HOME}/.p10k.zsh

# --- nvm (lazy) -----------------------------------------------------------------
# Loading nvm.sh takes about half a second, so it is loaded the first time
# `nvm` is run. node, npm and global npm tools work before that: .zshenv puts
# the default node version on PATH.
if [[ -s $NVM_DIR/nvm.sh ]]; then
  nvm() {
    unfunction nvm
    source $NVM_DIR/nvm.sh
    [[ -s $NVM_DIR/bash_completion ]] && source $NVM_DIR/bash_completion
    nvm "$@"
  }
fi

# --- pnpm completion ---------------------------------------------------------------
# `pnpm completion zsh` starts node (slow), so its output is cached and only
# made again when pnpm is newer than the cache (after a pnpm update).
if (( $+commands[pnpm] )); then
  _pnpm_comp=${XDG_CACHE_HOME:-$HOME/.cache}/zsh/pnpm-completion.zsh
  if [[ ! -s $_pnpm_comp || $commands[pnpm] -nt $_pnpm_comp ]]; then
    mkdir -p ${_pnpm_comp:h}
    pnpm completion zsh >| $_pnpm_comp 2>/dev/null || rm -f $_pnpm_comp
  fi
  [[ -s $_pnpm_comp ]] && source $_pnpm_comp
  unset _pnpm_comp
fi

# --- Tools ----------------------------------------------------------------------
# zoxide: `z foo` jumps to the most used folder matching foo, `zi` picks one
(( $+commands[zoxide] )) && eval "$(zoxide init zsh)"

# --- Aliases ----------------------------------------------------------------------
(( $+commands[eza] )) && alias ls="eza --icons=always"
(( $+commands[bat] )) && alias cat="bat -p"

# Git
alias glt='git log --oneline --decorate --graph --all'
alias glta='git log --graph --pretty='\''%Cred%h%Creset -%C(auto)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset'\'' --all'
[[ -r $HOME/.ssh/synokey ]] && alias synogit='GIT_SSH_COMMAND="ssh -i $HOME/.ssh/synokey" git'

# --- Not in the repo --------------------------------------------------------------
# Settings for this machine only.
[[ -r $HOME/.zshrc.local ]] && source $HOME/.zshrc.local

return 0
