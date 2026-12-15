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
    $backup = "$link.bak"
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
if ($WezTerm -or (Get-Command wezterm -ErrorAction SilentlyContinue)) {
  Set-Link (Join-Path $HOME '.wezterm.lua') (Join-Path $repo 'wezterm\wezterm.lua') 'SymbolicLink'
}
