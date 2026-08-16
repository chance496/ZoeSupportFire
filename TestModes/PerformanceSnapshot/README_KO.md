# 로컬 read-only 성능 snapshot 프로필

이 프로필은 최적화 전후의 자동 부하 검사를 위해 현재 저장소를 로컬 패키지로 복제한 산출물이다. 활성 설치본, 세이브, `Scripts/main.lua`, 현재 버전과 역사적 0.5.2의 `Release/ZoeSupportFire-*-Workshop` 산출물은 변경하지 않는다.

## 사용 계약

- 콘솔에서 `zsf_perf_snapshot`을 명시적으로 한 번 실행할 때만 `ZSF_PERF_SNAPSHOT_V1 { ... }` 한 줄을 출력한다.
- 시작 로그, 주기 로그, 자동 snapshot, 파일 로그는 없다.
- 시작은 production과 같은 `DeferredBootstrap.start` 지연 경로를 사용한다. 테스트 전용 `profile_callback`은 출력하지 않고 측정값만 보관한다.
- 계측은 기존 게임 훅을 추가 등록하지 않는다. 테스트 전용 프로필이 기존 훅 콜백과 서비스 메서드를 감싸 누적 횟수만 센다.
- 명령은 상태를 초기화하거나 스케줄을 깨우지 않으며, 현재 카운터와 워밍업 Blueprint 공개 카운터를 읽기만 한다.
- 테스트 DLL은 production 네이티브 소스의 임시 복사본으로 빌드한다. popup 이벤트 카운터 전달과 `on_update`가 조기 반환을 통과한 실제 작업 횟수 전달만 켜며 네이티브 파일 로그는 컴파일하지 않는다.

## 한 줄에 포함되는 범주

- party scan 및 watchdog wake/halt
- 헬기 전체 tick, wake/halt, 상태별 tick
- voice event/ambient/deadline wake와 runtime/director tick
- target fallback probe tick/wake/halt
- 현재 월드 워밍업 actor, spawn/poll, core/voice asset request
- active/retired delayed action
- 기존 전역 훅 callback entry와 활성 runtime에서 실제 처리된 callback
- native full-Lua damage decision, popup hook 작업, `on_update` 실제 작업
- 지연 시작의 `module_require_ms`, `runtime_start_ms`, `total_deferred_ms`, `module_require_ratio_pct`

`warmup_actor_find_all_count`는 명령 실행 순간 `FindAllOf(BP_ZSFAssetWarmup_C)`가 반환한 유효 인스턴스 수다. `warmup_asset_request_count`는 staggered warmup Blueprint의 `core_requested_count + voice_requested_count`이며, 해당 공개 카운터가 없는 자산이면 `-1`과 `warmup_asset_request_counters_available=false`를 출력한다.

## 빌드와 검사

```powershell
.\Tools\Test-PerformanceSnapshot.ps1 -Force
```

산출물은 `Build/PerformanceSnapshot-01a00966` 아래에만 생긴다. 활성 게임 폴더로 자동 배포하는 단계는 없다.
