# TestFlight 준비

개인 계정에 macOS ARM64 전용 `testflight` 러너와 ci-signing 키체인이 필요합니다. 조직 러너와 비밀값은 자동 공유되지 않습니다.
`ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64`, `CI_KEYCHAIN_PASSWORD`와 팀 Y7YQUS95SK의 App Store 서명 권한을 확인합니다.
앱 등록과 Release 아카이브를 확인한 뒤 `TESTFLIGHT_ENABLED=true`로 켭니다. 수동 실행도 main만 허용합니다.
플랫폼과 SHA별 태그는 업로드 시도 예약입니다. 업로드 성공 여부는 App Store Connect에서 확인하며 실패한 경우에도 확인 전에 태그를 삭제하지 않습니다.
