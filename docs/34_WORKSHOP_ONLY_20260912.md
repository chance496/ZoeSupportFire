# 창작마당 구독 비교를 위한 로컬 모드 비활성화 / 2026-09-12

사용자 요청: “일단 로컬모드는 다 비활성화 해. 구독해서 창작마당으로 해보게”.

- 게임 OFF에서 Native 로컬 모드 6폴더, Win64 조이 폴더, 활성 PalSchema 조이 폴더, 조이 PAK 2개를 로드 경로 밖으로 이동했다. 총 10경로·160파일을 이동 전후 SHA256으로 확인했다.
- Native 로컬 모드: BossRaidTestRoom, PalworldRuntimeInspector, ZoeExplosivesOnly, ZoeHelicopterTestField, ZoeSupportFire, ZSFNoZoeAutosaveGuard. 릴리·UniqueWeapons는 이미 설치 실행 폴더가 없었다.
- mods.txt에서 로컬 모드 이름 행을 제거했다. 조이의 비활성 행을 남기지 않아 이후 구독본의 enabled.txt 및 공식 설치 등록을 막지 않는다. 구독 전에는 조이 실행 파일 자체가 없어 실행되지 않는다.
- 창작마당으로 관리되는 UE4SS·PalSchema 및 기존 구독 선택 5개는 유지했다. 활성 기본 BP 로더·Keybinds·UEHelpers·UE4SS DLL은 현재 창작마당 원본과 해시가 같다. PalModSettings.ini 변경 0.
- 최종 로드 대상 PAK/UTOC/UCAS는 게임 원본 Pal-Windows.pak 하나다. 활성 Schema 모드 0, Native enabled.txt 0, Win64 조이 폴더 없음. 기존 비활성 .bak/.disabled와 Scripts 없는 Inspector IPC 기록은 실행 코드가 아니므로 보존했다.
- 개발 소스·0.9.55 배포 ZIP·세이브는 유지했다. ZIP SHA256은 `D8818CD7CE8F577790AFBB27F9ABC32BE4A93687531835E3A6434E7F2DF4F40F`다.
- 이번 작업에서 게임 실행이나 창작마당 구독/게시를 하지 않았다. 다음 실행은 사용자가 구독한 창작마당 설치본으로 비교한다.

백업: `Build/WorkshopOnly-20260912/backup-20260912-014245/`.
manifest.json에 원래 경로·대상·해시를 기록했고 mods.txt.before/after와 PalModSettings.ini.before를 보존했다. 복원할 때는 새 구독본과 겹치는지 먼저 확인하며 백업 전체를 덮어쓰지 않는다.

실행 절차: `Build/WorkshopOnly-20260912/disable-local.ps1`.
검증 결과: `Build/WorkshopOnly-20260912/final-verification.json` 및 백업의 result.json.
별도 읽기 전용 재검사에서도 활성 실행 경로 및 백업 160개 파일 해시를 확인했다.
