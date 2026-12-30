"""Sources/UsageProviders: the account usage of Claude and Codex. Everything
here runs on a worker thread. A login only ever goes to its own service, and
redirects are not followed with it."""
import json
import os
import shutil
import subprocess
import threading
import time
import urllib.error
import urllib.request
from email.utils import parsedate_to_datetime
from pathlib import Path

from . import models, text
from .local import CLAUDE, HOME, NO_WINDOW, write_atomic

VERSION = "2.8.1"
AGENT = f"Howmuchusage/{VERSION} (Windows usage viewer)"
USAGE = "https://api.anthropic.com/api/oauth/usage"
PROFILE = "https://api.anthropic.com/api/oauth/profile"
RENEW = "https://platform.claude.com/v1/oauth/token"
# Claude Code's public OAuth client.
CLIENT_ID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"


class Problem(Exception):
    """kind: signedOut, expired, relogin, limited, failing (Claude) or
    notInstalled, signedOut, apiKey, failing (Codex)."""

    def __init__(self, kind, message, retry_after=None, network=False):
        super().__init__(message)
        self.kind, self.retry_after, self.network = kind, retry_after, network


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args): return None


_open = urllib.request.build_opener(NoRedirect).open


def _retry_after(header, now):
    if not header:
        return 0
    try:
        return max(0, float(header))
    except ValueError:
        try:
            return max(0, parsedate_to_datetime(header).timestamp() - now)
        except (TypeError, ValueError):
            return 0


def _http(url, headers, body=None):
    request = urllib.request.Request(url, data=body, headers={"Accept": "application/json", "User-Agent": AGENT, **headers})
    try:
        with _open(request, timeout=20) as answer:
            return answer.status, answer.read(4_000_000), None
    except urllib.error.HTTPError as e:
        with e:
            return e.code, b"", e.headers.get("Retry-After")
    except (OSError, ValueError) as e:
        reason = getattr(e, "reason", None) or e
        raise Problem("failing", f"Network error: {getattr(reason, 'strerror', None) or reason}", network=True) from None


def _limited(header, now):
    # The usage server answers 429 with `Retry-After: 0`; retrying at once
    # keeps it limited, so wait at least five minutes.
    return Problem("limited", text.LIMITED, max(_retry_after(header, now), models.RATE_LIMITED_MINIMUM))


class Login:
    def __init__(self, raw):
        self.raw = raw
        try:
            root = json.loads(raw)
        except ValueError:
            root = None
        if not isinstance(root, dict):
            raise Problem("relogin", text.UNREADABLE)
        o = root["claudeAiOauth"] if isinstance(root.get("claudeAiOauth"), dict) else root
        self.token, self.refresh = o.get("accessToken"), o.get("refreshToken") or None
        # Claude Code signs out by blanking the tokens.
        if not isinstance(self.token, str) or not self.token:
            raise Problem("signedOut", text.SIGNED_OUT)
        at = models.number(o.get("expiresAt"))
        self.expires = at / 1000 if at and at > 1e10 else at
        self.plan = models.plan_name(o.get("subscriptionType") if isinstance(o.get("subscriptionType"), str) else None)

    def expired(self, now): return self.expires is not None and self.expires - 60 <= now


class Claude:
    """Claude usage of the whole account, with Claude Code's stored login."""

    def __init__(self, file=CLAUDE / ".credentials.json", auto_refresh=False):
        self.file, self.auto_refresh = Path(file), auto_refresh
        self.login = None
        self.lock = threading.Lock()
        self.last_renewal = self.last_failure = self.promotion = None
        self.warning = None  # renewed here, but not saved for Claude Code

    def set_auto_refresh(self, on):
        self.auto_refresh = on
        if on:
            self.last_renewal = None

    def forget(self): self.login = self.promotion = self.warning = None

    def _stored(self):
        try:
            return Login(self.file.read_bytes())
        except OSError:
            raise Problem("signedOut", text.SIGNED_OUT) from None

    def read(self):
        with self.lock:
            now = time.time()
            if self.warning:
                # The user signed in again, or the save went through after all.
                try:
                    stored = self._stored()
                    if not stored.expired(now):
                        self.login, self.warning = stored, None
                except Problem:
                    pass
            login = self.login or self._stored()
            if login.expired(now):
                # Claude Code may have renewed the login since the last read.
                login = self._stored()
                if login.expired(now):
                    login = self._renew(now)
            self.login = login
            try:
                return self._fetch(login, now)
            except Problem as problem:
                if problem.kind not in ("unauthorized", "limited"):
                    raise
                # A replaced token is answered with 401 or even 429: check for
                # a newer one before giving up.
                newer = self.login = self._stored()
                if newer.token != login.token and not newer.expired(now):
                    try:
                        return self._fetch(newer, now)
                    except Problem as second:
                        problem = second
                if problem.kind == "unauthorized":
                    raise Problem("expired", text.EXPIRED) if newer.expired(now) else Problem("relogin", text.UNAUTHORIZED)
                raise problem

    def _get(self, url, login, now):
        status, data, retry = _http(url, {"Authorization": "Bearer " + login.token, "anthropic-beta": "oauth-2025-04-20"})
        if status == 200:
            try:
                return json.loads(data)
            except ValueError:
                raise Problem("failing", text.FORMAT) from None
        if status == 401: raise Problem("unauthorized", text.UNAUTHORIZED)
        if status == 429: raise _limited(retry, now)
        if status == 403: raise Problem("relogin", text.FORBIDDEN)
        raise Problem("failing", f"Claude usage request failed (HTTP {status}).")

    def _fetch(self, login, now):
        answer = self._get(USAGE, login, now)
        try:
            return models.parse_claude(answer, login.plan, now)
        except (ValueError, TypeError, AttributeError):
            raise Problem("failing", text.FORMAT) from None

    def double_usage_end(self):
        """Asks once per login, and only during the offer."""
        with self.lock:
            now = time.time()
            if not models.PROMO_START <= now < models.PROMO_END:
                return None
            if not self.login:
                try:
                    stored = self._stored()
                except Problem:
                    return None
                if stored.expired(now):
                    return None
                self.login = stored
            if self.promotion and self.promotion[0] == self.login.token:
                return self.promotion[1]
            try:
                end = models.double_usage_end(self._get(PROFILE, self.login, now), now)
            except Problem:
                return self.promotion[1] if self.promotion else None
            self.promotion = (self.login.token, end)
            return end

    def _renew(self, now):
        """Renews an expired login and stores it where Claude Code reads it.
        If Claude Code renewed it in the meantime, its login wins."""
        if not self.auto_refresh:
            raise Problem("expired", text.EXPIRED)
        if self.last_renewal is not None and now - self.last_renewal < 600:
            raise self.last_failure or Problem("expired", text.EXPIRED)
        self.last_renewal, self.last_failure = now, None
        try:
            stored = self._stored()
            if not stored.refresh:
                raise Problem("relogin", text.REFRESH_REJECTED)
            body = {"client_id": CLIENT_ID, "grant_type": "refresh_token", "refresh_token": stored.refresh}
            status, data, retry = _http(RENEW, {"Content-Type": "application/json"}, json.dumps(body, sort_keys=True).encode())
            if status in (400, 401, 403): raise Problem("relogin", text.REFRESH_REJECTED)
            if status == 429: raise _limited(retry, now)
            if status != 200: raise Problem("failing", f"Claude usage request failed (HTTP {status}).")
            try:
                answer = json.loads(data)
                token = answer["access_token"]
                if not isinstance(token, str) or not token:
                    raise ValueError
            except (ValueError, KeyError, TypeError):
                raise Problem("failing", text.RENEWAL) from None
        except Problem as problem:
            if problem.network:
                self.last_renewal = None  # it most likely never arrived
            else:
                self.last_failure = problem
            raise
        # Re-read right before writing: never overwrite a newer login.
        latest = self._stored()
        if (latest.token, latest.refresh) != (stored.token, stored.refresh):
            if latest.expired(now):
                raise Problem("expired", text.EXPIRED)
            self.last_renewal = None
            return latest
        root = json.loads(latest.raw)
        o = root["claudeAiOauth"] if isinstance(root.get("claudeAiOauth"), dict) else root
        o["accessToken"] = token
        if answer.get("refresh_token"):
            o["refreshToken"] = answer["refresh_token"]
        if models.number(answer.get("expires_in")) is not None:
            o["expiresAt"] = int((now + models.number(answer["expires_in"])) * 1000)
        if isinstance(answer.get("scope"), str) and answer["scope"].split():
            o["scopes"] = answer["scope"].split()
        updated = json.dumps(root, ensure_ascii=False).encode("utf-8")
        why = ""
        try:
            write_atomic(self.file, updated)
        except OSError as e:
            why = f" ({e.strerror})"
        try:
            saved = self.file.read_bytes() == updated
        except OSError:
            saved = False
        self.warning = None if saved else f"Renewed here, but saving it for Claude Code failed{why}. If Claude Code asks you to sign in, run /login once."
        self.last_renewal = None
        return Login(updated)


# Codex

def find_codex(override=None):
    """The native program when it can be found: stopping a .cmd would leave
    what it started running."""
    if override:
        return override if os.path.isfile(override) else None
    found = shutil.which("codex.exe") or shutil.which("codex.cmd")
    names = [found] if found else []
    for folder in (Path(os.environ.get("APPDATA", HOME)) / "npm", HOME / ".local/bin", HOME / ".codex/bin", HOME / ".volta/bin", HOME / ".bun/bin",
                   Path(os.environ.get("LOCALAPPDATA", HOME)) / "Programs/codex", Path(os.environ.get("LOCALAPPDATA", HOME)) / "Microsoft/WindowsApps"):
        names += [str(folder / "codex.exe"), str(folder / "codex.cmd")]
    for name in names:
        if not os.path.isfile(name):
            continue
        if name.lower().endswith(".cmd"):
            package = Path(name).parent / "node_modules/@openai/codex"
            native = next(iter(sorted(package.glob("**/vendor/*/*/codex.exe"))), None) or next(iter(sorted(package.glob("**/codex.exe"))), None)
            return str(native or name)
        return name
    return None


class AppServer:
    """`codex app-server`, newline-delimited JSON-RPC over stdio. One process
    is reused for every read."""

    def __init__(self, program, on_note):
        # Plugins are off: reading usage does not need them, and with them on
        # every start clones the installed plugins' repositories.
        self.process = subprocess.Popen([program, "app-server", "-c", "features.plugins=false"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL, creationflags=NO_WINDOW, cwd=str(HOME))
        self.on_note, self.waiting, self.next_id, self.lock = on_note, {}, 1, threading.Lock()
        threading.Thread(target=self._listen, daemon=True).start()
        try:
            self.request("initialize", {"clientInfo": {"name": "howmuchusage", "title": "Howmuchusage", "version": VERSION},
                                        "capabilities": {"experimentalApi": False, "requestAttestation": False}})
            self._send({"method": "initialized"})
        except Problem:
            self.stop()
            raise

    @property
    def running(self): return self.process.poll() is None

    def _send(self, message):
        try:
            with self.lock:
                self.process.stdin.write(json.dumps(message).encode("utf-8") + b"\n")
                self.process.stdin.flush()
        except (OSError, ValueError):
            raise Problem("failing", "codex app-server is not running.") from None

    def request(self, method, params=None):
        slot = [threading.Event(), None]
        with self.lock:
            id, self.next_id = self.next_id, self.next_id + 1
            self.waiting[id] = slot
        self._send({"id": id, "method": method, **({"params": params} if params is not None else {})})
        if not slot[0].wait(20):
            self.waiting.pop(id, None)
            self.stop()  # still "running", it would only time out again
            raise Problem("failing", f"codex app-server did not answer {method} in time.")
        answer = slot[1]
        if answer is None:
            raise Problem("failing", "codex app-server exited.")
        if "error" in answer:
            why = str((answer["error"] or {}).get("message", ""))
            if "401 Unauthorized" in why:  # an old login the server no longer takes
                raise Problem("signedOut", text.CODEX_OUT)
            raise Problem("failing", "codex app-server: " + text.short(" ".join(why.split()), 160))
        return answer.get("result") or {}

    def _listen(self):
        for raw in self.process.stdout:
            try:
                m = json.loads(raw)
                if "method" in m and "id" in m:
                    # No threads are ever started, so approvals are unexpected.
                    self._send({"id": m["id"], "error": {"code": -32601, "message": "Not supported by Howmuchusage"}})
                elif "method" in m:
                    self.on_note(m["method"], m.get("params") or {})
                elif m.get("id") in self.waiting:
                    slot = self.waiting.pop(m["id"])
                    slot[1] = m
                    slot[0].set()
            except (ValueError, TypeError, AttributeError, Problem):
                continue
        for slot in list(self.waiting.values()):
            slot[0].set()
        self.waiting.clear()

    def stop(self):
        try:
            self.process.stdin.close()  # it ends by itself then
        except OSError:
            pass
        try:
            self.process.wait(1.5)
        except subprocess.TimeoutExpired:
            self.process.kill()


class Codex:
    """Codex usage from the official app-server protocol, account-wide."""

    def __init__(self, path=None, push=None, changed=None, login=None):
        self.path, self.push, self.changed, self.login_done = path, push, changed, login
        self.client = self.limits = self.account = None
        self.lock = threading.Lock()

    def set_path(self, path):
        self.path = path
        self.shutdown()

    def shutdown(self):
        client, self.client = self.client, None
        if client:
            client.stop()

    def _ensure(self):
        if not (self.client and self.client.running):
            program = find_codex(self.path)
            if not program:
                raise Problem("notInstalled", text.NO_CODEX)
            try:
                self.client = AppServer(program, self._note)
            except OSError as e:
                raise Problem("failing", f"codex: {e.strerror}") from None
        return self.client

    def read(self):
        with self.lock:
            client = self._ensure()
            account = client.request("account/read", {"refreshToken": False}).get("account")
            if not account:
                raise Problem("signedOut", text.CODEX_OUT)
            if account.get("type") != "chatgpt":
                raise Problem("apiKey", text.CODEX_KEY)
            answer = client.request("account/rateLimits/read")
            limits = (answer.get("rateLimitsByLimitId") or {}).get("codex") or answer.get("rateLimits")
            if not limits:
                raise Problem("failing", text.CODEX_EMPTY)
            self.account, self.limits = account, limits
            found = models.parse_codex(limits, account, time.time())
            if not found.windows:
                raise Problem("failing", text.CODEX_EMPTY)
            return found

    def start_login(self):
        with self.lock:
            url = self._ensure().request("account/login/start", {"type": "chatgpt"}).get("authUrl")
        if not isinstance(url, str) or not url.startswith("https://"):
            raise Problem("failing", "No sign-in URL returned")
        return url

    def _note(self, method, params):
        if method == "account/rateLimits/updated":
            update, base = params.get("rateLimits"), self.limits
            # Without a full read to merge onto, a sparse update would show
            # partial data.
            if not isinstance(update, dict) or not base:
                return
            if update.get("limitId") and base.get("limitId") and update["limitId"] != base["limitId"]:
                return
            self.limits = {**base, **{k: v for k, v in update.items() if v is not None}}
            found = models.parse_codex(self.limits, self.account, time.time())
            if found.windows and self.push:
                self.push(found)
        elif method == "account/updated" and self.changed:
            self.changed()
        elif method == "account/login/completed" and self.login_done:
            self.login_done(bool(params.get("success")), params.get("error"))


# The version for Windows has its own file: a release for the Mac alone is no
# news here. The Mac app installs new versions by itself; here it only says
# that there is one. Keep windows/latest.json and VERSION the same.
MANIFEST = "https://raw.githubusercontent.com/LarryMooon/howmuchusage/main/windows/latest.json"
RELEASES = "https://github.com/LarryMooon/howmuchusage/releases/latest"


def latest_version():
    """None while nothing has been published there."""
    status, data, _ = _http(MANIFEST, {})
    if status == 404:
        return None
    try:
        version = json.loads(data)["version"] if status == 200 else None
        if version and all(p.isdigit() for p in version.split(".")):
            return version
    except (ValueError, KeyError, TypeError, AttributeError):
        pass
    raise Problem("failing", f"HTTP {status}")


def is_newer(a, b): return [int(x) for x in a.split(".")] > [int(x) for x in b.split(".")]
