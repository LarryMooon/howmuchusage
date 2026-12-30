"""Howmuchusage 윈도우판: 클로드 사용량을 항상 위에 뜨는 작은 창으로 보여준다.

원작: Howmuchusage by LarryMooon (MIT) https://github.com/LarryMooon/howmuchusage
이 윈도우판은 원작의 캐릭터와 표시 방식을 옮긴 것이다. 저작권 표시는 LICENSE 참고.

클로드 코드의 로그인(~/.claude/.credentials.json)을 읽기만 하고, 토큰은 api.anthropic.com 에만 보낸다.
"""
import ctypes
import json
import os
import sys
import threading
import time
import tkinter as tk
import tkinter.font as tkfont
import urllib.error
import urllib.request
import webbrowser
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from pals import KINDS, Pal  # noqa: E402

try:
    from PIL import ImageTk
    import runners
except ImportError:  # Pillow 가 없으면 픽셀 캐릭터만
    runners = None

AUTHOR, SOURCE = "LarryMooon", "https://github.com/LarryMooon/howmuchusage"
URL = "https://api.anthropic.com/api/oauth/usage"
CLAUDE_DIR = Path.home() / ".claude"
CONFIG = Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "Howmuchusage" / "config.json"
BG, LINE, TEXT, DIM, TRACK = "#232428", "#3A3B40", "#F2F2F3", "#9A9BA1", "#3C3D42"
GOOD, WARN, BAD, STALE = "#6BDB70", "#F0C020", "#F0524F", "#85868C"
STALE_AFTER = 15 * 60
WIDTH = 300
MAX_AGENTS = 3  # 접었을 때 보이는 수
TOOLS = {"Read": "파일 읽는 중", "Grep": "찾는 중", "Glob": "찾는 중", "Edit": "고치는 중", "Write": "쓰는 중",
         "NotebookEdit": "고치는 중", "Bash": "명령 실행 중", "PowerShell": "명령 실행 중", "WebSearch": "웹 검색 중",
         "WebFetch": "웹 읽는 중", "Agent": "일 나누는 중"}


class Problem(Exception):
    def __init__(self, text, wait=60):
        super().__init__(text)
        self.wait = wait


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):  # 토큰이 다른 주소로 따라가지 않게
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def fetch():
    try:
        login = json.loads((CLAUDE_DIR / ".credentials.json").read_text("utf-8"))["claudeAiOauth"]
        token = login["accessToken"]
    except (OSError, ValueError, KeyError):
        token = None
    if not token:
        raise Problem("클로드 코드에 로그인해 주세요 (/login)")
    if login.get("expiresAt", 0) / 1000 < time.time():
        raise Problem("로그인 만료 · 클로드 코드를 한 번 열어 주세요", 30)
    request = urllib.request.Request(URL, headers={
        "Authorization": "Bearer " + token, "anthropic-beta": "oauth-2025-04-20",
        "Accept": "application/json", "User-Agent": "Howmuchusage-Windows/1.0"})
    try:
        with OPENER.open(request, timeout=20) as response:
            data = json.load(response)
    except urllib.error.HTTPError as error:
        if error.code == 429:
            try:
                wait = float(error.headers.get("Retry-After") or 0)
            except ValueError:
                wait = 0
            raise Problem("서버가 조회를 잠시 제한함 · 자동 재시도", max(300, wait))
        if error.code == 401:
            raise Problem("로그인이 거부됨 · 클로드 코드에서 /login")
        raise Problem(f"조회 실패 (HTTP {error.code})", 120)
    except (OSError, ValueError):
        raise Problem("인터넷 연결을 확인해 주세요")
    return (login.get("subscriptionType") or "").capitalize(), parse(data)


def parse(data):
    """[(종류, 이름, 사용 %, 초기화 시각)]"""
    rows = []
    for item in data.get("limits") or []:
        kind = item.get("kind")
        if kind == "session":
            label = "5시간"
        elif kind == "weekly_all":
            label = "주간"
        elif kind == "weekly_scoped":
            label = (((item.get("scope") or {}).get("model") or {}).get("display_name")) or "모델별"
        else:
            continue
        rows.append((kind, label, item.get("percent"), item.get("resets_at")))
    have = {row[0] for row in rows}
    for key, kind, label in (("five_hour", "session", "5시간"), ("seven_day", "weekly_all", "주간")):
        if kind not in have and data.get(key):
            rows.append((kind, label, data[key].get("utilization"), data[key].get("resets_at")))
    rows = [(k, l, float(p), datetime.fromisoformat(r).timestamp() if r else None)
            for k, l, p, r in rows if p is not None]
    if not rows:
        raise Problem("응답 형식이 바뀌어 읽지 못했습니다", 600)
    return sorted(rows, key=lambda r: ("session", "weekly_all", "weekly_scoped").index(r[0]))


def newest_log():
    """클로드 코드 대화 기록의 마지막 수정 시각 (내용은 읽지 않음)."""
    latest = 0.0
    for folder, _, files in os.walk(CLAUDE_DIR / "projects"):
        for name in files:
            if name.endswith(".jsonl"):
                try:
                    latest = max(latest, os.stat(os.path.join(folder, name)).st_mtime)
                except OSError:
                    pass
    return latest


def alive(pid):
    kernel = ctypes.windll.kernel32
    kernel.OpenProcess.restype = ctypes.c_void_p
    handle = kernel.OpenProcess(0x1000, False, int(pid))
    if not handle:
        return False
    code = ctypes.c_ulong()
    kernel.GetExitCodeProcess(ctypes.c_void_p(handle), ctypes.byref(code))
    kernel.CloseHandle(ctypes.c_void_p(handle))
    return code.value == 259


def doing(log):
    """기록 끝부분에서 마지막 도구 이름만 뽑는다. 도구가 끝났으면 생각하는 중."""
    with open(log, "rb") as file:
        size = file.seek(0, 2)
        file.seek(max(0, size - 262144))
        lines = file.read().split(b"\n")
    for line in reversed(lines):
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        if entry.get("type") == "user":
            return "생각하는 중"
        if entry.get("type") == "assistant":
            for block in reversed((entry.get("message") or {}).get("content") or []):
                if isinstance(block, dict) and block.get("type") == "tool_use":
                    return TOOLS.get(block.get("name"), "도구 쓰는 중")
            return "생각하는 중"
    return "일하는 중"


def working_agents():
    """[(id, 하는 일, 지금 동작, 시작 시각)] 열려 있는 세션에서 아직 끝나지 않은 서브에이전트."""
    found = []
    for path in (CLAUDE_DIR / "sessions").glob("*.json"):
        try:
            session = json.loads(path.read_text("utf-8"))
            if not alive(session["pid"]):
                continue
            metas = list((CLAUDE_DIR / "projects").glob(f"*/{session['sessionId']}/subagents/**/*.meta.json"))
        except (OSError, ValueError, KeyError, TypeError):
            continue
        for meta in metas:
            log = meta.with_name(meta.name[:-len(".meta.json")] + ".jsonl")
            try:
                stat = log.stat()
                if time.time() - stat.st_mtime > 1800:  # 중단되어 남은 기록
                    continue
                info = json.loads(meta.read_text("utf-8"))
                if info.get("finished"):
                    continue
                name = info.get("description") or info.get("agentType") or "서브에이전트"
                found.append((log.stem, name, doing(log), getattr(stat, "st_birthtime", stat.st_ctime)))
            except (OSError, ValueError):
                continue
    return sorted(found, key=lambda a: a[3])


class Feed:
    """뒤에서 사용량과 활동을 확인한다."""

    def __init__(self):
        self.plan, self.rows, self.at, self.problem = "", [], 0.0, None
        self.log_at = 0.0
        self.agents = []
        self.blocked_until = 0.0
        self.wake = threading.Event()
        threading.Thread(target=self.poll, daemon=True).start()
        threading.Thread(target=self.watch, daemon=True).start()

    def refresh(self):
        if time.time() > max(self.blocked_until, self.at + 15):
            self.wake.set()

    def watch(self):
        while True:
            try:
                self.log_at = newest_log()
                self.agents = working_agents()
            except Exception:  # 기록 형식이 달라져도 사용량 표시는 계속
                self.agents = []
            time.sleep(3)

    def poll(self):
        while True:
            try:
                self.plan, self.rows = fetch()
                self.at, self.problem = time.time(), None
                wait = 180 if time.time() - self.log_at < 300 else 300
                for *_, reset in self.rows:  # 초기화 직후 바로 다시 확인
                    if reset and reset > self.at:
                        wait = min(wait, reset - self.at + 5)
            except Problem as error:
                self.problem, wait = str(error), error.wait
                if wait >= 300:
                    self.blocked_until = time.time() + wait
            except Exception as error:
                self.problem, wait = f"오류: {type(error).__name__}", 300
            self.wake.wait(max(15, wait))
            self.wake.clear()


def reset_text(stamp, now):
    if not stamp:
        return ""
    left = int(stamp - now)
    if left <= 0:
        return "초기화됨"
    days, hours, minutes = left // 86400, left % 86400 // 3600, left % 3600 // 60
    if days:
        return f"{days}일 {hours}시간 후"
    return f"{hours}시간 {minutes}분 후" if hours else f"{max(1, minutes)}분 후"


class Widget:
    def __init__(self):
        self.root = root = tk.Tk()
        root.title("Howmuchusage")
        root.overrideredirect(True)
        root.attributes("-topmost", True)
        self.k = root.winfo_fpixels("1i") / 96
        try:
            self.config = json.loads(CONFIG.read_text("utf-8"))
        except (OSError, ValueError):
            self.config = {}
        if self.config.get("pal") not in KINDS:
            self.config["pal"] = KINDS[0]
        if runners and self.config.get("runner") not in runners.KINDS:
            self.config["runner"] = runners.KINDS[0]
        self.style = tk.StringVar(value="line" if runners and self.config.get("style") == "line" else "pixel")
        self.canvas = tk.Canvas(root, bg=BG, highlightthickness=1, highlightbackground=LINE)
        self.canvas.pack(fill="both", expand=True)
        self.feed = Feed()
        self.tick = 0
        self.size = None
        self.pressed = False
        self.fonts = {}
        self.scroll, self.agents_y, self.credit_y = 0, None, 0
        self.menu = menu = tk.Menu(root, tearoff=0)
        menu.add_command(label="지금 새로고침", command=self.feed.refresh)
        menu.add_command(label="캐릭터 바꾸기", command=self.next_pal)
        looks = tk.Menu(menu, tearoff=0)
        looks.add_radiobutton(label="픽셀", value="pixel", variable=self.style, command=self.set_style)
        looks.add_radiobutton(label="라인아트", value="line", variable=self.style, command=self.set_style,
                              state="normal" if runners else "disabled")
        menu.add_cascade(label="그림 스타일", menu=looks)
        menu.add_command(label="공식 사용량 페이지", command=lambda: webbrowser.open("https://claude.ai/settings/usage"))
        menu.add_command(label=f"원작자: {AUTHOR} (GitHub)", command=lambda: webbrowser.open(SOURCE))
        menu.add_separator()
        menu.add_command(label="끄기", command=root.destroy)
        self.canvas.bind("<Button-3>", lambda e: menu.tk_popup(e.x_root, e.y_root))
        self.canvas.bind("<ButtonPress-1>", self.press)
        self.canvas.bind("<B1-Motion>", self.drag)
        self.canvas.bind("<ButtonRelease-1>", self.release)
        self.canvas.bind("<MouseWheel>", self.wheel)
        self.canvas.bind("<Motion>", self.hover)
        self.draw()

    # 옮기기와 누르기
    def press(self, e):
        self.start = (e.x_root, e.y_root, self.root.winfo_x(), self.root.winfo_y())
        self.moved, self.pressed = False, True

    def drag(self, e):
        x, y, left, top = self.start
        if self.moved or abs(e.x_root - x) + abs(e.y_root - y) > 5:
            self.moved = True
            self.root.geometry(f"+{left + e.x_root - x}+{top + e.y_root - y}")

    def release(self, e):
        x, y = e.x / self.k, e.y / self.k
        self.pressed = False
        if self.moved:
            self.config.update(x=self.root.winfo_x(), y=self.root.winfo_y(), h=self.size[1])
            self.save()
        elif x > WIDTH - 30 and y < 30:
            self.root.destroy()
        elif x < 100 and y < 62:
            self.next_pal()
        elif self.on_credit(x, y):
            webbrowser.open(SOURCE)
        elif self.agents_y is not None and y > self.agents_y:
            self.config["open"] = not self.config.get("open")
            self.scroll = 0
            self.save()

    def on_credit(self, x, y):
        return x > WIDTH - 110 and abs(y - self.credit_y) < 10

    def hover(self, e):
        self.canvas.config(cursor="hand2" if self.on_credit(e.x / self.k, e.y / self.k) else "")

    def wheel(self, e):
        self.scroll -= 1 if e.delta > 0 else -1  # 범위는 그릴 때 맞춘다

    def next_pal(self):
        key, kinds = ("runner", runners.KINDS) if self.style.get() == "line" else ("pal", KINDS)
        self.config[key] = kinds[(kinds.index(self.config[key]) + 1) % len(kinds)]
        self.save()

    def set_style(self):
        self.config["style"] = self.style.get()
        self.save()

    def save(self):
        try:
            CONFIG.parent.mkdir(parents=True, exist_ok=True)
            CONFIG.write_text(json.dumps(self.config), "utf-8")
        except OSError:
            pass

    def work_area(self):
        """창이 있는 모니터에서 작업 표시줄을 뺀 영역."""
        user = ctypes.windll.user32
        user.MonitorFromWindow.restype = ctypes.c_void_p
        info = (ctypes.c_long * 10)(40)
        user.GetMonitorInfoW(ctypes.c_void_p(user.MonitorFromWindow(self.root.winfo_id(), 2)), info)
        return info[5], info[6], info[7], info[8]

    def place(self, height):
        w, h = round(WIDTH * self.k), round(height * self.k)
        if self.size == (w, h) or self.pressed:
            return
        first, old = self.size is None, self.size
        self.size = (w, h)
        if first:
            user = ctypes.windll.user32
            x, y = self.config.get("x"), self.config.get("y")
            old = (w, self.config.get("h", h))
            left, top = user.GetSystemMetrics(76), user.GetSystemMetrics(77)
            right, bottom = left + user.GetSystemMetrics(78), top + user.GetSystemMetrics(79)
            if x is None or y is None or not (left <= x <= right - w and top <= y <= bottom - 40):
                area = (ctypes.c_long * 4)()
                user.SystemParametersInfoW(48, 0, area, 0)
                x, y = area[2] - w - round(12 * self.k), area[3] - h - round(12 * self.k)
                old = (w, h)
            self.root.geometry(f"{w}x{old[1]}+{x}+{y}")
            self.root.update_idletasks()
        else:
            x, y = self.root.winfo_x(), self.root.winfo_y()
        _, top, _, bottom = self.work_area()
        if y + old[1] / 2 > (top + bottom) / 2:  # 화면 아래쪽에 있으면 위로 늘어난다
            y += old[1] - h
        self.root.geometry(f"{w}x{h}+{x}+{y}")

    def fit(self, text, size, width):
        """너비를 넘는 글은 …로 줄인다."""
        font = self.fonts.setdefault(size, tkfont.Font(family="Malgun Gothic", size=-round(size * self.k)))
        if font.measure(text) <= width * self.k:
            return text
        while text and font.measure(text + "…") > width * self.k:
            text = text[:-1]
        return text.rstrip() + "…"

    def runner(self, x, y, scale, *args, **options):
        image = ImageTk.PhotoImage(runners.draw(*args, scale * self.k, BG, **options), master=self.root)
        self.images.append(image)  # 화면에 있는 동안 지워지지 않게
        self.canvas.create_image(round(x * self.k), round(y * self.k), image=image, anchor="nw")

    def pixels(self, x, y, scale, pal):
        p, x, y = scale * self.k, x * self.k, y * self.k
        for a, b, w, h, color in pal.draw(self.config["pal"]):
            self.canvas.create_rectangle(round(x + a * p), round(y + b * p), round(x + (a + w) * p),
                                         round(y + (b + h) * p), fill=color, width=0)

    # 그리기
    def text(self, x, y, text, size=12, color=TEXT, anchor="w", bold=False):
        self.canvas.create_text(x * self.k, y * self.k, text=text, fill=color, anchor=anchor,
                                font=("Malgun Gothic", -round(size * self.k), "bold" if bold else "normal"))

    def rect(self, x, y, w, h, color):
        self.canvas.create_rectangle(round(x * self.k), round(y * self.k), round((x + w) * self.k),
                                     round((y + h) * self.k), fill=color, width=0)

    def draw(self):
        now, feed, c = time.time(), self.feed, self.canvas
        rows = list(feed.rows)
        stale = now - feed.at > STALE_AFTER
        left = {}
        for kind, _, used, reset in rows:
            if kind != "weekly_scoped":
                left[kind] = None if reset and reset <= now else max(0, round(100 - used))
        idle = now - feed.log_at
        activity = 2 if idle < 10 else 1 if idle < 60 else 0
        sleeping = 0 in left.values()
        waiting = all(v is None for v in left.values())
        agents = list(feed.agents)
        opened = bool(self.config.get("open"))
        base, row = 76 + 26 * max(1, len(rows)) + 22, 40 if opened else 24
        limit = MAX_AGENTS
        if opened:  # 화면에 다 안 들어가면 휠로 넘긴다
            _, top, _, bottom = self.work_area()
            limit = max(3, int(((bottom - top) / self.k - base - 80) // row))
        self.scroll = max(0, min(self.scroll, len(agents) - limit)) if opened else 0
        shown = agents[self.scroll:self.scroll + limit]
        if agents:
            activity = 2
        blinking = self.tick % 23 == 0
        line = self.style.get() == "line"

        height = base
        if agents:
            height += 34 + row * len(shown) + (18 if len(agents) > len(shown) else 0)
        self.place(height)
        c.delete("all")
        self.images = []
        session, weekly = left.get("session"), left.get("weekly_all")
        if line:
            move, step = runners.pose(self.tick, activity, sleeping)
            self.runner(14, 7, 2, self.config["runner"], move, step, session, weekly, waiting=waiting, blinking=blinking)
        else:
            beats = 8 if sleeping else {0: 4, 1: 2, 2: 1}[activity]
            self.pixels(14, 12, 2, Pal(session, weekly, sleeping, waiting, activity, self.tick // beats, blinking))
        self.text(104, 24, "Claude", 16, bold=True)
        self.text(104, 44, "남은 사용량" + (f" · {feed.plan}" if feed.plan else ""), 11, DIM)
        self.text(WIDTH - 16, 16, "×", 16, DIM, "center")
        self.rect(14, 62, WIDTH - 28, 1, LINE)
        y = 80
        for kind, label, used, reset in rows:
            gone = bool(reset and reset <= now)
            n = max(0, round(100 - used))
            color = STALE if stale or gone else BAD if n <= 5 else WARN if n <= 10 else GOOD
            self.text(14, y, label, 12)
            self.rect(62, y - 3, 90, 6, TRACK)
            if not gone:
                self.rect(62, y - 3, 90 * n / 100, 6, color)
            self.text(198, y, "--" if gone else f"{'~' if stale else ''}{n}%", 13, color, "e", True)
            self.text(WIDTH - 14, y, reset_text(reset, now), 11, DIM, "e")
            y += 26
        if not rows:
            self.text(14, y, "불러오는 중…" if not feed.problem else "아직 값이 없습니다", 12, DIM)
            y += 26
        age = int(now - feed.at)
        if feed.problem:
            self.text(14, y, feed.problem, 10, WARN)
        elif rows:
            self.text(14, y, "● 방금 확인" if age < 60 else f"● {age // 60}분 전 확인", 10, DIM)
        self.agents_y = y + 12 if agents else None
        if agents:
            y += 20
            self.rect(14, y - 6, WIDTH - 28, 1, LINE)
            y += 8
            self.text(14, y, f"서브에이전트 {len(agents)}명 작업 중", 11, DIM)
            self.text(WIDTH - 14, y, "접기 ▴" if opened else "펼치기 ▾", 11, DIM, "e")
            y += 20
            for i, (_, name, action, start) in enumerate(shown, self.scroll):
                beat = self.tick + i * 3  # 발이 똑같이 움직이지 않게
                mid = y + 8 if opened else y
                if line:
                    move, step = runners.pose(beat, 1 if action == "생각하는 중" else 2, False)
                    kind = runners.KINDS[(runners.KINDS.index(self.config["runner"]) + i + 1) % len(runners.KINDS)]
                    self.runner(12, mid - 14, 0.9, kind, move, step, 100, None, ground=False)
                else:
                    self.pixels(14, mid - 9, 0.9, Pal(100, 100, activity=1, frame=beat // 2))
                minutes = int(now - start) // 60
                status = f"{action} · {f'{minutes}분' if minutes else '방금'}"
                if opened:
                    self.text(56, y, self.fit(name, 12, WIDTH - 70), 12)
                    self.text(56, y + 16, status, 10, DIM)
                else:
                    self.text(54, y, self.fit(name, 11, 112), 11)
                    self.text(WIDTH - 14, y, status, 10, DIM, "e")
                y += row
            if len(agents) > len(shown):
                more = f"{self.scroll + 1}–{self.scroll + len(shown)} / {len(agents)} · 휠로 넘기기" if opened \
                    else f"외 {len(agents) - len(shown)}명"
                self.text(56, y - 2, more, 10, DIM)
        self.credit_y = base - 18
        self.text(WIDTH - 14, self.credit_y, f"원작 {AUTHOR} ↗", 10, "#7DB7F0", "e")
        self.tick += 1
        self.root.after(200, self.draw)


if __name__ == "__main__":
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    mutex = kernel.CreateMutexW(None, False, "HowmuchusageWindows")
    if ctypes.get_last_error() == 183:  # 이미 떠 있음
        sys.exit()
    try:
        ctypes.windll.shcore.SetProcessDpiAwareness(1)
    except (AttributeError, OSError):
        pass
    Widget().root.mainloop()
