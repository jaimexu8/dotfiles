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

brew install stow ripgrep neovim tree-sitter-cli python eza zsh-autosuggestions zsh-syntax-highlighting
brew install --cask font-hack-nerd-font font-symbols-only-nerd-font

export NVM_DIR="$HOME/.nvm"
NVM_VERSION=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/nvm-sh/nvm/releases/latest | sed 's|.*/||')
curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" | PROFILE=/dev/null bash
set +eu
\. "$NVM_DIR/nvm.sh"
nvm install --lts
nvm alias default 'lts/*'
nvm use default
set -eu

npm install -g neovim
python3 -m pip install --user --break-system-packages pynvim

if [ ! -d "$HOME/dotfiles" ]; then
  git clone https://github.com/jaimexu8/dotfiles.git ~/dotfiles
fi

cd ~/dotfiles

./stow.sh

./agents/link.sh

exec zsh
