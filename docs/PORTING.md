# 다른 운영체제로 옮기기

Howmuchusage를 윈도우 같은 다른 곳으로 옮기는 사람을 위한 안내서다. 기준은 2.9.0.
코드를 한 줄씩 옮기지 말고 **그림은 꾸러미에서 가져오고, 규칙만 옮기는 것**을 권한다. 그러면 새 버전이 나와도 꾸러미만 바꾸면 된다.

## 포팅 꾸러미

릴리스 페이지의 `Howmuchusage-port-kit-<버전>-dark.zip`(어두운 화면)과 `-light.zip`(밝은 화면). 맥에서는 `Scripts/port-kit.sh`로 직접 뽑는다.

| 안에 든 것 | 뜻 |
|---|---|
| `kit.json` | 크기, 동작, 자리, 속도 같은 숫자 전부 |
| `<모양>/cats/<동물>-<무늬>-<서비스>.png` | 그 고양이의 모든 동작을 한 장에 모은 그림판. `-kitten`은 아깽이 |
| `<모양>/room.png`와 나머지 PNG | 방, 앞에 놓이는 가구, 장난감, 탈것, 조명, 표시 |
| `<모양>/scene-*.json`, `.png` | 같은 순간을 숫자와 완성된 그림으로 둔 것. 내 코드가 맞는지 비교용 |
| `compose.py` | 꾸러미만으로 방을 그리는 예제(Python + Pillow) |

`<모양>`은 `dark-line`, `dark-silhouette`, `light-line`, `light-silhouette`. 앱에는 쓸 것만 넣으면 된다.

먼저 `python compose.py .`를 돌려 본다. "좋음"이 나오면 그 PC에서 그림이 원본과 같게 나온다는 뜻이다. 옮길 계산은 그 파일의 `cell()`, `matrix()`, `paste()` 셋이다.

### 좌표

- 방은 가로 320, 세로 190. 아래로 갈수록 y가 커진다. 그림은 1칸에 2픽셀.
- 고양이의 `(x, y)`는 **발이 닿는 곳**. `lift`는 공중에 뜬 높이.
- `depth`가 작은 것부터 그린다. 바닥의 고양이는 `depth = y`, 가구 위는 `places`에 적힌 값. 앞에 놓이는 가구는 `basket`(뜨개집) 150, `box`(상자) 186.5.
- 그림판의 그림은 모두 오른쪽을 본다. 왼쪽은 뒤집는다.

### 동작

- `acts.<동작>.first`부터 `count`장이 한 바퀴다. `seconds`가 있으면 그 시간에 한 바퀴.
- `walk`와 `run`에는 시간이 없고 `roomPointsPerLoopPerSize`가 있다. **움직인 거리**로 장을 넘겨야 발이 미끄러지지 않는다: `바퀴 += 움직인 거리 / (roomPointsPerLoopPerSize × 크기)`.
- `leap`은 `run`의 그림을 쓴다. `.blink`는 눈 감은 그림이다. 1.6~5.5초마다 0.13초쯤 보여준다.
- 상자와 굴(`faceOnly`) 안의 고양이는 `sit`의 머리만 잘라서, 테두리 아래에서 올라오게 그린다.

## 행동 규칙

원본은 `Sources/UsageCore/CatHouse.swift` 하나다. 화면이나 맥 기능을 쓰지 않는 순수한 계산이라 그대로 옮길 수 있다. 큰 구조는 이렇다.

1. 고양이마다 할 일 목록(`script`)이 있다. `go`(걷기), `hop`(점프), `act`(동작을 몇 초) 같은 작은 단계다.
2. 목록이 비면 상태에 맞는 목록을 새로 뽑는다: 일하는 중 `workingPlan`, 쉬는 중 `restingPlan`, 답을 기다리는 중이면 앞에 앉아 물음표.
3. 매 장 `advance(초)`가 첫 단계를 조금 진행한다. 초당 20장이면 충분하다.
4. 아깽이는 `kittenStep`: 엄마가 지나온 길을 한 줄로 따라가고, 엄마가 쉬면 논다.
5. 새 세션은 여덟 가지 등장 중 하나로 들어온다(`entrances`). 카드처럼 섞어서 하나씩 꺼내야 같은 것이 잇달아 나오지 않는다.

### 맥판에서 겪은 문제

- **두 동작 사이에서 떨기.** 거리 하나로 "걷기/치기"를 나누면 공이 천천히 구를 때 0.1초마다 바뀐다. 단계마다 머무는 시간을 둔다.
- **공중에 멈추기.** 점프 중에 할 일을 바꾸면 `lift`가 남는다. 점프가 아닌 단계에서는 늘 땅으로 내려오게 한다(`finish`, `bringDown`).
- **서로 겹치기.** 가구에 오르기 전에 누가 있는지 보고, 바닥에서는 멈출 자리에 누가 있으면 그 옆에 멈춘다(`isTaken`, `freeSpot`). 다만 자리를 매번 다시 고르면 둘이 서로 비켜 주며 떤다. 한번 고르면 엄마가 움직일 때까지 지킨다.
- **매 장 전부 다시 그리기.** 방은 한 번만 그리고, 고양이 그림은 위치만 옮긴다. 맥에서는 CPU가 20%에서 6%로 줄었다. tkinter라면 `canvas.delete("all")` 대신 항목을 남겨 두고 `coords`와 `itemconfig`로 바꾼다. 크기와 방향을 맞춘 그림은 저장해 두고 다시 쓴다.
- **안 보일 때도 움직이기.** 창이 가려졌거나 10분 동안 입력이 없으면 멈춘다.

## 데이터

읽기만 한다. 대화 내용은 저장하거나 보여주지 않는다. 아래 형식은 모두 **공식 문서에 없는 것**이라, 없으면 없는 대로 넘어가야 한다. 원본: `Sources/UsageProviders/AgentSessionScanner.swift`.

### Claude Code 세션

- `~/.claude/sessions/<pid>.json` 하나가 실행 중인 세션 하나: `pid`, `sessionId`, `cwd`, `name`, `status`, `waitingFor`, `startedAt`(밀리초). `pid`가 살아 있는 것만 쓴다. **같은 폴더의 `.key` 파일은 열지 않는다.**
- 상태: `waitingFor`가 있거나 `status`가 `waiting`이면 기다리는 중. `status`가 `idle`이고 서브에이전트가 없으면 쉬는 중. `status`가 아예 없으면 쉬는 중. 나머지는 일하는 중.
- 서브에이전트: `~/.claude/projects/*/<sessionId>/subagents/` 아래 `<id>.jsonl`과 `<id>.meta.json`(`description`, `agentType`, `finished`). `finished`가 참이거나, 기록이 15분 넘게 안 바뀌었거나, 세션이 시작되기 전 것이면 뺀다.

### Codex 세션

- `~/.codex/sessions/**/*.jsonl`. 한 시간 안에 바뀐 파일만 본다. 첫 줄의 `payload.id`, `payload.cwd`가 이름표.
- 끝부분에서 마지막 `"type":"task_started"`가 `"task_complete"`나 `"turn_aborted"`보다 뒤에 있으면 일하는 중.
- 첫 줄의 `payload.source.subagent.thread_spawn.parent_thread_id`가 있으면 그 세션의 서브에이전트다. 맥에서도 실제로 도는 것은 아직 확인하지 못했다.

### Codex 사용량

- `codex app-server -c features.plugins=false`를 켜 두고 한 줄에 JSON 하나씩 주고받는다. 플러그인을 끄지 않으면 켤 때마다 `~/.codex/.tmp`에 빈 폴더가 쌓인다.
- 순서: `initialize` 요청 → `initialized` 알림 → `account/rateLimits/read` 요청. 결과의 `rateLimitsByLimitId.codex`(없으면 `rateLimits`)에 `primary`, `secondary`가 있고, 각각 `usedPercent`, `windowDurationMins`(300이면 5시간, 10080이면 주간), `resetsAt`(초).
- 바뀌면 `account/rateLimits/updated` 알림이 온다. 빠진 칸은 이전 값을 유지한다.
### Antigravity 사용량과 세션

- `agy`가 상태를 바꿀 때마다 상태줄 명령에 JSON을 넘겨준다. `quota`의 `gemini-5h`, `gemini-weekly`, `3p-5h`, `3p-weekly`에서 `remaining_fraction`과 `reset_time`만 쓴다. 기준: `windows/hmu/antigravity.py`.
- 쉬는 세션은 옛 값을 되풀이한다. 그 세션이 전과 다른 값을 말할 때만 새 값으로 본다.
- `agy usage`를 주기적으로 부르지 않는다(구글 포럼 답변상 제재 위험).

- 윈도우에서 `codex`를 어떻게 찾고 켜는지는 확인하지 못했다.

### Claude 사용량을 묻는 간격

- 3~5분에 한 번. 더 자주 물으면 거부당한다(1분마다 물었을 때 17%).
- 429를 받으면 `Retry-After`가 0이어도 **최소 5분** 기다린다.
- 마지막으로 물은 시각과 기다려야 하는 시각을 파일에 남겨서, **앱을 다시 켜도 이어서** 지킨다. 안 그러면 켤 때마다 거부당하기 쉽다. 마지막 값도 저장해 두었다가 먼저 보여준다.
- 로그인 정보는 다른 주소로 따라가지 않게 하고(리다이렉트 금지), 기록에 남기지 않는다.

## 표시 규칙

- 늘 **남은** 양. 10% 이하 주황, 5% 이하 빨강, 오래된 값은 회색.
- 서버가 주간만 주고 5시간을 안 주면 "5시간 한도가 없는 요금제"다. 그 줄을 숨기고 주간을 큰 게이지로 쓴다. 요금제 이름으로 판단하지 않는다.
- 초기화 시각이 지났는데 새 값이 없으면 숫자를 추측하지 않는다.
- 색: Claude 주황 `#FF9440`, Codex 파랑 `#4FAEF2`. 가구에는 색을 쓰지 않는다. 색은 고양이 무늬와 저녁 조명에만.
- 말: 고양이 새끼는 "아깽이", 강아지는 "꼬물이".

## 떠 있는 창

보기는 두 스위치의 조합이다: 사용량 막대를 펼칠지, 집을 보일지. 둘 다 끄면 한 줄. 상태는 설정값 한 곳에만 두고 화면은 거기에 맞춘다. 버튼, 끌기, 메뉴가 각자 창을 바꾸면 금방 어긋난다. 크기가 바뀔 때는 화면 모서리에 가까운 쪽을 고정한다. 투명도는 막대를 끄는 동안 바로 적용한다.

## 새 버전 따라가기

1. 릴리스 노트(`RELEASE_NOTES.md`)에서 바뀐 것을 본다.
2. 새 꾸러미로 그림을 바꾼다. `kit.json`의 `version`과 `acts`, `house`가 달라졌는지 비교한다.
3. 행동이 바뀌었으면 두 버전 사이의 `CatHouse.swift` 차이만 옮긴다: `git diff v2.8.0 v2.9.0 -- Sources/UsageCore/CatHouse.swift`
4. `compose.py`로 장면을 비교하고, 오래 돌려서 떨거나 공중에 멈춘 고양이가 없는지 본다. 맥판의 `Tests/UsageCoreTests`에 있는 `CatHouseTests`가 좋은 목록이다.

포팅한 코드는 `windows/`처럼 자기 폴더에 둔다. 그러면 맥판과 부딪히지 않는다. MIT 라이선스이고, 원작 표시는 유지한다.
