#!/bin/bash
set -eu

if ! command -v brew >/dev/null 2>&1; then
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

for BREW in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  [ -x "$BREW" ] && break
done
eval "$("$BREW" shellenv)"
if ! grep -qF 'brew shellenv' ~/.zprofile 2>/dev/null; then
  echo "eval \"\$($BREW shellenv)\"" >> ~/.zprofile
fi

brew install stow ripgrep neovim node tree-sitter-cli python

npm install -g neovim
python3 -m pip install --user --break-system-packages pynvim

if [ ! -d "$HOME/dotfiles" ]; then
  git clone https://github.com/jaimexu8/dotfiles.git ~/dotfiles
fi

cd ~/dotfiles

./stow.sh

./agents/link.sh

exec zsh
