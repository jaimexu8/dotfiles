#!/bin/bash

SUDO=''
if [ "$(id -u)" -ne 0 ]; then
  SUDO='sudo'
fi

ARCH=$(uname -m)
if [ "$ARCH" = "x86_64" ]; then
  NVIM_RELEASE="nvim-linux-x86_64"
elif [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
  NVIM_RELEASE="nvim-linux-arm64"
else
  echo "Unsupported architecture: $ARCH"
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

$SUDO apt update
$SUDO apt install -y git zsh vim stow ripgrep curl tar xz-utils ca-certificates build-essential wl-clipboard python3 python3-pip python3-venv fontconfig fonts-noto-color-emoji zsh-autosuggestions zsh-syntax-highlighting
$SUDO apt install -y eza || true

export NVM_DIR="$HOME/.nvm"
NVM_VERSION=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/nvm-sh/nvm/releases/latest | sed 's|.*/||')
curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | PROFILE=/dev/null bash
\. "$NVM_DIR/nvm.sh"
nvm install --lts
nvm alias default 'lts/*'
nvm use default

npm install -g neovim tree-sitter-cli
python3 -m pip install --user --break-system-packages pynvim 2>/dev/null || python3 -m pip install --user pynvim

curl -LO "https://github.com/neovim/neovim/releases/latest/download/${NVIM_RELEASE}.tar.gz"
$SUDO tar -C /opt -xzf "${NVIM_RELEASE}.tar.gz"
$SUDO ln -sf "/opt/${NVIM_RELEASE}/bin/nvim" /usr/local/bin/nvim
rm "${NVIM_RELEASE}.tar.gz"

for FONT in Hack NerdFontsSymbolsOnly; do
  mkdir -p "$HOME/.local/share/fonts/$FONT"
  curl -fsSL "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/${FONT}.tar.xz" \
    | tar -xJf - -C "$HOME/.local/share/fonts/$FONT" --wildcards '*.ttf'
done
fc-cache -f

if [ ! -d "$HOME/dotfiles" ]; then
  git clone https://github.com/jaimexu8/dotfiles.git ~/dotfiles
fi

cd ~/dotfiles

./stow.sh

./agents/link.sh

$SUDO chsh -s $(which zsh) $(whoami)
exec zsh

