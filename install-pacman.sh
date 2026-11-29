#!/bin/bash

SUDO=''
if [ "$(id -u)" -ne 0 ]; then
  SUDO='sudo'
fi

$SUDO pacman -Syu --noconfirm --needed git zsh vim stow ripgrep curl tar base-devel wl-clipboard nodejs npm python python-pynvim neovim tree-sitter-cli

$SUDO npm install -g neovim

if [ ! -d "$HOME/dotfiles" ]; then
  git clone https://github.com/jaimexu8/dotfiles.git ~/dotfiles
fi

cd ~/dotfiles

./stow.sh

./agents/link.sh

$SUDO chsh -s "$(grep -m1 '/zsh$' /etc/shells)" "$(whoami)"
exec zsh
