# PalSync 병용 하차 충돌 조사 / 2026-09-13

> 정정(2026-12-23): 이 문서는 0.9.57을 미게시 후보로 적고 있지만, 이후 창작마당에 게시됐다.

## 범위와 실제 설치본

신고자가 `Nevermind it's clashing with the PalSync mod.`라고 정정한 뒤,
사용자가 이 PC에도 PalSync를 구독하고 실제 호환성 조사를 요청했다.
댓글 작성자의 파일을 받거나 과거 다른 충돌 덤프를 이번 원인으로 사용하지 않는다.

- PalSync 2.6.8.1, Workshop ID `3609943545`, 작성자 Primarinabee.
- 실제 구독 경로: `E:/SteamLibrary/steamapps/workshop/content/1623730/3609943545`.
- 원본 `Scripts/main.lua` SHA256:
  `F5CD00DE415B710138F7E48EA90EFF166D703DC5F3EE9E9437604F9FA1BE6F17`.
- 병용 기준선은 설치된 ZoeSupportFire 0.9.56이며 service SHA256은
  `0EBEA650C852A5D8FAB2D91336B528041F597854982C2BB97B201109603086B1`.
- 이전 자체 수명 보완 0.9.57 소스와 미게시 ZIP은 별도 후보이다.
  해당 보완에는 아래 중복 SetRidingFlag 제거가 없으며 PalSync 해결로 간주하지 않는다.

## 실제로 겹치는 코드

PalSync의 Lua는 10줄이다. 공용
`/Script/Pal.PalRideMarkerComponent:SetRidingFlag`에 훅을 등록하고,
`RideMarker.Rider:get()`의 결과에 곧바로 `GetOuter()`를 호출한다.
팰 종류·스킨·모드 소유권 조건과 유효성 검사가 없으며, 하차 여부를 확인하기도
전에 탑승자를 읽는다. false인 경우 보관한 플레이어를 300ms 뒤
`SetActorScale3D({X=1,Y=1,Z=1})`로 복원한다.

ZSF의 `destroy_session_ride_marker()`는 자체 생성한 marker를 정리할 때
`SetRidingFlag(false)`를 추가로 호출한다. 일반 하차의 호출자는
`restore_passengers()`이며, 이미 `native_get_off()`가 native 소유권 해제를
확인한 뒤 이 정리에 도달한다. marker의 weak Rider가 비었다면 이 추가 이벤트가
PalSync의 무조건 `GetOuter()` 접근을 다시 실행한다.

직접 호출자는 3곳이다. 일반 하차는 native GetOff 완료 뒤이고,
`finish_session_owned()`도 탑승 상태가 있었다면 먼저 하차 완료를 요구한다.
조이 객체 교체 시 `ensure_partner_component()`에서 이전 marker를 정리하는
경로에는 이미 하차했다는 명시적 검사가 없다. 따라서 모든 호출이 이미 false라고
단정하지 않는다. 다만 SetRidingFlag만으로 정상 GetOff를 대체할 근거도 없다.
빌려 쓴 marker는 `ride_marker_created=false`이므로 이 정리의 변경 대상이 아니다.

## 현재 바이너리로 확인한 위험

- 현재 Palworld 1.0.4 EXE의 Rider descriptor는 `WeakObject`, offset `0x62C`다.
  `Rider:get()` 자체는 올바른 weak-pointer API이며 generic UObject unwrap 오류가 아니다.
- 현재 UE4SS는 빈 weak 참조를 Lua nil이 아닌 무효 UObject wrapper로 반환한다.
  `GetOuter` 바인딩에는 null 검사가 없어 이 wrapper의 접근은 native AV 후보다.
  Lua `pcall`이 있다는 이유로 안전한 Lua 오류 처리라고 볼 수 없다.
- 설치 DLL과 일치하는 UE4SS 소스에서 `ExecuteWithDelay`는 async 작업으로 실행된다.
  PalSync의 scale 변경은 게임 스레드로 재진입하지 않으며, 지연 후 유효성 검사나
  회수·맵 전환에 따른 취소도 없다. 중복 이벤트와 별개로 남는 객체 수명·스레드 위험이다.

현재 EXE descriptor와 DLL export, 소스 위치와 해시는
`Build/PalSyncCompatibility-20260913/native-contract.md`에 보존했다.
정적 위험을 신고자의 실제 크래시 스택으로 확대하지 않는다.

## 제외한 직접 충돌

PalSync에는 native DLL이 없다. PAK 1,111항목은 `FusionMounts/` 1,109개와
`PalSyncAstralym/` 2개뿐이며 stock·Zoe·GrassBoss 경로 덮어쓰기는 없다.
MovementAdjustment의 167개 대상은 해당 모드의 커스텀 클래스이며 조이·플레이어·
GetOff 대상 수정은 확인되지 않았다. 이 자료에서 PAK 덮어쓰기나 native inline
hook 중복은 원인으로 확인되지 않았다.

## 실제 훅을 불러온 계약 모형 비교

원본 PalSync main.lua를 그대로 로드하고, weak 참조 해제 뒤 반환되는 무효 UObject를
`IsValid=false`와 위험 `GetOuter` 접근 카운터로 모형화했다. native 접근 위반을
강제로 발생시키지 않고 Lua 오류로 끝내어 두 구현을 비교했다.

| 구현 | 정리의 추가 false 이벤트 | 위험 GetOuter 접근 | detach / destroy |
| --- | ---: | ---: | ---: |
| 현재 ZSF service | 1 | 1 | 1 / 1 |
| 메모리 후보: 해당 호출 1개 제거 | 0 | 0 | 1 / 1 |

양쪽 모두 정상 native 하차의 PalSync scale 복원은 1회 유지됐고,
빌려 쓴 marker는 변경하지 않았다. 생산 파일 불변·Lua 구문 검사도 통과했다.
**이 결과는 실제 CTD 재현이 아닌 무효 객체 접근 계약의 모의 비교다.**
초기 `reproduce-original.lua`는 weak 결과를 nil로 단순화했으므로 실제 ABI 근거는
후속 `weak-rider-contract-test.lua`와 native 검증을 사용한다.

## 원본 병용의 실제 크래시

구독만 된 PalSync는 공식 모드 관리에서 비활성 상태였다. 기존 선택을 유지하고
PalSync만 활성화한 뒤 공식 재시작을 수행했다. PID 5168 로그에 PalSync Lua 시작과
SetRidingFlag 훅 등록을 확인했다. 다른 활성 모드도 있으므로 두 모드만의 격리 실행이라고
표현하지 않는다.

PID 5168은 전용 월드 `조이 vs 릴린 모드 테스트` 진입 뒤 E로 조이를 소환했고,
첫 F는 프록시 준비, 두 번째 F에서 헬리콥터가 잠깐 보인 뒤 종료됐다.
**별도 하차 입력은 하지 않았고 완료된 하차는 0회다.** 이번 로컬 결과는
탑승 전환 중의 크래시이며 신고자의 하차 시나리오와 동일하다고 단정하지 않는다.

새 크래시 GUID는 `UECC-Windows-C09282ED44CE4FE3D9EF8C88346F6ED6_0000`이며,
실행 약153초 후 읽기 주소 `0x20`의 native 접근 위반이다. 일치하는 UE4SS PDB로
`UE4SS+0x271CC7`이 GetOuter 바인딩임을 확인했다. 빈 remote UObject로부터
Outer 필드 주소 `0x20`을 얻은 뒤 값을 읽다가 실패했다.

스택은 게임 스레드의 Lua 예약 작업 → Lua UFunction 호출 → UFunction **prehook** →
GetOuter 순서다. 따라서 이 실제 실패는 앞서 발견한 무효 Rider 접근과 일치하며,
300ms 뒤 scale 변경 콜백의 실패로 분류하지 않는다. 미니덤프에 Lua heap과 함수명
페이지가 없어 정확한 Lua source/line 및 바깥 호출자를 직접 회수하지는 못했다.
이 실행 로그의 SetRidingFlag 훅 등록은 PalSync 시작 직후 1건이다.

원본 로그·runtime 기록·크래시 XML과 덤프는 `baseline-live/`에 보존했다.
심볼 해석은 `baseline-live/crash-analysis.txt` 및 `crash-cause.md`를 참고한다.

## 단일 변경 실게임 비교

비교 후보는 0.9.56 기준선에서 위 false 호출만 제거한 별도 파일이다.
기존 0.9.57의 다른 수명 보완을 섞지 않아 한 변경의 효과를 비교한다.
`Build/PalSyncCompatibility-20260913/single-change-candidate/service.lua`, SHA256
`696A69896F51705E768A2BCE9CB7EAAD3F8971822E1BF11D2B5136D0590AFB7F`.
헬리콥터 기존 동작 검사를 이 파일로 로드하여 통과한 뒤, 게임 OFF 상태에서
Native·Workshop의 service 2파일만 임시 적용했다. 원본 2파일과 해시를 백업했고
PalSync Lua는 수정하지 않았다.

크래시 보고 창이 남아 첫 재실행을 막았으므로, 이번 실행에서 생성된
CrashReportClient PID34620의 경로·시작 시각을 확인하고 CloseMainWindow로 닫았다.
후속 재실행 PID2648에서 Native service와 PalSync 원본 해시를 다시 확인했다.

후보는 원본이 종료됐던 같은 F1000ms 입력 구간을 통과했다. 다만 긴 F 입력은
탑승과 하차가 한 번에 이어질 수 있어 이를 별도 하차 성공 횟수로 세지 않았다.
이어 헬리콥터 및 `F 내리기` HUD를 먼저 확인하고 따로 하차 입력을 보내
**3회의 구분된 탑승→하차, CTD0회**를 확인했다.

1. 일반 탑승 후 별도 하차.
2. 같은 조이 재탑승, 더블클릭 사격 입력 후 별도 하차.
3. E 회수로 inactive 확인, 재소환·탑승 확인 후 별도 하차.

세 하차 뒤 조이와 기본 소총이 유효하고 AI는 standby/follow, 사격 및 트리거
3종은 false였다. 사격 입력 접수를 실제 총탄 발사 증명으로 확대하지 않는다.
원본에서 보인 충돌 지점을 단일 호출 제거로 통과하고 후속 승하차도 통과한 것은
이 PC의 충돌 경로를 뒷받침한다. 신고자 PC의 정확한 스택이나 모든 PalSync 기능의
호환성을 검증한 결과로 일반화하지 않는다.

원본·설정·해시와 실험 결과는 `Build/PalSyncCompatibility-20260913/`에 보존한다.

## 소스 및 배포 후보 검사

소스 0.9.57에도 정리의 false 호출 한 개만 제거했다. 기존 자체 수명 보완은 유지했다.
새 `p3_helicopter_ride_marker_compatibility_test.lua`는 실제 운영 helper를 불러와
정상 하차 뒤 정리, 미탑승 marker 정리, borrowed marker 보존, 반복 정리,
정상 외부 scale 복원 보존을 검사한다. 변경 전 3 PASS/2 FAIL에서 변경 후 5 PASS다.
기존 테스트에서 해당 호출 문자열을 강제하던 검사만 이 행동 검사로 대체했다.

전체 Lua 구문123·독립70·통합76항목 PASS. 소스 헬기·PAK·native 계약과
배포39Lua lint/bootstrap 검사도 PASS다. 최초 배포 검사는 병렬 검사의 공용
usmap 파일 잠금 때문에 실패했고, 먼저 시작한 검사가 끝난 뒤 단독 재실행으로 통과했다.
자산 decode 내용 변경은 없으며 해당 실패 로그도 별도 보존했다.

최종 미게시 0.9.57 ZIP:
`Release/ZoeSupportFire-0.9.57-Workshop.zip`, SHA256
`2A47D08B1671EF5041C48FDB95852C92ACFD269398C03B29F28C0A48733A7514`.
service SHA256은 `9FA767B030BD3B493CF08978FE3A13F09A398BA4588795B2628C8DEE9E9B3803`.
ZIP60항목 전부 stage와 해시 일치. 이전 미게시0.9.57 대비 service와 변경 내역
2파일만 바뀌었고 추가/삭제0, DLL·두PAK·Schema는 동일하다.
이전 ZIP은 `before/ZoeSupportFire-0.9.57-pre-PalSync.zip`에 원래 해시 그대로 보존했다.

실게임 단일 변경 후보는 0.9.56 기반이므로 위 최종 0.9.57 전체의 실게임 실행과
구분한다. PalSync의 원본 Lua·자산·메타데이터는 수정하지 않았다.

## 최종 설치와 종료

- 후보 PID2648은 타이틀 복귀와 게임 종료·확인 메뉴 입력을 모두 수락했고,
  후속 runtime 및 프로세스 검사에서 OFF를 확인했다. 새 크래시0·ZSF ERROR0,
  Lua 오류/AV 검색0이다. 최종 로그 SHA256은
  `7D3E7A4B29EF3715A85918333B0A4B497DA5D371D9A9ADC317B05145CC3B6D48`.
- 로컬에는 실제 비교한 **0.9.56 + 중복 호출 제거** service를 유지한다.
  Native·Workshop 각1파일이며 나머지 생산 파일은 이전과 동일하다.
  전체97파일 비교에서 의도한 service2파일 외 차이0이다.
- PalSync 활성화는 유지한다. Native·Workshop main.lua 둘 다 원본 F5CD… 해시다.
  임시 Inspector만 로드 경로 밖으로 옮기고 등록을 제거했다. 기존 Win64 IPC는 보존했다.
- 최종0.9.57 ZIP은 소스의 자체 수명 보완까지 포함한 **미게시 배포 후보**이며,
  로컬 단일 변경 비교본과 구분한다. Steam 업로드·세이브 직접 편집/삭제는 하지 않았다.
- `candidate-live/summary.json`, `candidate-live/runtime-receipts.json`,
  `candidate-live/UE4SS.log`, `final-runtime-state.json`, `package-verification.json`
  에 결과와 최종 식별자를 보존했다.
