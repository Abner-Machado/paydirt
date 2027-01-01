# What does not work, and why

Every line here was measured on a real machine on 2027-01-01, against a real channel. None of
it is guesswork. Read this before you try a shortcut, because the shortcuts are already dead.

Machine under test: Windows 11, Chrome 159, yt-dlp 2026.10.26, Node 24, residential IP.

## 1. yt-dlp with no cookies

    ERROR: [youtube] <id>: Sign in to confirm you're not a bot.

Tried with `player_client` set to `default`, `android`, `ios`, `mweb`, `tv`, `web_safari`,
and with `--js-runtimes deno`. All six fail. The check is tied to the session, not the client,
so swapping clients buys nothing.

## 2. Reading cookies out of your everyday Chrome

    ERROR: Could not copy Chrome cookie database.

Two separate walls stacked on top of each other. The file is locked while Chrome runs, and
Chrome 127 and later seals cookies with app-bound encryption, which yt-dlp cannot undo even
on a copy. Closing the browser solves the first wall and not the second.

## 3. youtube-transcript-api with no session

    RequestBlocked: YouTube is blocking requests from your IP.

It reaches the caption endpoint by a different route and hits the same wall.

## 4. `document.cookie` from inside a logged YouTube page

Returns only `APISID, SAPISID, __Secure-1PAPISID, __Secure-3PAPISID, PREF, SID, SIDCC`.
Missing `HSID`, `SSID` and `__Secure-1PSID`, which are httpOnly and therefore invisible to
page scripts. An incomplete cookie jar does not authenticate.

## 5. `navigator.clipboard.writeText` from the page

Freezes the renderer behind a permission prompt. The tab stops answering the debugging
protocol until somebody clicks. Do not route data out this way.

## 6. `fetch` from the page to `http://127.0.0.1`

Same freeze. Chrome 159 gates requests from a public page to a private address behind Private
Network Access, and that gate is a prompt. A tiny local receiver does work, but only after a
human allows the prompt once, which defeats an unattended pipeline.

## 7. Returning captions through the agent's browser tooling

Browser automation tools commonly truncate a script's return value. The one measured here cut
off at 1,000 characters, against a 20,643-character transcript. Even if it did not truncate,
routing 20,000 characters through an expensive model is the exact cost this project exists to
avoid.

## 8. Asking a CLI agent to watch the video

Google's own Antigravity CLI answered `SEM-ACESSO` and explained that its tools reach web
search only. CLI agents generally expose search, not video ingestion. The Gemini API does
ingest a YouTube URL through `file_data.file_uri`, but that needs an API key and the free tier
caps at 8 hours of video per day, which is a different architecture with a different bill.

## 9. `--skip-download` alone, once the cookies finally work

    ERROR: [youtube] <id>: Requested format is not available.
    WARNING: Only images are available for download.

This one bites after you have solved everything else, which makes it the cruellest of the lot. With a signed-in profile the bot check is gone and yt-dlp reports
`Downloading subtitles: pt-orig, pt, pt-PT, en-orig, en`, then aborts before writing a single
file, because it still evaluates video formats and this account is in YouTube's SABR-only
streaming experiment. `--ignore-no-formats-error` is required, not optional.

Two harmless warnings keep showing up alongside it and can be ignored: the `n challenge`
solver failing under Deno, and a PO token provider not answering on `127.0.0.1:4416`.
Subtitles do not need either one.

## 10. Reading the cookie jar while that browser is open

    ERROR: Could not copy Chrome cookie database.

Same message as number 2, different cause, and easy to misread as the app-bound encryption
wall coming back. It is only a file lock: Chromium holds `Default/Network/Cookies` while it
runs. Close the automation window after signing in. The pipeline never needs it open again.

## 11. Picking the caption track alphabetically

`Sort-Object Name | Select-Object -First 1` picks `en-orig` ahead of `pt-orig`, so a
Portuguese channel gets transcribed from YouTube's machine translation. Machine translation
mangles exactly what this project hunts for: proper nouns, repository names, model names.
State the preference order explicitly and never sort by file name.

## What is left, and why this project does it that way

A dedicated automation browser profile, signed in once by a human.

That profile is driven by a fresh Chromium, so it is not sealed with app-bound encryption,
and yt-dlp reads its cookie jar directly with `--cookies-from-browser chromium:<path>`. After
that single sign-in, everything runs unattended for as long as the session lives. No API key,
no paid tier, no video file ever written to disk, and no captions passing through the
expensive model.

If you find a twelfth thing that does not work, add it here with the exact error text. The list
is the most valuable file in the repository.


