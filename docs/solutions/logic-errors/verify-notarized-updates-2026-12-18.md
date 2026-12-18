---
title: 공증 후 내보낸 앱을 패키징하고 교체 직전 다시 검증하기
date: 2026-12-18
category: docs/solutions/logic-errors
module: UsageProviders
problem_type: logic_error
component: updater
severity: high
applies_when:
  - "Xcode Developer ID 배포와 자동 업데이트를 함께 운영할 때"
tags: [macos, notarization, updater]
---

# 공증 결과와 설치 대상 검증

## 원인

Xcode에서 업로드한 앱은 내보내는 과정에서 다시 서명될 수 있다. 최초 로컬 빌드로 만든 ZIP은 승인 후 배포할 앱과 다를 수 있다. 또한 체크섬과 ZIP을 한 저장소에서 제공하면 체크섬만으로 배포자 신원을 검증할 수 없다.

## 예방과 검증

- 승인된 archive에서 내보낸 앱을 압축한다. ZIP을 다시 풀어 stapler validate, 팀과 공증을 포함한 codesign 요구식, spctl 평가를 통과시킨다.
- 앱의 설치 대기 중에 파일이 바뀔 수 있다. 다운로드 검사 후에도 교체 직전에 같은 서명과 버전 및 빌드를 다시 확인한다.
- `swift test --filter AppUpdaterTests`로 배포 ZIP이 교체되는지 확인한다. 중첩 실행 파일을 변조하면 기존 앱을 유지해야 한다.
