# 로컬 read-only 성능 snapshot 프로필

이 프로필은 현재 소스의 최적화 전후 부하를 상태별로 비교하기 위한 로컬 전용
계측 산출물이다. 빌드는 현재 저장소를 별도 패키지로 복제하며 활성 설치본,
세이브, production `Scripts/main.lua`, 현재/과거 Workshop 릴리스를 변경하지
않는다.

## 출력 계약

- `zsf_perf_snapshot` 명령 또는 등록된 F8을 한 번 실행하면
  `ZSF_PERF_SNAPSHOT_V1 { ... }` 한 줄을 출력한다.
- 등록된 F7은 전용 월드 기능 회귀에만 쓰는 선택 입력이다. 탑승 중 한 번 누르면
  `WeaponUse` 경계를 1.2초 동안 유지한 뒤 실제 입력 해제 경로로 돌아간다.
  이 구간은 탄환을 발사하므로 순수 shipping-parity 성능 표본에는 포함하지 않는다.
- 입력을 사용할 수 없는 환경을 위해 60초가 지난 뒤 도착하는 기존 콜백 경계에서
  같은 형식의 snapshot 한 줄을 자동 출력한다. 전용 타이머나 새 게임 훅은 만들지
  않고 이미 실행되는 네이티브 on-update 통지와 전역 훅에서 마감 시각만 확인한다.
- 시작 로그와 파일 전용 로그는 없다. production과 같은
  `DeferredBootstrap.start` 지연 시작 경로를 사용한다.
- 명령과 자동 출력은 게임 상태, 서비스 스케줄, 카운터를 초기화하지 않는다.
  계측은 테스트 프로필의 기존 서비스 메서드와 UE 호출 어댑터를 감싸며 teardown
  때 원래 함수를 복구한다.
- 출력의 `profile_semantics=shipping_parity`와
  `diagnostic_gates_enabled=false`는 런타임 카운터와 시간 래퍼는 유지하되,
  운영 `log_level=WARN`에서 실행되지 않는 census·제어권 상세 진단도 동일하게
  끈다는 뜻이다. 판독기는 한 구간에 서로 다른 의미론이 섞이면 거부한다.
- 테스트 DLL은 production 네이티브 소스의 임시 복사본으로 빌드한다. production
  DLL과 네이티브 소스는 변경하지 않는다.

## 0.9.41 상태별 계측

각 스코프는 누적 `calls`, `total_ms`, `max_ms`, `errors`와 헬기 상태별 같은
값을 제공한다. 호출이 한 번도 없었던 상태 필드는 줄 길이를 줄이기 위해 생략된다.

- `helicopter_tick`: 헬기 서비스 전체 tick
- `native_ride_state`: 탑승 소유 marker/`IsRiding` 판독
- `native_ride_marker_state`: RiderMarker 단일 판독
- `mounted_context_availability`: 현재 조이 세션 유효성 판정
- `mounted_ai_tick_guard`: 캐시된 AI action component tick 억제 확인
- `mounted_heading_sync`: 지도 방향용 속도·카메라 판독과 폰 yaw 동기화
- `mounted_heading_source`: 속도·컨트롤러·비주얼 방향 소스 선택
- `mounted_control_watchdog`: 2Hz 탑승 소유권 상세 표본
- `mounted_combat_context_refresh`: 2Hz 전투·기관총 컨텍스트 갱신
- `mounted_combat_context_cache`: 전투 컨텍스트 캐시·재확인 본문
- `mounted_player_shoot_guard`: 플레이어 사격 차단 갱신
- `mounted_zoe_shoot_guard`: 조이 기본 사격 차단 갱신
- `mounted_machinegun_component_ensure`: 전용 기관총·조준 메시 확인
- `mounted_interact_adapter`: 탑승 상호작용 입력 사이클 전체
- `mounted_interact_input_state`: 기본 상호작용 키의 눌림·유지 시간 판독
- `mounted_interact_mapping`: 기본 상호작용 action→물리 키 해석
- `mounted_interact_enable_repair`: 플레이어 상호작용 비활성 플래그 복구
- `mounted_ride_interact_enable`: 조이 상호작용 컴포넌트 활성 확인
- `ride_target_watchdog`: 네이티브 Ride target override 저주기 감시
- `mounted_interact_census`: 탑승 중 1Hz 상호작용 인구조사
- `machinegun_input_poll`: 헬기 tick의 기관총 입력 판독
- `machinegun_mapping_refresh`: `WeaponUse` 매핑 갱신
- `machinegun_input_state`: 현재 매핑 키의 눌림 판독
- `machinegun_fire_loop_20ms`: 새 20ms 기관총 예약 콜백 본문
- `machinegun_aim_update`: 발사 직전 조준 갱신
- `machinegun_aim_trace`: 카메라 visibility line trace 포함 조준점 계산
- `shootbullet_dispatch`: 현재 장착 기관총 컴포넌트의 실제 `ShootBullet` UE 호출만
- `bonus_rocket_processing`: 기관총 탄 기반 보너스 로켓 큐 처리
- `bonus_rocket_spawn`: 확률 판정을 통과한 실제 로켓 생성

상태는 `absent`, `approaching`, `boarding`, `mounted`, `dismounting`,
`returning`, `destroyed`, `unknown`으로 분리된다. 중첩 호출의 시간은 포괄
시간이므로 여러 스코프의 `total_ms`를 합산하면 안 된다. `os.clock` 호출과 래퍼
비용이 포함된 진단 수치이며 production 비용 자체와 완전히 같지는 않다.

기존 party scan/watchdog, voice, target fallback, warmup, delayed action, 전역 훅,
네이티브 damage/popup/on-update 카운터와 지연 시작 시간도 그대로 출력한다.

## 빌드와 정적 검증

```powershell
.\Tools\Test-PerformanceSnapshot.ps1 -Force
```

산출물은 `Build/PerformanceSnapshot-01a00966` 아래에만 생성된다. 빌드와 검사는
게임 폴더로 배포하지 않는다. `PROFILE_MANIFEST.json`에는 production/활성 설치/
세이브 비변경 계약과 해시가 기록된다.

## 실게임 구간 측정

로컬 계측 stage를 별도 테스트 설치 절차로 올린 뒤 전용 월드에서 각 구간의 시작과
끝에 등록된 F8을 누른다. 권장 구간은 지상 유휴, 지상 전투, 소환, 탑승 유휴, 비행,
기관총 연사, 하차/재소환이다. 각 구간은 같은 조건으로 3회 반복한다.

단축키는 기본 키가 비어 있다고 확인될 때만 등록한다. 검사 API가 없거나
다른 모드가 사용 중이면 등록하지 않으며, 자동 보고는 계속 동작한다.
자동 보고의 `snapshot_keybind_installed`와 `machinegun_test_keybind_installed`가
각각 true일 때만 F8/F7을 사용한다. F9는 사용하지 않는다. 이 설치본에서
다른 모드의 기본 F9가 Ctrl+Alt 조합에도 반응하는 것을 실게임으로 확인했다.

기관총 기능 회귀는 탑승 후 `F8 → F7 → 1.4초 대기 → F8 → 1초 대기 → F8`
순서로 분리한다. 두 번째 snapshot에서 `mounted_machinegun_direct_shots`와
`shootbullet_dispatch`가 증가하고 오류가 0이어야 하며, 세 번째 snapshot에서는
직접 발사 수가 더 늘지 않아야 한다.

UE4SS 로그의 최신 실행을 읽고 두 snapshot 사이의 증분을 상태별로 요약하려면:

```powershell
.\Tools\Read-PerformanceSnapshot.ps1
.\Tools\Read-PerformanceSnapshot.ps1 -FromSerial 2 -ToSerial 3
```

한 snapshot만 선택하면 프로필 시작부터의 누적값을 출력한다. 두 개 이상을 선택하면
첫 snapshot을 기준선으로 사용한다. `lifetime_max_ms`는 선택 구간이 아니라 해당
프로필 실행 전체의 누적 최대값이다.
