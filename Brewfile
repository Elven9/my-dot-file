# Essential CLI tools for my setup
# Install all:   brew bundle --file=Brewfile
# Check status:  brew bundle check --file=Brewfile

# Formulae from third-party taps must also be listed in BREW_TRUSTED_FORMULAE
# (install.sh), or brew refuses to install them.
tap "oven-sh/bun"

brew "zsh"      # shell (same version on macOS and Linux)
brew "neovim"   # nvim - editor
brew "yazi"     # terminal file manager
brew "ripgrep"  # rg - fast recursive search
brew "fd"       # fast file finder (yazi `s` filename search)
brew "jq"       # JSON processor
brew "just"     # command runner (https://github.com/casey/just)
brew "eza"      # modern ls (aliased as ls in .zshrc)
brew "bat"      # cat with syntax highlighting (aliased as cat in .zshrc)
brew "zoxide"   # z - jump to frequently used folders
brew "go"       # Go toolchain (golang)
brew "gh"       # GitHub CLI (https://cli.github.com)
brew "nats"     # NATS CLI for NATS Server and JetStream (https://github.com/nats-io/natscli)
brew "rustfs-cli" # S3-compatible CLI client for RustFS (https://github.com/rustfs/cli)
brew "openfortivpn" # FortiGate SSL VPN client (https://github.com/adrienverge/openfortivpn)
brew "oven-sh/bun/bun" # bun - JavaScript runtime & package manager (https://bun.sh)

# macOS only (casks and mole don't exist on Linux)
if OS.mac?
  brew "mole"     # mo - macOS cleanup & optimization tool

  cask "bruno"    # API client (Postman alternative)
end
