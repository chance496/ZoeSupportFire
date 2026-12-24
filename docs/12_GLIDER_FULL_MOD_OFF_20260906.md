# 질풍수리 비교: 조이 모드 전체 비활성

현재 설치: 2026-09-06 12:21 정상 조이 모드 ON, native 보호 유지, 비교 진단 정리 완료.
ZoeModDisabled-20260906-091228과 이전 062933 모두 이미 복원됐다. 다시 Restore하지 않는다.
사용자 요청으로 0.9.50 워크숍 준비 완료·미게시. 현재 상태는 `docs/17_GLIDER_WORKSHOP_PREP_20260906.md`.
아래는 앞선 전체 비활성 및 부분 비교 기록이다.

현재 설치: 2026-09-06 07:43 조이 모드 활성/no_warmup이다. 조이를 고정한 Eagle 슬롯
교환 baseline에서 사용자 정상·stale 3건을 확인하고 같은 조건의 다음 비교를 적용했다.
최신 기록은 `docs/14_GLIDER_SLOT_TRANSITION_20260906.md`이며 아래는 과거 비교 기록이다.

현재 설치: 2026-09-06 07:29 전체 비활성은 해제됐고 baseline이 적용돼 있다.
새 실행도 사용자 정상·차단 0건이며 Eagle 개체/슬롯이 유지됐다. 실제 UI 조작 방식은
확인 답변 대기다. 다음은 조이를 고정하고 Eagle 위치만 바꾸는 프리셋 비교를 준비했다.
`docs/13_GLIDER_NO_WARMUP_20260906.md`를 참고한다. 아래는 전체 비활성 시험의 기록이다.

전체 비활성 결과, 2026-09-06 06:39 KST: 사용자 **“끝까지 정상”**. 새 실행 로그와
설치 상태에서 조이 Lua/DLL/Blueprint/PalSchema 미로드를 확인했다. 게임은 종료됐고
당시 모드는 계속 비활성 상태였다. 아래 설치 당시 대기 표시는 06:31의 기록이다.

2026-09-06 06:31 KST. 사용자 요청 “그럼 모드 비활성하 해. 비교해보자”에 따라
ZoeSupportFire 전체를 다음 실행에서 제외하도록 설정했다. 설치 경로/설정/백업은
검증했으며, 새 실행에서 실제 미로드 및 사용자 활공 결과는 아직 확인하지 않았다.

## 제외 범위와 보존

`Build/ZoeModDisabled-20260906-062933/`에 원본 설정 2개, 파일 181개 및 manifest를
보관했다. 디렉터리 4개와 PAK 2개를 로더 밖의 이 백업으로 이동했다.
작업 소스나 릴리스 전체를 과거 버전으로 덮어쓴 작업이 아니다.

| 제외한 게임 설치 경로 | 범위 |
| --- | --- |
| Mods/NativeMods/UE4SS/Mods/ZoeSupportFire | 실제 Lua/DLL 로더, enabled.txt, 부속 자산 및 로그 |
| Pal/Binaries/Win64/Mods/ZoeSupportFire | 남아 있던 레거시 설치 경로 |
| Mods/NativeMods/UE4SS/Mods/PalSchema/mods/ZoeSupportFire | 조이 아이템·파트너 스킬·캐릭터·번역 데이터 |
| Mods/ManagedMods/ZoeSupportFire | 조이 설치 정보와 기존 덮어쓰기 복원 manifest |
| Pal/Content/Paks/LogicMods/ZoeSupportFire.pak | 조이 Logic PAK |
| Pal/Content/Paks/~WorkshopMods/ZoeSupportFire/ZoeSupportFire_Native_P.pak | 조이 Native PAK |

- `Mods/PalModSettings.ini`에서 정확한 `ActiveModList=ZoeSupportFire` 한 줄만 제거했다.
  조이 모드가 게임의 활성 설치 목록에 남지 않게 한다.
- 실제 UE4SS `mods.txt`의 `ZoeSupportFire : 1` 두 줄은 각각 0으로 바꿨다.
  기존 중복 행이나 다른 모드 순서를 이번 비교 작업에서 정리하지 않았다.
- 관리용 InstallManifest에는 이전 파일을 복원하는 Backups 항목이 있었다.
  이 메타데이터도 원형으로 보관해 비활성 처리 중 예전 조이 파일이 복구되는
  경로를 함께 제외했다.
- **native 글라이더 보호와 Lua 사후 복구도 함께 빠진다.** 앞선 baseline/
  no_restriction/no_helicopter 진단처럼 보호를 유지한 부분 제외가 아니다.
- UE4SS, PalSchema, RemoteFastTravel, AlwaysWinFishing, PalModOptions의 활성
  항목과 관련 없는 설정 내용은 그대로다. 따라서 다른 모드가 없는 바닐라 시험은 아니다.
  창작마당 다운로드/구독, Steam 설정, 개발 소스와 릴리스, 세이브는 변경하지 않았다.

## 검증과 현재 한계

- 게임 프로세스 종료 상태에서 준비·적용·검증했다. 설치 경로 6개 부재,
  백업 181파일의 SHA-256/크기/개수 일치, 게임 활성 목록에서 조이 부재,
  UE4SS 조이 두 항목 0, 활성 PAK 검색에서 Zoe/ZSF PAK 0개를 확인했다.
- 두 설정은 조이 행을 제외한 모든 내용이 원본과 동일하다. 원본 및 비활성
  후보의 해시도 manifest에 기록했다. `verification.json`에 06:31 확인 결과를 남겼다.
- 적용 도구 `Tools/Set-ZoeModComparison.ps1`는 명시한 6경로/2설정만 처리하며,
  이동 전 절대 경계·reparse point·해시·목적지 부재를 검사한다. PowerShell 구문
  검사, Prepare, Disable, Verify가 통과했다. 생산 Lua/native/PAK 빌드는 변경하지 않았다.
- 현재 UE4SS.log는 이전 no_helicopter 실행 기록이다. 다음 실행의 미로드 확인은
  새로운 타임스탬프/PID의 로그와 설치 경로/활성 설정을 다시 확인해야 한다.
  전체 모드가 빠졌으므로 이전 glider-cause-trace.log를 새 실행의 내부 요청 증거로
  사용하지 않는다. 게임은 이번 작업에서 실행하지 않았다.

## 2026-09-06 06:39 전체 비활성 실행 결과

- 사용자 “해봤어”에 활공 결과를 확인했고 “끝까지 정상”이라고 답했다.
  프로세스 종료 후 `Build/ZoeModDisabled-20260906-062933/Session-20260906-063910/`에
  새 UE4SS.log, 실행 후 설정 2개, 비활성 manifest 및 analysis.json을 보관했다.
- 새 로그는 06:34:55.2182550에 시작하며 마지막 기록은 06:35:51.5333171이다.
  MainWorld_5 진입 기록이 있다. 조이 C++/Lua 시작, PalSchema 조이 데이터 로드,
  Blueprint 조이 모드 로드 및 ZSF 관련 문자열은 모두 0건이다.
  로그 SHA-256 `39E03C08E55D48C9FF4291A59F53F0B7824276918D7F8B15ED29AF05421994CC`.
- 조이 설치 경로 6개가 다시 생성되지 않았고 활성 Zoe/ZSF PAK도 0개다.
  게임 활성 목록의 조이 항목은 없고 UE4SS 두 항목은 0으로 유지됐다.
  보관한 181파일의 SHA-256도 모두 일치했다. 설정만 보고 미로드로 판정한 것이 아니다.
- 다른 모드의 시작과 PalSchema/BP 로더 실행은 로그에 남아 있다. UE4SS.log의
  Fatal error/EXCEPTION_ACCESS_VIOLATION 표시는 0건이지만 종료 callback/exit code나
  모든 게임 동작까지 이 로그로 검증했다고 주장하지 않는다. 이번 로그에는 실행 PID가 없다.
- **전체 조이 모드가 빠진 실행에서 사용자에게 증상이 재현되지 않았다.**
  이것만으로 우리 모드 무관 또는 바닐라 단독 결함이라고 결론내리지 않는다.
  앞선 모드 활성 비교에는 보호 코드가 있었고, 이번에는 보호와 내부 요청 추적이 모두
  없었다. 따라서 이번 내부 요청 충돌 횟수는 0이 아니라 알 수 없음으로 기록한다.
  모드를 켠 상태와 끈 상태의 요청 충돌을 동일한 방식으로 직접 비교한 결과는 아직 없다.
- 게임이 PalModSettings.ini의 `bNeedShowErrorOnNextStart=True`만 False로 바꿨다.
  나머지는 비활성 후보와 정확히 같고 mods.txt는 전체 해시가 그대로다. 향후 복원 시
  이 정상적인 설정 변경을 보존하고 조이 활성 행만 병합해야 한다. 현재 Restore의
  전체 설정 해시 검사는 이 차이를 감지해 중단하므로 원본 ini를 강제로 덮지 않는다.
  이번 수집에서는 설치본이나 설정을 변경하지 않았으며 모드는 계속 꺼져 있다.

## 사용자 추가 관찰: 조이가 파티에 있을 때만 발생한 것으로 기억

사용자는 전체 비활성 시험 후 “우리문제 맞는거 같아. 생각해보니 파티에 조이가
있을때만 버그가 있었던거 같아”라고 보고했다. 조이 파티 유무를 우선 조사 조건으로
추가하되, 이 기억 자체를 조이만 바꾼 통제 시험의 확정 결과로 취급하지 않는다.

- 기존 no_helicopter 실행의 낡은 Good 완료 5건을 직전/직후 파티 census와 연결했다.
  조이 없는 프리셋 → 있는 프리셋 구간은 요청 3/7/11의 3건, 반대 전환 구간은
  요청 5/9의 2건이었다. 자료는
  `Build/GliderCauseInstall-20260906-002900/Session-20260906-061315/party-transition-context.json`.
  이는 인접한 안정 파티 표본과의 연결이며 native 요청 순간의 모든 슬롯 상태를
  직접 기록한 결과는 아니다. 조이가 빠진 뒤 남는 상태/늦은 완료도 조사 범위에 둔다.
- 기존 두 프리셋은 조이 외에도 다른 팰과 파티 크기가 달랐다. 조이 포함 쪽은
  GrassBoss/BOSS_WhiteAlienDragon/CactusDoll_Dark/CatMage/Eagle,
  미포함 쪽은 NaughtyCat/Plesiosaur/SakuraSaurus/Eagle/빈 슬롯이다.
  따라서 다음 조이 유무 비교는 Eagle의 동일 개체와 슬롯, 나머지 팰을 고정하고
  조이 한 슬롯만 바꿔야 한다. 기존 왕복 결과를 이미 그런 시험이었다고 해석하지 않는다.
- 현재 소스에서 헬기 서비스 제외 중에도 PartyRecovery 및 파티/전투/음성 연결은
  생성·실행될 수 있다. Recovery.accept_census는 현재 조이 또는 직전 조이 존재
  (`has_zoe or self.had_zoe`)를 범위로 삼는다. 워밍업은 조이 파티 진입만의 처리가
  아니라 월드 단위 경로이며, 해당 C 실행에서 spawn/load_helper_class 마커는 초기 1쌍뿐이다.
  이것들은 검사 위치를 좁히는 근거이고 해당 함수가 native 충돌을 만들었다는 증거는 아니다.
- 새 생산 코드/자산/설치 변경은 하지 않았다. 현재 조이 모드는 계속 비활성이다.

## 사용자 비교와 해석

기존과 같은 월드·같은 두 프리셋에서 변경 전 한 번 글라이딩하고, 프리셋을
3회 왕복하면서 변경할 때마다 즉시 글라이딩한다. 결과를 확인한 뒤 게임을
완전히 종료한다. 게임을 켜 둔 채 기다릴 필요 없다.

새 실행에서 조이 모드 미로드가 확인되고 같은 증상이 재현되면, 현재 조이
코드/설치 데이터 없이도 증상이 난다는 근거가 된다. 다른 모드와 기존 세이브의
영향까지 배제해 바닐라 단독 결함이라고 단정하지 않는다. 증상이 없으면 이 시험의
미재현으로 기록하며, 보호를 유지했던 앞선 무증상 결과만과 비교해 인과를 확정하지 않는다.

## 복원

게임 종료 후 수집을 마친 다음 다음 명령으로 설치 직전 파일을 복원할 수 있다.

```powershell
./Tools/Set-ZoeModComparison.ps1 -Operation Restore -BackupName ZoeModDisabled-20260906-062933
```

복원 전 백업 해시와 원래 경로 부재를 검사한다. 게임 실행 중 설정 파일이 달라지거나
조이 경로가 다시 생성됐다면 그대로 덮어쓰지 않고 중단한다. 그 경우 새 상태와
로그를 먼저 보관하고 조이 항목만 병합해 복원해야 한다. 현재 복원은 아직 실행하지 않았다.
