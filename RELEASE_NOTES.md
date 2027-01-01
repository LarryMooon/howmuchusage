# Howmuchusage Release Notes

## 2.9.0

- Antigravity joins Claude and Codex. Switch it on at the top of Settings and press "Connect Antigravity": its five-hour and weekly limits, and those of Claude and GPT in it once used, arrive while you use the Antigravity CLI (`agy`). Its sessions live in the cat house in purple.
- With three services the menu bar shows three animals in a row, each with its percentages behind it. One or two look as before.
- Which services to show is now chosen with three buttons at the top of Settings.
- Opening the popover after a long time no longer lets a crowd of cats out: whoever left in the meantime is gone.
- Windows gets the same changes and the same number.

## 2.8.6

- When automatic login renewal is off, a small line under the Claude limits says so. Without it the usage stops after some hours unless Claude Code is opened. "Turn on" switches it on; the × hides the line for good.
- Windows gets the same line and the same number.

## 2.8.5

- Low usage is easy to see in the menu bar. With 10% or less left the whole animal is drawn in a solid color, a lighter red or orange on dark menu bars and a deeper one on light ones. Before, it was half transparent and sank into a colored bar.
- Kittens have the color of their mother. They used to stay white on a red one.
- The numbers in the menu bar have the red and orange of the animals too. At 6 to 10% they were a yellow that was nearly invisible on light bars.
- The tip of the tail is no longer cut off when a limit is full.
- Windows gets the same changes and the same number.

## 2.8.4

- The cats no longer sit inside one another: one to a windowsill, sofa seat, shelf or box, and on the floor they stop beside whoever is already there. Kittens climb on their mother one at a time.
- New switch in Settings › Advanced: "Ease off when busy". While the computer is busy or saving power, the cats move with fewer frames, at the same pace. It is off unless you turn it on.
- Windows gets the same two changes and the same number.

## 2.8.3

- The tooltip of the menu bar item no longer turns up next to the pointer somewhere else on the screen.
- Raised paws, as when a cat lies on its back or hugs the ball, are round and point along the leg.
- The Windows version is now 2.8.3 too, with these paws and the dark outline from 2.8.2. It updates itself.

## 2.8.2

- In dark mode, the Line art cats no longer have a pale rim around the two paws on the far side.

## 2.8.1

- A new install starts with the Line art cats and their percentages. If you already use Howmuchusage, nothing changes; the styles are in Settings.
- For ports to other platforms: `docs/PORTING.md` (in Korean) and a port kit with every pose, the furniture and the numbers the cats live by. The kit is attached to the release; `Scripts/port-kit.sh` makes it.

## 2.8.0

- The popover is now mostly a cat house. Every Claude Code and Codex session on this Mac is a cat (or a puppy, bunny or fox): working ones roam and play, resting ones sleep on the sofa, the cat tower or in a box, and one that waits for your answer shows a question mark. Running subagents follow along as kittens. Above the house there is one line for each limit.
- New sessions make an entrance: walking, running or leaping in, out of the box, on a robot vacuum, in a basket, on a balloon or out of a present.
- They play with a ball of yarn the way cats do: creep up, wiggle, pounce, bat it away, and hug and kick it on their backs.
- Rest the pointer on a cat for its name, click it to pet it, click the floor for a laser to chase, and click the lamp to switch it.
- In dark mode the curtains are closed and the lamps are on.
- Drag the title out of the popover, or click the button next to it, for a window that stays on top. It lines up with the corners of the screen, can be see-through, and folds: bars and house, one line and house, bars only, or a single line. The menu bar then keeps just an icon. Drop the window on the menu bar to put it back.
- Kittens ride on their mother in the menu bar while subagents run. The item does not get wider.
- Settings fit on one screen with pictures to pick from; everything rare is under Advanced.

## 2.7.0

- Two new menu bar styles: Silhouette, smooth animals that run faster the busier you are, and Line art, the same animals drawn with one line. Pick a cat, puppy, bunny or fox for each service. The pixel pals and the bars are still there.
- The pals react: rest the pointer on one to pet it, or Option-click it for a snack or a somersault. They play together now and then, celebrate a refilled limit, and dress for some days and hours.
- After this update a small window under the menu bar item shows the new styles once.
- Plans without a five-hour limit (Claude's 20x plan, Codex Pro) show one big gauge for the week and a floating ∞. The popover shows "MAX" for the five hours. This follows what the service reports for the account, so it changes by itself with the plan.
- The popover closes when you click anywhere else. macOS sometimes left it open.
- Codex is started without its plugins, which reading usage does not need. Each start used to clone them and could leave an empty folder in `~/.codex/.tmp`.
- Much less CPU for the animation: about 2% while running, with one display connected.

## 2.6.0

- Claude's Fable limit shows in the popover right away, under the weekly limit, without opening the details.
- During Claude's holiday offer (until 3 January 2027, 16:00 PT), a small blue "2x" marks the five-hour and weekly limits, as in the Claude app. It shows only when the plan and the account's age qualify.

## 2.5.3

- The number next to a pixel pal reads "100%" again; the percent sign was cut off.
- Pixel pals hold still when nobody can be watching: behind a full-screen app (with one display) or after 10 minutes without keyboard or mouse. They move again within about 3 seconds.

## 2.5.2

- Relaunching (after an update, for example) no longer asks Claude's server again right away, which it often refused. The app shows the saved value and continues its 3 to 5 minute schedule, including a wait the server asked for.
- Less CPU for the pixel pals: both move on one shared beat, they hold still while the display is asleep, and session logs are searched without converting them to text.

## 2.5.1

- Claude's value no longer gets stuck as often: the app asks the usage server every 3 to 5 minutes instead of every minute, which it kept refusing, and opening the popover no longer adds a request when the value is fresh.
- Usage that drops before its reset time (a one-time reset, a plan change) is handled: old values from idle Claude Code sessions cannot bring the higher number back, and the statusline hint no longer refuses the new lower values.
- A window reset is confirmed within seconds instead of at the next regular check.
- The menu bar animation reuses finished frames, so it needs less CPU.

## 2.5.0

- Require the Howmuchusage Developer ID team and Apple notarization for updates. Recheck the staged build before replacing the app, including after waiting for an open popover.
- The installer now checks the signature before quitting and preserves macOS quarantine protections.

## 2.4.0

- All four pixel pals breathe at rest and react to the last minute of local output, including resumed Codex conversations and Claude Code subagents.
- Five rotating scenes include a butterfly and a crown. Pals can also tuck in a sleeping friend, stretch after work and celebrate waking up.
- Single limits now appear once in both gauges and numbers. Weekly exhaustion still pauses Claude until reset.

## 2.3.0

- **Automatic updates.** Shortly after launch and every six hours the app
  checks `Downloads/latest.json` (written by the publish workflow next to
  the zip `install.sh` uses). A newer version is downloaded, checked against
  its SHA-256, checked to be Howmuchusage at the announced version, swapped
  in and reopened; the old app is put back if the swap fails. It never
  replaces the app while the popover is open. Settings › Update
  automatically (on by default); with it off the popover shows an Update
  button. Diagnostics has "Check for updates".
- 2.2.0 and older have no updater: run the install command once to get 2.3.0.

## 2.2.0

- **Pixel pals menu bar style.** Settings › Style › Pixel pals. Each service
  gets a small pixel character whose body is the gauge: upper gauge 5 hours,
  lower gauge the week. Choose fox, long cat, whale or snail for Claude and
  for Codex. Bright edge on the fill, a halfway notch in the empty part, and
  amber/red at 10%/5% left. Outlines turn light on a dark menu bar.
- Pals rest (breathing, blinking) while idle, walk while Codex or Claude
  Code works on this Mac and run when busy, from the output-token counts in
  their local logs (counts only). A used-up or paused limit puts the pal to
  sleep; an unknown value shows a gray pal with a question mark. Now and
  then the two pals boop noses, play ball or race. Reduce Motion holds them
  still.
- **Fixed: Claude's session showed "100% left" while the weekly limit was
  used up.** It now shows Paused until the week resets.
- **New popover**, after the menu bar design study: a short usage list
  (pal, name, 5h/1w bar, percent, reset time; click a service for
  per-model limits and the source) and a separate settings screen behind ⚙.
  Wording follows the Mac's language (Korean or English).
- Click a pal in the popover to switch it: a dropdown shows every pal with
  your current gauges. The pal sits on a small button chip with the pop-up
  badge, so it reads as clickable.
- Optional numbers beside the pals: Claude's percentages on the left,
  Codex's on the right.
- The last account value survives a relaunch, so a 429 from Claude's usage
  server right after launch shows the saved value instead of nothing.
- `howmuchusage-probe pals sheet.png` renders every skin and state;
  `howmuchusage-probe activity` prints the local activity level.


## 2.1.2

- **Fixed: Claude numbers jumping up and down with many Claude Code
  sessions open.** An idle session redraws its statusline with the usage it
  last saw, and that old value was taken as the newest. A statusline value
  lower than the known one in the same window, or from an older window, is
  now ignored (logged as "ignored an older value from an idle Claude Code
  session"). Account values are always accepted.

## 2.1.1

Fixes found by the 2026-12-02 audit, plus the Claude sign-in fixes shipped as
2.1.0 rebuilds in November:

- **Claude sign-in states are named.** A login Claude Code ended (blank
  tokens) shows "sign in again" instead of "response was not understood",
  each failure step has its own message, and a signed-out state is re-checked
  every minute so a fresh `/login` shows up quickly. A 429 is retried once
  with a rotated login before waiting.

- **Fixed: Codex Free showed `5h --` / `1w --`.** A plan with only a 30-day
  window now shows that window (`30d`) in the menu bar and popover.
- **Fixed: Claude login renewal after a network hiccup.** A renewal that
  failed because the network was not up yet (typically right after wake) no
  longer blocks renewal for ten minutes. The reason shown while waiting is
  the one from the latest attempt, and the "saving it for Claude Code
  failed" warning goes away once a valid login is stored again.
- **Fixed: per-model weekly rows flickering.** *Weekly · Fable* and the extra
  usage note no longer disappear while a newer statusline value is shown.
- **Fixed: Codex stuck after an unresponsive app-server.** A process that
  stops answering is replaced on the next check.
- **Fixed: helper commands could hang past their timeout** (a command
  ignoring the stop request, or a background child keeping the output open).
- Logins that `security` prints as hex (non-ASCII content) are read.
- The tooltip matches the menu bar after a reset, and VoiceOver reads the
  menu bar item.

## 2.1.0

- **Claude login renewal (optional, off by default).** Turn on *Renew Claude
  login automatically*: an expired Claude Code login is re-read first, then
  renewed with its refresh token and saved back to the same Keychain item or
  credentials file, so Claude Code keeps working. A renewal Claude Code made
  in the meantime always wins. Rejected renewals say that `/login` is needed
  and back off for 10 minutes.
- **Fixed: truncated Claude login on write-back.** 2.0.x builds saved the
  renewed login through `security -i`, whose ~4 KB line limit cut it off and
  signed Claude Code out. It is now saved like Claude Code saves it and read
  back for a byte-for-byte check. Renewal was switched off for everyone
  (new setting key); turn it on again if you want it.
- **Fixed: stuck "server asked to slow down".** The Claude usage server
  answers 429 with `Retry-After: 0`; the app now waits at least 5 minutes
  instead of retrying within a minute and staying rate limited.
- **Menu bar Size: Auto / Full / Compact.** Auto shrinks to a compact item
  when macOS would hide it behind the notch; relaunching while hidden opens
  the popover as a window.
- Refresh button shows a spinner and a note such as
  "Claude in 32s (rate limit)".
- Diagnostics in `log show --predicate 'subsystem == "com.larrymoon.howmuchusage"'`.


## 2.0.0

Rebuilt from scratch for live Claude + Codex usage across all devices.

- Codex usage from the official `codex app-server` protocol: account-wide values
  with push updates and ChatGPT sign-in. The `codex` CLI is also found inside
  the ChatGPT/Codex desktop apps.
- Claude usage from the account usage endpoint using Claude Code's existing
  login (read-only), including per-model weekly caps (e.g. Fable) from the
  `limits` list and cloud session credits.
- Optional Claude Code statusline hint for instant updates while Claude Code
  runs on this Mac; the previous statusline keeps working and is restored on
  removal.
- Adaptive refresh with backoff and Retry-After, plus wake, network and popover
  triggers.
- Freshness in the menu bar: plain = live, `~` = a few minutes old, gray = too
  old, `--` = reset passed and waiting for a fresh value.
- Same two-row battery layout as 0.1.x, one block per service, readable on
  tinted menu bars.
- `howmuchusage-probe` CLI (`--json`, `--raw`) for checking connections.
- One-line installer: `Scripts/install.sh`.

Install:

```sh
curl -fsSL https://raw.githubusercontent.com/LarryMooon/howmuchusage/refs/heads/main/Scripts/install.sh | bash
```

Verified on a Max (Claude) + Plus (Codex) account against the official usage
pages: session, weekly, Fable weekly, cloud credits and both Codex windows
match.

## 0.1.2

Local snapshot clarity update.

- Menu bar labels now use `~5h` and `~1w` to make the approximate local snapshot source visible.
- Old local snapshots fade to gray in the menu bar.
- Popover now highlights `Local snapshot · Xm ago`.
- Manual button is now `Reload Snapshot` instead of `Refresh`.
- README documents the key limitation: reloading this app only re-reads local Codex logs and cannot force OpenAI/Codex to refresh usage limits.

Download:

1. Download `Howmuchusage-0.1.2-universal-macos.zip`.
2. Unzip it.
3. Move `Howmuchusage.app` to `/Applications`.
4. If macOS blocks the first launch, right-click the app and choose `Open`.

## 0.1.1

Refresh responsiveness and accuracy-labeling update.

- Moved manual refresh work off the main UI thread so the popover reacts immediately.
- Reduced log parsing work by decoding only JSONL lines that contain `rate_limits`.
- Stops scanning older session files once a newer usage snapshot is already confirmed.
- Popover now shows that the data mode is `local Codex session log`.
- README now explains that `Refresh` re-reads local logs and does not query the official OpenAI usage service.

Download:

1. Download `Howmuchusage-0.1.1-universal-macos.zip`.
2. Unzip it.
3. Move `Howmuchusage.app` to `/Applications`.
4. If macOS blocks the first launch, right-click the app and choose `Open`.

## 0.1.0

Initial public build.

- Native macOS menu bar app.
- Two-line compact menu bar display:
  - `5h` for the current 5-hour Codex window.
  - `1w` for the weekly window.
- Remaining quota percent, not used percent.
- Battery-style thin bars.
- Green, yellow, and red thresholds based on remaining quota.
- Popover with reset time, source snapshot, manual refresh, Open Usage, Quit, and Launch at Login.
- Universal macOS build support through `Scripts/package-release.sh`.

Notes:

- Requires local Codex logs under `~/.codex/sessions`.
- This release is a local convenience tool, not an official OpenAI usage API.
- If local values differ from the official Usage panel, trust the official Usage panel.
