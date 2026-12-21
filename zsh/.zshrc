if command -v fastfetch >/dev/null 2>&1; then
  fastfetch --key-padding-left 5
fi

setopt PROMPT_SUBST INTERACTIVE_COMMENTS

_prompt_git() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return
  local branch dirty=
  branch=$(git symbolic-ref --quiet --short HEAD 2>/dev/null) \
    || branch=$(git rev-parse --short HEAD 2>/dev/null) \
    || return
  git diff --quiet --ignore-submodules HEAD -- 2>/dev/null || dirty='%F{#eb6f92}*%f'
  print -n " %F{#3e8fb0}${branch}%f${dirty}"
}

PROMPT='%F{#c4a7e7}%n%f%F{#6e6a86}@%m%f %F{#9ccfd8}%~%f$(_prompt_git) %F{#6e6a86}%#%f '

alias ..="cd .."
alias ...="cd ../.."

if command -v eza >/dev/null 2>&1; then
  alias ls='eza --group-directories-first --icons=auto'
  alias ll='eza -lah --group-directories-first --icons=auto --git'
  alias la='eza -la --group-directories-first --icons=auto'
  alias lt='eza --tree --level=2 --icons=auto --group-directories-first'
elif [[ "$OSTYPE" == "darwin"* ]]; then
  alias ls="ls -G"
  alias ll="ls -lah -G"
else
  alias ls="ls --color=auto"
  alias ll="ls -lah --color=auto"
fi

yank() {
  [ -f "${1:-}" ] || { echo "Usage: yank <file>" >&2; return 1; }
  printf "\033]52;c;%s\a" "$(base64 < "$1" | tr -d '\n')"
  echo "yank: copied $1 to clipboard"
}

dotupdate() {
  "$HOME/dotfiles/update.sh" "$@" || return $?
  source "$HOME/.zshrc"
}

HISTFILE="$HOME/.zsh_history"
HISTSIZE=12000
SAVEHIST=10000
setopt EXTENDED_HISTORY INC_APPEND_HISTORY HIST_IGNORE_ALL_DUPS HIST_REDUCE_BLANKS SHARE_HISTORY

autoload -Uz compinit && compinit
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}'

[[ -t 0 ]] && stty -ixon
bindkey -e
bindkey '^[[1;5C' forward-word
bindkey '^[[1;5D' backward-word
bindkey '^[Oc' forward-word
bindkey '^[Od' backward-word
bindkey '^[[1;3C' forward-word
bindkey '^[[1;3D' backward-word
bindkey '^[[3;5~' kill-word
bindkey '^H' backward-kill-word
bindkey '^[[3~' delete-char
bindkey '^[[H' beginning-of-line
bindkey '^[OH' beginning-of-line
bindkey '^[[F' end-of-line
bindkey '^[OF' end-of-line

export PATH="$HOME/.local/bin:$PATH"
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && . "$NVM_DIR/bash_completion"

export ANI_CLI_DOWNLOAD_DIR="$HOME/Movies/Anime"
if [[ "$(uname -r)" == *WSL2* ]] || [[ "$(uname -s)" == Linux ]]; then
  export ANI_CLI_PLAYER=mpv
fi

ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=#6e6a86'
ZSH_AUTOSUGGEST_STRATEGY=(history completion)

for _p in zsh-autosuggestions zsh-syntax-highlighting; do
  for _dir in /opt/homebrew/share /usr/local/share /usr/share; do
    if [ -r "$_dir/$_p/$_p.zsh" ]; then
      . "$_dir/$_p/$_p.zsh"
      break
    fi
  done
done
unset _p _dir
