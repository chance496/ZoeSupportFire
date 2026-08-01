# ZoeSupportFire 0.2.5 최신 인계 요약

최종 갱신: 2026-08-01 06:40 (Asia/Seoul)

> 이 절이 현재 기준이다. 아래의 날짜별 기록은 원인 추적용 이력이며 서로 모순되는
> 예전 설계가 포함되어 있다.

## 2026-08-01 06:40 탑승형 헬기 최종 구현

- F를 0.45초 이상 누르면 전투/기존 헬기 유무와 관계없이 시야 밖에서 탑승 헬기를 호출한다.
- 플레이어와 조이는 팰 스피어 반환광 효과 뒤 헬기로 흡수되고 렌더링되지 않는다. 탑승 중에는 외부 CameraActor가 헬기 전체를 보여준다.
- 물리 키 입력을 직접 읽어 W/S 전후, A/D 좌우, Space/Ctrl 상승·하강, Shift 1.85배 가속으로 고정했다.
- 좌클릭은 전방 기관총, 우클릭은 조준 카메라, E는 비유도 미사일 일제 사격이다. 플레이어 개인 총기는 탑승 중 막는다.
- 조이와 헬기는 실제 테스트에서 모두 레벨 20으로 동기화되었다. 첫 소환 직후 주황색 헬기 아이콘과 `헬기 탑승 요청` 이름도 표시되었다.
- 플레이어/조이의 메시와 모든 SceneComponent를 자식까지 숨기고, 조이는 탑승 중 비렌더 위치에 보관한 뒤 하차 시 플레이어 옆에 복원한다.
- 탑승 화면 아래에 남아 있던 보라색 개체는 조이 잔여 모델이 아니라 파티 1번 슬롯의 상시 동행 팰이다. 다른 파티원을 숨기지 않도록 `OtomoPal` 조작은 최종본에서 제거했다.
- Steam으로 반복 실행해 탑승, 외부 카메라, E 미사일, 레벨 동기화와 크래시 부재를 확인했다. 테스트마다 Palworld를 즉시 종료했다.
- 최종 Lua SHA-256: `6C7503D26583374DDEAC3055A59E1C68BD2674923E2BC100F1C288EEE3116BAA`
- 최종 Pak SHA-256: `274E8AE76CC706802222B7D308D418259C97E0792208F25A16BD03C38ACDEEF2`
- `Tools/Test-Release.ps1` 릴리스 감사 통과. Lua 원본·활성본·창작마당본 해시가 동일하며 Palworld/CrashReporter 프로세스는 남아 있지 않다.

## 2026-08-01 02:28 배포 후보 최종 점검

- PalSchema와 네이티브 Pak의 파트너 스킬 이름을 각각 `헬기 탑승 요청`과
  `Helicopter Boarding Request`로 통일했다. 설명도 현재의 자동 전투 지원·F 길게 누르기
  탑승·비행 및 무기 조작 방식으로 처음부터 표시된다.
- 예전 데이터에 남아 있던 28초 지속시간과 75초 재사용 대기시간을 모두 `0`으로 정리했다.
  `GrassBoss`의 이름·설명 ID도 `PARTNERSKILL_ZoeSupportFire`로 통일했다.
- 네이티브 텍스트 에셋 4개를 다시 만들고 UAssetWriter로 재검증했다. Pak은 V11, 경로
  해시 시드 `0x7BA0BED3`, 16개 항목으로 다시 묶었다.
- 원본 폴더의 중복 구형 Pak은 `DevAssets`로 옮겨 보존했고, 누락됐던 `thumbnail.png`를
  원본에 복구했다. 원본·활성본·창작마당 준비본에는 각각 Pak 하나만 남아 있다.
- 반복적인 헬기 시각 컴포넌트 전수 진단과 긴 애니메이션 주소 로그를 제거했다. 기존의
  무기 부품 캐시·틱당 조준 상태 캐시는 유지된다.
- 스팀으로 최종 Pak을 실제 로드한 뒤 월드에 들어가 조이를 처음 소환했다. 조이 레벨은
  20으로 표시됐고, 첫 소환 직후 표준 주황색 헬기 아이콘과 `헬기 탑승 요청`이 정상
  표시됐다. 로그에서 네이티브 파트너 스킬이 `active=true`, `player-trigger=true`,
  `can-exec=true`, `restricted=false`였고 PalSchema 갱신 오류는 모두 0이었다.
- 확인 직후 게임을 즉시 종료했다. Palworld와 충돌 보고 프로세스가 남지 않았으며,
  이번 실행 로그에 Lua 오류·접근 위반·직렬화 오류가 없다.
- 배포 검사기는 `Tools/Test-Release.ps1`이다. 마지막 실행은 통과했고 원본·활성본·
  창작마당 준비본 Lua SHA-256은
  `F446E33287275210155AC818A4ABF902803AF97E9876AD76437A0661331D7DE5`, Pak SHA-256은
  `BB3E33BEDB60B12F0182DC6C12CBA68C72188FAF8ADD62D6C5499A11D76526D1`이다.

## 2026-08-01 최종 실기 검증 및 최적화

- 스팀을 통해 월드에 들어가 조이 첫 소환부터 다시 확인했다. 첫 소환 직후 표준 주황색
  헬기 아이콘과 `헬기 탑승 요청`이 바로 표시됐다.
- 탑승용 헬기는 카메라 밖에서 생성되어 수평 상태로 접근했다. 로그에서 조이 레벨 20,
  헬기 레벨 20, 무기 위력 동기화를 확인했다.
- 플레이어는 원본 `AM_Player_Female_OneHandGlide_Idle`의 `GlidingSlot`을 사용하는
  한손 매달리기 자세로 들어갔다. 실제 `PalGliderComponent`는 호출하지 않는다.
- `ABP_Player`의 안전한 공개 상태인 `IsGliding`만 갱신하고, `Falling` 이동 모드로
  네이티브 `bIsInAir` 조건을 공급한다. `GeneralAnimationParameter` 구조체를 UE4SS로
  직접 읽거나 쓰는 방식은 접근 위반을 일으켜 완전히 제거했다.
- 탑승 상태에서 Space·W·Ctrl 입력 경로가 유지됐고 약 41초 동안 탑승 상태를 유지해도
  Lua 오류나 접근 위반이 없었다. 전투 대상이 없는 상태에서 E를 누르면 미사일을
  발사하지 않고 `Mounted missile needs an active combat target` 로그만 남겼다.
- 테스트 종료 시 탑승 해제 후 즉시 `Alt+F4`로 종료했고 Palworld/충돌 창이 남지 않은
  것까지 확인했다.
- 시험 전용 F10 탑승 지름길은 제거했다. 정식 입력은 네이티브 파트너 스킬 길게 누르기와
  0.65초 직접 F 길게 누르기 보조 경로뿐이다.
- 50ms 비행/사격 루프가 같은 헬기 기관총·미사일 부품을 반복 조회하지 않도록 헬기
  생명주기 캐시를 추가했고, 한 틱 안의 조준 상태도 한 번만 읽는다. 헬기 제거 시 캐시는
  모두 비운다.
- 최적화 후 정식본을 스팀으로 다시 시작해 Lua·PalSchema 로드와 모든 입력 후크 등록을
  확인했다. Lua 오류는 없었고 월드는 열지 않은 채 즉시 종료했으며 게임/충돌 창이 남지
  않았다.
- 조이의 산탄총·17발 돌격소총·저격총·수류탄·미사일 전술 AI, 자동 부활, 거점 상호작용
  보존 코드는 그대로 유지된다.
- 원본·활성본·로컬 창작마당본 Lua SHA-256은
  `F0F108FB714A1248F104952D490D1EE9115F4852D4BA8F4C7A32A356572A54DA`로 일치한다.

## 현재 금지된 불안정 접근

- `PalGliderComponent`의 `StartGliding`, `OnStartGliding`, `OnRep_IsGliding`,
  `IsGliding`, `SetGliderVisibility`를 직접 호출하지 않는다.
- 플레이어 애님 인스턴스의 `GeneralAnimationParameter` 구조체를 직접 읽거나 쓰지 않는다.
- 플레이어 메시의 `SetAnimationMode`·`PlayAnimation`을 직접 호출하지 않는다.
- 적 헬기 유도탄 `BP_HomingMissile_CombatHeli`를 사용하지 않는다. 플레이어를 찾지 않는
  `BP_RocketBullet` 계열만 쓴다.

## 2026-07-31 20:42 탑승 직후 접근 위반과 안전화

- 실기에서 `F` 길게 누르기 보조 입력, 화면 밖 헬기 호출, 접근, 탑승까지 성공했고
  조이와 헬기 레벨이 모두 15로 동기화된 것을 확인했다.
- 탑승 로그 직후 `EXCEPTION_ACCESS_VIOLATION reading address 0x7a`가 발생했다. 이번
  빌드에서 새로 추가된 `PalGliderComponent`의 `StartGliding`, `OnRep_IsGliding`,
  `IsGliding`, `SetGliderVisibility` 호출 뒤 로그가 끊겨, 해제된 네이티브 글라이더
  객체 접근을 원인으로 판단했다.
- 네이티브 글라이더 컴포넌트 접근을 전부 제거했다. 이제 글라이더 상태·물리·스태미나를
  켜지 않고 원본 `AM_Player_Female_OneHandGlide_Idle` 몽타주만 직접 재생한다.
- 몽타주가 실제 재생 중인지 `Montage_IsPlaying`으로 1초마다 확인하며, 끝난 경우에만
  다시 재생한다. 탑승 해제 때에는 저장된 몽타주만 정지한다.
- 플레이어 탑승 오프셋을 `(-40, 90, -360)`으로 바꿔 헬기에서 멀리 벌어지던 위치를
  랜딩 스키드 바로 아래쪽으로 당겼다.
- 조이의 불안정한 다연장 미사일 무기 생성은 제거되어 있으며 안전한 단발 로켓만 쓴다.
- Lua 문법 검사를 통과했고 원본·활성본·창작마당본 SHA-256은
  `EE96C3D0669B7EE48721F8699165A05718A83C1C4CCA23F100765148D00FDFBA`로 일치한다.
- 이 안전화 빌드는 다음 스팀 실행에서 탑승 자세와 장시간 안정성을 다시 확인해야 한다.

## 2026-07-31 탑승형 무장헬기 개편

- `F` 단발 키 바인딩과 28초 지속시간·75초 재사용 대기시간을 제거했다.
- 조이가 수동 소환된 상태에서 전투가 시작되면 헬기가 카메라 뒤 6,500 유닛 지점에서
  나타나 전장으로 부드럽게 진입한다.
- 교전 대상이 6초 동안 사라지면 헬기가 먼 곳으로 날아가며, 플레이어 시야 밖으로
  벗어난 뒤에만 제거된다.
- 네이티브 `/Script/Pal.PalPlayerController:OnLongPressedCoopButton`을 사용해 파트너
  스킬 버튼을 길게 눌렀을 때만 헬기가 플레이어에게 접근한다. 다시 길게 누르면 하차한다.
- 헬기가 도착하면 조이를 위로 이동시킨 뒤 숨겨 기내로 빨려 들어가는 연출을 만들고,
  플레이어는 원본 `AM_Player_Female_OneHandGlide_Idle` 몽타주로 랜딩 스키드 한쪽에
  한 손으로 매달린 자세를 취한다. 실제 글라이더 물리나 스태미나는 사용하지 않는다.
- 탑승 조작은 카메라 방향 기준 WASD 이동, `Space` 상승, `Ctrl` 하강이다.
- 조준하지 않을 때 좌클릭은 헬기 기관총으로 전달한다. 우클릭 조준 중 좌클릭은 기존
  플레이어 무기 발사를 유지한다. `E`는 안전한 비유도 헬기 미사일을 발사한다.
- 탑승 중 `SetDisableThrowPalFlag`와 `SetDisableSwitchPalFlag`를 별도 이름으로 걸어
  `E` 미사일과 기존 팰 소환/회수 입력이 동시에 실행되지 않게 한다.
- 파트너 스킬 표시명은 `헬기 탑승 요청`으로 바꿨다.
- 새 이동 루프는 50ms 간격이며 헬기 AI·물리 이동은 끈 상태로 수평 회전을 강제해
  이전의 뒤집힘·순간이동 문제를 피한다.

## 이번 실행 검증 상태

- 첫 검증 실행에서 Lua 메인 청크 지역 변수 200개 제한을 확인했고, 비행 상수를
  `FLIGHT` 묶음 하나로 합쳐 최상위 지역 선언을 191개로 줄였다.
- 두 번째 스팀 실행(20:14)에서 이름 후크, 네이티브 길게 누르기 후크, 좌클릭 분기,
  `E` 미사일 입력, 부드러운 비행 루프가 모두 정상 등록됐다.
- 월드 실기에서 화면 밖 자동 진입, 조이와 같은 레벨 15, 자동 화력, 전투 종료 후 철수와
  시야 밖 제거를 세 차례 확인했다.
- 세 번째 헬기 이동 중 UE4SS 접근 위반이 한 번 발생했다. 매 50ms 이동 호출마다 임시
  `SweepHitResult`를 만들던 `K2_SetActorLocationAndRotation`을 출력 구조체가 없는
  `K2_TeleportTo`로 교체하고, 제거 중 잠금 플래그를 추가했다.
- 모델 원본 축 보정값 `Pitch=-90`을 진입·지원·철수·탑승 이동 전체에 적용했다.
- 시작 시 Lua 오류는 없었으며, 위 크래시 수정본은 재실기 검증 대기 중이다.
- 원본·활성본·로컬 창작마당본 Lua SHA-256은
  `37D931EBE68153099048960C4CB1E635DA7796BE252D6EE9F32024D2EF83C439`로 일치한다.
- 현재 남은 검증은 월드 안에서 전투 자동 진입/철수, 한 손 위치 오프셋, 상승·하강,
  조준 중 플레이어 총기와 `E` 미사일의 실제 조작감이다.

## `None` 이름 문제와 해결

- 런타임 `DT_PalHumanParameter`의 `GrassBoss.OverridePartnerSkillNameTextID`에는 `PARTNERSKILL_ZoeSupportFire`가 정상 적용된다.
- 그럼에도 `/Script/Pal.PalUIUtility:GetPartnerSkillName`이 인간형 파트너에 대해 `None`을 반환하는 것을 실기 진단으로 확인했다.
- `IsPal` 같은 분류 데이터를 바꾸면 조이의 다른 동작을 손상할 수 있어 사용하지 않았다.
- 대신 반환 직후 `CharacterID == GrassBoss`인 경우에만 `헬기 탑승 요청`으로 바꾸는 단일 post-hook을 사용한다. 다른 인간형 및 팰 UI에는 적용되지 않는다.
- 2026-07-31 19:43 실기 로그에서 hook 등록, 조이 첫 소환, 이름 교체 실행, UI 갱신을 모두 확인했고 Lua 오류는 없었다.

## 이번 최적화

- 원인 확인용으로 추가했던 433개 인간형 데이터 행 전체 스캔과 임시 진단 로그를 제거했다.
- 원본·활성본·로컬 창작마당 사본의 Lua SHA-256은 `DA0BA564EA41574EC38D7CA804CD7FE65838F0C999DF2058A741D3FE51536CAD`로 일치한다.
- 세 위치의 Pak SHA-256은 `FA1E0AD0B1AAE697B810EB21689DF8B36D9DAEE148559DB925E1981518D5CD57`로 일치한다.

---

# 이전 인계 기록 (폐기된 설계 참고용)

최종 갱신: 2026-07-31 (Asia/Seoul)  
현재 버전: `0.2.5`

## 당시 구현 (현재 아님)

- 파티의 인간 조이(`GrassBoss`)를 플레이어가 `E`로 직접 소환한 뒤에만 전술 AI를 활성화한다.
- 게임 시작 자동 소환, 자동 재소환, 자동 부활은 사용하지 않는다.
- 조이 회수 시 전투 AI와 무장헬기를 즉시 중단한다.
- 조이는 거리별 산탄총·17발 돌격소총·저격총과 수류탄·다연장 미사일을 사용한다.
- 중립 대상은 먼저 공격하지 않고 파티가 이미 교전 중인 대상만 공유한다.
- `F` 파트너 스킬 입력으로만 무장헬기를 28초 호출하며 재사용 대기시간은 75초다.
- 헬기 화력은 조이 레벨을 사용한다.
- 헬기는 플레이어 뒤쪽에 고정된 수평 자세로 한 번만 배치되고 조이를 따라 텔레포트하지 않는다.
- 호출 직후 `CharacterMesh0`에 실제 `SK_AttackHelicopter` 골격 메시와 애니메이션을 연결한다.
- 테스트용 흰 정적 메시와 `PalBodyPartsBox`·캡슐·충돌 실린더는 렌더링과 충돌을 모두 끈다.
- 기관총과 비유도 `BP_RocketBullet`만 사용한다. 플레이어를 찾는 적 헬기 유도탄은 사용하지 않는다.

## 후킹 여부

- `main.lua`에는 `RegisterHook`가 없다.
- UI 텍스트 후킹이나 실행 중 덮어쓰기도 없다.
- `BP_NPC_GrassBoss` 팩에 네이티브 `PalPartnerSkillParameterComponent`가 포함되어 있다.
- 수동 소환 시 `component:SetName(FName("ZoeSupportFire"))`를 한 번 호출해 전용
  `DT_PartnerSkillParameter` 행을 선택한다. 이것은 UI 후킹이 아니라 네이티브 컴포넌트 초기화다.
- `F`는 `RegisterKeyBindAsync`로 등록하며, 현재 조이가 실제로 소환된 경우에만 처리한다.

## 표시 데이터

- Pak 안의 `DT_PalHumanParameter`와 `DT_PalHumanParameter_Common`에서 `GrassBoss`의
  `OverridePartnerSkillNameTextID`와 `OverridePartnerSkillDescTextID`를 모두
  `PARTNERSKILL_ZoeSupportFire`로 지정한다.
- 기본 및 한국어 `DT_SkillNameText_Common`·`DT_SkillDescText_Common`에도 같은 키가
  들어 있어 UI 후킹 없이 처음부터 이름과 설명을 해석할 수 있다.
- 게임 UI가 실제로 읽는 비공통 `DT_PalHumanParameter`까지 네이티브 Pak에서 바꿨으므로
  인간형 파트너의 기본 `PARTNERSKILL_DUMMY_None` 경로를 사용하지 않는다.
- 전용 헬기 아이콘은 `DT_partnerSkillIconDataTable`의 `Human` 행에서 Texture ID 198을 사용한다.
- Texture ID 198의 `T_icon_skill_pal_SphereSaving`을 헬기 그림으로 교체한다.
- 첫 수동 소환 시 네이티브 컴포넌트 이름을 설정한 뒤 `WBP_PartnerSkillInfo`를 짧게
  다시 갱신해 첫 소환부터 아이콘을 표시한다.

## 네이티브 팩

`ZoeSupportFire_Native_P.pak`은 현재 게임과 같은 V11 형식, 경로 해시 시드
`0x7BA0BED3`으로 묶는다. 정확히 다음 8개 자산의 `.uasset`·`.uexp`, 총 16개 파일을 포함한다.

1. `BP_NPC_GrassBoss`
2. `DT_PalHumanParameter`
3. `DT_PalHumanParameter_Common`
4. 기본 `DT_SkillNameText_Common`
5. 기본 `DT_SkillDescText_Common`
6. 한국어 `DT_SkillNameText_Common`
7. 한국어 `DT_SkillDescText_Common`
8. `T_icon_skill_pal_SphereSaving`

인간 데이터테이블 제작기:

`Tools/BuildNativeDataTables.ps1`

헬기 아이콘 제작기:

`Tools/build_helicopter_icon_texture.py`

Texture2D UEXP 구조는 125바이트 헤더, 16,384바이트 DXT5 픽셀, 24바이트 mip 후행
정보, 4바이트 UEXP 푸터다. 픽셀 교체 시 후행 24바이트를 반드시 보존한다. 이전 제작기는
이 후행 정보를 덮어써 아이콘을 처음 읽을 때 직렬화 경고와 크래시를 냈으며, 현재 수정됐다.

## 핵심 위치

- 원본:
  `E:\SteamLibrary\steamapps\common\Palworld\Mods\ModSources\ZoeSupportFire`
- 활성 Lua:
  `E:\SteamLibrary\steamapps\common\Palworld\Mods\NativeMods\UE4SS\Mods\ZoeSupportFire`
- 활성 PalSchema:
  `E:\SteamLibrary\steamapps\common\Palworld\Mods\NativeMods\UE4SS\Mods\PalSchema\mods\ZoeSupportFire`
- 활성 Pak:
  `E:\SteamLibrary\steamapps\common\Palworld\Pal\Content\Paks\ZoeSupportFire_Native_P.pak`
- 관리본:
  `E:\SteamLibrary\steamapps\common\Palworld\Mods\ManagedMods\ZoeSupportFire`
- 로컬 창작마당본:
  `E:\SteamLibrary\steamapps\workshop\content\1623730\3774098973`
- 로그:
  `E:\SteamLibrary\steamapps\common\Palworld\Mods\NativeMods\UE4SS\UE4SS.log`

## 2026-07-31 직접 검증

- 수동 `E` 소환 전에는 헬기가 나오지 않았다.
- 수동 소환 후 네이티브 컴포넌트가
  `active=true`, `player-trigger=true`, `can-exec=true`, `restricted=false`였다.
- 최종 레벨 동기화 로그에서 조이 레벨 36, 헬기 레벨 36을 확인했다.
- 헬기는 28초 뒤 자동 철수했고 75초 쿨다운이 적용됐다.
- 최종 호출 로그에서 `CharacterMesh0(visible=true,mesh=true)`를 확인했다.
- 첫 소환 직후 표준 주황색 헬기 아이콘이 즉시 나타나는 것을 확인했다.
- 비공통 인간 데이터와 사각 충돌 박스 숨김을 추가한 최종본의 화면 검증은 사용자가
  물리 `Esc`로 컴퓨터 조작을 중단해 사용자 테스트로 넘겼다.
- 최종 호출부터 철수까지 Lua 오류가 발생하지 않았다.
- 수정된 아이콘을 여러 초 표시해도 직렬화 경고와 크래시가 발생하지 않았다.
- 원본·활성본·로컬 창작마당본 Lua SHA-256은
  `B94F5F8074CD13205A2159F16086E2C77B569561066ADFC484EDEDD127D3F581`로 일치한다.
- 원본·활성본·로컬 창작마당본 Pak SHA-256은
  `FA1E0AD0B1AAE697B810EB21689DF8B36D9DAEE148559DB925E1981518D5CD57`로 일치한다.
- 원격 Steam 창작마당에는 게시하지 않았다.

## 2026-07-31 최적화

- 헬기 메시·애니메이션·물리·충돌 고정을 28초 동안 매초 반복하지 않는다.
- 호출 직후에는 이동과 AI를 정지하고, 1.5초 뒤 한 번만 최종 고정한 뒤 상태 플래그로
  이후의 무거운 안정화 호출을 건너뛴다.
- 헬기 무기·숨김 부품·물리 부품 이름 목록을 파일 상수로 재사용한다.
- 파티 슬롯 스캔에서 `GrassBoss`의 `FName`을 한 번만 만들어 재사용한다.

## 금지·주의

- 적 헬기 유도탄 `BP_HomingMissile_CombatHeli`를 다시 사용하지 않는다.
- 헬기를 매 프레임 조이 위치로 옮기거나 회전시키지 않는다.
- 인간 조이의 액티브 스킬 슬롯을 임시로 바꾸지 않는다.
- `GrassBoss` 파트너 스킬 행으로 네이티브 컴포넌트 이름을 바꾸지 않는다.
  해당 방식은 로딩/직렬화 오류를 냈다.
- 원격 창작마당 게시 전에는 사용자 승인을 받는다.

## 2026-07-31 20:25 크래시 및 F 길게 누르기 보강

- 네이티브 `OnLongPressedCoopButton`이 호출되지 않는 경우를 대비해 `F` 키 입력 뒤
  0.65초 후 `GetInputKeyTimeDown({KeyName=FName("F")})`을 확인하는 보조 경로를 추가했다.
- 헬기가 없는 상태에서 확인된 길게 누르기는 카메라 뒤 6,500 유닛 지점에 탑승용
  헬기를 생성하고 곧바로 `boarding_approach`로 접근시킨다.
- 네이티브 이벤트와 보조 입력이 동시에 들어와 즉시 탑승/하차가 뒤집히지 않도록
  0.8초 중복 입력 차단을 추가했다.
- 20:25 접근 위반은 헬기 이동이나 철수 직후가 아니라 조이의 17발 연사 직후 발생했다.
  기존 구현은 50ms마다 임시 생성 무기와 탄수를 다시 조회해 연사 한 번당 약 38개의
  예약 콜백을 만들었다.
- 탄수 감시 루프와 임시 무기의 `ReloadBullets` 직접 호출을 제거했다. 현재는 1.9초 뒤
  안정적인 사수 컴포넌트에서 연사를 끝내고 네이티브 재장전을 한 번 요청한다.
- Lua 문법 검사를 통과했으며 원본·활성본·로컬 창작마당본을 동일하게 동기화했다.

## 2026-08-01 07:11 부드러운 비행 및 자세 고정

- 탑승 조작을 50ms 고정 변위 방식에서 속도 기반 가감속 방식으로 변경했다.
  입력 시작은 부드럽게 가속하고 입력 해제 시 빠르게 감속하며, 목표 지점 근처에서는
  자동으로 속도를 낮춘다.
- 카메라 방향을 향하는 회전에 최단 각도 보간을 적용해 일반 탑승 팰처럼 급격한
  방향 전환과 순간적인 꺾임을 줄였다.
- 지원 도착, 전투 지원, 탑승 접근·호버, 철수에도 같은 이동 보간을 적용했다.
- 헬기 생성 직후 `CharacterMesh0.RelativeRotation`을 기준 자세로 저장하고 이동 틱마다
  다시 적용한다. 액터 Pitch/Roll도 계속 0으로 고정해 수직으로 서거나 뒤집히는 현상을
  방지한다.
- Steam 실행에서 모드 로드, 조이 감지, 파트너 스킬 표시와 헬기 호출 상태까지 확인했다.
  탑승 전환 직전 물리 `Esc`로 컴퓨터 조작이 중단되어 추가 화면 조작은 수행하지 않았다.
- 테스트 종료 즉시 Palworld와 CrashReport 프로세스를 종료했다.
- 자동 테스트용 `F_HOLD_MIN_SECONDS = 0.0`은 정식 값 `0.45`로 복구했다.
- 릴리스 감사를 통과했으며 원본·활성본·로컬 창작마당본 Lua SHA-256은
  `B66AB7ABFCCE36C14D5BF1E2D0EB76ACF38D0A135B27ACF749788842B7CC9F7B`로 일치한다.
- Pak SHA-256은
  `274E8AE76CC706802222B7D308D418259C97E0792208F25A16BD03C38ACDEEF2`이며 변경하지 않았다.
- 첫 런타임에서 지수 보간식이 UE4SS Lua 환경에서 함수 값 산술 오류를 낸 것을 로그로
  확인했다. 네 곳의 지수 보간을 동일한 응답률의 제한 선형 보간으로 교체해 오류 원인을
  제거했고 릴리스 감사를 다시 통과했다. 조작 중단 지침에 따라 이 수정 뒤 재실행은 하지 않았다.

## 2026-08-01 07:46 자유 시점 및 비행 기울기

- 외부 탑승 카메라가 헬기 기수 방향만 바라보던 고정을 제거했다. 플레이어의 컨트롤
  회전을 매 이동 틱 카메라에 적용해 좌우 자유 시점과 아래쪽 `-28`도, 위쪽 `18`도
  범위의 세로 시야를 지원한다.
- 이동 방향은 계속 카메라 기준이며 헬기 기수는 기존 회전 보간으로 카메라 방향을
  부드럽게 따라온다.
- 기체 Pitch/Roll을 실제 수평 이동 속도로 계산한다. 전진·후진은 최대 `10`도,
  좌우 이동은 최대 `12`도까지 기울고 `TILT_RESPONSE = 3.5` 보간으로 수평 복귀한다.
- 카메라에는 기체 Roll을 적용하지 않아 멀미를 유발하는 화면 흔들림은 피했다.
- 기존 메시 상대 회전 고정은 유지하므로 제한된 기체 기울기와 수직 자세 버그 방지가
  서로 충돌하지 않는다.
- 원본·활성본·로컬 창작마당본 Lua SHA-256은
  `724926EDBDFF62B8B398447C7FBBFEF8CF34CFDC7101C14729D4682CA0579279`로 일치한다.
- 릴리스 감사 통과. Pak은 변경하지 않았다.

## 2026-08-01 업로드 전 안정성·AI 보강

- 최근 로그의 대부분을 차지한 `push_weakobjectproperty` 경고는 20Hz로 호출하던
  `K2_SetRelativeRotation`의 출력 `FHitResult` 직렬화가 원인이었다. 이 호출을 제거하고
  반사된 `RelativeRotation` 구조체를 직접 갱신한 뒤 `OnRep_Transform`을 호출한다.
- 지연 실행과 훅에 런타임 세대 번호, 취소 핸들, 종료 정리를 추가했다. 모드 재로딩이나
  액터 교체 뒤 이전 콜백이 폐기된 UObject에 접근하지 않는다.
- 조이 액터 교체와 잘못된 상태 핸들을 발견하면 헬기·사수·무기·AI·카메라 상태를 먼저
  완전히 정리한다. 네이티브 접근 위반은 Lua `pcall`로 막을 수 없으므로 호출 전에 주소와
  생존 상태를 검증한다.
- 적 선택에서 플레이어, 조이 전 인스턴스, 현재 지원 헬기를 제외하고 우호·적대 판정과
  생존 여부를 검증한다. 위험했던 `GetHateSystem` 우회 경로는 제거했다.
- 헬기 표적은 2초 동안 검증된 액터만 기억한다. 표적을 잃으면 기관총과 미사일을 즉시
  해제하고, 미사일은 플레이어·조이·헬기와의 안전거리 및 시야선 조건을 모두 통과할 때만
  발사한다.
- `GunAim`의 첫 인자를 잘못된 상수 `10`에서 실제 이동 틱 간격으로 수정했다. 자동 기관총은
  네이티브 `ReceiveTick` 조준을 사용하고, 무기 전환에는 최소 3초 유지 시간을 적용했다.
- 탑승 조준은 조준선에 가장 가까운 유효 적을 10Hz로 갱신한다. 표적이 없으면 기관총과
  미사일 입력이 발사되지 않는다.
- 통합 스캐너는 헬기가 있을 때만 50ms, 조이가 활성일 때 250ms, 비활성일 때 500ms로
  동작하며 취소 가능한 지연 실행을 사용한다. 탑승 중 조이 주차와 이동 모드 감시는 0.5초로
  낮췄다.
- 헬기 생성 후 최종 메시가 확정된 다음 기준 자세를 저장하고, 표시 처리 뒤 한 번만 물리와
  자세를 고정한다. 액터 틱을 다시 켜지 않아 수직으로 서거나 뒤집히는 재발 경로를 줄였다.
- 원본·활성본·로컬 창작마당본 Lua SHA-256은
  `384008D513951F192B5EDD671C2950B911986992B806FDC751FE5A3C90AA6715`로 일치한다.
- 세 Lua 사본 모두 문법 검사를 통과했고 `Test-Release.ps1` 감사도 통과했다. Pak SHA-256은
  `274E8AE76CC706802222B7D308D418259C97E0792208F25A16BD03C38ACDEEF2`로 변경하지 않았다.
