#!/bin/bash

SUDO=''
if [ "$(id -u)" -ne 0 ]; then
  SUDO='sudo'
fi

$SUDO pacman -Syu --noconfirm --needed git zsh vim stow ripgrep curl tar base-devel wl-clipboard python python-pynvim neovim tree-sitter-cli ttf-hack-nerd ttf-nerd-fonts-symbols-mono noto-fonts-emoji eza zsh-autosuggestions zsh-syntax-highlighting

export NVM_DIR="$HOME/.nvm"
NVM_VERSION=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/nvm-sh/nvm/releases/latest | sed 's|.*/||')
curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | PROFILE=/dev/null bash
\. "$NVM_DIR/nvm.sh"
nvm install --lts
nvm alias default 'lts/*'
nvm use default

npm install -g neovim

if [ ! -d "$HOME/dotfiles" ]; then
  git clone https://github.com/jaimexu8/dotfiles.git ~/dotfiles
fi

cd ~/dotfiles

./stow.sh

./agents/link.sh

$SUDO chsh -s "$(grep -m1 '/zsh$' /etc/shells)" "$(whoami)"
exec zsh
