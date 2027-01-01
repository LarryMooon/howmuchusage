# Howmuchusage

A tiny macOS menu bar app that shows how much **Claude** and **Codex** usage
you have left — updated automatically, no matter where you use them (Mac,
web, iPhone, iPad). **Antigravity** can join them: its limits come from its
command line tool while you use it.

<p align="center">
  <img src="docs/images/cat-house.gif" alt="Clicking the menu bar item opens the usage with a cat house below it. Sessions arrive as cats, subagents as kittens; cats are petted and chase a laser; dark mode closes the curtains; the popover is dragged out into a small window and dropped back into the menu bar" width="640">
</p>

A new install starts with **Line art**: a cat for each service, with the
percentages beside them. Settings has three more styles, and puppies, bunnies
and foxes. The solid part of a cat is the 5-hour limit, the line under it the week.

![Silhouette and Line art animals running](docs/images/runners.gif)

**Pixel pals** (Settings › Style) are small pixel characters whose bodies are
the gauges: the upper gauge is the 5-hour session, the lower one the week.
Pick a fox, long cat, whale or snail for each service in Settings. Apricot is Claude, sky blue is Codex. They breathe while idle,
walk while Codex or Claude Code works on this Mac, run when busy, and sleep
when a limit is used up. Turn on numbers to see the percentages beside them.

<p align="center">
  <img src="docs/images/pixel-pals-skins.png" alt="The four pals (fox, long cat, whale, snail) in Claude and Codex colors on a dark and a light menu bar" width="380">
</p>

Prefer the original look? **Bars** shows each service as `5h` and `1w` rows
with the percent left and a thin battery bar (`CL` = Claude, `CX` = Codex):

<p align="center">
  <img src="docs/images/menubar-closeup.png" alt="Bars style: Claude (CL) 5h 93% and 1w 0% left, Codex (CX) 5h 2% and 1w 85% left" width="450">
</p>

Numbers are always **remaining** quota. Green by default, yellow at 10% left,
red at 5% left, gray when the value is too old to trust.

> v2 is a from-scratch rebuild. v0.1.x only read local Codex log files, so it
> never saw usage from other devices. v2 asks each service for your
> **account-level** usage instead. The old 0.1.x downloads stay in `Downloads/`.

## Install

Paste into Terminal on your Mac (macOS 13+, Apple Silicon or Intel):

```sh
curl -fsSL https://raw.githubusercontent.com/LarryMooon/howmuchusage/refs/heads/main/Scripts/install.sh | bash
```

The installer verifies the SHA-256 checksum, Developer ID team, bundle identity,
version and notarization before quitting a running copy. It keeps macOS
quarantine protections intact.

Manual download:
[Howmuchusage-2.9.0-universal-macos.zip](https://github.com/LarryMooon/howmuchusage/raw/main/Downloads/Howmuchusage-2.9.0-universal-macos.zip)
([SHA-256](https://github.com/LarryMooon/howmuchusage/raw/main/Downloads/Howmuchusage-2.9.0-universal-macos.zip.sha256)).
Move the app to Applications and open it. If verification fails, keep the
existing copy and check the release source.

### Windows

There is a Windows version, ported by [kwy3804-svg](https://github.com/kwy3804-svg):
the cats sit on the taskbar, left of the clock. It needs Windows 11 and
[Python 3.11 or newer](https://www.python.org/downloads/), and is run from its source.

1. Download [the repository as a zip](https://github.com/LarryMooon/howmuchusage/archive/refs/heads/main.zip)
   and unpack it, or clone it.
2. Double-click `windows\시작.bat`. The first time it installs PySide6 with pip.
3. Click the cat and connect Claude. It reads the login of Claude Code on that PC.

It keeps itself up to date (Settings › Update automatically). More, in Korean:
[windows/README.md](windows/README.md).

## What it shows

- **Menu bar**: two rows per service, `5h` session and `1w` weekly, with the
  percent left and a thin battery bar. `CL` = Claude, `CX` = Codex. A plan
  without those windows shows the one it has instead (Codex Free: `30d`). A
  plan with a weekly limit only shows `MAX` for the five hours.
- **Popover**: one line for each limit with what is left and when it resets.
  Click the lines for the plan, the source and
  - Claude per-model weekly caps (for example *Weekly · Fable*),
  - Claude cloud session credits (`$235.28 of $250 left · expires in …`),
  - Codex credits when the account has them.
- **Cat house**, in the popover: every Claude Code and Codex session on this Mac
  is a cat, and its running subagents are kittens. Only local session files are
  read, never the conversation. Sessions on other devices do not show here
  (their usage does). Turn it off in Settings.
- **Floating window**: drag the title out of the popover for a window that stays
  on top. It can be see-through and folds down to one line; the menu bar keeps an
  icon. Drop it on the menu bar to put it back.
- **Silhouette** and **Line art** (Settings › Style): smooth animals that sit,
  walk and run with your activity. The solid part of the body is the 5-hour
  limit, the ground line the week; without a 5-hour limit the body is the week
  and a ∞ floats above. Pick a cat, puppy, bunny or fox for each service. Rest
  the pointer on one to pet it, or Option-click it. The gallop follows
  Eadweard Muybridge's 1887 photographs of a running cat.

- **Pixel pals** (Settings › Style): instead of bars, a small pixel
  character per service whose body is the gauge — upper gauge 5 hours,
  lower gauge the week. Pick a fox, long cat, whale or snail for Claude and
  for Codex. They breathe while idle, walk while Codex or Claude Code works
  on this Mac and run when busy (from the output-token counts in the local
  logs over the last minute, checked about every 20 seconds after logs are written), sleep when a limit is used up, and sometimes play
  together. Optional numbers beside them: Claude's on the left, Codex's on
  the right. A single known limit appears once. Resumed Codex threads and
  Claude Code subagents count toward motion. The animation is an estimate
  based on recent log tails and can lag while a response is streaming.

  ![Eight pixel pal scenes, including the butterfly, blanket and wake-up](docs/images/pixel-pals-scenes.gif)

- The popover has a short usage list, with Claude's per-model limits such as
  Fable (click a service for the source and details), and a separate settings screen behind ⚙: display
  (Claude / Codex / Antigravity), style, pals, numbers, reduce motion or compact
  size, Launch at Login, accounts and diagnostics. It follows the Mac's
  language (Korean or English).
- The last account value is kept across relaunches, so a server that is
  slowing requests down right after launch shows the saved value.
- **Automatic updates** (2.3.0 and later, Settings › Update automatically,
  on by default): shortly after launch and every six hours the app reads
  `Downloads/latest.json` — the same zip and SHA-256 the install command
  uses — and when a newer version is there it downloads it, checks the
  checksum and that it is Howmuchusage at that version, swaps the app and
  reopens it. It waits while the popover is open. With the switch off, the
  popover offers an "Update" button instead. Versions before 2.3.0 have no
  updater: run the install command once. Starting with 2.5.0, the updater
  requires the expected Developer ID team, notarization and matching build
  both after extraction and just before replacement. Earlier updaters cannot
  enforce this for the transition. Use the current installer for that step.

## How it stays current on every device

Usage limits are counted per account on the server. Howmuchusage asks the
server directly, so usage from the web or mobile apps shows up while your Mac
is on and the app is running.

| Service | Where the numbers come from | Status |
|---|---|---|
| Codex | `codex app-server` → `account/rateLimits/read` (plus live push updates) | Official Codex protocol |
| Codex (fallback) | `~/.codex/sessions` logs | Only changes when Codex runs on this Mac |
| Antigravity | The [statusline](https://antigravity.google/docs/cli/statusline) of the Antigravity CLI (`agy`) | Official input; only changes while `agy` runs on this Mac |
| Claude | `api.anthropic.com/api/oauth/usage` using Claude Code's login | **Unofficial** endpoint used by Claude Code itself; may change |
| Claude (optional) | Claude Code statusline `rate_limits` | Officially documented; only while Claude Code runs on this Mac |

Refresh schedule adapts automatically:

- Codex: every 30 s while usage moves, 60 s normally, 120 s when idle.
- Claude: every 3 min while usage moves, 4 min normally, 5 min when idle, and
  right after a window resets. Asking more often gets requests refused.
- Immediate re-check after wake from sleep, network recovery, opening the
  popover, local Codex/Claude Code activity, and Codex push notifications.
- Errors back off (30 s → 15 min). A server "slow down" (HTTP 429) is always
  respected, and Claude waits at least 5 minutes even when the server says
  `Retry-After: 0`.

## Trust indicators

| Menu bar | Meaning |
|---|---|
| `5h 64%` | Live: fetched within the normal polling window |
| `~5h 64%` | A few minutes old (missed polls or a passive source) |
| gray `~5h 64%` | Older than 15 minutes — check your connection |
| `~5h --` | The window reset after the last read; waiting for a fresh value |
| `5h --` | Not connected yet |

A reset is only assumed to have refilled the quota when it happened within the
last 5 minutes and the value was not stale. Older resets show `--` rather than
guessing 100%: usage on other devices may already have started the new window.

The popover shows `● Live · 12s ago`, the source, and the next check time.
If anything disagrees with the official pages, trust the official pages:
[Claude usage](https://claude.ai/settings/usage) ·
[Codex usage](https://chatgpt.com/codex/settings/usage).

## Connect your accounts

Open the menu bar item; each service has a one-click setup.

**Antigravity**

- Switch it on at the top of Settings, then press **Connect Antigravity** in
  the popover. This adds the app to the statusline in
  `~/.gemini/antigravity-cli/settings.json`; a statusline of your own keeps
  showing, and **Disconnect Antigravity** (Settings › Advanced) puts it back.
- The numbers arrive the next time you use `agy`. The desktop app alone does
  not hand them over. The app never starts `agy`, reads no Google login and
  keeps only the limits, the folder's name, the state and running subagents.

**Codex**

- Already signed in to the Codex CLI or app? Nothing to do.
- Otherwise click **Sign in with ChatGPT** — your browser opens, and the
  menu bar updates as soon as sign-in completes.
- Uses the `codex` CLI. It is found in the usual install locations
  (Homebrew, npm, `~/.local/bin`, `~/.codex/bin`) and also inside the
  ChatGPT/Codex desktop apps. If none is found, install it with
  `brew install codex`, or point to it with **Locate codex…**.

**Claude**

- Click **Connect Claude**. macOS asks whether `security` may read
  "Claude Code-credentials" — choose **Always Allow**.
- Not signed in to Claude Code yet? **Sign in via Claude Code** opens
  Terminal and runs `claude` (type `/login`).
- Optional: turn on **Renew Claude login automatically** (off by default).
  When Claude Code's login expires, the app first re-reads it (Claude Code
  may already have renewed it). If it is still expired, the app renews it
  with the stored refresh token and saves it back to the same Keychain item
  (or `~/.claude/.credentials.json`) the same way Claude Code does, then
  reads it back and requires a byte-for-byte match. It re-reads right before
  saving and never overwrites a login Claude Code renewed in the meantime.
  With renewal off, open Claude Code once after expiry and the app recovers
  by itself. If Claude Code ever asks you to sign in, run `/login` once.
  (2.0.x builds with renewal could truncate the stored login; see
  `docs/solutions/logic-errors/keychain-write-via-security-interactive-truncates-2026-09-26.md`.)
- Optional: turn on **Claude Code statusline hint** for instant updates while
  Claude Code runs on this Mac. Your existing statusline keeps working (it is
  chained), `~/.claude/settings.json` is backed up first, and turning it off
  restores the original.

## Privacy

- Only usage percentages, reset times, plan name and account email are read.
  Prompts, responses and conversation files are never read or stored.
- During a double usage offer, the plan and the account's age are also read
  from Anthropic's account profile, once per login, to show a blue `2x` only
  when the offer applies. Nothing from the profile is saved.
- Tokens stay in memory and are sent only to the service they belong to.
- Claude login renewal (only when turned on) sends the refresh token only to
  Anthropic's token endpoint and writes the renewed login only to where
  Claude Code already keeps it.
- The statusline bridge saves only the `rate_limits` object.

## Check connections from Terminal

```sh
swift run howmuchusage-probe          # all sources
swift run howmuchusage-probe codex
swift run howmuchusage-probe claude --json
swift run howmuchusage-probe claude --raw   # unparsed server response (no tokens)
```

The built app bundle also contains the probe:
`/Applications/Howmuchusage.app/Contents/MacOS/howmuchusage-probe`.

## Build from source

Requires macOS 13+ and Xcode 16 / Swift 6 toolchain.

```sh
swift test
Scripts/build-app.sh
open dist/Howmuchusage.app
```

Release zip (universal, Developer ID and notarization required):

```sh
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" Scripts/package-release.sh
```

Use Xcode with the release team signed in, or set `NOTARY_PROFILE` to a
notarytool keychain profile. With Xcode, keep the printed archive path if Apple
is still processing the submission. Export it with `xcodebuild -exportNotarizedApp`
after approval. Only package the exported, stapled app.

## Continuous integration and releases

- `.github/workflows/ci.yml` runs on every push and pull request on a macOS
  runner: build, unit tests (including a fake `codex app-server`), app bundle,
  probe smoke test, and an unsigned universal test artifact.
- `.github/workflows/publish-build.yml` verifies the signed ZIP and checksum already
  committed to `Downloads/` before updating the feed. It runs from the
  Actions tab (workflow_dispatch) or on a push whose commit message contains
  `[publish]`.

## Project layout

| Path | Purpose |
|---|---|
| `Sources/UsageCore` | Models, parsers, freshness, adaptive poll policy (Foundation only) |
| `Sources/UsageProviders` | codex app-server client, Claude login + usage client, local sources, statusline bridge |
| `Sources/Howmuchusage` | Menu bar app (AppKit status item + SwiftUI popover) |
| `Sources/HowmuchusageProbe` | Debug CLI |
| `windows/` | Windows version (Python, PySide6) |
| `docs/PORTING.md` | How to port the app (Korean) |
| `Wiki/` | Design notes and work log (Korean) |
| `docs/v2-design.html` | Interactive design overview |

## License

MIT
