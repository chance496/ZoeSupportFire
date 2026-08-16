# VoiceWarmupAB 로컬 테스트

이 테스트는 완료된 `W-B-lua-single-owner`를 공통 기반으로 사용한다. 두 프로필 모두 `BP_ZSFAssetWarmup_C`를 Lua가 월드당 한 번만 소유하며, Lua, DLL, 훅, watchdog `CONTROL`, ModActor, 네이티브 PAK은 동일하다.

## 비교 변수

- `V-A-current-55`: 0.5.2의 현행 `BP_ZSFAssetWarmup`이다. 핵심 10개와 음성 45개를 기존 직렬 완료 체인으로 비동기 로드한다.
- `V-B-priority-2-per-100ms`: 같은 핵심 10개를 BeginPlay 프레임에 즉시 비동기 요청한다. 음성 45개는 첫 배치부터 100ms 간격으로 2개씩 요청하며 마지막 23번째 배치만 1개다.

V-B 음성 우선순위는 다음과 같다.

1. `summon`, `helicopter_boarding`
2. `combat_start`, `missile_salvo`, `dodge_counter`, `hurt`, `low_hp`, `combat_end`, `combat_taunt`
3. `region`, `fishing_start`, `capture_success`, `capture_fail`, `idle`

두 자산 모두 공개 상태 `core_ready`, `voice_ready`, `loaded_assets`, `warmup_failed`와 총 55개 계약을 유지한다. V-B에는 읽기 전용 관찰용 `core_requested_count`, `core_completed_count`, `voice_requested_count`, `voice_completed_count`, `voice_batch_count`가 추가된다. 동기 로드는 추가하지 않았고 Tick도 사용하지 않는다.

## 산출 및 검증

```powershell
powershell -ExecutionPolicy Bypass -File .\Tools\Build-VoiceWarmupAB.ps1 -Force
powershell -ExecutionPolicy Bypass -File .\Tools\Test-VoiceWarmupAB.ps1
```

산출물은 `Build\VoiceWarmupAB-01a00966` 아래에만 만들어진다. 빌드와 검증은 활성 설치본과 세이브를 쓰지 않으며, 전후 SHA-256을 비교한다. 두 stage의 허용 차이는 `LogicMods/ZoeSupportFire.pak` 하나이고, PAK 내부 허용 차이는 다음 두 항목뿐이다.

- `Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uasset`
- `Mods/ZoeSupportFire/System/BP_ZSFAssetWarmup.uexp`

## 실게임 읽기 전용 관찰

두 프로필을 각각 별도로 설치해 기존 `ZSF 상시 스캔 렉 테스트` 월드에 진입한 뒤 `palworld_runtime.inspect_actor`로 `BP_ZSFAssetWarmup_C` 하나를 읽는다. V-B의 기대 변화는 다음과 같다.

- 진입 직후: `core_requested_count=10`
- 음성 요청 중: `voice_batch_count`가 1부터 23까지 증가하고 `voice_requested_count`가 `2,4,...,44,45`로 증가
- 완료 후: `core_completed_count=10`, `voice_completed_count=45`, `loaded_assets=55`, `core_ready=true`, `voice_ready=true`

이 작업에서는 활성 설치본을 바꾸지 않았으므로 실게임 실행은 하지 않았다. 실제 A/B를 실행할 때는 기존 no-Zoe 전용 세이브와 save-specific autosave guard를 그대로 사용하고, 세이브를 편집하거나 복제하지 않는다.

## production 후보

채택 후보는 `NativeAssets\VoiceWarmupAB\Staggered\Pal\Content\Mods\ZoeSupportFire\System`의 cooked `BP_ZSFAssetWarmup.uasset`과 `.uexp` 쌍이다. 반드시 두 파일을 함께 교체한다.
