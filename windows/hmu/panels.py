"""UsagePopover.swift and NewsView.swift: what is left with the cat house below
it, and settings behind the gear."""
import webbrowser

from PySide6.QtCore import QPointF, QRectF, Qt
from PySide6.QtGui import QColor, QGuiApplication, QPen
from PySide6.QtWidgets import QFileDialog

from . import figures, text
from .catart import Theme
from .house_view import HouseCanvas
from .models import NAMES, PROVIDERS, SOURCES, ACTIVE, USAGE_URLS, Mood, level_for, line_for
from .providers import VERSION
from .store import opens_at_login, set_open_at_login
from .text import t
from .ui import SERVICE, Panel, advance, icon

AUTHOR = "https://github.com/LarryMooon/howmuchusage"


class SettingsPart:
    """The settings screen, for whichever panel shows it."""

    def settings_screen(self, p, m, back):
        s, c, y, w = self.settings, self.colors, 14, self.wide - 2 * m
        self.text(p, t("설정", "Settings"), m, y, 13, "bold", width=w, height=18, align="center")
        self.icon_button(p, "left", m - 4, y, t("뒤로", "Back"), back)
        y = self.service_picker(p, m, y + 30, w) + 12
        y = self.style_picker(p, m, y, w) + 12
        if s.has_characters:
            for provider in s.providers:
                y = self.animal_picker(p, provider, m, y, w) + 6
            y += 6

        rows = [("number", t("남은 % 숫자", "Percentages"), s.palNumbers, lambda: s.toggle("palNumbers"),
                 t("둘이면 양쪽 끝에, 셋이면 저마다 오른쪽에 보여요.", "On both ends of two, and behind each of three."))] if s.has_characters else \
            [("compact", t("작게 표시", "Compact"), s.menuBarSize == "compact", lambda: setattr(s, "menuBarSize", "auto" if s.menuBarSize == "compact" else "compact"),
              t("막대 없이 숫자만 보여요.", "Numbers only, without the bars."))]
        house = "floatHouse" if s.floating else "showHouse"
        rows += [("house", t("고양이 집", "Cat house"), getattr(s, house), lambda: s.toggle(house), text.HOUSE_HINT),
                 ("window", t("창으로 띄우기", "Floating window"), s.floating, lambda: s.toggle("floating"),
                  t("작업 표시줄에는 아이콘만 남고, 사용량은 항상 위에 뜨는 창에 보여요.", "The usage moves to a window that stays on top; the taskbar keeps an icon.")),
                 ("power", t("로그인할 때 켜기", "Open at login"), self.at_login, self._toggle_login, ""),
                 ("download", t("자동 업데이트", "Update automatically"), s.autoUpdate, lambda: s.toggle("autoUpdate"),
                  t("새 버전이 나오면 받아서 검사하고, 창이 닫혀 있을 때 바꾼 뒤 다시 켜져요. 끄면 알려주기만 해요.", "Gets and checks new versions, puts them in while the window is closed and starts again. Off: it only tells you."))]
        if not self.measuring:
            p.setPen(Qt.NoPen)
            p.setBrush(c.ink(0.05))
            p.drawRoundedRect(QRectF(m, y, w, 32 * len(rows)), 9, 9)
        for i, (symbol, title, on, action, tip) in enumerate(rows):
            top = y + 32 * i
            if not self.measuring:
                icon(p, symbol, m + 19, top + 16, 12, c.secondary)
                if i:
                    p.setPen(QPen(c.ink(0.1), 0.8))
                    p.drawLine(QPointF(m + 37, top), QPointF(m + w, top))
            self.text(p, title, m + 37, top, 12, height=32)
            self.hit((m, top, w - 40, 32), None, tip, key="row " + title)
            self.switch(p, m + w - 36, top + 8.5, on, action, title)
        y += 32 * len(rows) + 12
        if self.note:
            y += self.wrapped(p, self.note, m, y, w, 10, color=c.orange) + 8

        def more():
            self.more = not self.more
            self.refresh()
        if not self.measuring:
            icon(p, "down" if self.more else "right", m + 4, y + 13, 7, c.secondary, 1.6)
        self.text(p, t("고급", "Advanced"), m + 15, y, 12, "semibold", height=26)
        self.hit((m, y, w, 26), more, key="advanced")
        y += 26
        if self.more:
            y = self.advanced(p, m + 15, y + 6, w - 15) + 4
        y += 10

        x = m + self.text(p, t("공식 사용량", "Official usage"), m, y, 11, color=c.secondary, height=18) + 12
        for provider in s.providers:
            x += self.link(p, NAMES[provider], x, y, 11, lambda provider=provider: webbrowser.open(USAGE_URLS[provider]), 18) + 12
        quit_ = t("종료", "Quit")
        x = m + w - advance(quit_, 11)
        self.text(p, quit_, x, y, 11, color=c.primary if self.is_over("quit") else c.secondary, height=18)
        self.hit((x - 4, y, m + w - x + 8, 18), self.app.quit, "Ctrl+Q", key="quit")
        y += 22
        x = m + self.text(p, t("원작", "Original by"), m, y, 11, color=c.secondary, height=18) + 5
        self.link(p, "LarryMooon ↗", x, y, 11, lambda: webbrowser.open(AUTHOR), 18, AUTHOR)
        return y + 18 + 14

    def _toggle_login(self):
        self.note = None
        try:
            set_open_at_login(not self.at_login)
        except OSError as e:
            self.note = t("로그인할 때 켜기: ", "Open at login: ") + str(e.strerror)
        self.at_login = opens_at_login()
        self.refresh()

    def _toggle_bridge(self):
        self.note = None
        try:
            self.store.set_bridge(not self.bridged)
        except (OSError, ValueError) as e:
            self.note = str(e)
        self.bridged = self.store.bridge.installed
        self.refresh()

    def advanced(self, p, x, y, w):
        s, st, c = self.settings, self.store, self.colors

        def rule(y):
            if not self.measuring:
                p.setPen(QPen(c.ink(0.12), 0.8))
                p.drawLine(QPointF(x, y), QPointF(x + w, y))
            return y + 10

        def row(y, title, on, action, detail=""):
            self.text(p, title, x, y, 12, height=16)
            if detail:
                self.text(p, detail, x, y + 16, 10, color=c.secondary, height=13)
            self.switch(p, x + w - 26, y + (7 if detail else 1), on, action, title)
            return y + (29 if detail else 16) + 8
        if s.has_characters or s.showHouse or s.floating:
            y = row(y, t("움직임 줄이기", "Reduce motion"), s.reduceMotion, lambda: s.toggle("reduceMotion")) + 2
            if not s.reduceMotion:
                y = row(y, t("바쁠 때만 줄이기", "Ease off when busy"), s.easeWhenBusy, lambda: s.toggle("easeWhenBusy"),
                        t("지금 줄이는 중이에요", "Easing off right now") if self.app.easy
                        else t("PC가 바쁘거나 배터리 절약 모드면 덜 부드럽게", "Fewer frames while the PC is busy or saving battery")) + 2
        y = rule(y)
        y = row(y, t("Claude Code statusline 힌트", "Claude Code statusline hint"), self.bridged, self._toggle_bridge,
                t("이 PC에서 Claude Code를 쓸 때 바로 갱신", "Instant updates while Claude Code runs on this PC"))
        if s.claudeConnected:
            y = row(y, t("Claude 로그인 자동 갱신", "Renew Claude login automatically"), s.claudeAutoRefresh, lambda: st.set_auto_refresh(not s.claudeAutoRefresh),
                    t("갱신한 로그인을 Claude Code에도 저장", "Saves the renewed login back for Claude Code"))
            self.link(p, t("Claude 연결 끊기", "Disconnect Claude"), x, y, 12, st.disconnect_claude, 16)
            y += 24
        else:
            self.push_button(p, t("Claude 연결", "Connect Claude"), x, y, st.connect_claude)
            y += 28
        if self.agy_connected:
            self.link(p, t("Antigravity 연결 끊기", "Disconnect Antigravity"), x, y, 12, self._disconnect_antigravity, 16)
            y += 24
        self.link(p, t("codex 위치 지정…", "Locate codex…"), x, y, 12, self.locate_codex, 16)
        y = rule(y + 26)
        vw = self.text(p, t(f"버전 {VERSION}", f"Version {VERSION}"), x, y, 10, color=c.secondary, height=14)
        self.link(p, t("업데이트 확인", "Check for updates"), x + vw + 8, y, 10, lambda: st.check_update(True), 14)
        y += 20
        if st.update_note:
            self.text(p, st.update_note, x, y, 10, color=c.secondary, width=w, height=14, elide=Qt.ElideRight)
            y += 20
        for provider in s.providers:
            if st.states[provider].snapshot:
                y = self.source_line(p, provider, x, y, w) + 6
            else:
                self.text(p, t(f"{NAMES[provider]}: 값 없음", f"{NAMES[provider]}: no value"), x, y, 10, color=c.secondary, height=14)
                y += 20
        busy = " · ".join(f"{NAMES[k]} {text.activity(st.levels.get(k, 0))}" for k in ("claude", "codex"))
        self.text(p, t("활동: ", "Activity: ") + busy, x, y, 10, color=c.secondary, height=14)
        return y + 14

    def _disconnect_antigravity(self):
        self.note = None
        try:
            self.store.set_antigravity(False)
        except (OSError, ValueError) as e:
            self.note = str(e)
        self.agy_connected = self.store.antigravity.installed
        self.refresh()

    def service_picker(self, p, x, y, w):
        """Which services to show, as buttons to press in and out."""
        s, c, each = self.settings, self.colors, (w - 12) / 3
        for i, provider in enumerate(PROVIDERS):
            shown, name, left = provider in s.providers, NAMES[provider], x + i * (each + 6)
            last, key = shown and len(s.providers) == 1, "service " + provider
            if not self.measuring:
                p.setPen(Qt.NoPen)
                p.setBrush(c.ink(0.14 if self.is_over(key) else 0.09 if shown else 0.04))
                p.drawRoundedRect(QRectF(left, y, each, 26), 7, 7)
                at = left + (each - advance(name, 11.5) - 17) / 2
                mark = QRectF(at, y + 7, 12, 12)
                if shown:
                    p.setBrush(SERVICE[provider])
                    p.drawEllipse(mark)
                    p.setPen(QPen(QColor(255, 255, 255) if not c.dark else QColor(30, 30, 30), 1.4, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
                    p.drawPolyline([mark.topLeft() + QPointF(3.3, 6.2), mark.topLeft() + QPointF(5.3, 8.2), mark.topLeft() + QPointF(8.8, 4.1)])
                else:
                    p.setBrush(Qt.NoBrush)
                    p.setPen(QPen(c.tertiary, 1.1))
                    p.drawEllipse(mark.adjusted(0.6, 0.6, -0.6, -0.6))
                self.text(p, name, at + 17, y, 11.5, "medium", color=c.primary if shown else c.secondary, height=26)
            tip = t("하나는 남아 있어야 해요", "One has to stay") if last else t(f"{name} 숨기기", f"Hide {name}") if shown else t(f"{name} 보이기", f"Show {name}")
            self.hit((left, y, each, 26), lambda p=provider, on=not shown: s.show_service(p, on), tip, key=key)
        return y + 26

    def locate_codex(self):
        with self.app.dialog():
            path, _ = QFileDialog.getOpenFileName(None, t("codex 실행 파일을 골라 주세요", "Choose the codex executable"), "", "codex (*.exe *.cmd)")
        if path:
            self.store.set_codex_path(path)

    def source_line(self, p, provider, x, y, w):
        st, c = self.store.states[provider], self.colors
        s = st.snapshot
        parts = [t("출처: ", "Source: ") + SOURCES[s.source], text.age(s.observed, self.store.now)]
        if s.source not in ACTIVE or s.source == "antigravityStatusline":
            parts.append(t("이 PC만", "this PC only"))
        parts += [v for v in (s.plan, s.account) if v]
        self.text(p, " · ".join(parts), x, y, 10, color=c.secondary, width=w, height=14, elide=Qt.ElideMiddle)
        y += 14
        left = (st.next_at or 0) - self.store.now
        if left > 0:
            self.text(p, t("곧 다시 확인" if left < 60 else f"{text.duration(left)} 뒤 다시 확인", f"Next check in {text.duration(left)}"), x, y + 2, 10, color=c.secondary, height=14)
            y += 16
        return y

    # Pictures to choose from

    def picture_button(self, p, x, y, w, h, key, title, chosen, action, image=None, size=None, label=""):
        c = self.colors
        if not self.measuring:
            p.setPen(QPen(c.accent, 1.5) if chosen else Qt.NoPen)
            p.setBrush(c.ink(0.12 if chosen else 0.09 if self.is_over(key) else 0.05))
            p.drawRoundedRect(QRectF(x, y, w, h).adjusted(0.75, 0.75, -0.75, -0.75), 7.5, 7.5)
            top = y + (6 + 15 if label else h / 2)
            if image is None:
                for i, n in enumerate((26, 17)):
                    self.capsule(p, x + w / 2 - 16, top - 6 + 8 * i, 32, 4, c.ink(0.2))
                    self.capsule(p, x + w / 2 - 16, top - 6 + 8 * i, n, 4, c.green)
            else:
                p.setRenderHint(p.RenderHint.SmoothPixmapTransform)
                p.drawImage(QRectF(x + (w - size[0]) / 2, top - size[1] / 2, *size), image)
        if label:
            self.text(p, label, x + 2, y + 38, 10, "bold" if chosen else "regular", width=w - 4, height=13, align="center", shrink=0.8)
        self.hit((x, y, w, h), action, title, key=key)

    def _picture(self, *key):
        """Chosen pictures are kept: they are drawn again with every hover."""
        k = self.devicePixelRatioF()
        if (key, k) not in self.pictures:
            kind, *rest = key
            if kind == "pal":
                self.pictures[key, k] = figures.pal_image(*rest, k)
            else:
                self.pictures[key, k] = figures.runner_image(*rest, k)
        return self.pictures[key, k]

    def style_picker(self, p, x, y, w):
        s, dark, each = self.settings, self.colors.dark, (w - 18) / 4
        for i, (style, name) in enumerate(text.STYLES.items()):
            image = None if style == "bars" or self.measuring else \
                self._picture("pal", s.claudePal, "claude", Mood(78, 60), dark) if style == "pals" else self._picture("runner", s.claudeRunner, style, "claude", Mood(100, 70), dark)
            size = (38, 22) if style == "pals" else (40, 25)
            self.picture_button(p, x + i * (each + 6), y, each, 56, "style " + style, name, s.menuBarStyle == style,
                                lambda style=style: setattr(s, "menuBarStyle", style), image, size, name)
        return y + 56

    def animal_picker(self, p, provider, x, y, w):
        s, dark, look = self.settings, self.colors.dark, self.settings.runner_look
        if not self.measuring:
            p.setPen(Qt.NoPen)
            p.setBrush(SERVICE[provider])
            p.drawEllipse(QRectF(x, y + 14, 6, 6))
        self.text(p, NAMES[provider], x + 11, y, 12, "medium", height=34)
        names, setting = (text.RUNNERS, provider + "Runner") if look else (text.PALS, provider + "Pal")
        names_width = 88 if "antigravity" in s.providers else 72
        left, each = x + names_width, (w - names_width - 18) / 4
        for i, (kind, name) in enumerate(names.items()):
            image = None
            if not self.measuring:
                image = self._picture("runner", kind, look, provider, Mood(100, 100), dark) if look else self._picture("pal", kind, provider, Mood(78, 60), dark)
            self.picture_button(p, left + i * (each + 6), y, each, 34, f"{provider} {kind}", name, getattr(s, setting) == kind,
                                lambda kind=kind: setattr(s, setting, kind), image, (40, 25) if look else (38, 22))
        return y + 34


class UsagePanel(Panel, SettingsPart):
    """`floating`: the narrow one in the window that stays on top."""

    def __init__(self, parent, app, floating):
        super().__init__(parent, 300 if floating else 360)
        self.app, self.store, self.settings, self.floating = app, app.store, app.settings, floating
        self.show_settings = self.adjusting = self.more = self.at_login = self.bridged = self.agy_connected = False
        self.note, self.expanded, self.pictures = None, set(), {}
        self.house = HouseCanvas(self, self.wide, (lambda click: app.floating.drag(click, 5)) if floating else None, 14)
        self.house.seen.connect(self.store.check_sessions)
        self.house.hide()
        self.house_y = 0

    def open_settings(self):
        self.show_settings, self.adjusting, self.note = True, False, None
        self.at_login, self.bridged, self.agy_connected = opens_at_login(), self.store.bridge.installed, self.store.antigravity.installed
        self.app.render()

    def close_settings(self):
        self.show_settings = False
        self.app.render()

    @property
    def figures_shown(self): return self.floating and not self.settings.floatRows and not self.show_settings

    def refresh(self):
        self.wide = 360 if self.show_settings or not self.floating else 300
        super().refresh()
        s, shown = self.settings, not self.show_settings and (self.settings.floatHouse if self.floating else self.settings.showHouse)
        if shown:
            self.house.show_sessions(self.store.house_sessions, s.house_kinds, Theme(self.colors.dark, s.runner_look or "silhouette"), self.app.still, self.colors.border)
            self.house.move(0, self.house_y)
        self.painted = self.house_y if shown else 1 << 20
        if self.house.isHidden() == shown:
            self.house.setVisible(shown)

    def compose(self, p):
        if self.show_settings:
            return self.settings_screen(p, 18, self.close_settings)
        s, st, c = self.settings, self.store, self.colors
        narrow = self.wide < 340
        m, w = (14, self.wide - 28) if narrow else (18, self.wide - 36)
        y, x = m - 5, self.wide - m

        def header(name, tip, action, on=False):
            nonlocal x
            x -= 20
            self.icon_button(p, name, x, y + 1, tip, action, on)
            x -= 5

        def figure_line():
            f = self.app.figures
            if not self.measuring:
                p.save()
                p.translate(m - 2, y - 1)
                f.paint(p, c)
                p.restore()
            self.hit((m - 2, y - 1, f.width, 22), tip=t("눌러서 막대 펼치기, 끌어서 옮기기", "Click for the usage bars, drag to move"), press=lambda: self.app.floating.drag(lambda: setattr(s, "floatRows", True)), key="figures")
            self.icon_button(p, "down", m + f.width + 3, y + 1, t("사용량 막대 펼치기", "Show the usage bars"), lambda: setattr(s, "floatRows", True))
        # Three take the whole width; the buttons go below.
        three = self.figures_shown and len(st.visible) > 2
        if three:
            figure_line()
            y += 25
        # From the right.
        if self.floating:
            def adjust():
                self.adjusting = not self.adjusting
                self.app.render()

            def put(key, value):
                self.adjusting = False
                setattr(s, key, value)
            header("back", t("작업 표시줄로 넣기", "Back into the taskbar"), lambda: put("floating", False))
            header("minus", t("한 줄로 접기", "Fold to one line"), lambda: put("floatFolded", True))
            if s.floatRows:
                header("gear", t("설정, 공식 사용량, 종료", "Settings, official usage, quit"), self.open_settings)
            header("house.fill" if s.floatHouse else "house", t("고양이 집 숨기기", "Hide the cat house") if s.floatHouse else t("고양이 집 보기", "Show the cat house"), lambda: s.toggle("floatHouse"))
            header("opacity", t("투명도", "Opacity"), adjust, self.adjusting)
        else:
            header("gear", t("설정, 공식 사용량, 종료", "Settings, official usage, quit"), self.open_settings)
            header("takeout", t("창으로 꺼내 항상 위에 띄우기 (제목을 끌어도 돼요)", "Take out into a window that stays on top (or drag the title)"), lambda: self.app.take_out())
            header("hourglass" if st.refreshing else "refresh", t("지금 다시 확인 (Ctrl+R). 방금 확인한 서비스는 최소 간격을 기다려요.", "Check now (Ctrl+R). Services checked moments ago wait out their minimum interval."), st.refresh_now)
        if self.figures_shown:
            if not three:
                figure_line()
            y += 22
        else:
            if self.floating:
                header("up", t("막대 접기: 고양이와 숫자만", "Fold the bars: just the cats and numbers"), lambda: setattr(s, "floatRows", False))
            self.text(p, t("남은 사용량", "Usage left"), m, y, 13 if narrow else 14, "bold", height=20)
            self.hit((m, y, x - m, 20), press=(lambda: self.app.floating.drag()) if self.floating else self.app.drag_out, key="title")
            y += 20
        if self.adjusting:
            y += 8
            track = w - 40

            def slide(at): s.floatOpacity = round(max(0.25, min(1, 0.25 + 0.75 * (at.x() - m - 5) / (track - 10))), 2)
            self.capsule(p, m, y + 5, track, 3, c.ink(0.15))
            at = m + 5 + (track - 10) * (s.floatOpacity - 0.25) / 0.75
            self.capsule(p, m, y + 5, at - m, 3, c.accent)
            if not self.measuring:
                p.setPen(QPen(QColor(0, 0, 0, 40), 0.8))
                p.setBrush(QColor(255, 255, 255))
                p.drawEllipse(QPointF(at, y + 6.5), 5.5, 5.5)
            self.hit((m - 4, y - 3, track + 8, 19), slide=slide, key="slider")
            self.text(p, f"{round(s.floatOpacity * 100)}%", m + track + 8, y, 10, color=c.secondary, width=32, height=13, align="right")
            y += 13
        if st.refresh_note:
            y += 8
            self.text(p, st.refresh_note, m, y, 10, color=c.secondary, width=w, height=13, shrink=0.8, elide=Qt.ElideRight)
            y += 13
        if not self.figures_shown:
            for provider in s.providers:
                y = self.service(p, provider, m, y, w)
            saved = [t(f"{NAMES[k]} {text.age(st.states[k].snapshot.observed, st.now)} 저장", f"{NAMES[k]} saved {text.age(st.states[k].snapshot.observed, st.now)}")
                     for k in s.providers if st.states[k].snapshot and st.freshness(k) != "live"]
            if saved:
                y += 8
                self.text(p, "  ·  ".join(saved), m, y, 10, color=c.secondary, height=13)
                y += 13
        if st.update:
            y += 8
            if not self.measuring:
                icon(p, "download", m + 6, y + 10, 12, c.primary)
            self.text(p, t(f"새 버전 {st.update}", f"Version {st.update} is available"), m + 18, y, 11, height=20)
            if st.updating == "getting":
                self.text(p, t("받는 중…", "Getting it…"), m, y, 11, color=c.secondary, width=w, height=20, align="right")
            else:
                label = t("업데이트", "Update")
                self.push_button(p, label, m + w - advance(label, 11) - 18, y, st.install_update)
            y += 20
        if s.floatHouse if self.floating else s.showHouse:
            self.house_y = round(y + 4)
            return self.house_y + self.house.height()
        return y + m - 2

    def service(self, p, provider, m, y, w):
        """One service: a line per limit. Clicking them shows the rest."""
        st, c, state = self.store, self.colors, self.store.states[provider]
        fresh, every = st.freshness(provider) or "stale", st.lines(provider)
        # A limit the plan does not have needs no line.
        lines = [line for line in every if not line.unlimited]
        doubled = provider == "claude" and st.double_end is not None and st.double_end > st.now
        models_ = [x for x in state.snapshot.extra if x.kind == "model"] if state.snapshot else []
        # Codex' names are too long for a line; those stay in the details.
        short = models_ if provider != "codex" else []
        unlimited = t("이 요금제는 5시간 한도가 없고 주간 한도만 있어요", "This plan has no five-hour limit, only a weekly one") if len(lines) < len(every) else None
        top, gap = y, 8

        def step(n=0):
            nonlocal y, gap
            y, gap = y + gap, 7
            return y
        if lines:
            def toggle():
                self.expanded ^= {provider}
                self.refresh()
            step()
            start = y
            rows = [(line, None) for line in lines] + [(line_for(x, fresh, st.now, provider == "antigravity"), x.name) for x in short]
            tips = []
            for i, (line, model) in enumerate(rows):
                y += 7 if i else 0
                h = 13 if model else 16
                tips.append((y - 3.5, h + 7, self.limit_line(p, provider, line, model, doubled, m, y, w, h)))
                y += h
            self.hit((m, start, w, y - start), toggle, key="limits " + provider)
            for ty, th, tip in tips:
                self.hit((m, ty, w, th), toggle, tip or unlimited or t("눌러서 자세히 보기", "Click for details"), key="limits " + provider)
        elif not state.snapshot and not state.needs_setup:
            self.text(p, t(f"{NAMES[provider]}: 값을 기다리는 중이에요.", f"{NAMES[provider]}: waiting for a value."), m, step(), 11, color=c.secondary, height=15)
            y += 15
        if provider in self.expanded and state.snapshot:
            step()
            y = self.details(p, provider, m + 10, y, w - 10, unlimited, [x for x in models_ if x not in short], fresh)
        if state.warning:
            step()
            y += self.notice(p, state.warning, m, y, w)
        kind, need, message = state.connection
        if kind == "connecting":
            step()
            if not self.measuring:
                icon(p, "hourglass", m + 6, y + 7, 10, c.secondary)
            self.text(p, text.message(message), m + 17, y, 10.5, color=c.secondary, height=14)
            y += 14
        elif kind == "failing":
            step()
            y += self.notice(p, message, m, y, w)
        elif kind == "setup":
            step()
            y += self.wrapped(p, text.message(message), m, y, w, 10.5) + 6
            y = self.setup_buttons(p, need, m, y)
        s = self.settings
        if provider == "claude" and s.claudeConnected and not s.claudeAutoRefresh and s.renewHint and kind != "connecting":
            y = self.renew_hint(p, m, step(), w)
        return y if y > top else top

    def renew_hint(self, p, m, y, w):
        """Small, until it is switched on or closed: without it the usage stops
        whenever Claude Code has not been opened for some hours."""
        tip = t("로그인이 만료되면 앱이 갱신하고 Claude Code에도 저장해요.", "When the login expires, the app renews it and saves it for Claude Code too.")
        used = self.text(p, t("로그인 자동 갱신이 꺼져 있어요", "Automatic login renewal is off"), m, y, 10, color=self.colors.secondary, height=14)
        self.hit((m, y, used, 14), tip=tip, key="renew hint")
        self.link(p, t("켜기", "Turn on"), m + used + 7, y, 10, lambda: self.store.set_auto_refresh(True), 14, tip)
        self.icon_button(p, "close", m + w - 16, y, t("이 안내 숨기기", "Hide this hint"), lambda: setattr(self.settings, "renewHint", False), size=6.5, box=(16, 14))
        return y + 14

    def notice(self, p, message, m, y, w):
        if not self.measuring:
            icon(p, "warning", m + 6, y + 7, 10.5, self.colors.orange)
        return self.wrapped(p, text.message(message), m + 17, y, w - 17, 10, color=self.colors.orange)

    def limit_line(self, p, provider, line, model, doubled, x, y, w, h):
        """`Claude 주간  ━━━━━━──  69%  목 19:00`; answers its tip."""
        c, minor = self.colors, model is not None
        name = model or f"{text.service(provider)} {text.window_label(line.label)}"
        used = self.text(p, name, x, y, 10 if minor else 12, "regular" if minor else "medium", c.secondary if minor else c.primary, 72 if doubled and not minor else 88, h, shrink=0.8)
        if doubled and not minor:
            self.text(p, "2x", x + min(used, 72) + 3, y, 9.5, "bold", c.accent, height=h)
        color = QColor(SERVICE[provider] if line.level == "good" else c.level(line.level))
        strong = c.secondary if minor else color if line.level in ("warning", "critical") else c.primary
        if minor:
            color.setAlphaF(color.alphaF() * 0.65)
        bx, bw, bh = x + 96, w - 96 - 8 - 42 - 8 - 58, 2.5 if minor else 5.5
        self.capsule(p, bx, y + (h - bh) / 2, bw, bh, c.ink(0.12))
        left = 0 if line.paused else (line.remaining or 0) / 100
        if left > 0:
            self.capsule(p, bx, y + (h - bh) / 2, max(bh, bw * left), bh, color)
        percent = t("쉼", "Paused") if line.paused else "—" if line.remaining is None else ("~" if line.approximate else "") + f"{line.remaining}%"
        self.text(p, percent, bx + bw + 8, y, 10 if minor else 13, "regular" if minor else "bold", strong, 42, h, "right", shrink=0.8)
        reset = "" if line.paused or minor else t("확인 중", "confirming") if line.passed and line.remaining is None else text.reset_time(line.resets, self.store.now) if line.resets else ""
        self.text(p, reset, x + w - 58, y, 10.5, color=c.secondary, width=58, height=h, align="right", shrink=0.8)
        tips = [t(f"{text.reset_time(line.resets, self.store.now)}에 다시 차요", f"Refills {text.reset_time(line.resets, self.store.now)}")] if line.resets else []
        if doubled and not minor:
            tips.append(t("이벤트 중이라 사용량이 절반만 계산돼요", "Usage counts half during Claude's offer"))
        return "\n".join(tips)

    def details(self, p, provider, x, y, w, unlimited, windows, fresh):
        s, c, now = self.store.states[provider].snapshot, self.colors, self.store.now

        def small(y, name, left, level, percent):
            self.text(p, name, x, y, 10, color=c.secondary, width=96, height=13, elide=Qt.ElideRight)
            self.capsule(p, x + 102, y + 5, w - 140, 3, c.ink(0.12))
            if left:
                self.capsule(p, x + 102, y + 5, max(3, (w - 140) * left / 100), 3, c.level(level))
            self.text(p, percent, x + w - 32, y, 10, width=32, height=13, align="right")
            return y + 13
        if unlimited:
            y += self.wrapped(p, unlimited, x, y, w, 10) + 6
        for window in windows:
            line = line_for(window, fresh, now)
            y = small(y, window.title, line.remaining, line.level, line.percent) + 6
        for credit in s.credits:
            y = small(y, credit.name, credit.remaining, level_for(credit.remaining), f"{credit.remaining}%") + 3
            detail = credit.text
            if credit.expires:
                left = credit.expires - now
                detail += t(" · 만료됨", " · expired") if left <= 0 else t(f" · {text.duration(left)} 뒤 만료", f" · expires in {text.duration(left)}")
            self.text(p, detail, x, y, 10, color=c.secondary, height=13)
            y += 19
        for note in s.notes:
            y += self.wrapped(p, note, x, y, w, 10) + 6
        return self.source_line(p, provider, x, y, w)

    def setup_buttons(self, p, need, x, y):
        st = self.store

        def copy(): QGuiApplication.clipboard().setText("npm install -g @openai/codex")
        sign_in = (t("ChatGPT로 로그인", "Sign in with ChatGPT"), st.connect_codex, need == "signedOut")
        claude = (t("Claude Code로 로그인", "Sign in via Claude Code"), st.open_claude, False)
        retry = (t("다시 시도", "Retry"), st.connect_claude, False)
        if need == "notInstalled": buttons = [(t("설치 명령 복사", "Copy install command"), copy, False), (t("codex 위치 지정…", "Locate codex…"), self.locate_codex, False)]
        elif need == "claudeNotConnected": buttons = [(t("Claude 연결", "Connect Claude"), st.connect_claude, True)]
        elif need == "noClaude": buttons = [(t("설치 안내 열기 ↗", "How to install ↗"), st.open_claude_setup, True), retry]
        elif need == "expired": buttons = [(t("Claude Code 열기", "Open Claude Code"), st.open_claude, False), (t("다시 시도", "Retry"), lambda: st.kick("claude"), False)]
        elif need == "noAgy": buttons = [(t("설치 안내 열기 ↗", "How to install ↗"), lambda: webbrowser.open("https://antigravity.google/docs/cli"), False), (t("다시 시도", "Retry"), st.load_antigravity, False)]
        elif need == "agyOut": buttons = [(t("Antigravity 연결", "Connect Antigravity"), st.connect_antigravity, True)]
        elif need == "agyEmpty": return y - 6
        elif need == "apiKey" or st.states["codex"].connection[1] == need and st.states["claude"].connection[1] != need: buttons = [sign_in]
        else: buttons = [claude, retry]
        for label, action, prominent in buttons:
            x += self.push_button(p, label, x, y, action, prominent) + 8
        return y + 20


class NewsPanel(Panel, SettingsPart):
    """Shown once after an update that adds something to see."""

    def __init__(self, parent, app, close):
        super().__init__(parent, 320)
        self.app, self.store, self.settings, self.close_, self.pictures = app, app.store, app.settings, close, {}
        self.house = HouseCanvas(self, 320)
        self.house_y = 0

    def refresh(self):
        super().refresh()
        s = self.settings
        self.house.show_sessions(self.store.house_sessions, s.house_kinds, Theme(self.colors.dark, s.runner_look or "silhouette"), self.app.still)
        self.house.move(0, self.house_y)

    def compose(self, p):
        m, w, y = 16, 288, 14
        self.text(p, t("고양이 집이 생겼어요", "Meet the cat house"), m, y, 14, "bold", height=18)
        self.icon_button(p, "close", m + w - 18, y, t("닫기", "Close"), self.close_, size=9)
        self.house_y = y + 28
        y = self.house_y + self.house.height() + 10
        y += self.wrapped(p, t("일하는 세션은 놀고, 쉬는 세션은 자요. 서브에이전트는 아깽이가 되어 따라다녀요. 작업 표시줄의 고양이를 누르면 볼 수 있고, 제목을 끌어내면 항상 위에 뜨는 창이 돼요.",
                               "Working sessions play, resting ones sleep, and subagents follow along as kittens. Click the cats on the taskbar to visit, or drag the title out for a window that stays on top."), m, y, w, 11) + 10
        y = self.style_picker(p, m, y, w) + 10
        done = t("완료", "Done")
        self.push_button(p, done, m + w - advance(done, 11, "medium") - 18, y, self.close_, True)
        return y + 20 + 14
