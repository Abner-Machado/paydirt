#Requires -Version 7.0
<#
.SYNOPSIS
  paydirt - turn the creators you already follow into memory your coding agent can read.

.DESCRIPTION
  Five stages, each one resumable, each one writing its state to disk:

    index       list what your notes already cover, so nothing gets researched twice
    discover    find new videos on the channels you follow (no login, no API key, no quota)
    transcribe  pull the captions (never the video) into plain text
    refine      hand the long transcript to a cheap or free LLM CLI, get back filtered JSON
    sweep       delete transcripts older than N days

  The split is the whole point. Captions run 20,000 characters per video. Your expensive
  agent must never read them; a cheap executor reads them and returns twenty lines. Then
  your agent reads the twenty lines, verifies them, and writes a note.

.EXAMPLE
  pwsh ./paydirt.ps1 -Status
  pwsh ./paydirt.ps1 -Discover -Max 5
  pwsh ./paydirt.ps1 -Transcribe
  pwsh ./paydirt.ps1 -Refine
  pwsh ./paydirt.ps1 -Sweep

.NOTES
  Requires PowerShell 7+ and yt-dlp. Runs on Windows, macOS and Linux.
  MIT. See docs/WHAT-DOES-NOT-WORK.md before you try a shortcut: it is already measured.
#>
[CmdletBinding()]
param(
  [switch]$Doctor,
  [switch]$Run,
  [switch]$Status,
  [switch]$Index,
  [switch]$Discover,
  [switch]$Transcribe,
  [switch]$Refine,
  [switch]$Sweep,
  [string]$Config = "",
  [int]$Max = 5,
  [int]$RoundCap = 6,
  [int]$MinSeconds = 120,
  [int]$RetainDays = 3,
  [int]$TimeoutSeconds = 600
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not $Config) { $Config = Join-Path $Root "config/paydirt.json" }
# First run creates the config instead of scolding you about it. Editing it comes later.
if (-not (Test-Path $Config)) {
  Copy-Item (Join-Path $Root "config/paydirt.example.json") $Config
  Write-Host "Created config/paydirt.json from the example. Put your own channels in it when you can."
}
$cfg = Get-Content $Config -Raw | ConvertFrom-Json

function Resolve-Dir([string]$p) {
  if ([System.IO.Path]::IsPathRooted($p)) { return $p }
  return (Join-Path $Root $p)
}

$Work       = Resolve-Dir $cfg.workDir
$Transcripts= Join-Path $Work "transcripts"
$Findings   = Join-Path $Work "findings"
$State      = Join-Path $Work "state"
$SeenFile   = Join-Path $State "seen.json"
$QueueFile  = Join-Path $State "queue.json"
$KnownFile  = Join-Path $State "known.txt"
$StuckFile  = Join-Path $Work "NEEDS-A-DECISION.md"
$Profile    = Resolve-Dir $cfg.browserProfileDir
$Brief      = Resolve-Dir $cfg.briefing
$Family     = if ($cfg.browserFamily) { $cfg.browserFamily } else { "chrome" }

# A browser holds Default/Network/Cookies open while it runs, and yt-dlp then fails with
# "Could not copy Chrome cookie database" - the same message as the app-bound encryption wall,
# which makes it easy to misdiagnose. Nothing here touches your everyday windows: only
# processes whose command line names THIS profile directory are closed.
function Stop-ProfileHolders {
  param([string]$Dir)
  $closed = 0
  if ($IsWindows -or $env:OS -eq "Windows_NT") {
    $procs = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
             Where-Object { $_.CommandLine -and $_.CommandLine -like "*$Dir*" -and $_.ProcessId -ne $PID }
    foreach ($p in $procs) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue; $closed++ }
  } else {
    $out = & pgrep -f ([regex]::Escape($Dir)) 2>$null
    foreach ($procId in @($out)) { if ($procId) { & kill -9 $procId 2>$null; $closed++ } }
  }
  if ($closed -gt 0) { Start-Sleep -Seconds 3 }
  return $closed
}

foreach ($d in @($Work, $Transcripts, $Findings, $State)) {
  if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
}

# State lives as a Hashtable on purpose. ConvertFrom-Json without -AsHashtable returns an
# object whose intrinsic members (Keys, Count, SyncRoot) count as data and corrupt the tally.
function Read-State {
  $s = @{ videos = @{}; rounds = @{} }
  if (Test-Path $SeenFile) {
    $raw = Get-Content $SeenFile -Raw
    if (-not [string]::IsNullOrWhiteSpace($raw)) {
      $j = $raw | ConvertFrom-Json -AsHashtable
      if ($j.videos) { $s.videos = $j.videos }
      if ($j.rounds) { $s.rounds = $j.rounds }
    }
  }
  return $s
}
function Write-State($s) { Set-Content -Path $SeenFile -Value ($s | ConvertTo-Json -Depth 8) -Encoding utf8 }

# ------------------------------------------------------------------ STATUS
if ($Status) {
  $s = Read-State
  $queued = 0
  if (Test-Path $QueueFile) { $queued = @((Get-Content $QueueFile -Raw | ConvertFrom-Json)).Count }
  "processed videos : $($s.videos.Count)"
  "queued           : $queued"
  "transcripts      : $(@(Get-ChildItem $Transcripts -Filter *.txt -ErrorAction SilentlyContinue).Count)"
  "findings         : $(@(Get-ChildItem $Findings -Filter *.json -ErrorAction SilentlyContinue).Count)"
  if ($s.rounds.Count -gt 0) { "last rounds:"; foreach ($k in $s.rounds.Keys) { "  $k : $($s.rounds[$k])" } }
  if (-not (Test-Path (Join-Path $Profile "Default"))) { "browser profile has no session yet. Run scripts/login.ps1 once." }
  if (Test-Path $StuckFile) { "NEEDS-A-DECISION.md exists: the executor stopped and wants a human call." }
  return
}

# ------------------------------------------------------------------- INDEX
if ($Index) {
  $lines = New-Object System.Collections.Generic.List[string]
  foreach ($dir in @($cfg.memory.readFrom)) {
    $d = Resolve-Dir $dir
    if (-not (Test-Path $d)) { continue }
    Get-ChildItem $d -Filter *.md -Recurse:$([bool]$cfg.memory.recursive) -ErrorAction SilentlyContinue |
      ForEach-Object { $lines.Add($_.BaseName) }
  }
  Set-Content -Path $KnownFile -Value ($lines -join "`n") -Encoding utf8
  "known: $($lines.Count) entries -> $KnownFile"
  return
}

# ---------------------------------------------------------------- DISCOVER
if ($Discover) {
  $s = Read-State
  $fresh = @()
  foreach ($src in $cfg.sources) {
    if ($src.enabled -eq $false) { continue }
    Write-Host "[discover] $($src.id)"
    $rows = & yt-dlp --flat-playlist --playlist-end $Max --print "%(id)s|%(duration)s|%(title)s" $src.url 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $rows) { Write-Host "  yt-dlp returned nothing for $($src.id)"; continue }
    foreach ($row in $rows) {
      if ([string]::IsNullOrWhiteSpace($row)) { continue }
      $p = $row -split '\|', 3
      $id = $p[0].Trim()
      if ($s.videos.ContainsKey($id)) { continue }
      # Shorts rarely name a tool and explain the pain it solves. They burn executor quota.
      $dur = 0; [int]::TryParse($p[1], [ref]$dur) | Out-Null
      if ($dur -gt 0 -and $dur -lt $MinSeconds) { $s.videos[$id] = "$(Get-Date -Format 'yyyy-MM-dd')/short-${dur}s"; continue }
      $fresh += [pscustomobject]@{
        id = $id; source = $src.id; topic = $src.topic; seconds = $dur
        title = if ($p.Count -gt 2) { $p[2] } else { "" }
        url = "https://www.youtube.com/watch?v=$id"
      }
    }
    $s.rounds[$src.id] = (Get-Date -Format "yyyy-MM-dd HH:mm")
  }
  # Cap per round, not per source. Free executor quotas cannot be queried while running,
  # so predicting what is left is guesswork. A fixed cap is honest; raise it if quota spares.
  $fresh = @($fresh | Select-Object -First $RoundCap)
  Set-Content -Path $QueueFile -Value (ConvertTo-Json @($fresh) -Depth 5) -Encoding utf8
  Write-State $s
  "queued: $($fresh.Count)"
  $fresh | ForEach-Object { "  " + $_.source + "  " + $_.id + "  " + $_.title }
  return
}

# -------------------------------------------------------------- TRANSCRIBE
if ($Transcribe) {
  if (-not (Test-Path $QueueFile)) { "no queue. run -Discover first."; return }
  $queue = @(Get-Content $QueueFile -Raw | ConvertFrom-Json)
  if ($queue.Count -eq 0) { "queue is empty"; return }
  if (-not (Test-Path (Join-Path $Profile "Default"))) {
    "browser profile has no session. Run scripts/login.ps1 once, then this runs unattended forever."
    return
  }
  $freed = Stop-ProfileHolders -Dir $Profile
  if ($freed -gt 0) { Write-Host "closed $freed process(es) holding the profile, so the cookie jar can be read" }
  $tmp = Join-Path $State "vtt"
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null

  foreach ($v in $queue) {
    $out = Join-Path $Transcripts "$($v.id).txt"
    if (Test-Path $out) { Write-Host "[skip] $($v.id)"; continue }
    Write-Host "[transcribe] $($v.id)"

    # --ignore-no-formats-error is not optional. With --skip-download yt-dlp still evaluates
    # video formats and aborts with "Requested format is not available" before writing any
    # subtitle file. Measured 2027-01-01 against a signed-in profile.
    & yt-dlp --cookies-from-browser "${Family}:$Profile" `
             --skip-download --ignore-no-formats-error --write-auto-subs --write-subs `
             --sub-langs $cfg.subtitleLangs --sub-format vtt `
             --print-to-file "%(id)s|%(title)s|%(channel)s|%(upload_date)s|%(duration)s" "$tmp/$($v.id).meta" `
             -o "$tmp/%(id)s.%(ext)s" $v.url 2>&1 | Out-Null

    # Explicit preference. A "-orig" track is the language actually spoken in the video; the
    # others are YouTube machine translations, which mangle tool names. Alphabetical order
    # would pick en-orig over pt-orig, so do not sort by name.
    $vtt = $null
    foreach ($pref in @($cfg.subtitlePreference)) {
      $vtt = Get-ChildItem $tmp -Filter "$($v.id).$pref.vtt" -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($vtt) { break }
    }
    if (-not $vtt) { $vtt = Get-ChildItem $tmp -Filter "$($v.id)*.vtt" -ErrorAction SilentlyContinue | Select-Object -First 1 }
    if (-not $vtt) { Write-Host "  no captions available"; continue }

    $kept = New-Object System.Collections.Generic.List[string]
    $last = ""
    foreach ($line in (Get-Content $vtt.FullName)) {
      $t = $line.Trim()
      if ($t -eq "" -or $t -match '^(WEBVTT|Kind:|Language:|NOTE)') { continue }
      if ($t -match '^\d{2}:\d{2}:\d{2}\.\d{3} -->') { continue }
      if ($t -match '^\d+$') { continue }
      $t = [regex]::Replace($t, '<[^>]+>', '')
      if ($t -eq $last) { continue }
      $last = $t
      $kept.Add($t)
    }

    $head = "video_id: $($v.id)`ntitle: $($v.title)`nsource: $($v.source)`nurl: $($v.url)`n"
    $metaFile = "$tmp/$($v.id).meta"
    if (Test-Path $metaFile) {
      $m = (Get-Content $metaFile -Raw).Trim() -split '\|'
      $pub = if ($m.Count -gt 3 -and $m[3].Length -eq 8) { "$($m[3].Substring(0,4))-$($m[3].Substring(4,2))-$($m[3].Substring(6,2))" } else { "not-stated" }
      $head = "video_id: $($m[0])`ntitle: $($m[1])`nchannel: $($m[2])`npublished: $pub`nseconds: $($m[4])`nsource: $($v.source)`nurl: $($v.url)`n"
    }
    Set-Content -Path $out -Value ($head + "---`n" + ($kept -join " ")) -Encoding utf8
    Write-Host "  ok -> $out"
  }
  # The .vtt is scratch. It dies in the same command that made it, so disks stay small.
  Remove-Item "$tmp/*" -Force -ErrorAction SilentlyContinue
  return
}

# ------------------------------------------------------------------ REFINE
if ($Refine) {
  if (-not (Test-Path $Brief)) { throw "briefing not found at $Brief" }
  $s = Read-State
  $files = Get-ChildItem $Transcripts -Filter *.txt -ErrorAction SilentlyContinue
  if (-not $files) { "nothing to refine"; return }
  $primaryDead = $false

  foreach ($f in $files) {
    $id = $f.BaseName
    $dest = Join-Path $Findings "$id.json"
    if (Test-Path $dest) { Write-Host "[skip] $id already refined"; continue }
    Write-Host "[refine] $id ($([math]::Round($f.Length/1KB))KB)"

    $task = @"
Read the briefing at "$Brief" and follow it exactly.
Also read "$KnownFile": it lists what these notes already cover. A candidate already on that
list gets "already_known": true and needs no fresh research.
Then read the transcript at "$($f.FullName)".
Write the result, and only the result, to "$dest", in the JSON shape the briefing defines.
Do not summarise anything in your reply: answer only OK or NOTHING-WORTH-KEEPING.
If you get stuck, write the reason in "$StuckFile" and stop.
"@

    $cmd = $cfg.executor.primary.command
    $args = @($cfg.executor.primary.args | ForEach-Object { $_.Replace("{{TASK}}", $task).Replace("{{DIR}}", $Work) })
    Push-Location $Work
    try { $reply = & $cmd @args 2>&1 } catch { $reply = $_.Exception.Message } finally { Pop-Location }
    $text = ($reply | Out-String).Trim()

    if ($text -match ($cfg.executor.primary.quotaPattern)) {
      Write-Host "  primary executor is out of quota. No retry on it. Falling back."
      Add-Content -Path $StuckFile -Value "## $(Get-Date -Format s) primary executor quota`n$text" -Encoding utf8
      $primaryDead = $true
    }

    if ($primaryDead -and -not (Test-Path $dest) -and $cfg.executor.fallback) {
      $fcmd = $cfg.executor.fallback.command
      $fargs = @($cfg.executor.fallback.args | ForEach-Object { $_.Replace("{{TASK}}", $task).Replace("{{DIR}}", $Work) })
      Push-Location $Work
      try { $reply = & $fcmd @fargs 2>&1 } catch { $reply = $_.Exception.Message } finally { Pop-Location }
      $text = ($reply | Out-String).Trim()
    }

    if (Test-Path $dest) {
      $s.videos[$id] = (Get-Date -Format "yyyy-MM-dd")
      Write-Host "  ok -> $dest"
    } else {
      $s.videos[$id] = "$(Get-Date -Format 'yyyy-MM-dd')/empty"
      Write-Host "  nothing kept ($text)"
    }
  }
  Write-State $s
  return
}

# ------------------------------------------------------------------- SWEEP
if ($Sweep) {
  $cut = (Get-Date).AddDays(-$RetainDays)
  $old = Get-ChildItem $Transcripts -Filter *.txt -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $cut }
  if (-not $old) { "nothing to sweep (retention $RetainDays days)"; return }
  $kb = [math]::Round((($old | Measure-Object Length -Sum).Sum)/1KB)
  $old | Remove-Item -Force
  "swept $($old.Count) transcripts, $kb KB freed"
  return
}

# ------------------------------------------------------------------ DOCTOR
# Written for two readers who both lack context: a person who has never seen this repo, and
# an AI agent asked to "make it work". Every line says what is wrong AND the exact command
# that fixes it, so neither has to guess.
if ($Doctor) {
  $blocked = $false
  function Say($ok, $what, $fix) {
    if ($ok) { "  OK    $what" }
    else { $script:blocked = $true; "  FIX   $what"; "        -> $fix" }
  }
  "paydirt doctor"
  ""
  Say ($PSVersionTable.PSVersion.Major -ge 7) `
      "PowerShell 7 or newer (found $($PSVersionTable.PSVersion))" `
      "install PowerShell 7: https://aka.ms/powershell and run this with pwsh, not powershell"

  $ytdlp = Get-Command yt-dlp -ErrorAction SilentlyContinue
  Say ([bool]$ytdlp) "yt-dlp on PATH" `
      "winget install yt-dlp.yt-dlp   (macOS: brew install yt-dlp, Linux: pipx install yt-dlp)"

  $hasProfile = Test-Path (Join-Path $Profile "Default")
  Say $hasProfile "browser profile signed in ($Profile)" `
      "pwsh ./scripts/login.ps1   then sign in once and close the window"

  Say ([bool]$cfg.browserFamily) "browser family recorded in config (for --cookies-from-browser)" `
      "pwsh ./scripts/login.ps1   it detects the browser and writes this for you"

  $exec = Get-Command $cfg.executor.primary.command -ErrorAction SilentlyContinue
  Say ([bool]$exec) "executor '$($cfg.executor.primary.command)' on PATH" `
      "install it, or edit config/paydirt.json and point executor.primary.command at any CLI you already have"

  if ($cfg.executor.fallback) {
    $fb = Get-Command $cfg.executor.fallback.command -ErrorAction SilentlyContinue
    if ($fb) { "  OK    fallback '$($cfg.executor.fallback.command)' on PATH" }
    else { "  NOTE  fallback '$($cfg.executor.fallback.command)' not found. Not fatal: you lose the safety net when the primary runs out of quota." }
  }

  $realSources = @($cfg.sources | Where-Object { $_.url -notlike "*SomeChannel*" })
  Say ($realSources.Count -gt 0) "at least one real channel in config ($($realSources.Count) found)" `
      "edit config/paydirt.json and replace the example channel with one you actually follow"

  $notes = @($cfg.memory.readFrom | Where-Object { Test-Path (Resolve-Dir $_) })
  Say ($notes.Count -gt 0) "notes folder exists, for the already-known check" `
      "edit memory.readFrom in config/paydirt.json to a folder of markdown notes you keep"
  ""
  if ($blocked) { "Not ready yet. Fix the FIX lines above, then run -Doctor again."; exit 1 }
  "Ready. Run:  pwsh ./paydirt.ps1 -Run"
  exit 0
}

# --------------------------------------------------------------------- RUN
# One command for the whole thing. Stops with a reason a human can act on, never silently.
if ($Run) {
  & $PSCommandPath -Doctor -Config $Config | Out-Null
  if ($LASTEXITCODE -ne 0) {
    "Something is missing. Details:"
    & $PSCommandPath -Doctor -Config $Config
    return
  }
  foreach ($stage in @("Index", "Discover", "Transcribe", "Refine", "Sweep")) {
    "== $stage =="
    & $PSCommandPath -Config $Config "-$stage" -Max $Max -RoundCap $RoundCap -MinSeconds $MinSeconds -RetainDays $RetainDays
  }
  ""
  "Findings are in $Findings. Your agent reads those, verifies them, and writes the notes."
  if (Test-Path $StuckFile) { "The executor left a note in $StuckFile. Read it." }
  return
}
"nothing to do. try -Run for everything, or -Doctor to see what is missing."




