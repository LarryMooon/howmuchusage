---
title: 재개한 대화와 하위 작업의 활동 누락 방지
date: 2026-12-18
category: docs/solutions/logic-errors
module: UsageProviders
problem_type: logic_error
component: local_activity
severity: medium
applies_when:
  - "세션 로그의 최근 출력량으로 메뉴 막대 애니메이션을 제어할 때"
tags: [codex, claude, activity, jsonl]
---

# 재개한 대화와 하위 작업의 활동 누락 방지

## 증상과 원인

작업 중에도 캐릭터가 쉬었다. Codex는 처음 생성한 날짜의 파일에 계속 기록하며 Claude Code는 하위 작업을 별도 subagents 폴더에 기록한다. 오늘과 어제 디렉터리, 프로젝트 직속 파일만 조사하면 두 경우 모두 놓친다.

## 수정과 예방

LocalActivityMeter에서 수정 시각으로 파일을 거르고 최근 로그 끝부분의 이벤트 시각으로 다시 거른다. macOS 임시 폴더 별칭은 절대 경로의 구성 요소 개수를 바꿀 수 있으므로 열거기가 제공하는 상대 깊이로 프로젝트 직속 여부를 판단한다. Codex 누적값은 증가분을 사용하고 Claude는 iterations를 합산한 뒤 같은 메시지 ID의 최대값을 한 번만 센다.

## 검증

`swift test --filter LocalActivityMeterTests`로 과거 날짜 재개, 첫 출력, 중복 ID, 하위 작업, 관련 없는 상위 폴더를 함께 검사한다. 실제 활동은 `howmuchusage-probe activity`로 대조한다. 이 값은 최근 파일 끝부분에서 추정한 동작 신호이며 계정 한도 계산에 사용하지 않는다.
