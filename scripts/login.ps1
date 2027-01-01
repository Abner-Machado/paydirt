<#
  login.ps1 - opens one browser window with a dedicated profile so a human can sign in once.
  After that, the whole pipeline runs unattended for as long as the session lives.

  Why a dedicated profile instead of your everyday browser: read docs/WHAT-DOES-NOT-WORK.md.
  The short version is that Chrome 127 and later seals its cookie jar with app-bound
  encryption, so yt-dlp cannot read it, and every cookie-free route is blocked by a bot check.

  The password is typed by the human, in this window. No agent types a password.
#>
[CmdletBinding()]
param([string]$Config = "")

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $Config) { $Config = Join-Path $Root "config/paydirt.json" }
if (-not (Test-Path $Config)) { throw "No config at $Config. Copy config/paydirt.example.json first." }

$cfg = Get-Content $Config -Raw | ConvertFrom-Json
$profileDir = $cfg.browserProfileDir
if (-not [System.IO.Path]::IsPathRooted($profileDir)) { $profileDir = Join-Path $Root $profileDir }
New-Item -ItemType Directory -Force -Path $profileDir | Out-Null

# Prefer a Chromium that Playwright already downloaded; fall back to one on PATH.
$candidates = @()
$candidates += Get-ChildItem "$env:LOCALAPPDATA/ms-playwright" -Recurse -Filter "chrome.exe" -ErrorAction SilentlyContinue
$candidates += Get-ChildItem "$env:HOME/Library/Caches/ms-playwright" -Recurse -Filter "Chromium" -ErrorAction SilentlyContinue
$candidates += Get-ChildItem "$env:HOME/.cache/ms-playwright" -Recurse -Filter "chrome" -ErrorAction SilentlyContinue
# Playwright renames the folder between builds (chrome-win became chrome-win64), so the
# search is recursive for the binary instead of a fixed path that rots.
$browser = $candidates | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
if (-not $browser) {
  foreach ($n in @("chromium", "chromium-browser", "chrome", "google-chrome")) {
    $c = Get-Command $n -ErrorAction SilentlyContinue
    if ($c) { $browser = $c.Source; break }
  }
}
if (-not $browser) { throw "No Chromium found. Install one, or run: npx playwright install chromium" }

Write-Host "Do this once, then close the window:"
Write-Host "  1. Sign in to the account that is subscribed to the channels you track."
Write-Host "  2. Open youtube.com and confirm it shows you signed in."
Write-Host "Profile: $profileDir"
Write-Host "Browser: $browser"

& $browser --user-data-dir="$profileDir" --no-first-run --no-default-browser-check "https://www.youtube.com/" | Out-Null

