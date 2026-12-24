# 조이 강화 모드

내부 패키지 식별자는 기존 설치·에셋·세이브 호환성을 위해 `ZoeSupportFire`를 유지한다.

현재 준비 패키지는 0.9.58이다. Palworld `1.1.1.106792`용이며 확인한 선행 모드 조합은
UE4SS `4.0.0`과 PalSchema `0.6.73`이다. 월드 로드 충돌, UE4SS 4.0.0의 미사일 직후 충돌,
헬기 결함 4건을 고치고 추가 음성 볼륨 옵션을 넣었다. 근거는
`docs/38_PALWORLD_1_1_1_COMPATIBILITY_20261223.md`에 있다. 이어서 헬기 코드를 여러 파일로 나누고,
미사일이 4발을 못 쏘고 끊기던 원인과 맨손 주먹질의 원인을 고쳤다. 근거와 실게임 결과는
`docs/39_HELICOPTER_REFACTOR_AND_NEW_ZOE_20261223.md`에 있다. 다음 게임 업데이트 때 할 일은
`NativeAssets/Compatibility111/README.md`에 기록한다.

0.9.56에서는 0.9.55 구독 테스트에서 신고된 비행 중 충돌을 다뤘다. 그 충돌의
직접 실패는 무효 UObject에 대한 `get` 조회였다. 공통 인자 처리는 실제
Local/RemoteUnrealParam만 읽도록 변경했고, 일반 게임 객체에는 이 조회를 하지 않는다.
투사체 미발사와 같은 원인인지는 미확인이며, 원격 실게임 재검증이 필요하다.
상세는 `docs/35_FLIGHT_CRASH_UNWRAP_20260912.md`에 기록한다.

0.9.55의 조이 이름·설명·기관총 이름은 기존 다섯 언어의
문구를 UI에 직접 반환한다. 조이 raw·번역 테이블 등록은 제거하고 헬기에 필요한
두 행은 플레이 가능한 월드가 준비된 뒤 게임 스레드에서 확인·등록한다.
0.9.54에서도 사용자 시작 충돌이 재발했으므로 초기 무재현을 해결로 판정하지 않는다.
분석·구조 변경·검증 범위는 `docs/33_STARTUP_CRASH_AFTER_TEXT_PATCH_20260912.md`에 기록한다.

0.9.52는 Palworld `1.0.4.102642`용 호환 갱신이었다. 네이티브 연결은 검증한 게임
빌드만 허용하며, 이전 DLL이 새 릴리스에 섞이면 배포 검사가 거부한다. 당시
선행 모드 조합은 UE4SS `2281fa31`과 PalSchema `0.6.7`이었다. 변경 근거·검증 범위와
선행 모드의 남은 문제는 `docs/20_PALWORLD_1_0_4_COMPATIBILITY_20260907.md`에 기록한다.

배포물에는 UE4SS가 로드하는 Windows x64 네이티브 DLL `dlls/main.dll`이 포함된다.
피해 무효화와 행동 제어에 사용하며, 검증된 게임 빌드와 일치하지 않으면 네이티브
기능을 활성화하지 않는다. 별도로 설치할 DLL 의존성은 없다.

실게임 확인 범위는 싱글플레이다. 협동의 로컬 리슨 호스트는 설계상 대상이지만
멀티플레이 회귀 검증은 완료하지 않았다. 원격 클라이언트와 전용 서버는 지원하지
않는다. 전투 코드 전체에 네트워크 권한 차단이 구현된 것으로 해석하면 안 된다.

현재 PAK는 `Mods/ZoeSupportFire/` 자산만 포함하며 기존 공유 자산 11개의
덮어쓰기를 제거했다. 조이 무기는 PalSchema로, 파트너 데이터는 월드 준비 후 Lua로 등록하고,
파트너 아이콘은 `GrassBoss` 요청에만 조이 전용 그림을 돌려준다. 공용 `Human`
아이콘 행과 `SphereSaving` 그림은 변경하지 않는다. 같은 조이 데이터 행이나
같은 객체 상태를 수정하는 다른 모드와의 충돌 가능성까지 제거한 것은 아니다.
제거 경로·정적 검사와 실게임 확인의 구분은
`docs/25_SHARED_ASSET_MIGRATION_20260909.md`에 기록한다.

사용자용 설치·지원 범위 고지는 `Workshop/README.txt`이며 배포에도 포함한다.

현재 릴리스 검사는 `Tools/Test-HelicopterRelease.ps1` 및
`Tools/Test-PakCompatibility.ps1`이며 `Tools/Build-P2WorkshopRelease.ps1`이 호출한다.
`Tools/Test-Release.ps1`은 0.2.6 프로토타입을 비교하는 과거 P0/P1 검사다.

현재 핵심 개발 문서는 세 개다.

1. `AGENTS.md`: 현재 목표와 작업·테스트 기준
2. `docs/00_CURRENT_SCOPE.md`: 미사일·회피와 헬리콥터 기능의 동작 요구사항
3. `docs/01_HELICOPTER_REGRESSION_LEDGER.md`: 헬리콥터 두 계획의 연속성, 현재 기준선, 보호 기능과 실패 경로

`NativeAssets` 아래 README는 해당 자산의 현재 구조를 설명한다. `Knowledge`와 `dist`는 과거 기록 또는 배포 산출물이며 현재 개발 지시문이 아니다.

글라이더 대체 이동수단은 형제 저장소 `../ZoeMotocycle`에 남아 있는 미완성
로컬 프로토타입이다. 완성·배포한 모드가 아니며 현재 배포 계획도 없다. 이
저장소는 해당 기능의 구현·재통합 소스·설정·자산을 소유하지 않고, 현재 런타임·
Mod Options·Logic PAK·빌드 stage에도 포함하지 않는다. 관련 검사는 배포물 혼입을
막는 부재 게이트뿐이다. 과거 원본과 SHA-256 manifest는 게임 로더가 스캔하지 않는
`E:\SteamLibrary\steamapps\common\Palworld\Mods\ModBackups\ZoeMotorcycleGlider-20260827-194220`
에 보존하며, 과거 조사 문서와 실패 기록은 역사 자료로 유지한다.

## Voice Framework 선택 연동

`VoiceFramework`에서 `palworld.zoe` 더빙팩을 활성화하면 미사일 일제사격,
회피 반격, 헬리콥터 탑승 이벤트만 프레임워크에 전달하고 이 모드의 내장
45개 음성은 재생하지 않는다. 외부 팩에 빠진 이벤트도 내장 음성으로
대체하지 않는다. 프레임워크가 없거나 활성 팩이 `None`이면 기존 음성과
`voice_enabled` 설정이 그대로 동작한다. `voice_enabled`는 내장 음성만
제어하므로 외부 팩의 활성화·볼륨은 Voice Framework에서 따로 설정한다.
