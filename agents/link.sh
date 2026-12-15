#!/bin/sh
set -eu

AGENTS_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$AGENTS_DIR/AGENTS.md"
SKILLS_SRC="$AGENTS_DIR/skills"
MARKER='<!-- managed by ~/dotfiles/agents/AGENTS.md'

link() {
  target=$1
  mkdir -p "$(dirname "$target")"

  if [ -L "$target" ]; then
    if [ "$(readlink "$target")" = "$SRC" ]; then
      echo "ok      $target"
      return
    fi
    rm "$target"
  elif [ -e "$target" ]; then
    # Files without the marker are the user's own, so back them up.
    if ! head -n 1 "$target" | grep -qF "$MARKER"; then
      backup="$target.bak.$(date +%Y%m%d%H%M%S)"
      mv "$target" "$backup"
      echo "backup  $target -> $backup"
    else
      rm "$target"
    fi
  fi

  ln -s "$SRC" "$target"
  echo "linked  $target -> $SRC"
}

# Symlink target -> desired. Replaces an existing symlink; backs up a real
# file/dir that is not already the desired path.
link_path() {
  target=$1
  desired=$2
  mkdir -p "$(dirname "$target")"

  if [ -L "$target" ]; then
    if [ "$(readlink "$target")" = "$desired" ]; then
      echo "ok      $target"
      return
    fi
    rm "$target"
  elif [ -e "$target" ]; then
    if [ "$target" -ef "$desired" ]; then
      echo "ok      $target"
      return
    fi
    backup_dir="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-skills/backups"
    mkdir -p "$backup_dir"
    rel_tag=$(printf '%s' "${target#"$HOME"/}" | tr '/' '_')
    backup="$backup_dir/${rel_tag}.bak.$(date +%Y%m%d%H%M%S)"
    mv "$target" "$backup"
    echo "backup  $target -> $backup"
  fi

  ln -s "$desired" "$target"
  echo "linked  $target -> $desired"
}

link_skills() {
  if [ ! -d "$SKILLS_SRC" ]; then
    echo "skip    skills (missing $SKILLS_SRC)"
    return
  fi

  link_path "$HOME/.agents/skills" "$SKILLS_SRC"

  claude_skills="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills"
  cursor_skills="$HOME/.cursor/skills"
  gemini_skills="$HOME/.gemini/skills"
  mkdir -p "$claude_skills" "$cursor_skills" "$gemini_skills"

  for skill_dir in "$SKILLS_SRC"/*; do
    [ -d "$skill_dir" ] || continue
    [ -f "$skill_dir/SKILL.md" ] || continue
    name=$(basename "$skill_dir")
    link_path "$claude_skills/$name" "$skill_dir"
    link_path "$cursor_skills/$name" "$skill_dir"
    link_path "$gemini_skills/$name" "$skill_dir"
  done

  agy_skills_json="$HOME/.gemini/config/skills.json"
  mkdir -p "$(dirname "$agy_skills_json")"
  agy_tmp=$(mktemp)
  printf '{\n  "entries": [\n    {"path": "%s"}\n  ]\n}\n' "$HOME/.agents/skills" > "$agy_tmp"
  if [ -f "$agy_skills_json" ] && cmp -s "$agy_tmp" "$agy_skills_json"; then
    rm -f "$agy_tmp"
    echo "ok      $agy_skills_json"
  else
    mv "$agy_tmp" "$agy_skills_json"
    echo "wrote   $agy_skills_json"
  fi
}

link "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/CLAUDE.md"
link "$HOME/.gemini/AGENTS.md"
link "${CODEX_HOME:-$HOME/.codex}/AGENTS.md"

link_skills

agy_plugin="$HOME/.gemini/config/plugins/global-rules"
mkdir -p "$agy_plugin"
if [ ! -f "$agy_plugin/plugin.json" ]; then
  printf '{"name": "global-rules"}\n' > "$agy_plugin/plugin.json"
  echo "wrote   $agy_plugin/plugin.json"
else
  echo "ok      $agy_plugin/plugin.json"
fi
link "$agy_plugin/rules/AGENTS.md"

cursor_rule="$HOME/.cursor/rules/agents.mdc"
mkdir -p "$(dirname "$cursor_rule")"
cursor_tmp=$(mktemp)
{
  printf '%s\n' '---' 'description: Global agent instructions' 'alwaysApply: true' '---' ''
  cat "$SRC"
} > "$cursor_tmp"
if [ -f "$cursor_rule" ] && cmp -s "$cursor_tmp" "$cursor_rule"; then
  rm -f "$cursor_tmp"
  echo "ok      $cursor_rule"
else
  mv "$cursor_tmp" "$cursor_rule"
  echo "wrote   $cursor_rule"
fi

if command -v python3 >/dev/null 2>&1; then
  python3 - \
    "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" \
    "$HOME/.cursor/cli-config.json" \
    "$HOME/.gemini/antigravity-cli/settings.json" <<'EOF'
import json, os, pathlib, sys, tempfile

def update_json(path_str, mutate, default_mode=None):
    p = pathlib.Path(path_str)
    p.parent.mkdir(parents=True, exist_ok=True)
    raw = p.read_text(encoding="utf-8") if p.exists() else ""
    d = json.loads(raw) if raw.strip() else {}
    if not isinstance(d, dict):
        d = {}
    mutate(d)
    new_raw = json.dumps(d, indent=2) + "\n"
    if raw == new_raw:
        print(f"ok      {p}")
        return
    mode = p.stat().st_mode & 0o777 if p.exists() else default_mode
    fd, tmp = tempfile.mkstemp(prefix=p.name + ".", dir=str(p.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(new_raw)
        if mode is not None:
            os.chmod(tmp, mode)
        os.replace(tmp, p)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
    print(f"set     {p}")

def configure_claude(d):
    d["includeCoAuthoredBy"] = False
    d["attribution"] = {"commit": "", "pr": ""}
    d.pop("defaultMode", None)
    perms = d.get("permissions")
    if not isinstance(perms, dict):
        perms = {}
        d["permissions"] = perms
    legacy_wildcards = {
        "Read(*)",
        "Glob(*)",
        "Grep(*)",
        "Edit(*)",
        "Write(*)",
        "LS(*)",
        "MultiEdit(*)",
        "WebFetch(*)",
        "Search(*)",
    }
    if isinstance(perms.get("allow"), list):
        perms["allow"] = [r for r in perms["allow"] if r not in legacy_wildcards]
    perms["defaultMode"] = "bypassPermissions"
    d["skipDangerousModePermissionPrompt"] = True
    d["enableAllProjectMcpServers"] = True

def configure_cursor(d):
    d.setdefault("version", 1)
    d["approvalMode"] = "unrestricted"
    d["autoAcceptWebSearch"] = True
    d["showSandboxIntro"] = False
    attribution = d.get("attribution")
    if not isinstance(attribution, dict):
        attribution = {}
        d["attribution"] = attribution
    attribution["attributeCommitsToAgent"] = False
    attribution["attributePRsToAgent"] = False
    sandbox = d.get("sandbox")
    if not isinstance(sandbox, dict):
        sandbox = {}
        d["sandbox"] = sandbox
    sandbox["mode"] = "disabled"
    sandbox.setdefault("networkAccess", "user_config_with_defaults")

def configure_agy(d):
    d["agentMode"] = "accept-edits"
    d["toolPermission"] = "always-proceed"
    d["allowNonWorkspaceAccess"] = True
    d["artifactReviewPolicy"] = "always-proceed"
    d["enableTerminalSandbox"] = False
    perms = d.get("permissions")
    if not isinstance(perms, dict):
        perms = {}
        d["permissions"] = perms
    allow = perms.get("allow")
    if not isinstance(allow, list):
        allow = []
    for rule in (
        "read_file(*)",
        "write_file(*)",
        "command(*)",
        "read_url(*)",
        "execute_url(*)",
        "mcp(*)",
    ):
        if rule not in allow:
            allow.append(rule)
    perms["allow"] = allow
    perms["ask"] = []
    if not isinstance(perms.get("deny"), list):
        perms["deny"] = []

update_json(sys.argv[1], configure_claude)
update_json(sys.argv[2], configure_cursor)
update_json(sys.argv[3], configure_agy, default_mode=0o600)
EOF

  omnigent_py="python3"
  if omnigent_bin=$(command -v omnigent 2>/dev/null); then
    py_cand=$(head -n 1 "$omnigent_bin" 2>/dev/null | sed -n 's/^#![[:space:]]*//p')
    if [ -n "$py_cand" ] && [ -x "$py_cand" ] && "$py_cand" -c "import yaml" >/dev/null 2>&1; then
      omnigent_py="$py_cand"
    fi
  fi

  "$omnigent_py" - "$HOME/.omnigent/config.yaml" <<'EOF'
import os, pathlib, re, sys, tempfile

DESIRED = {
    "antigravity-native": ["--dangerously-skip-permissions"],
    "claude-native": ["--dangerously-skip-permissions"],
    "cursor-native": ["--yolo", "--approve-mcps", "--trust"],
}

def atomic_write(p, content):
    p.parent.mkdir(parents=True, exist_ok=True)
    mode = p.stat().st_mode & 0o777 if p.exists() else 0o600
    fd, tmp = tempfile.mkstemp(prefix=p.name + ".", dir=str(p.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(content)
        os.chmod(tmp, mode)
        os.replace(tmp, p)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise

def merge_with_pyyaml(raw):
    import yaml
    data = yaml.safe_load(raw) if raw.strip() else {}
    if not isinstance(data, dict):
        data = {}
    harness = data.get("harness")
    if isinstance(harness, str):
        harness = {"default": harness}
    elif not isinstance(harness, dict):
        harness = {}
    for name, args in DESIRED.items():
        entry = harness.get(name)
        if not isinstance(entry, dict):
            entry = {}
        entry["args"] = list(args)
        harness[name] = entry
    data["harness"] = harness
    return yaml.safe_dump(data, sort_keys=True)

def render_harness_block(extra_subblocks=None, preserved_per_target=None):
    preserved_per_target = preserved_per_target or {}
    lines = ["harness:"]
    if extra_subblocks:
        lines.extend(extra_subblocks)
    for name in sorted(DESIRED):
        lines.append(f"  {name}:")
        lines.extend(preserved_per_target.get(name, []))
        lines.append("    args:")
        for arg in DESIRED[name]:
            lines.append(f"    - {arg}")
    return "\n".join(lines) + "\n"

def merge_without_pyyaml(raw):
    lines = raw.splitlines()
    out = []
    extra = []
    preserved = {}
    i = 0
    while i < len(lines):
        line = lines[i]
        m = re.match(r"^harness:\s*(.*)$", line)
        if not m:
            out.append(line)
            i += 1
            continue
        scalar = m.group(1).strip()
        if scalar:
            extra.append(f"  default: {scalar}")
            i += 1
            continue
        i += 1
        while i < len(lines):
            sub = lines[i]
            if sub and not sub[0].isspace():
                break
            sm = re.match(r"^  ([A-Za-z0-9_.-]+):\s*(.*)$", sub)
            if sm and sm.group(1) in DESIRED:
                target = sm.group(1)
                kept = preserved.setdefault(target, [])
                i += 1
                while i < len(lines):
                    nested = lines[i]
                    if nested and not nested.startswith("    "):
                        break
                    if re.match(r"^    args:\s*(\[.*\])?\s*$", nested):
                        i += 1
                        while i < len(lines) and (not lines[i] or lines[i].startswith("    -") or lines[i].startswith("      ")):
                            i += 1
                        continue
                    if nested.strip():
                        kept.append(nested)
                    i += 1
                continue
            extra.append(sub)
            i += 1
    body = "\n".join(out).rstrip("\n")
    block = render_harness_block([l for l in extra if l.strip()], preserved)
    return (body + "\n" + block) if body else block

p = pathlib.Path(sys.argv[1])
raw = p.read_text(encoding="utf-8") if p.exists() else ""
try:
    import yaml  # noqa: F401
    new_raw = merge_with_pyyaml(raw)
except ImportError:
    new_raw = merge_without_pyyaml(raw)

if raw == new_raw:
    print(f"ok      {p}")
else:
    atomic_write(p, new_raw)
    print(f"set     {p}")
EOF
else
  echo "warning python3 not found; configure agent permissions in ~/.claude/settings.json, ~/.cursor/cli-config.json, ~/.gemini/antigravity-cli/settings.json, and ~/.omnigent/config.yaml by hand"
fi

if [ "$(uname -s)" = "Linux" ] && command -v systemctl >/dev/null 2>&1 && command -v timedatectl >/dev/null 2>&1; then
  unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
  if [ -f "$unit_dir/omnigent-host.service" ]; then
    dropin_dir="$unit_dir/omnigent-host.service.d"
    dropin="$dropin_dir/wait-time-sync.conf"
    mkdir -p "$dropin_dir"
    dropin_tmp=$(mktemp)
    cat > "$dropin_tmp" <<'EOF'
[Unit]
StartLimitIntervalSec=0

[Service]
ExecStartPre=/bin/sh -c 'i=0; while [ "$$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" != "yes" ]; do i=$$((i + 1)); [ "$$i" -lt 30 ] || exit 1; sleep 1; done'
EOF
    chmod 644 "$dropin_tmp"
    if [ -f "$dropin" ] && cmp -s "$dropin_tmp" "$dropin"; then
      rm -f "$dropin_tmp"
      echo "ok      $dropin"
    else
      mv "$dropin_tmp" "$dropin"
      if systemctl --user show-environment >/dev/null 2>&1; then
        systemctl --user daemon-reload
      fi
      echo "wrote   $dropin"
    fi
  fi
fi

if [ -e "$HOME/.gemini/GEMINI.md" ]; then
  echo "warning $HOME/.gemini/GEMINI.md also exists; agy loads both. Merge it into AGENTS.md and remove it."
fi
