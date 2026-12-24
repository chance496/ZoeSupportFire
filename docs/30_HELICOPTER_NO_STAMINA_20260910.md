# 헬기 SP 차감 사전 차단 / 0.9.53

## 요청과 원인

사용자가 주기적인 SP 복구보다 처음부터 소모하지 않는 구현을 요청했다.
기존 복구는 별도 타이머 없이 기존 0.5초 전투 상태 확인에 연결돼 있었으나,
매번 GetSP/GetMaxSP와 플래그를 읽었다. 이번에는 이 SP 조회·복구를 제거한다.

현재 설치된 Palworld 1.0.4.102642 실행 파일을 실행하지 않는 데이터로 분석했다.
PE timestamp 0x6A97E443, SizeOfImage 0x0A011000. 과거 dump 주소를 재사용하지 않았다.

- 현재 등록된 PlaySkill → native 0x3161B10은 RideWazaStaminaRate와 월드 소비율을
  곱하고 SP를 뺀 뒤 0x3161CDB에서 SetSP 0x2C2C510을 직접 호출한다.
- SetSP 등록 exec 0x28B7170도 0x28B71E0에서 같은 body를 호출한다.
- 해당 스킬 비용 경로와 SetSP body는 bIsInfinitySP를 확인하지 않는다.
  따라서 기존 무한 플래그만으로 스킬 비용을 막지 못한 신고·실게임 결과와 맞는다.
- GetSP body와 현재 reflected SP descriptor가 raw int64 필드 0x4B0을 가리킨다.
  SetSP ABI는 RCX=parameter, RDX=raw int64 값. 감소 요청을 body 진입 전에 막으면
  SP 쓰기뿐 아니라 소진 과열 처리와 delegate도 발생하지 않는다.

분석 증거는 `Build/HelicopterNoStamina-20260910/native-analysis/`에 보존한다.

## 구현과 범위

NativeBridge에 SetSP body의 검증된 18바이트 진입부 훅을 추가했다. 원본 통과 시
네 개 인자 레지스터를 모두 보존하며, 증가·동일값·다른 캐릭터는 원본을 실행한다.

Lua는 최초 SP snapshot/초기화 후 native Acquire를 한 번 호출해 정확한 parameter
주소와 단조 증가 lease를 연결한다. 기존 주기 경로는 세션의 Lua 값만 비교한다.
실제 감소 사건에서만 exact parameter를 선별한 뒤 현재 탑승·세대·맵·객체 별칭·lease를
Lua로 검증한다. UObject 검색이나 GetSP/GetMaxSP/ResetSP 호출은 없다.

하차·회수·맵 전환·정리 때 Lua 허가를 먼저 끄고 lease를 해제한다. 정상 하차에서는
해제 뒤 원래 SP와 플래그를 복원한다. 오래된 release는 새 탑승을 해제할 수 없다.
네이티브 Lua stop/bridge 종료도 연결을 비운다. 다른 스레드·잠금 경합·콜백 예외·
수명 변경에는 원본 처리를 통과시킨다. 등록 실패 시 주기 복구로 전환하지 않는다.

UE4SS 현재 named register_function, get_mod_ref 및 IsInGameThreadRaw export를 확인했다.
지연 실행은 별도 hook Lua coroutine이므로 Lua wrapper 포인터 대신 동일 ModRef로
소유권을 판정한다. 최종 구현은 호스트가 Lua와 ModRef를 초기화한 뒤 on_lua_start에서
SP API를 먼저 등록한다. 등록 시에는 게임 스레드를 가정하지 않으며, 첫 유효 Acquire가
Raw 함수의 게임 스레드 판정과 모드 소유권을 통과했을 때만 스레드 ID를 확정한다.
기존 ready 경계도 미등록 상태에서는 등록을 재시도할 수 있다. 전역 게임 소비율·PAK·
PalSchema·스킬 데이터·세이브 파일을 수정하지 않았다.

## 검사

- 신규 Lua 검사: 기존 복구 구현은 첫 차감 차단 FAIL, 무소모 구현은 PASS.
  정상 탑승 확인 100회에서 SP 읽기/초기화/플래그 쓰기/주소 조회/Acquire 추가 호출 0.
  초기 등록 실패·재시도·잘못된 응답·재진입·오래된 lease·해제 실패·수명 경계를 검사한다.
- 초기 네이티브 행동 검사 59개 PASS. 이후 초기 연결·early API 검사를 더한 최종 검사는
  아래 4차 후속 절의 90개다. 실제 source 훅을 private memory와 Lua mock으로 실행해
  exact/foreign, 4인자 통과, 다른 모드의 Lua·OS 스레드, PAGE_NOACCESS, 재진입·교체·
  예외, 등록 1회, 같은 모드의 다른 coroutine, 재시작을 확인했다.
- 현재 실행 파일 identity·등록표·함수 관계·필드·진입부 검사 PASS.
- 전체 Lua 구문 113개·독립 62개·통합 검사 실패 0. 소스 헬기·PAK 검사 PASS.
- 독립 읽기 리뷰에서 확인된 새 결함 없음. 모의 검사는 실게임 전체 조합의 보증이 아니다.

## 실게임 1차

전용 월드 `조이 vs 릴린 모드 테스트`, PID 14396. native lease 1/2가 각 탑승의 첫
시도에서 연결됐다. SP 100000 상태에서 50000 및 0 설정 요청 직후에도 100000이고
과열은 false였다. 플레이어는 250000→247500으로 정상 차감 후 시험 전 값으로 복구했다.
하차 두 번 모두 최초 SP/flags 복원 및 곧바로 100000→99000 차감 통과를 확인했다.

시험 callback wrapper가 제목→월드에서 교체되는 운영 callback을 따라가지 못해
`native_validate_exact_events delta=0` 두 행이 실패했다. 이는 횟수 계측 결함이며
실제 SP 값 검사와 구분한다. 시험 코드만 재연결하도록 수정해 같은 운영 파일로 재확인한다.
첫 시험 코드·설치 main·로그는 `*first*` 이름으로 보존했다. 첫 실행은 게임 메뉴에서
제목 복귀와 종료 확인을 눌렀으며 프로세스 종료를 확인했다.

추가 E/C 슬롯은 비어 있고 선택 목록에는 내부 기술만 있어 장착을 바꾸지 않았다.
일반 스킬 열매 조합, 적에게 준 피해, 장시간 비행/연사의 보증으로 확대하지 않는다.

## 실게임 2차와 동일 객체 참조 재바인드

PID 1296의 첫 탑승에서 반·0 차감 차단, native callback 승인 횟수 2,
플레이어 차감 통과, 하차 복원·즉시 일반 차감 통과를 확인했다.
22:57:37 실제 마우스 입력에서 `BP_NPCAction_WeaponUse`와 추가 차감 차단 1회가
기록됐고 SP 100000·과열 false를 유지했다. 기관총 trigger 기록은 없어 이 실행을
기관총 연사 검증으로 판정하지 않는다.

회수·재소환 후 두 번째 탑승은 lease 2 획득에 성공했지만, 반·0 차감 차단이
실패했다. 이후 current-session 검사도 계속 false였다. 이 실패는 최종 통과로
덮어쓰지 않으며 `UE4SS-second-live.log`와 당시 probe/main을 보존한다.
정상 하차 뒤 게임 메뉴의 제목 복귀·종료 확인으로 종료했다.

실제 `ensure_partner_component()`를 호출하는 회귀 검사에서 같은 native 객체를
가리키는 새 Lua wrapper로 참조가 교체되면 snapshot의 `rawequal` 검사가 거절되고
차감 허용·lease 종료·하차 복원 실패까지 재현했다. 이미 계산한 객체 변경 결과가
참일 때만 조이·플레이어 참조를 교체하는 최소 수정으로 같은 검사가 통과한다.
새 반복 조회나 복구 타이머는 필요하지 않다. 글로벌 callback을 변경하지 않는
진단 probe로 최종 실게임을 다시 검사한다.

## 실게임 3차의 초기 연결 시간 제한

동일 객체 참조 보존 수정본 PID 12936에서는 첫 탑승의 SP 준비 기한 안에 native ready
통지가 도착하지 않아 준비 5회가 실패했다. 시험 probe는 callback을 변경하지 않았다.
이 실행을 무소모 통과로 판정하지 않는다. `UE4SS-third-live.log`와 시험 main 보존.
하차·제목 복귀·메뉴 종료를 실행했다.

네이티브의 기존 60초 초기 연결 제한이 지난 뒤, 월드 전환 중 아직 없는 Lua
callback에 대한 한 번의 연결 시도가 실패하면 요청이 영구히 꺼지는 경로를 확인했다.
실제 생산 함수를 호출하는 fake-clock 검사에서 같은 조건이 실패했다.
같은 Lua 소유자가 살아 있고 아직 ready 전일 때 기존 250ms 요청 간격으로 연결을
재시도하도록 보완했다. update 스레드는 요청 플래그만 세우고 Lua 실행은 기존
게임 스레드 진입점에서만 한다. SP 읽기·복구 루프와는 무관하며 ready 이후에는
초기 연결 시도가 끝난다.

전체 보관 로그를 재확인하면 3차에도 하차 직후 23:14:34 ready가 나타났다.
따라서 시간 제한 결함은 생산 함수 검사로 확인한 별도 실패 경로이며, 3차 실게임의
지연을 그 하나로 단정하지 않는다. ready 통지가 기존 전투·액션 훅 진입에 의존하는
문제도 남아 있었다.

## 실게임 4차와 첫 탑승 초기화

PID 20160, DLL `773B9772E36AD1805FF1C4E7762740046C1447D555473047D10EBC0EE809FB05`.
첫 탑승 SP 준비는 23:25:12 실패, 뒤늦은 native ready는 23:25:21이었다.
회수·재소환 후에는 lease 1/2, current/direct/global 검증 모두 true·불일치 없음으로
반·0 차감 차단 및 하차 복원·즉시 일반 차감을 두 번 통과했다. 23:30:05 기관총
입력·해제와 발사 루프 시작·취소도 기록됐고 SP 100000·과열 false를 유지했다.
23:30:28 시험 probe 정상 완료. 첫 탑승 실패를 숨기지 않고 별도로 남긴다.

현재 UE4SS의 named export `IsInGameThreadRaw`를 등록 계약에 추가했다. 호스트
소스에서 ModRef/Lua 초기화가 on_lua_start보다 먼저인 것도 확인했다. SP API는
Lua 시작 시 등록하되 스레드 ID를 추측하지 않는다. 첫 Acquire에서 실제 게임
스레드임을 Raw 함수와 같은 모드 소유자로 확인한 뒤 ID를 확정한다. 구현상 SP API
등록과 첫 Acquire는 다른 전투 이벤트나 ready 통지에 의존하지 않는다. ready 이전
첫 획득은 생산 함수 mock으로 검사했으며, 실게임에서의 입증과는 구분한다.
소유자 종료 시 전부 해제한다. 실제 생산 함수 검사 90개 PASS. 게임 스레드 밖 획득,
게임 스레드 미초기화, 다른 모드의 획득은 거절하고 등록 실패는 Lua 스택을 복구한다.
현재 UE4SS export/ABI와 실행 파일·수명 검사 및 독립 리뷰 통과.

## 실게임 5차 / 최종 후보

전용 월드 `조이 vs 릴린 모드 테스트`, PID 2404. 최종 DLL
`58CA4DD8EEA2C726D757B3167A913F54B2EE009DBB067751941517210CB54E10`,
service `87990A13E971B2A3779785CE5AD3B5E1E4AA0B29B3503B91E8F343AA30D7125A`.
글로벌 callback을 바꾸지 않는 진단 probe를 사용했다.

- 23:41:16 첫 탑승과 23:43:19 회수·재소환 후 탑승 모두 첫 준비 시도 성공,
  lease 1/2. 반·0 차감 요청 직후 SP 100000 유지, 과열 없음.
- 두 탑승의 현재 세션·직접·글로벌 검증 모두 true, 객체 별칭·세대 불일치 없음.
  플레이어는 250000→247500으로 일반 차감 후 시험 전 값으로 복원했다.
- 탑승 표본 8회 모두 SP 100000·과열 false. 이동 및 기관총 입력/해제 3쌍,
  발사 루프 시작·취소와 release_ok=true 확인. 개별 추가 스킬 E/C 슬롯은 비어
  일반 스킬 열매 조합이나 적에게 준 피해까지 확인한 것으로 확대하지 않는다.
- 하차 두 번 모두 최초 SP/flags 복원 및 곧바로 100000→99000 일반 차감 PASS.
  AI·기본 소총·카메라·지상 상태 복원도 확인했다.
- 23:43:56.022 DISMOUNTING → .198 검증 false/lease=nil → .302 ABSENT →
  .450 복원 PASS. 이때 guard 불일치는 정상 하차 해제이며 객체 교체 결함이 아니다.
- 시험 FAIL 0, SP 준비 실패 0, ZSF ERROR 0. 23:43:56 두 탑승 시험 정상 완료.
  독립 로그 리뷰도 같은 결과를 확인했다.

이번 native ready는 23:40:53으로 첫 탑승보다 앞섰다. 첫 탑승 성공은 실게임으로
확인했지만 ready 이전 획득은 생산 함수 모의 검사 근거와 구분한다. 제목 복귀 시
이전 실행부터 보이던 모드 오류 안내는 다시 표시됐다. 이번 실행에서 크래시로
종료된 것은 아니며, 제목의 게임 종료와 확인 버튼을 누른 뒤 프로세스 OFF를 확인했다.
시험 코드·설치 main·최종 종료 로그는 `*fifth*` 이름으로 보존했다.

## 최종 배포 준비

버전 0.9.53 유지. `Release/ZoeSupportFire-0.9.53-Workshop.zip` SHA256:
`C7E01FD7770E65868A6845BDCBD5D17DA0EF1CD7DAA78A9CF533353C96C1458B`.

- ZIP 58파일 CRC·중복 없음, stage와 모든 파일 SHA256 일치. 배포 Lua 37개 및
  DLL·service·dodge 모두 소스와 일치. 이전 복구 배포본 대비 변경 경로는
  `.workshop.json`, `service.lua`, `dodge_counter.lua`, `dlls/main.dll` 네 개뿐이다.
- Logic PAK `CF3061662BC9E79F3ACD8268390ECB7CD474B4C666CFAEFDF33AD84A83331D17`,
  Native PAK `1EF9AC1853E301E630C98F4B0805BD4FDF8464046AD87C222148183729473016` 유지.
- 최종 소스 헬기·UE4SS 16 export/수명·배포 구문/lint/bootstrap 검사 PASS.
  변경되지 않은 Lua 전체 113구문·62독립·통합 및 최종 native 90개 검사 기록 보존.
- 23:47 두 로컬 설치 payload 각 57파일이 최종 stage와 모두 일치했다.
  WARN·profiler OFF·diagnostics OFF·시험 코드 제외·Inspector OFF·게임 OFF.
  다른 모드 등록은 시험 전 내용과 같고 기존 Inspector 비활성 파일도 보존했다.

검증 기록: `package-verification.json`, `local-final-verification.json`,
`source-helicopter-final.log`, `native-ue4ss-final.log`, `workshop-build-final.log`.
모두 `Build/HelicopterNoStamina-20260910/` 아래에 있다. 기존 복구 ZIP 및 직접
관련 소스·설치 파일은 `before/`에 보존했고 전체 롤백은 하지 않았다.
원격 창작마당 업로드는 실행하지 않았다.
