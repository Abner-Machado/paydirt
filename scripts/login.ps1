<#
.SYNOPSIS
  Opens a sign-in window using the browser you already have, in a profile of its own.

.DESCRIPTION
  Run this once. It finds your installed browser, creates a separate profile for paydirt,
  opens YouTube in it, and waits for you to sign in. After that the pipeline runs unattended
  for as long as the session lives.

  It does not touch your everyday profile, your tabs, your extensions or your history.

  Why a separate profile at all: Chrome 127 and later seals the cookie jar of a profile it
  has already encrypted, and yt-dlp cannot read it. A profile created fresh by the same
  browser has no such key, which was measured on 2027-01-01 by reading Local State and then
  extracting from it. See docs/WHAT-DOES-NOT-WORK.md.

  You type the password. No script and no agent types it for you.

.EXAMPLE
  pwsh ./scripts/login.ps1
  pwsh ./scripts/login.ps1 -Browser brave
#>
[CmdletBinding()]
param(
  [string]$Config = "",
  [ValidateSet("", "chrome", "brave", "edge", "chromium", "vivaldi", "opera", "firefox")]
  [string]$Browser = ""
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $Config) { $Config = Join-Path $Root "config/paydirt.json" }
if (-not (Test-Path $Config)) {
  Copy-Item (Join-Path $Root "config/paydirt.example.json") $Config
  Write-Host "No config found, so I copied config/paydirt.example.json to config/paydirt.json."
  Write-Host "Open it later and put your own channels in. Carrying on with sign-in."
}
$cfg = Get-Content $Config -Raw | ConvertFrom-Json

$profileDir = $cfg.browserProfileDir
if (-not [System.IO.Path]::IsPathRooted($profileDir)) { $profileDir = Join-Path $Root $profileDir }
New-Item -ItemType Directory -Force -Path $profileDir | Out-Null

# ---------------------------------------------------------------- find a browser
# Ordered by how likely a person already has it. The key on the left is the name yt-dlp
# expects in --cookies-from-browser, so detection and extraction never drift apart.
$known = [ordered]@{
  chrome   = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
               "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
               "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe",
               "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
               "/usr/bin/google-chrome", "/usr/bin/google-chrome-stable")
  brave    = @("$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe",
               "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\Application\brave.exe",
               "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
               "/usr/bin/brave-browser")
  edge     = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
               "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
               "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
               "/usr/bin/microsoft-edge")
  vivaldi  = @("$env:LOCALAPPDATA\Vivaldi\Application\vivaldi.exe",
               "/Applications/Vivaldi.app/Contents/MacOS/Vivaldi", "/usr/bin/vivaldi")
  chromium = @("/usr/bin/chromium", "/usr/bin/chromium-browser",
               "/Applications/Chromium.app/Contents/MacOS/Chromium")
  firefox  = @("$env:ProgramFiles\Mozilla Firefox\firefox.exe",
               "/Applications/Firefox.app/Contents/MacOS/firefox", "/usr/bin/firefox")
}

$picked = $null; $exe = $null
$order = if ($Browser) { @($Browser) } else { @($known.Keys) }
foreach ($name in $order) {
  foreach ($p in $known[$name]) {
    if ($p -and (Test-Path $p)) { $picked = $name; $exe = $p; break }
  }
  if ($exe) { break }
}
# Last resort: something on PATH.
if (-not $exe) {
  foreach ($pair in @(@("chrome","chrome"), @("chrome","google-chrome"), @("brave","brave-browser"),
                      @("chromium","chromium"), @("edge","msedge"), @("firefox","firefox"))) {
    $c = Get-Command $pair[1] -ErrorAction SilentlyContinue
    if ($c) { $picked = $pair[0]; $exe = $c.Source; break }
  }
}
if (-not $exe) {
  throw "No browser found. Install Chrome, Brave, Edge, Chromium, Vivaldi or Firefox, then run this again."
}

# Remember the choice so the pipeline passes the right name to yt-dlp without guessing.
$cfg | Add-Member -NotePropertyName browserFamily -NotePropertyValue $picked -Force
$cfg | ConvertTo-Json -Depth 10 | Set-Content -Path $Config -Encoding utf8

Write-Host ""
Write-Host "Browser : $picked"
Write-Host "Path    : $exe"
Write-Host "Profile : $profileDir"
Write-Host ""
Write-Host "A window is opening now. Do this once, then close it:"
Write-Host "  1. Click Sign in, top right."
Write-Host "  2. Sign in with the account subscribed to the channels you follow."
Write-Host "  3. Confirm your avatar shows in the corner."
Write-Host "  4. Close the window. Leaving it open locks the cookie file."
Write-Host ""
Write-Host "This is a separate profile. Your normal windows, tabs and extensions are untouched."
Write-Host ""

if ($picked -eq "firefox") {
  & $exe -profile "$profileDir" -no-remote "https://www.youtube.com/"
} else {
  & $exe --user-data-dir="$profileDir" --no-first-run --no-default-browser-check "https://www.youtube.com/"
}

Write-Host ""
Write-Host "Window closed. Check it took with:  pwsh ./paydirt.ps1 -Doctor"
