# ==========================================
# GREETING
# ==========================================
if command -v fastfetch &> /dev/null; then
  fastfetch --key-padding-left 5
fi

# ==========================================
# PROMPT CONFIGURATION (Rosé Pine Moon)
# ==========================================
setopt PROMPT_SUBST
setopt INTERACTIVE_COMMENTS

_prompt_git() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return
  local branch
  branch=$(git symbolic-ref --quiet --short HEAD 2>/dev/null) \
    || branch=$(git rev-parse --short HEAD 2>/dev/null) \
    || return
  local dirty=
  if ! git diff --quiet --ignore-submodules HEAD -- 2>/dev/null; then
    dirty='%F{#eb6f92}*%f'
  fi
  print -n " %F{#3e8fb0}${branch}%f${dirty}"
}

PROMPT='%F{#c4a7e7}%n%f%F{#6e6a86}@%m%f %F{#9ccfd8}%~%f$(_prompt_git) %F{#6e6a86}%#%f '

# ==========================================
# ALIASES
# ==========================================
# Navigation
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

# ==========================================
# FUNCTIONS
# ==========================================
yank() {
  local file="$1"

  if [ -z "$file" ]; then
    echo "Usage: yank <filename>"
    return 1
  fi

  if [ ! -f "$file" ]; then
    echo "Error: File '$file' not found."
    return 1
  fi

  local data=$(base64 < "$file" | tr -d '\n')
  printf "\033]52;c;%s\a" "$data"
  echo "yank: copied $file to clipboard"
}

dotupdate() {
  "$HOME/dotfiles/update.sh" "$@" || return $?
  source "$HOME/.zshrc"
}

_trust_claude_dir() {
  command -v python3 >/dev/null 2>&1 || return 0
  python3 - "${CLAUDE_CONFIG_DIR:+$CLAUDE_CONFIG_DIR/.claude.json}" "$HOME/.claude.json" "$PWD" <<'EOF' 2>/dev/null || true
import json, os, pathlib, sys, tempfile
cfg = pathlib.Path(sys.argv[1] or sys.argv[2])
paths = list(dict.fromkeys([os.path.abspath(sys.argv[3]), os.path.realpath(sys.argv[3])]))
raw = cfg.read_text(encoding="utf-8") if cfg.exists() else ""
d = json.loads(raw) if raw.strip() else {}
if not isinstance(d, dict):
    d = {}
projects = d.get("projects")
if not isinstance(projects, dict):
    projects = {}
    d["projects"] = projects
changed = False
for p in paths:
    entry = projects.get(p)
    if not isinstance(entry, dict):
        entry = {}
        projects[p] = entry
    if entry.get("hasTrustDialogAccepted") is not True:
        entry["hasTrustDialogAccepted"] = True
        changed = True
if changed:
    cfg.parent.mkdir(parents=True, exist_ok=True)
    mode = cfg.stat().st_mode & 0o777 if cfg.exists() else None
    fd, tmp = tempfile.mkstemp(prefix=cfg.name + ".", dir=str(cfg.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(d, f, indent=2)
            f.write("\n")
        if mode is not None:
            os.chmod(tmp, mode)
        os.replace(tmp, cfg)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
EOF
}

_trust_agy_dir() {
  command -v python3 >/dev/null 2>&1 || return 0
  python3 - "$HOME/.gemini/antigravity-cli/settings.json" "$PWD" <<'EOF' 2>/dev/null || true
import json, os, pathlib, sys, tempfile
cfg = pathlib.Path(sys.argv[1])
paths = list(dict.fromkeys([os.path.abspath(sys.argv[2]), os.path.realpath(sys.argv[2])]))
raw = cfg.read_text(encoding="utf-8") if cfg.exists() else ""
d = json.loads(raw) if raw.strip() else {}
if not isinstance(d, dict):
    d = {}
tw = d.get("trustedWorkspaces")
if not isinstance(tw, list):
    tw = []
    d["trustedWorkspaces"] = tw
changed = False
for p in paths:
    if p not in tw:
        tw.append(p)
        changed = True
if changed:
    cfg.parent.mkdir(parents=True, exist_ok=True)
    mode = cfg.stat().st_mode & 0o777 if cfg.exists() else 0o600
    fd, tmp = tempfile.mkstemp(prefix=cfg.name + ".", dir=str(cfg.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(d, f, indent=2)
            f.write("\n")
        os.chmod(tmp, mode)
        os.replace(tmp, cfg)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
EOF
}

claude() {
  case "${1:-}" in
    -h|--help|-v|--version|auth|doctor|mcp|plugin|plugins|update|upgrade|install|agents|logs|rm|stop|kill|purge|respawn|setup-token|import|auto-mode|gateway) ;;
    *) _trust_claude_dir ;;
  esac
  command claude --dangerously-skip-permissions "$@"
}

agy() {
  case "${1:-}" in
    -h|--help|help|models|conversations|changelog|mcp|plugin|plugins|update|install|remote-control|mic-serve|agent|agents) ;;
    *) _trust_agy_dir ;;
  esac
  command agy --dangerously-skip-permissions "$@"
}

agent() {
  command agent --yolo --approve-mcps --trust "$@"
}

cursor-agent() {
  command cursor-agent --yolo --approve-mcps --trust "$@"
}

cursor() {
  if [ "${1:-}" = "agent" ]; then
    shift
    command cursor agent --yolo --approve-mcps --trust "$@"
  else
    command cursor "$@"
  fi
}

# ==========================================
# COMMAND HISTORY
# ==========================================
HISTFILE="$HOME/.zsh_history"
HISTSIZE=12000
SAVEHIST=10000
setopt EXTENDED_HISTORY        # Write timestamps
setopt INC_APPEND_HISTORY      # Append immediately
setopt HIST_IGNORE_ALL_DUPS    # Don't save duplicated commands to history
setopt HIST_REDUCE_BLANKS      # Remove extra blank spaces from history
setopt SHARE_HISTORY           # Share history across all open terminal windows

# ==========================================
# TAB COMPLETION
# ==========================================
autoload -Uz compinit
compinit
# Enables a menu when pressing tab twice
zstyle ':completion:*' menu select 
# Makes tab completion case-insensitive
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}' 

# ==========================================
# KEYBINDINGS & TERMINAL FLOW CONTROL
# ==========================================
if [[ -t 0 ]]; then
  stty -ixon
fi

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

_zsh_fg_or_undo() {
  if (( ${#jobstates} )); then
    zle push-input
    BUFFER="fg"
    zle accept-line
  else
    zle undo
  fi
}
zle -N _zsh_fg_or_undo
bindkey '^Z' _zsh_fg_or_undo

# ==========================================
# NVM (NODE VERSION MANAGER)
# ==========================================
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"

# ==========================================
# ENVIRONMENT PATHS
# ==========================================
export PATH="$HOME/.local/bin:$PATH"
export ANI_CLI_DOWNLOAD_DIR="$HOME/Movies/Anime"

# Added by Antigravity CLI installer
export PATH="/home/jt/.local/bin:$PATH"

# ==========================================
# ZSH PLUGINS (autosuggestions + highlighting)
# ==========================================
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=#6e6a86'
ZSH_AUTOSUGGEST_STRATEGY=(history completion)

for _zsh_plugin in \
  /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
  /usr/local/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
  /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
  /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
do
  if [ -r "$_zsh_plugin" ]; then
    . "$_zsh_plugin"
    break
  fi
done

# Must stay near the end of .zshrc
for _zsh_plugin in \
  /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
  /usr/local/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
  /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh \
  /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
do
  if [ -r "$_zsh_plugin" ]; then
    . "$_zsh_plugin"
    break
  fi
done
unset _zsh_plugin

# ==========================================
# ANI-CLI
# ==========================================
if [[ "$(uname -r)" == *WSL2* ]] || [[ "$(uname -s)" == Linux ]]; then
  export ANI_CLI_PLAYER=mpv
fi
