#!/usr/bin/env python3
"""Per-minute output-token counts for Codex and Claude Code on this Mac.

Feeds the activity replay in docs/pixel-pals.html. Reads only token
counts and timestamps from the local session logs; prompts and responses
are never read into the output.

    python3 Scripts/activity-sample.py [minutes]   # default 120

Writes docs/activity-sample.js (git-ignored: it is personal usage data).
"""
import json
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

MINUTES = int(sys.argv[1]) if len(sys.argv) > 1 else 120
HOME = Path.home()
OUT = Path(__file__).resolve().parent.parent / "docs" / "activity-sample.js"

now = datetime.now(timezone.utc).replace(second=0, microsecond=0)
start = now - timedelta(minutes=MINUTES - 1)


def bucket(ts):
    when = datetime.fromisoformat(ts.replace("Z", "+00:00"))
    index = int((when - start).total_seconds() // 60)
    return index if 0 <= index < MINUTES else None


def recent_files(root):
    cutoff = (start - timedelta(minutes=5)).timestamp()
    return [p for p in (HOME / root).rglob("*.jsonl") if p.stat().st_mtime >= cutoff]


def codex():
    counts = [0] * MINUTES
    for path in recent_files(".codex/sessions"):
        previous = None
        for line in path.open(encoding="utf-8", errors="ignore"):
            if '"token_count"' not in line:
                continue
            try:
                entry = json.loads(line)
                total = entry["payload"]["info"]["total_token_usage"]["output_tokens"]
            except (ValueError, KeyError, TypeError):
                continue
            # The log keeps a running total per session; count the growth.
            if previous is not None and total > previous:
                index = bucket(entry["timestamp"])
                if index is not None:
                    counts[index] += total - previous
            previous = total
    return counts


def claude():
    counts = [0] * MINUTES
    seen = {}
    for path in recent_files(".claude/projects"):
        for line in path.open(encoding="utf-8", errors="ignore"):
            if '"output_tokens"' not in line:
                continue
            try:
                entry = json.loads(line)
                message = entry["message"]
                tokens = message["usage"]["output_tokens"]
                key = message.get("id") or entry.get("uuid")
            except (ValueError, KeyError, TypeError):
                continue
            # One response can be logged several times; keep its largest count.
            index = bucket(entry.get("timestamp", ""))
            if index is not None and tokens > seen.get(key, (0, 0))[1]:
                seen[key] = (index, tokens)
    for index, tokens in seen.values():
        counts[index] += tokens
    return counts


sample = {
    "generatedAt": now.isoformat(),
    "start": start.isoformat(),
    "minutes": MINUTES,
    "claude": claude(),
    "codex": codex(),
}
OUT.write_text("window.ACTIVITY = " + json.dumps(sample) + ";\n", encoding="utf-8")
print(f"{OUT.name}: Claude {sum(sample['claude'])} tokens in {sum(1 for n in sample['claude'] if n)} min, "
      f"Codex {sum(sample['codex'])} tokens in {sum(1 for n in sample['codex'] if n)} min")
