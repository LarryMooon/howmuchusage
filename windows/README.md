# Howmuchusage for Windows

A Windows port of [LarryMooon's Mac app](https://github.com/LarryMooon/howmuchusage), version 2.8.1: how much of Claude and Codex is left, with the cat house. MIT License, © LarryMooon (see `../LICENSE`).

윈도우용 이식판입니다. `시작.bat`을 누르면 켜집니다. Python 3.11 이상이 필요하고, 화면 부품(PySide6)은 처음 한 번 저절로 설치됩니다.

## 쓰는 법

- 작업 표시줄 시계 왼쪽의 고양이를 누르면 남은 사용량과 고양이 집이 열려요. 한 번 더 누르거나 바깥을 누르면 닫혀요.
- 날씨 위젯이 켜져 있으면 그 왼쪽에 놓여요. 열린 앱이 많아 자리가 없으면 알림 영역의 얼굴 아이콘만 남아요. 아이콘을 눌러도 똑같이 열려요.
- "남은 사용량" 글자를 끌어내면 항상 위에 뜨는 창이 돼요. 작업 표시줄에 떨어뜨리면 다시 들어가요.
- 설정(톱니)에서 그림 모양, 동물, 숫자, 창, 로그인할 때 켜기를 바꿔요.
- 작업 표시줄의 고양이에 마우스를 올려두면 쓰다듬고, Alt를 누르고 누르면 간식을 주거나 재주를 넘어요.

## 맥과 다른 점

| 맥 | 윈도우 |
| --- | --- |
| 메뉴바 | 작업 표시줄 시계 왼쪽 + 알림 영역의 얼굴 아이콘 |
| 키체인의 로그인 | `~/.claude/.credentials.json` |
| 저절로 업데이트 | 새 버전이 나왔다고 알려주기만 함 |
| SF 글꼴과 기호 | Segoe UI, 맑은 고딕, 비슷하게 그린 기호 |

배율이 125% 이하인 화면에서는 작은 글씨가 읽히도록 전체를 1.2배로 키웁니다.

## Where things are

| Here | Original |
| --- | --- |
| `hmu/house.py`, `housedraw.py`, `catpose.py`, `catart.py`, `props.py`, `room.py` | `UsageCore/CatHouse*.swift`, `CatPose`, `HouseRoom` … |
| `hmu/runners.py`, `stage.py`, `pals.py` | `Runners`, `RunnerStage`, `PixelPals` |
| `hmu/models.py` | `Models`, `Display`, `PollPolicy`, the parsers |
| `hmu/providers.py`, `local.py` | `UsageProviders` |
| `hmu/store.py`, `settings.py`, `text.py` | `UsageStore`, `AppSettings`, `UIText` |
| `hmu/app.py`, `panels.py`, `figures.py`, `house_view.py`, `ui.py`, `win.py`, `uia.py` | the views and windows |

Everything is drawn by the same code as on the Mac, line by line, and compared with the pictures of the port kit. For a new version: `git diff v2.8.1 vNEXT -- Sources`.

For a new Windows version, set `VERSION` in `hmu/providers.py` and `latest.json` here to the same number; the app looks at that file on `main`.

Tests: `python -X utf8 tests/test_house.py`, `test_rules.py`, `test_windows.py`. They ask no server and leave the settings alone.

Settings and the last values are in `%LOCALAPPDATA%\Howmuchusage\settings.json`. Logins are only read where Claude Code and Codex keep them, and only sent to their own service.
