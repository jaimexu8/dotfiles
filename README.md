# Dotfiles

## Structure

- agents/ - Global instructions and shared skills for Claude Code, Cursor, Antigravity, and Codex (`AGENTS.md`, `skills/`, weekly upstream refresh on `diddy`)
- git/ - Global Git config & ignore files
- nvim/ - Neovim (init.lua + lazy-lock.json)
- ssh/ - SSH client config: `hosts` (host aliases, keepalive) is shared with Windows; `config` includes it and adds connection multiplexing, which Windows OpenSSH lacks
- tmux/ - Tmux config (`.tmux.conf`)
- windows/ - Native Windows setup (`install.ps1`: winget packages + links for Neovim, Git, WezTerm, agent skills)
- wezterm/ - WezTerm terminal emulator configuration (cross-platform)
- zsh/ - Zsh config (prompt, aliases, `dotupdate`)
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
5. Installs any missing shell packages (`eza`, `zsh-autosuggestions`, `zsh-syntax-highlighting`) via brew/apt/dnf
6. Relinks WezTerm when installed
7. Restores Neovim plugins automatically when any installed plugin drifts from `lazy-lock.json` (or force with `--nvim`)

Useful flags:

| Flag | Effect |
| :--- | :--- |
| `--no-pull` | Skip `git pull` (restow / package sync only) |
| `--no-packages` | Skip installing shell packages |
| `--nvim` | Force `Lazy! restore` |

`dotupdate` reloads `~/.zshrc` automatically. Reload WezTerm with `Cmd+R` / restart if its config changed.

## Shell

- **Prompt**: Rosé Pine Moon colors with git branch; `*` when the worktree is dirty
- **Listings**: `ls` / `ll` / `la` / `lt` use `eza` when installed (falls back to system `ls`)
- **Plugins**: zsh-autosuggestions + zsh-syntax-highlighting when present
- **`yank <file>`**: copy a file to the clipboard over SSH via OSC 52

## Agents

Global instructions (`AGENTS.md`) and shared skills live in `agents/` and are linked by `agents/link.sh` / `dotupdate` (which also merges CLI permission defaults into `~/.claude/settings.json`, `~/.cursor/cli-config.json`, and `~/.gemini/antigravity-cli/settings.json`):

- `~/.agents/skills` (Codex + Antigravity via `~/.gemini/config/skills.json`)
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

## Neovim Configuration & Hotkeys

### Custom Shortcuts

| Mode | Shortcut | Command | Action |
| :--- | :--- | :--- | :--- |
| **Visual** | `Ctrl + C` | `"+y` | Copy selection to system clipboard |
| **Normal** | `Ctrl + V` | `"+p` | Paste from system clipboard after cursor |
| **Insert** | `Ctrl + V` | `<C-r><C-o>+` | Paste from system clipboard with formatting & indentation preserved |

> **Note:** Standard Vim commands (`y` to yank, `p` to paste, `d` to delete) also sync automatically to the system clipboard via `clipboard = "unnamedplus"`.

## Installation

First-time setup on a machine. Afterward, keep it current with `dotupdate` (see **Updating** above).

### apt

```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/jaimexu8/dotfiles/main/install-apt.sh)"
```

### dnf

```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/jaimexu8/dotfiles/main/install-dnf.sh)"
```

### brew

```bash
bash -c "$(curl -sL https://raw.githubusercontent.com/jaimexu8/dotfiles/main/install-brew.sh)"
```

### winget

For the Windows side of a WSL machine. Needs Developer Mode on (or an elevated shell) for file symlinks. Clone to `%USERPROFILE%\dotfiles` and run from PowerShell. Re-running pulls, upgrades packages, and relinks, so it is also the update command.

```powershell
git clone https://github.com/jaimexu8/dotfiles $HOME\dotfiles
powershell -ExecutionPolicy Bypass -File $HOME\dotfiles\windows\install.ps1 [-WezTerm] [-NoPull] [-NoPackages]
```

It installs Neovim, Git, ripgrep, fd, zig (C compiler for treesitter), and tree-sitter CLI, and links nvim, `.gitconfig`, `.gitignore_global`, the SSH host aliases (`windows/ssh_config` includes `ssh/.ssh/hosts`), the WezTerm config, and shared agent skills. zsh, tmux, and the other Unix-only packages are skipped.

To accept SSH over Tailscale, run `windows\sshd.ps1` once from an elevated PowerShell. It installs and starts OpenSSH Server, opens port 22 to Tailscale addresses only, sets PowerShell as the login shell, and authorizes the given key.

```powershell
powershell -ExecutionPolicy Bypass -File $HOME\dotfiles\windows\sshd.ps1 -PublicKey "ssh-ed25519 AAAA... jaime"
```
