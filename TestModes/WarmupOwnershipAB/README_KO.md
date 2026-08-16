# 워밍업 소유권 A/B 테스트

참조 작업: `01a00966-37eb-74b3-9fc0-a3e3c4a29bda` (`상시 스캔 렉 원인 점검`)

이 테스트는 `BP_ZSFAssetWarmup_C`의 월드 인스턴스 수만 2개에서 1개로 바꾼다.

- `W-A-current-dual-owner`: 검증된 0.5.2 `A-control` 스테이지의 바이트 단위 복사본이다. `ModActor` ChildActor와 Lua `SpawnActor`가 각각 한 개를 소유하므로 예상 인스턴스 수는 2다.
- `W-B-lua-single-owner`: `ModActor`의 `ZSFAssetWarmup` ChildActor SCS 노드만 제거했다. Lua `SpawnActor`가 유일한 소유자이며 예상 인스턴스 수는 1이다.

두 패키지에서 `asset_warmup_enabled=true`, watchdog `CONTROL`, 전체 Lua, DLL, 훅, PalSchema, 네이티브 PAK는 같다. `BP_ZSFAssetWarmup` 자체도 같아서 핵심 자산 10개와 음성 45개, 총 55개의 목록 및 현재 `LoadAsset` 방식은 바뀌지 않는다. 음성 지연 로드는 이 테스트의 변수가 아니며 별도 후속 A/B로 남긴다.

두 패키지는 Workshop 메타데이터가 없는 로컬 전용 산출물이다. 같은 내부 패키지 이름을 사용하므로 동시에 설치하지 않는다.

## 전용 세이브

- 월드 이름: `ZSF 상시 스캔 렉 테스트`
- 월드 ID: `23F28B874FC25B71A0340A811A8B9D91`
- 조건: 조이·팰·기지 없음

기존 월드를 그대로 재사용한다. 세이브 파일을 편집하거나 다른 슬롯으로 복제하지 않는다.

공통 보조 모드 `ZSFNoZoeAutosaveGuard`는 이 월드 ID가 실제로 확인된 경우에만 `PalSaveGameManager.bIsForceDisableAutoSave=true`를 메모리에서 유지한다. 대상 월드를 빠져나갈 때까지 값을 유지해 자동 저장과 종료 저장을 막고, 다른 세이브가 확인되면 원래 값으로 복원한다. 세이브 파일이나 NTFS 권한은 건드리지 않는다. W-A와 W-B에는 같은 가드를 사용하므로 워밍업 소유권 비교 변수에는 포함되지 않는다.

2026-08-16 실게임 재검증에서 대상 월드 진입 후 `AUTOSAVE_DISABLED`를 확인하고 타이틀 복귀 없이 즉시 강제 종료했다. 종료 전후 `Level.sav`, `LevelMeta.sav`, `LocalData.sav`, `WorldOption.sav`의 SHA-256과 수정 시각이 모두 그대로였다. 근거는 `AUTOSAVE_GUARD_LIVE_EVIDENCE.json`에 고정했다.

## 측정 절차

각 실행은 게임 프로세스를 완전히 종료한 상태에서 시작한다. 동일 시야, 해상도, 그래픽 설정을 유지하고 캐릭터를 움직이지 않는다.

1. 승인된 배포 단계에서 공통 `ZSFNoZoeAutosaveGuard`와 W-A 또는 W-B 하나만 설치한다.
2. 기존 전용 월드에 들어가 플레이 가능한 순간을 `t=0`으로 기록한다.
   UE4SS 로그에 `AUTOSAVE_DISABLED save=23F28B...`가 출력되는지 확인한다. `t=2초`까지 확인되지 않으면 저장 보호가 검증되지 않은 실행이므로 측정을 폐기하고 게임을 종료한다.
3. **최초 진입 구간:** 대기 없이 `t=0~60초`를 측정한다. 워밍업 생성·로드 비용이 포함되는 구간이다.
4. **안정화 간격:** 측정을 멈추고 `t=60~75초`의 15초 동안 그대로 기다린다.
5. **안정 구간:** `t=75~135초`의 60초를 별도로 측정한다.
6. 측정이 끝나면 타이틀로 돌아가지 않고 `Stop-PalworldWithoutExitSave.ps1`로 즉시 강제 종료한다. 자동저장 차단은 세이브 보호용이고, 강제 종료는 반복 측정 시간을 줄이기 위한 절차다.
7. 종료 후 세이브 해시를 다시 읽어 실행 전 해시와 비교한다. 한 바이트라도 달라졌다면 저장 보호 실패로 판정하고, 복구·복제하지 말고 해당 실행을 폐기한다.
8. 순서 편향을 줄이려면 `W-A → W-B → W-B → W-A` 순서로 반복한다.

최초 진입 구간과 안정 구간의 프레임타임 분포·0.5초 주기 스파이크를 섞지 않는다. W-B에서만 두 구간 중 하나가 개선되면 이중 워밍업 인스턴스가 원인이라는 근거가 된다. 차이가 없다면 인스턴스 수 가설을 기각하고 음성 지연 로드를 다음 A/B로 분리한다.

세이브를 읽기 전용으로 비교하는 명령은 다음과 같다.

```powershell
.\Tools\Get-WarmupOwnershipSaveHash.ps1
.\Tools\Stop-PalworldWithoutExitSave.ps1
.\Tools\Get-WarmupOwnershipSaveHash.ps1
```

현재 `SAVE_BASELINE.json`은 W-A 읽기 전용 스모크를 정상 타이틀 복귀한 직후인 `2026-08-16 17:39:12 +09:00` 상태다. 이 과정에서 가드 적용 전에 정상 자동 저장으로 기준 해시가 한 번 갱신됐으며 세이브 파일을 직접 편집하거나 복제하지 않았다. 이후 실행은 자동저장 가드를 먼저 확인한다.

## 읽기 전용 실게임 계수

월드가 준비된 뒤 `palworld_runtime`의 읽기 전용 `inspect_actor`를 다음 값으로 호출한다.

```json
{
  "operation": "inspect_actor",
  "actor_class": "BP_ZSFAssetWarmup_C",
  "properties": [
    "core_ready",
    "voice_ready",
    "loaded_assets",
    "warmup_failed"
  ]
}
```

응답의 `actor.candidate_count`가 W-A에서는 2, W-B에서는 1이어야 한다. 동시에 `loaded_assets=55`, `core_ready=true`, `voice_ready=true`, `warmup_failed=false`를 확인한다. 이 검사는 객체와 스칼라 속성만 읽으며 액터 생성·삭제나 세이브 변경을 하지 않는다.

현재 작업의 W-A 읽기 전용 스모크에서는 전용 월드 로드와 런타임 훅 3/3까지 확인했다. 다만 이전 `get_world_state` 요청이 검사 메일박스에 남아 `inspect_actor`가 거부됐고, IPC 파일을 강제로 삭제하지 않았으므로 실게임 개수는 기록하지 않았다. W-B도 활성 설치 보존 조건 때문에 배포하지 않았다. 따라서 2→1은 현재 `AB_COMPARISON.json`의 cooked Blueprint SCS·의존성 정적 증거이며, 이후 승인된 A/B 실행에서 위 호출로 최종 확인한다.

## 무결성 확인

빌드와 재검증은 저장소 루트에서 실행한다.

```powershell
.\Tools\Build-WarmupOwnershipAB.ps1 -Force
.\Tools\Test-WarmupOwnershipAB.ps1
```

검증기는 W-A가 기존 A-control과 완전히 같은지, W-A/W-B 스테이지 차이가 LogicMods PAK 하나뿐인지, PAK 내부 차이가 `ModActor.uasset`과 `ModActor.uexp`뿐인지 확인한다. ZIP 해시, 55개 로드 목록, Blueprint 소유권, 활성 A-control 무변경 상태와 세이브 가드의 정확한 월드 ID·복원 동작도 함께 검사한다.
