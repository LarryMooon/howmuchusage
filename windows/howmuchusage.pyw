"""Howmuchusage for Windows: how much of Claude and Codex is left.

A port of LarryMooon's Mac app, https://github.com/LarryMooon/howmuchusage
(MIT License, see ../LICENSE)."""
import os
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))


def mend():
    """The power went while an update was moving the folder: put it back. A
    moment without it is normal."""
    before = HERE / ".update" / "old" / "hmu"
    for _ in range(50):
        if (HERE / "hmu").is_dir() or not before.is_dir():
            return
        time.sleep(0.1)
    os.replace(before, HERE / "hmu")


def check():
    """An update is tried out: load everything and draw it once, unseen."""
    import tempfile
    from PySide6.QtWidgets import QApplication
    wrong = []  # Qt goes on after an error in a drawing; this must not
    sys.excepthook = sys.unraisablehook = lambda *e: wrong.append(e)
    app = QApplication(sys.argv)
    from hmu import update  # noqa: F401
    from hmu.app import App
    from hmu.settings import Settings
    with tempfile.TemporaryDirectory() as folder:
        controller = App(Settings(Path(folder)))
        controller.render()
        controller.popover.panel.refresh()
        controller.popover.grab()
        app.processEvents()
        controller.settings._save.stop()
    os._exit(1 if wrong else 0)


def main():
    mend()
    if "--check" in sys.argv:
        return check()
    if "--install" in sys.argv:
        from hmu import update
        return update.helper(sys.argv[sys.argv.index("--install") + 1])
    if "--after" in sys.argv:
        from hmu import update
        update.wait_for_end(sys.argv[sys.argv.index("--after") + 1])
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

    from hmu import update
    folder = update.Folder()
    if not folder.starts():
        update.launch(HERE, "--after", str(os.getpid()))
        return 0
    try:
        code = run(kernel, again, folder)
    except Exception:
        if not folder.take_back():
            raise
        update.launch(HERE, "--after", str(os.getpid()))
        return 1
    folder.proved()
    kernel.CloseHandle(ctypes.c_void_p(mutex))
    return code


def run(kernel, again, folder):
    import ctypes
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
    QTimer.singleShot(30_000, folder.proved)
    app.commitDataRequest.connect(lambda *_: controller.store.shutdown())
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
