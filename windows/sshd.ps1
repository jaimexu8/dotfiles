#Requires -RunAsAdministrator
[CmdletBinding()]
param(
  [Parameter(Mandatory)]
  [string]$PublicKey
)

$ErrorActionPreference = 'Stop'

$capability = Get-WindowsCapability -Online -Name 'OpenSSH.Server*' | Select-Object -First 1
if ($capability.State -ne 'Installed') {
  if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
    throw 'Windows has a pending reboot. Restart, then run this script again.'
  }
  Add-WindowsCapability -Online -Name $capability.Name | Out-Null
}

Set-Service -Name sshd -StartupType Automatic
Start-Service sshd

$ruleName = 'OpenSSH-Server-Tailscale'
if (-not (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -Name $ruleName -DisplayName 'OpenSSH Server (Tailscale)' `
    -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -Profile Any `
    -RemoteAddress '100.64.0.0/10', 'fd7a:115c:a1e0::/48' | Out-Null
}

$shell = (Get-Command pwsh -ErrorAction SilentlyContinue).Source
if (-not $shell) { $shell = (Get-Command powershell).Source }
New-Item -Path 'HKLM:\SOFTWARE\OpenSSH' -Force | Out-Null
Set-ItemProperty -Path 'HKLM:\SOFTWARE\OpenSSH' -Name DefaultShell -Value $shell

function Add-Key([string]$file) {
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $file) | Out-Null
  $existing = if (Test-Path -LiteralPath $file) { Get-Content -LiteralPath $file } else { @() }
  if ($existing -notcontains $PublicKey) {
    Add-Content -LiteralPath $file -Value $PublicKey -Encoding ascii
  }
}

$isAdmin = ([Security.Principal.WindowsIdentity]::GetCurrent()).Groups.Value -contains 'S-1-5-32-544'
if ($isAdmin) {
  $file = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
  Add-Key $file
  icacls.exe $file /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
} else {
  Add-Key (Join-Path $HOME '.ssh\authorized_keys')
}

Write-Host "sshd is running. Log in as: $env:USERNAME"
