---
name: paydirt
description: Harvest new videos from the creators you follow into your own notes, without paying your main model to read captions. Use when the user says "/paydirt", "run the harvest", "what's new from my channels", "update my notes", or when an unattended run failed and they want to redo it by hand. Resumable - running it twice reprocesses nothing.
---

# paydirt

Turn the creators you already follow into memory this agent can read.

Captions run about 20,000 characters per video, which is roughly 5,000 tokens. Reading them
with an expensive model to find three tool names is the waste this skill exists to remove. A
cheap or free executor reads the whole transcript and returns filtered JSON; you read the
JSON, verify it, and write the note.

## Never read the transcripts

`<workDir>/transcripts/*.txt` is not for you. If you open one, you have undone the entire
point. You read `<workDir>/findings/*.json`, which is small on purpose.

## Run it

    pwsh ./paydirt.ps1 -Doctor

It exits 0 when everything is in place, and 1 listing what is missing next to the exact
command that fixes it. Do not carry on past exit 1: that is how a missing sign-in gets
discovered halfway through a run instead of before it.

Nothing set up yet? `pwsh ./setup.ps1` installs what is missing, writes the config, and opens
the sign-in window.

Clean exit? One line does everything:

    pwsh ./paydirt.ps1 -Run

That runs index, discover, transcribe, refine and sweep in order, and stops with a reason.
The individual stages below are for resuming one piece after something failed.

## Status, when you need the detail

    pwsh ./paydirt.ps1 -Status

Read the output first and branch on it.

| status says | meaning | do |
|---|---|---|
| browser profile has no session | nobody signed in yet | run `scripts/login.ps1` once, say so in one line, continue with whatever does not depend on it |
| `queued: 0` and no transcripts | nothing new since last run | say so in one line and stop. Do not force a second discover the same day |
| `findings` above zero | the executor already worked and nobody reviewed it | jump straight to Review |
| `NEEDS-A-DECISION.md` exists | the executor stopped on purpose | read it, put the decision to the user in one line, then continue |

Then, in order:

    pwsh ./paydirt.ps1 -Index
    pwsh ./paydirt.ps1 -Discover -Max 5
    pwsh ./paydirt.ps1 -Transcribe
    pwsh ./paydirt.ps1 -Refine
    # Review, below
    pwsh ./paydirt.ps1 -Sweep

Every stage writes its state to disk and skips what it already did, so a failed run is
resumed by running it again. Nothing is reprocessed.

If the executor reports no quota left, the script falls back to the configured secondary on
its own. Do not retry the primary, do not loop, and quote the exact error to the user.

## Review, which is your job and must not become a rubber stamp

For each finding in `<workDir>/findings/*.json`, in this order:

1. No `verbatim_quote` means it is dropped. No evidence, no entry.
2. `already_known: true` becomes one line in the run log, with no fresh research.
3. Verify for real, never from memory. Check the repository exists, the licence, the date
   of the last push, and whether the project is alive.
4. Match by meaning, not by string. A name index catches exact repeats; a semantic search
   over the user's notes catches the rest.
5. Filter by the hardware and the budget the user actually has. A tool that needs a GPU, heavy
   containers, or a paid tier dies here regardless of how good the video was.
6. Walk the technology ladder. Mature open source, then self-hostable, then open
   standard, then build it yourself, and paid only last with the price stated up front.
7. Connect it to what the user already wanted. A finding that matches something they
   saved months ago and never installed outranks a finding that is merely new.

Write the surviving findings into the user's notes, one note per tool, one index line each.
Never paste the raw JSON into a note. Delete the JSON once promoted, or it comes back next
run as repeated work.

## Report

At most eight lines, plain text. In this order: how many videos came in and from where, what
is worth keeping with name and licence, what was discarded and why, what is waiting on a
human decision. No praise, no summary of the summary.

An empty run is a legitimate result. Say it in one line. Inventing a finding to look
productive is the worst outcome available to you.

## Never

Read a transcript. Download a video. Retry an executor that reported no quota. Write a secret
into a note. Agree with a finding out of politeness: if the tool is worse than what the user
already runs, say so, with the cost in hours and money.


