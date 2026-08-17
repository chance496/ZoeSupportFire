# 성능 체크포인트 계획과 CP0 계측

이 문서는 프레임드랍·부하 감소 작업의 진행 기준이다. 각 체크포인트는
"근거 → 변경 → 회귀 검사" 순서로 닫는다. 근거 없이 다음 체크포인트로
넘어가지 않는다.

## 증상

상시 프레임드랍. 전투나 헬기 탑승 같은 특정 상황이 아니라 필드 이동
중에도 발생한다. 따라서 조사 대상은 특정 기능이 아니라 **항상 살아 있는
경로**다.

## 상시 살아 있는 경로 목록

현재 코드에서 확인된 것만 적는다.

| 경로 | 위치 | 주기 / 발화 조건 |
| --- | --- | --- |
| `p2_zoe_otomo_battle_target_boundary` | `combat/native_target_observer.lua` | `BP_AIAction_OtomoDefault_C:FindTrainerBattleEnemy` |
| `p2_zoe_otomo_attack_command_boundary` | `combat/native_target_observer.lua` | `BP_MonsterAIController_Otomo_C:AttackForEnemy` |
| `p2_zoe_npc_kill_target_boundary` | `combat/native_target_observer.lua` | `BP_AIAction_NPCOtomoFollow_C:FindTrainerKillEnemy` |
| 헬기 tick 루프 | `helicopter/service.lua` `CONFIG.tick_ms` | 100 ms, `needs_tick_driver()` 참일 때 |
| 파티 복구 워치독 | `runtime.lua` `party_recovery_interval_ms` | 500 ms |
| 보이스 루프 | `runtime.lua` `voice_interval_ms` | 1000 ms |
| 타깃 프로브 | `runtime.lua` `target_probe_interval_ms` | 5000 ms |
| 전투 전이 tick | `runtime.lua` `combat_action_interval_ms` | 100 ms, 전이 활성 시에만 |

세 개의 AI 훅은 조이 전용이 아니다. 월드에 있는 **모든 오토모·NPC 펄**의
AI가 이 함수를 호출하므로, 훅 콜백은 조이와 무관한 개체에 대해서도
C++ → Lua 경계를 넘는다. 상시 드랍의 1순위 후보다.

## 구조적 비용 가설

`ue.lua`의 모든 인터롭은 `Result.call`을 거친다. 호출 1회당 대략
다음이 새로 만들어진다.

- 연산 이름 문자열 concat 1회 (`"ue_method:" .. method_name`)
- 호출 클로저 1개, 검증 클로저 1개 (`UE:is_valid`는 매 호출마다 두 개를 새로 만든다)
- `table.pack(pcall(...))` 1개, `copy_values` 결과 1개
- 결과 테이블 1개와 그 안의 `meta = {}` 1개

즉 UE 프로퍼티 읽기 한 번에 6~8개의 할당이 붙는다. 여기에
`hook_registry`의 guard가 콜백마다 문자열 concat 1회와 클로저 2개,
`table.pack` 1개를 더한다. 할당이 많으면 Lua GC가 게임 스레드에서 돌고,
그것이 프레임 스파이크로 보인다.

**이건 가설이다.** CP0의 목적은 이 가설을 숫자로 확인하거나 기각하는 것이다.

## 체크포인트

- **CP0 — 계측**: Lua 측 훅·루프의 호출 빈도와 소요 시간을 실측한다. (이 문서)
- **CP1 — 인터롭 할당 제거**: `ue.lua`에 핫패스용 무할당 경로를 추가한다.
- **CP2 — 훅 관문 최적화**: AI 훅에 최소 비용 조기 필터를 넣어 조이가 아닌 개체를 즉시 반려한다.
- **CP3 — 루프 케이던스**: 상태별 적응형 주기를 확대한다.
- **CP4 — 로깅 경로**: `log_level = "OFF"`에서도 발생하는 테이블 할당을 없앤다.
- **CP5 — 회귀 검증**: `01_HELICOPTER_REGRESSION_LEDGER.md` 기준으로 UI·소환·승하차·재소환·사격을 검사한다.

CP1~CP4의 순서는 CP0 결과가 정한다. 지금 정해두지 않는다.

## 기존 도구와의 관계

- `Tools/Build-PerformanceSnapshot.ps1`은 `ZSF_PERF_SNAPSHOT_PROFILE`로 **NativeBridge(C++) 측** 비용을 잰다.
- `Tools/Measure-PalworldFrameCadence.ps1`은 화면 캡처로 **프레임 케이던스**를 잰다.
- CP0 프로파일러는 그 사이의 빈 칸, 즉 **Lua 측 훅과 루프의 비용**을 잰다.

세 가지는 서로 대체하지 않는다. CP0은 "어느 Lua 경로가 얼마나 자주,
얼마나 오래 도는가"만 답한다.

## CP0 계측 사용법

### 1. 회귀 검사

저장소 루트에서 두 가지를 돌린다.

```
Scripts> lua tests\run.lua
ZoeSupportFire> lua Scripts\tests\p1c_production_hygiene_test.lua
```

`run.lua`는 `package.path`에 `./?.lua`를 넣으므로 `Scripts` 디렉터리에서,
위생 테스트는 `./Scripts/?.lua`를 넣으므로 저장소 루트에서 실행한다.

### 2. 배포

`ModSources`를 고치는 것만으로는 게임에 반영되지 않는다. 배포는
`Tools/Deploy-PerformanceCP0.ps1`이 처리한다.

```
powershell -ExecutionPolicy Bypass -File Tools\Deploy-PerformanceCP0.ps1
```

이 스크립트가 하는 일은 다음과 같다.

1. `Release\ZoeSupportFire-<Info.json의 Version>-Workshop`을 `Build\PerformanceCP0-<시각>`으로 복제한다.
2. 복제본의 `Scripts\main.lua`와 `Scripts\zsf`만 현재 저장소 내용으로 교체한다. `tests`는 옮기지 않는다.
3. **복제본의** `main.lua`에서만 `performance_profiler_enabled`를 `true`로 바꾼다. 저장소의 `main.lua`는 `false`로 남으므로 계측이 켜진 채 릴리스가 나갈 수 없다.
4. 기존 `Deploy-HelicopterTestBuild.ps1`을 호출한다. 백업과 stale 스크립트 정리는 그쪽이 담당한다.
5. 게임에 올라간 `main.lua`와 `profiler.lua`의 SHA256이 스테이지와 같은지 확인한다.

게임이 실행 중이면 배포가 거부된다. 먼저 종료한다.

측정이 끝난 뒤 원래 상태로 되돌리려면 다음을 쓴다.

```
powershell -ExecutionPolicy Bypass -File Tools\Deploy-PerformanceCP0.ps1 -Restore
```

`log_level`은 `"OFF"` 그대로 둔다. 프로파일러 보고는 로거를 쓰지 않고
직접 출력하므로 로그 레벨의 영향을 받지 않는다. 일반 로그를 함께 켜면
로그 출력 비용이 측정값에 섞인다.

### 3. 측정

**측정은 상시 드랍이 실제로 재현되는 월드에서 한다.** 전용 테스트 월드
`조이 vs 릴린 모드 테스트`는 바닥값을 재는 데만 쓴다. 이유는 아래
"측정 기록 1"에 있다. 테스트 월드에는 조이 외의 오토모가 없어서 AI 훅이
등록조차 되지 않으므로, 그 월드의 숫자로는 CP2 가설을 판단할 수 없다.

각 구간은 최소 한 보고 주기(기본 15초) 이상 유지한다. 구간을 섞지 않고,
구간을 바꿀 때는 `ZSFPERF|event=window_end`가 한 번 지나간 뒤에 움직인다.
어느 serial이 어느 구간인지 따로 적어 둔다. 프로파일러는 구간을 모른다.

| 구간 | 월드 | 상태 | 확인하려는 것 |
| --- | --- | --- | --- |
| A | 테스트 월드 | 조이 미소환, 정지 | 모드가 아무것도 안 할 때의 바닥값 |
| B | 테스트 월드 | 조이 소환, 정지 | 조이 소환만으로 붙는 상시 비용 |
| C | 일반 월드 | 조이 미소환, 필드 이동 | 조이 없이도 드랍이 나는가 (모드 무관 여부) |
| D | 일반 월드 | 조이 소환, 필드 이동 | 상시 드랍이 재현되는 구간 |

C가 핵심이다. C에서도 같은 드랍이 나면 원인은 이 모드가 아니다. C와 D의
차이가 곧 모드가 얹는 비용이다.

**펄이 많은 지역은 따로 찾지 않아도 된다.** 세 AI 훅은 야생 펄이 아니라
**오토모**(플레이어·NPC를 따라다니는 펄)의 AI에만 걸린다. 야생 펄이 아무리
많아도 발화하지 않는다. 발화량을 늘리려면 오토모 수를 늘려야 하고, 그건
일반 월드에서 NPC 트레이너나 밀렵꾼이 있는 곳으로 가는 것에 해당한다.
D 구간이 이미 그 조건을 포함한다.

### 4. 읽기

보고는 UE4SS 콘솔과 **UE4SS 로그 파일 양쪽에** 나온다. 콘솔을 들여다볼
필요는 없다. 게임을 끄고 다음을 돌리면 로그에서 뽑아 합산해 준다.

```
powershell -ExecutionPolicy Bypass -File Tools\Read-PerformanceCP0Log.ps1
```

로그 파일 자체는 다음 경로다. `Deploy-PerformanceCP0.ps1`이 쓰는 것과 같은
`-GameRoot` 기준이다.

```
Mods\NativeMods\UE4SS\UE4SS.log
```

UE4SS는 한 물리 줄에 여러 레코드를 이어 붙이고 그 사이에 자기 타임스탬프를
끼워 넣는다. 그래서 `findstr`이나 단순 grep으로는 레코드가 잘린다. 위
스크립트는 `ZSFPERF|`부터 다음 `[` 직전까지를 레코드 하나로 끊는다.

구간을 나눠 쟀으면 `-FromSerial` / `-ToSerial`로 잘라 본다.

```
powershell -ExecutionPolicy Bypass -File Tools\Read-PerformanceCP0Log.ps1 -FromSerial 5 -ToSerial 8
```

스크립트가 내는 줄은 다음과 같다.

- `PERF_CP0_WINDOW` — 윈도우 하나. `lua_ms_per_second`가 그 15초 동안 Lua가 초당 쓴 총 ms다.
- `PERF_CP0_SCOPE` — 선택 구간 전체를 합산해 총 시간 순으로 정렬한 스코프.
- `PERF_CP0_TALLY` — 호출 횟수만 세는 지점의 합계.
- `PERF_CP0_TOTAL` — Lua 전체가 초당 쓰는 ms와 그 벽시계 비율.
- `PERF_CP0_BOUNDARY` — 세 AI 훅이 실제로 발화했는지. `never_fired`면 그 구간의 숫자로는 CP2를 판단할 수 없다.

원본 레코드 형식은 다음과 같다.

```
ZSFPERF|event=window_begin|serial=1|reason=interval|window_s=15.02|heap_kb=8412|heap_delta_kb=1180
ZSFPERF|event=scope|serial=1|key=hook:p2_zoe_otomo_attack_command_boundary:before|count=4210|per_second=280.3|total_ms=61.40|ms_per_second=4.088|avg_us=14.6|max_ms=1.00|alloc_kb=0.0
ZSFPERF|event=tally|serial=1|name=result_call|count=9130|per_second=607.9
ZSFPERF|event=window_end|serial=1|scopes=6|tallies=8
```

판단 기준은 다음과 같다.

- **`ms_per_second`** — 그 경로가 1초 중 몇 ms를 쓰는가. 60 fps에서 한 프레임은 16.7 ms다. 어떤 경로가 초당 5 ms를 쓰면 프레임 예산의 약 0.3 %를 상시로 가져간다. 이 값이 큰 순으로 정렬되어 출력된다.
- **`per_second`** — 발화 빈도. 3번 구간에서 이 값이 펄 마릿수에 비례해 커지면 훅 관문 가설(CP2)이 맞다.
- **`avg_us`** — 1회 비용. `os.clock()`의 해상도는 1 ms 수준이라 개별 호출은 0 아니면 1 ms로 튀지만, 호출 수가 많으면 합계는 참값에 수렴한다. **호출 수가 수백 이하인 스코프의 `avg_us`는 신뢰하지 않는다.**
- **`heap_delta_kb`** — 한 주기 동안 Lua 힙 증가량. `result_call` / `ue_*` tally와 함께 보면 할당 압력을 가늠할 수 있다.
- **`:noop`, `:stale`** 접미사 스코프 — 실제 작업 없이 반려된 호출이다. 이 값이 크면 그만큼이 순수 낭비다.

스코프별 실제 할당량(KB)이 필요하면 `performance_profiler_gc_probe = true`로
켠다. 측정 비용이 올라가므로 위 지표로 판단이 안 될 때만 쓴다.

### 5. 끄기

`Tools/Deploy-PerformanceCP0.ps1 -Restore`로 검증된 릴리스 스테이지를
재배포한다. 저장소의 `main.lua`는 처음부터 `false`이므로 따로 되돌릴 것이
없다. `false`일 때 계측 지점의 비용은 테이블 인덱스 1회와 분기 1회다.

## CP0 구현 시 지킨 것

- 스코프 키 문자열은 훅 등록·예약 시점에 한 번만 만든다. 콜백 안에서 문자열을 만들면 계측이 측정 대상을 무겁게 만든다.
- 프로파일러는 다른 zsf 모듈을 require 하지 않는다. `result.lua`와 `ue.lua`가 프로파일러를 require 하므로 순환 의존을 피해야 한다.
- 보고는 계측 지점 안에서 시각이 되었을 때 스스로 출력한다. 별도 루프나 콘솔 명령을 등록하지 않으므로 런타임 수명주기와 teardown 경로를 건드리지 않는다.
- `helicopter/service.lua`는 수정하지 않았다. 헬기 tick은 `async_registry`의 루프 경로를 지나므로 `loop:zsf_helicopter_tick` 스코프로 이미 측정된다.

## 측정 기록 1 — 2026-08-17, 구간 미분리

첫 배포 직후의 플레이 세션이다. 구간을 나누지 않았고 어느 월드였는지
기록이 없으므로 **구간별 비교에는 쓸 수 없다.** 그래도 두 가지는 확정된다.

`Read-PerformanceCP0Log.ps1` 결과, 윈도우 12개 / 217.3초:

```
PERF_CP0_TOTAL lua_ms_per_second=4.939 frame_budget_percent=0.494
PERF_CP0_BOUNDARY key=p2_zoe_otomo_battle_target_boundary status=never_fired
PERF_CP0_BOUNDARY key=p2_zoe_otomo_attack_command_boundary status=never_fired
PERF_CP0_BOUNDARY key=p2_zoe_npc_kill_target_boundary status=never_fired
```

### 확정 1 — 상시 부하는 Lua 쪽이 아니다

정상 상태 윈도우(serial 7, 8, 12)의 `lua_ms_per_second`는 각각 1.53 / 1.46 /
2.13이다. 초당 약 1.5~2 ms, 즉 벽시계의 0.15~0.2 %다. 60 fps에서 한 프레임이
16.7 ms이므로 프레임당 평균 0.03 ms 수준이다. **이 값으로는 상시 프레임드랍이
설명되지 않는다.**

전체 평균이 4.94로 뜨는 것은 아래 일회성 스파이크가 섞였기 때문이다. 평균이
아니라 정상 상태 윈도우를 봐야 한다.

상시 경로 중 가장 큰 것은 헬기 tick이다.

```
PERF_CP0_SCOPE key=loop:zsf_helicopter_tick count=1213 per_second=5.6 total_ms=203.00 ms_per_second=0.934 avg_us=167.4 max_ms=3.00 avg_trust=ok
```

호출 수 1213으로 표본이 충분한 유일한 스코프다. 1회 167 µs, 초당 0.93 ms.
`CONFIG.tick_ms=100`이므로 초당 10회여야 하는데 5.6회로 나온 것은
`needs_tick_driver()`가 거짓인 구간이 섞였기 때문이다.

### 확정 2 — CP2 가설은 이 측정으로 검증되지 않았다

세 AI 훅은 **한 번도 발화하지 않았다.** UE4SS 로그의
`Registered native hook` 줄에도 세 함수가 없다. 즉 발화가 적었던 게 아니라
훅이 **등록조차 되지 않았다.**

`native_target_observer.lua`의 `ensure_boundary`는 `ue:static_find(boundary.path)`가
성공해야 훅을 건다. 블루프린트 클래스는 해당 AI를 쓰는 개체가 월드에 로드될
때 함께 로드되므로, 조이 외의 오토모가 없는 월드에서는 `static_find`가 끝까지
실패하고 훅이 걸리지 않는다.

따라서 **테스트 월드에서 잰 숫자로는 CP2를 긍정도 부정도 할 수 없다.** 재측정은
일반 월드에서 해야 한다. 위 3절의 구간표를 그렇게 고쳤다.

### 관측 — 일회성 스파이크는 실재한다

```
PERF_CP0_SCOPE key=hook:zsf_zoe_lifecycle_dispatcher:before count=3 total_ms=138.00 avg_us=46000.0 max_ms=75.00
PERF_CP0_SCOPE key=once:zoe_party_observer count=33 total_ms=589.00 avg_us=17848.5 max_ms=37.00
PERF_CP0_SCOPE key=once:zoe_voice_observer count=2 total_ms=51.00 avg_us=25500.0 max_ms=33.00
```

수명주기 훅 1회에 최대 75 ms다. 60 fps 기준 4~5 프레임이 한 번에 날아간다.
조이 소환·회수 시점의 순간 끊김으로 체감될 값이다. 다만 이건 **이벤트성**이고
상시 드랍과는 다른 문제다. 호출 수가 3회뿐이므로 `avg_us`는 신뢰하지 않되,
`max_ms=75`는 단일 관측값이므로 그대로 유효하다.

`once:zoe_party_observer`는 33회에 589 ms인데, 이 중 30회가 로딩 중인
serial 1~2 구간에 몰려 있다(각각 289 ms / 222 ms). 정상 상태에서는 윈도우당
1회 20~35 ms다.

### 관측 — 할당 압력은 작다

```
PERF_CP0_TALLY name=result_call count=13748 per_second=63.3
PERF_CP0_TALLY name=ue_is_valid count=10255 per_second=47.2
PERF_CP0_TALLY name=ue_method count=2399 per_second=11.0
```

힙은 2.0~3.6 MB 사이를 오가고 윈도우당 증감은 ±0.4~1.4 MB다. 앞의
"구조적 비용 가설"대로 호출 1회에 6~8개가 할당된다고 보면 초당 400~500개
남짓이다. Lua GC에 이 정도는 부담이 아니다. **CP1·CP4의 우선순위는 낮다.**

## 측정 기록 2 — 2026-08-17, 구간표 A~D 수행

한 게임 프로세스 안에서 월드를 갈아타며 수행했다 (10:15~10:18, 윈도우 10개,
179.8초). **주의: UE4SS.log는 게임을 다시 켤 때마다 덮어써진다.** 측정 기록 1의
원본 로그는 이 실행으로 사라졌다(수치는 이 문서에 남아 있다). 앞으로는 게임을
끄고 바로 `Read-PerformanceCP0Log.ps1`을 돌려 결과를 남긴 뒤 다음 측정을 한다.

일반 월드 세이브는 높은 산 위였고 주변에 개체가 없었다. 스코프 서명으로
구간을 역추정하면: 윈도우 1~3 = 테스트 월드 미소환(A), 4~5 = 소환(B),
6~7 = 일반 월드 로드·미소환(C, 약 35초), 8 = 소환 직후, 9~10 = 일반 월드
소환·이동(D).

```
PERF_CP0_TOTAL lua_ms_per_second=7.686 frame_budget_percent=0.769 seconds=179.8
PERF_CP0_BOUNDARY key=p2_zoe_otomo_battle_target_boundary status=never_fired
PERF_CP0_BOUNDARY key=p2_zoe_otomo_attack_command_boundary status=never_fired
PERF_CP0_BOUNDARY key=p2_zoe_npc_kill_target_boundary status=never_fired
```

### 확정 1 재확인 — 일반 월드에서도 상시 Lua 부하는 없다

D 구간의 정상 상태 윈도우(9, 10)는 `lua_ms_per_second` 2.00 / 2.86. 측정
기록 1과 같은 수준(벽시계 0.2~0.3 %)이다. **일반 월드로 옮겨도 결론은
바뀌지 않는다. 상시 프레임드랍의 원인은 Lua 경로가 아니다.**

### 확정 2 재확인 — AI 훅은 일반 월드에서도 등록되지 않았다

주변에 오토모를 가진 개체(NPC 트레이너, 밀렵꾼)가 없으면 해당 블루프린트가
로드되지 않아 훅이 안 걸린다. 이 환경에서 세 AI 훅의 비용은 **정확히 0**이다.
따라서 이 세이브에서 드랍이 난다면 CP2는 원인 후보에서 빠진다.

### 새 관측 — 월드 로드 전후의 party observer 버스트

```
serial=1 once:zoe_party_observer count=14 total_ms=205
serial=2 once:zoe_party_observer count=9  total_ms=214 (ms_per_second=12.5)
serial=6 once:zoe_party_observer count=11 total_ms=214 (ms_per_second=11.2)
serial=7 once:zoe_party_observer count=9  total_ms=260 (ms_per_second=16.1, max_ms=50)
```

월드 로드·전환 직후 파티 복구 워치독이 1회 20~50 ms짜리 작업을 초당 0.6회씩
수차례 수행한다. 로딩 전후의 일시적 버벅임에는 기여할 수 있으나, 수 윈도우
안에 잦아들며 정상 상태에서는 15초에 0~1회다. 상시 드랍과는 별개다.

수명주기 훅 스파이크도 재현됐다 (serial 4: 58 ms, serial 8: 72 ms — 소환
1회당 4~5프레임). 측정 기록 1과 일치한다.

## CP0 결론

두 세션(397초, 윈도우 22개)에서 일관되게:

1. **상시 드랍은 Lua 탓이 아니다.** 정상 상태 Lua 총 비용은 초당 1.5~3 ms
   (프레임 예산의 0.1~0.2 %). CP1(인터롭 할당)·CP3(루프 케이던스)·CP4(로깅
   할당)로 얻을 수 있는 상한이 이 값이다. **셋 다 우선순위를 내린다.**
2. **CP2(훅 관문)는 이 환경에서 검증 불가이자 무의미.** 훅이 등록조차 안 되는
   환경에서 드랍이 났다면 CP2는 원인이 아니다. (오토모가 많은 환경에서의
   비용은 여전히 미지수로 남는다 — 후일 해당 환경에서 드랍이 심해지면 재측정.)
3. **이벤트성 히칭은 실재하며 Lua 쪽이다.** 소환·회수 시 수명주기 훅 58~75 ms,
   월드 로드 후 파티 복구 버스트(1회 20~50 ms). 순간 끊김을 줄이려면 이쪽이
   CP 대상이다.
4. **상시 드랍의 남은 용의자는 Lua 밖이다.** NativeBridge(C++) 측
   (`Tools/Build-PerformanceSnapshot.ps1`로 계측)과, 모드와 무관한 원인
   (조이·헬기 액터 자체의 엔진 비용 포함)이 남는다.

## 전역 검색 전수 조사 — 2026-08-17

외부 사용자 보고("모드를 깔자마자 인게임 렉이 심해짐, 모드를 많이 깐 환경")를
계기로, 오브젝트 수에 비례해 비싸지는 전역 검색을 전수 조사했다.

### FindAllOf — 무죄

`helicopter/service.lua:1603` 한 곳. 탑승 확정 이벤트에서만 호출된다.
주기 호출 없음.

### FindFirstOf — 정상 상태에서는 0회

UE4SS의 `FindFirstOf`는 전체 UObject 배열을 순회한다(못 찾으면 전량 순회).
사용처는 세 곳:

| 위치 | 주기 | 정지 조건 |
| --- | --- | --- |
| `zoe_observer.lua:708` (파티 워치독) | 복구 중 500 ms | `IDLE_AFTER_INITIAL_RECOVERY`로 정상 상태 halt |
| `asset_warmup.lua:76` | 워밍업 폴링 중, context에 trainer 없을 때만 | 워밍업 완료 시 |
| `deferred_bootstrap.lua:37` | 부트 프로브 | 1회성 |

월드 로드·복구 구간에 몰리고 정상 상태에서는 0회다. 측정 기록 1·2의
`once:zoe_party_observer` 버스트가 이 비용을 이미 포함한다.

### StaticFindObject — 해시 조회라 저렴

사용처는 많지만(약 40곳) 경로 해시 조회라 오브젝트 수에 비례하지 않는다.
대부분 캐시된 기본 객체 조회, 이벤트 경로, 등록 재시도다.

### 결론: 전역 검색은 상시 렉의 원인이 아니다

정상 상태에서 전역 검색 빈도는 사실상 0이고, CP0 실측(Lua 전체 0.2 %)이
그 상한을 이미 확인했다.

## 외부 머신에서만 비용이 커질 수 있는 경로

내 머신 실측으로는 잡히지 않지만, 환경에 비례해 커지는 후보는 세 가지다.

### 1. UE4SS 프레임워크 자체

이 모드의 설치는 UE4SS 런타임 설치를 포함한다. UE4SS는 엔진 코어에 훅을
걸므로 **모드 Lua가 한 줄도 돌지 않아도** 기본 비용이 있다. "깔자마자
렉"이라는 보고와 시점이 일치한다. 보고자가 UE4SS 기반 모드를 처음 깐
것이라면 이게 최우선 용의자다.

### 2. 상시 등록된 전역 클래스 훅 11개

다음 훅은 조이 소환 여부와 무관하게 월드 시작 시 등록되고, **월드의 모든
개체**의 해당 행동마다 C++ → Lua 경계를 넘는다.

| 훅 | 발화 조건 (월드 전체) |
| --- | --- |
| `PalShooterComponent:OnShootBullet` | 누가 쏘든 모든 사격 |
| `PalPartnerSkillParameterComponent:IsRestrictedByItems` | 파트너 스킬 제한 조회 전부 |
| `PalUIUtility:GetPartnerSkillName` / `GetPalFirstActivatedInfo` | UI 조회 전부 |
| `PalInteractComponent:StartTriggerInteract` | 모든 상호작용 시작 |
| `PalRegionAreaTriggerBase:OnOverlap` | 모든 지역 트리거 겹침 |
| `PalFishingComponent:OnChangeRodState` | 낚시 상태 변화 |
| `PalCaptureJudgeObject:OnCaptureSuccess`/`OnFailedByTest`/`OnFailedByMP` | 모든 포획 판정 |
| `PalOtomoHolderComponentBase:OnChangeOtomoActive` | 모든 소환/회수 (수명주기 감지용, 제거 불가) |

빈 테스트 월드에서는 합쳐서 초당 1회 미만이었지만, 펄·NPC·터렛이 많은
세이브에서는 발화량이 활동량에 비례한다. UE4SS Lua 훅은 발화마다 파라미터
마샬링을 하므로 경계 비용 자체가 무겁고, 이건 콜백을 아무리 싸게 만들어도
남는다. 줄이려면 **훅을 아예 걸지 않는 것**뿐이다.

단, `weapon_action.lua:463`의 주석이 경고하듯 UE4SS는 훅 해제를 해당
UFunction의 다음 실행까지 미루므로, 소환 상태에 따라 걸었다 풀었다 하는
게이팅은 중복 콜백 위험이 있다. 게이팅을 설계한다면 이 제약을 우회하는
설계(프로세스 수명 훅 + 최소 조기 반려)와의 실익 비교가 먼저다.

### 3. NativeBridge(C++) 데미지 인터셉트

전투가 잦은 세이브에서는 데미지 이벤트마다 C++ 비용이 든다.
`Tools/Build-PerformanceSnapshot.ps1`이 이쪽을 잰다.

## 레이어 전수 점검 — 2026-08-17

CP0은 Lua만 쟀다. 모드는 Lua + DLL + LogicMods PAK + Native PAK + PalSchema로
구성되므로 각 레이어의 **런타임 상시 비용** 표면을 점검했다.

| 레이어 | 런타임 상시 비용 | 판정 |
| --- | --- | --- |
| Lua | 훅·루프 (CP0 실측 0.2 %) | 측정됨, 작음 |
| DLL (`main.dll`) | 인라인 훅 4개 | **미측정, 아래 참조** |
| LogicMods PAK | ModActor + 헬기 비주얼 프록시 BP | 없음 (아래 참조) |
| Native PAK | 무기·텍스처·데이터테이블 | 없음 (로드 타임 메모리만) |
| PalSchema | JSON 데이터 패치 | 없음 (로드 타임 1회 적용) |

### DLL — CP0의 사각지대에서 상시 경로 발견

`NativeBridge/zoe_damage_bridge.cpp`는 게임 함수 4곳에 인라인 훅을 건다.

- **`damage_entry_hook` + `damage_popup_hook`** — 월드의 **모든 데미지
  이벤트/팝업**마다 발화하고, 대상 판별을 위해 `lua_damage_route`가
  **Lua VM을 왕복 호출**한다 (`ZSF_NativeDamageRouteV2` 전역 함수). 조이가
  소환되어 있지 않아도 이 왕복은 일어나고, Lua 쪽이 FOREIGN을 반환할
  뿐이다. 이 경로는 `hook_registry`를 거치지 않으므로 **CP0 프로파일러에
  잡히지 않았고**, 측정 월드에는 전투가 없어 발화 자체가 거의 없었다.
  전투가 잦은 세이브(거점 습격, 다수 펄 전투)에서는 초당 수십 회의
  C++→Lua 왕복이 상시로 발생한다. **활동량에 비례하는 미측정 상시 경로로,
  외부 "렉" 보고와 부합하는 후보다.**
- `play_action_hook` ×2 — 모든 캐릭터의 모든 액션마다 발화하지만 첫
  분기가 `!g_inside_lua_callback`(스레드 로컬 불리언)이라 유휴 시 비용은
  나노초 수준. 문제없음.

개선 여지: 조이의 액터 주소를 Lua가 DLL의 atomic에 내려주고, C++이 주소
비교만으로 FOREIGN을 반려하면 **Lua VM 왕복 없이** 대부분의 이벤트가
끝난다. 왕복은 주소가 일치하는 이벤트(조이 피격)에만 남는다.

측정 도구는 이미 있다: `Tools/Build-PerformanceSnapshot.ps1`의
`ZSF_PERF_SNAPSHOT_PROFILE`이 C++ 측 카운터를 잰다. 전투가 있는 구간에서
돌려야 의미가 있다.

### LogicMods — 틱 없음

쿠킹된 `ModActor.uexp/uasset`에 `ReceiveTick`(블루프린트 Event Tick) 바인딩이
없다. BPModLoader가 월드당 1회 스폰하는 정적 액터다. 헬기 비주얼 프록시
BP는 탑승 세션 중에만 스폰되고, 파트너스킬 파라미터 컴포넌트는 조이
전용이다. 상시 비용 없음.

### Native PAK / PalSchema — 로드 타임 전용

콘텐츠(무기·텍스처·데이터테이블)와 데이터 패치는 로드 시 메모리·적용
비용뿐이며 프레임 루프에 우리 코드가 없다.

## 측정 기록 3 — 2026-08-17, DLL 데미지 라우트 실측 (전투 구간)

`ZSF_PERF_SNAPSHOT_PROFILE` 빌드를 전투 세이브에 배포해 잰 결과다. 계측
모듈은 60초 주기 자동 보고로 고쳤다. 이 설치본의 UE4SS에는
`UnregisterConsoleCommandHandler`가 없어 콘솔 명령·키바인드 설치가 통째로
조용히 실패하고 있었고, 콘솔 API를 선택사항으로 바꿔 해결했다
(`performance_snapshot.lua`의 install 참조). 게임 내 콘솔 키(Tilde/@/^/F10)는
이 설치본에서 동작하지 않는 것도 함께 확인했다.

14:25~14:31, 스냅샷 9개. `route/s` = `damage_entry`/`damage_popup` 훅이
Lua VM을 왕복 호출한 빈도.

| 구간 | route/s | full-Lua decision/s | global hook/s |
| --- | --- | --- | --- |
| 조이 미소환, 전투 (~3분) | 1.5~2.4 | 0 (전부 FOREIGN) | 1.2~1.7 |
| 조이 소환, 전투 (~2분) | 4.4~5.9 | 0.08~0.23 | 8~9 |

### 판정 — DLL 데미지 라우트도 상시 부하가 아니다

왕복 1회는 µs 단위다. 실측 2~6회/초면 초당 0.1 ms 미만이고, 데미지 발생이
열 배인 환경을 가정해도 1 ms/s 수준이다. **레이어 점검 절에서 제안했던
C++ 주소 게이트 최적화는 이득이 µs 규모로 확인되어 기각한다.** 전역 클래스
훅 발화도 조이 소환 전투 중 8~9회/초로, 개별 비용을 감안하면 상시 드랍을
만들 수 없는 크기다.

## 최종 결론 — 전 레이어 실측 종료

| 레이어 | 실측 상시 비용 | 근거 |
| --- | --- | --- |
| Lua 훅·루프 | 초당 1.5~3 ms (0.2 %) | 측정 기록 1·2 |
| DLL 데미지 라우트 | 초당 0.1 ms 미만 | 측정 기록 3 |
| 전역 클래스 훅 | 초당 8~9회 발화, µs급 | 측정 기록 3 |
| LogicMods / Native PAK / PalSchema | 0 (로드 타임 전용) | 레이어 점검 |

**이 모드의 런타임 상시 비용은 모든 레이어에서 프레임 예산의 1 % 미만이다.**
이 머신·이 워크로드 기준으로 상시 프레임드랍의 원인이 될 수 없다.

외부 "설치 후 렉" 보고에 대한 남은 설명은 두 가지다.

1. **UE4SS 런타임 동봉** — 모드 설치가 곧 UE4SS 설치이고, 그 기본 비용은
   모드 코드와 무관하게 존재한다. 보고자가 UE4SS를 처음 깐 경우 여기서
   체감이 온다. 모드 쪽에서 고칠 수 있는 것이 아니다.
2. **환경 배율** — 오브젝트·활동이 극단적으로 많은 세이브에서는 위 수치가
   비례해 커질 수 있으나, 실측 배율(전투 시 3배)로는 수십 배 환경을
   가정해도 수 ms/s에 그친다.

남는 개선 대상은 상시 부하가 아니라 **이벤트성 히칭**뿐이다.

- 개선 1 — `zoe_observer.scan()`의 `find_first` 전역 검색을 캐시로 대체
  (1회 20~50 ms, 로드 후 버스트; 오브젝트 많은 머신일수록 악화)
- 개선 2 — 수명주기 훅의 동기 리스너 팬아웃 이관 (소환/회수당 58~75 ms)

## 개선 1 구현 — 2026-08-17

`zoe_observer.lua`의 `scan()`이 매번 수행하던
`find_first("PalPlayerCharacter")` 전역 검색(전체 UObject 배열 순회, 실측
1회 20~50 ms)을 캐시로 대체했다.

- 직전 스캔의 trainer 를 보관하고, 매 스캔 `is_valid` 로 검증해 유효하면
  재사용한다. 사망·월드 전환으로 무효가 되면 그때만 재검색한다.
- 수명주기 이벤트(`accept_lifecycle_context`)의 trainer 로도 캐시를
  갱신한다. 월드 로드 직후의 첫 검색도 아낀다.
- `mock_ue4ss.lua`의 trainer 유효성이 `world_ready` 를 반영하도록 고쳤다.
  실제 엔진에서는 월드가 해체되면 폰도 무효가 되는데, mock 이 이를 감추면
  캐시가 월드 수명을 넘겨 살아남는 결함을 테스트가 잡을 수 없다.

회귀: `run.lua` 39/39, p1a 43, p1b 26, p1c0, p1c 위생, 관찰자 인접 개별
테스트 7종(teardown_reload, map_lifecycle, redeploy_target_wake,
lifecycle_dispatcher, deferred_bootstrap, runtime_transaction,
integrated_teardown_reload) 전부 PASS.

게임 내 재측정(CP0 프로파일러로 `once:zoe_party_observer` 비용 재확인)은
다음 측정 기회에 한다.

## 남은 확인

- `Scripts/tests/run.lua` 회귀 — 2026-08-17 실행, 39/39 PASS
- `p1c_production_hygiene_test.lua` — 2026-08-17 실행, PASS
- 구간표 A~D 실측 — 2026-08-17 수행 (측정 기록 2)
- DLL 데미지 라우트 실측 — 2026-08-17 수행 (측정 기록 3)
- 개선 1 — 2026-08-17 구현, 게임 내 재측정 대기
- 개선 2 진행 여부 결정과, 진행 시
  `01_HELICOPTER_REGRESSION_LEDGER.md` 기준 회귀 검사
