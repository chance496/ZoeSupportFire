# 무조이 테스트 세이브 자동저장 가드

이 로컬 전용 UE4SS 모드는 `ZSF 상시 스캔 렉 테스트` 월드에만 적용된다.

- 대상 월드 ID: `23F28B874FC25B71A0340A811A8B9D91`
- 대상 월드가 확인되면 `PalSaveGameManager.bIsForceDisableAutoSave`를 메모리에서 `true`로 유지한다.
- 대상 월드에서 타이틀로 나가는 동안에도 값을 유지해 종료 저장을 막는다.
- 다른 세이브가 실제로 확인되면 원래 값을 복원한다.
- 세이브 파일을 편집·삭제·복제하거나 파일 권한을 바꾸지 않는다.

UE4SS 로그의 `AUTOSAVE_DISABLED save=23F28...`가 활성 확인 표식이다. 다른 월드에서 `AUTOSAVE_RESTORED`가 출력되면 복원된 것이다.
