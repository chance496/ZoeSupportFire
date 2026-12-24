# 0.9.49 안정성 추가 점검 — 2026-09-05

이 문서의 행 번호·해시는 감사 당시 기준이다. 이후의 [최적화](03_OPTIMIZATION_20260905.md)와
[후속 안정성 수정·실게임 검증](04_STABILITY_FIX_20260905.md)은 별도 기록이다.
아래의 '미수정' 및 '변경하지 않았다'는 감사 단계 당시의 상태이며 현재 설치 상태가 아니다.

## 결론과 범위

우선 수정할 결함은 **네이티브 Lua 시작·종료 연결 오류 1건**과 **헬기 AI 복원·사격 정리 오류 2건**이다. 실제 생산 함수를 사용한 독립 테스트에서 잘못된 상태 전환을 재현했다. 그 밖에 일시적 오류를 주입했을 때 복구가 끊기는 경로도 확인했다.

이번 작업은 점검이다. 생산 Lua/C++ 소스, DLL, PAK, PalSchema 데이터, 게임 설치본, Workshop 게시본은 변경하지 않았다. 진단용 테스트와 이 문서·회귀 기록만 추가/갱신했다. 독립 네이티브 검증 프로그램은 컴파일했지만 모드 DLL 재빌드·Blueprint 컴파일/cook·게임 실행·세이브 조작은 하지 않았다. **새 실게임 크래시를 발생시켰거나 아래 모든 증상을 실제 게임에서 재현했다는 뜻은 아니다.**

사용자는 추가 재테스트에서 사격 문제가 없었다고 보고했다. 이전 다른 PC의 사격 불가 보고는 최신 재테스트에서 재현되지 않은 현상으로 남긴다. 추가 테스트의 PC·로그는 확보하지 않았고, 일시적 현상의 원인 또는 수정 완료를 확정하지 않는다. 아래 발견을 팰박스 사격 제보의 원인으로 연결할 근거도 없다.

### 점검 기준

- 버전: 현재 개발/설치 및 게시 확인된 0.9.49.
- 설치 UE4SS 로그의 커밋: `2281fa31`.
- 네이티브 DLL SHA-256: `6B1D3276E5399904D57E684EC506D55F5392068A9888B39B3492BEAE4138B884`.
- UE4SS DLL SHA-256: `21B691A69A20C0801F465369D4FCBCA7D7444764022FAC2A7E8EDC7709EF92B8`.
- Logic PAK SHA-256: `E3735B460117CBB48E8D0462DDB601F1063FD2AB58CB6AF7CD9671121E35CF8E`.
- Native PAK SHA-256: `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`.
- 헬기 서비스 소스 SHA-256: `B3AE3A6528302DCFD2658DF4928B0D84E06F12A9BC20A94E2DDAEE99531DC4AA`.
- 네이티브 브리지 소스 SHA-256: `517C254B81FDB05D18EAB254FE0C13063927658836B888EE55E28F0F8E6D4B06`.

## 우선 수정할 결함

### 1. [P1] Lua 모드 종료가 잘못된 Lua 주소를 저장함 — 크래시 위험

위치: `NativeBridge/zoe_damage_bridge.cpp:2391`, `:2447`, `:2454`, `:2469`.

브리지는 UE4SS의 C++ 모드 인터페이스를 상속하지 않고, 같은 순서처럼 보이는 가상 함수를 직접 선언한다. 그러나 현재 UE4SS 인터페이스에는 같은 이름의 시작·종료 함수가 여러 형태로 선언되어 있다. MSVC가 이 오버로드들을 가상 함수 표에 묶어 배치하므로, 서로 다른 함수 이름을 사용한 브리지의 실제 표 순서는 호스트와 다르다. 현재 설치 커밋의 [인터페이스](https://github.com/UE4SS-RE/RE-UE4SS/blob/2281fa31/UE4SS/include/Mod/CppUserModBase.hpp)와 [호출 코드](https://github.com/UE4SS-RE/RE-UE4SS/blob/2281fa31/UE4SS/src/Mod/CppMod.cpp)가 근거다.

| 가상 함수 슬롯 | UE4SS가 호출하는 기능 | 브리지에서 실제 실행되는 기능 |
| --- | --- | --- |
| 5 | 해당 모드 시작, 새 API | 아무것도 하지 않는 구형 전체 시작 자리 |
| 9 | 해당 모드 종료, 새 API | 아무것도 하지 않는 DLL 로드 자리 |
| 12 | 전체 모드 종료, 구형 API | 해당 모드 시작: 첫 인수를 Lua 주소로 저장 |
| 14 | 탭 렌더링 | 해당 모드 종료: Lua 주소 제거 |

슬롯은 0부터 세며 표 앞의 RTTI 항목은 제외한다. 실제 UE4SS는 새·구 종료 API를 모두 호출한다. [Lua 모드 종료 경로](https://github.com/UE4SS-RE/RE-UE4SS/blob/2281fa31/UE4SS/src/Mod/LuaMod.cpp#L5416)에서 다른 Lua 모드를 종료해도 전체 모드 종료 콜백이 전달되므로, 모드 이름을 담은 임시 문자열 뷰 주소가 Lua 주소로 저장될 수 있다. 그 뒤 게임 스레드의 네이티브 훅이 이를 Lua 객체로 사용하면 잘못된 메모리를 접근할 위험이 있다.

평상시 시작이 정상인 것은 별도의 모드 이름 기반 Lua 상태 검색이 시작 콜백 누락을 가리기 때문이다. 그 검색은 이미 저장된 잘못된 non-null 주소를 자동 교정하지 않는다. 정상 종료에서 Lua 주소를 비워야 하는 콜백도 누락된다.

검증은 현재 생산 C++ 파일을 직접 포함하고, 현 UE4SS와 같은 오버로드 선언 순서를 가진 호스트 호출자를 MSVC로 컴파일했다. 게임 훅 설치, 실제 Lua VM 접근, `start_mod` 호출 없이 다음 결과를 확인했다.

```text
NATIVE_LIFECYCLE_ABI_PROBE missed_start=true missed_stop=true unrelated_stop_stores_non_lua=true
```

**확인된 범위:** 잘못된 콜백 연결 및 Lua가 아닌 주소 저장까지 재현했다. 실제 게임을 크래시시키지는 않았다. 팰박스 왕복은 Lua 모드 종료가 아니므로 기존 제보의 원인으로 보지 않는다.

**수정 방향:** 실제 호스트 인터페이스와 일치하는 클래스/빌드 계약을 사용하고, 시작·종료·무관한 모드 종료를 검사하는 동작 테스트를 유지한다. 앞서 수정한 export 이름 조회와 별개의 문제여서 export 이름 검사만으로는 잡히지 않는다. 수정 전에는 Lua 모드 핫리로드/언로드를 피하는 것이 안전하다.

검증 파일: [설명](../Build/StabilityAudit-20260905-native/README.md), [C++ 재현 코드](../Build/StabilityAudit-20260905-native/vtable_probe.cpp).

### 2. [P2] 공중 하차 뒤 재호출을 취소하면 조이 AI가 꺼진 채 남을 수 있음

위치: `Scripts/zsf/helicopter/service.lua:6056`, `:6158`, `:6179`, `:18684`, `:18978`.

재현 순서:

1. 공중에서 하차한다. 착지 보조가 조이 AI를 잠시 끈다.
2. 착지 전에 헬기를 다시 부른다. 새 세션은 아직 접근 중이다.
3. 이전 착지 보조의 콜백이 실행된다. 새 세션이 AI 복원을 인계받았다고 보고 자신의 복원 정보를 버린다.
4. 조이가 지상에 착지한 뒤, 탑승하기 전에 새 호출을 취소한다.

실제로 탑승하지 않아 새 세션의 탑승용 AI 복원 스냅샷은 없다. 이미 지상이라 새 착지 보조도 만들지 않는다. 그 결과 세션은 종료됐지만 AI는 계속 꺼져 있고 이를 복원할 소유자도 없다.

실제 `spawn_session → on_skill_stop → update_return → finish_session`을 포함한 생산 생명주기 함수를 실행했다. 엔진 객체·물리 착지 등은 모의 객체로 제공했다.

```text
LANDING_HANDOFF_GAP: canceled approach on ground => ABSENT, AI Tick=false, landing lease=nil, mounted lease=nil
```

**확인된 범위:** 위 순서에서 AI 복원 책임이 사라지는 Lua 논리를 재현했다. 실제 게임에서 같은 조작을 추가 실행하지는 않았다. 기존 정상 소환·탑승·공중 하차 전체가 실패한다는 뜻도 아니다.

**수정 방향:** 새 세션이 실제로 AI 복원 상태를 인수했을 때만 이전 보조를 복원 없이 종료하거나, 탑승 전 취소 경로에 명시적인 복원 책임을 남긴다. 과거의 무효 UObject 접근 방지를 위한 스칼라 판정/이전 콜백 보호를 단순 제거해서는 안 된다. 기존 테스트는 새 세션이 이미 `MOUNTED`인 양도만 검사한다.

검증 파일: [헬기 상세 보고서](../Build/StabilityAudit-20260905-helicopter/REVIEW.md), [Lua 재현 코드](../Build/StabilityAudit-20260905-helicopter/lifetime_probe.lua).

### 3. [P2] 하차 뒤 남은 사격을 정리하는 보호 기능이 객체 조회 실패로 건너뛰어짐

위치: `Scripts/zsf/helicopter/service.lua:19189`; 이미 존재하는 정상 조회 헬퍼 `:7432`.

하차 후 잔존 사격 상태를 정리하는 검사는 컨트롤러의 `GetAIActionComponent()`를 직접 호출한다. 현재 객체 구조를 반영한 기존 fixture처럼 `ActionsComp` 속성만 제공하면 이 호출은 실패하며, 예외가 보호 호출 안에서 묻힌다. 현재 액션의 idle 판정이 비어 있어 사격 정리 조건이 성립하지 않는다. 공용 `zoe_ai_action_component` 헬퍼는 같은 객체에서 정상 조회한다.

동일한 생산 검사를 5회씩 실행한 결과:

- 테스트용 getter가 있는 객체: 사격 정리 1회.
- `ActionsComp`만 있는 객체: 사격 정리 0회.

기존 테스트 `Scripts/tests/p3_helicopter_service_test.lua:11209`는 해당 getter를 만들어 제공하기 때문에 이 불일치를 잡지 못한다.

**확인된 범위:** 현재 실물 형태를 반영한 모의 객체에서 보호 기능의 조회 실패를 확인했다. 이번 턴에 실게임 컨트롤러를 새로 판독한 것은 아니다. 일반 사격 전체의 실패가 아니라, 하차 후 늦게 남은 사격 상태를 정리하는 제한적인 복구 기능의 결함이다.

**수정 방향:** 이미 검증된 공용 조회 헬퍼로 통일하고, `ActionsComp`만 있는 객체로 회귀 검사를 교정한다.

검증 파일: 위 헬기 재현 코드의 `IDLE_API_GAP` 검사.

## 오류를 주입했을 때 확인된 추가 복구 취약점

아래는 코드의 오류 처리 동작을 확인한 것이며, 해당 선행 오류가 현재 게임에서 실제 발생했다는 증거는 없다. 현재 사격 제보의 확정 원인으로 취급하지 않는다.

### A. 착지 보조의 지연 실행 등록 실패 후 AI 복원이 예약되지 않음

`Scripts/zsf/helicopter/service.lua:6092`는 후속 예약 결과를 확인하지 않는다. 첫 보조 단계에서 이미 AI를 끈 뒤, 실제 `AsyncRegistry`의 엔진 지연 등록 함수에 오류를 한 번 주입하면 보조는 활성 상태로 남지만 후속 예약은 0개다. 60초/200회 제한도 콜백이 실행돼야 판정되므로 회복시키지 못한다.

```text
LANDING_SCHEDULE_GAP: real AsyncRegistry schedule fails => AI Tick=false, live lease, no continuation
```

수정 후보는 예약 실패 시 유효성·소유권을 확인한 즉시 복원/정리 또는 별도 안전한 복구 경로다. 위 AI 인계 결함과 함께 검토하되, 다른 세션이 소유한 UObject를 오래된 콜백으로 건드리지 않아야 한다.

### B. 한 번의 부팅/관찰 예외 후 자동 재시도가 끊김

- `Scripts/zsf/deferred_bootstrap.lua:124`: 부팅 성공 전에 `started=true`를 세운다. 로더 예외를 한 번 주입한 뒤 정상으로 되돌려도 이후 맵 이벤트 3회에서 재시도하지 않는다. 실패 결과는 보관되지만 로더 호출은 총 1회, 실제 런타임 시작은 0회다.
- `Scripts/zsf/runtime.lua:1769`: 관찰 함수가 Lua 예외로 중단되고 `party_roster_dirty=false`이면 다음 관찰이 예약되지 않는다. 정상 결과와 구조화된 오류 반환은 후속 관찰이 이어지지만, 예외 한 번은 런타임 `active=true` 상태에서 감시만 멈춘다. 이후 외부 생명주기/맵 깨우기가 오면 복구될 수 있다.

```text
AUDIT_CONTROL bootstrap_normal=true runtime_starts=1
AUDIT_REPRO bootstrap_transient_failure_latched=true later_map_events=3 loader_calls=1 runtime_starts=0 started_flag=true
AUDIT_CONTROL observation=normal next_scan=true
AUDIT_CONTROL observation=structured_error next_scan=true
AUDIT_REPRO observation_exception_stops_polling=true root_active=true roster_dirty=false next_scan=false error_logged=true
AUDIT_CORE_PROBE PASS controls=3 conditional_recovery_gaps=2
```

검증 파일: [core_recovery_probe.lua](../Build/StabilityAudit-20260905/core_recovery_probe.lua). 수정 후보는 세대·맵·비활성화 안전 조건을 보존하는 제한적 재시도 및 실패 가시화다. 모든 오류를 즉시 무한 재시도하는 방식은 피한다.

### C. PalSchema 전용 무기 항목이 없으면 기본 소총으로 돌아가지 못함

`Scripts/zsf/combat/missile_salvo.lua:1930`은 무기 생성기 맵을 등록하기 전에 해당 아이템 행의 실제 존재를 확인하지 않는다. `:2062`에서 소총도 커스텀 ID로 변경하고, `:3033`, `:3197`의 복구 역시 같은 소총 타입을 생성한다. 따라서 전용 아이템 누락 시 기본 소총으로의 대체 경로가 없다.

아이템 2개가 없다는 조건을 주입하고 두 가지 엔진 생성 실패 정책을 비교했다.

- 실패 시 기존 무기를 보존: 미사일은 취소되지만 기존 소총은 살아 있다.
- 실패 전에 기존 무기를 정리: 런처 1회와 소총 복구 2회가 실패한 뒤 `degraded`로 끝나고 무기는 없다.

두 경우 모두 맵은 누락된 커스텀 ID를 유지한다. 복구 실패 종료 기록도 `:3290`의 INFO라 운영 WARN 설정에서는 보이지 않는다.

**아이템 누락과 엔진의 기존 무기 정리 정책은 주입 조건이다.** 현재 설치 로그에는 전용 아이템 등록 성공이 확인되어 있으므로 현재 환경의 실제 누락 또는 기존 제보의 원인으로 단정하지 않는다. 아이콘이 없다는 것과는 별개이며 사용자에게 보이는 무기가 아니라 NPC 내부 더미 무기다.

수정 후보는 전용 데이터 준비 확인에 실패하면 생성기 맵을 바꾸지 않고 원래 소총 경로를 유지하는 것이다. 검증 파일: [missing_item_probe.lua](../Build/StabilityAudit-20260905-combat/missing_item_probe.lua).

### D. 낮은 우선순위: 구르기 취소 실패 후 추적은 종료됨

`Scripts/zsf/combat/dodge_counter.lua:1598`, `:3826`, `:3894`: 네이티브 `CancelAction`이 무효 동작하거나 예외를 내도 헬기 전환의 정리 함수는 기록/종료 타이머를 제거한다. 모의 구르기는 계속되지만 서비스는 종료 상태가 된다. 임시 탄환 충돌 무시는 두 경우 모두 정상 복구됐다.

현재 게임에서 실제 취소 실패가 관측된 것은 아니며, 구르기가 자연 종료될 수도 있다. 영구 AI 정지나 크래시로 보고하지 않는다. 검증 파일: [dodge_cancel_probe.lua](../Build/StabilityAudit-20260905-combat/dodge_cancel_probe.lua).

## 배포·테스트 도구 문제

게임 플레이 결함과는 별개다.

- `Tools/Build-P2WorkshopRelease.ps1:117`은 게시 추적 버전이 아직 `0.9.43`이어야 한다고 요구한다. 현재 실제 게시 결과에 맞는 `0.9.49`를 오류로 처리해 다시 묶음을 만드는 작업을 막는다. 존재하지 않는 별도 출력 폴더를 지정해 실행했고 파일 생성 전에 해당 검사에서 중단됨을 확인했다. 기존 게시본을 손상시키는 문제는 아니며, 버전 추적을 거짓으로 되돌려 우회하면 안 된다.
- `Scripts/tests/p1c_production_hygiene_test.lua:74`는 전체 파일에서 문자 `tests.`만 찾는다. `Scripts/zsf/runtime.lua:11`의 정상 주석 문장 끝을 테스트 모듈 로드로 오인하여 실패한다. 실제 테스트 모듈이 생산 로딩 경로에 포함됐다는 근거는 아니다.

## 검증 결과와 한계

| 검사 | 결과 |
| --- | --- |
| `Scripts`에서 `lua tests/run.lua` | 61개 PASS |
| 독립 `*_test.lua` 28개 | 27개 PASS, 1개는 위 주석 오탐으로 FAIL |
| `Scripts` 내 Lua 76개 구문 검사 | 모두 PASS |
| 현재 설치 포함 헬기 릴리스 검사 | PASS |
| 네이티브 UE4SS 이름 기반 export 계약 | 13/13 PASS |
| 별도 네이티브 생명주기 검증 | 잘못된 콜백/주소 저장 재현 |
| 별도 헬기 생명주기 검증 | AI 인계 누락, 조회 불일치, 예약 실패 복구 누락 재현 |
| 별도 부팅·관찰·전투 오류 주입 | 위 조건부 복구 취약점 재현 |
| 실게임 새 크래시·해당 조작 순서 | 미실시 |

통합 검사와 독립 검사는 일부 같은 테스트를 포함하므로 합산하여 서로 다른 테스트 수로 보지 않는다. 기존 검사 PASS는 새로 확인한 생명주기/API 계약의 안전을 증명하지 않는다. 독립 검증은 생산 함수를 실행하지만 엔진 상태는 일부 모의이므로 최종 수정 후 전용 테스트 월드에서 실제 객체 상태, UI·소환·승하차·재소환·사격을 함께 확인해야 한다.

수정 우선순위는 네이티브 생명주기 계약 → 헬기 AI 복원 책임 → 잔존 사격 조회 → 조건부 복구/도구 검사 순서다. 이번 점검에서는 어느 항목도 수정 완료로 표시하지 않는다.
