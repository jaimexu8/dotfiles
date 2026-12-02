#!/bin/sh
set -eu

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO_DIR/tokens/token_tracker.py"
BIN_LINK="$HOME/.local/bin/token-tracker"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/token-tracker"

if ! command -v python3 >/dev/null 2>&1; then
  echo "skip    token-tracker (python3 not found)"
  exit 0
fi

PYTHON_BIN="$(command -v python3)"
mkdir -p "$HOME/.local/bin" "$CACHE_DIR"

if [ -L "$BIN_LINK" ] && [ "$(readlink "$BIN_LINK")" = "$SCRIPT" ]; then
  echo "ok      $BIN_LINK"
else
  rm -f "$BIN_LINK"
  ln -s "$SCRIPT" "$BIN_LINK"
  echo "linked  $BIN_LINK -> $SCRIPT"
fi

os_name=$(uname -s)

if [ "$os_name" = "Darwin" ]; then
  plist_dir="$HOME/Library/LaunchAgents"
  plist="$plist_dir/com.jaimexu.token-tracker.plist"
  mkdir -p "$plist_dir"

  cat > "$plist.tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.jaimexu.token-tracker</string>
  <key>ProgramArguments</key>
  <array>
    <string>${PYTHON_BIN}</string>
    <string>${BIN_LINK}</string>
    <string>sync</string>
    <string>--quiet</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
  </dict>
  <key>StartInterval</key>
  <integer>900</integer>
  <key>RunAtLoad</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${CACHE_DIR}/sync.log</string>
  <key>StandardErrorPath</key>
  <string>${CACHE_DIR}/sync.log</string>
</dict>
</plist>
EOF

  if [ -f "$plist" ] && cmp -s "$plist.tmp" "$plist"; then
    rm -f "$plist.tmp"
    if launchctl print "gui/$(id -u)/com.jaimexu.token-tracker" >/dev/null 2>&1; then
      echo "ok      launchd com.jaimexu.token-tracker"
    else
      launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || launchctl load "$plist" 2>/dev/null || true
      echo "loaded  launchd com.jaimexu.token-tracker"
    fi
  else
    mv "$plist.tmp" "$plist"
    launchctl bootout "gui/$(id -u)" "$plist" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || launchctl load "$plist" 2>/dev/null || true
    echo "synced  launchd com.jaimexu.token-tracker"
  fi
elif [ "$os_name" = "Linux" ]; then
  if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
    unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    mkdir -p "$unit_dir"
    svc="$unit_dir/token-tracker-sync.service"
    tmr="$unit_dir/token-tracker-sync.timer"

    cat > "$svc.tmp" <<EOF
[Unit]
Description=Sync local AI token usage logs to moth

[Service]
Type=oneshot
ExecStart=${PYTHON_BIN} ${BIN_LINK} sync --quiet
EOF

    cat > "$tmr.tmp" <<EOF
[Unit]
Description=Periodically sync local AI token usage logs to moth

[Timer]
OnBootSec=2m
OnUnitActiveSec=15m
Persistent=true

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

    if [ "$changed" -eq 1 ] || ! systemctl --user is-active --quiet token-tracker-sync.timer; then
      systemctl --user daemon-reload
      systemctl --user enable --now token-tracker-sync.timer >/dev/null 2>&1
      echo "synced  systemd token-tracker-sync.timer"
    else
      echo "ok      systemd token-tracker-sync.timer"
    fi

    role_file="${XDG_CONFIG_HOME:-$HOME/.config}/token-tracker/role"
    host_lc=$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)
    if { [ -f "$role_file" ] && [ "$(tr -d '[:space:]' < "$role_file")" = "server" ]; } || [ "$host_lc" = "moth" ] || [ "$host_lc" = "zserver" ]; then
      srv="$unit_dir/token-tracker-server.service"
      cat > "$srv.tmp" <<EOF
[Unit]
Description=Token tracker HTTP API server (moth)
After=network.target

[Service]
Type=simple
ExecStart=${PYTHON_BIN} ${BIN_LINK} serve --bind 127.0.0.1 --port 8787
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
      if [ ! -f "$srv" ] || ! cmp -s "$srv.tmp" "$srv"; then
        mv "$srv.tmp" "$srv"
        systemctl --user daemon-reload
        systemctl --user enable --now token-tracker-server.service >/dev/null 2>&1
        systemctl --user restart token-tracker-server.service >/dev/null 2>&1
        echo "synced  systemd token-tracker-server.service"
      elif ! systemctl --user is-active --quiet token-tracker-server.service; then
        systemctl --user enable --now token-tracker-server.service >/dev/null 2>&1
        echo "started systemd token-tracker-server.service"
      else
        echo "ok      systemd token-tracker-server.service"
      fi
    fi
  else
    echo "skip    token-tracker timer (systemd --user unavailable)"
  fi
fi
