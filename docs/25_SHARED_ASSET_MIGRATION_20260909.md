# 공유 자산 덮어쓰기 제거 — 2026-09-09

이 문서는 9월 9일 후보의 자산·데이터 이전, 정적 검증과 아래 범위의 실게임
관찰을 기록한다. 탑승 끊김 개선 수치나 전체 전투 검증 완료를 뜻하지 않는다.
최종 배포 기준선은 `docs/01_HELICOPTER_REGRESSION_LEDGER.md`에 별도로 기록한다.

## 변경 범위

직전 Logic PAK는 198파일 중 스톡 자산 3개의 uasset/uexp 6파일을 포함했고,
Native PAK는 스톡 자산 8개의 16파일이었다. 후보는 Logic 192파일과 Native
2파일이며 모든 경로가 `Mods/ZoeSupportFire/` 아래에 있다. 공용 자산 예외는
`Tools/pak-compatibility-exceptions.json`에서 11개 모두 제거했다.

| 이전 PAK | 제거한 자산 경로 — Content 기준, uasset/uexp 모두 제거 | 대체 경로 |
| --- | --- | --- |
| Logic | `Pal/DataTable/Item/DT_ItemDataTable` | PalSchema items의 조이 전용 런처·소총 |
| Logic | `Pal/DataTable/Item/DT_ItemDataTable_Common` | 동일 |
| Logic | `PalEditor/DataTable/DT_ItemActorClassDataTable` | 각 아이템의 `actorClass` |
| Native | `Pal/DataTable/Character/DT_PalHumanParameter` | raw/human_parameter.json의 GrassBoss 텍스트 ID 두 필드 |
| Native | `Pal/DataTable/Character/DT_PalHumanParameter_Common` | 동일 |
| Native | `Pal/DataTable/Text/DT_SkillNameText_Common` | 기존 PalSchema raw 및 translations의 조이 행 |
| Native | `Pal/DataTable/Text/DT_PalFirstActivatedInfoText` | 동일 |
| Native | `L10N/ko/Pal/DataTable/Text/DT_SkillNameText_Common` | 기존 translations/ko |
| Native | `L10N/ko/Pal/DataTable/Text/DT_PalFirstActivatedInfoText` | 동일 |
| Native | `Pal/Texture/UI/InGame/SkillIcon/T_icon_skill_pal_SphereSaving` | `Mods/ZoeSupportFire/UI/T_ZSFPartnerIcon` |
| Native | `Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None` | 해당 보험 패치 제거, 현행 살보 무기 타입 제어 보존 |

Logic 후보의 기존 모드 전용 192파일은 직전 소스 PAK와 SHA256이 전부 같다.
추가·수정한 Logic 파일은 없으며 제거한 6파일도 위 3개 테이블과 정확히 일치한다.
헬기·미사일·수류탄·음성·미리 로딩 Blueprint를 새 버전으로 덮는 작업은 아니다.
원본 작업 폴더나 릴리스를 전체 롤백하지 않았다.

## 무기 등록과 수치

현재 살보는 `EQUIPPED_SALVO_WINDOW` 경로로 런처를 실제 장착하고, Lua가 발사
확인 후 다음 펄스를 보내 4발 완료를 판정한다. 과거 비장착 E1 설명을 현행
동작으로 적용하지 않는다.

| 조이 아이템 | PalSchema 탄창 | AttackValue | actorClass |
| --- | --- | --- | --- |
| ZoeMultiGuidedMissileLauncher_NPC | 8 유지 | 1600 유지 | 모드의 BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC |
| ZoeAssaultRifle_NPC | 15 유지 | 280 유지 | 게임의 BP_AssaultRifle_NPC_GrassBoss |

제거한 런처 DT 행은 탄창 4, PhysicalAttackValue 1600이었다. PalSchema는
`PalStaticWeaponItemData` 객체의 실제 프로퍼티 `AttackValue`에 값을 쓰므로
두 공격력 필드명의 차이를 오류로 보고 JSON 이름을 바꾸지 않았다. PalSchema의
soft-class 변환은 필요한 `_C`를 덧붙이므로 기존 actorClass 문자열도 유지했다.
탄창 8은 일제사격 발수와 별개이며 이 이전에서 임의로 4로 줄이지 않았다.

런처 JSON에만 `bLegalInGame=false`를 명시했다. 기존 스톡 NPC 행은 false이며,
PalSchema AddItemData는 이 키가 없을 때 신규 DT 보조 행을 true로 만든다.
PAK 제거로 기존 행 Edit에서 신규 Add로 바뀌는 상황의 값 변화를 막는다.
기존부터 PalSchema 신규 아이템인 소총의 정의는 변경하지 않았다.

정적 근거는 설치된 PalSchema 소스의 `PalItemModLoader::Add/Edit/AddItemData`,
`PropertyHelper::SetSoftClassPropertyValueFromJsonValue`, 실제 직렬화된 기존
아이템 테이블이다. 신규 등록 시점·실제 장착·발사 완료는 실게임 검증 대상이다.

## 아이콘 범위와 cook

`DT_partnerSkillIconDataTable`은 정수 TextureID와 IsSquare만 받으며 텍스처
경로 필드가 없다. 공용 Human 행을 이름만 바꾸고 그림을 옮기는 방식은 사용하지
않았다. `PalSchema/raw/partner_skill_icon.json`은 빈 객체 `{}`로 남겨 기존 파일
설치 경로를 유지하되 공용 행을 변경하지 않는다.

`Scripts/zsf/partner_icon.lua`는
`BP_PalUIFunctionLibrary:GetPartnerSkillIcon`의 호출 결과를 정확한
`PalName=GrassBoss`일 때만 전용 soft texture 경로로 바꾼다. 다른 인간·다른 팰의
결과는 보존한다. soft reference 준비는 유한한 한 번의 작업이며 반복 파티
검색이나 텍스처 동기 로딩을 추가하지 않는다. 맵 전환·종료 때 훅과 참조를
정리하며, 일부 출력 쓰기가 실패하면 기존 출력 복원을 시도하고 해당 인계를 중단한다.

전용 텍스처는 Unreal MCP를 통해 기존
`Assets/T_ZoeSupportFire_HelicopterIcon_v2.png`에서 import했다. UI 그룹,
TC_EDITOR_ICON, 최대 256, mipmap 없음 설정이며 cooked 파일은
`NativeAssets/ZoeScopedPartnerIcon/Pal/Content/Mods/ZoeSupportFire/UI/`에 있다.
파일 두 개 이외의 추가 패키지·mount 보조 파일은 필요하지 않다. cooked 메타데이터의
외부 import는 `/Script/Engine`의 Texture2D 및 Default__Texture2D뿐이고, 모드/게임의
다른 콘텐츠 패키지를 참조하지 않는다.

9월 9일 07:12 cook 로그 `Pal_2.log`는 commandlet result 0으로 끝났다. 로그의
Error 두 종류는 모딩킷에 있던 스톡 `SK_AttackHelicopter` 및 `AS_AttackHelicopter`의
unversioned package 판독 오류다. 아이콘 의존 자산이 아니며 이 두 스톡 파일은 후보
Native PAK에 포함하지 않았다. 따라서 cook 전체를 무오류로 표현하지 않는다.

## 패키징과 정적 검사

스톡 경로 제거 후 UnrealPak 기본 생성은 공통 mount를 `Mods/ZoeSupportFire/`
또는 `UI/`까지 깊게 선택한다. 기존의 `../../../Pal/Content/` mount를 유지하려고
기존 설치된 repak으로 mount를 명시한다. 번들 repak의 Zlib 압축 결과는 목록·해시
조회가 되면서 UnrealPak 추출에서 `PakEntry mismatch`가 났으므로 최종 후보는
비압축 V11이다. 중간 압축 후보를 최종 후보로 사용하지 않는다.

두 빌더는 PAK 생성 뒤 UnrealPak으로 전부 추출하고 파일 수와 SHA256을 원본과
비교한다. UnrealPak이 오류를 출력하고도 exit 0을 반환하는 경우를 위해
`LogPakFile: Error:`도 실패 처리한다. Logic 빌더는 오래된 base PAK의 세 테이블을
임시 stage에서 제거하고 모든 최종 경로를 모드 전용 prefix로 제한한다. Native
빌더는 전용 아이콘 2파일만 명시적으로 받는다.

- PowerShell 변경 스크립트 구문 검사 통과.
- 호환성 gate: Logic 192·Native 2, stock 파일 각각 0.
- 합성 gate: 허용 후보 2개 및 금지 경로 25개 거부 통과.
- 엔진 추출과 원본 해시 대조: Logic 192파일, Native 2파일 모두 통과.
- 기존 Logic payload 비교: 192파일 동일, 지정된 6개 스톡 테이블 파일만 제거.
- 현행 릴리스 검사에 빈 icon raw JSON, 런처/소총 데이터 값·actorClass 및
  `p2_partner_icon_test.lua`를 연결했다. 이 추가 검사까지 포함한 후보 대상
  `Test-HelicopterRelease.ps1 -SourceOnly` 전체 통과. 실게임·설치 검사를 대신하지 않는다.

`Tools/Test-Release.ps1`은 `Archive/0.2.6-prototype`을 비교하는 과거 P0/P1 검사다.
그 파일의 오래된 스톡 allowlist는 역사 비교 기준으로 남긴다. 현재 배포 빌더가
호출하는 검사는 `Test-HelicopterRelease.ps1`과 `Test-PakCompatibility.ps1`이다.

## 후보와 근거 파일

후보 폴더: `Build/MountedCompatibility-20260909/CandidateAssets/`

| PAK | 크기 | SHA256 |
| --- | ---: | --- |
| ZoeSupportFire.pak | 8,670,688 | CF3061662BC9E79F3ACD8268390ECB7CD474B4C666CFAEFDF33AD84A83331D17 |
| ZoeSupportFire_Native_P.pak | 99,378 | 1EF9AC1853E301E630C98F4B0805BD4FDF8464046AD87C222148183729473016 |

같은 조사 폴더의 `candidate-payload-parity.json`, `candidate-source-release-after-audit.log`, `logic-candidate-build.log`,
`native-candidate-build.log`, `scoped-icon-metadata.json`, `import-icon-result.json`에
정적 근거를 보관한다. source README와 Workshop README의 공유 자산 설명은 새
계약에 맞췄지만 실행 중 배포 패키지 파일을 직접 수정하지 않았다.

## 후보 실게임 관찰 — PID 29832

전용 월드 `조이 vs 릴린 모드 테스트`에서 다음 결과를 확인했다. 아래 기록은
실제 수행한 범위이며 전투 전체나 모든 모드 조합의 성공 판정으로 확대하지 않는다.

- warmup 55개 완료, PalSchema의 조이 런처 신규 등록 성공을 확인했다.
  네이티브 연결 준비 완료와 popup 활성 상태도 true였다.
- 조이에게 주황색 헬기 아이콘, `헬기 탑승 Lv.2`, 한국어 설명이 표시됐다.
  릴리는 기존 회색 Human 아이콘과 `인간은 팰이 아니므로...` 설명을 유지했다.
  공용 Human 행을 변경하지 않고 조이 UI만 분리한 실제 비교다.
- 헬기를 두 차례 탑승·하차했다. 두 번째에는 실제 LMB를 1초 유지했으며
  1.009초 동안 사격 dispatch 19회를 확인했다.
- 조준 속도 0.2→탑승 중 1.0→하차 후 0.2 복원을 확인했다. 하차 뒤 AI·소총이
  복구되고 trigger=false 및 grounded 상태로 돌아왔다.
- 07:45:39 `load_map_pre` 뒤 07:45:40 타이틀 맵 진입에서 아이콘 훅의 해제·재등록과
  `partner_icon_ready`를 확인했다. 타이틀로 돌아간 뒤 게임 월드에 다시 들어가는
  시험까지 완료한 것은 아니다.

실제 미사일 4발 완료와 피격 회피·수류탄 전투는 이 실행에서 검증하지 않았다.
준비 완료·아이템 등록 성공을 해당 전투 기능 성공으로 계산하지 않는다.
탑승 중 끊김의 정량 개선이나 새 월드 재입장도 이 기록의 확인 범위 밖이다.

공유 PAK 덮어쓰기 제거는 다른 모드가 같은 GrassBoss 행·UI 호출 결과·객체 상태를
동시에 변경하는 충돌 가능성까지 제거하지 않는다.

## 최종 로컬 적용

07:48에 같은 PAK·Lua·Schema를 최종 패키지에서 로컬 두 설치 위치와 활성
PAK·PalSchema 경로에 적용했다. 패키지58파일, 실제 payload 각57파일이며
main의 profiler ON 한 플래그 외에는 해시/내용이 일치한다. WARN 로그,
Inspector OFF, 게임 프로세스 OFF와 설치 회귀 검사를 확인했다.
최종 패키지와 근거는 `Build/MountedCompatibility-20260909/FinalPackage/`,
`final-install-receipt.json`, `final-installed-check.log`에 보관한다.
원격 Workshop 게시나 재구독은 수행하지 않았다.
