---
title: A process timeout that waits for pipe end-of-file is not a timeout
date: 2026-12-02
category: docs/solutions/logic-errors
module: UsageProviders
problem_type: logic_error
component: process-runner
severity: medium
applies_when:
  - "Running a user-controlled command (login shell, previous statusline command) with a timeout."
  - "Collecting output with readDataToEndOfFile and waiting for the readers to finish."
tags: [process, timeout, pipe, shell, hang]
---

# A process timeout that waits for pipe end-of-file is not a timeout

## What happened

`ProcessRunner.runBlocking` was documented as having a hard timeout. It sent
SIGTERM at the deadline, then called `waitUntilExit()` and waited for both pipe
readers to reach end-of-file. Two cases never returned in time:

- The command ignores SIGTERM: `waitUntilExit()` blocks.
- The command exits (or is terminated) but left a background child that
  inherited the output pipe: the pipe stays open, so end-of-file only arrives
  when that child exits. `sh -c "sleep 15 & echo x"` with a 10 s timeout took
  15 s.

This runner executes the user's login shell (`zsh -lc "command -v codex"`), whose
profile may start daemons, and the user's previous statusline command. A hang
there leaves Codex "checking" forever or freezes the Claude Code statusline.

## Guidance

- A timeout must bound every wait in the function, not only the first one.
- Escalate: SIGTERM, then SIGKILL after a short grace.
- Read pipes in chunks into a shared buffer and wait for the readers with a
  deadline; return what arrived. `FileHandle.read(upToCount:)` waits for a full
  buffer, so use `read(2)` on the descriptor (or `availableData`).
- Arm the timeout before writing stdin.
- Test with commands that misbehave on purpose, not only with `echo`.

## Fix

SIGKILL two seconds after the timeout, chunked `read(2)` readers, a two-second
bounded wait for remaining output after exit. Tests: `ProcessRunnerTests`.
