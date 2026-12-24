# 조이 부재 결과와 글라이더 진단 단독 비교

최신 상태, 2026-09-06 12:21 KST: standalone 실게임 정상 결과와 stale 2건 확인.
비교 진단 정리 및 정상 조이 모드 복원 완료. 사용자 요청으로 0.9.50 워크숍 준비를
마쳤으며 미게시다. 현재 상태는 `docs/17_GLIDER_WORKSHOP_PREP_20260906.md`.
아래의 Install/Remove/Restore 및 시험 대기는 과거 기록이며 반복 실행하지 않는다.

현재 상태, 2026-09-06 09:15 KST: **조이 없는 실행에서도 같은 loadout 요청 경로와
stale 완료 차단 1건을 확인했다. 사용자 플레이 정상. 조이 모드의 기능·자산을 비활성화하고
글라이더 보호·진단만 있는 별도 DLL을 적용했다. 다음 실게임 결과 대기, 게임 종료 상태.**

## 이번 사용자 결과

사용자 “했고 문제없어”. 수집 자료는
`Build/GliderCauseInstall-20260906-083930/Session-20260906-090132/`이다.
원본 3로그, 설치 manifest, 재실행 가능한 `analyze.py`, `events.csv`, `analysis.json`,
기존 진단 3파일의 `restore-verification.json`을 보관했다.

- PID 29884 / native TID 29900. no_warmup PROFILE_INSTALLED 08:59:44.4806744,
  BOOTSTRAP_READY 44.5171925. 워밍업·partner 준비 scope 0, Lua 글라이더 복구 이벤트 0.
- native 44행: 시작·모듈 4, 요청 8/캡처 복사 16/복귀 8/완료 8.
  현재 허용 7/stale 차단 1/expired 0. 요청·완료는 native 후보와 실제 캡처 주소 모두
  8/8 유일하게 연결됐고 미완료 0, 상한·incomplete·비활성 기록 0이다.
  ordinal 연속/QPC 단조, ZSF ERROR/Fatal/access violation 0.
- 새 ZSFCAUSE_ROSTER 8개 중 첫 1개는 초기 빈 census다. 이후 7개는 같은 다섯 개체,
  has_zoe=false이며 Eagle 슬롯 1→4→1→4→1→4→1의 세 왕복을 확인했다.
  BOSS_VolcanicMonster 슬롯 0/CactusDoll_Dark 2/CatMage 3 고정이고,
  Eagle과 BOSS_WhiteAlienDragon이 슬롯 1/4를 교환했다.
- **이전 Eagle/CatMage 3/4 교환과 다르다.** 엄격히 같은 자리 조건에서 조이만 뺀
  횟수 비교로 취급하지 않는다. 다만 조이 없는 파티에서도 해당 요청/차단이 발생한다는
  양성 증거는 유효하다. 현재 두 프리셋을 다음 비교의 기준으로 고정한다.

| 구간 | Good/Eagle 요청 | Good 완료 판정 | Good 완료 순서 |
| --- | --- | --- | --- |
| 최초 진입 09:00:23 | 1/2 | 현재 선택과 일치해 허용 | Eagle 요청 전 |
| 1→4 09:00:38 | 3/4 | 선택이 Eagle로 바뀌어 stale 차단 | Eagle 요청 후, Eagle 완료 전 |
| 1→4 09:00:47~48 | 5/6 | 현재 선택과 일치해 허용 | Eagle 요청 전 |
| 1→4 09:00:56 | 7/8 | 현재 선택과 일치해 허용 | Eagle 요청 전 |

Good 요청 3/5/7에 기존 정적 분석으로 이름을 확인한
RequestApplyLoadoutData → RequestApplyPalLoadoutData_ToServer → OnUpdateOtomoHolderSlot
스택이 모두 있다. 반대 방향의 세 전환에서는 추가 native 요청 기록이 없다.

이번에도 모든 Good 완료가 해당 Eagle 완료보다 앞이다. 완료 역전이나 실제 actor 덮어쓰기가
이번 실행에서 발생했다고 주장하지 않는다. 조이가 없을 때는 생산 복구 관측 로그가 없으므로
실제 활공과 최종 actor/class의 독립 표본도 없다. 플레이 정상은 사용자 보고다.
파티 로그는 변화 시의 스칼라 표본이며 연속 감시가 아니고, native 마지막 기록 후의
상시 heartbeat도 없다. 이번 실행에서 조이 모드의 Lua·Blueprint·데이터는 여전히 로드됐다.

## 다음 비교본: 보호·진단만 분리

새 `TestModes/GliderStandaloneTrace/main.cpp`는 UE4SS native 호스트와 현재의 공용
`glider_guard_runtime.inl` / `glider_cause_runtime.inl`을 사용한다. 글라이더 이외의 전투,
Lua 연동, 파트너 준비, 워밍업, 헬기 코드는 포함하지 않는다. 빈 lifecycle callback만
상속하며 타이머·자산 로드·Lua 복구·파티 검색을 추가하지 않는다.

기존 bridge의 InlineHook/readable-region/jump-install 세 유틸리티 구간만 빌드 때 정확히
추출하고 구간 경계와 해시를 기록한다. 생산 소스는 수정하지 않았다. 글라이더의 요청·복사·
완료 세 hook과 보호 판정은 기존 공용 소스 그대로다. 현재 PE 크기/타임스탬프 및 서명 검증,
모듈 pin, 4레지스터 보존, 종료 후 trampoline 유지도 적용된다. 지원되지 않는 빌드는
설치하지 않는다. 정상 시작은 guard의 STANDALONE_READY와 trace의 STANDALONE_ONLY로 구별한다.

- 빌드: `Tools/Build-NativeGliderStandaloneTrace.ps1`.
- 기존 guard/trace 행동 검사의 include 대상만 실제 standalone 호스트로 바꿔 실행했다.
  완료 순서 역전/낡은 완료 쓰기 차단/유효하지 않은 데이터의 원래 처리 유지/weak 만료/할당 해제/
  4레지스터·복사 반환값/모듈 종료 후 원본 호출/현재 게임 서명/요청 후보 모호성·상한 검사 PASS.
- 실제 DLL을 별도 검사 프로세스에서 로드해 exports, 호스트 객체·metadata 배치,
  빈 callback 호출, 지원되지 않는 실행 파일, 중복 start 및 종료 후 start 거부 PASS.
- `Build/GliderStandaloneTrace/build-test.log`, `verification.json`, `build-inputs.xml`,
  `utility-provenance.json`. 기존 검사 코드에서 C4312/C4715 경고가 있었고,
  standalone main.cpp 자체의 컴파일 경고·오류는 없었다. 새 실게임 검증은 아직 하지 않았다.

## 현재 설치와 보존

1. 완료한 no_warmup 진단 3파일만 원본으로 복원·진단 보관했다.
   `Build/GliderCauseInstall-20260906-083930/RetiredDiagnostic/`.
2. `Tools/Set-ZoeModComparison.ps1`로 조이 기능의 6개 설치 경로/181파일을
   `Build/ZoeModDisabled-20260906-091228/`에 보관하고 활성 설정 2개에서 조이만 껐다.
   다른 모드와 세이브는 변경하지 않았다. 원본 파일과 두 PAK의 해시를 검증했다.
3. 별도 `Mods/NativeMods/UE4SS/Mods/GliderStandaloneTrace/`에 DLL과 enabled.txt만 설치했다.
   enabled.txt로 C++ 모드를 시작하는 경로는 현재 보유한 UE4SSProgram.cpp에서 확인했다.
   `Build/GliderStandaloneInstall-20260906-091305/manifest.xml` 및
   `installation-verification.json`. 설치 2파일 일치, 조이 설치 경로 6개 부재,
   native 생산 입력 7개 불변, 게임 종료를 재확인했다.

| 현재 standalone 파일 | SHA-256 |
| --- | --- |
| dlls/main.dll | 60603C6D8EDDA9E7C86407A01CC2DECD17BF73D85F166047CE22594074760F3D |
| enabled.txt | E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855 |

보관된 LogicMods PAK `67FE3783…66DA827`, Native PAK `1FAADA4A…21B443`.
조이 Lua·전투·헬기·자산·Lua 복구는 OFF, native 글라이더 보호·진단은 ON이다.
다른 모드도 유지하므로 **무모드 순정 실행이나 보호 없는 실행이라고 부르지 않는다.**

## 다음 사용자 시험과 수집

방금 사용한 **조이 없는 두 프리셋을 수정하지 않고 그대로** 사용한다. 게임을 실행해
프리셋을 세 번 왕복하고 매 전환 직후 활공한다. 끝나면 게임을 완전히 종료하고 결과를 알려준다.
조이를 다시 넣거나 슬롯 교환 대상을 바꾸지 않는다.

```powershell
./Tools/Glider-StandaloneTrace.ps1 -Operation Collect -BackupName GliderStandaloneInstall-20260906-091305
```

수집 후 새 PID/설치 이후 시간/STANDALONE_READY·STANDALONE_ONLY/조이 기능 로드 부재/
동일 loadout 호출 경로/요청·캡처·완료 연결/상한·비활성 여부부터 확인한다. 이 모드에는
Lua 파티·활공 표본이 없으므로 구성 유지와 활공 결과는 사용자 보고와 구별하고, 실제 전환은
native loadout 호출로 보강한다. 그 상태에서도 같은 요청/차단이 나오면 조이 기능 코드나
자산이 필요 조건은 아니라는 근거가 된다. 다른 모드·진단 타이밍의 영향은 별도로 남는다.

정리할 때에는 Collect 후 아래 순서로 진단만 보관한 뒤 조이 설치본을 되돌린다.
이전 전체 비활성 백업(062933)은 이미 복원했으므로 사용하지 않는다.

```powershell
./Tools/Glider-StandaloneTrace.ps1 -Operation Remove -BackupName GliderStandaloneInstall-20260906-091305
./Tools/Set-ZoeModComparison.ps1 -Operation Restore -BackupName ZoeModDisabled-20260906-091228
```

실게임 결과를 받으면 결과 수집·분석 → 다음 비교 선택 → 준비·검사·적용 → 테스트 안내의
기본 사이클을 유지한다. 새 결과 없이 원인 확정이나 실게임 검증 완료로 표시하지 않는다.
