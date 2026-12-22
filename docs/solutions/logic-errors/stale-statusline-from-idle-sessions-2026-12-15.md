---
title: A passive source can report old values as new
date: 2026-12-15
category: logic-errors
tags: [claude, statusline, freshness, merge]
---

# A passive source can report old values as new

## What happened

The Claude row in the menu bar went up and down (user: "사용량이 너무
들쭉날쭉"). Claude Code passes each session its own last-known
`rate_limits` on every statusline redraw. With dozens of Claude Code
sessions open (66 processes on 2026-12-15), an idle session redrew with
values from long ago. The bridge stamped them with the time of writing, so
"newest observation wins" showed them over the account value.

Caught live: 15:57:27 the bridge file changed to 5h 45% / 1w 53% with the
same reset time, while Claude Code `/usage` said 91% / 60% at 15:57:25.

## Evidence that the server itself is steady

HQ's guard reads `claude -p /usage` every minute: 7,670 samples from
2026-12-10 to 12-15, no drop outside a reset. So within one window a lower
value can only be an old one.

**Corrected 2026-12-22:** usage can drop before the reset time. On 2026-12-21
the same log shows weekly 97% -> 48% and Fable 99% -> 0% (a one-time reset or
plan change does this). `merged` now remembers such a drop when the account
query reports it, and `StatuslineBridge.discardIfContradicted` clears a saved
value that is higher than the account's.

## Guidance

- A timestamp you add when you *receive* data is not the time the data was
  *observed*. Do not let it win "newest" comparisons on its own.
- For quota windows, use the window's own identity (reset time) and the
  fact that usage only rises inside a window.
- Keep the authoritative source (account query) out of such filters, so an
  account switch or a server correction still shows.

## Fix

`UsageSnapshot.isStale(comparedTo:)`: a passive snapshot whose window is
lower than the known one in the same window (reset times within one hour)
or belongs to an older window is stale. `merged` keeps the previous
snapshot, and the statusline bridge does not write the file at all.
Tests: `testStalePassiveValueDoesNotReplaceANewerOne`,
`testIdleSessionCannotOverwriteNewerValues`.
