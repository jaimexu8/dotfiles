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

    local use_color_out=0 use_color_err=0
    if [ -z "${NO_COLOR:-}" ]; then
      [ -t 1 ] && use_color_out=1
      [ -t 2 ] && use_color_err=1
    fi

    local C_RESET="" C_DIM="" C_BOLD="" C_CLAUDE="" C_AGY="" C_GREEN="" C_YELLOW="" C_RED="" C_FETCH="" C_SPIN=""
    if [ "$use_color_out" -eq 1 ] || [ "$use_color_err" -eq 1 ]; then
      C_RESET=$'\033[0m'
      C_DIM=$'\033[2m'
      C_BOLD=$'\033[1m'
      C_CLAUDE=$'\033[38;5;215m'
      C_AGY=$'\033[38;5;81m'
      C_GREEN=$'\033[32m'
      C_YELLOW=$'\033[33m'
      C_RED=$'\033[31m'
      C_FETCH=$'\033[36m'
      C_SPIN=$'\033[1;36m'
    fi

    _usage_clear_status() {
      if [ -t 2 ]; then
        printf '\r\033[K' >&2
      fi
    }

    _usage_cleanup() {
      _usage_clear_status
      [ -n "$pid_c" ] && kill "$pid_c" 2>/dev/null || true
      [ -n "$pid_a" ] && kill "$pid_a" 2>/dev/null || true
      _usage_kill_sock "$sock_c"
      _usage_kill_sock "$sock_a"
      rm -rf "$tmpdir" 2>/dev/null || true
    }
    trap _usage_cleanup EXIT INT TERM

    _usage_colorize_line() {
      local line="$1" accent="$2"
      local accent_c="$C_CLAUDE"
      [ "$accent" = "agy" ] && accent_c="$C_AGY"

      if [ "$use_color_out" -eq 0 ]; then
        printf '%s' "$line"
        return
      fi
      if [ -z "$line" ]; then
        return
      fi
      if [[ "$line" =~ ^─ ]]; then
        printf '%s%s%s' "$C_DIM" "$line" "$C_RESET"
        return
      fi
      if [[ "$line" =~ ^Claude[[:space:]]*$ || "$line" =~ ^Antigravity[[:space:]]*$ ]]; then
        printf '%s%s%s%s' "$C_BOLD" "$accent_c" "$line" "$C_RESET"
        return
      fi
      if [[ "$line" == Error* || "$line" == "(Could"* ]]; then
        printf '%s%s%s' "$C_RED" "$line" "$C_RESET"
        return
      fi
      if [[ "$line" == Credits* ]]; then
        printf '%s%s%s' "$C_DIM" "$line" "$C_RESET"
        return
      fi
      if [[ "$line" =~ ^(Week|Session|5-hour)[[:space:]]+([█░]+)[[:space:]]+([0-9]+)%(.*)$ ]]; then
        local label="$match[1]" bar="$match[2]" pct="$match[3]" rest="$match[4]"
        local level="$C_GREEN"
        if (( pct < 20 )); then
          level="$C_RED"
        elif (( pct < 50 )); then
          level="$C_YELLOW"
        fi
        local filled="${bar%%░*}"
        local empty="${bar#"$filled"}"
        local meta="" pad=""
        if [[ "$rest" =~ ^(  · .*[^[:space:]])([[:space:]]*)$ ]]; then
          meta="$match[1]"
          pad="$match[2]"
        else
          pad="$rest"
        fi
        printf '%s%-8s%s %s%s%s%s%s %3d%%%s%s%s%s' \
          "$C_DIM" "$label" "$C_RESET" \
          "$level" "$filled" "$C_DIM" "$empty" "$C_RESET" \
          "$pct" \
          "$C_DIM" "$meta" "$C_RESET" "$pad"
        return
      fi
      if [[ "$line" =~ ^(Gemini|Claude\ \&\ GPT)[[:space:]]*$ ]]; then
        printf '%s%s%s%s' "$C_BOLD" "$accent_c" "$line" "$C_RESET"
        return
      fi
      printf '%s%s%s' "$C_DIM" "$line" "$C_RESET"
    }

    _usage_max_width() {
      local file="$1" min_w="${2:-44}"
      local max_w="$min_w" line len
      while IFS= read -r line || [ -n "$line" ]; do
        len=${#line}
        (( len > max_w )) && max_w=$len
      done < "$file"
      printf '%d' "$max_w"
    }

    _usage_format_resets() {
      if ! command -v python3 >/dev/null 2>&1; then
        sed -E 's/(  · )(Resets |Refreshes in )/\1/; s/ \([^)]+\)$//; s/ at / /'
        return
      fi
      python3 -c '
import re
import sys
import time
from datetime import datetime, timedelta

try:
    from zoneinfo import ZoneInfo
except ImportError:
    ZoneInfo = None

MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
MONTH_MAP = {
    "jan": 1, "january": 1,
    "feb": 2, "february": 2,
    "mar": 3, "march": 3,
    "apr": 4, "april": 4,
    "may": 5,
    "jun": 6, "june": 6,
    "jul": 7, "july": 7,
    "aug": 8, "august": 8,
    "sep": 9, "sept": 9, "september": 9,
    "oct": 10, "october": 10,
    "nov": 11, "november": 11,
    "dec": 12, "december": 12,
}

LINE_RE = re.compile(r"^(.*\d+%\s+·\s+)(.+)$")
REL_RE = re.compile(
    r"^(?:(?:Refreshes|Resets)\s+in\s+)?"
    r"(?:(?P<lt><\s*1\s*m(?:in)?)|"
    r"(?=(?:\d+\s*[wdhms]))"
    r"(?:(?P<w>\d+)\s*w\s*)?"
    r"(?:(?P<d>\d+)\s*d\s*)?"
    r"(?:(?P<h>\d+)\s*h\s*)?"
    r"(?:(?P<m>\d+)\s*m\s*)?"
    r"(?:(?P<s>\d+)\s*s\s*)?)$",
    re.IGNORECASE,
)
ABS_RE = re.compile(
    r"^(?:(?:Resets|Refreshes)\s+)?"
    r"(?:(?P<mon>[A-Za-z]+)\s+(?P<day>\d{1,2})(?:,?\s+(?P<year>\d{4}))?(?:,?\s+at\s+|,\s*|\s+))?"
    r"(?P<hour>\d{1,2})(?::(?P<min>\d{2}))?\s*(?P<ampm>[ap]m)?"
    r"(?:\s*\((?P<tz>[^)]+)\))?$",
    re.IGNORECASE,
)

now_ts = time.time()
now_local = datetime.fromtimestamp(now_ts)
now_min_ts = now_local.replace(second=0, microsecond=0).timestamp()


def fmt_duration(delta_sec):
    if delta_sec < 60:
        return "<1m"
    total_mins = int((delta_sec + 30) // 60)
    days, rem = divmod(total_mins, 1440)
    hours, mins = divmod(rem, 60)
    parts = []
    if days:
        parts.append(f"{days}d")
    if hours:
        parts.append(f"{hours}h")
    if mins:
        parts.append(f"{mins}m")
    return " ".join(parts)


def fmt_time(target_ts):
    dt = datetime.fromtimestamp(target_ts)
    h12 = dt.hour % 12 or 12
    ampm = "am" if dt.hour < 12 else "pm"
    t = f"{h12}:{dt.minute:02d}{ampm}"
    if dt.date() == now_local.date():
        return t
    return f"{MONTHS[dt.month - 1]} {dt.day} {t}"


def fallback_clean(raw):
    s = re.sub(r"^(?:Resets|Refreshes in)\s+", "", raw)
    s = re.sub(r"\s*\([^)]+\)$", "", s)
    s = re.sub(r"\s+at\s+", " ", s)
    return s


def parse_and_format(raw):
    s = raw.strip()
    m = REL_RE.match(s)
    if m:
        if m.group("lt"):
            return f"<1m ({fmt_time(now_min_ts)})"
        secs = (
            int(m.group("w") or 0) * 604800
            + int(m.group("d") or 0) * 86400
            + int(m.group("h") or 0) * 3600
            + int(m.group("m") or 0) * 60
            + int(m.group("s") or 0)
        )
        base_ts = now_ts if m.group("s") else now_min_ts
        target_ts = base_ts + secs
        return f"{fmt_duration(secs)} ({fmt_time(target_ts)})"

    m = ABS_RE.match(s)
    if m and (m.group("ampm") or m.group("min") is not None):
        hour = int(m.group("hour"))
        minute = int(m.group("min") or 0)
        ampm = (m.group("ampm") or "").lower()
        if minute > 59:
            return fallback_clean(s)
        if ampm:
            if not (1 <= hour <= 12):
                return fallback_clean(s)
            hour = (0 if hour == 12 else hour) if ampm == "am" else (12 if hour == 12 else hour + 12)
        elif hour > 23:
            return fallback_clean(s)

        tz = None
        if m.group("tz") and ZoneInfo is not None:
            try:
                tz = ZoneInfo(m.group("tz").strip())
            except Exception:
                tz = None

        now_src = datetime.fromtimestamp(now_ts, tz=tz) if tz else now_local

        if m.group("mon"):
            mon = MONTH_MAP.get(m.group("mon").lower())
            day = int(m.group("day"))
            if not mon:
                return fallback_clean(s)
            years = [int(m.group("year"))] if m.group("year") else [now_src.year, now_src.year + 1]
            target_src = None
            for y in years:
                try:
                    cand = datetime(y, mon, day, hour, minute, tzinfo=tz)
                except ValueError:
                    continue
                if m.group("year") or cand >= now_src - timedelta(days=1):
                    target_src = cand
                    break
            if target_src is None:
                return fallback_clean(s)
        else:
            target_src = datetime(now_src.year, now_src.month, now_src.day, hour, minute, tzinfo=tz)
            if target_src < now_src - timedelta(minutes=5):
                next_day = now_src.date() + timedelta(days=1)
                target_src = datetime(next_day.year, next_day.month, next_day.day, hour, minute, tzinfo=tz)

        target_ts = target_src.timestamp()
        delta_sec = target_ts - now_min_ts
        return f"{fmt_duration(delta_sec)} ({fmt_time(target_ts)})"

    return fallback_clean(s)


for line in sys.stdin:
    line = line.rstrip("\n")
    m = LINE_RE.match(line)
    if m:
        print(f"{m.group(1)}{parse_and_format(m.group(2))}")
    else:
        print(line)
'
    }

    _usage_print_card() {
      local file="$1" title="$2" accent="$3" rule_w="${4:-44}"
      local rule="${(l:rule_w::─:)}"
      printf ' %s\n' "$(_usage_colorize_line "$title" "$accent")"
      printf ' %s\n' "$(_usage_colorize_line "$rule" "$accent")"
      local line
      while IFS= read -r line || [ -n "$line" ]; do
        printf ' %s\n' "$(_usage_colorize_line "$line" "$accent")"
      done < "$file"
    }

    _usage_print_columns() {
      local left_file="$1" right_file="$2" left_title="$3" right_title="$4"
      local cols="${COLUMNS:-}"
      if [ -z "$cols" ] && [ -t 1 ]; then
        cols=$(tput cols 2>/dev/null || echo 80)
      fi
      cols="${cols:-80}"

      if [ -z "$right_file" ]; then
        local accent="claude"
        [ "$left_title" = "Antigravity" ] && accent="agy"
        local card_w=$(_usage_max_width "$left_file" 44)
        (( cols > 4 && card_w > cols - 2 )) && card_w=$((cols - 2))
        _usage_print_card "$left_file" "$left_title" "$accent" "$card_w"
        return
      fi

      local left_w=$(_usage_max_width "$left_file" 44)
      local right_w=$(_usage_max_width "$right_file" 44)
      local max_w=$left_w
      (( right_w > max_w )) && max_w=$right_w

      if (( cols < left_w + right_w + 4 )); then
        local stacked_w=$max_w
        (( cols > 4 && stacked_w > cols - 2 )) && stacked_w=$((cols - 2))
        _usage_print_card "$left_file" "$left_title" "claude" "$stacked_w"
        echo ""
        _usage_print_card "$right_file" "$right_title" "agy" "$stacked_w"
        return
      fi

      if (( cols >= 2 * max_w + 4 )); then
        left_w=$max_w
        right_w=$max_w
      fi

      local left_rule="${(l:left_w::─:)}"
      local right_rule="${(l:right_w::─:)}"
      local -a left_lines right_lines
      left_lines=("$left_title" "$left_rule" "${(@f)$(<"$left_file")}")
      right_lines=("$right_title" "$right_rule" "${(@f)$(<"$right_file")}")

      local max=${#left_lines}
      (( ${#right_lines} > max )) && max=${#right_lines}

      local i left right
      for (( i = 1; i <= max; i++ )); do
        left="${left_lines[i]:-}"
        right="${right_lines[i]:-}"
        printf ' %s  %s\n' \
          "$(_usage_colorize_line "${(mr:left_w:: :)left}" "claude")" \
          "$(_usage_colorize_line "$right" "agy")"
      done
    }

    _usage_fetch_claude() {
      if ! command -v claude >/dev/null 2>&1; then
        echo "Error: claude not found in PATH"
        return 1
      fi

      tmux -L "$sock_c" new-session -d -x 110 -y 50 -c "$probe_dir" -s c "claude --ax-screen-reader" 2>/dev/null || {
        echo "Error: failed to launch claude in tmux"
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
        echo "Error: timed out waiting for Claude Code to start"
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
        echo "Error: timed out waiting for Claude /usage (run with --raw to inspect)"
        return 1
      fi

      printf '%s\n' "$pane" | awk '
        function bar(pct, w,   filled, s, k) {
          if (pct < 0) pct = 0
          if (pct > 100) pct = 100
          filled = int((pct / 100.0) * w + 0.5)
          s = ""
          for (k = 0; k < filled; k++) s = s "█"
          for (k = filled; k < w; k++) s = s "░"
          return s
        }
        {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "")
          if ($0 == "") next
          lines[++n] = $0
        }
        END {
          plan = ""
          for (j = 1; j <= n && j <= 8; j++) {
            if (lines[j] ~ /Claude (Pro|Max|Team|Enterprise)/ || (lines[j] ~ /·/ && lines[j] !~ /^(effort:|←)/)) {
              plan = lines[j]
              sub(/ with [^·]+ · /, " · ", plan)
              break
            }
          }
          if (plan != "") print plan
          found = 0
          week_row = ""; session_row = ""; other_rows = ""
          for (j = 1; j <= n; j++) {
            if (lines[j] ~ /^Current /) {
              found = 1
              label = lines[j]
              if (label ~ /^Current session/) label = "Session"
              else if (label ~ /^Current week/) label = "Week"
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
              rem = 0
              if (pct != "") {
                rem = 100 - pct
                if (rem < 0) rem = 0
              }
              if (resets != "") {
                row = sprintf("%-8s %s %3.0f%%  · %s", label, bar(rem + 0, 14), rem + 0, resets)
              } else {
                row = sprintf("%-8s %s %3.0f%%", label, bar(rem + 0, 14), rem + 0)
              }
              if (label == "Week") week_row = row
              else if (label == "Session") session_row = row
              else other_rows = other_rows row "\n"
            } else if (lines[j] == "Usage credits" && j + 1 <= n) {
              credits = lines[j + 1]
              j++
            } else if (lines[j] ~ /^Extra usage/ && j + 1 <= n) {
              credits = lines[j] ": " lines[j + 1]
              j++
            }
          }
          if (found) {
            print ""
            if (session_row != "") print session_row
            if (week_row != "") print week_row
            printf "%s", other_rows
          } else {
            print "(Could not parse — try --raw)"
          }
          if (credits != "") {
            print ""
            if (credits ~ /are off|not enabled|Usage credits are off/) print "Credits off"
            else print credits
          }
        }
      ' | _usage_format_resets
    }

    _usage_fetch_agy() {
      if ! command -v agy >/dev/null 2>&1; then
        echo "Error: agy not found in PATH"
        return 1
      fi

      tmux -L "$sock_a" new-session -d -x 110 -y 55 -c "$probe_dir" -s a "agy" 2>/dev/null || {
        echo "Error: failed to launch agy in tmux"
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
        echo "Error: timed out waiting for Antigravity CLI to start"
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
        echo "Error: timed out waiting for Antigravity /usage (run with --raw to inspect)"
        return 1
      fi

      local credits_line
      credits_line=$(printf '%s\n' "$credits_pane" | awk '/Remaining AI Credits:/ {gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit}')

      printf '%s\n' "$usage_pane" | awk -v credits="$credits_line" '
        function bar(pct, w,   filled, s, k) {
          if (pct < 0) pct = 0
          if (pct > 100) pct = 100
          filled = int((pct / 100.0) * w + 0.5)
          s = ""
          for (k = 0; k < filled; k++) s = s "█"
          for (k = filled; k < w; k++) s = s "░"
          return s
        }
        function pretty_group(str,   words, nw, idx, w, out) {
          nw = split(tolower(str), words, /[[:space:]]+/)
          out = ""
          for (idx = 1; idx <= nw; idx++) {
            w = words[idx]
            if (w == "models") continue
            if (w == "gpt") w = "GPT"
            else if (w == "and") w = "&"
            else w = toupper(substr(w, 1, 1)) substr(w, 2)
            out = (out == "" ? w : out " " w)
          }
          return out
        }
        function short_limit(str) {
          if (str ~ /Weekly/) return "Week"
          if (str ~ /Five Hour|5[- ]?Hour|Five-Hour/) return "5-hour"
          return str
        }
        function short_refresh(str) {
          if (str ~ /^Quota available/) return ""
          return str
        }
        function flush_group() {
          if (group_name == "") return
          print ""
          print group_name
          if (short_row != "") print short_row
          if (week_row != "") print week_row
          group_name = ""; week_row = ""; short_row = ""
        }
        {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "")
          if ($0 == "") next
          lines[++n] = $0
        }
        END {
          account = ""
          for (j = 1; j <= n; j++) {
            if (lines[j] ~ /^Account:[[:space:]]*/) {
              account = lines[j]
              sub(/^Account:[[:space:]]*/, "", account)
              break
            }
          }
          if (account != "") print account
          found = 0
          group_name = ""; week_row = ""; short_row = ""
          for (j = 1; j <= n; j++) {
            if (lines[j] ~ /^[A-Z0-9 ]+MODELS$/) {
              found = 1
              flush_group()
              group_name = pretty_group(lines[j])
            } else if (lines[j] ~ /Limit Remaining/) {
              label = short_limit(lines[j])
              pct = ""; refresh = ""
              if (j + 1 <= n && match(lines[j + 1], /[0-9]+(\.[0-9]+)?%/)) {
                pct = substr(lines[j + 1], RSTART, RLENGTH - 1) + 0
                j++
              }
              if (j + 1 <= n && lines[j + 1] ~ /^(Refreshes|Quota|Resets)/) {
                refresh = short_refresh(lines[j + 1])
                j++
              }
              if (pct != "") {
                if (refresh != "") {
                  row = sprintf("%-8s %s %3.0f%%  · %s", label, bar(pct, 14), pct, refresh)
                } else {
                  row = sprintf("%-8s %s %3.0f%%", label, bar(pct, 14), pct)
                }
                if (label == "Week") week_row = row
                else if (label == "5-hour") short_row = row
                else {
                  if (week_row == "") week_row = row
                  else short_row = (short_row == "" ? row : short_row)
                }
              }
            }
          }
          flush_group()
          if (!found) print "(Could not parse — try --raw)"
          if (credits != "") {
            print ""
            if (credits ~ /not enabled/) print "Credits off"
            else {
              sub(/^Remaining AI Credits:[[:space:]]*/, "", credits)
              print "Credits " credits
            }
          }
        }
      ' | _usage_format_resets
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

    local status_targets=()
    [ "$check_claude" -eq 1 ] && status_targets+=("Claude")
    [ "$check_agy" -eq 1 ] && status_targets+=("Antigravity")
    local status_msg="Fetching ${(j: / :)status_targets} usage"
    local spin_frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
    local spin_i=1

    if [ -t 2 ]; then
      while :; do
        local still=0
        [ -n "$pid_c" ] && kill -0 "$pid_c" 2>/dev/null && still=1
        [ -n "$pid_a" ] && kill -0 "$pid_a" 2>/dev/null && still=1
        [ "$still" -eq 0 ] && break
        if [ "$use_color_err" -eq 1 ]; then
          printf '\r%s%s%s %s%s%s' \
            "$C_FETCH" "$status_msg" "$C_RESET" \
            "$C_SPIN" "${spin_frames[spin_i]}" "$C_RESET" >&2
        else
          printf '\r%s %s' "$status_msg" "${spin_frames[spin_i]}" >&2
        fi
        spin_i=$((spin_i % ${#spin_frames[@]} + 1))
        sleep 0.08
      done
      _usage_clear_status
    else
      if [ "$use_color_err" -eq 1 ]; then
        printf '%s%s%s...\n' "$C_FETCH" "$status_msg" "$C_RESET" >&2
      else
        printf '%s...\n' "$status_msg" >&2
      fi
    fi

    [ -n "$pid_c" ] && { wait "$pid_c"; rc_c=$?; }
    [ -n "$pid_a" ] && { wait "$pid_a"; rc_a=$?; }

    if [ "$raw" -eq 1 ]; then
      if [ "$check_claude" -eq 1 ]; then
        echo "=== Claude ==="
        cat "$tmpdir/claude.out"
      fi
      if [ "$check_claude" -eq 1 ] && [ "$check_agy" -eq 1 ]; then
        echo ""
      fi
      if [ "$check_agy" -eq 1 ]; then
        echo "=== Antigravity ==="
        cat "$tmpdir/agy.out"
      fi
    elif [ "$check_claude" -eq 1 ] && [ "$check_agy" -eq 1 ]; then
      _usage_print_columns "$tmpdir/claude.out" "$tmpdir/agy.out" "Claude" "Antigravity"
    elif [ "$check_claude" -eq 1 ]; then
      _usage_print_columns "$tmpdir/claude.out" "" "Claude"
    else
      _usage_print_columns "$tmpdir/agy.out" "" "Antigravity"
    fi

    [ "$rc_c" -eq 0 ] && [ "$rc_a" -eq 0 ]
  )
}

tokens() {
  if ! command -v python3 >/dev/null 2>&1; then
    echo "tokens: python3 is required" >&2
    return 1
  fi
  python3 "$HOME/dotfiles/tokens/token_tracker.py" "$@"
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
