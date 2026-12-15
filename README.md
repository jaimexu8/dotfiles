# Dotfiles

## Structure

- agents/ - Global instructions and shared skills for Claude Code, Cursor, Antigravity, Codex, and Omnigent (`AGENTS.md`, `skills/`, weekly upstream refresh on `diddy`)
- caelestia/ - Caelestia shell config
- git/ - Global Git config & ignore files
- nvim/ - Neovim (init.lua + lazy-lock.json)
- ssh/ - SSH client config (host aliases, keepalive, connection multiplexing)
- tokens/ - Cross-machine AI token usage tracker (SQLite ledger on `diddy`, background sync timers)
- vim/ - Vim config (.vimrc)
- windows/ - Native Windows setup (`install.ps1`: winget packages + links for Neovim, Git, WezTerm, agent skills)
- wezterm/ - WezTerm terminal emulator configuration (cross-platform)
- zsh/ - Zsh config (prompt, aliases, `dotupdate`, `usage`, mounts)
- update.sh - Pull, restow, sync agent links, and install missing shell packages
- stow.sh - Symlink the stowed packages into `$HOME`

## Updating

From any machine with this repo at `~/dotfiles`:

```bash
dotupdate
```

That runs `~/dotfiles/update.sh`, which:

1. `git pull --ff-only` (skip with `--no-pull` if you have local commits/work)
2. Restows configs via `stow.sh`
3. Refreshes agent instruction + skill links (`agents/link.sh`)
4. On `diddy`, ensures the weekly agent-skills refresh timer is installed
5. Installs any missing shell packages (`eza`, `zsh-autosuggestions`, `zsh-syntax-highlighting`) via brew/apt/pacman/dnf
6. Relinks WezTerm / Caelestia when those tools are present
7. Optionally restores Neovim plugins (`--nvim`, or automatically when `lazy-lock.json` changed)

Useful flags:

| Flag | Effect |
| :--- | :--- |
| `--no-pull` | Skip `git pull` (restow / package sync only) |
| `--no-packages` | Skip installing shell packages |
| `--nvim` | Force `Lazy! restore` |

After `dotupdate`, run `source ~/.zshrc` (or open a new shell) to pick up zsh changes. Reload WezTerm with `Cmd+R` / restart if its config changed.

## Shell

- **Prompt**: Rosé Pine Moon colors with git branch; `*` when the worktree is dirty
- **Listings**: `ls` / `ll` / `la` / `lt` use `eza` when installed (falls back to system `ls`)
- **Plugins**: zsh-autosuggestions + zsh-syntax-highlighting when present
- **`usage`**: side-by-side Claude Code / Antigravity quota (`usage --claude`, `usage --agy`, `usage --raw`)
- **`tokens`**: cross-machine token usage hosted on `diddy` (`tokens`, `tokens week`, `tokens --daily`, `tokens --models`, `tokens --machines`, `tokens import-cursor <csv>`, `tokens connect <url> [token]`, `tokens status`)
- **`yank <file>`**: copy a file to the clipboard over SSH via OSC 52

Agent CLIs (`claude`, `agy`, `agent` / `cursor-agent`) are wrapped to skip permission prompts; those defaults are also merged into local config files by `agents/link.sh` / `dotupdate`.

## Agent skills

Shared skills live in `agents/skills/` and are linked into:

- `~/.agents/skills` (Codex + Omnigent + Antigravity via `~/.gemini/config/skills.json`)
- `~/.gemini/skills/<name>` (Antigravity + Gemini CLI)
- `~/.claude/skills/<name>`
- `~/.cursor/skills/<name>`

Upstream sources are listed in `agents/skills.sources`. On `diddy`, `agent-skills-update.timer` runs `agents/update-skills.sh` weekly (Sunday ~04:30), commits changes, and pushes to `origin/main`. Run it by hand with `~/dotfiles/agents/update-skills.sh`.

## WezTerm Hotkeys

Leader Key: **`Ctrl + A`** (1-second timeout. Press `Ctrl + A` twice to pass `Ctrl + A` through to terminal apps).

### Panes (Tmux-style)

| Shortcut | Action |
| :--- | :--- |
| `Leader` + `\|` or `\` | Split pane horizontally (left / right) |
| `Leader` + `-` | Split pane vertically (top / bottom) |
| `Leader` + `h` / `j` / `k` / `l` or `Arrows` | Navigate between panes |
| `Leader` + `Shift` + `H` / `J` / `K` / `L` | Resize active pane |
| `Leader` + `z` | Toggle pane zoom (maximize / restore) |
| `Leader` + `x` | Close current pane (with confirmation) |

### Tabs

| Linux / Windows | macOS | Action |
| :--- | :--- | :--- |
| `Ctrl + Shift + T` or `Leader` + `c` | `Cmd + T` or `Leader` + `c` | New tab |
| `Ctrl + Shift + W` | `Cmd + W` | Close tab |
| `Leader` + `n` / `Leader` + `p` | `Leader` + `n` / `Leader` + `p` | Next / Previous tab |
| `Alt + 1` .. `Alt + 9` | `Cmd + 1` .. `Cmd + 9` | Switch to tab 1-9 |
| - | `Cmd + Shift + {` / `}` | Previous / Next tab |

### Clipboard, Search & Navigation

| Shortcut | Action |
| :--- | :--- |
| `Ctrl + C` (with selection) / `Ctrl + Shift + C` / `Cmd + C` | Copy to clipboard |
| `Ctrl + V` / `Ctrl + Shift + V` / `Cmd + V` or `Right-Click` | Paste from clipboard |
| `Leader` + `v` | Send literal `Ctrl + V` (Windows / Linux) |
| `Leader` + `[` | Enter Copy Mode (navigate scrollback with Vim keys) |
| `Leader` + `/` | Search in scrollback buffer |
| `Ctrl + Click` / `Cmd + Click` | Open hyperlink at mouse cursor |

### General & Windows

| Shortcut | Action |
| :--- | :--- |
| `Leader` + `?` / `F1` / `Ctrl+Shift+?` | **Open Keybindings Cheatsheet Popup** (fuzzy searchable modal) |
| `Leader` + `Space` | Open Launcher menu (switch shells, WSL distros) |
| `Ctrl + Shift + P` / `Cmd + P` | Command Palette |
| `Alt + Enter` | Toggle Fullscreen |
| `Ctrl + Shift + +` / `-` / `0` | Increase / Decrease / Reset font size |

## Neovim / Vim Configuration & Hotkeys

### Custom Shortcuts

| Mode | Shortcut | Command | Action |
| :--- | :--- | :--- | :--- |
| **Visual** | `Ctrl + C` | `"+y` | Copy selection to system clipboard |
| **Normal** | `Ctrl + V` | `"+p` | Paste from system clipboard after cursor |
| **Insert** | `Ctrl + V` | `<C-r><C-o>+` | Paste from system clipboard with formatting & indentation preserved |

> **Note:** Standard Vim commands (`y` to yank, `p` to paste, `d` to delete) also sync automatically to the system clipboard via `clipboard = "unnamedplus"`.

## Installation

First-time setup on a machine. Afterward, keep it current with `dotupdate` (see **Updating** above).

### apt (Debian, Ubuntu)

```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/jaimexu8/dotfiles/main/install-apt.sh)"
```

### dnf (Fedora, Amazon Linux 2023)

```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/jaimexu8/dotfiles/main/install-dnf.sh)"
```

### brew (macOS)

```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/jaimexu8/dotfiles/main/install-brew.sh)"
```

### pacman (Arch)

```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/jaimexu8/dotfiles/main/install-pacman.sh)"
```

### winget (Windows, native)

For the Windows side of a WSL machine. Needs Developer Mode on (or an elevated shell) for file symlinks. Clone to `%USERPROFILE%\dotfiles` and run from PowerShell. Re-running pulls, upgrades packages, and relinks, so it is also the update command.

```powershell
git clone https://github.com/jaimexu8/dotfiles $HOME\dotfiles
powershell -ExecutionPolicy Bypass -File $HOME\dotfiles\windows\install.ps1 [-WezTerm] [-NoPull] [-NoPackages]
```

It installs Neovim, Git, ripgrep, fd, zig (C compiler for treesitter), and tree-sitter CLI, and links nvim, `.gitconfig`, `.gitignore_global`, the WezTerm config, and shared agent skills. zsh, tmux, ssh, and the other Unix-only packages are skipped.
