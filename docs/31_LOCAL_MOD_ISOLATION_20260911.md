# 끊김 비교용 로컬 모드 비활성화 / 2026-09-11

사용자가 심한 게임 끊김을 신고하고 다른 로컬 모드 비활성화와 조이 설치본의
배포 상태 정리를 요청했다. 성능 감시는 끄는 것으로 사용자가 명시했다.

## 수집 결과

- 작업 시작 시 게임 프로세스 OFF. 최신 로그는 06:12:45~06:15:44 실행 기록이다.
- 두 조이 main은 WARN, diagnostics·performance_profiler·GC probe·glider probe OFF.
  RuntimeInspector도 등록/활성 marker가 없었다. 로그의 ZSFPERF·ZSF_SP_DIAG 0행.
- 조이 두 설치 payload 각 57파일은 최종 0.9.53 stage와 이미 모두 일치했다.
  배포본과 다른 시험 코드를 제거해야 하는 상태는 아니었다.
- 변경 전 로그에서 AlwaysWinFishing, LilyOverhaul, UniqueWeapons 개발본의 실행을
  확인했다. 릴리에는 INFO 관찰 로그와 개발용 설정이 활성화돼 있었다.
- 프레임 시간 비교 자료가 없어 이 중 어느 모드가 끊김 원인인지 확정하지 않는다.
  무소모 네이티브 변경의 성능 우위 역시 프레임 실측으로 입증한 상태가 아니다.

## 적용

- AlwaysWinFishing, RemoteFastTravel, PalModOptions, LilyOverhaul, UniqueWeapons를
  비활성화했다. PalModSettings의 선택 모드 활성 행 3개를 제거하고 UE4SS 등록을
  OFF로 설정했다. RemoteFastTravel의 실제 코드 폴더는 작업 전부터 없었다.
- 다른 모드의 코드 폴더 4개, PalSchema 데이터 폴더 3개, PAK 3개를 현재 로드
  경로 밖의 작업 백업으로 이동했다. 총 10경로·88파일을 이동 전후 해시로 확인했다.
  설치 메타데이터·구독 정보와 이미 비활성인 시험 모드 폴더는 보존했다.
- 게임 활성 목록은 UE4SSExperimentalPW, PalSchema, ZoeSupportFire 세 개다.
  UE4SS에서는 이들을 위한 BPML_GenericFunctions, BPModLoaderMod와 기본 Keybinds도
  유지한다. PalModOptions는 선택 의존성이므로 이번 비교에서 비활성화했다.
- 조이 로컬을 최종 배포본과 대조했다. 두 payload 114파일, 실제 로드되는 Schema
  13파일 및 PAK 2파일, 총 129개가 모두 일치해서 조이 파일 교체는 0개였다.
- 현재 PAK 로드 대상은 게임 원본 Pal-Windows.pak와 조이 PAK 2개뿐이며 Schema
  데이터 디렉터리는 ZoeSupportFire만 남았다. 성능 감시·진단·Inspector는 OFF다.

0.9.53 ZIP SHA256:
`C7E01FD7770E65868A6845BDCBD5D17DA0EF1CD7DAA78A9CF533353C96C1458B`.
DLL `58CA4DD8EEA2C726D757B3167A913F54B2EE009DBB067751941517210CB54E10` 유지.
배포 ZIP·소스 동작 코드는 변경하지 않았다.

## 검증 및 다음 비교

파일/설정 검증과 독립 읽기 검토로 비활성화를 확인했다. 독립 검사에서는 ZIP을
직접 열어 두 로컬 payload 57개씩을 대조했고 추가 실행 코드도 없었다. 결과는
`Build/LocalModIsolation-20260911/final-verification.json`에 기록했다. 이번 작업에서는 게임을
실행하지 않았으므로 끊김 개선 또는 다음 실행의 로드 결과를 PASS로 기록하지 않는다.
다음 사용자는 전용 `조이 vs 릴린 모드 테스트` 월드의 같은 구간에서 이동·헬기
탑승을 비교한다. 세이브 파일을 직접 수정하거나 삭제하지 않았다.

변경 전 로그에는 PalSchema의 잘못된 아이템 정리용 시그니처 검색 실패가 있었다.
UniqueWeapons 콘텐츠를 비활성화한 이번 비교는 해당 아이템을 사용하던 본 월드의
호환성을 보증하지 않는다. 조이의 전용 시험 월드에서 우선 비교한다.

백업: `Build/LocalModIsolation-20260911/backup-20260911-062140/`.
`manifest.json`에 원래 경로, 이동 파일별 해시, 설정의 변경 전후 사본이 있다.
복원할 때 게임 OFF를 확인하고 이 manifest의 해당 모드 경로와 설정만 복원한다.
추후 사용자 변경이 있으면 이전 설정 파일 전체를 덮어쓰지 않고 활성 행만 병합한다.
적용 절차: 같은 상위 폴더의 `apply-isolation.ps1`. 이미 적용된 작업을 반복 실행할
필요는 없다. 게임·원격 창작마당 게시 상태는 변경하지 않았다.

## 되돌림 / 2026-12-24

비교가 끝난 뒤 활성 목록만 다시 켜졌고(`mods.txt` 2026-09-17), 옮긴 폴더는 돌아오지 않았다.
그래서 2026-09-11부터 12-24까지 PalModOptions가 로드되지 않았고 조이는 옵션 기본값으로
돌았다(2026-09-14 로그에도 없다). 게임의 모드 관리자는 설치 기록이 남아 있어 다시 설치하지 않았다.

- PalModOptions: 이 백업에서 복사해 되돌렸다. 코드는 창작마당 0.1.16과 같고, 저장된 조이
  옵션(2026-09-06)도 함께 돌아왔다. 작동 확인은 [39번 기록](39_HELICOPTER_REFACTOR_AND_NEW_ZOE_20261223.md)에 있다.
- RemoteFastTravel: 2026-12-23에 게임이 새 버전을 설치했다.
- AlwaysWinFishing: 목록에는 켜져 있지만 되돌리지 않았다. 2.1.1의 DLL은 1.0용(빌드 24575825)이라
  1.1.1에서 안전한지 확인되지 않았다.
- LilyOverhaul: 백업에만 있다. 목록에서도 꺼져 있다.
