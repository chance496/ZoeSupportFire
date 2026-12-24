# 글라이더 비교 결과와 0.9.50 워크숍 배포 준비

현재 상태, 2026-09-06 12:21 KST: **standalone 비교 정상 결과를 분석하고 원래 조이 모드를
복원했다. 사용자가 추가 실게임 대신 워크숍 준비를 요청하여 0.9.50 패키지·설명·검증을 완료했다.
현재 업로드 전이며 비교 진단은 비활성, 정상 모드의 공통 글라이더 보호는 유지한다.**

## 마지막 standalone 결과

사용자 “몇번 해봤는데 기능은 문제없어”. 여러 시험 중 보존된 마지막 실행 1개만 독립적으로
확인했다. PID 31384 / TID 31968, 자료:
`Build/GliderStandaloneInstall-20260906-091305/Session-20260906-115939/`.
원본 UE4SS/guard/trace 3로그, 수집/설치 manifest, `analyze.py`, `events.csv`, `analysis.json`.

- 11:57:24.833 STANDALONE_READY/ONLY, UE4SS의 별도 모드 시작 확인.
  ZoeSupportFire/ZSF/ZSFCAUSE 로드·이벤트 문자열 0. 조이 기능 6개 설치 경로와 활성 설정 부재 확인.
- native 45행: 시작·모듈·standalone 5, 요청 8/캡처 복사 16/복귀 8/완료 8.
  현재 허용 6/stale 2/expired 0. native 후보와 실제 캡처 주소 모두 8/8 유일 연결,
  미완료 0, ordinal 연속/QPC 단조, 상한·incomplete·비활성/Fatal/access violation 0.
- Good 요청 3/5/7은 기존 RequestApplyLoadoutData → RequestApplyPalLoadoutData_ToServer
  → OnUpdateOtomoHolderSlot 경로다. 3과 7의 완료가 stale 차단됐다. 최초 Good 1과
  loadout Good 5는 Eagle 요청 전에 끝났고 당시 선택과 일치해 허용됐다.
- 이번에도 모든 Good 완료가 paired Eagle 완료보다 앞이다. 실제 완료 역전·덮어쓰기 발생이나
  무증상이 보호 덕분이라고 단정하지 않는다. 파티·활공·최종 actor 표본이 없는 진단이므로
  정확한 개체/슬롯/반대 방향 전환은 독립 검증하지 않았다. 정상 플레이는 사용자 보고다.
- 결론: 관측한 요청/낡은 완료 경로에 조이 전투·헬기·파트너 준비·Lua 복구·자산은 필요하지 않다.
  다른 모드와 native 보호·추적은 남아 있으므로 완전한 순정 원인 확정이나 모든 상호작용 배제를
  주장하지 않는다. 마지막 요청 이후의 native heartbeat/STOP 부재 한계도 유지한다.

## 비교 정리와 사용자 방향 전환

standalone 설치 `GliderStandaloneInstall-20260906-091305`는 Remove로 정확히 보관했다.
`RetiredDiagnostic/`의 DLL/활성 표식/로그를 유지하며 게임 로더 아래 standalone 폴더는 없다.

전체 비활성 백업 `ZoeModDisabled-20260906-091228`은 Restore 완료. 6개 경로/181파일/설정 2개를
해시 검증해 되돌렸고 두 원본 PAK를 유지했다. 이전 비활성 백업 062933도 이미 복원됐으므로
둘 다 다시 Restore하지 않는다. 생산 DLL `E16C7442…20142B`, main.lua `CA5AF05F…6ADFEB`,
보호 Lua 15개(엔트리 포함)/native 생산 입력 7개 불변 확인.

복원 직후 준비 기록은 `Build/GliderProductionFinal-20260906-120554/verification.json`이다.
이후 사용자가 “일단 워크숍 배포 준비하자 당장 문제는 없으니깐”이라고 지시했다.
그 기록의 상태를 배포 준비 우선으로 갱신했고 추가 통합 플레이 PASS로 바꾸지 않았다.
**지금 사용자에게 과거 비교 시험을 다시 시키지 않는다.** 새 증상이나 명시적인 추가 시험 요청이
없으면 배포 준비 결과에서 이어간다. 자동 업로드·게시를 실행하지 않았다.

## 다른 글라이더 보호 확인

`NativeBridge/glider_load_guard.hpp`의 decide는 현재와 요청 경로만 비교하며 팰 ID 분기가 없다.
공통 완료 hook이 같은 weak component를 확인하고 쓰기 전에 차단한다. 해당 공통 함수를 쓰는
다른 팰·등급·장비도 보호 대상이다. 단, 별도 `Scripts/zsf/party_recovery.lua`의 Lua 보조 복구는
Eagle 전용이다. 같은 경로 A→B→A는 허용하는 정책이며 모든 종류의 글라이더 문제 해결을 뜻하지 않는다.

사용자의 건다리 등 적용 질문에 대응해 기존 native 계약 검사에 합성 경로 4개를 추가했다.
질풍수리 이름 없이 팰/등급/장비 전환 시 stale 쓰기 차단 및 current 허용 PASS.
이는 코드의 종류 독립성 검사이며 건다리 실게임 검증으로 표시하지 않는다.
생산 native 코드는 수정·재빌드하지 않았고 기존 DLL을 그대로 배포한다.

## 패키지와 검증

배포 준비 폴더:
`Release/WorkshopUpload-0.9.50-20260906-121141/`

- stage `ZoeSupportFire-0.9.50-Workshop/`, ZIP, 파일별/ZIP SHA-256,
  `CHANGELOG.ko.txt`, `RELEASE_REPORT.ko.md`, `RELEASE_VERIFICATION.json`, `VALIDATION.log`,
  `GLIDER_VALIDATION.json`, 재실행 가능한 `verify_package.py`.
- 56파일/Lua 36개. ZIP CRC·중복·누락 검사 및 ZIP/stage/manifest/source 56/56 일치.
  현재 설치 런타임 53/53 일치. 두 PAK와 생산 DLL 모두 정상 설치본과 같은 해시.
- 헬기/미사일/음성/맵·수명 등의 통합·집중 Lua 배포 검사, 자산 구조 검사,
  native UE4SS ABI/lifecycle와 공통 글라이더 동작 검사 PASS.
- `Build-P2WorkshopRelease.ps1`에 공통 guard 필수와 trace/standalone marker 제외,
  `Scripts/zsf_test` 제외 확인을 추가했다. 비교 DLL/실험 Lua/개발 파일 혼입 없음.
- UAssetAPI의 외부 usmap 읽기/쓰기 열기 실패는 `Get-AssetValidationMapping.ps1`의
  해시 확인된 workspace 복사본으로 해결했다. HelicopterRelease/Prefetch 검사에 적용하고
  실제 자산 검사를 다시 통과했다. 초기 실패 로그도 보존했다.
- 기존 항목 3774098973, 버전 0.9.50, 로컬 last_published_version 0.9.49 유지.
  게시 성공 전에는 그 값을 갱신하지 않는다. 2026-09-05 후보는 보존했다.

ZIP SHA-256: `9451CF1D8128FBE56E689577760690DBF6148C4004EDC0A0092BEB09B26F7402`.
현재 원본·설치·배포 런타임 코드와 자산의 내용은 이 준비 과정에서 변경하지 않았다.
