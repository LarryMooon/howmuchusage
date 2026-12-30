"""What stands on the taskbar, read through UI Automation, the interface screen
readers use. The widgets and the app buttons of Windows 11 are drawn inside one
window, so no window handle tells where they are. Plain ctypes: nothing to
install. Slow enough (some 10 ms, more when Explorer is busy) to be asked only
off the main thread."""
import ctypes
from ctypes import POINTER, byref, c_int, c_long, c_void_p, wintypes

TRUE_CONDITION, FIND_ALL, FROM_HANDLE = 21, 6, 6  # places in the interfaces' tables
DESCENDANTS, BUTTON = 4, 50000
WIDGETS, TRAY = "WidgetsButton", ("SystemTrayIcon", "NotifyItemIcon")


class _Guid(ctypes.Structure):
    _fields_ = [("a", wintypes.DWORD), ("b", wintypes.WORD), ("c", wintypes.WORD), ("d", ctypes.c_ubyte * 8)]

    def __init__(self, text):
        super().__init__()
        ctypes.windll.ole32.CLSIDFromString(ctypes.c_wchar_p(text), byref(self))


def _call(this, index, *args):
    """Method `index` of a COM object; raises OSError when it fails."""
    table = ctypes.cast(this, POINTER(POINTER(c_void_p))).contents
    kinds = [type(a) if isinstance(a, ctypes._SimpleCData) else c_void_p for a in args]
    result = ctypes.WINFUNCTYPE(c_long, c_void_p, *kinds)(table[index])(this, *args)
    if result < 0:
        raise OSError(f"UI Automation {index}: {result & 0xFFFFFFFF:#x}")


class _Objects(list):
    """Hands every object back at the end, whatever happened."""

    def new(self, this, index, *args):
        out = c_void_p()
        _call(this, index, *args, byref(out))
        if not out.value:
            raise OSError(f"UI Automation {index}: nothing")
        self.append(out)
        return out

    def release(self):
        while self:
            this = self.pop()
            table = ctypes.cast(this, POINTER(POINTER(c_void_p))).contents
            ctypes.WINFUNCTYPE(ctypes.c_ulong, c_void_p)(table[2])(this)


def _string(element, index):
    out = c_void_p()
    _call(element, index, byref(out))
    if not out.value:
        return ""
    try:
        return ctypes.wstring_at(out.value)
    finally:
        ctypes.windll.oleaut32.SysFreeString(out)


def taskbar_buttons(bar):
    """[(id, left, right)] of the buttons on that taskbar, in pixels. None when
    it is not the one of Windows 11 or does not answer."""
    ole = ctypes.windll.ole32
    started = ole.CoInitializeEx(None, 0)
    objects = _Objects()
    try:
        client = c_void_p()
        if ole.CoCreateInstance(byref(_Guid("{ff48dba4-60ef-4201-aa87-54103eef594e}")), None, 1,
                                byref(_Guid("{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")), byref(client)) < 0 or not client.value:
            return None
        objects.append(client)
        root = objects.new(client, FROM_HANDLE, c_void_p(bar))
        everything = objects.new(client, TRUE_CONDITION)
        found = objects.new(root, FIND_ALL, c_int(DESCENDANTS), everything)
        count, out, modern = c_int(), [], False
        _call(found, 3, byref(count))
        for i in range(count.value):
            try:
                e = objects.new(found, 4, c_int(i))
                kind, r, id = c_int(), wintypes.RECT(), _string(e, 29)
                modern = modern or id == "TaskbarFrame"
                _call(e, 21, byref(kind))
                if kind.value != BUTTON:
                    continue
                _call(e, 43, byref(r))
            except OSError:
                continue  # gone in the meantime
            if r.right > r.left and r.bottom > r.top:
                out.append((id, r.left, r.right))
        return out if modern else None
    except OSError:
        return None
    finally:
        objects.release()
        if started >= 0:
            ole.CoUninitialize()
