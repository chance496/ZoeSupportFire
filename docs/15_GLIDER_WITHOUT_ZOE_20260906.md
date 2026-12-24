# 질풍수리 슬롯 교환: 워밍업 제외 결과와 조이 부재 비교

최신 상태, 2026-09-06 12:21 KST: 후속 standalone에서도 stale 2건, 사용자 정상.
조이 기능·자산을 복원하고 비교 진단은 정리했다. 사용자 요청으로 0.9.50 워크숍
준비 완료·미게시. 현재 상태는 `docs/17_GLIDER_WORKSHOP_PREP_20260906.md`. 아래는 이전 기록이다.

현재 상태, 2026-09-06 08:41 KST: **미리 로딩을 꺼도 슬롯 교환 중 stale 차단 2건이
발생했다. 사용자 플레이는 정상. 미리 로딩을 계속 끄고 조이만 제외하는 다음 비교본을 적용했다.**
조이 부재에서도 파티 구성을 확인하는 진단을 추가·검사했다. 새 실게임 결과는 대기 중이고
게임은 종료 상태다.

## 수집한 no_warmup 결과

사용자 보고 “완료 문제없음”. PID 15948 / native TID 18160의 새 자료는
`Build/GliderCauseInstall-20260906-074152/Session-20260906-082547/`에 있다.
원본 로그 3개와 설치 manifest, `events.csv`, `analysis.json`을 보관했다.

- no_warmup PROFILE_INSTALLED 08:23:00.8454877, BOOTSTRAP_READY 00.8844183.
  warmup spawn/load_helper_class scope 0. partner 준비 24회/ensure_single 1회.
- native 54행: 요청 10/캡처 복사 20/복귀 10/완료 10/시작·모듈 4.
  allowed_current 6, blocked_stale 4, expired 0이며 상한·incomplete·비활성 기록 0.
  ordinal 연속/QPC 단조, ZSF ERROR 및 Fatal/access violation 0이다.
- 파티 표본 18개에서 같은 5개체를 유지하고 조이 슬롯 0, WhiteAlienDragon 1,
  CactusDoll_Dark 2는 고정이다. Eagle/CatMage만 3↔4이며 관측 순서는
  3→4→3→4→3→4다. 이전 baseline과 최초 관측 슬롯은 다르다. 활공 true 표본 6개.
- 3→4 세 구간 모두 기존 RequestApplyPalLoadoutData_ToServer →
  OnUpdateOtomoHolderSlot의 Good/Eagle 요청 쌍이 발생했다. 요청 5/6과 9/10에서
  Good stale 차단, 요청 7/8은 당시 Good 선택과 일치해 허용됐다.
  **이 슬롯 교환 요청/차단 경로에 자산 미리 로딩은 필요하지 않다.**

## 초기 복구 요청과 진단의 중복 후보를 분리

전체 stale 4건 중 첫 2건은 슬롯 교환 시험 전이다. 최초 요청 1/2에 이어,
08:23:50.218에 Lua 복구가 actor가 아직 없는 상태에서 native_rebind를 실행했고
요청 3/4를 추가했다. `party_glider_recovery_unverified` 1건은 그 직후 기록됐다.
초기 로드가 진행되는 동안 불필요한 재선택을 요청할 수 있다는 관찰로 별도 보존한다.
이번에는 그 생산 복구 동작을 바꾸지 않았다. 이후 슬롯 교환 때의 직접 loadout 요청과
초기 Lua 재선택을 같은 원인으로 합치지 않는다.

Eagle 요청 2와 4가 겹쳐 native의 weak/path 기반 후보가 둘이 됐다. native ledger는
이 경우 FIFO를 추정하지 않으므로 Eagle 완료 5개가 candidate_request_id=0으로 남았고,
후속 후보 수도 2→3→4→5로 늘었다. 이를 “native가 10개를 유일하게 연결했다”라고 기록하지 않는다.

대신 이미 기록된 CAPTURE_COPY의 실제 목적지 주소와 COMPLETE의 capture 주소를
미완료 요청의 component/weak/path와 함께 대조해 10/10을 유일하게 연결했다.
`analysis.json`의 capture_resolution에 근거를 남겼다. native 유일 후보 5개/모호 후보 5개,
native ledger 미해결 ID 2/4/6/8/10, 주소 대조 후 실제 미완료 0개를 구별한다.
native 코드나 guard 판정은 수정하지 않았다. 모든 Good 완료가 해당 Eagle 완료보다 앞이므로
이번 기록은 Eagle 완료 뒤 Good 덮어쓰기의 증거가 아니다. native heartbeat/STOP 부재와
파티 표본 사이 중간 상태를 모두 보지 못한다는 한계도 유지한다.

## 조이 부재에서도 확인할 수 있는 진단

기존 생산 party_glider_recovery_observed는 조이가 있거나 방금 나간 상황에 한정된다.
조이가 없는 새 실행에서는 그 로그만으로 파티 구성을 검증할 수 없다. 진단 helper에
기존 Recovery.accept_census가 받은 스칼라 구성의 기록을 추가했다.

- pending=0이고 원래 함수가 true를 반환한 census만 `ZSFCAUSE_ROSTER`로 기록한다.
  같은 구성은 반복 기록하지 않고 프로세스당 변화 32개로 제한한다.
- slot/character_id/handle_address/parameter_address와 runtime/map 숫자만 rawget으로 읽는다.
  UObject 조회, native hook, timer, 복구 시도나 게임 상태 변경을 추가하지 않는다.
  진단 필드/출력 실패는 원래 census 반환값과 오류를 바꾸지 않는다.
- 테스트는 기존 프로필 옵션/반환/오류/상한, 조이 없음·있음, 미완료 census 제외,
  메타메서드 접근 금지, 출력 실패, 실제 Recovery 클래스의 조이 없는 census까지 통과했다.
  실제 복구 remaining/attempts=0 유지와 추가 UE 호출 없음도 검사했다.
- 로그 `Build/GliderRosterTrace-20260906/profile-test.log`와 `verification.json`.
  이전 helper/test는 같은 폴더 before-*에 보관했다. 사용 가능한 Lua CLI가 없어 기존
  LuaRaw 소스로 Lua 5.4.7을 `Build/LuaHost-20260906/lua.exe`에 빌드해 검사했다.
  이 호스트는 개발 검사 전용이며 게임에 배포하지 않는다.

## 현재 설치 및 다음 시험

이전 진단 3파일을 원본으로 복원하고 새 no_warmup 진단을 적용했다. 복원 확인은
위 수집 폴더 `restore-verification.json`, 새 백업과 설치 검증은
`Build/GliderCauseInstall-20260906-083930/manifest.xml` 및 `verification.json`이다.

| 현재 파일 | SHA-256 |
| --- | --- |
| dlls/main.dll | 3F782CD95EB02E94279F5001D4339985BB5821AE8F96674368DCE08078487B76 |
| Scripts/main.lua | BF367DFEE79846E8F6F730E620B15E1C517C0FF2826BBF07544F109FD10D6157 |
| Scripts/zsf_test/glider_cause_profile.lua | 62101C76A1802A0EB0145D2880ADC955960C17F7068A9EB292C610E900161243 |

설치 3파일/보호 Lua 14개/기존 native 입력 7개/PAK 2개 해시 검증 완료.
미리 로딩은 계속 false이고 헬기·전투·음성·guard·기존 Lua 복구 설정은 유지한다.
변경은 진단 helper와 그 테스트뿐이며 생산 Lua/Blueprint/데이터/native DLL은 바꾸지 않았다.

1. 방금 쓴 두 프리셋에서 조이 자리만 글라이더 기능이 없는 같은 팰 한 마리로 바꿔 저장한다.
   나머지 4개체와 Eagle/CatMage의 3↔4 교환은 그대로 유지하고 두 파티 모두 5마리로 맞춘다.
2. **조이가 없는 상태로 게임을 완전히 종료하고 다시 실행**한다. 조이가 있던 초기화 상태가
   남은 실행과 구별하기 위한 절차다. 실제 시험 실행 중에는 조이를 넣거나 소환하지 않는다.
3. 두 프리셋을 3회 왕복하며 매 전환 직후 활공한 뒤 게임을 완전히 종료하고 결과를 알려준다.

```powershell
./Tools/Glider-CauseTrace.ps1 -Operation Collect -BackupName GliderCauseInstall-20260906-083930
```

다음 결과에서 no_warmup 로드·ZSFCAUSE_ROSTER의 조이 부재/같은 나머지 개체·실제 자리
교환·상한을 먼저 확인한다. 이 상태에서도 재현되면 조이 존재가 필수는 아니라는 근거가 된다.
미재현이면 같은 새 진단을 유지한 조이 재포함 비교가 필요하다. 새 진단 출력의 타이밍 영향도
있으므로 한 번의 음성 결과만으로 원인을 확정하지 않는다. 모드 전체와 기본 게임의 분리는
별도 대조가 필요하며, 결과 확인 후 다음 비교까지 진행하는 기본 사이클을 유지한다.
