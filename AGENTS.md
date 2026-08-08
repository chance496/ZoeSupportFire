# ZoeSupportFire 개발 지시문

이 저장소의 현재 목표는 아래 두 기능뿐이다.

1. 조이 전용 4발 장탄 다연장 미사일의 전탄 발사
2. 조이 피격 시 50% 확률 무적 구르기와 구르는 중 수류탄 1발 발사

이 범위 밖의 기능은 사용자가 명시적으로 추가하기 전까지 구현하지 않는다.

## 미사일 작업 상태

- 사용자 지시로 2026-08-08 미사일 기능 동결을 해제했다. 미사일에는 아직 수정할 오류가 남아 있으며 완료 상태로 취급하지 않는다.
- 커스텀 무기 생성·장착, Blueprint 소유 4발 salvo, 투사체 생성, 돌격소총 복귀와 기본 AI 재연결 경로를 오류 수정에 필요한 범위에서 변경할 수 있다.
- 오류 원인을 먼저 현재 자산과 로그에서 확인하고, 이미 정상인 구간은 유지하면서 가장 작은 수정부터 적용한다. `docs/03_FAILED_APPROACHES.md`에 기록된 실패 경로는 같은 근거 없이 반복하지 않는다.
- 색상·재질·데미지·쿨다운·발사 간격도 사용자 요청에 따라 수정할 수 있다.
- 회피·수류탄과 미사일의 상호작용을 고칠 때 두 기능의 Blueprint 또는 최소 Lua bridge를 함께 수정할 수 있지만, 범위 밖 전투 AI 재설계로 확대하지 않는다.

## 최우선 원칙

- 현재 저장소와 현재 게임 빌드에서 실제로 존재하는 코드·Blueprint·데이터만 기준으로 작업한다.
- 기존 문서, 과거 마일스톤, 과거 PASS/FAIL 판정 체계를 복구하지 않는다.
- 계획·검증·증거 수집보다 실제 기능 구현을 우선한다.
- 자동 검증은 Blueprint 컴파일/cook 오류, Lua 문법·로드 오류와 Runtime MCP를 통한 현재 테스트 월드의 1차 실게임 검증까지 수행한다.
- Codex는 실게임에서 확인 가능한 객체 상태·이벤트·화면 결과를 먼저 검증한다. 조작감과 연출처럼 주관적인 플레이 품질만 사용자가 최종 판단한다.
- 사소한 애니메이션 어긋남, 투사체 빗나감, 경고 로그는 게임 플레이를 막지 않으면 blocker가 아니다.
- 대량 로그, evidence 폴더, mock 반복, 통계적 반복 테스트, 독립 판정 보고서를 만들지 않는다.
- 단, 기존에 작동하던 자산이나 클래스의 이름, 경로, 참조, PAK 포함 여부를 변경하거나 제거하려는 경우에만 해당 자산의 현재 사용처를 확인한다.
- 세이브 파일을 직접 편집하거나 삭제하지 않는다. 전용 테스트 월드를 불러와 발생하는 정상적인 게임 내 자동 저장은 허용한다.

## Codex 자율 실게임 테스트

이 프로젝트에는 아래 두 MCP가 등록되어 있다.

- `unreal_mcp`: Blueprint 그래프·자산 확인과 수정, 컴파일·저장 등 Unreal Editor 작업에 사용한다.
- `palworld_runtime`의 `palworld_runtime` tool: Palworld 실행·전용 창 캡처/입력, 월드 준비 확인, 조이 런타임 객체 검사·허용된 함수 호출·이벤트 구독에 사용한다.

일반 Windows 화면 제어는 기본 테스트 경로가 아니다. 먼저 Runtime MCP의 Palworld 전용 창 기능을 사용한다. 이 기능은 설정된 `Palworld-Win64-Shipping.exe`가 소유한 창만 캡처하고, 해당 창을 전경에서 다시 확인한 뒤에만 입력한다. Runtime MCP가 지원하지 않는 화면 조작이 꼭 필요한 경우에만 다른 화면 제어 수단을 검토한다.

### 기본 실행 순서

1. `operation=get_status`로 시작한다.
   - `gameWindow.running=true`, `runtimeOnline=true`, `hooks.installed_count == hooks.expected_count`인지 확인한다.
   - 이미 테스트 월드에 있다면 바로 `get_world_state`와 `inspect_character`로 넘어간다. 이것이 가장 빠른 웜 세션 경로다.
2. 게임이 꺼져 있으면 `operation=launch_game`, `window_wait_ms=90000`으로 실행한다. 이미 실행 중이면 중복 실행하지 않는다.
3. `operation=capture_game_window`, `focus_before_capture=true`로 현재 Palworld 화면을 받는다.
4. 캡처 이미지를 실제로 보고 다음 조작을 결정한다. `click_game_window`의 `x_normalized`, `y_normalized`는 그 이미지의 버튼 중심에서 계산한다.
   - 해상도나 메뉴 상태를 가정한 고정 좌표 연속 클릭을 하지 않는다.
   - 화면이 바뀌는 클릭 뒤에는 다시 캡처한다.
   - 키 입력이 필요하면 `focus_game_window` 후 `press_game_key`의 허용 키만 사용한다.
5. 타이틀에서 필요한 경우 다음 화면을 순서대로 통과한다.
   - Mod 감지 안내의 `OK`
   - 메인 메뉴의 `게임 시작`
   - WORLD SELECT의 정확한 전용 월드명 `조이 vs 릴린 모드 테스트`
   - 선택 후 활성화되는 `게임 시작`
   - `Palpagos Islands`를 선택하거나 월드를 생성·삭제하지 않는다.
6. 월드 시작 버튼을 누른 직후 `operation=wait_for_world_ready`, `world_wait_ms=120000`, `poll_interval_ms=500`을 호출한다. 임의의 로딩 대기시간 대신 실제 `PalPlayerCharacter`와 플레이어 컨트롤러가 유효해질 때까지 기다린다.
7. 준비 완료 후 `operation=inspect_character`, `character_id=GrassBoss`로 현재 조이를 검사한다.
   - 현재/상위 AI Action
   - Shooter와 실제 무기 참조
   - 잔탄
   - shooting, reloading, trigger 상태
8. 행동 전환이나 재장전을 검증할 때는 먼저 `subscribe_events`로 필요한 이벤트를 구독하고 동작 후 `poll_events`와 `inspect_character`를 함께 확인한다.
9. `call_method`는 해당 테스트에 꼭 필요할 때만 사용한다.
   - 허용 메서드: `OnStartOwnerAction`, `ReloadWeapon`, `AttackForEnemy`
   - 한 테스트 단계에서 1회만 호출한다.
   - 불확실한 재시도에는 새 키를 만들지 말고 같은 `idempotency_key`를 재사용한다.
   - `request_accepted`, `game_thread_dispatch`, 호출 전후 객체 유효성, dispatch 결과를 구분해서 확인한다.
   - 함수 반환만으로 gameplay 성공을 단정하지 말고 상태 변화·이벤트·화면을 함께 본다.

### 빌드 반복 시 세션 운용

- 이미 배포된 빌드를 반복 관찰할 때는 게임을 테스트 월드에 둔 웜 세션을 재사용한다.
- 새 PAK 또는 Lua를 배포해 재시작이 필요하면 캡처로 메뉴를 확인하면서 Palworld 자체 메뉴로 정상 종료하고, `get_game_window`에서 종료를 확인한 뒤 배포·재실행한다.
- 테스트가 끝난 뒤 즉시 새 배포가 필요하지 않으면 다음 작업이 바로 검사할 수 있도록 테스트 월드의 웜 세션을 유지한다.
- 테스트 중 렉은 현재 허용된다. 같은 상태를 확인하기 위한 불필요한 캡처, 함수 호출, 장시간 반복 측정은 만들지 않는다.

Runtime MCP의 세부 응답 의미와 전체 operation 목록은 `C:\Users\wjdck\Documents\UnrealPalworldMCP\Unreal_mcp\docs\palworld-runtime-mcp.md`를 참고한다.

## 모딩 시행착오 지식베이스

- 새 오류를 수정하기 전에 전체 과거 문서를 읽지 않는다. 먼저 `Tools\ModKnowledge.cmd search "<증상> <자산·함수·오류 문자열>"`로 `Knowledge/palworld_modding.sqlite3`의 선별 결론만 검색한다.
- 선별 결론만으로 원인이 불명확할 때에만 같은 검색에 `--sources`를 붙여 과거 문서·로그의 일치 청크를 확인한다. `Knowledge/entries.jsonl`이나 원문 로그 전체를 매번 읽지 않는다.
- `state=do_not_retry`인 실패는 해당 레코드의 `retry_condition`이 현재 자산·빌드·로그에서 충족되지 않으면 반복하지 않는다.
- 의미 있는 실게임 또는 빌드 시도가 끝나면 성공·실패·부분 성공·미확인을 구분하고, 정확한 증상, 시도, 실제 결과, 원인, 재시도 조건, 자산 경로, 오류 문자열, 출처를 한 레코드로 추가하거나 갱신한다. 추측은 관찰 사실처럼 기록하지 않는다.
- 새 레코드는 `Tools\ModKnowledge.cmd template` 형식으로 만들고 `Tools\ModKnowledge.cmd record --file <record.json>`으로 검증·적재한다. 동일 ID의 결론 갱신은 `--replace`를 사용한다.
- 지식베이스의 과거 `pass`는 현재 기능 완료 판정이 아니다. 현재 게임의 실제 자산과 현재 로그가 항상 우선하며, 플레이 품질은 계속 플레이어가 판단한다.

## 역할 분담

### Blueprint

- 조이 전용 다연장 미사일 무기와 투사체
- 4발 전탄 발사 시퀀스
- 구르기 실행
- 구르기 중 무적 상태
- 구르기 중 수류탄 생성 및 적을 향한 발사
- 행동 종료와 상태 복구

### Lua

Lua는 Blueprint만으로 해결되지 않는 경우에만 사용한다.

- 조이 액터 또는 컴포넌트 연결
- 피해 적용 전 damage interception
- Blueprint 함수 호출 bridge

Lua에서 전체 전투 AI, 복잡한 무기 상태기, 재장전 샘플링, 반복적인 CanShoot/IsReloading 감시를 만들지 않는다.

## 최소 상태값

필요한 상태는 아래 수준으로 제한한다.

- `bSalvoActive`
- `SalvoRemaining`
- `bDodgeActive`
- `bGrenadeSpawnedThisDodge`

복잡한 capability, generation, confidence, verdict 상태를 추가하지 않는다.

## 구현 범위에 포함되지 않는 것

- 기본 돌격소총 전투 재설계
- 전투 시작 수류탄 3개
- 미사일 자동 쿨다운이나 발동 조건 신규 설계
- 근접 후퇴
- 별도 액티브 스킬
- 헬기
- 파트너 스킬
- 카메라·탑승

다연장 미사일을 언제 발동할지는 이번 범위에서 새로 정하지 않는다. 현재 코드에 발동 경로가 있으면 그것을 사용하고, 없으면 플레이어 확인용 임시 호출 경로만 만든다.

## 작업 보고 형식

각 작업 후 아래만 보고한다.

1. 변경한 파일
2. 실제로 구현한 기능
3. 플레이어가 게임에서 확인할 항목
4. 현재 알려진 사소한 문제

장문의 검증 보고서는 작성하지 않는다.
