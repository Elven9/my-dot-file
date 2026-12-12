# ~/.zprofile: login shells only, loaded after ~/.zshenv and the system's /etc/zprofile.
#
# Environment variables do not go here; they all live in .zshenv.
#
# System login files may reorder or reset PATH between ~/.zshenv and this file
# (macOS path_helper moves /usr/bin in front of Homebrew; some Linux distros
# load /etc/profile). Loading .zshenv again puts our PATH order back.
source ${ZDOTDIR:-$HOME}/.zshenv
