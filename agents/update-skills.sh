#!/bin/sh
# Refresh vendored agent skills from upstream, commit, and push to origin/main.
# Intended to run on diddy via the weekly systemd timer (or by hand).
set -eu

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SKILLS_DIR="$REPO_DIR/agents/skills"
SOURCES="$REPO_DIR/agents/skills.sources"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles-skills"
STAGING="$CACHE_DIR/staging"
LOG_DIR="$CACHE_DIR"
DO_PUSH=1
DO_COMMIT=1

while [ $# -gt 0 ]; do
  case "$1" in
    --no-push) DO_PUSH=0 ;;
    --no-commit) DO_COMMIT=0; DO_PUSH=0 ;;
    -h|--help)
      echo "Usage: update-skills.sh [--no-commit] [--no-push]"
      exit 0
      ;;
    *)
      echo "update-skills.sh: unknown option '$1'" >&2
      exit 1
      ;;
  esac
  shift
done

if ! command -v git >/dev/null 2>&1; then
  echo "update-skills.sh: git is required" >&2
  exit 1
fi

if [ ! -f "$SOURCES" ]; then
  echo "update-skills.sh: missing $SOURCES" >&2
  exit 1
fi

mkdir -p "$SKILLS_DIR" "$STAGING" "$LOG_DIR"
cd "$REPO_DIR"

if [ -n "$(git status --porcelain -- agents/skills agents/skills.sources)" ]; then
  echo "update-skills.sh: refusing to run with local changes under agents/skills" >&2
  git status --porcelain -- agents/skills agents/skills.sources >&2
  exit 1
fi

git fetch origin main
branch=$(git rev-parse --abbrev-ref HEAD)
if [ "$branch" != "main" ]; then
  echo "update-skills.sh: must run on main (currently on $branch)" >&2
  exit 1
fi
git merge --ff-only origin/main

updated=""
failed=""

sync_one() {
  name=$1
  url=$2
  path=$3
  dest="$SKILLS_DIR/$name"
  work="$STAGING/$name"
  rm -rf "$work"
  mkdir -p "$work"

  echo "fetch   $name ($url)"
  if ! git clone --depth 1 --quiet "$url" "$work/repo"; then
    echo "fail    $name: clone failed" >&2
    failed="$failed $name"
    return 0
  fi

  rm -rf "$dest"
  mkdir -p "$dest"

  case "$path" in
    .)
      rsync -a --delete \
        --exclude '.git' \
        --exclude '.github' \
        "$work/repo/" "$dest/"
      ;;
    *,*)
      old_ifs=$IFS
      IFS=,
      # shellcheck disable=SC2086
      set -- $path
      IFS=$old_ifs
      for item in "$@"; do
        src="$work/repo/$item"
        if [ ! -e "$src" ]; then
          echo "fail    $name: missing $item in upstream" >&2
          failed="$failed $name"
          return 0
        fi
        if [ -d "$src" ]; then
          mkdir -p "$dest/$(basename "$item")"
          rsync -a "$src/" "$dest/$(basename "$item")/"
        else
          cp -a "$src" "$dest/$(basename "$item")"
        fi
      done
      ;;
    *.md)
      src="$work/repo/$path"
      if [ ! -f "$src" ]; then
        echo "fail    $name: missing $path in upstream" >&2
        failed="$failed $name"
        return 0
      fi
      cp -a "$src" "$dest/SKILL.md"
      ;;
    *)
      src="$work/repo/$path"
      if [ ! -d "$src" ]; then
        echo "fail    $name: missing directory $path in upstream" >&2
        failed="$failed $name"
        return 0
      fi
      rsync -a --delete --exclude '.git' "$src/" "$dest/"
      ;;
  esac

  if [ ! -f "$dest/SKILL.md" ]; then
    echo "fail    $name: no SKILL.md after sync" >&2
    failed="$failed $name"
    return 0
  fi

  echo "ok      $name"
  updated="$updated $name"
}

while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    ''|\#*) continue ;;
  esac
  # shellcheck disable=SC2086
  set -- $line
  if [ $# -lt 3 ]; then
    echo "skip    malformed sources line: $line" >&2
    continue
  fi
  sync_one "$1" "$2" "$3"
done < "$SOURCES"

rm -rf "$STAGING"

if [ -z "$(git status --porcelain agents/skills)" ]; then
  echo "unchanged agents/skills"
  [ -n "$failed" ] && exit 1
  exit 0
fi

echo "changed$(printf '%s' "$updated")"
git add agents/skills

if [ "$DO_COMMIT" -eq 0 ]; then
  echo "staged  agents/skills (--no-commit)"
  exit 0
fi

updated_list=$(printf '%s' "$updated" | sed 's/^ *//;s/ /, /g')
if [ -n "$updated_list" ]; then
  msg="chore: refresh agent skills ($updated_list)"
else
  msg="chore: refresh agent skills"
fi
git commit -m "$(cat <<EOF
$msg

EOF
)"

if [ "$DO_PUSH" -eq 1 ]; then
  git push origin main
  echo "pushed  origin/main"
else
  echo "committed locally (--no-push)"
fi

"$REPO_DIR/agents/link.sh"

[ -n "$failed" ] && exit 1
exit 0
