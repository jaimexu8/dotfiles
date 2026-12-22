[CmdletBinding()]
param(
  [switch]$NoPull,
  [switch]$NoPackages,
  [switch]$WezTerm
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot

$packages = @(
  'Neovim.Neovim',
  'Git.Git',
  'BurntSushi.ripgrep.MSVC',
  'sharkdp.fd',
  'zig.zig',
  'tree-sitter.tree-sitter-cli'
)
if ($WezTerm) { $packages += 'wezterm.wezterm' }

function Install-Package([string]$id) {
  winget list --id $id --exact --accept-source-agreements *> $null
  if ($LASTEXITCODE -eq 0) {
    winget upgrade --id $id --exact --silent --accept-source-agreements --accept-package-agreements
  } else {
    winget install --id $id --exact --silent --accept-source-agreements --accept-package-agreements
  }
}

function Set-Link([string]$link, [string]$target, [string]$type) {
  $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
  if ($item) {
    if ($item.LinkType -and $item.Target -contains $target) { return }
    $parent = Split-Path -Parent $link
    if ((Split-Path -Leaf $parent) -eq 'skills') {
      $backupDir = Join-Path $env:LOCALAPPDATA 'dotfiles\backups'
      New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
      $owner = Split-Path -Leaf (Split-Path -Parent $parent)
      $stamp = Get-Date -Format 'yyyyMMddHHmmss'
      $backup = Join-Path $backupDir "$owner-$(Split-Path -Leaf $link).bak.$stamp"
    } else {
      $backup = "$link.bak"
    }
    Write-Host "Backing up $link -> $backup"
    Move-Item -LiteralPath $link -Destination $backup -Force
  }
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $link) | Out-Null
  try {
    New-Item -ItemType $type -Path $link -Target $target | Out-Null
    Write-Host "Linked $link -> $target"
  } catch {
    Write-Warning "Could not link $link (enable Developer Mode or run elevated): $($_.Exception.Message)"
  }
}

if (-not $NoPull) {
  git -C $repo pull --ff-only
}

if (-not $NoPackages) {
  foreach ($id in $packages) { Install-Package $id }
}

Set-Link (Join-Path $env:LOCALAPPDATA 'nvim') (Join-Path $repo 'nvim\.config\nvim') 'Junction'
Set-Link (Join-Path $HOME '.gitconfig') (Join-Path $repo 'git\.gitconfig') 'SymbolicLink'
Set-Link (Join-Path $HOME '.gitignore_global') (Join-Path $repo 'git\.gitignore_global') 'SymbolicLink'
Set-Link (Join-Path $HOME '.ssh\config') (Join-Path $repo 'windows\ssh_config') 'SymbolicLink'
Set-Link (Join-Path $HOME '.ssh\hosts') (Join-Path $repo 'ssh\.ssh\hosts') 'SymbolicLink'
if ($WezTerm -or (Get-Command wezterm -ErrorAction SilentlyContinue)) {
  Set-Link (Join-Path $HOME '.wezterm.lua') (Join-Path $repo 'wezterm\wezterm.lua') 'SymbolicLink'
}

$skillsSrc = Join-Path $repo 'agents\skills'
if (Test-Path -LiteralPath $skillsSrc -PathType Container) {
  Set-Link (Join-Path $HOME '.agents\skills') $skillsSrc 'Junction'
  $claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
  $skillRoots = @(
    (Join-Path $claudeDir 'skills'),
    (Join-Path $HOME '.cursor\skills'),
    (Join-Path $HOME '.gemini\skills')
  )
  foreach ($skill in Get-ChildItem -LiteralPath $skillsSrc -Directory) {
    if (-not (Test-Path -LiteralPath (Join-Path $skill.FullName 'SKILL.md') -PathType Leaf)) { continue }
    foreach ($root in $skillRoots) {
      Set-Link (Join-Path $root $skill.Name) $skill.FullName 'Junction'
    }
  }
}
