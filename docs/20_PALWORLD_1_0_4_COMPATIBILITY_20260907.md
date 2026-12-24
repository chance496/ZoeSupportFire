# Palworld 1.0.4 호환 갱신

2026-09-07 KST. 패키지 버전 0.9.52. 기존 작업 중인 소스와 기능을 기준으로
1.0.4에서 실제로 바뀐 네이티브 연결과 원본 게임 자산을 확인한다.

## 확인한 설치 환경

- Steam app 1623730, build 25094871, depot manifest 868868087024202254.
- 게임 실행 파일 SHA256:
  `44B6295E70AA37B83D1C42CE1DCF865A7FFADCD300298B0E49A02BAD8EB83443`.
- PE timestamp `0x6A97E443`, SizeOfImage `0x0A011000`, Unreal Engine 5.1.
- 게임 타이틀에서 `v1.0.4.102642`를 확인하여 Info.json의 MinRevision을 102642로 갱신했다.
- UE4SS `2281fa31`, PalSchema `0.6.7`, PalModOptions `0.1.16`.
  설치본과 Workshop 원본 파일의 해시가 일치한다.
- PalModOptions 클라이언트 두 파일은 0.1.16 DeveloperSDK와 일치한다.
  VoiceFramework는 현재 활성 설치에 없으며 선택 연동의 기본 음성 복귀 검사를 통과했다.

## 네이티브 변경 근거

변경 전 네이티브 소스는 1.0.3의 PE timestamp `0x6A734822`, SizeOfImage
`0x09FAD000`과 함수 주소 6개를 고정 검증한다. 현재 실행 파일의 PE 값과 실제
함수 위치가 다르므로 1.0.4용 주소·검증 프로필로 갱신했다. 이 판단의 근거는
소스 상수와 실행 파일의 직접 대조다.

기존 Lua의 `shipping_build_signature_mismatch` 경고는 ready 콜백을 아직 받지
못했을 때도 출력됐으므로, 그 로그만으로 PE 검증 실패를 판단할 수 없다. 첫 후보
실게임의 메모리 검사에서도 새 DLL의 훅 6개 설치가 확인됐다. 경고 이유를 실제
관찰 상태인 `native_bridge_not_ready`로 고쳤으며 이 문구 수정은 훅 설치·타이밍·
회피 정책을 바꾸지 않는다.

새 `native_game_contract`는 1.0.4 실행 파일의 함수 진입점 6개, 등록된 exec 3개,
호출 연결 7개와 구조체 정보를 빌드 전에 대조한다. 함수 RVA는 damage `0x2C256B0`,
owner `0x32D7BD0`, PlayAction `0x2BCF7A0`, PlayActionByType `0x2BCF9F0`,
action queue `0x2BD9000`, damage popup `0x2E65C10`이다. 독립 디스어셈블리
검토에서도 서명 일치와 훅 경계의 온전한 명령어를 확인했다. 런타임의 PE·서명
검증과 알 수 없는 빌드의 훅 설치 차단은 유지한다.

글라이더 완료 콜백은 선택 클래스와 액터 필드가 각각 `0x120→0x130`,
`0xE0→0xF0`으로 이동했고 액터 생성 delegate 호출도 추가됐다. 해당 콜백의
전체 `0x14C`바이트 검증 패턴을 새 코드에 맞췄으며, 정상 완료의 새 게임 동작은
원본으로 전달한다.
요청 경로의 soft-object path offset은 실행 파일에서 `0x110`으로 도출한다.

`FPalDamageInfo` 크기는 `0x130`으로 같으며, 사용 중인 17개 필드의 오프셋과
벡터 범위 2개를 새 실행 파일의 reflection descriptor와 bool setter로 검증했다.
행동 큐 필드 3개(`0x170`, `0x178`, `0x180`)도 현재 명령어에서 검증했다.
UE4SS 네이티브 연결에 필요한 export 13개는 유지됐다. DLL에 추가한
`ZSF_NativeGameProfileV1`은 `Palworld_1.0.4_PE_6A97E443_0A011000`을 반환한다.
릴리스·배포 검사는 이 프로필을 요구하며 실제 이전 1.0.3 DLL을 거부하는 검사도
통과했다. PalModOptions 소비자 SDK는 설치된 0.1.16 SDK와 동일해 교체하지 않았다.

근거: `NativeBridge/zoe_damage_bridge.cpp`, `NativeBridge/tests/native_game_contract.cpp`,
`Build/Compatibility104/native-audit-result.json`,
`Build/Compatibility104/native-independent-review.json`.

## 현재 게임 원본 자산 반영

설치된 1.0.4 게임 PAK와 타이틀 화면에서 생성한 현재 매핑
`NativeAssets/Compatibility104/Pal-1.0.4.usmap`을 사용했다. 추출·생성·패키징은
`unreal_mcp`를 통해 수행했다. 매핑 SHA256은
`E0D3C93BCFD608388F0D85DA1268C017BF09E9768662187893EEF96E6FCA2FBD`이다.

Native PAK의 자산 8개 중 현재 원본과 차이가 난 테이블 5개를 갱신했다.

- `DT_PalHumanParameter`, `DT_PalHumanParameter_Common`: 각각 원본 433행과
  새 `IsUncapturable` 필드, 퀘스트 NPC 4종의 `Nocturnal` 패시브를 반영했다.
  현재 원본과의 차이는 GrassBoss의 조이 파트너 이름·설명 ID에 한정된다.
- 글로벌·한국어 `DT_SkillNameText_Common`: 각각 원본 1,158행에 기존 조이 2행을
  추가했다. 새 `PARTNERSKILL_WorldTreeDragon_Sub` 행과 글로벌 문구 128개 변경을 보존한다.
- 한국어 `DT_PalFirstActivatedInfoText`: 원본 305행에 기존 조이 2행을 추가하고
  한국어 설명 8개 변경을 반영했다.

글로벌 첫 활성화 설명, 파트너 아이콘, GrassBoss 사격 애니메이션은 기존 바이트를
보존했다. 갱신하지 않은 글로벌 테이블을 포함해 테이블 6개, 원본 3,792행을
의미 단위로 비교했으며 허용한 조이 필드·행 외 차이는 없다. Native PAK의 payload
16개 파일 중 10개가 갱신됐고 6개는 동일하다. 새 출력 경로로 재빌드한 뒤
재추출한 16개 파일도 최종 payload와 모두 일치했다.

Native PAK 빌더는 명시한 매핑을 테이블 빌더에 전달하고, 테이블 빌더는 `RawExport`
해석 실패를 거부한다. 오래된 7월 매핑으로 인간 테이블을 갱신하면 출력 자산을
쓰기 전에 실패하는 검사도 통과했다. 기존 전역 매핑과 복구한 Keybinds 스크립트는
보존했고 새 매핑은 Workshop 런타임 패키지에 넣지 않았다.

근거: `NativeAssets/Compatibility104/README.md`,
`NativeAssets/Compatibility104/PROVENANCE.json`,
`Build/Compatibility104AssetAudit-20260907-195719/candidate-semantic-verification.json`,
`Build/Compatibility104AssetAudit-20260907-195719/builder-verification.json`.

## 선행 모드의 남은 문제

PalSchema 0.6.7은 1.0.4에서 `CraftItemCount_ApplyDataMapReturn`와
`FPalPlayerRecordDataRepInfoArrayThreadSafe_IntVal::ApplyDataMap`를 찾지 못한다.
공식 소스 확인 결과 아이템 정리 관련 훅 설치가 생략되지만 아이템 등록은 계속된다.
현재 로그에는 조이 무기 2종 등록과 파트너 테이블 갱신 오류가 없다. 제거된 커스텀
아이템이 남은 저장 데이터 정리 기능까지 정상이라고 판단하지 않는다.
세이브 파일은 직접 수정하거나 삭제하지 않는다.

- [PalSchema 0.6.7 공식 릴리스](https://github.com/Okaetsu/PalSchema/releases/tag/0.6.7)
- [UE4SS 2281fa31 공식 릴리스](https://github.com/Okaetsu/RE-UE4SS/releases/tag/2281fa31)
- [PalSchema 아이템 훅 구현](https://github.com/Okaetsu/PalSchema/blob/0.6.7/src/Loader/PalItemModLoader.cpp#L457)

2026-09-07 감사 시점에 확인한 최신 선행 모드는 이미 설치돼 있다. 위 문제를 조이 JSON/API 오류로
취급하거나 자체 패키지에 선행 모드 DLL을 동봉하지 않는다.

## 실게임에서 추가 발견한 수류탄 자산 문제

첫 후보는 정적 검사를 통과했지만 테스트 월드 진입 중 종료됐다. 실제 CrashContext는
`BP_ZoePinkFragGrenade_NPC:ProjectileComp`의 직렬화 크기가 `Got 194, Expected 19`라고
명시한다. 일반적인 데이터 손실 안내창을 세이브 손상으로 단정하지 않는다.

1.0.4의 `PalProjectileMovementComponent`에는 `SphereHomingRelicEffectCurve`가
추가돼 필드 수가 9→10으로 바뀌었다. 기존 cooked 수류탄 컴포넌트는 상속된 세 속성
(`InitialSpeed=1500`, `MaxSpeed=1500`, `bRotationFollowsVelocity=false`) 앞에서 9개
필드를 건너뛰도록 저장돼 있었다. 이를 10개로 교정하는 `09→0A` 한 바이트 변경으로
현재 매핑에서 같은 19바이트를 세 속성으로 정상 해석하게 한다. 변경 위치는
`BP_ZoePinkFragGrenade_NPC.uexp`의 바이트 오프셋 1017이며 `.uasset`과 나머지
바이트, 원래 4바이트 zero trailer는 동일하다. LogicMods PAK의 payload 198개
파일 중 이 파일 하나만 바뀌었다. 나머지 수류탄·미사일의 컴포넌트 2개는 빈 속성
목록으로 현재 매핑에서 정상 해석됨을 확인했다.

`Test-Palworld104Projectile.ps1`을 `Test-HelicopterRelease.ps1`의 필수 검사로
추가했다. 패키지의 컴포넌트 3개를 현재 매핑으로 읽어 native class, 속성값,
직렬화 크기와 trailer를 검사한다. 실제 충돌한 이전 PAK는 NPC 수류탄 `RawExport`
오류로 거부되고 최종 PAK는 통과한다. `Build-HelicopterLogicPak.ps1`도 교정한
정본 수류탄 파일을 명시적으로 덮어 넣어, 오래된 기반 PAK에서 재빌드해도 잘못된
헤더가 되살아나지 않도록 했다.

첫 후보 `Release/WorkshopUpload-0.9.52-Palworld1.0.4-20260907/`에는
`DO_NOT_UPLOAD_INITIAL_CANDIDATE.txt`를 남겼으며 최종 업로드 대상으로 사용하지 않는다.
그 후보의 ZIP/모의 검사 성공은 실게임 성공이 아니다.

근거: `Build/Compatibility104/WorldEntryCrash/CrashContext.runtime-xml`,
`Build/Compatibility104/native-live-prologues-33832.json`,
`Build/Compatibility104AssetAudit-20260907-195719/grenade104-byte-fix.json`,
`Build/Compatibility104AssetAudit-20260907-195719/projectile104-production-update.json`,
`Build/Compatibility104AssetAudit-20260907-195719/projectile104-gate-current.log`,
`Build/Compatibility104AssetAudit-20260907-195719/projectile104-gate-legacy-rejected.log`.

## 최종 빌드·패키지 검증

최종 릴리스 루트는
`Release/WorkshopUpload-0.9.52-Palworld1.0.4-Final-20260907/`이다.
하위 `ZoeSupportFire-0.9.52-Workshop/` 폴더와
`ZoeSupportFire-0.9.52-Workshop.zip`이 배포 산출물이다.

| 산출물 | SHA256 |
| --- | --- |
| 최종 ZIP | `D3B226670B50E65C57C32F249B0DC9A0B4508CD2E2AE8B7D5C2DE51F17192939` |
| `dlls/main.dll` | `0F85458E4D1D2D47213232BF3AD8C893255D215AABAE270474A3A8B315F4B7D3` |
| `Paks/ZoeSupportFire_Native_P.pak` | `BA01B0103557399E0F90F0A5B40944B682095C3738247D259ECADD901060492B` |
| `LogicMods/ZoeSupportFire.pak` | `CF3B25E354C4BA3D0A2746F752C84BA2B69F5488EFA88D523F3256A13DC4225D` |

- 최종 전체 안정성 검사: Lua 구문 94개, 독립 검사 44개, 통합 검사 1개, 실패 0.
  네이티브 lifecycle·hardening·promotion 12개 사례·glider·glider trace 검사도 통과했다.
- 네이티브 EXE 계약과 UE4SS 필수 export 13개 검사 통과. 릴리스 빌더·배포 도구의
  `MinRevision=102642` 검사와 이전 revision의 배포 전 거부 검사도 통과했다.
- 최종 ZIP은 5,604,012바이트, 파일 56개(Lua 36개)이며 CRC 오류·중복 경로가 없다.
  56개 전부 ZIP·스테이징·소스·SHA256 매니페스트·새 추출본의 해시가 일치했다.
- `Info.json`은 `Version=0.9.52`, `MinRevision=102642`, `DebugMode=false`다.
  패키지의 로그 수준은 `WARN`이며 진단·성능 프로파일링·글라이더 probe·회피 fallback은
  비활성이다. 자산 준비·회피 수류탄·미사일 4발·헬리콥터·음성 기능은 활성이다.
  진단 명령/테스트 모듈과 매핑은 패키지에 포함하지 않았다.
- 스테이징과 ZIP 새 추출본을 각각 새 Lua 프로세스에서 검사했다. 소스의 production
  모듈로 되돌아가는 검색 경로 없이 배포 모듈 35개를 모두 불러왔고, 기존 설정 검사의
  모든 assertion을 통과했다. 이 검사는 허용한 mock 지원을 사용하며 실게임 전투나
  Blueprint 직렬화 성공을 대신하지 않는다.

근거: `Build/Compatibility104/final-stability.log`,
`Build/Compatibility104/final-native-contract.log`,
`Build/Compatibility104/metadata-negative-test.log`,
`Build/Compatibility104/final-package-build.log`, 최종 릴리스 루트의
`RELEASE_VERIFICATION.json`.

## 실게임 검증 결과와 종료 복원

최종 패키지를 로컬에 배포하고 PID `19264`로 전용 월드
`조이 vs 릴린 모드 테스트`에 진입했다. 이번 실행에서는 첫 후보의 진입 중 수류탄
직렬화 충돌을 넘겨 월드와 ModActor가 로드됐다. 2026-09-07 KST 로그에서 확인한
상태는 다음과 같다.

- 20:41:24: 월드의 ZoeSupportFire ModActor 로드와 native callback 등록 완료.
- 20:41:28: `asset_warmup_complete`, `loaded_assets=55`, `helper_class_loads=1`,
  `spawn_count=1`, `synchronous_core_loads=0`.
- 20:41:37: `dodge_native_bridge_ready`, `callback=ZSF_NativeBridgeOnReady`,
  `damage_popup_hook_active=true`, `applicability_fallback_active=false`.

헬기 탑승·하차는 각각 3회다. 첫 회는 높은 유적 가장자리에서 시험자가 하차해
추락 사망했다. 정상 UI로 부활해 사망 가방의 모든 소지품을 회수했다. 이 결과를
안전한 지상 하차 성공에 포함하지 않는다. 이후 지상 하차 2회 중 1회는 실제 LMB
사격을 유지하며 F로 하차한 시험이다. 세 회 모두 프로세스 충돌이 없었고, 조이
소총과 플레이어 무기 복원이 로그에 기록됐다.

- 헬기 이동·상승·하강·방향 전환과 파트너 UI를 화면에서 확인했다.
- 기관총 첫 사격 34 dispatch, 사격 중 하차 시험 16 dispatch로 총 50회 호출했다.
  화면의 발사 효과와 `ShootBullet` 호출 기록이며 실제 명중탄 수로 해석하지 않는다.
  하차 시 `fire_loop_cancelled=true`, `release_ok=true`로 사격 루프가 해제됐다.
- 지상 하차·사격 중 하차·재소환 후 실제 조이 객체가 정상 소총을 보유하고,
  `PalAIActionOtomoStandby`, `is_shooting=false`, trigger 세 값 모두 false였다.
  회수 시 `active=false`, 동일 파티 조이 재소환 시 `active=true`도 확인했다.
- 장비 글라이더 활공을 화면에서 확인했다. 네이티브 guard 로그에는 새 주소로
  `START enabled=1`과 `BP_Glider_Good`의 `CURRENT_ALLOWED` 1회가 기록됐다.
  팰 슬롯 교환·stale 완료 역전이나 모든 글라이더 종별 비교는 이번 범위에서 수행하지 않았다.
- 최종 세션의 ZSF ERROR 0, Fatal/Unhandled/Access violation 0. 선행 PalSchema의
  두 signature 누락은 오류 3행으로 별도 집계했다.

미사일 4발과 20% 피해 무효화·구르기·수류탄의 실제 전투 발생 횟수는 이번 실행에서
계측하지 않았다. 관련 자동 검사와 새 자산 해석 검사는 통과했지만, 월드 진입과
ready 콜백 성공을 해당 전투 효과의 실게임 통과로 확대하지 않는다.

20:58:05 KST에 타이틀 복귀 후 정상 종료했고 Steam은 PID 19264와 34424 모두
exit code 0으로 기록했다. 세이브 직접 편집·삭제는 없으며 테스트 월드의 정상
자동 저장만 발생했다. 사용자 모딩킷은 닫지 않았다.

종료 후 임시 Runtime Inspector 설정을 원본으로 복원해 Lua 7개 해시를 대조했다.
시험용 `enabled.txt`를 제거하고 기존 disabled 표식을 보존했다. 매핑 덤프용
Keybinds 원본 해시도 확인했다. 설치본 두 곳은 로그 수준을 `WARN`으로 복원했고
각각 배포 스테이지 56개 파일 전부와 해시가 일치한다. 활성 PAK 2개와 PalSchema
13개도 일치한다. 이번 실행이 만든 guard 로그는 `Build/Compatibility104/`에 보관했다.
최종 설치를 대상으로 `Test-HelicopterRelease.ps1`도 PASS했다.

근거: `Build/Compatibility104/final-runtime-19264.log`,
`final-runtime-snapshots.json`, `final-runtime-independent-review.json`,
`final-glider-guard-19264.log`, `helicopter-live-fire.png`,
`helicopter-fire-dismount.png`, `glider-live.png`,
`final-installed-release-check.log`, 최종 릴리스 루트의
`FINAL_INSTALLATION_VERIFICATION.json`.

## 보존한 근거

- 원래 로그·DLL·Info·게임 활성 설정: `Build/Compatibility104/`.
- 의존성 버전·해시·공식 출처: `Build/Compatibility104/dependency-audit.json`.
- 변경 전 Lua 구문 94개, 독립 검사 44개, 통합 검사 1개: 실패 0.
  `Build/compat104-baseline-tests.log`.

기존 Workshop item `3774098973`과 `last_published_version=0.9.50`을 유지한다.
이 작업은 로컬 호환 수정·검증·배포 준비이며 Workshop 게시를 수행하지 않는다.
