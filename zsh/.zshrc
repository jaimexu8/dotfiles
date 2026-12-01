# ==========================================
# GREETING
# ==========================================
if command -v fastfetch &> /dev/null; then
  fastfetch --key-padding-left 5
fi

# ==========================================
# PROMPT CONFIGURATION
# ==========================================
PROMPT='%n@%m %~ %# '

# ==========================================
# ALIASES
# ==========================================
# Navigation
alias ..="cd .."
alias ...="cd ../.."

if [[ "$OSTYPE" == "darwin"* ]]; then
  # macOS aliases (BSD ls)
  alias ls="ls -G"
  alias ll="ls -lah -G"
else
  # Linux aliases (GNU ls)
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

usage() {
  (
    local check_claude=0 check_agy=0 raw=0 timeout_s=20
    while [ $# -gt 0 ]; do
      case "$1" in
        --claude) check_claude=1 ;;
        --agy|--antigravity) check_agy=1 ;;
        --raw) raw=1 ;;
        --timeout) timeout_s="${2:-20}"; shift ;;
        -h|--help)
          echo "Usage: usage [--claude] [--agy|--antigravity] [--raw] [--timeout SEC]"
          exit 0
          ;;
        *)
          echo "usage: unknown option '$1'" >&2
          exit 1
          ;;
      esac
      shift
    done
    if [ "$check_claude" -eq 0 ] && [ "$check_agy" -eq 0 ]; then
      check_claude=1
      check_agy=1
    fi

    if ! command -v tmux >/dev/null 2>&1; then
      echo "usage: tmux is required" >&2
      exit 1
    fi

    unset TMUX CLAUDECODE
    local var
    for var in $(env | awk -F= '/^(ANTIGRAVITY_|OMNIGENT_|CLAUDE_CODE_)/ {print $1}'); do
      unset "$var"
    done

    local probe_dir="$HOME/.cache/usage-check"
    mkdir -p "$probe_dir"

    local tmpdir pid_c="" pid_a=""
    tmpdir=$(mktemp -d)
    local sock_c="usage-check-$$-claude"
    local sock_a="usage-check-$$-agy"
    local tmux_dir="${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)"

    _usage_kill_sock() {
      tmux -L "$1" kill-server >/dev/null 2>&1 || true
      rm -f "$tmux_dir/$1" 2>/dev/null || true
    }

    _usage_cleanup() {
      [ -n "$pid_c" ] && kill "$pid_c" 2>/dev/null || true
      [ -n "$pid_a" ] && kill "$pid_a" 2>/dev/null || true
      _usage_kill_sock "$sock_c"
      _usage_kill_sock "$sock_a"
      rm -rf "$tmpdir" 2>/dev/null || true
    }
    trap _usage_cleanup EXIT INT TERM

    _usage_fetch_claude() {
      echo "══ Claude Code ══════════════════════════════════════════════"
      if ! command -v claude >/dev/null 2>&1; then
        echo "  Error: claude not found in PATH"
        return 1
      fi

      tmux -L "$sock_c" new-session -d -x 110 -y 50 -c "$probe_dir" -s c "claude --ax-screen-reader" 2>/dev/null || {
        echo "  Error: failed to launch claude in tmux"
        return 1
      }

      local ticks=$((timeout_s * 4)) i=0 pane="" ready=0
      while [ "$i" -lt "$ticks" ]; do
        sleep 0.25
        i=$((i + 1))
        pane=$(tmux -L "$sock_c" capture-pane -t c -p 2>/dev/null)
        case "$pane" in
          *"Enter y/n:"*|*"Yes, I trust"*)
            tmux -L "$sock_c" send-keys -t c y Enter 2>/dev/null
            sleep 0.4
            continue
            ;;
        esac
        case "$pane" in
          *"Permission Required"*) continue ;;
          *"effort:"*|*"❯"*|*"Claude Code v"*)
            if printf '%s\n' "$pane" | grep -qE '^(\$ |\$|❯|effort:)'; then
              ready=1
              break
            fi
            ;;
        esac
      done

      if [ "$ready" -eq 0 ]; then
        echo "  Error: timed out waiting for Claude Code to start"
        _usage_kill_sock "$sock_c"
        return 1
      fi

      tmux -L "$sock_c" send-keys -t c "/usage" 2>/dev/null
      sleep 0.5
      tmux -L "$sock_c" send-keys -t c Enter 2>/dev/null

      local sent_enter=0 loaded=0
      while [ "$i" -lt "$ticks" ]; do
        sleep 0.3
        i=$((i + 1))
        pane=$(tmux -L "$sock_c" capture-pane -t c -p 2>/dev/null)
        case "$pane" in
          *"Loading"*) continue ;;
          *"Current session"*|*"Current week"*|*"Resets "*|*"Failed to load"*)
            sleep 0.25
            pane=$(tmux -L "$sock_c" capture-pane -t c -p 2>/dev/null)
            loaded=1
            break
            ;;
        esac
        if [ "$sent_enter" -eq 0 ]; then
          case "$pane" in
            *"/usage"*)
              case "$pane" in
                *"Settings"*) ;;
                *)
                  tmux -L "$sock_c" send-keys -t c Enter 2>/dev/null
                  sent_enter=1
                  ;;
              esac
              ;;
          esac
        fi
      done

      _usage_kill_sock "$sock_c"

      if [ "$raw" -eq 1 ]; then
        printf '%s\n' "$pane" | sed '/^[[:space:]]*$/d'
        return 0
      fi
      if [ "$loaded" -eq 0 ]; then
        echo "  Error: timed out waiting for Claude /usage (run with --raw to inspect)"
        return 1
      fi

      printf '%s\n' "$pane" | awk '
        function bar(pct, w,   filled, s, k) {
          if (pct < 0) pct = 0
          if (pct > 100) pct = 100
          filled = int((pct / 100.0) * w + 0.5)
          s = "["
          for (k = 0; k < filled; k++) s = s "█"
          for (k = filled; k < w; k++) s = s "░"
          return s "]"
        }
        {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "")
          if ($0 == "") next
          lines[++n] = $0
        }
        END {
          for (j = 1; j <= n && j <= 8; j++) {
            if (lines[j] ~ /Claude (Pro|Max|Team|Enterprise)/ || (lines[j] ~ /·/ && lines[j] !~ /^(effort:|←)/)) {
              printf "  %s\n", lines[j]
              break
            }
          }
          found = 0
          for (j = 1; j <= n; j++) {
            if (lines[j] ~ /^Current /) {
              found = 1
              label = lines[j]
              pct = ""; resets = ""
              if (j + 1 <= n && lines[j + 1] ~ /% used/) {
                if (match(lines[j + 1], /[0-9]+(\.[0-9]+)?%/)) {
                  pct = substr(lines[j + 1], RSTART, RLENGTH - 1) + 0
                }
                j++
              }
              if (j + 1 <= n && lines[j + 1] ~ /^Resets/) {
                resets = lines[j + 1]
                j++
              }
              printf "\n  %s\n", label
              if (pct != "") {
                rem = 100 - pct
                if (rem < 0) rem = 0
                printf "    %s %5.1f%% used (%.0f%% remaining)\n", bar(pct, 30), pct, rem
              }
              if (resets != "") printf "    %s\n", resets
            } else if (lines[j] == "Usage credits" && j + 1 <= n) {
              credits = lines[j + 1]
              j++
            } else if (lines[j] ~ /^Extra usage/ && j + 1 <= n) {
              credits = lines[j] ": " lines[j + 1]
              j++
            }
          }
          if (!found) print "  (Could not parse usage — run with --raw to inspect)"
          if (credits != "") printf "\n  Credits: %s\n", credits
        }
      '
    }

    _usage_fetch_agy() {
      echo "══ Antigravity (agy) ════════════════════════════════════════"
      if ! command -v agy >/dev/null 2>&1; then
        echo "  Error: agy not found in PATH"
        return 1
      fi

      tmux -L "$sock_a" new-session -d -x 110 -y 55 -c "$probe_dir" -s a "agy" 2>/dev/null || {
        echo "  Error: failed to launch agy in tmux"
        return 1
      }

      local ticks=$((timeout_s * 4)) i=0 pane="" ready=0
      while [ "$i" -lt "$ticks" ]; do
        sleep 0.25
        i=$((i + 1))
        pane=$(tmux -L "$sock_a" capture-pane -t a -p 2>/dev/null)
        case "$pane" in
          *"Do you trust"*)
            tmux -L "$sock_a" send-keys -t a Enter 2>/dev/null
            sleep 0.4
            continue
            ;;
          *"Antigravity CLI"*)
            case "$pane" in
              *"for shortcuts"*) ready=1; break ;;
            esac
            ;;
        esac
      done

      if [ "$ready" -eq 0 ]; then
        echo "  Error: timed out waiting for Antigravity CLI to start"
        _usage_kill_sock "$sock_a"
        return 1
      fi

      tmux -L "$sock_a" send-keys -t a "/usage" 2>/dev/null
      sleep 0.4
      tmux -L "$sock_a" send-keys -t a Enter 2>/dev/null

      local usage_pane="" loaded=0
      while [ "$i" -lt "$ticks" ]; do
        sleep 0.25
        i=$((i + 1))
        pane=$(tmux -L "$sock_a" capture-pane -t a -p 2>/dev/null)
        case "$pane" in
          *"Models & Quota"*)
            case "$pane" in
              *"%"*)
                sleep 0.2
                usage_pane=$(tmux -L "$sock_a" capture-pane -t a -p 2>/dev/null)
                loaded=1
                break
                ;;
            esac
            ;;
        esac
      done

      local credits_pane=""
      if [ "$loaded" -eq 1 ]; then
        tmux -L "$sock_a" send-keys -t a Escape 2>/dev/null
        sleep 0.3
        tmux -L "$sock_a" send-keys -t a "/credits" 2>/dev/null
        sleep 0.4
        tmux -L "$sock_a" send-keys -t a Enter 2>/dev/null
        local c=0
        while [ "$c" -lt 20 ]; do
          sleep 0.25
          c=$((c + 1))
          pane=$(tmux -L "$sock_a" capture-pane -t a -p 2>/dev/null)
          case "$pane" in
            *"Remaining AI Credits:"*|*"Model AI Credits"*)
              credits_pane="$pane"
              break
              ;;
          esac
        done
      fi

      _usage_kill_sock "$sock_a"

      if [ "$raw" -eq 1 ]; then
        printf '%s\n\n--- /credits ---\n%s\n' "$usage_pane" "$credits_pane" | sed '/^[[:space:]]*$/d'
        return 0
      fi
      if [ "$loaded" -eq 0 ]; then
        echo "  Error: timed out waiting for Antigravity /usage (run with --raw to inspect)"
        return 1
      fi

      local credits_line
      credits_line=$(printf '%s\n' "$credits_pane" | awk '/Remaining AI Credits:/ {gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit}')

      printf '%s\n' "$usage_pane" | awk -v credits="$credits_line" '
        function bar(pct, w,   filled, s, k) {
          if (pct < 0) pct = 0
          if (pct > 100) pct = 100
          filled = int((pct / 100.0) * w + 0.5)
          s = "["
          for (k = 0; k < filled; k++) s = s "█"
          for (k = filled; k < w; k++) s = s "░"
          return s "]"
        }
        function pretty_group(str,   words, nw, idx, w, out) {
          nw = split(tolower(str), words, /[[:space:]]+/)
          out = ""
          for (idx = 1; idx <= nw; idx++) {
            w = words[idx]
            if (w == "gpt") w = "GPT"
            else if (w != "and") w = toupper(substr(w, 1, 1)) substr(w, 2)
            out = (out == "" ? w : out " " w)
          }
          return out
        }
        {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "")
          if ($0 == "") next
          lines[++n] = $0
        }
        END {
          for (j = 1; j <= n; j++) {
            if (lines[j] ~ /^Account:[[:space:]]*/) {
              sub(/^Account:[[:space:]]*/, "", lines[j])
              printf "  %s\n", lines[j]
              break
            }
          }
          found = 0
          for (j = 1; j <= n; j++) {
            if (lines[j] ~ /^[A-Z0-9 ]+MODELS$/) {
              found = 1
              printf "\n  %s\n", pretty_group(lines[j])
            } else if (lines[j] ~ /Limit Remaining/) {
              label = lines[j]
              pct = ""; refresh = ""
              if (j + 1 <= n && match(lines[j + 1], /[0-9]+(\.[0-9]+)?%/)) {
                pct = substr(lines[j + 1], RSTART, RLENGTH - 1) + 0
                j++
              }
              if (j + 1 <= n && lines[j + 1] ~ /^(Refreshes|Quota|Resets)/) {
                refresh = lines[j + 1]
                j++
              }
              printf "    %s\n", label
              if (pct != "") printf "      %s %6.2f%% remaining\n", bar(pct, 30), pct
              if (refresh != "") printf "      %s\n", refresh
            }
          }
          if (!found) print "  (Could not parse quota — run with --raw to inspect)"
          if (credits != "") printf "\n  %s\n", credits
        }
      '
    }

    local rc_c=0 rc_a=0
    if [ "$check_claude" -eq 1 ]; then
      _usage_fetch_claude > "$tmpdir/claude.out" &
      pid_c=$!
    fi
    if [ "$check_agy" -eq 1 ]; then
      _usage_fetch_agy > "$tmpdir/agy.out" &
      pid_a=$!
    fi

    [ -n "$pid_c" ] && { wait "$pid_c"; rc_c=$?; }
    [ -n "$pid_a" ] && { wait "$pid_a"; rc_a=$?; }

    if [ "$check_claude" -eq 1 ]; then
      cat "$tmpdir/claude.out"
    fi
    if [ "$check_claude" -eq 1 ] && [ "$check_agy" -eq 1 ]; then
      echo ""
    fi
    if [ "$check_agy" -eq 1 ]; then
      cat "$tmpdir/agy.out"
    fi

    [ "$rc_c" -eq 0 ] && [ "$rc_a" -eq 0 ]
  )
}

# ==========================================
# SSHFS HELPERS
# ==========================================

# True if $1 is an active mountpoint (exact path; not a substring match).
_sshfs_is_mounted() {
  local mount_dir="$1"
  if [[ "$OSTYPE" == "darwin"* ]]; then
    mount | grep -q " on ${mount_dir} "
  else
    mountpoint -q "$mount_dir"
  fi
}

_sshfs_unmount() {
  local mount_dir="$1"
  if [[ "$OSTYPE" == "darwin"* ]]; then
    umount "$mount_dir" 2>/dev/null || diskutil unmount "$mount_dir"
  else
    fusermount -u "$mount_dir" 2>/dev/null || umount "$mount_dir"
  fi
}

# ==========================================
# XINU REMOTE MOUNTING (SSHFS)
# ==========================================

mount-xinu() {
  local host="${1:-x05}"

  # Automatically formats input numbers (e.g., '1' or '01' becomes 'x01')
  if [[ "$host" =~ ^[0-9]+$ ]]; then
    host=$(printf "x%02d" "$host")
  fi

  local mount_dir="$HOME/xinu_remote"
  mkdir -p "$mount_dir"

  if _sshfs_is_mounted "$mount_dir"; then
    echo "xinu: $mount_dir is already mounted."
    return 0
  fi

  local opts="reconnect,ServerAliveInterval=15,ServerAliveCountMax=3"

  echo "Mounting Purdue home directory from $host to $mount_dir..."
  if sshfs "${host}:" "$mount_dir" -o "$opts"; then
    echo "xinu: Successfully mounted to $mount_dir"
  else
    echo "xinu: Failed to mount $host"
    return 1
  fi
}

unmount-xinu() {
  local mount_dir="$HOME/xinu_remote"

  if ! _sshfs_is_mounted "$mount_dir"; then
    echo "xinu: $mount_dir is not mounted."
    return 0
  fi

  echo "Unmounting $mount_dir..."

  if _sshfs_unmount "$mount_dir"; then
    echo "xinu: Successfully unmounted."
  else
    echo "xinu: Failed to unmount $mount_dir"
    return 1
  fi
}

# Short aliases
alias mxinu="mount-xinu"
alias uxinu="unmount-xinu"

# ==========================================
# MOTH REMOTE MOUNTING (SSHFS)
# ==========================================

mount-moth() {
  local remote_path="${1:-}"
  local mount_dir="$HOME/moth"
  mkdir -p "$mount_dir"

  if _sshfs_is_mounted "$mount_dir"; then
    echo "moth: $mount_dir is already mounted."
    return 0
  fi

  local opts="reconnect,ServerAliveInterval=15,ServerAliveCountMax=3"
  if [[ "$OSTYPE" == "darwin"* ]]; then
    opts+=",defer_permissions,noappledouble,volname=moth"
  fi

  echo "Mounting moth home directory to $mount_dir..."
  if sshfs "moth:${remote_path}" "$mount_dir" -o "$opts"; then
    echo "moth: Successfully mounted to $mount_dir"
  else
    echo "moth: Failed to mount moth"
    return 1
  fi
}

unmount-moth() {
  local mount_dir="$HOME/moth"

  if ! _sshfs_is_mounted "$mount_dir"; then
    echo "moth: $mount_dir is not mounted."
    return 0
  fi

  echo "Unmounting $mount_dir..."

  if _sshfs_unmount "$mount_dir"; then
    echo "moth: Successfully unmounted."
  else
    echo "moth: Failed to unmount $mount_dir"
    return 1
  fi
}

# Short aliases
alias mmoth="mount-moth"
alias umoth="unmount-moth"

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
