# 글라이더 요청 원인 대조: baseline 및 선택적 비활성 결과

최신 상태: 2026-09-06 12:21 standalone에서도 stale 2건, 사용자 정상.
비교 진단 정리·정상 조이 모드 복원 후 사용자 요청으로 0.9.50 워크숍 준비 완료·미게시.
현재 상태는 `docs/17_GLIDER_WORKSHOP_PREP_20260906.md`. 아래는 이전 비교 기록이다.

최신 상태: 2026-09-06 07:43 조이 고정/Eagle 슬롯 교환에서 사용자 정상, 요청 8건,
stale 차단 3건(시작 1/교환 2)을 확인했다. 같은 두 프리셋의 no_warmup을 적용했고
실게임 결과는 대기 중이다. `docs/14_GLIDER_SLOT_TRANSITION_20260906.md`를 따른다.
아래는 앞선 비교 기록이다.

최신 상태: 2026-09-06 07:29 새 baseline 실행도 사용자 정상, 최초 요청 2건 정상 완료,
낡은 완료 차단 0건이다. Eagle은 같은 개체/슬롯을 유지했다. 요청한 프리셋 시험의
실제 UI 조작 방식은 확인 답변 대기이며 구성 표본만으로 단정하지 않는다.
현재 baseline을 유지하고 조이를 고정한 채 Eagle 슬롯 4↔3만 교환하는 다음 비교를 준비했다.
다음 슬롯 비교 결과는 대기 중이며
`docs/13_GLIDER_NO_WARMUP_20260906.md`를 따른다.
전체 비활성 사용자 정상 결과와 조이 파티 유무 관찰은
`docs/12_GLIDER_FULL_MOD_OFF_20260906.md`에 기록했다. 아래는 앞선 부분 제외 결과다.

다음은 2026-09-06 06:13 시점의 기록이다. baseline·no_restriction·no_helicopter 모두 사용자 결과는
**문제없음**이었다. 세 실행 모두 낡은 요청을 보호 장치가 차단했다. 제한 후크와
헬기 서비스 실행이 없어도 같은 충돌이 발생했지만, 조이 모드 전체를 제외한
비교는 아직 없다. 06:13에 마지막 로그를 보관한 뒤 진단을 회수했고, 헬기 기능과
기존 보호 코드가 포함된 설치 직전 구성을 복원했다. 새 비교 프로필은 설치하지 않았다.

## 실행 및 기록 완전성

- 실행 PID 25768, native 기록 TID 18708. trace 시작 00:05:53.440,
  Lua baseline PROFILE_INSTALLED/BOOTSTRAP_READY 각각 00:06:21.576/21.622.
- 설치 DLL `3F782CD95EB02E94279F5001D4339985BB5821AE8F96674368DCE08078487B76`.
  실제 설치 3파일은 baseline manifest와 일치했다. 게임 종료 상태에서 수집했다.
- 자료: `Build/GliderCauseInstall-20260906-000011/Session-20260906-000857/`의
  `glider-cause-trace.log`, `zoe-glider-guard.log`, `UE4SS.log`, `events.csv`.
- native 64행: 요청 12, 캡처 복사 24, 요청 복귀 12, 완료 12, 시작/모듈 4.
  Lua 마커 61행. native 상한/비활성/불완전 표시 없음. 전체 12개 완료에서
  pending weak/path 후보가 유일하고, 동일 요청 내 복사 반환 Capture 주소가
  실제 완료의 Capture 주소와 각각 정확히 일치했다. 주소만으로 연결하지 않았다.
- STOP/TRACE_STOP은 없다. 종료 callback의 실행 여부는 이 로그로 증명하지 않는다.
  관찰된 요청 12개가 모두 완료된 것과 프로세스 종료는 별도로 확인했다.

## 확정된 요청 및 완료 순서

같은 component `000001D55E557C00`, weak `166722:32682`에서의 기록이다.
Good은 일반 장비 `BP_Glider_Good`, Eagle은 `BP_Glider_Eagle_Tier1` 경로다.
ID는 관찰 번호이지 엔진-issued token이 아니다. 시각은 local time이며,
동일 ms의 순서는 ordinal/QPC를 기준으로 확인했다.

| 요청 쌍 | Good 요청 | Eagle 요청 | 완료 순서/보호 결과 |
| --- | --- | --- | --- |
| 3 / 4 | 00:07:19.099 | 19.144 | Eagle 허용 19.186 → Good 차단 19.217 |
| 5 / 6 | 00:07:26.824 | 26.883 | Eagle 허용 26.889 → Good 차단 26.915 |
| 7 / 8 | 00:07:35.073 | 35.116 | Good 차단 35.155 → Eagle 허용 35.155 |
| 9 / 10 | 00:07:43.144 | 43.192 | Good 차단 43.198 → Eagle 허용 43.198 |
| 11 / 12 | 00:07:51.457 | 51.500 | Good 차단 51.541 → Eagle 허용 51.541 |

- 시작 시 요청 1/2는 Good→Eagle이 각각 당시 선택과 맞아 허용됐다.
- 프리셋 중 Good 요청 5개는 완료 시 현재 선택이 Eagle이어서 적용 전에 차단됐다.
  **그중 2개는 Eagle 완료 뒤 Good이 오는 역전까지 직접 확인**했다. 나머지
  3개는 Eagle 선택 후/완료 전의 낡은 Good 결과이며, 이를 모두 'Eagle 적용 뒤
  덮어쓰기 5번'이라고 표현하면 부정확하다.
- guard 관측 합계는 정상 허용 7 / stale 차단 5 / expired 0. guard 비활성 없음.
  실제 사용자 체감 정상과 일치하며, 이전 Lua 사후복구만의 성공이 아니다.
  이 실행의 recovery 표본은 Eagle 현재 연결을 보였고 불일치 재선택 로그는 없다.
- 두 프리셋의 Eagle parameter `2012416032832` 및 handle `2016490190080`은 같았고
  슬롯은 4↔3이었다. 복구 표본에서 한쪽 프리셋에는 조이가 없었다. 다만 프리셋
  사이 모든 중간 슬롯 상태를 기록한 것은 아니므로 '모두 팰박스로 이동'까지
  단정하지 않는다.

## 요청 발행 경로에서 추가로 좁힌 것

요청 2~12의 요청 진입 스택은 동일했다. 기록된 native 호출/현재 바이너리의
등록 name/function 쌍을 연결해 다음 구간을 확인했다.

- `0x2C741E0`의 character 초기화 경로 → `0x2E329B0`의 초기화 상태 delegate
  broadcast → exec `0x2A56BF0` → `0x2C710C0` → delegate → exec `0x292DF00`
  → `0x2C1C130` → 공통 글라이더 선택 `0x2C10890` → 요청 `0x2C1A090`.
- 등록 테이블 `0x765FEF0`는 `OnCompletedAllCharacterInitialized` → `0x2A56BF0`.
  이 호출 경로가 실제 요청 스택의 `2A56C65`/`2C710F2`와 일치한다.
- `0x292DF00`은 `OnUpdateOtomoHolderInitialized` 및 `OnUpdateInventoryContainer`
  두 이름이 공유한다 (`0x747EDF0`/`0x747EDE0`). 이 주소 하나만으로 둘 중 어느
  reflected 이름이었는지 확정하지 않는다. 상위의 파티 초기화 완료 경로는 확인됐다.
- 이 스택은 모드 관찰 프레임 다음에 게임의 초기화/글라이더 경로가 이어진다.
  요청 3은 00:07:19.099에 시작했고 새 회차의 조이 파트너 준비는 20.406부터다.
  그 준비 호출이 이 요청을 동기로 직접 만들었다는 설명은 맞지 않는다.
  앞선 조이 처리의 영향, 선택 중 이미 반환된 제한 조회 후크, 비동기 영향까지
  배제하는 증거는 아니다. 스택 길이 24개 및 Lua 구간별 상한도 고려한다.

따라서 '늦은 완료가 최신 선택을 덮는 메커니즘'은 이제 요청부터 확인했다.
하지만 '조이 모드의 어느 개입이 이를 유발했는가'는 그대로 대조가 필요하다.
게임 내부 함수에서 요청했다는 사실만으로 조이가 무관하거나 바닐라 단독 버그라고
결론내리지 않는다.

## 다음 B 비교: no_restriction

공통 글라이더 선택이 사용하는 `IsRestrictedByItems`의 조이 후크 등록 한 곳을
정확히 생략한다. 이 처리는 평소 조이 대상으로만 반환값을 바꾸지만 공통 함수에
연결되므로, 등록 자체가 요청/선택 양상의 필요 조건인지 먼저 비교한다.

- 기존 워밍업·파트너 준비·전투·피해 옵션·guard·Lua 복구는 유지한다.
  헬기 기능 전체나 데이터/PAK를 끄는 비교가 아니다.
- baseline 로그 확보 후 원본 3파일을 복원하고 이미 준비/검사된 B 산출물을 설치했다.
  baseline 임시 파일은 `Build/GliderCauseInstall-20260906-000011/RetiredDiagnostic/`
  에 보관했다. 삭제/전체 모드 롤백은 하지 않았다.
- 새 백업 `Build/GliderCauseInstall-20260906-001636/manifest.xml`.
  DLL과 helper는 baseline과 동일. B 진입점 SHA
  `464AB5F603A9B10A2FE853D41D825F7AAB19F84EF8273C0245090CE980FD30F4`.
- 보호 Lua 14개 일치, 생산 DLL `E16C7442…0142B`/main `CA5AF05F…ADFEB`,
  생산·설치 PAK, 기존 ZIP, mods.txt 해시 유지. Steam/게임 실행·세이브 조작 없음.
- 이번 회차에는 이미 검증된 프로필/바이너리와 입력 소스 해시 일치를 확인했다.
  프로필 테스트 재실행은 현재 제한된 셸 PATH에서 `lua`를 찾지 못해 실행하지
  못했다. 지난 Prepare의 검사 PASS를 이번 재실행 PASS로 표현하지 않는다.
- B 실게임 결과는 아직 없다. 동일 월드·동일 두 프리셋·왕복 3회 및 즉시 글라이딩,
  전투/헬기/옵션 변경 없이 시험한다. 끝나면 게임을 완전히 종료하면 된다.
  증상이 없어도 stale 요청/차단을 비교하며, 한 번 차단이 없었다고 인과를 확정하지 않는다.

이 결과는 다른 헬기 메뉴 재진입/귀환/사격/탑승 피해 옵션의 실게임 PASS를 대신하지 않는다.

## 2026-09-06 00:24 B 결과: 제한 후크 없이도 같은 요청/역전 발생

사용자 결과 “문제 없어”. 종료 확인 후 수집한 자료:
`Build/GliderCauseInstall-20260906-001636/Session-20260906-002444/`.
PID 17684, native TID 33816, 설치 3파일은 B manifest와 일치했다.

- Lua `PROFILE_INSTALLED` 00:21:46.6129499,
  `HOOK_NOT_REGISTERED` 46.6147177, `BOOTSTRAP_READY` 46.6503097.
  정확한 `zsf_helicopter_partner_restriction` 등록 생략이 실제 실행됐다.
  이 실행에서 `IsRestrictedByItems` native 후크 등록 및 RESTRICTION_OVERRIDDEN
  기록은 없다. 단순 설정값만 보고 비교 활성으로 인정한 것이 아니다.
- native 74행, Lua 마커 47행. 요청/복귀/완료 각각 14개, 캡처 복사 28개.
  완료 14개 모두 유일 pending weak/path 키 및 해당 복사 반환 Capture 주소와
  일치했다. 기록 상한/불완전/guard 비활성 없음. STOP 기록은 이번에도 없다.
- 정상 허용 8, Good stale 차단 6. 쌍 3/4는 Eagle 00:23:25.016 허용 뒤 Good
  25.040 차단, 쌍 7/8은 Eagle 38.334 허용 뒤 Good 38.364 차단으로,
  **2회 완료 역전**을 다시 확인했다. 나머지 4쌍은 Eagle 선택 후 완료 전 차단.
- 요청 2~14의 게임 프레임 전체 순서는 baseline 요청 2와 같았다. 모듈 ASLR에
  따른 observer 절대 주소는 제외하고 game RVA 열을 비교했다.
  `OnCompletedAllCharacterInitialized`에서 공통 글라이더 선택으로 이어진다.

결론: **이 요청/완료 불일치는 조이의 해당 제한 후크가 없어도 발생한다.**
'그 후크가 있어야 이 문제가 생긴다'는 설명은 이번 대조로 반박된다. 단순 무증상
대조가 아니라 내부 요청/역전이 계속 발생한 양성 증거다. 따라서 같은 후크의
baseline 복원 시험을 즉시 반복하는 대신 다른 후보 범위로 진행한다.
역사적 모든 영향/빈도 변화나 모드 전체의 무관함까지 증명한 것은 아니다.
baseline은 프리셋 관련 요청 쌍 5개, B는 6개이므로 총 차단 5→6만으로 악화나
발생률 차이를 주장하지 않는다.

## 2026-09-06 00:29 다음 비교: no_helicopter

- 개별 제한 후크가 필수 원인이 아닌 것을 확인했으므로, 다음은 헬기 서비스
  실행 묶음을 제외해 파트너 준비/헬기 후크/동작의 영향을 넓게 좁힌다.
  이미 준비한 `no_helicopter`의 기존 `helicopter_enabled=false` 한 옵션만 바뀐다.
  워밍업·조이 전투·일반 파티 관찰·native guard·Lua 복구·PAK/데이터는 유지한다.
  **조이 모드 전체 제거 대조가 아니다.**
- 현재 소스의 start_services/party dispatch/파트너 predeployment feature gate를
  확인했다. 시작하지 않은 헬기 서비스의 active=false가 수명 callback의 실작업도
  막는다. Mod Options의 사용자 설정을 바꾸거나 저장하지 않는다.
- 로그 수집 후 B의 세 진단 파일만 원본으로 복원했다. B 임시 파일은
  `Build/GliderCauseInstall-20260906-001636/RetiredDiagnostic/`에 보관했다.
  새 비교 백업 `Build/GliderCauseInstall-20260906-002900/manifest.xml`.
- DLL `3F782CD9…87B76` 및 helper `85D6B6D9…6A64A`는 앞선 두 실행과 동일하다.
  새 main SHA `A2FB6AD0284FC701A7006E9D42C1571AC0EEAEDE0F0017A55B3B1C66A6D33BBB`.
  설치/보호 Lua 14개 검증, native 입력 소스 해시 일치. 이미 검사된 산출물을
  사용했으며 새 native/생산 Lua 코드는 변경하지 않았다.
- 다음 실게임 활성/결과는 아직 없다. 동일 월드·동일 프리셋 왕복 3회/즉시
  글라이딩만 시험하고 종료한다. 이번에는 헬기 기능이 일시적으로 비활성이다.
  게임을 켜 둔 채 기다릴 필요 없다. Steam·창작마당·세이브는 수정하지 않는다.

## 2026-09-06 06:13 C 결과: 헬기 서비스 없이도 같은 충돌 발생

사용자 보고: “실게임 결과 문제 없음”. 게임 프로세스가 종료된 것을 확인하고
`Build/GliderCauseInstall-20260906-002900/Session-20260906-061315/`에 로그 3개와
설치 manifest를 수집했다. 요청 대조 결과는 같은 폴더의 `events.csv`,
`analysis.json`에 기록했다. 설치 3파일은 no_helicopter manifest와 일치했다.

### 진단 활성 및 관찰 범위

- PID 3712, native TID 3724. TRACE_START는 06:10:26.220.
  no_helicopter PROFILE_INSTALLED는 06:10:56.8059385,
  BOOTSTRAP_READY는 56.8610326이다.
- 해당 프로필은 `helicopter_enabled=false`로 기존 서비스 시작·파티 dispatch·
  파트너 준비의 feature gate를 닫는다. 실제 Lua 마커 6개에는 워밍업의
  spawn/load_helper_class만 있었고, 헬기 파트너 준비/제한 override는 없었다.
  IsRestrictedByItems native 후크 등록도 없었다. 설정 문자열만으로 성공 처리한
  것이 아니라 설치 해시, 성공한 bootstrap, 현재 gate 코드와 실행 기록을 대조했다.
- native 64행: 요청 12, 캡처 복사 24, 요청 복귀 12, 완료 12, 시작/모듈 4.
  완료 12개 모두 유일한 미완료 weak/path 키와 해당 요청의 복사 반환 Capture
  주소가 일치했다. ordinal 연속/QPC 순서, 동일 PID/TID 및 요청 component도 확인했다.
- 요청/기록 상한 도달, incomplete, guard 비활성은 없었다. STOP/TRACE_STOP은
  이번에도 없으므로 종료 callback 실행을 증명하지 않는다. 요청 12개 완료와
  실제 프로세스 종료는 별도 확인했다. 수집 UE4SS.log의 ZSF ERROR 및
  Fatal error/EXCEPTION_ACCESS_VIOLATION 표시는 0건이다.

### 요청 충돌과 보호 결과

같은 component `000001FE5F6D9400`, weak `166729:32667`에서 관찰했다.

| 요청 쌍 | Good 요청 | Eagle 요청 | 완료 순서/보호 결과 |
| --- | --- | --- | --- |
| 3 / 4 | 06:11:44.345 | 44.390 | Eagle 허용 44.429 → Good 차단 44.455 |
| 5 / 6 | 06:11:51.974 | 52.022 | Good 차단 52.028 → Eagle 허용 52.028 |
| 7 / 8 | 06:12:00.946 | 00.990 | Good 차단 01.031 → Eagle 허용 01.031 |
| 9 / 10 | 06:12:08.848 | 08.898 | Eagle 허용 08.905 → Good 차단 08.937 |
| 11 / 12 | 06:12:14.408 | 14.451 | Good 차단 14.491 → Eagle 허용 14.491 |

- 정상 허용 7, 낡은 Good 차단 5, expired 0. **2회는 Eagle 완료 뒤 Good이
  도착하는 역전**이며 나머지 3회는 Eagle 선택 후 완료 전 차단이다. 동일 ms의
  선후는 ordinal/QPC로 확인했다. 이 5회를 모두 실제 덮어쓰기로 표현하지 않는다.
- Lua의 party_glider_recovered/party_glider_recovery_unverified는 0건이다.
  이번 사용자 정상 결과는 사후 재선택 복구만으로 설명되는 결과가 아니다.
- 요청 2~12의 game RVA 스택 순서는 baseline 요청 2와 모두 일치했다.
  앞서 확인한 OnCompletedAllCharacterInitialized → 공통 글라이더 선택 경로가
  헬기 서비스 제외 상태에서도 유지됐다. ASLR에 따른 모드 절대 주소는 비교에서 제외했다.

결론: **현재 헬기 서비스 실행은 이 요청 충돌/완료 역전의 필수 조건이 아니다.**
앞선 제한 후크 제외보다 넓은 범위를 배제했다. 이미 제외한 서비스 내부의
파트너 준비만 다시 끄는 시험은 이 결과에 비해 새 정보를 주기 어렵다.
다만 워밍업·전투·일반 파티 관찰·native bridge/guard·Lua 복구·PAK/데이터와
다른 모드는 남아 있었다. 게임 내부에서 요청/완료됐다는 사실과 이 대조만으로
조이 모드 전체 무관 또는 바닐라 단독 결함이라고 결론내리지 않는다.
전체 조이 모드가 없는 조건에서의 비교는 아직 미실행이다.

### 진단 회수 및 현재 설치

- 로그 보관 후 C 진단 3파일만 설치 시점 원본으로 복원했다. 진단 DLL/main/helper는
  `Build/GliderCauseInstall-20260906-002900/RetiredDiagnostic/`에 보관했다.
  기존 정상 기능 전체를 과거 릴리스로 덮어쓰지 않았다.
- 복원 대상은 생산 DLL `E16C744245C55F5B6F4761A9980E4EEF0356F25449E62898F8C9E239C120142B`
  및 main `CA5AF05FD344F73433F2F54FFD6208706C3C78871BEC74C7774CB435376ADFEB`이다.
  헬기 기능은 다시 켜지고, 기존 native guard·Lua 복구·탑승 피해 옵션은 유지된다.
- 보호 Lua 14개와 원래 보존 대상으로 지정된 8파일의 해시를 확인했다.
  no_warmup의 기존 산출물도 native 입력 7개 및 helper/template 일치를 확인했지만
  설치하지 않았다. 새 생산 코드/자산 수정이나 빌드/계약 테스트 재실행은 없었다.
- 현재 게임은 종료 상태이며 비교 진단은 비활성이다. 이번 결과는 헬기 소환·탑승·
  귀환·사격·피해 옵션 전체를 새로 실게임 통과했다는 뜻이 아니다.
