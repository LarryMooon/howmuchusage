"""Sources/UsageCore: Models, Display, PollPolicy, ClaudeModels, ClaudePromotion,
CodexAppServerModels and CodexSessionLogParser. Times are Unix seconds."""
import json
import math
import re
from dataclasses import asdict, dataclass, field, replace
from datetime import datetime

PROVIDERS = ("claude", "codex", "antigravity")
NAMES = {"claude": "Claude", "codex": "Codex", "antigravity": "Antigravity"}
TAGS = {"claude": "CL", "codex": "CX", "antigravity": "AG"}
USAGE_URLS = {"claude": "https://claude.ai/settings/usage", "codex": "https://chatgpt.com/codex/settings/usage",
              # There is no web page for it; this says where to look.
              "antigravity": "https://antigravity.google/docs/plans#check-your-usage-and-quota"}


class Workload:
    """Workload.swift: whether the computer has better things to do than draw
    cats smoothly. Slow to change its mind, so a short burst does not show."""
    HIGH, LOW, PATIENCE = 0.7, 0.5, 15.0

    def __init__(self): self.busy, self.lasting = False, 0.0

    def note(self, load, strained, seconds):
        """`load` is 0...1 of all cores over the last `seconds`; `strained`
        means saving power, which counts at once."""
        if strained:
            self.busy, self.lasting = True, 0.0
            return
        if not (load < self.LOW if self.busy else load >= self.HIGH):
            self.lasting = 0.0
            return
        self.lasting += seconds
        if self.lasting >= self.PATIENCE:
            self.busy, self.lasting = not self.busy, 0.0


def rnd(v):
    """Swift's rounded(): halves away from zero."""
    return math.floor(v + 0.5) if v >= 0 else math.ceil(v - 0.5)


def number(value):
    if isinstance(value, bool) or value is None:
        return None
    try:
        v = float(value)
    except (TypeError, ValueError):
        return None
    return v if math.isfinite(v) else None


def date(value):
    """ISO-8601 with any fraction, or Unix seconds."""
    if isinstance(value, str):
        text = re.sub(r"(\.\d{6})\d+", r"\1", value.strip()).replace("Z", "+00:00")
        try:
            d = datetime.fromisoformat(text)
        except ValueError:
            return None
        return d.timestamp() if d.tzinfo else None
    return number(value)


# Models

SAME_WINDOW = 3600
SOURCES = {"codexAppServer": "app-server", "codexSessionLog": "local Codex log", "claudeOAuth": "account usage API",
           "claudeStatusline": "Claude Code statusline", "claudeWeeklyCache": "Cached weekly limit", "antigravityStatusline": "Antigravity CLI statusline"}
# Antigravity's is passive too, but it carries every limit, and the bridge lets
# only news from the server through: lower values are real there.
ACTIVE = ("codexAppServer", "claudeOAuth", "antigravityStatusline")


def duration_label(m):
    if m >= 10080 and m % 10080 == 0: return f"{m // 10080}w"
    if m >= 1440 and m % 1440 == 0: return f"{m // 1440}d"
    if m >= 60 and m % 60 == 0: return f"{m // 60}h"
    return f"{m}m"


@dataclass
class Window:
    kind: str  # session, weekly, model, other
    used: float
    resets: float = None
    minutes: int = None
    name: str = ""  # the model, or what an "other" window is called

    @property
    def key(self): return (self.kind, self.name)

    @property
    def remaining(self): return int(max(0, min(100, 100 - rnd(self.used))))

    def passed(self, now): return self.resets is not None and self.resets <= now

    def same(self, o):
        return self.key == o.key and self.resets is not None and o.resets is not None and abs(self.resets - o.resets) <= SAME_WINDOW

    @property
    def label(self):
        if self.kind == "weekly": return "1w"
        if self.kind == "model": return self.name
        return duration_label(self.minutes) if self.minutes else "5h" if self.kind == "session" else self.name

    @property
    def title(self):
        return {"session": self.label + " session", "weekly": "Weekly", "model": "Weekly · " + self.name}.get(self.kind, self.name)


def kind_for(minutes, fallback):
    """Classifies a window from its duration when the source does not name it."""
    if minutes is None: return fallback, ""
    if minutes <= 1440: return "session", ""
    if 8640 <= minutes <= 11520: return "weekly", ""
    return "other", duration_label(minutes)


@dataclass
class Credit:
    name: str
    limit: float
    left: float
    expires: float = None

    @property
    def remaining(self): return int(max(0, min(100, rnd(self.left / self.limit * 100)))) if self.limit > 0 else 0

    @property
    def text(self): return f"${self.left:.2f} of ${self.limit:.0f} left"


@dataclass
class Snapshot:
    provider: str
    windows: list
    source: str
    observed: float
    plan: str = None
    account: str = None
    notes: list = field(default_factory=list)
    credits: list = field(default_factory=list)
    # Windows whose usage the account query saw drop before their reset time.
    early: list = field(default_factory=list)
    # The account query listed a weekly limit and no five-hour one.
    no_session: bool = None

    def __post_init__(self):
        if self.active and self.provider != "antigravity" and self.no_session is None:
            self.no_session = self.weekly is not None and self.session is None

    @property
    def active(self): return self.source in ACTIVE

    def window(self, kind): return next((w for w in self.windows if w.kind == kind), None)

    @property
    def session(self): return self.window("session")

    @property
    def weekly(self): return self.window("weekly")

    @property
    def has_no_session(self): return bool(self.no_session) and self.weekly is not None and self.session is None

    @property
    def headline(self):
        standard = [w for w in (self.session, self.weekly) if w]
        return standard or [w for w in self.windows if w.kind == "other" and w.minutes is not None][:2]

    @property
    def extra(self): return [w for w in self.windows if w.kind not in ("session", "weekly")]

    def differs(self, other):
        return other is None or [(w.used, w.resets or 0) for w in self.windows] != [(w.used, w.resets or 0) for w in other.windows]

    def stale_against(self, ref):
        """This passive value is older news than `ref`, although it may carry
        a newer time: an idle session reports its old value as just observed."""
        if self.active or self.provider != ref.provider:
            return False
        for w in self.windows:
            known = next((k for k in ref.windows if k.key == w.key), None)
            if w.resets is None or known is None or known.resets is None:
                continue
            shift = w.resets - known.resets
            if shift < -SAME_WINDOW or (abs(shift) <= SAME_WINDOW and w.used < known.used - 0.5):
                return True
        return False

    def to_json(self): return asdict(self)

    @staticmethod
    def from_json(d):
        d = dict(d)
        d["windows"] = [Window(**w) for w in d["windows"]]
        d["early"] = [Window(**w) for w in d.get("early") or []]
        d["credits"] = [Credit(**c) for c in d.get("credits") or []]
        return Snapshot(**d)


def newest(candidates):
    """The most recently observed one wins; ties go to account queries."""
    best = None
    for c in candidates:
        if c and (best is None or (c.observed, c.active) >= (best.observed, best.active)):
            best = c
    return best


def merged(previous, incoming):
    """What to show after `incoming` arrives while `previous` is on screen."""
    if previous is None:
        return incoming
    if incoming.stale_against(previous):
        return previous
    early = _early_resets(previous, incoming)
    # After an early reset "higher means newer" no longer holds.
    if not incoming.active:
        for w in incoming.windows:
            known = next((k for k in previous.windows if k.same(w)), None)
            if known and any(e.same(w) for e in early) and w.used > known.used + 5:
                return previous
    out = newest([previous, incoming])
    out = replace(out, windows=list(out.windows), notes=list(out.notes), credits=list(out.credits), early=early)
    out.plan = out.plan or incoming.plan or previous.plan
    out.account = out.account or incoming.account or previous.account
    out.credits = out.credits or incoming.credits or previous.credits
    if not out.active and previous.provider == incoming.provider:
        out.no_session = previous.no_session
        # What only an account query knows is kept.
        kinds = {w.key for w in out.windows}
        out.windows += [w for w in previous.windows if w.key not in kinds]
        out.notes = out.notes or previous.notes
    return out


def _early_resets(previous, incoming):
    known = list(previous.early)
    if previous.provider != incoming.provider or not incoming.active or incoming.observed < previous.observed:
        return known
    known = [o for o in known if not any(w.key == o.key and not w.same(o) for w in incoming.windows)]
    for w in incoming.windows:
        before = next((p for p in previous.windows if p.same(w)), None)
        if before and w.used < before.used - 2 and not any(k.same(w) for k in known):
            known.append(w)
    return known


def plan_name(raw):
    if not raw or raw == "unknown":
        return None
    fixed = {"prolite": "Pro Lite", "max": "Max", "pro": "Pro", "plus": "Plus", "free": "Free"}
    return fixed.get(raw.lower()) or " ".join(p[:1].upper() + p[1:] for p in raw.replace("_", " ").split())


# Display

def freshness(observed, now, live, stale=900):
    age = now - observed
    return "live" if age <= live else "recent" if age <= stale else "stale"


def level_for(remaining): return "critical" if remaining <= 5 else "warning" if remaining <= 10 else "good"


@dataclass
class Line:
    label: str
    remaining: int
    approximate: bool
    passed: bool
    level: str
    resets: float = None
    paused: bool = False
    unlimited: bool = False

    @property
    def unknown(self): return self.unlimited or self.remaining is None

    @property
    def percent(self): return "Paused" if self.paused else "MAX" if self.unlimited else "--" if self.remaining is None else f"{self.remaining}%"


def line_for(w, fresh, now, assumes=False):
    passed = w.passed(now)
    if passed:
        # A reset this recent is assumed to have restored the full quota.
        left = 100 if assumes or (fresh != "stale" and now - w.resets <= 300) else None
    else:
        left = w.remaining
    level = "stale" if fresh == "stale" or left is None else level_for(left)
    return Line(w.label, left, passed or fresh != "live", passed, level, w.resets)


def headline_lines(s, fresh, now):
    weekly = s.weekly
    # Nobody asks Antigravity's server, so the next value may be days off.
    # Without use here a passed reset most likely left the limit full.
    assumes = s.provider == "antigravity"
    if (s.provider == "claude" or assumes and not (weekly and weekly.passed(now))) and weekly and weekly.used >= 100:
        # A previous week's observation cannot confirm a new session.
        waiting = weekly.passed(now)
        return [Line("5h", None, waiting or fresh != "live", waiting, "stale" if waiting or fresh == "stale" else "critical", weekly.resets, paused=not waiting),
                line_for(weekly, "stale" if waiting else fresh, now)]
    lines = [line_for(w, fresh, now, assumes) for w in s.headline]
    if not s.has_no_session:
        return lines
    return [Line("5h", 100, False, False, "stale" if fresh == "stale" else "good", None, unlimited=True)] + lines


@dataclass(frozen=True)
class Mood:
    """What an animal shows: remaining quota and how it behaves."""
    session: int = None
    weekly: int = None
    sleeping: bool = False
    waiting: bool = False
    activity: int = 0  # 0 resting, 1 working, 2 busy
    frame: int = 0
    blinking: bool = False
    unlimited: bool = False


def slots(s, fresh, now):
    lines = headline_lines(s, fresh, now)
    if len(lines) == 1 and s.session is None and s.weekly is not None:
        return [None, lines[0]]
    return (lines + [None, None])[:2]


def mood_for(s, fresh, now, activity):
    top, bottom = slots(s, fresh, now)
    paused = bool(top and top.paused)
    exhausted = any(w.used >= 100 and not w.passed(now) for w in s.headline)
    waiting = not paused and all(r is None or r.unknown for r in (top, bottom))
    return Mood(0 if paused else top.remaining if top else None, bottom.remaining if bottom else None, paused or exhausted, waiting, activity,
                unlimited=bool(top and top.unlimited) and not waiting)


# Polling

@dataclass(frozen=True)
class PollPolicy:
    active: float
    base: float
    idle: float
    spacing: float

    @property
    def live_window(self): return self.idle + 60

    @property
    def stale_after(self): return 43200 if self is POLICIES["antigravity"] else 900

    def next_delay(self, p, now):
        if p.failures > 0:
            delay = min(900, 30 * 2 ** min(p.failures - 1, 10))
        elif p.changed is not None and now - p.changed <= 600:
            delay = self.active
        elif (p.changed or p.first) is not None and now - (p.changed or p.first) >= 1800:
            delay = self.idle
        else:
            delay = self.base
        if p.retry_until is not None and p.retry_until > now:
            delay = p.retry_until - now
        return max(delay, self.spacing)

    def scheduled(self, delay, p, next_reset, now, unit):
        """Spread by jitter, never shorter than a wait the server asked for,
        and ending just after the next window reset."""
        result = delay * (1 + 0.1 * (2 * unit - 1))
        if p.failures == 0 and next_reset and next_reset > now:
            result = min(result, max(next_reset - now + 5, self.spacing))
        if p.retry_until is not None and p.retry_until > now:
            wait = p.retry_until - now
            result = max(wait + 1, wait * (1 + 0.2 * unit))
        return result

    def launch_delay(self, p, now):
        return max(0, self.active - (now - p.attempt) if p.attempt is not None else 0, p.retry_until - now if p.retry_until is not None else 0)

    def manual_wait(self, p, now):
        return max(0, self.spacing - (now - p.attempt) if p.attempt is not None else 0, p.retry_until - now if p.retry_until is not None else 0)


# The Claude usage endpoint is unofficial and refuses aggressive clients.
# For Antigravity only a small file is read, and its changes are watched for.
# What it says stays true while nobody uses the plan, so it ages slowly.
POLICIES = {"codex": PollPolicy(30, 60, 120, 10), "claude": PollPolicy(180, 240, 300, 45), "antigravity": PollPolicy(600, 3540, 3540, 1)}
RATE_LIMITED_MINIMUM = 300


@dataclass
class Poll:
    attempt: float = None
    success_at: float = None
    first: float = None
    changed: float = None
    failures: int = 0
    retry_until: float = None

    def success(self, now, usage_changed):
        self.success_at = now
        self.first = self.first or now
        if usage_changed:
            self.changed = now
        self.failures, self.retry_until = 0, None

    def failure(self, now, retry_after=None):
        self.failures += 1
        if retry_after is not None:
            self.retry_until = now + retry_after


# Claude's answer

IGNORED = {"extra_usage", "limits", "seven_day_breakdown", "spend"}
USED_KEYS = ("utilization", "used_percentage", "used_percent", "percent_used")
LABEL_KEYS = ("display_name", "displayName", "name", "model", "label")


def pretty(raw): return " ".join(p[:1].upper() + p[1:] for p in re.split(r"[_\- ]+", raw) if p)
def _label(e): return next((e[k] for k in LABEL_KEYS if isinstance(e.get(k), str) and e[k]), None)


def _scope_label(v):
    if isinstance(v, str) and v:
        return v
    return (_label(v) or v.get("id")) if isinstance(v, dict) else None


def _limits(items):
    out = []
    for item in items if isinstance(items, list) else []:
        if not isinstance(item, dict):
            continue
        percent = number(item["percent"] if item.get("percent") is not None else item.get("utilization"))
        if percent is None:
            continue
        kind, scope = item.get("kind") or "", item.get("scope") if isinstance(item.get("scope"), dict) else {}
        weekly = kind.startswith("weekly")
        if kind == "session": k, name = "session", ""
        elif kind in ("weekly_all", "weekly"): k, name = "weekly", ""
        else: k, name = "model" if weekly else "other", pretty(_scope_label(scope.get("model")) or _scope_label(scope.get("surface")) or kind)
        out.append(Window(k, percent, date(item.get("resets_at")), 300 if kind == "session" else 10080 if weekly else None, name))
    return out


def _window(entry, path):
    used = next((v for v in (number(entry.get(k)) for k in USED_KEYS) if v is not None), None)
    if used is None:
        return None
    joined, label = "_".join(path), _label(entry)
    long = joined.startswith("seven_day") or "weekly" in joined
    if path == ["five_hour"]: kind, name = "session", ""
    elif path == ["seven_day"]: kind, name = "weekly", ""
    elif long: kind, name = "model", pretty(label or path[-1].removeprefix("seven_day_"))
    else: kind, name = "other", pretty(label or joined)
    return Window(kind, used, date(entry.get("resets_at") or entry.get("resetsAt")), 300 if joined.startswith("five_hour") else 10080 if long else None, name)


def _collect(obj, path, depth, out):
    if depth > 3:
        return
    for key in sorted(obj):
        if key in IGNORED:
            continue
        value = obj[key]
        entries = [(value, path + [key])] if isinstance(value, dict) else \
            [(v, path + [key, _label(v) or str(i)]) for i, v in enumerate(value) if isinstance(v, dict)] if isinstance(value, list) else []
        for entry, at in entries:
            w = _window(entry, at)
            if w:
                out.append(w)
            else:
                _collect(entry, at, depth + 1, out)


def parse_claude(obj, plan, now):
    """Any object with a utilization number is a window; raises ValueError
    when nothing in the answer looks like usage."""
    if not isinstance(obj, dict):
        raise ValueError("not an object")
    windows, legacy = _limits(obj.get("limits")), []
    _collect(obj, [], 0, legacy)
    for w in legacy:
        if not any(k.key == w.key for k in windows):
            windows.append(w)
    if not windows:
        raise ValueError("no windows")
    windows.sort(key=lambda w: ("session", "weekly", "model", "other").index(w.kind))
    notes, extra = [], obj.get("extra_usage")
    if isinstance(extra, dict) and extra.get("is_enabled") is True:
        used = number(extra.get("utilization"))
        notes.append("Extra usage on" + (f" · {rnd(used)}% of monthly limit used" if used is not None else ""))
    found = []
    for key in sorted(obj):
        e = obj[key]
        if key not in IGNORED and isinstance(e, dict):
            limit, left = number(e.get("limit_dollars")), number(e.get("remaining_dollars"))
            if limit and limit > 0 and left is not None:
                found.append((limit, left, date(e.get("resets_at"))))
    credits = [Credit("Cloud credits" if len(found) == 1 else f"Cloud credits {i + 1}", *f) for i, f in enumerate(found)]
    return Snapshot("claude", windows, "claudeOAuth", now, plan, notes=notes, credits=credits)


# Claude's Holiday 2026 offer: what an eligible plan uses counts half.
PROMO_START, PROMO_END, PROMO_BEFORE = 1797879600, 1799020800, 1797876000


def double_usage_end(profile, now):
    org = profile.get("organization") if isinstance(profile, dict) else None
    if not PROMO_START <= now < PROMO_END or not isinstance(org, dict):
        return None
    if isinstance(org.get("subscription_status"), str) and org["subscription_status"] not in ("active", "trialing"):
        return None
    kind = org.get("organization_type")
    if kind in ("claude_pro", "claude_max", "claude_ultra"):
        created = date((profile.get("account") or {}).get("created_at"))
    elif kind == "claude_team":
        created = date(org.get("subscription_created_at"))
    else:
        return None
    return PROMO_END if created is not None and created < PROMO_BEFORE else None


def parse_statusline(limits, observed):
    """`rate_limits` as Claude Code hands them to its statusline."""
    windows = []
    for key, kind, minutes in (("five_hour", "session", 300), ("seven_day", "weekly", 10080)):
        entry = limits.get(key)
        used = number(entry.get("used_percentage")) if isinstance(entry, dict) else None
        if used is not None:
            windows.append(Window(kind, used, number(entry.get("resets_at")), minutes))
    return Snapshot("claude", windows, "claudeStatusline", observed) if windows else None


# Codex

def _codex_window(d, used, minutes, resets, fallback):
    if not isinstance(d, dict) or number(d.get(used)) is None:
        return None
    m = number(d.get(minutes))
    m = int(m) if m is not None else None
    kind, name = kind_for(m, fallback)
    return Window(kind, number(d[used]), number(d.get(resets)), m, name)


def parse_codex(limits, account, now):
    windows = [w for w in (_codex_window(limits.get(k), "usedPercent", "windowDurationMins", "resetsAt", f)
                           for k, f in (("primary", "session"), ("secondary", "weekly"))) if w]
    notes, credits, account = [], limits.get("credits") or {}, account or {}
    if credits.get("unlimited") is True:
        notes.append("Unlimited credits")
    elif credits.get("hasCredits") is True and credits.get("balance"):
        notes.append(f"Credits: {credits['balance']}")
    if limits.get("rateLimitReachedType"):
        notes.append(f"Limit reached: {limits['rateLimitReachedType']}")
    return Snapshot("codex", windows, "codexAppServer", now, plan_name(limits.get("planType") or account.get("planType")), account.get("email"), notes)


def parse_codex_log(data):
    """Newest `rate_limits` in one session log; nothing else is read."""
    best = None
    for raw in data.split(b"\n"):
        if b'"rate_limits"' not in raw:
            continue
        try:
            entry = json.loads(raw)
            limits, when = entry["payload"]["rate_limits"], date(entry["timestamp"])
        except (ValueError, KeyError, TypeError):
            continue
        if when is None or not isinstance(limits, dict):
            continue
        windows = []
        for key, fallback in (("primary", "session"), ("secondary", "weekly")):
            w = _codex_window(limits.get(key), "used_percent", "window_minutes", "resets_at", fallback)
            if w:
                later = number(limits[key].get("resets_in_seconds"))
                if w.resets is None and later is not None:
                    w.resets = when + later
                windows.append(w)
        if windows and (best is None or when >= best.observed):
            best = Snapshot("codex", windows, "codexSessionLog", when, plan_name(limits.get("plan_type")))
    return best
