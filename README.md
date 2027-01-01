# paydirt

Turn the creators you already follow into memory your coding agent can read, without paying
your expensive model to sit through captions.

You follow people who find good tools. You save their videos, you mean to come back, you
don't. Months later you solve a problem with something worse than what they showed you.
paydirt closes that gap on a schedule.

## How it splits the work

Captions run about 20,000 characters per video. That is roughly 5,000 tokens. Sending them to
a frontier model to find three tool names is the waste this exists to remove.

| stage | who does it | cost |
|---|---|---|
| find new videos | `yt-dlp --flat-playlist` | nothing, no key, no login |
| pull captions | `yt-dlp` with a signed-in profile | nothing, no video downloaded |
| read 20,000 characters and filter | a cheap or free LLM CLI you configure | that CLI's free tier |
| out of quota | the fallback CLI you configure | nothing |
| verify and write the note | your own agent | a few hundred tokens |

Your agent never opens a transcript. It opens a JSON file with the findings, each one
carrying a verbatim quote as evidence, a date, and a flag saying whether your notes already
cover it.

## Start here

Two commands. The first one sets everything up, asks before it installs anything, and opens a
sign-in window. The second one is the only command you need after that.

```bash
git clone https://github.com/Abner-Machado/paydirt
cd paydirt
pwsh ./setup.ps1
pwsh ./paydirt.ps1 -Run
```

If you have never used a terminal, that is still all of it. `setup.ps1` checks your
PowerShell version, offers to install yt-dlp through winget, brew, pipx or pip, writes your
config, asks which channel you follow, finds an AI command line tool you already have, and
opens the browser window for you to sign in. It ends by telling you whether you are ready.

Something not working? `pwsh ./paydirt.ps1 -Doctor` lists what is missing next to the exact
command that fixes each one. It is written to be read by a person who has never seen this
repository, and by an AI agent that was handed it with no other context.

Copy `skills/paydirt/` into wherever your agent loads skills from, and you can then run the
whole thing by typing `/paydirt`.

### What it needs

PowerShell 7, yt-dlp, a browser you already have, and any command line AI tool with a free
tier. Works on Windows, macOS and Linux. No API key, no paid tier, nothing to sign up for.

### The individual stages, for when one of them fails

```bash
pwsh ./paydirt.ps1 -Index        # list what your notes already cover
pwsh ./paydirt.ps1 -Discover     # find new videos, skip shorts, cap the round
pwsh ./paydirt.ps1 -Transcribe   # captions to plain text, no video touches disk
pwsh ./paydirt.ps1 -Refine       # the cheap CLI reads everything, returns filtered JSON
pwsh ./paydirt.ps1 -Sweep        # delete transcripts older than N days
```

Every stage keeps its state in `<workDir>/state/` and skips what it already did. A failed run
is resumed by running it again. Nothing is processed twice, ever, because `seen.json` holds
the id and the date.

## Any executor

The executor is a CLI in your config, not a vendor. Two keys, `command` and `args`, with
`{{TASK}}` for the prompt and `{{DIR}}` for the work directory. Anything that can read a file
and write a file qualifies. Configure a fallback and the pipeline survives a quota wall
without stopping.

```json
"primary": {
  "command": "agy",
  "args": ["-p", "{{TASK}}", "--mode", "auto", "--add-dir", "{{DIR}}"],
  "quotaPattern": "quota|rate limit|RESOURCE_EXHAUSTED"
},
"fallback": { "command": "opencode", "args": ["run", "{{TASK}}"] }
```

## Read this before you try a shortcut

[`docs/WHAT-DOES-NOT-WORK.md`](docs/WHAT-DOES-NOT-WORK.md) lists eleven routes that look
obvious and are dead, with the exact error each one returns. Cookie-free yt-dlp, reading your
everyday Chrome's cookie jar, the anonymous transcript API, page-side clipboard, page-side
fetch to localhost, and asking a CLI agent to watch the video. All measured, none of them
guesses. That file will save you an afternoon.

## Design decisions worth arguing with

No video is ever downloaded, in any stage. Only captions, which are text. The intermediate `.vtt` is
deleted by the same command that created it, and transcripts expire after three days. Disk
stays flat.

Shorts below 120 seconds are skipped. A 40-second clip almost never names a tool and
explains the pain it solves, and it costs the same quota as a 20-minute one.

The cap is per round, not per channel. Free executor quotas cannot be queried while
running, so predicting what is left is guesswork. A fixed cap per round is honest. Raise it
when quota spares at the end of the week.

Every discard leaves a trace. The executor must name what it dropped. Without that, a
filter tuned too tight loses gold in silence and nobody finds out.

A finding with no verbatim quote does not ship. Twenty-five words from the video, copied.
It is the difference between a report and a hallucination.

An empty run is a correct run. The briefing tells the executor to answer
`NOTHING-WORTH-KEEPING` and write nothing. Inventing a finding to look productive is the worst
outcome available.

## What it does not do yet

- Only YouTube. The source list is structured for more, and a second adapter is the obvious
  next commit. Reposts from X, bookmarks, and newsletters all fit the same shape.
- No semantic duplicate check. `-Index` matches file names, so a tool your notes call by
  another name still comes back as new. Your agent closes that gap at review time.
- The session expires eventually, and a human signs in again. Months, not days.
- No scheduler. Wire it to your own cron, task scheduler, or your agent's session hook.

## Licence

MIT. See [LICENSE](LICENSE).



