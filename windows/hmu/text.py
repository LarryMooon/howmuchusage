"""Wording, from UIText and HouseWords. Korean on a Korean Windows, else English."""
import ctypes
import re
import time

try:
    KOREAN = ctypes.windll.kernel32.GetUserDefaultUILanguage() & 0x3FF == 0x12
except AttributeError:
    KOREAN = False
DAYS = "월화수목금토일"


def t(ko, en): return ko if KOREAN else en


def service(p): return {"claude": "Claude", "codex": t("코덱스", "Codex"), "antigravity": "Antigravity"}[p]


def window_label(label):
    if not KOREAN: return label
    return {"5h": "5시간", "1w": "주간"}.get(label) or label.replace("d", "일")


def duration(seconds):
    s = max(0, int(seconds))
    d, h, m = s // 86400, s % 86400 // 3600, s % 3600 // 60
    if d: return t(f"{d}일 {h}시간", f"{d}d {h}h")
    if h: return t(f"{h}시간 {m}분", f"{h}h {m}m")
    return t(f"{m}분", f"{m}m") if m else t("1분 안", "<1m")


def age(since, now):
    s = int(now - since)
    if s < 60: return t("방금", "just now")
    if s < 3600: return t(f"{s // 60}분 전", f"{s // 60}m ago")
    if s < 86400: return t(f"{s // 3600}시간 전", f"{s // 3600}h ago")
    return t(f"{s // 86400}일 전", f"{s // 86400}d ago")


def reset_time(at, now):
    """"18:40" today, weekday and time within a week, date later."""
    a, n = time.localtime(at), time.localtime(now)
    clock = time.strftime("%H:%M", a)
    if a[:3] == n[:3]: return clock
    if at - now < 7 * 86400: return f"{DAYS[a.tm_wday] if KOREAN else ('Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun')[a.tm_wday]} {clock}"
    return t(f"{a.tm_mon}. {a.tm_mday}.", f"{a.tm_mon}/{a.tm_mday}")


STYLES = {"silhouette": t("실루엣", "Silhouette"), "line": t("한 줄 그림", "Line art"), "pals": t("픽셀 친구", "Pixel pals"), "bars": t("막대", "Bars")}
RUNNERS = {"cat": t("고양이", "Cat"), "puppy": t("강아지", "Puppy"), "bunny": t("토끼", "Bunny"), "fox": t("여우", "Fox")}
PALS = {"fox": t("여우", "Fox"), "cat": t("길쭉 고양이", "Long cat"), "whale": t("고래", "Whale"), "snail": t("달팽이", "Snail")}


def activity(level): return (("쉬는 중", "일하는 중", "바쁨") if KOREAN else ("resting", "working", "busy"))[max(0, min(2, level))]


NOT_CONNECTED = "Connect to read your Claude plan usage (all devices)."
SIGNED_OUT = "Claude Code is signed out (no login, or it expired). Run `claude` and /login once."
EXPIRED = "Claude Code login expired. Open Claude Code once to renew it; this app picks it up automatically."
REFRESH_REJECTED = "Claude login could not be renewed (signed out or revoked). Run `claude` and /login once."
UNAUTHORIZED = "Claude rejected the stored login. Run `claude` and /login again."
LIMITED = "Claude's usage server is limiting requests for this login. Showing the last value; it retries automatically."
UNREADABLE = "Claude Code's saved login can't be read (it may be damaged). Run `claude` and /login once."
FORMAT = "Claude's usage response changed format. This app needs an update; showing the last value."
RENEWAL = "Claude's login renewal answer was not understood; the login was not changed."
FORBIDDEN = "This Claude login cannot read usage (403). Use a normal `claude` /login, not a setup token."
UPDATE_ODD = "The update was not what was announced; nothing was changed."
UPDATE_BROKEN = "The new version did not start on this PC; this one was kept."
UPDATE_STUCK = "It could not be put in; a file may be in use. Press Update to try again."
UPDATE_FOLDER = "The app's folder can't be changed. Get the new version by hand."
UPDATE_CHECKOUT = "This is a git folder with work of its own. Update it with git pull."
NO_CLAUDE = "Signing in needs Claude Code, which is not on this PC. Install it, sign in once, then press Retry."
NO_CODEX = "Codex CLI not found in the usual places. Install it (npm install -g @openai/codex) or locate it."
CODEX_OUT = "Sign in with ChatGPT to show Codex usage."
CODEX_KEY = "Codex is signed in with an API key; plan limits need a ChatGPT sign-in."
CODEX_EMPTY = "Codex returned no usage windows yet."
NO_AGY = "Antigravity CLI (agy) has not run on this PC yet."
AGY_OUT = "Connect to get the limits from the Antigravity CLI while you use it."
AGY_EMPTY = "Connected. Use the Antigravity CLI once and its limits appear."

_MESSAGES = {
    NO_AGY: "이 PC에서 Antigravity CLI(agy)를 쓴 적이 없어요.",
    AGY_OUT: "연결하면 Antigravity CLI를 쓸 때 사용량을 받아와요.",
    AGY_EMPTY: "연결됐어요. Antigravity CLI(agy)를 한 번 쓰면 사용량이 나와요.",
    NOT_CONNECTED: "연결하면 모든 기기의 Claude 요금제 사용량을 보여줘요.",
    SIGNED_OUT: "Claude Code가 로그아웃 상태예요. 터미널에서 `claude` 실행 후 /login을 한 번 해 주세요.",
    EXPIRED: "Claude Code 로그인이 만료됐어요. Claude Code를 한 번 열면 자동으로 이어져요.",
    REFRESH_REJECTED: "Claude 로그인을 갱신하지 못했어요. `claude` 실행 후 /login을 한 번 해 주세요.",
    UNAUTHORIZED: "Claude가 저장된 로그인을 거부했어요. `claude` 실행 후 /login을 다시 해 주세요.",
    LIMITED: "Claude 사용량 서버가 요청을 제한하고 있어요. 저장된 값을 보여주고 자동으로 다시 시도해요.",
    UNREADABLE: "Claude Code의 저장된 로그인을 읽을 수 없어요. `claude` 실행 후 /login을 한 번 해 주세요.",
    FORMAT: "Claude 사용량 응답 형식이 바뀌었어요. 앱 업데이트가 필요해요. 저장된 값을 보여줘요.",
    RENEWAL: "Claude 로그인 갱신 응답을 이해하지 못했어요. 로그인은 그대로예요.",
    FORBIDDEN: "이 Claude 로그인으로는 사용량을 읽을 수 없어요(403). 설정 토큰 말고 `claude`에서 /login 해 주세요.",
    UPDATE_ODD: "받은 파일이 알려진 것과 달라서 바꾸지 않았어요.",
    UPDATE_BROKEN: "새 버전이 이 PC에서 켜지지 않아 지금 버전을 그대로 써요.",
    UPDATE_STUCK: "바꾸지 못했어요. 파일이 쓰이는 중일 수 있어요. 업데이트를 눌러 다시 해 보세요.",
    UPDATE_FOLDER: "앱 폴더를 바꿀 수 없어요. 새 버전을 직접 받아 주세요.",
    UPDATE_CHECKOUT: "작업 중인 git 폴더라 그대로 뒀어요. git pull로 업데이트해 주세요.",
    NO_CLAUDE: "로그인하려면 Claude Code가 필요한데 이 PC에 없어요. 설치하고 한 번 로그인한 뒤 ‘다시 시도’를 눌러 주세요.",
    NO_CODEX: "Codex CLI를 찾지 못했어요. 설치(npm install -g @openai/codex)하거나 위치를 지정해 주세요.",
    CODEX_OUT: "Codex 사용량을 보려면 ChatGPT로 로그인해 주세요.",
    CODEX_KEY: "Codex가 API 키로 로그인돼 있어요. 요금제 한도를 보려면 ChatGPT로 로그인해 주세요.",
    CODEX_EMPTY: "Codex가 아직 사용량을 주지 않았어요.",
    "Reading Claude Code login…": "Claude Code 로그인 읽는 중…",
    "Starting ChatGPT sign-in…": "ChatGPT 로그인 시작하는 중…",
    "Finish signing in in your browser…": "브라우저에서 로그인을 마쳐 주세요…",
    "Signed in. Loading usage…": "로그인됨. 사용량 불러오는 중…",
    "Sign-in did not complete.": "로그인을 마치지 못했어요.",
}


def message(english):
    """Korean for the app's own messages; anything else is shown as it came."""
    if not KOREAN: return english
    if english.startswith("Network error: "): return "네트워크 오류: " + english[15:]
    m = re.match(r"Claude usage request failed \((HTTP \d+)\)", english)
    return f"Claude 사용량 요청 실패 ({m[1]})" if m else _MESSAGES.get(english, english)


def short(text, limit): return text[:limit - 1].strip() + "…" if len(text) > limit else text


def babies(kind, n):
    ko = {"cat": "아깽이", "puppy": "꼬물이", "bunny": "아기 토끼", "fox": "아기 여우"}[kind]
    en = {"cat": ("kitten", "kittens"), "puppy": ("puppy", "puppies"), "bunny": ("baby bunny", "baby bunnies"), "fox": ("fox cub", "fox cubs")}[kind]
    return t(f"{ko} {n}마리", f"{n} {en[n != 1]}")


def tag(label):
    """Title and detail of a name tag. A kitten is named after its errand."""
    if label.is_kitten: return label.detail, label.name
    parts = [label.detail] if label.detail and label.detail != label.name else []
    parts.append({"working": babies(label.kind, label.kittens) if label.kittens else t("일하는 중", "Working"),
                  "waiting": t("답을 기다려요", "Waiting for you"), "resting": t("쉬는 중", "Resting")}[label.state])
    return label.name, " · ".join(parts)


HOUSE_HINT = t("이 PC에서 돌아가는 세션이 고양이로 살아요. 고양이를 누르면 쓰다듬고, 바닥을 누르면 레이저를 쫓아와요.",
               "Sessions on this PC live here as cats. Click a cat to pet it, or the floor for a laser to chase.")
