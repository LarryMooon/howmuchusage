---
title: A plan without 5h/1w windows showed nothing although data was live
date: 2026-12-02
category: docs/solutions/logic-errors
module: UsageCore
problem_type: logic_error
component: display
severity: high
applies_when:
  - "The UI has fixed slots (5h, 1w) and fills them by looking up a window kind."
  - "A provider can change which windows a plan has."
tags: [usage-limits, codex, plan, display, empty-state]
---

# A plan without 5h/1w windows showed nothing although data was live

## What happened

The Codex account on the test Mac moved to the Free plan. `account/rateLimits/read`
then returned a single window of 43,200 minutes (30 days). The mapper classifies
windows by duration: up to a day is `.session`, six to eight days is `.weekly`,
anything else `.other("30d")`. The menu bar and the popover only looked up
`.session` and `.weekly`, so the block read `CX 5h -- / 1w --` and the popover
showed "Live" with no rows. Only `howmuchusage-probe` printed the value, because
it lists every window.

All tests used fixtures with a 300-minute and a 10,080-minute window, so nothing
covered an account whose plan has neither.

## Guidance

- Fixed display slots need a fallback for "the data exists but fits no slot".
  An empty slot must mean "no data", never "data of an unexpected shape".
- Keep the difference between a real time window and an unlabeled internal
  value: only windows that carry a duration are promoted to a headline row.
- When a provider adds or changes plans, add a fixture for that shape. Compare
  the app with the probe: if the probe shows a value the app does not, that is
  a display bug.

## Fix

`UsageSnapshot.headlineWindows` returns session and weekly when present, and
otherwise up to two `.other` windows that have a duration. Menu bar, tooltip and
popover all use it; an unused menu bar row is left blank instead of `1w --`.
Test: `testPlanWithoutSessionOrWeeklyShowsItsOwnWindow`.
