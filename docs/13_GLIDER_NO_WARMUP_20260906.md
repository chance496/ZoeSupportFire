# 질풍수리 비교: 자산 미리 로딩 제외 및 같은 파티의 기본 설정

최신 상태, 2026-09-06 12:21 KST: standalone 정상 결과 확인 후 원래 조이 모드와
워밍업을 복원했다. 사용자 요청으로 0.9.50 워크숍 준비 완료·미게시. 최신 상태는
`docs/17_GLIDER_WORKSHOP_PREP_20260906.md`이며 아래는 앞선 비교 기록이다.

최신 상태, 2026-09-06 07:43 KST: 조이를 고정한 Eagle/CatMage 슬롯 교환에서
사용자 정상·stale 차단 3건(시작 1/교환 2)을 확인했다. 같은 두 프리셋의 no_warmup을
적용했고 다음 실게임 대기다. 최신 요청 경로·설치·수집 명령은
`docs/14_GLIDER_SLOT_TRANSITION_20260906.md`를 따른다. 아래는 앞선 비교 기록이다.

현재 상태, 2026-09-06 07:29 KST: **새 baseline 실행도 사용자 정상·낡은 완료 차단 0건.
질풍수리는 같은 개체/슬롯을 유지했다. 다음은 조이를 계속 두고 질풍수리 슬롯을 바꾸는 비교다.**
현재 baseline 설치를 재검증해 그대로 사용할 준비를 마쳤다. 게임은 종료 상태다.

## 07:29 새 정상 결과 및 질풍수리 슬롯 비교 준비

- 사용자 보고: “플레이 문제 없음”. 새 실행 PID 24356 / native TID 29648.
  `Build/GliderCauseInstall-20260906-070705/Session-20260906-072550/`에 원본 로그 3개,
  `events.csv`, `analysis.json`, 설치 manifest를 보관했다.
- 요청한 시험은 저장한 프리셋 전환이었다. 실제 UI 조작 방식은 별도로 확인 질문을
  보냈으며 현재 답변 대기다. 파티 구성 표본만으로 프리셋 불러오기를 증명하지 않는다.
- baseline PROFILE_INSTALLED 07:22:42.6222958 / BOOTSTRAP_READY 42.6633645.
  warmup spawn/load_helper_class가 07:23:14.491~14.495에 begin/end를 기록했다.
  Lua 마커 46개 연속, partner 준비 16회/ensure_single 4회다.
- native 14행, 최초 요청 2/캡처 복사 4/복귀 2/완료 2이며 allowed_current 2,
  stale/expired 0이다. 마지막 완료 07:23:15.807 이후 추가 요청과 Lua 복구 변경 0.
  요청별 weak/path/component/캡처 주소와 유일 완료 후보 연결을 확인했다.
  ordinal 연속/QPC 단조이며 상한·incomplete·미완료·비활성 기록·ZSF ERROR·Fatal 오류 0.
  주기적 native heartbeat나 종료 STOP이 없다는 기록 한계는 계속 유지한다.
- 표본 22개/구성 구간 8개에서 Eagle은 모두 슬롯 4의 같은 개체이며 parameter는
  `1420542849104`다. 초기 로딩 중 1표본은 아직 ID None/partner_not_ready이고,
  Eagle 완료 후 21표본의 glider actor `1420791845296` 및 class 주소 `1421630049024`는 같다.
  이 초기 준비 표본을 Eagle 적용 후 덮어쓰기나 프리셋 결함으로 분류하지 않는다.
  조이 포함 활공 표본 4개/미포함 4개가 있고, 관측된 파티는 모두 5마리다.
- 조이와 WhiteAlienDragon 위치가 슬롯 0/1에서 달라져 앞서 요청한 네 슬롯 고정과
  정확히 같은 구성은 아니다. 다만 CactusDoll_Dark/CatMage/Eagle의 슬롯과 개체는
  유지됐다. 이전 양성 실행에서는 Eagle 슬롯도 4↔3으로 달랐으므로 이 차이를 분리한다.
- 설치 3파일/보호 Lua 14개/기존 PAK 2개를 재검증했다. 새 코드는 필요하지 않아
  기존 baseline을 사용한다. 다음 준비 기록:
  `Build/GliderCauseInstall-20260906-070705/NextTest-20260906-072805/verification.json`.
  이전 시험 준비 기록에는 실제 수집 Session과 결과/조작 방식 확인 대기를 연결했다.

### 지금 할 테스트: 조이는 고정하고 질풍수리 슬롯만 교환

1. 조이를 포함한 같은 5개체로 두 프리셋을 만든다. 조이는 두 프리셋 모두 같은 슬롯에 둔다.
2. A는 질풍수리를 마지막(5번째)에, B는 질풍수리와 바로 옆 일반 팰의 자리만 바꿔
   질풍수리를 4번째에 둔다. 조이와 다른 두 슬롯은 고정하고 다른 개체를 교체하지 않는다.
3. 저장을 마친 뒤 프리셋 불러오기 기능으로 A↔B를 3회 왕복하며 매 전환 직후 활공한다.
   게임을 완전히 종료한 뒤 결과를 알려준다. 현재 baseline/guard/복구/미리 로딩을 그대로 쓴다.

수집은 기존 `GliderCauseInstall-20260906-070705` manifest로 한다. 슬롯 교환에서 추가 요청/
충돌이 생기면 질풍수리의 파티 정리·재선택 경로를 조사한다. 그래도 미재현이면 과거 양성
실행에서 달랐던 나머지 파티 교체 범위를 비교한다. 다음 시험 결과는 아직 없다.

## 07:17 baseline 직접 교체·순서 변경 결과와 다음 시험

- 사용자 보고: “일단 다시 해봤어. 조이만 빼보기도 하고 순서도 한번 바꿨네 아무 문제 없어”.
  프리셋을 전환한 것으로 기록하지 않는다. 자료는
  `Build/GliderCauseInstall-20260906-070705/Session-20260906-071446/`의 원본 로그 3개,
  `events.csv`, `analysis.json`, `install-manifest.xml`이다.
- 새 PID 28000 / native TID 3472. baseline PROFILE_INSTALLED 07:11:47.4216088,
  BOOTSTRAP_READY 47.4579450. 07:12:17.596~17.600에 warmup spawn/load_helper_class의
  begin/end 4개가 실제 기록됐다. Lua 마커 52개 연속, partner 준비 18회/ensure_single 5회다.
- native 요청 2, 캡처 복사 4, 요청 복귀 2, 완료 2, 전체 14행이다. 최초 Good/Eagle
  모두 allowed_current이며 stale/expired 0이다. 마지막 완료는 07:12:18.716,
  이후 직접 교체·순서 변경 중 추가 글라이더 요청과 Lua 복구 변경 기록은 없다.
  ordinal/QPC/weak/path/component/실제 캡처 복사와 유일 완료 후보 연결을 검증했다.
  상한·incomplete·미완료·비활성 기록, ZSF ERROR 및 Fatal/access violation은 모두 0이다.
- 파티 표본 20개, 구성 구간 9개다. 조이는 슬롯 0/1/미포함으로 바뀌고
  BOSS_WhiteAlienDragon과 순서를 교환했다. 조이 대신 들어간 팰은 BOSS_VolcanicMonster이며
  동일 종의 서로 다른 개체 주소도 기록돼 있다. Eagle은 모든 표본에서 슬롯 4 및 같은
  개체/parameter `2421230854176`을 유지한다. 현재 glider actor `2423368688384`와
  class 주소 `2416124159872`도 유지됐다. 조이 포함 활공 표본 5개/미포함 3개다.
  관측된 파티는 모두 5마리지만 표본 사이의 잠깐 빈 슬롯이나 전체 조작 횟수는 확정하지 않는다.
- no_warmup과 이번 baseline은 모두 직접 조작에서 충돌 0이다. 미리 로딩을 켜도
  이번 직접 교체에서 추가 요청은 생기지 않았다. 다만 대체 팰도 달라지고 순서 변경이
  추가됐으므로 엄격히 동일한 A/B나 모든 warmup 영향의 배제라고 주장하지 않는다.
  이전 양성 프리셋 시험과는 조작 방식/교체 범위를 분리해야 한다.
- 로그를 보관한 뒤 설치 3파일/보호 Lua 14개/PAK 2개를 재검증했다. 진단 내용은 이미
  필요한 baseline이므로 재설치하지 않았다. 다음 준비 기록은
  `Build/GliderCauseInstall-20260906-070705/NextTest-20260906-071708/verification.json`.
  기존 manifest와 수집 명령을 계속 사용하며 다음 시험 결과는 별도 Session에 보관한다.

## 07:12 사용자 정정: 직접 교체 시험

사용자는 “프리셋이 아니고 그냥 조이만 다른걸로 바꿨다 넣었다 했었어”라고 정정했다.
06:58~06:59 no_warmup 실행은 조이 한 슬롯을 다른 팰로 직접 교체하고 되돌린 시험이다.
앞선 분석에서 구성 표본만 보고 프리셋 전환으로 해석한 것은 잘못이었다.
표본은 최종 파티 구성을 보여 주지만 어떤 UI 조작으로 구성했는지는 구분하지 않는다.
내부 충돌 0건이라는 관측은 유지하되 프리셋 전환 미재현 결과로 사용하지 않는다.
이전 양성 시험과 비교할 때 워밍업뿐 아니라 조작 방식과 파티 교체 범위도 달라졌다.

당시 다음 baseline은 이미 설치된 그대로 사용하고 조이 직접 교체를 반복하도록 했다.
이번 정정으로 진단 파일을 다시 교체할 필요는 없으며 기록과 시험 안내만 수정했다.

## 07:08 결과 수집과 다음 비교 적용

- 사용자 보고: “해봤어 아무 문제 없네”. 수집 자료는
  `Build/GliderCauseInstall-20260906-065320/Session-20260906-070259/`의 원본 로그 3개,
  `events.csv`, `analysis.json`, `install-manifest.xml`이다. 수집 전 설치 3파일의
  no_warmup manifest 일치와 게임 종료를 확인했다.
- 새 실행 PID 27324 / native TID 15984. PROFILE_INSTALLED 06:58:27.5548905,
  BOOTSTRAP_READY 06:58:27.5906562이며 프로필은 모두 no_warmup이다.
  Lua 마커 32개가 연속이고 warmup spawn/load_helper_class scope는 0개다.
  헬기 partner 준비 12회 및 ensure_single 3회의 begin/end가 기록됐다.
- native 14행: 요청 2, 캡처 복사 4, 요청 복귀 2, 완료 2, 시작/모듈 4.
  두 완료 모두 allowed_current이며 stale/expired는 0이다. 최초 Good 완료
  06:58:56.397 후 Eagle 요청 56.431, Eagle 완료 56.522 순서다.
  조이 직접 교체 시험 중 추가 요청이나 Lua 복구 변경 기록은 없다.
- ordinal 연속, QPC 단조, 요청별 weak/path/component 및 실제 캡처 복사 주소와
  완료의 유일 후보 연결을 확인했다. 미완료·incomplete·상한·비활성 기록 0,
  ZSF ERROR 및 Fatal/access violation 0이다. native에는 주기적 heartbeat나
  종료 STOP이 없으므로 종료 순간까지의 별도 생존 확인이라고 해석하지 않는다.
- 파티 표본 11개에서 5개 연속 구성 구간과 구간 사이 변경 4회가 확인된다.
  이는 주기적 표본 수이며 사용자의 모든 수동 전환 횟수를 확정하는 카운터가 아니다.
  슬롯 0만 GrassBoss(조이) ↔ Manticore_Dark이고 슬롯 1~4의 팰과 개체/슬롯은 동일하다:
  BOSS_WhiteAlienDragon / CactusDoll_Dark / CatMage / Eagle.
  양쪽 파티 수는 5다. 조이 포함 활공 표본 4개, 미포함 활공 표본 2개가 있다.
  Eagle parameter `2899269075136`, 현재 glider actor `2899138125136` 및 class 주소
  `2899173018752`가 전 표본에서 동일하다. 이 표본 자체가 class 이름을 해석하지는 않는다.
- 이전 양성 비교와 달리 내부 충돌도 미재현이지만, 이번에는 워밍업 설정·조작 방식·
  파티 교체 범위가 함께 바뀌었다. 워밍업을 원인으로 확정하지 않고 같은 직접 교체
  조건의 baseline을 적용했다. 조작 방식은 07:12 사용자 정정으로 확인했다.

no_warmup의 진단 3파일만 원본으로 복원해 검증하고 새 baseline을 백업 후 설치했다.
생산 코드/자산은 수정하지 않았다. 복원 검증은 위 수집 폴더의
`restore-verification.json`, 새 설치 기록은
`Build/GliderCauseInstall-20260906-070705/manifest.xml` 및 `verification.json`이다.

| 현재 baseline 파일 | SHA-256 |
| --- | --- |
| dlls/main.dll | 3F782CD95EB02E94279F5001D4339985BB5821AE8F96674368DCE08078487B76 |
| Scripts/main.lua | 24A7F34DED0B10BDF9C17849F34CCA85D1A92794C2E16430B3664B15E23757A7 |
| Scripts/zsf_test/glider_cause_profile.lua | 85D6B6D97AD39A37E25037F89A989CEDC978BC0237C071C5E2D325DD67E6A64A |

기존 검사된 진단 산출물과 native 입력 7개가 일치한다. 설치 3파일, 보호 Lua 14개,
기존 PAK 2개 해시를 확인했다. no_warmup과 옵션 차이는 asset_warmup_enabled=true뿐이다.
헬기·전투·음성·native guard·Lua 복구는 계속 켜져 있다. 코드가 바뀌지 않아 이번에는
native 빌드/Lua 계약 테스트를 반복하지 않았다. 이후 07:11 실행에서 baseline 실제 로드와
warmup scope를 확인했으며 결과는 위 07:17 기록을 따른다.

### 07:17 당시 안내한 테스트: 같은 구성의 프리셋 전환

1. 방금 시험한 월드에서 두 파티 구성을 각각 프리셋으로 저장한다. 두 구성 모두
   같은 질풍수리와 다른 3마리의 개체/슬롯을 고정한다. 조이 한 슬롯만 조이 ↔
   같은 일반 팰 한 마리로 다르게 하고 둘 다 5마리로 맞춘다.
2. 프리셋 저장을 마친 뒤 게임의 프리셋 불러오기 기능으로 두 구성을 3회 왕복한다.
   변경 전 한 번 활공하고 매 전환 직후 활공한다. 저장 준비 때의 직접 교체와 실제
   프리셋 전환 시험은 구분해 보고한다. 추가 순서 변경·전투·헬기 탑승·옵션 변경은 섞지 않는다.
3. 게임을 완전히 종료하고 결과를 알려준다. 현재 baseline 진단을 계속 사용한다.

새 수집 명령:

```powershell
./Tools/Glider-CauseTrace.ps1 -Operation Collect -BackupName GliderCauseInstall-20260906-070705
```

같은 구성의 프리셋 전환에서도 미재현이면 과거 양성 시험에서 달랐던 질풍수리 슬롯/
파티 교체 범위를 다음으로 분리한다. 프리셋 전환에서 추가 요청/충돌이 생기면
파티를 적용하는 경로를 조사하고 직접 교체 조건과 비교한다. 조이 모드가 최초 원인을
제공하는지와 native guard가 막는 게임 내부 완료 충돌의 기전은 구별해 기록한다.
결과 분석 후 다음 비교 적용까지 진행하는 기본 사이클을 유지한다.

## 06:55 no_warmup 설치 당시 기록

2026-09-06 06:55 KST. **no_warmup 비교본 적용 및 설치 검사 완료, 당시 사용자 실게임 대기.**
전체 모드 비활성을 해제했고, 기존 생산 구성에서 자산 미리 로딩만 끈 진단본을 적용했다.
게임은 종료 상태다. 아직 이 프로필의 실제 로드/활공/요청 충돌 결과는 없다.

## 진행 기준

사용자는 “확인후 다음 테스트까지 진행을 기본 사이클로 잡자”고 지시했다.
`AGENTS.md`에 결과 수집·분석 → 다음 비교 선택 → 준비·검사·적용 → 테스트 안내를
기본으로 기록했다. 실게임 결과를 받으면 분석만 보고하고 멈추지 않고 다음 비교
적용까지 진행한다. 원인이 확정되면 필요한 수정 및 검증으로 이어간다.

## 이번 후보와 비교 범위

- 제한 후크 제외와 헬기 서비스 전체 제외에서도 낡은 Good 완료가 발생했다.
  이번에는 남아 있던 자산 미리 로딩 경로의 영향을 비교한다.
- 이미 준비된 `no_warmup`은 `asset_warmup_enabled=false`만 생산 설정과 다르다.
  bootstrap의 기존 gate가 AssetWarmup 객체 생성을 생략한다. 헬기/전투/음성,
  일반 파티 관찰, PAK/PalSchema 데이터, native guard와 Lua 복구는 유지한다.
  Mod Options 사용자 저장 설정을 바꾸는 방식이 아니다.
- 현재 워밍업은 월드 단위 경로이고 C 실행의 spawn 마커도 초기에만 있었다.
  따라서 매 프리셋마다 그 함수가 직접 요청했다는 가설로 단정하지 않는다.
  이전 로딩/캐시/비동기 처리의 영향이 필요한지 제외 조건에서 확인하는 시험이다.
- 화면이 정상이어도 완료 전에 guard가 낡은 결과를 차단했을 수 있다.
  사용자 체감과 native 요청/캡처/완료 기록을 함께 확인한다.

## 전체 비활성 해제와 적용 검증

- `Build/ZoeModDisabled-20260906-062933/`의 6경로/181파일을 원위치로 복원했다.
  파일 해시를 검증했으며 그 manifest 상태는 restored다.
- 게임이 바꾼 `bNeedShowErrorOnNextStart=False`는 유지하고 조이 활성 항목만 되살렸다.
  `Set-ZoeModComparison.ps1`는 이 정확한 관찰된 단일 변경만 허용하며 다른 설정
  차이는 계속 거절한다. 병합 후보에서 조이 행 외 모든 내용이 현재 설정과 같음을 확인했다.
- 복원 ini SHA `E5DD27FEC20A25A4BE2251BCB26AC8A1B3DAB9419019AEEB03C6C99066464DCC`.
  UE4SS mods.txt는 원래 `6615A539…5AD0D0`로 복원했다. 기존 조이 중복 두 행도
  그대로 유지했으며 다른 모드 순서를 정리하거나 Steam 설정을 변경하지 않았다.
- 다음 진단은 실제 활성 로더의 DLL/main.lua/helper 3파일만 백업 후 적용했다.
  백업: `Build/GliderCauseInstall-20260906-065320/manifest.xml`.
  설치 검증: 같은 폴더 `verification.json`.

| 파일 | 설치 SHA-256 |
| --- | --- |
| dlls/main.dll | 3F782CD95EB02E94279F5001D4339985BB5821AE8F96674368DCE08078487B76 |
| Scripts/main.lua | BF367DFEE79846E8F6F730E620B15E1C517C0FF2826BBF07544F109FD10D6157 |
| Scripts/zsf_test/glider_cause_profile.lua | 85D6B6D97AD39A37E25037F89A989CEDC978BC0237C071C5E2D325DD67E6A64A |

- 보호 Lua 14개, native 빌드 입력 7개, staged helper와 진입점 template의 일치 확인.
  활성 Logic/Native PAK는 각각 `67FE3783…DA827`/`1FAADA4A…B443`로 소스와 동일하다.
- 복원 도구의 PowerShell 구문 검사 및 실제 복원·설치 검증 PASS.
  이미 검사된 Lua/native 진단 산출물을 사용했으며 이번 회차에 native/생산 Lua/PAK
  기능을 변경하거나 빌드·Lua 계약 테스트를 다시 실행하지 않았다.

## 당시 안내한 사용자 테스트 (실제 수행은 위 07:12 정정 참조)

1. 같은 월드에서 질풍수리 개체/슬롯과 다른 팰 3마리의 개체/슬롯을 고정한다.
2. 남은 한 슬롯만 조이 ↔ 글라이더 기능이 없는 일반 팰로 바뀌는 두 프리셋을 쓴다.
   두 프리셋의 파티 수는 같게 한다. 기존 두 프리셋처럼 다른 슬롯 전체를 바꾸지 않는다.
3. 변경 전 한 번 글라이딩하고 두 프리셋을 3회 왕복하며 변경 직후 바로 글라이딩한다.
   전투·헬기 탑승·옵션 변경은 섞지 않는다.
4. 게임을 완전히 종료하고 결과를 알려준다. 게임을 켜 두고 기다릴 필요 없다.

파티 조건도 이전 시험보다 좁혔으므로, 충돌이 사라져도 즉시 워밍업이 원인이라고
결론내리지 않는다. 이 경우 같은 새 파티 조건을 유지한 baseline 비교를 다음으로 적용한다.
충돌이 계속되면 워밍업이 없어도 발생한다는 양성 증거로 기록하고 다른 후보로 넘어간다.
첫 실행에서는 PROFILE_INSTALLED/BOOTSTRAP_READY, warmup scope 부재, 실제 설치 해시,
trace의 완전성/상한과 guard 활성부터 확인한다. 전체 비활성 실행의 옛 로그를 재사용하지 않는다.

## 다음 결과 수집

```powershell
./Tools/Glider-CauseTrace.ps1 -Operation Collect -BackupName GliderCauseInstall-20260906-065320
```

수집·분석 후 Restore로 이 진단 3파일만 원본으로 돌리고, 선정한 다음 진단을 적용한다.
세이브를 직접 편집하거나 삭제하지 않는다.
