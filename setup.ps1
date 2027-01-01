<#
.SYNOPSIS
  One command that gets paydirt working from nothing.

.DESCRIPTION
  Run this first. It checks what is missing, installs what it can, creates your config, opens
  a sign-in window, and finishes by telling you the single command that runs everything.

  Nothing here is clever. It is written for somebody who has never opened a terminal before,
  and for an AI agent that was handed this repository with no other context.

.EXAMPLE
  pwsh ./setup.ps1
  pwsh ./setup.ps1 -Yes          # say yes to the installs without being asked
#>
[CmdletBinding()]
param(
  [switch]$Yes,
  [switch]$SkipLogin
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path

function Ask([string]$question) {
  if ($Yes) { return $true }
  $a = Read-Host "$question [y/N]"
  return ($a -match '^(y|yes|s|sim)$')
}

Write-Host ""
Write-Host "paydirt setup"
Write-Host "-------------"
Write-Host ""

# --- 1. PowerShell version -----------------------------------------------------------------
if ($PSVersionTable.PSVersion.Major -lt 7) {
  Write-Host "This needs PowerShell 7 or newer. You are on $($PSVersionTable.PSVersion)."
  Write-Host "Install it from https://aka.ms/powershell, then run this again with 'pwsh', not 'powershell'."
  exit 1
}
Write-Host "PowerShell $($PSVersionTable.PSVersion): fine."

# --- 2. yt-dlp -------------------------------------------------------------------------------
if (Get-Command yt-dlp -ErrorAction SilentlyContinue) {
  Write-Host "yt-dlp: already installed."
} else {
  Write-Host ""
  Write-Host "yt-dlp is missing. It is the tool that lists new videos and fetches captions."
  Write-Host "It is free and open source: https://github.com/yt-dlp/yt-dlp"
  if (Ask "Install it now?") {
    $done = $false
    foreach ($try in @(
      @{ cmd = "winget"; args = @("install", "--id", "yt-dlp.yt-dlp", "-e", "--accept-package-agreements", "--accept-source-agreements") },
      @{ cmd = "brew";   args = @("install", "yt-dlp") },
      @{ cmd = "pipx";   args = @("install", "yt-dlp") },
      @{ cmd = "pip";    args = @("install", "--user", "yt-dlp") }
    )) {
      if (Get-Command $try.cmd -ErrorAction SilentlyContinue) {
        Write-Host "  trying $($try.cmd)..."
        & $try.cmd @($try.args)
        if (Get-Command yt-dlp -ErrorAction SilentlyContinue) { $done = $true; break }
      }
    }
    if (-not $done) {
      Write-Host "  Could not install it automatically. Install yt-dlp by hand, then run this again."
      Write-Host "  Windows: winget install yt-dlp.yt-dlp | macOS: brew install yt-dlp | Linux: pipx install yt-dlp"
      exit 1
    }
    Write-Host "  yt-dlp installed."
  } else {
    Write-Host "  Skipped. paydirt cannot run without it."
    exit 1
  }
}

# --- 3. config ----------------------------------------------------------------------------
$config = Join-Path $Root "config/paydirt.json"
if (Test-Path $config) {
  Write-Host "config/paydirt.json: already there."
} else {
  Copy-Item (Join-Path $Root "config/paydirt.example.json") $config
  Write-Host "config/paydirt.json: created from the example."
}

# Offer to fill in the first channel, so nobody has to open a JSON file to get started.
$cfg = Get-Content $config -Raw | ConvertFrom-Json
if (@($cfg.sources | Where-Object { $_.url -notlike "*SomeChannel*" }).Count -eq 0) {
  Write-Host ""
  Write-Host "Which channel do you want to follow? Paste a YouTube channel address,"
  Write-Host "for example https://www.youtube.com/@SomeName  (press Enter to skip and edit the file later)"
  $url = Read-Host "Channel"
  if ($url -match 'youtube\.com') {
    if ($url -notmatch '/videos/?$') { $url = ($url.TrimEnd('/')) + "/videos" }
    $id = ($url -replace '.*@', '') -replace '/videos/?$', ''
    $cfg.sources = @([pscustomobject]@{ id = $id; url = $url; topic = ""; enabled = $true })
    $cfg | ConvertTo-Json -Depth 10 | Set-Content -Path $config -Encoding utf8
    Write-Host "  Added $id."
  } else {
    Write-Host "  Skipped. Open config/paydirt.json later and put your channels in sources."
  }
}

# --- 4. notes folder -------------------------------------------------------------------------
$cfg = Get-Content $config -Raw | ConvertFrom-Json
$notesOk = @($cfg.memory.readFrom | Where-Object {
  $d = $_; if (-not [System.IO.Path]::IsPathRooted($d)) { $d = Join-Path $Root $d }; Test-Path $d
}).Count
if ($notesOk -eq 0) {
  $fallback = Join-Path $Root "notes"
  New-Item -ItemType Directory -Force -Path $fallback | Out-Null
  $cfg.memory.readFrom = @("notes")
  $cfg | ConvertTo-Json -Depth 10 | Set-Content -Path $config -Encoding utf8
  Write-Host "Notes folder: none configured, so I made ./notes for now."
  Write-Host "  Point memory.readFrom at your real notes later and the duplicate check gets sharper."
} else {
  Write-Host "Notes folder: found."
}

# --- 5. executor -----------------------------------------------------------------------------
$cfg = Get-Content $config -Raw | ConvertFrom-Json
$primary = $cfg.executor.primary.command
if (Get-Command $primary -ErrorAction SilentlyContinue) {
  Write-Host "Executor '$primary': found."
} else {
  Write-Host ""
  Write-Host "The executor is the cheap assistant that reads the long captions for you."
  Write-Host "'$primary' is not installed. Looking for one you already have..."
  $found = $null
  foreach ($c in @("agy", "opencode", "claude", "codex", "gemini", "hermes", "llm", "ollama")) {
    if (Get-Command $c -ErrorAction SilentlyContinue) { $found = $c; break }
  }
  if ($found) {
    Write-Host "  Found '$found'."
    if (Ask "Use '$found' as the executor?") {
      $cfg.executor.primary.command = $found
      $cfg.executor.primary.args = @("-p", "{{TASK}}")
      $cfg | ConvertTo-Json -Depth 10 | Set-Content -Path $config -Encoding utf8
      Write-Host "  Set. Check its flags in config/paydirt.json if the first run complains."
    }
  } else {
    Write-Host "  None found. Install any command line AI tool with a free tier, then put its"
    Write-Host "  command in executor.primary of config/paydirt.json. Examples in the README."
  }
}

# --- 6. sign in ------------------------------------------------------------------------------
$profileDir = (Get-Content $config -Raw | ConvertFrom-Json).browserProfileDir
if (-not [System.IO.Path]::IsPathRooted($profileDir)) { $profileDir = Join-Path $Root $profileDir }
if (Test-Path (Join-Path $profileDir "Default")) {
  Write-Host "Browser profile: already signed in."
} elseif ($SkipLogin) {
  Write-Host "Browser profile: skipped, as asked."
} else {
  Write-Host ""
  Write-Host "Last step. YouTube refuses captions to anyone not signed in, so paydirt needs its"
  Write-Host "own browser profile with your account in it. It does not touch your normal profile,"
  Write-Host "your tabs or your extensions, and you type the password yourself."
  if (Ask "Open the sign-in window now?") {
    & (Join-Path $Root "scripts/login.ps1") -Config $config
  } else {
    Write-Host "  Skipped. Run this later:  pwsh ./scripts/login.ps1"
  }
}

# --- 7. verdict --------------------------------------------------------------------------------
Write-Host ""
Write-Host "Checking everything..."
Write-Host ""
& (Join-Path $Root "paydirt.ps1") -Doctor -Config $config
if ($LASTEXITCODE -eq 0) {
  Write-Host ""
  Write-Host "Done. From now on, the only command you need is:"
  Write-Host ""
  Write-Host "    pwsh ./paydirt.ps1 -Run"
  Write-Host ""
}
