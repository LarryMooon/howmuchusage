---
title: "Claude 주간 한도 소진 시 세션 표시"
date: 2026-12-17
module: UsageCore
problem_type: logic_error
component: display
tags: [claude, quota, freshness]
---

# 주간 한도가 세션 사용을 막는 경우

세션 사용률 0%와 전체 주간 사용률 100%가 함께 오면 각 잔량을 독립적으로 계산하는 화면은 세션이 사용 가능하다고 오인하게 만든다. 계정 조회가 제한된 상태에서 재시작하면 과거 statusline이 다시 보일 수 있다.

로컬 수정본은 Sources/UsageCore/Display.swift의 headlineLines에서 Claude 전체 주간 원본 사용률을 먼저 검사한다. 모델별 한도나 반올림된 0% 잔량은 중지 근거가 아니다. 초기화가 지나면 새 관측 전까지 두 행을 미확인으로 둔다. Sources/Howmuchusage/UsageStore.swift는 소진 관측 시각과 초기화 시각만 보관한다. 복원한 값은 Live로 표시하지 않는다.

재발 점검 시 계정 조회 제한 중 재시작, 주간 초기화 직후, 새 주간 응답 수신을 구분해 메뉴바와 팝오버가 같은 상태를 보이는지 확인한다.
