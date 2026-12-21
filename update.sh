#!/bin/sh
set -eu

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$REPO_DIR"

do_pull=1
sync_nvim=0
sync_packages=1
pulled_from=""

while [ $# -gt 0 ]; do
  case "$1" in
    --no-pull) do_pull=0 ;;
    --no-packages) sync_packages=0 ;;
    --nvim) sync_nvim=1 ;;
    --pulled-from)
      pulled_from="${2:-}"
      shift
      ;;
    -h|--help)
      echo "Usage: update.sh [--no-pull] [--no-packages] [--nvim]"
      exit 0
      ;;
    *)
      echo "update.sh: unknown option '$1'" >&2
      exit 1
      ;;
  esac
  shift
done

if [ "$do_pull" -eq 1 ]; then
  if [ -n "$(git status --porcelain)" ]; then
    echo "update.sh: uncommitted changes in $REPO_DIR; commit/stash first or pass --no-pull" >&2
    exit 1
  fi

  before_rev=$(git rev-parse HEAD)
  git pull --ff-only
  after_rev=$(git rev-parse HEAD)

  if [ "$before_rev" != "$after_rev" ]; then
    reexec_args="--no-pull"
    [ "$sync_nvim" -eq 1 ] && reexec_args="$reexec_args --nvim"
    [ "$sync_packages" -eq 0 ] && reexec_args="$reexec_args --no-packages"
    # shellcheck disable=SC2086
    exec "$REPO_DIR/update.sh" $reexec_args
  fi
fi

if ! command -v stow >/dev/null 2>&1; then
  echo "update.sh: stow is required (install GNU stow first)" >&2
  exit 1
fi

"$REPO_DIR/stow.sh"
"$REPO_DIR/agents/link.sh"
"$REPO_DIR/agents/install-skills-timer.sh"

is_wsl=0
if [ -r /proc/version ] && grep -qiE 'microsoft|wsl' /proc/version; then
  is_wsl=1
fi

os_name=$(uname -s)

have_readable() {
  for f in "$@"; do
    [ -r "$f" ] && return 0
  done
  return 1
}

run_pkg() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    echo "update.sh: need root to install packages; ran: $*" >&2
    return 1
  fi
}

sync_shell_packages() {
  need_eza=0
  need_autosuggest=0
  need_highlight=0

  command -v eza >/dev/null 2>&1 || need_eza=1
  if ! have_readable \
    /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
    /usr/local/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
    /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
    /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
  then
    need_autosuggest=1
  fi
  if ! have_readable \
    /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
    /usr/local/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
    /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
    /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
  then
    need_highlight=1
  fi

  if [ "$need_eza" -eq 0 ] && [ "$need_autosuggest" -eq 0 ] && [ "$need_highlight" -eq 0 ]; then
    echo "ok      shell packages"
    return 0
  fi

  missing=
  [ "$need_eza" -eq 1 ] && missing="$missing eza"
  [ "$need_autosuggest" -eq 1 ] && missing="$missing zsh-autosuggestions"
  [ "$need_highlight" -eq 1 ] && missing="$missing zsh-syntax-highlighting"
  echo "install missing shell packages:${missing}"

  if command -v brew >/dev/null 2>&1; then
    pkgs=
    [ "$need_eza" -eq 1 ] && pkgs="$pkgs eza"
    [ "$need_autosuggest" -eq 1 ] && pkgs="$pkgs zsh-autosuggestions"
    [ "$need_highlight" -eq 1 ] && pkgs="$pkgs zsh-syntax-highlighting"
    # shellcheck disable=SC2086
    brew install $pkgs
    return 0
  fi

  if command -v apt-get >/dev/null 2>&1; then
    run_pkg apt-get update -qq
    pkgs=
    [ "$need_autosuggest" -eq 1 ] && pkgs="$pkgs zsh-autosuggestions"
    [ "$need_highlight" -eq 1 ] && pkgs="$pkgs zsh-syntax-highlighting"
    if [ -n "$pkgs" ]; then
      # shellcheck disable=SC2086
      run_pkg apt-get install -y $pkgs
    fi
    if [ "$need_eza" -eq 1 ]; then
      run_pkg apt-get install -y eza || echo "update.sh: eza unavailable via apt; ls fallback stays active"
    fi
    return 0
  fi

  if command -v dnf >/dev/null 2>&1; then
    pkgs=
    [ "$need_autosuggest" -eq 1 ] && pkgs="$pkgs zsh-autosuggestions"
    [ "$need_highlight" -eq 1 ] && pkgs="$pkgs zsh-syntax-highlighting"
    if [ -n "$pkgs" ]; then
      # shellcheck disable=SC2086
      run_pkg dnf install -y $pkgs || echo "update.sh: some zsh plugins unavailable via dnf"
    fi
    if [ "$need_eza" -eq 1 ]; then
      run_pkg dnf install -y eza || echo "update.sh: eza unavailable via dnf; ls fallback stays active"
    fi
    return 0
  fi

  echo "update.sh: no supported package manager found for:${missing}" >&2
  return 0
}

if [ "$sync_packages" -eq 1 ]; then
  sync_shell_packages
fi

sync_wezterm_link() {
  target="$HOME/.config/wezterm/wezterm.lua"
  src="$REPO_DIR/wezterm/wezterm.lua"
  mkdir -p "$(dirname "$target")"
  if [ -L "$target" ] && [ "$(readlink "$target")" = "$src" ]; then
    echo "ok      $target"
    return
  fi
  rm -f "$target"
  ln -s "$src" "$target"
  echo "linked  $target -> $src"
}

if [ "$is_wsl" -eq 1 ]; then
  if command -v cmd.exe >/dev/null 2>&1 && command -v wslpath >/dev/null 2>&1; then
    win_profile=$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')
    if [ -n "$win_profile" ]; then
      win_home=$(wslpath "$win_profile" 2>/dev/null || true)
      if [ -n "$win_home" ] && { [ -e "$win_home/.wezterm.lua" ] || [ -d "$win_home/.config/wezterm" ] || [ -d "/mnt/c/Program Files/WezTerm" ]; }; then
        if [ -f "$win_home/.config/wezterm/wezterm.lua" ] && [ ! -e "$win_home/.wezterm.lua" ]; then
          dst="$win_home/.config/wezterm/wezterm.lua"
        else
          dst="$win_home/.wezterm.lua"
        fi
        if [ -f "$dst" ] && cmp -s "$REPO_DIR/wezterm/wezterm.lua" "$dst"; then
          echo "ok      $dst"
        else
          cp "$REPO_DIR/wezterm/wezterm.lua" "$dst"
          echo "copied  $dst"
        fi
      fi
    fi
  fi
elif [ "$os_name" = "Darwin" ]; then
  if [ -d "/Applications/WezTerm.app" ] || command -v wezterm >/dev/null 2>&1 || [ -e "$HOME/.config/wezterm" ] || [ -e "$HOME/.wezterm.lua" ]; then
    sync_wezterm_link
  fi
elif [ "$os_name" = "Linux" ]; then
  if command -v wezterm >/dev/null 2>&1 || [ -d "$HOME/.config/wezterm" ]; then
    sync_wezterm_link
  fi
fi

nvim_plugins_need_sync() {
  lockfile="$REPO_DIR/nvim/.config/nvim/lazy-lock.json"
  lazy_dir="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
  [ -f "$lockfile" ] || return 1

  while IFS=' ' read -r name want; do
    [ -n "$name" ] || continue
    plugin_dir="$lazy_dir/$name"
    [ -d "$plugin_dir/.git" ] || return 0
    have=$(git -C "$plugin_dir" rev-parse HEAD 2>/dev/null || true)
    [ "$have" = "$want" ] || return 0
  done <<EOF
$(awk '
  /"commit"/ {
    line = $0
    sub(/^[[:space:]]*"/, "", line)
    name = line
    sub(/".*$/, "", name)
    sub(/.*"commit"[[:space:]]*:[[:space:]]*"/, "", line)
    commit = line
    sub(/".*$/, "", commit)
    if (name != "" && commit != "") print name, commit
  }
' "$lockfile")
EOF
  return 1
}

if command -v nvim >/dev/null 2>&1; then
  if [ "$sync_nvim" -eq 1 ] || nvim_plugins_need_sync; then
    nvim --headless "+Lazy! restore" +qa
    echo "synced  neovim plugins"
  else
    echo "ok      neovim plugins"
  fi
fi
