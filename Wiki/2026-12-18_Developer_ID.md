# Developer ID 배포 및 자동 업데이트 검증

## 2.5.0 (12)

- Apple Developer Program 개인 팀을 확인하고 Apple 포털에서 Developer ID Application 인증서를 발급했다. 개인 키는 Mac 로그인 키체인에 두고 임시 파일을 정리했다.
- Universal 앱과 진단 도구를 Hardened Runtime 및 타임스탬프로 서명했다. Xcode의 Developer ID 업로드 후 승인된 앱을 내보냈다. 최종 ZIP을 다시 풀어 stapler, codesign, Gatekeeper의 Notarized Developer ID 판정을 확인했다.
- 업데이트 직후와 실제 교체 직전의 검증에서 Apple 인증서 체인, Developer ID Application, 팀, 번들, 공증, 버전, 빌드가 맞아야 한다. 기존 2.4.0은 첫 전환 시 새 검증을 수행할 수 없으므로 새 설치 스크립트 사용을 권장한다.
- 테스트 95개가 통과했다. 실제 배포 ZIP 정상 교체와 변조된 진단 도구 차단을 확인했다. 잘못된 팀 조건, 공증 전 서명본, 서명 없는 배포도 거부됐다.
- GitHub CI는 테스트용 빌드만 생성한다. 게시 workflow는 저장소 내 배포 ZIP을 검증한 뒤 목록을 갱신한다. 배포용 키를 GitHub에 저장하지 않는다.
