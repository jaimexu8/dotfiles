#!/bin/sh
# Install the weekly agent-skills refresh timer on diddy (Linux systemd --user).
set -eu

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO_DIR/agents/update-skills.sh"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-skills"
host_lc=$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)

if [ "$host_lc" != "diddy" ]; then
  echo "skip    agent-skills timer (only installs on diddy; this host is ${host_lc:-unknown})"
  exit 0
fi

if [ ! -x "$SCRIPT" ]; then
  chmod +x "$SCRIPT"
fi

os_name=$(uname -s)
if [ "$os_name" != "Linux" ]; then
  echo "skip    agent-skills timer (Linux systemd only)"
  exit 0
fi

if ! command -v systemctl >/dev/null 2>&1 || ! systemctl --user show-environment >/dev/null 2>&1; then
  echo "skip    agent-skills timer (systemd --user unavailable)"
  exit 0
fi

mkdir -p "$CACHE_DIR"
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
mkdir -p "$unit_dir"
svc="$unit_dir/agent-skills-update.service"
tmr="$unit_dir/agent-skills-update.timer"

cat > "$svc.tmp" <<EOF
[Unit]
Description=Refresh vendored agent skills in ~/dotfiles and push to main

[Service]
Type=oneshot
WorkingDirectory=$REPO_DIR
ExecStart=$SCRIPT
Nice=10
EOF

cat > "$tmr.tmp" <<EOF
[Unit]
Description=Weekly refresh of vendored agent skills

[Timer]
OnCalendar=Sun *-*-* 04:30:00
Persistent=true
RandomizedDelaySec=30m

[Install]
WantedBy=timers.target
EOF

changed=0
if [ ! -f "$svc" ] || ! cmp -s "$svc.tmp" "$svc"; then
  mv "$svc.tmp" "$svc"
  changed=1
else
  rm -f "$svc.tmp"
fi
if [ ! -f "$tmr" ] || ! cmp -s "$tmr.tmp" "$tmr"; then
  mv "$tmr.tmp" "$tmr"
  changed=1
else
  rm -f "$tmr.tmp"
fi

if [ "$changed" -eq 1 ] || ! systemctl --user is-active --quiet agent-skills-update.timer; then
  systemctl --user daemon-reload
  systemctl --user enable --now agent-skills-update.timer >/dev/null 2>&1
  echo "synced  systemd agent-skills-update.timer"
else
  echo "ok      systemd agent-skills-update.timer"
fi
