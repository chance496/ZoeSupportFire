# MCP 직접 안정성 A/B — 가능한 헬기 비교와 설정·진단 복원 완료

실게임 결과·종료 복원 집계 기준: 2026-09-06 14:13 KST. 입력 의미 정정: 13:38 KST.
실행 가능한 헬기 비교·코드 안정화 검증을 완료했다. 개별 팰 글라이더 검증은 미완료이며,
테스트 후 게임을 종료하고 원래 설정·진단 adapter 상태를 복원했다.

사용자 요청은 MCP로 글라이더 A/B와 헬기 하차 CTD를 직접 조사하고, 기존 기능을
유지하면서 확인된 수명·호환성 취약점을 수정하는 것이다. 워크숍 업로드는 보류한다.

원본 A0/A1/A2에서 일반 하차 10회, 수정본 B/C에서 11회, **총 21회 CTD 미재현**이다.
이 중 실제 LMB 기관총 사격 유지 하차는 A2/B/C 각각 3회로 총 9회다.
B의 탑승 상태 타이틀 이동 1회는 일반 하차 21회와 별도이며, RMB 조준 시험을
실제 사격으로 합산하지 않는다. 댓글 CTD의 원인이나 크래시율 개선을 입증한 결과는 아니다.

## 범위와 증거 구분

- 전용 월드 `조이 vs 릴린 모드 테스트`만 사용한다. 세이브 파일 직접 편집/삭제 없음.
- 자료 기준 디렉터리: `Build/RuntimeStability-20260906-123340/`.
- A0/A1/A2/B/C는 에이전트의 실제 입력·MCP 조회 결과다. 사용자에게 새로 받은 플레이 PASS가
  아니며, 단위 검사 PASS를 실게임 결과로 대체하지 않는다.
- 댓글 작성자의 로그·모드 목록·협동/서버 여부·게임 및 UE4SS 빌드는 확보되지 않았다.
  아래 코드 반례를 그 댓글의 실제 CTD 원인으로 확정하지 않는다. 미재현만으로 우리
  모드의 관여를 배제하거나 다른 모드 원인으로 확정하지 않는다.

## 원본 설치에서 확인한 A0/A1

| 실행 | 생산 모드 | 계측 | 직접 수행한 비교 | 확인 결과 |
|---|---|---|---|---|
| A0, PID 3628 | 준비된 원본 0.9.50 | 기존 MCP adapter | 탑승·하차 4회. 이동, RMB 조준 입력 후 하차, 조이 회수→재소환, 마지막 상승 후 하차 포함 | 네 하차 조회 모두 정상 소총·대기 AI·사격 및 트리거 해제. CTD 미재현 |
| A1, PID 2792 | A0와 같은 원본 Lua/DLL | mounted resolver를 보완한 MCP adapter | F+RMB로 조준을 유지한 하차 3회, 반복 소환 및 회수→재소환 포함 | 세 하차 조회 모두 정상 소총·대기 AI·사격 및 트리거 해제. CTD 미재현 |

입력 정정: 현재 `Scripts/zsf/helicopter/service.lua:64`~`68`에서 기관총 발사는
`WeaponUse`의 현재 매핑을 사용한다. 기본 키는 LMB/게임패드 RT이며 RMB는 조준이다.
따라서 A0/A1 및 B에서 F+RMB로 수행한 시험은 **조준 유지 하차** 시험이다.
이 입력을 기관총 발사 중 하차로 분류했던 설명은 정정한다. 과거 캡처 파일명의
`fired`/`firing`도 실제 발사의 근거로 사용하지 않는다. 기존 CTD 미재현과 하차 후
객체 복원 관찰은 유효하다. B의 실제 기관총 사격 유지 하차는 아래 7/8/9번으로
별도 검증했으며 새 원본 A2 및 선택 모드를 제외한 수정본 C와 비교를 완료했다.

`mods-baseline.txt`의 설정 목록에는 ZoeSupportFire·AlwaysWinFishing·RemoteFastTravel·
PalModOptions·PalSchema 및 UE4SS/Blueprint loader가 포함됐다. RemoteFastTravel은
설정에 있는 항목이며 실제 시작 로그는 확인되지 않았으므로 로드된 모드로 단정하지 않는다.
실제 로드된 다른 선택 모드가 남아 있어 순정 단독 실행은 아니다.

원본은 `source-baseline.json`, `ProductionLuaBefore/`, `ProductionNativeBefore.dll`로 보존했다.

- A 서비스 SHA256: `1D8AC0B6FE0DAD8D6164EACF1C7C339F1B9F10F7932F02D50D2F572A11FF10EE`
- A DLL SHA256: `E16C744245C55F5B6F4761A9980E4EEF0356F25449E62898F8C9E239C120142B`

### 하차 후 객체 근거

`A-runtime-receipts.json`의 `runtimeStabilityDismountedA1`~`A4`와
`A1-runtime-receipts.json`의 `A1-dismounted-1`~`3`, 총 7개에서 다음을 확인했다.

- `success=true`, `inspection.complete=true`.
- 유효한 장착 무기 `BP_AssaultRifle_NPC_GrassBoss_C`와 대기 AI `PalAIActionOtomoStandby`.
- `is_shooting`, `trigger.hold`, `trigger.request_pull`, `trigger.shooting_hold` 모두
  읽기 가능하며 `false`.

A1 종료 후 프록시 조회는 `actor_not_found`였다. 이는 해당 조회 시점에
`BP_ZSFHelicopterVisualProxy_C`를 찾지 못했다는 근거이며 CTD로 세지 않는다.
A0/A1 모두 타이틀 복귀 후 종료했고, 보존된 각 PID의 `UE4SS.log`에서 Fatal/접근 위반/
ZSF ERROR 패턴은 없었다. A0의 새 CrashContext 부재도 직접 확인했다.

RMB 조준 입력·화면 관찰과 하차 뒤 객체 복원을 확인한 결과다. 이 시험으로 실제
기관총 사격 유지 하차, 발사탄 수, 명중 피해, 발사율이나 모든 무기 입력의 정상
동작까지 확대 판정하지 않는다.

### 함께 관찰된 제한

- A0 네 번째 상승 입력 1초 후 하차에서 플레이어 HP 2700→2040이 관찰됐다.
  낙하/적 공격을 나눈 피해 계측이 없어 원인은 미확정이다. 현재 헬기에는 공중 하차
  무피해 계약이 없으며, 제거된 오토바이 글라이더의 낙하 보호와 혼동하지 않는다.
- A0/A1 glider guard 로그는 각각 초기 장비 경로 `BP_Glider_Good`의 현재 허용 1건,
  stale 0건이다. 질풍수리·건다리 슬롯/프리셋 전환 A/B 완료 근거가 아니다.

## MCP 조회 수정과 모드 수정은 별개

A0의 `runtimeStabilityMountedA1`은 `player_controller_unavailable`로 실패했다.
탑승 중 기존 human pawn의 `GetController()`가 비어 있는 경우를 MCP locator가
처리하지 못한 것이다. 게임의 헬기 프록시는 별도 조회로 유효했다.

`TestModes/RuntimeStabilityMCP/`에 동일 월드·로컬 플레이어·정확한 rider를 확인하는
읽기 전용 fallback을 추가했다. `locator.lua`, `inspector.lua`, `runtime.lua`의
원본 및 설치 해시는 `RuntimeAdapterOriginal/`와
`runtime-adapter-enhancement-install.json`에 보존했다. A1 탑승 조회는
`controller_route=local_index_zero_verified_rider`로 성공했고 하차 뒤에는
`trainer_controller`와 완전한 AI 조회로 돌아왔다. 탑승 중 AI 부분 조회와 하차 후
완전 조회를 구분한다.

A1 두 번째 프록시 조회 한 건은 legacy IPC 경로의 `heartbeat_missing`으로 요청이
접수되지 않았다. `A1-mounted-2-settled`는 같은 adapter session에서 유효한 프록시·
`FlightMode=2`를 반환했다. 이는 도구 조회 실패로 기록하며 게임 종료/CTD로 집계하지 않는다.

A0→A1은 계측이 달라 성능의 엄격한 동일 조건 비교가 아니다. B 준비에서는 글라이더
등 추가 조회를 위해 adapter의 inspector/runtime도 별도로 갱신했다. 도구 변경을
생산 모드 안정화 효과로 계산하거나 다른 조회 payload의 비용을 직접 비교하지 않는다.
진단 adapter와 테스트 코드는 배포 패키지에 포함하지 않는다.

## 확인된 취약점과 후보 수정

### Lua 하차·Shooter 소유권

원본 코드를 대상으로 새 상태 반례 6개가 모두 실패했고, 후보에서는
`p3_helicopter_shooter_lifetime_test.lua` 24개가 모두 통과했다. 독립 에이전트의
재실행과 caller 수명 경계 검토에서도 새 blocker는 확인되지 않았다.

1. `ReleaseTrigger` 콜백이 객체/세대를 폐기해도 `ChangeIsShooting`/`IsShooting`과
   caller의 후속 UObject 접근이 이어졌다. 동일 작업 수명 검사를 helper 및
   aggregate/raw/acquire/refresh/release, 착지 AI 복원, passenger 정리, finish,
   지연 probe까지 전달했다. 퇴역 세대는 `IsValid` 호출 전부터 중단한다.
2. 네이티브 정리 callback에서 `finish_session`이 동기 재진입할 수 있었다.
   정리 소유자는 한 번만 진입하며 대기 반환·예외 후에는 다음 시도 권한을 해제한다.
3. 타소유 사격 차단값이 원래 `true`이고 ZSF 쓰기가 없는데도 finish failsafe가
   `false`로 덮었다. 임의 false 쓰기를 제거하고 정확한 component·수명·마지막
   우리 값이 일치하는 리스만 원래 값으로 복원한다. 눌린 트리거 해제 보호는 유지한다.
4. 기존 복원은 읽기/쓰기 실패 전에 리스를 버렸다. 실패 리스를 보존하고 같은 tick의
   재접근을 막은 뒤 다음 tick에서 복원한다. 실패→복원→새 세션 리스 획득 검사 PASS.
   영구 실패는 기존 하차 한도인 20회 이후 추가 복원 호출 없이 리스를 보존하며,
   성공으로 보고하거나 새 객체의 값을 임의로 고치지 않는다.

자료: `Build/DismountStabilityAudit-20260906-125426/verification.json`,
`before-*.log`, `after-lifetime-tests.log`. 이 24개는 Lua 실패 주입 검사이며
실게임에서 24회 하차했다는 뜻이 아니다.

### Native 회피 큐 승격

읽기 불가 component/queue, query 뒤 폐기, callback 중 폐기·예외 경계의
12개 독립 메모리 계약에서 원본은 6개 실패·접근 위반 탈출 4건이었다.
좁은 메모리 접근 보호 후 12/12 PASS·접근 위반 탈출 0건이다. 정상 단일 회피 승격,
기존 행동·다중 큐 순서·다른 행동은 보존하며 엔진 callback 자체의 예외를 포괄적으로 삼키지 않는다.

자료: `Build/NativePromotionHardening-20260906-123500/`. lifecycle, hardening,
glider 및 glider trace 기존 계약도 PASS. private memory 기반 검사이며 게임 크래시
재현 횟수가 아니다. 생산 DLL 빌드·실제 UE4SS ABI 검사 결과는 `native-build.log`에 별도 보존했다.

## 검사 결과와 B 후보 정본

- `Test-FullStability.ps1`: Native 제외, 문법 94개·독립 44개·통합 1개,
  총 139개 검사 단위 PASS, 실패 0. 내부의 세부 assertion과 중복 합산하지 않는다.
  자료: `full-lua-validation.log`, `full-lua-validation.json`.
- helicopter/general interop, 진단 생략, 비동기 취소 집중 검사 4개 PASS.
  별도 결정적 호출수 비교에서 안정 Shooter refresh당 `IsValid` 8→12, 주소 조회
  6→5였다. 사격 함수 호출 횟수는 동일하고 새 스케줄 등록은 0이었다. 수명 확인
  비용 증가를 숨기지 않으며 실제 FPS/프레임 시간 측정은 아니다.
  자료: `interop-validation.log`, `shooter-dispatch-cost.log`, `lua-and-interop-verification.json`.
- `Test-HelicopterRelease.ps1 -SourceOnly` PASS. Lua/데이터/자산/PAK 기능 게이트
  검사이며 패키지 생성·게시 결과가 아니다. 자료: `source-release-validation.log`.

생산 변경은 관련 서비스와 native DLL로 한정했다.

- B 서비스 SHA256: `99341E6D51E0558EB920FC03A1B85E812AB53EA7CE803753B0879D3A35D63EFD`
- B DLL SHA256: `52783739BF1FE61BA1B8F4026581AEE2C02D38DF043A052855ED73A28B37FEDF`
- Logic PAK SHA256 유지: `67FE37839298DE9557270DD7E541218992D15691AFAC37D9BDE05475566DA827`
- Native PAK SHA256 유지: `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`

`B-install.json`에는 생산 경로 4개(정본/legacy 경로의 서비스·DLL)와 adapter 경로
2개의 개별 백업/적용 해시가 기록됐다. `BeforeB/`를 보존하며 작업 폴더나 릴리스 전체를
덮어쓰지 않았다. 설치 receipt는 아래 실게임 검증을 대신하지 않는다.

## B 실행 완료 — PID 28960

수정본 B에서 아래 하차·맵 수명 시험을 완료했다. **실제 하차 8회와 탑승 상태
타이틀 이동 1회**이며 시험 번호 5를 하차에 더해 9회라고 세지 않는다.
입력 종류는 조작 에이전트의 기록·화면에 근거하고 receipt는 하차 후 객체 상태를
독립 확인한다. 댓글과 같은 CTD는 이 실행에서 관찰되지 않았다.

| B 시험 번호 | 수행 상황 | 확인 결과 |
|---|---|---|
| 1/2/3 | F+RMB 조준 유지 하차 3회. 반복 호출·재탑승 및 조이 회수→재소환 포함 | 세 하차 모두 정상 소총·대기 AI·트리거 해제, CTD 미재현 |
| 4 | 공중 F 하차 1회 | 하차 후 소총·대기 AI·트리거 해제, CTD 미재현. 공중 무피해 보장으로 판정하지 않음 |
| 5 | 탑승 상태에서 타이틀로 이동 | 하차 횟수에서 제외. 같은 프로세스로 동일 전용 월드 재진입 |
| 6 | 월드 재진입 후 소환·탑승·F+RMB 조준 유지 하차 1회 | UI 및 재사용 정상, 소총·대기 AI·트리거 해제, CTD 미재현 |
| 7/8/9 | 기본 LMB `WeaponUse`로 실제 기관총 발사 후 입력을 유지한 F 하차 3회. 8→9 사이 조이 회수→재소환 | 세 하차 모두 소총·대기 AI·트리거 해제, CTD 미재현 |

`B-complete-runtime-receipts.json`의 하차 키 1/2/3/4-air/6/7-LMB/8-LMB/9-LMB는
모두 `success=true`, `inspection.complete=true`, 유효한
`BP_AssaultRifle_NPC_GrassBoss_C`, `PalAIActionOtomoStandby`이고
`is_shooting`·`hold`·`request_pull`·`shooting_hold`가 읽기 가능하며 `false`다.
회수 조회 2건에서는 `active=false`를 확인한 뒤 재소환·재탑승했다.

실제 발사 화면은 `B-actual-machinegun.png`, 이후 세 하차 화면은
`B-fire-LMB-dismount-7.png`~`9.png`다. 이 세 실행을 앞선 RMB 조준 시험과
합쳐 실제 사격 8회라고 주장하지 않는다. 하차 후 false 표본만으로 발사율·탄 수·
명중 피해나 모든 무기 입력을 검증했다고 하지 않는다.

마지막 `B-final-proxy-removed` 조회에서는 프록시가 아직 유효했고 tick은 꺼져 있었다.
51초 뒤 `B-final-proxy-after-settle`에서 `actor_not_found`를 확인했다.
앞선 키 이름을 즉시 제거의 증거로 사용하지 않으며 정확한 제거 소요 시간도 미측정이다.
전체 22개 receipt는 성공 21개와 이 예상된 부재 응답 1개이며 예상 밖 오류는 없다.

`B-PID28960/UE4SS.log`에는 13:31:05 타이틀→13:32:59 월드 재진입과
13:43:30 마지막 타이틀 복귀가 남아 있다. adapter session은 계속
`1788668521-318316`이었다. 독립 분석 `B-analysis.json`에서 심각 크래시/ZSF ERROR
패턴 0건을 확인했다. ZSF WARN 22건은 기존 6종 이벤트이며 새 유형은 없다.
외부 ConsoleManager scan·Tick vtable·PalModOptions 지연 hook 경고는 A1에도 있었고,
B에서는 PalModOptions hook 등록 및 메뉴 entry 주입 2회가 뒤이어 확인됐다.
이 경고들을 숨기거나 모두 새 수정의 결함으로 분류하지 않는다.

B 로그에서 실제 로드된 C++ 모드는 AlwaysWinFishing·PalSchema·ZoeSupportFire다.
PalModOptions·필수 loader·MCP도 함께 남아 있었다. 설정 목록의 RemoteFastTravel은
B에 시작 로그가 없어 실제 로드를 확인한 모드와 구분한다. B는 최소 모드 격리 시험이 아니다.
이 로그 묶음 자체는 마지막 타이틀까지만 입증하며 프로세스 종료 코드를 제공하지 않는다.

### 글라이더에서 확인한 범위와 개별 팰 제한

`A1-equipment-glide.png`와 `B-equipment-glide.png`에서 현재 장비 글라이더를
실제로 펼쳐 활공하는 화면을 확보했다. guard 로그의 경로는 `BP_Glider_Good`이며
A1 현재 허용 1회, B 현재 허용 2회(월드 재진입 포함), stale/expired 0회다.
장비 글라이더의 전개와 현재 요청 허용은 확인했지만 이번 실행에서 stale 차단
경로가 실제 실행됐거나 질풍수리·건다리의 파티/프리셋 전환을 검증한 것은 아니다.

`B-owned-roster-0.json` 및 `B-owned-roster-rest.json`은 같은 보관함 컨테이너를
offset 0~896에서 64칸씩 15회 조회했다. 총 960칸 모두 읽기 전용 완전 조회이며
점유 0, 마지막 `has_more=false`였다. 이는 조회한 **보관함**이 비어 있다는 결과로,
파티의 조이까지 없다는 의미로 확대하지 않는다. 이번 전용 월드에서 바로 교체해
시험할 질풍수리·건다리 개체를 확보하지 못해 종별 직접 A/B는 미완료다.

현재 게임 PE의 독립 정적 검토에서는 debug spawn 계열의 반환 stub과 실제 비동기
`CreateIndividual` 경로를 구분했다. 생성 완료 callback의 미완성 handle 참조 위험과
실패 시 등록 취소 경로가 해소되지 않아 임의 생성 호출은 실행하지 않았다.
이 조사는 별도 실게임 생성/포획 성공의 근거가 아니다. 정상 플레이로 시험 개체를
확보할 수 있을 때 종별 슬롯/프리셋 비교를 이어가며, 공용 native 보호의 계약 검사
PASS를 개별 팰 실게임 PASS로 대체하지 않는다.

## A2·B·C 실제 사격 하차 비교 완료

| 실행 | 생산 모드와 비교 조건 | 일반 하차 | 실제 LMB 사격 유지 하차 | 결과 |
|---|---|---:|---:|---|
| A0, PID 3628 | 원본·기존 MCP | 4 | 0 | CTD 미재현, 하차 상태 복원 |
| A1, PID 2792 | 원본·탑승 조회 보완 MCP | 3 | 0 | CTD 미재현, 하차 상태 복원 |
| A2, PID 9480 | 원본·B와 동일 MCP 및 실제 로드 모드 | 3 | 3 | CTD 미재현, B의 세 실제 사격 시험과 하차 후 상태 일치 |
| B, PID 28960 | 수정본·기존 모드 조합 | 8 | 3 | CTD 미재현. 탑승 타이틀 이동·동일 프로세스 월드 재진입 1회 별도 |
| C, PID 8144 | B와 같은 수정본·선택 모드 제외 | 3 | 3 | CTD 미재현, 하차 상태 복원·회수 후 재탑승·마지막 프록시 부재 |
| 합계 | 원본 10회·수정본 11회 | 21 | 9 | 탑승 타이틀 이동은 합계에서 제외 |

### A2: 원본의 동일 입력 대조

`A2-Toggle/A2-install.json`에서 원본 적용을, `A2-runtime-receipts.json`과
`A2-analysis.json`에서 세 실제 사격 하차 및 회수→재소환을 확인했다.
활성 Native 서비스·DLL만 원본 1D8…/E16…으로 바꾸었으며 MCP·legacy B는 유지했다.
실제 로드된 모드 목록도 B와 같았다. 세 하차 표본 모두 B 7/8/9와 유효한 조이,
정상 소총·Otomo 대기 AI·읽기 가능한 사격/트리거 false 상태가 일치했다.
마지막 프록시 조회는 `actor_not_found`, 예상 밖 오류는 0건이다.

A2 로그에는 B에 없던 BPModLoaderMod의 `Invalid UWorld` 1건이 월드 입장 전에 있었다.
현재 loader 코드가 invalid 확인 후 반환하는 경로이며 이후 월드 ModActor 및 세 하차는
정상이다. 관측 차이로 남기며 우리 모드의 CTD로 분류하거나 원인을 단정하지 않는다.
월드 시간·카메라·정확한 사격 길이·프레임 타이밍과 객체 할당 순서는 통제되지 않았다.

### C: 수정본에서 선택 모드를 제외한 대조

`A2-Toggle/B-restored-after-A2.json`에서 13:56:48 수정본 B 복원을 확인했다.
이후 `C-Compatibility/plan.json`의 13:57:11 적용으로 AlwaysWinFishing·PalModOptions·
RemoteFastTravel의 설정을 제외했다. ZSF 서비스/DLL·MCP·PAK는 B와 동일하게 유지했다.
`C-PID8144/UE4SS.log`에서 C++는 PalSchema·ZoeSupportFire, Lua는 ZSF·Keybinds·
BPML_GenericFunctions·BPModLoaderMod와 별도 활성 MCP만 로드됨을 확인했다.
RemoteFastTravel은 B에서도 로드가 입증되지 않았으므로 이를 끈 효과를 따로 주장하지 않는다.

`C-runtime-receipts.json` 및 독립 분석 `C-analysis.json`의 `dismounted-1`~`3`은 실제 LMB 발사 유지 하차 뒤
완전 조회·유효한 정상 소총·`PalAIActionOtomoStandby`·사격 및 세 트리거 false였다.
회수는 `active=false`, 이후 재소환·세 번째 재탑승 성공, 마지막 프록시는
`actor_not_found`다. 전체 9개 receipt는 성공 8개·예상된 부재 응답 1개이며
예상 밖 오류가 없다. 현재 보존 로그에서 심각 크래시/ZSF ERROR 패턴은 확인되지 않았다.
C에서는 비활성화한 PalModOptions 지연 hook 경고가 없고 기존 UE4SS 경고 2종은 남았다.
PalSchema의 fishing 이름 열거 2줄은 파일 없는 디렉터리이며 fishing 모드 로드의 근거가 아니다.
Good 글라이더 현재 허용 1회·stale/expired 0회로, C도 종별 글라이더 검증은 아니다.

이 비교로 가능한 헬기 하차·회수·맵 수명 및 설치된 선택 모드 조합 검사를 완료했다.
원본과 수정본 양쪽에서 CTD가 미재현이므로 댓글의 원인이나 통계적인 크래시 감소는
판정할 수 없다. 코드 실패 주입으로 입증한 수명·소유권 취약점 수정의 근거와 구분한다.

## 이번 직접 검증의 한계

- 개별 팰 글라이더 A/B는 미완료다. Good 장비 활공과 공용 guard 계약 검사로
  질풍수리·건다리의 모든 슬롯/프리셋 상황이 실게임에서 통과했다고 하지 않는다.
- 미사일 4발·회피 피해 무효화·구르기 중 수류탄 1발은 기존 기능·자산 및 검사 게이트를
  유지했지만 이번 실행에서 새로 실게임 횟수를 계측하지 않았다. 20% 확률도 새로 검증하지 않았다.
- E/C 스킬·게임패드/재매핑·모든 지상 사격 조합을 이번 하차 시험만으로 통과 처리하지 않는다.
- 협동/전용서버 및 댓글 작성자의 게임/UE4SS/모드 조합은 확보되지 않았다.
- 공중 하차 HP 감소 원인은 별도 피해 근거가 없어 미확정이다. 실제 FPS나 프레임 시간,
  CPU 시간을 측정하지 않았으므로 성능 향상을 주장하지 않는다.

## 새 배포 준비물과 종료 복원 상태

새 후보는 `Release/WorkshopUpload-0.9.50-Stabilized-20260906-135944/`의
`ZoeSupportFire-0.9.50-Workshop.zip`이며 5,604,184바이트다.
ZIP SHA256: `C85AA2AD968F7282BC2685E954749A5DFA1E8CFE81528DC3401E7A94A61CB43F`.
기존 빌더 1회 PASS 후 ZIP CRC·대소문자 중복·manifest/stage/source 56/56 일치를
별도 확인했다(Lua 36개). 이전 준비본 대비 서비스와 DLL 두 파일만 달라졌고 PAK는 같다.
빌더가 기존 host contract를 컴파일·실행했으며 생산 DLL 재빌드나 cook은 하지 않았다.
근거는 새 폴더 `VALIDATION.log`, `RELEASE_VERIFICATION.json` 및
`Build/RuntimeStability-20260906-123340/PackageVerification-20260906-135944/`다.
ZIP/stage의 tracker는 현재 원본 그대로이며 `last_published_version=0.9.49`를 유지한다.
새 변경노트 초안·실게임 결과 문서는 배포 payload와 별개다. 워크숍 업로드는 하지 않았다.
새 후보 폴더의 `CHANGELOG.ko.txt`, `CHANGELOG.en.txt`, `TEST_RESULTS.ko.md`에
안정화 변경 및 완료된 직접 비교의 범위를 별도 제공한다.

**종료·원래 모드 설정·진단 adapter/임시 활성 표식 복원: 완료.**
갱신된 `C-PID8144/UE4SS.log`에 14:07:37 타이틀 복귀가 기록됐고, 조작 에이전트는
정상 UI 종료 후 복원을 수행했다. 14:11의 독립 읽기에서도 PID 8144 부재를 확인했다.
`C-Compatibility/plan.json`은 14:09:48 `restored`이며 설정 파일 2개의 원래 해시를
직접 재확인했다. `RuntimeDiagnosticRestoration/plan.json`은 14:10:11 `restored`이고
원본 adapter Lua 7개 해시 일치·임시 `enabled.txt` 부재·기존 disabled 표식 보존을
직접 재확인했다. 개발한 MCP 확장은 작업 폴더에 보존하며 배포 패키지에 넣지 않았다.
`FINAL_RESTORATION_VERIFICATION.json`은 14:11:02 `Success=true`, `GameRunning=false`다.
배포 Lua 36개가 source/stage/활성 설치와 일치하고 서비스·DLL은 legacy까지 네 경로,
PAK 2개는 source/stage/게임까지 일치한다. 새 ZIP C85…CB43F와 이전 ZIP 보존도
재확인됐다. 현재 설치는 테스트를 통과한 수정본 B이며 워크숍은 계속 미게시 상태다.
