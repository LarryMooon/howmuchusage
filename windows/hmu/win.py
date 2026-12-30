"""What only Windows can tell: the taskbar, the pointer, whether anyone looks."""
import ctypes
import winreg
from ctypes import wintypes

from PySide6.QtCore import QObject, QPoint, QPointF, QRect, QRectF, QTimer
from PySide6.QtGui import QCursor, QGuiApplication

user, kernel = ctypes.WinDLL("user32"), ctypes.WinDLL("kernel32")
H = wintypes.HWND
for _name, _res, _args in (
        ("FindWindowW", H, (wintypes.LPCWSTR, wintypes.LPCWSTR)), ("FindWindowExW", H, (H, H, wintypes.LPCWSTR, wintypes.LPCWSTR)),
        ("GetWindowRect", wintypes.BOOL, (H, ctypes.POINTER(wintypes.RECT))), ("GetForegroundWindow", H, ()),
        ("GetClassNameW", ctypes.c_int, (H, wintypes.LPWSTR, ctypes.c_int)), ("IsWindowVisible", wintypes.BOOL, (H,)),
        ("SetWindowPos", wintypes.BOOL, (H, H) + (ctypes.c_int,) * 4 + (wintypes.UINT,)), ("GetAsyncKeyState", ctypes.c_short, (ctypes.c_int,)),
        ("GetWindowThreadProcessId", wintypes.DWORD, (H, ctypes.POINTER(wintypes.DWORD))),
        ("MonitorFromWindow", wintypes.HMONITOR, (H, wintypes.DWORD)), ("OpenInputDesktop", wintypes.HANDLE, (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)),
        ("CloseDesktop", wintypes.BOOL, (wintypes.HANDLE,))):
    _f = getattr(user, _name)
    _f.restype, _f.argtypes = _res, _args


def light(system=False):
    """The theme of apps, or of the taskbar."""
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize") as k:
            return bool(winreg.QueryValueEx(k, "SystemUsesLightTheme" if system else "AppsUseLightTheme")[0])
    except OSError:
        return True


def still():
    """Windows' own "animation effects" switch is off."""
    on = wintypes.BOOL(True)
    user.SystemParametersInfoW(0x1042, 0, ctypes.byref(on), 0)
    return not on.value


def _rect(hwnd):
    r = wintypes.RECT()
    return QRect(r.left, r.top, r.right - r.left, r.bottom - r.top) if hwnd and user.GetWindowRect(hwnd, ctypes.byref(r)) else None


def _class(hwnd):
    name = ctypes.create_unicode_buffer(64)
    user.GetClassNameW(hwnd, name, 64)
    return name.value


def _logical(rect):
    """Pixels to Qt's points: each screen keeps its corner and scales from it."""
    for s in QGuiApplication.screens():
        g, k = s.geometry(), s.devicePixelRatio()
        if QRectF(g.x(), g.y(), g.width() * k, g.height() * k).contains(QPointF(rect.center())):
            return QRectF(g.x() + (rect.x() - g.x()) / k, g.y() + (rect.y() - g.y()) / k, rect.width() / k, rect.height() / k), s
    return None, None


def taskbar():
    """(taskbar, left edge of the notification area, screen) in points; None
    while there is no horizontal taskbar in sight."""
    bar = user.FindWindowW("Shell_TrayWnd", None)
    rect = _rect(bar)
    if not rect or rect.width() < rect.height() or not user.IsWindowVisible(bar):
        return None
    area, screen = _logical(rect)
    if not screen:
        return None
    seen = area.intersected(QRectF(screen.geometry()))
    if seen.height() < area.height() - 4:  # hides itself and is away
        return None
    tray = _rect(user.FindWindowExW(bar, None, "TrayNotifyWnd", None))
    left = area.x() + (tray.x() - rect.x()) / screen.devicePixelRatio() if tray and tray.width() > 0 else area.right() - 160
    return area, left, screen


def fullscreen_over_taskbar():
    front = user.GetForegroundWindow()
    if not front or _class(front) in ("Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "XamlExplorerHostIslandWindow"):
        return False
    bar = user.FindWindowW("Shell_TrayWnd", None)
    if user.MonitorFromWindow(front, 2) != user.MonitorFromWindow(bar, 2):
        return False
    a, b = _rect(front), _rect(bar)
    return bool(a and b and a.contains(b) and a.y() <= b.y() - 100)


def raise_window(widget):
    """On top again, without taking the keyboard."""
    user.SetWindowPos(int(widget.winId()), H(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010 | 0x0200)


def front_is_ours():
    pid = wintypes.DWORD()
    front = user.GetForegroundWindow()
    if front:
        user.GetWindowThreadProcessId(front, ctypes.byref(pid))
    return not front or pid.value == kernel.GetCurrentProcessId()


class _LastInput(ctypes.Structure):
    _fields_ = [("size", wintypes.UINT), ("time", wintypes.DWORD)]


PATIENCE = 600


def nobody_there():
    """No keyboard or mouse for ten minutes, or the PC is locked."""
    info = _LastInput(8, 0)
    user.GetLastInputInfo(ctypes.byref(info))
    if (kernel.GetTickCount() - info.time) % 2 ** 32 > PATIENCE * 1000:
        return True
    desktop = user.OpenInputDesktop(0, False, 0x0001)
    if not desktop:
        return True
    user.CloseDesktop(desktop)
    return False


_SWAPPED = bool(user.GetSystemMetrics(23))


def buttons():
    """(left, any other) mouse button is down, wherever the pointer is."""
    first, second = user.GetAsyncKeyState(1) < 0, user.GetAsyncKeyState(2) < 0
    return (second, first) if _SWAPPED else (first, second or user.GetAsyncKeyState(4) < 0)


def pointer(): return QPointF(QCursor.pos()), buttons()[0]


class Follow(QObject):
    """Follows the pointer until the button is let go. It asks for the
    pointer's place, so the window a drag began in may close meanwhile."""
    now = None

    def __init__(self, threshold, begin, move, end, at=None):
        super().__init__()
        self.start, self.threshold, self.begin, self.move, self.end = at or pointer()[0], threshold, begin, move, end
        self.moving = False
        Follow.now = self
        self.timer = QTimer(self, interval=8, timeout=self._look)
        self.timer.start()
        if threshold <= 0:
            self._begin()

    def _begin(self):
        self.moving = True
        self.begin(self.start)

    def _look(self):
        at, down = pointer()
        if not self.moving and (at - self.start).manhattanLength() > self.threshold:
            self._begin()
        if self.moving:
            self.move(at)
        if not down:
            self.timer.stop()
            Follow.now = None
            self.end(self.moving)
            self.deleteLater()


def screen_at(point):
    p = QPoint(round(point.x()), round(point.y()))
    return QGuiApplication.screenAt(p) or min(QGuiApplication.screens(), key=lambda s: (QPointF(s.geometry().center()) - QPointF(p)).manhattanLength())


def on_taskbar(point):
    """In the strip a taskbar takes from the screen the point is on."""
    s = QGuiApplication.screenAt(QPoint(round(point.x()), round(point.y())))
    if not s:
        return False
    full, free = s.geometry(), s.availableGeometry()
    return full != free and not free.adjusted(2, 2, -2, -2).contains(QPoint(round(point.x()), round(point.y())))
