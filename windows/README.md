# Howmuchusage 윈도우판

[LarryMooon/howmuchusage](https://github.com/LarryMooon/howmuchusage)(macOS)를 윈도우로 옮긴 작은 상주 창입니다.
클로드의 남은 사용량과 지금 일하는 서브에이전트를 보여줍니다. Codex는 아직 지원하지 않습니다.

## 실행

1. 클로드 코드에 로그인되어 있어야 합니다.
2. [Python 3.11 이상](https://www.python.org/downloads/)을 설치합니다 (PATH 추가 선택).
3. `pip install pillow` (라인아트용, 없으면 픽셀 캐릭터만 나옵니다)
4. 저장소 맨 위의 `시작.bat`을 실행합니다.

## 개인정보

- `~/.claude/.credentials.json`의 로그인을 읽기만 하고, 토큰은 `api.anthropic.com`에만 보냅니다.
- 서브에이전트 표시는 `~/.claude`의 세션·서브에이전트 기록을 이 PC 안에서만 읽습니다.
- 사용량 주소는 공식 공개된 것이 아니어서 바뀔 수 있습니다.

원작: LarryMooon · MIT 라이선스 (저장소의 `LICENSE`)
