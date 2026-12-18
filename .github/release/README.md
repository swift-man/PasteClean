# TestFlight 준비

개인 계정에 macOS ARM64 전용 `testflight` 러너와 ci-signing 키체인이 필요합니다. 조직 러너와 비밀값은 자동 공유되지 않습니다.
`TF_ASC_KEY_ID`, `TF_ASC_ISSUER_ID`, `TF_ASC_KEY_P8_BASE64`, `TF_CI_KEYCHAIN_PASSWORD`와 팀 Y7YQUS95SK의 App Store 서명 권한을 확인합니다.
앱 등록과 Release 아카이브를 확인한 뒤 `TESTFLIGHT_ENABLED=true`로 켭니다. 수동 실행도 main만 허용합니다.
플랫폼과 SHA별 태그는 업로드 시도 예약입니다. 업로드 성공 여부는 App Store Connect에서 확인하며 실패한 경우에도 확인 전에 태그를 삭제하지 않습니다.

## 활성화와 복구

GitHub의 testflight 환경에 배포 브랜치를 main으로 한정하고 필수 승인자를 설정합니다. 위 TF_ 비밀값은 이 보호 환경에만 등록합니다. 저장소나 조직 범위에 같은 이름을 두지 않습니다. 러너 접근은 승인된 배포 워크플로로 제한하고 서명 호스트와 일반 PR 작업을 분리합니다. 자동 프로비저닝은 Apple의 인증서와 프로파일을 변경할 수 있어 사전에 팀 권한을 확인합니다.

아카이브 검증 후 예약하며 내보내기 성공 후 완료 태그를 씁니다. 예약만 있으면 해당 플랫폼과 SHA의 Actions 로그, 번들 ID, 버전, 빌드 번호, Apple 처리 상태를 대조합니다. 접수가 확인되면 같은 SHA에 testflight-exported/<플랫폼>/<SHA> 태그만 복구합니다. 미전송이 확실한 경우에만 testflight-upload/<플랫폼>/<SHA> 예약을 제거합니다. 불명확하면 유지합니다.

개인 저장소에 상시 서명 러너를 등록하지 않습니다. 외부 러너 관리자가 저장소와 해당 main 워크플로, 이벤트를 검증한 뒤 일회용 격리 VM만 연결하고 종료 시 폐기해야 합니다. ephemeral-signing 라벨은 접근 통제가 아닙니다. 이 격리와 환경 보호를 적용할 수 없으면 러너를 연결하지 않고 TESTFLIGHT_ENABLED를 비워 둡니다.

완료 태그만 남으면 재업로드를 중단합니다. Apple 처리 기록과 대상 커밋을 확인한 후 누락된 예약 태그를 같은 커밋으로 복구합니다. 두 태그를 함께 삭제하지 않습니다.
배포 활성화에는 저장소 수준의 Actions 변수 `TESTFLIGHT_ENABLED`를 사용합니다. 승인과 서명 환경 검증을 끝낸 후에만 true로 설정합니다.
