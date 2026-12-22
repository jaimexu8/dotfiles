#!/bin/sh
set -eu

cd "$(dirname "$0")"

PACKAGES="git nvim zsh ssh tmux"

mkdir -p ~/.config ~/.ssh/sockets
chmod 700 ~/.ssh ~/.ssh/sockets

for pkg in $PACKAGES; do
  find "$pkg" -type f | while read -r src; do
    target="$HOME/${src#*/}"
    if [ -L "$target" ] || { [ -e "$target" ] && [ ! "$target" -ef "$src" ]; }; then
      rm "$target"
    fi
  done
done

stow -R $PACKAGES
chmod 600 ssh/.ssh/config ssh/.ssh/hosts
