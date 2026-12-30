"""Howmuchusage for Windows: how much of Claude and Codex is left.

A port of LarryMooon's Mac app, https://github.com/LarryMooon/howmuchusage
(MIT License, see ../LICENSE)."""
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))


def main():
    if "--statusline-bridge" in sys.argv:
        # Inside Claude Code: save the limits it hands over, print, done.
        from hmu.local import Bridge
        sys.stdout.buffer.write(Bridge().run(sys.stdin.buffer.read()))
        return 0

    import ctypes
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateEventW.restype = ctypes.c_void_p
    kernel.CreateMutexW.restype = ctypes.c_void_p
    again = kernel.CreateEventW(None, False, False, "HowmuchusageWindowsAgain")
    mutex = kernel.CreateMutexW(None, False, "HowmuchusageWindows")
    if ctypes.get_last_error() == 183:
        # Already running: that one shows itself.
        ctypes.windll.user32.AllowSetForegroundWindow(-1)
        kernel.SetEvent(ctypes.c_void_p(again))
        return 0

    # The original is laid out for Retina screens. At 100 % its small text
    # would be mush, so everything grows by the same measure.
    try:
        ctypes.windll.shcore.SetProcessDpiAwareness(2)
    except (AttributeError, OSError):
        pass
    if ctypes.windll.user32.GetDpiForSystem() <= 120:
        os.environ.setdefault("QT_SCALE_FACTOR", "1.2")

    from PySide6.QtCore import QTimer
    from PySide6.QtWidgets import QApplication
    app = QApplication(sys.argv)
    app.setApplicationName("Howmuchusage")
    app.setQuitOnLastWindowClosed(False)
    from hmu.app import App
    from hmu.settings import Settings
    controller = App(Settings())
    controller.start()

    def look():
        if kernel.WaitForSingleObject(ctypes.c_void_p(again), 0) == 0:
            controller.reopen()
    timer = QTimer(interval=300, timeout=look)
    timer.start()
    app.commitDataRequest.connect(lambda *_: controller.store.shutdown())
    code = app.exec()
    kernel.CloseHandle(ctypes.c_void_p(mutex))
    return code


if __name__ == "__main__":
    sys.exit(main())
