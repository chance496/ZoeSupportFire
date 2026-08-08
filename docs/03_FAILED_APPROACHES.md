# 미사일 구현 실패 경로 기록

이 문서는 같은 실패 경로를 다시 구현하지 않기 위한 기록이다. 마일스톤 판정이나 자동 검증 보고서가 아니다.

## 생성 클래스 연결을 서로 다르게 바꾼 회귀

- 실패 변경: Lua의 로드·검증 대상은 `BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC`로 둔 채, PAK에서 해당 자산을 제외하고 PalSchema `actorClass`만 `BP_ZoeMultiGuidedMissileLauncher_NPC`로 변경했다.
- 실제 결과: `custom_missile_blueprint_probe`가 `class_found=false`, `asset_load_failed`로 끝나 `GenerateWeapn` 호출 전에 중단됐다. 조이는 커스텀 발사기를 꺼내지 못하고 기존 돌격소총을 유지했다.
- 다시 사용하지 않는 조건: 활성 생성 클래스를 바꿀 때 Lua 로드 경로, PalSchema `actorClass`, PAK 포함 자산을 서로 다른 클래스로 두지 않는다. 현재 세 경로는 모두 `BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC`로 유지한다.

## 1. 기본 NPC 미사일 매핑

### 사용했던 경로

- 조이의 `BP_NPCWeaponGenerator_GrassBoss`에서 `GenerateWeapn(14, true)` 호출
- `EPalWeaponType::MissileLauncher`를 기본 `MissileLauncher_NPC`로 생성

### 실제 결과

- 일반 NPC용 다연장 미사일 발사기가 장착됐다.
- 분홍색 조이 전용 외형이 아니었다.
- 장탄이 1발이어서 한 발 발사 후 재장전했다.
- 커스텀 Blueprint 클래스 로드가 성공한 실행에서도 생성 직전 실제 조이 생성기 맵이 기본 ID를 유지해 `BP_MultiGuidedMissileLauncher_NPC_C`가 생성됐다.

### 다시 사용하지 않는 조건

`MissileLauncher_NPC` 기본 행 또는 기본 NPC 미사일 Blueprint를 조이의 최종 무기로 사용하지 않는다. `GenerateWeapn(14)` 자체는 현재도 기존 호출 경로로 사용할 수 있지만, 생성기 매핑이 반드시 `ZoeMultiGuidedMissileLauncher_NPC`여야 한다.

## 2. Lua에서 ModActor를 직접 조작하는 생성 브리지

### 사용했던 경로

- `/Game/Mods/ZoeSupportFire_P/ModActor`에 `RequestedOwner`, `bSpawnRequested`, `SpawnedWeapon` 추가
- Lua의 `FindFirstOf("ModActor_C")`로 ModActor를 찾음
- Lua에서 Blueprint bool과 UObject 멤버를 직접 설정
- ModActor Tick 또는 커스텀 이벤트에서 커스텀 무기 생성

### 실제 결과

- 커스텀 이벤트 직접 호출은 정상적인 Blueprint-Lua 초기화 연결 없이 안정적으로 전달되지 않았다.
- `bSpawnRequested` 읽기 결과가 Lua bool이 아니라 `TrivialObject`로 관찰됐다.
- 요청 로그는 남았지만 여러 실행에서 `WEAPON_ACTOR_NOT_OBSERVED`로 종료됐다.

### 다시 사용하지 않는 이유

팔월드 문서가 안내하는 `Lua_ModInitialized`/`RegisterCustomEvent` 인스턴스 전달 절차를 따르지 않은 임의 브리지였다. 미사일 무기 생성에는 이 브리지가 필요하지 않으므로 올바른 형태로 다시 만드는 것도 현재 범위에 포함하지 않는다.

참고:

- https://pwmodding.wiki/docs/developers/ue4ss-modding/lua-mods/blueprints-with-lua
- https://docs.ue4ss.com/dev/lua-api/global-functions/findfirstof.html
- https://docs.ue4ss.com/lua-api/classes/uobject.html

## 3. 기존 생성기와 ModActor 채택을 동시에 사용한 경로

### 사용했던 경로

- 기존 생성기에서 `GenerateWeapn(14, true)` 호출
- 동시에 Lua가 ModActor의 `SpawnedWeapon`을 생성기 `WeaponActorBP`에 대입
- 매 관찰 샘플마다 `OnSpawnEvent` 재호출

### 실제 결과

- `/Game/Mods/ZoeSupportFire/.../BP_ZoeMultiGuidedMissileLauncher_NPC_C` 액터 자체는 월드에 생성됐다.
- 같은 무기 주소에 대한 `custom_weapon_blueprint_spawned`가 반복 기록됐다.
- 생성기 할당과 장착 요청은 호출됐지만 조이 Shooter의 장착 참조가 바뀌지 않았다.
- 최종 종료 원인은 `EQUIPPED_REFERENCE_NOT_OBSERVED`였다.

### 다시 사용하지 않는 이유

서로 다른 두 생성·소유권 경로가 같은 무기 참조를 반복 초기화했다. 생성기 호출과 ModActor 채택을 혼용하지 않는다.

## 제거한 실패 경로 구성요소

- Blueprint 자산 `/Game/Mods/ZoeSupportFire_P/ModActor`
- Lua 함수 `spawn_custom_missile_blueprint`
- Lua 함수 `adopt_bridge_spawned_weapon`
- Lua의 ModActor 전용 상수와 Tick/bool/멤버 할당 코드
- ModActor 전용으로 추가했던 `UE:set_member`
- PAK의 `Mods/ZoeSupportFire_P/ModActor.uasset` 및 `.uexp`
- 게임 `LogicMods` 위치에 설치했던 과거 전투 브리지용 ModActor 포함 PAK
- 저장소의 ModActor 전용 `Paks/ZoeSupportFire.pak`, 중간 `ZoeSupportFire_EditorBP_P.pak`, 구형 19파일 런처 `ZoeMultiGuidedMissileLauncher_P.pak`

## 4. 패치 PAK을 `~mods`에 수동 설치한 경로

### 사용했던 경로

- ModActor를 제거한 `ZoeSupportFire_P.pak`을 `Pal/Content/Paks/~mods`에 수동 복사
- 기존 생성기에서 `GenerateWeapn(14, true)` 호출

### 실제 결과

- Lua와 생성 요청 자체는 정상 로드·호출됐다.
- 기존 돌격소총은 관찰됐지만 커스텀 미사일 무기 액터는 한 번도 관찰되지 않았다.
- `generation_requests=1`, `change_requests=0`, `equip_requests=0` 상태에서 `WEAPON_ACTOR_NOT_OBSERVED`로 종료됐다.

### 다시 사용하지 않는 이유

`~mods`는 이번 로컬 개발 설치에서 패치 PAK을 마운트하지 않았다. ModActor가 없는 `_P` 패키지는 LogicMod로 바꾸지 않고 `Pal/Content/Paks` 루트에 설치한다. `LogicMods`와 ModActor 우회로는 복구하지 않는다.

이 설치 형태는 더 이상 활성 경로가 아니다. 게임 루트의 `Pal/Content/Paks/ZoeSupportFire_P.pak`은 제거하고, 아래의 최소 마운트용 LogicMod만 사용한다.

## 현재 허용된 미사일 연결 경로

1. 전투 로직이 전혀 없는 `/Game/Mods/ZoeSupportFire/ModActor`를 포함한 `ZoeSupportFire.pak`을 `Pal/Content/Paks/LogicMods`에 설치한다. 이 ModActor는 패키지 마운트만 위한 것이며 무기 생성, Tick, Lua 멤버 조작을 하지 않는다.
2. BPModLoader와 같은 `AssetRegistryHelpers.GetAsset` 경로 후 `StaticFindObject`로 커스텀 NPC Blueprint 클래스가 실제 로드됐는지 한 번 확인한다.
3. PalSchema `items`에서 `ZoeMultiGuidedMissileLauncher_NPC`를 `Weapon`/`WeaponRocketLauncher`, `MagazineSize=4`, 커스텀 `actorClass`로 등록한다. Recipe는 추가하지 않는다.
4. 실제 현재 조이의 `WeaponGenerator`에서 `WeaponIDMap`과 `WeaponIDMap_Otomo` 두 맵의 `MissileLauncher(14)`를 모두 `ZoeMultiGuidedMissileLauncher_NPC`로 매핑하고 다시 읽어 확인한다.
5. 클래스, Static Item, 두 맵이 모두 확인된 경우에만 조이의 기존 생성기에서 `GenerateWeapn(14, true)`를 한 번 호출한다.
6. 생성기의 `WeaponActorBP`가 조이 전용 커스텀 Blueprint인지 확인한다.
7. 조이 Shooter의 현재 무기 참조가 같은 액터로 바뀌는지 별도로 확인한다.
8. 실패 시 생성 결과와 장착 결과만 분리해서 수정하며 ModActor 우회로를 복구하지 않는다.

## 6. 자산 전용 `_P` PAK에서 커스텀 Blueprint를 미리 로드한 경로

### 사용했던 경로

- ModActor가 없는 `ZoeSupportFire_P.pak`을 `Pal/Content/Paks` 루트에 설치
- 생성 요청 전에 게임 스레드에서 `LoadAsset`과 `StaticFindObject`로 `BP_ZoeMultiGuidedMissileLauncher_NPC_C` 확인

### 실제 결과

- 로드 호출은 전달됐지만 클래스 오브젝트가 유효하지 않았다.
- 이 실행에서는 `GenerateWeapn` 이전에 중단됐으므로 생성기 매핑이나 조이 장착 실패가 아니라 커스텀 Blueprint 패키지가 로더에 등록되지 않은 것이 최초 원인이었다.

### 다시 사용하지 않는 이유

새 패키지를 단순 `_P` 패치 PAK으로만 두는 방식은 이 게임 빌드에서 커스텀 Blueprint 클래스 발견을 보장하지 못했다. 같은 위치 변경이나 `LoadAsset` 호출만 반복하지 않는다.

현재 수정은 과거의 전투용 ModActor 브리지를 복구한 것이 아니다. 공식 LogicMod 로더가 패키지를 등록하도록 이름이 정확한 빈 `ModActor`만 포함하며, salvo와 투사체 생성은 기존 조이 전용 무기 Blueprint가 계속 소유한다.

## 7. 직접 FName 생성으로 AssetRegistryHelpers를 호출한 경로

- 실제 결과: `blueprint_asset_name_invalid`에서 중단되어 `GetAsset`과 `GenerateWeapn`은 호출되지 않았다.
- 원인: 독립 래퍼가 UE4SS 런타임의 FName 전역값 형태를 잘못 가정했다.
- 재시도 금지: `FName`과 `EFindName`을 자체 캡처해 조합하지 않는다. 현재 BPModLoader가 사용하는 `UEHelpers.FindOrAddFName`만 재사용한다.

## 8. 코어 데이터 테이블 `_P` 패치로 커스텀 Static Item을 등록한 경로

### 사용했던 경로

- `DT_ItemDataTable`, `DT_ItemDataTable_Common`, `DT_ItemActorClassDataTable`에 `ZoeMultiGuidedMissileLauncher_NPC` 행을 추가한 `ZoeSupportFire_Data_P.pak`을 게임 `Pal/Content/Paks` 루트에 설치
- 생성 전 `PalItemIDManager.GetStaticItemData` 결과를 확인

### 실제 결과

- LogicMod에 있는 커스텀 Blueprint 클래스는 `AssetRegistryHelpers.GetAsset` 경로로 정상 로드됐다.
- 그러나 현재 게임의 `PalItemIDManager`에서 `ZoeMultiGuidedMissileLauncher_NPC`는 없었고 `static_item_ok=false`, `has_actor_class=false`, `magazine_size=unavailable`로 중단됐다.
- 생성 요청은 호출하지 않아 이 실패는 무기 BP 생성·장착 실패와 분리된다.

### 다시 사용하지 않는 이유

현재 빌드에서 해당 패치 PAK은 Static Item 런타임 등록을 완성하지 못했다. 이 파일을 다시 활성화하거나 같은 세 테이블을 재패키징하지 않는다. Static Item은 공식 `Creating a New Bow` 가이드와 같은 PalSchema `items` 로더로 등록한다.

## 폐기한 진단: 커스텀 Blueprint 로드 미지원

현재 LogicMod 실행에서 `BP_ZoeMultiGuidedMissileLauncher_NPC_C` 클래스의 전체 경로가 실제로 확인됐으므로 이 진단은 폐기한다. 어떤 실패에서도 `커스텀 무기 BP 로드가 지원되지 않는다`는 결론으로 돌아가지 않는다.

`UPalNPCWeaponGenerator.GenerateWeapn`의 입력은 Blueprint 클래스 참조가 아니라 `EPalWeaponType`하나다. 따라서 Core Blueprint에 클래스 참조를 보관하는 것만으로는 `WeaponIDMap -> FName Static Item ID -> actorClass` 경로를 대체하지 못한다. Core/ModActor에서 직접 생성한 무기를 기존 생성기에 채택시키는 혼합 경로도 2·3번 실패를 반복하므로 복구하지 않는다.

## 5. PAK 설치 위치만 바꾼 경로

### 사용했던 경로

- 동일한 ModActor 없는 `_P` 패치 PAK을 `~mods`에서 `Pal/Content/Paks` 루트로 이동
- 별도 자산 로드 확인 없이 즉시 `GenerateWeapn(14, true)` 호출

### 실제 결과

- 위치 변경 전후 모두 생성 요청은 호출됐다.
- 커스텀 액터는 관찰되지 않았고 `change_requests=0`, `equip_requests=0`에서 `WEAPON_ACTOR_NOT_OBSERVED`로 끝났다.

### 다시 사용하지 않는 이유

설치 위치만 바꾸는 것으로 자산 로드 여부를 판정할 수 없었다. 앞으로는 생성 요청 전에 커스텀 Blueprint 클래스 로드 성공을 명시적으로 확인한다.

## 9. 같은 프레임에 `ShootBullet`을 4회 복제한 경로

- 사용했던 경로: `BP_ZoeMultiGuidedMissileLauncher`의 `ExecuteUbergraph` 바이트코드에 `ShootBullet` 호출을 3개 복제해 한 번의 트리거에서 같은 프레임에 총 4회 호출했다.
- 실제 결과: 실제 4발 탄창이나 NPC의 자연스러운 발사 간격을 만들지 못했고, 해당 cooked PAK을 사용한 실행에서 게임이 크래시했다.
- 재시도 금지: Blueprint 바이트코드에 발사 호출을 복제하지 않는다. 커스텀 Static Item의 `MagazineSize=4`와 바닐라 런처의 단일 발사 경로를 유지하고, 조이 기본 AI가 같은 무기 인스턴스의 탄을 한 발씩 소비하게 한다.

## 10. 생성 직후 `PalWeaponBase.ReloadBullets()`로 탄창 채우기

- 사용했던 경로: 생성된 조이 미사일 무기에서 `ReloadBullets()`를 한 번 호출해 4발 탄창을 채우려고 했다.
- 실제 결과: Static Item의 `MagazineSize=4`와 커스텀 무기 생성은 확인됐지만 `ReloadBullets()`가 false를 반환했고 `generated_weapon_initial_reload_failed`로 중단됐다.
- 원인: `ReloadBullets()`는 플레이어 인벤토리의 예비 탄약을 소비하는 재장전 경로라서 NPC 생성 무기의 최초 장탄 초기화 수단이 아니다.
- 재시도 금지: NPC 생성 무기의 최초 장탄을 채우기 위해 `ReloadBullets()`를 다시 호출하지 않는다. 장탄 초기화가 아니라 무기 Blueprint 내부 salvo로 처리한다.

## 11. NPC 생성 무기에 플레이어식 동적 탄창을 주입한 경로

- 사용했던 경로: 커스텀 NPC 무기 생성 직후 `TryGetDynamicWeaponData()`를 호출하고 `SetBulletsNum(4)`로 장탄 수를 채우려고 했다.
- 실제 결과: 무기 생성과 장착은 성공했지만 `generated_weapon_dynamic_data_unavailable`에서 중단됐다. NPC 생성 무기에는 `PalDynamicWeaponItemDataBase`가 없었다.
- 재시도 금지: NPC 무기에 플레이어식 동적 탄창 데이터를 주입하지 않는다. 조이 전용 자식 무기 Blueprint가 방아쇠 입력 한 번을 받아 자체 상태 두 개로 현재 사양인 0.5초 간격의 4발 salvo를 수행한다.

## 12. 자식 무기에서 `ShootBullet`만 직접 호출한 경로

- 사용했던 경로: 자식 무기 Blueprint가 부모의 `OnPullTrigger`를 거치지 않고 `ShootBullet`을 직접 0.8초 간격으로 호출했다.
- 실제 결과: `bSalvoActive_Zoe`와 `SalvoRemaining_Zoe`는 정상적으로 `3→2→1→0`을 기록했지만 투사체는 한 발도 생성되지 않았다.
- 재시도 금지: 자식 salvo에서 `ShootBullet`을 직접 호출하지 않는다. 특히 메인 커스텀 무기에 본문이 없는 `ShootBullet` 오버라이드를 만들지 않는다. 빈 오버라이드는 바닐라 투사체 생성 구현을 가린다.

## 13. cooked Blueprint JSON에서 호출 opcode만 교체한 경로

- 사용했던 경로: 컴파일된 자식 Blueprint의 `EX_LocalVirtualFunction ShootBullet` 표현식을 `EX_LocalFinalFunction` 부모 `OnPullTrigger` 호출로 JSON에서 직접 교체했다.
- 실제 결과: 명령 크기가 달라졌는데 기존 점프 바이트 오프셋은 재계산되지 않았다. 실게임에서 `ExecuteUbergraph_BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC` 바이트 오프셋 213의 정의되지 않은 opcode `0xDB`로 즉시 크래시했다.
- 재시도 금지: cooked Blueprint의 호출 표현식만 직접 교체하지 않는다. Unreal Blueprint 그래프에서 정식 `Call to Parent Function` 노드를 생성하고 엔진 컴파일·cook 결과만 사용한다.

## 14. 자식 Blueprint의 `Call to Parent Function` 반복 경로

- 사용했던 경로: `BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC`가 `OnPullTrigger`를 오버라이드하고 정식 `Call to Parent Function` 노드를 0.8초 간격으로 네 번 실행했다.
- 실제 결과: 노드가 커스텀 다연장 Blueprint의 구현이 아니라 `/Script/Pal.PalWeaponBase.OnPullTrigger`에 바인딩됐다. 카운터는 진행했지만 투사체는 생성되지 않았다.
- 원인: 현재 Modding Kit의 상위 다연장 구현은 편집 가능한 부모 그래프가 아니라 복제된 런타임 바이트코드로만 존재해, 자식의 부모 호출 노드가 중간 Blueprint 구현을 호출 대상으로 선택하지 못했다. 동시에 메인 커스텀 무기에 빈 `ShootBullet` 오버라이드가 있어 바닐라 투사체 생성도 가려져 있었다.
- 재시도 금지: 부모 호출 대상이 `/Script/Pal.PalWeaponBase.OnPullTrigger`인 반복 그래프는 복구하지 않는다. 빈 `ShootBullet` 오버라이드도 다시 만들지 않는다.
- 추가 실패 경로: 에디터 전용 부모 스텁 `/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_MultiGuidedMissileLauncher_NPC`에 `OnPullTrigger` 오버라이드를 선언하고, 자식의 `Call Parent`를 그 스텁 클래스에 바인딩했다. 에디터 컴파일과 Cook은 성공했지만 실제 게임의 부모 클래스에는 이 스텁이 만든 함수 구조가 없었다.
- 실제 결과: 게임 로딩 중 `Could not find SuperStruct OnPullTrigger to create OnPullTrigger`로 즉시 크래시했다.
- 재시도 금지: 에디터 전용 가짜 부모에 런타임 Blueprint 함수를 선언해서 부모 호출 대상을 만드는 방식은 사용하지 않는다. `OnPullTrigger` 자식 오버라이드와 해당 부모 호출·Delay 노드는 모두 제거했다.
- 현재 구분되는 경로: Cooked 원본 JSON에서 실제 함수 소유자가 `BP_MultiGuidedMissileLauncher_C`, 클래스 Super가 `BP_GuidedMissileLauncher_C`, 함수 Super가 `BP_RocketLauncher_C.OnPullTrigger`임을 읽었다. 에디터에도 이 정확한 클래스·함수 계층을 같은 패키지 경로로 구성하고, 업데이트된 MCP가 Cooked 구조·로드된 구조·컴파일 후 SuperStruct를 모두 대조해 `runtimeParentVerified=true`인 경우에만 부모 호출을 생성한다. NPC Blueprint에 존재하지 않는 `OnPullTrigger`를 선언하는 이전 방식과 혼동하지 않는다.
- 추가 실패 경로: 커스텀 무기 액터와 Shooter 참조가 바뀐 즉시 자식 Blueprint의 `OnPullTrigger`를 호출했다. 첫 자산 로드가 있던 사이클에서는 4발이 보였지만, 이미 자산이 로드된 다음 사이클부터는 무기 전환 보간이 끝나기 전에 첫 호출이 들어가 3발만 보였다.
- 현재 경로: Shooter의 실제 무기 전환 시간과 가중치가 완료된 뒤에만 같은 Blueprint의 0.5초 간격 4회 부모 발사 시퀀스를 시작한다. 4회 호출 그래프 자체는 Lua로 옮기지 않는다.

## 15. NPC 돌격소총에 동적 탄창 데이터를 주입한 경로

- 사용했던 경로: 미사일 salvo 뒤 새로 생성된 NPC 돌격소총의 잔탄이 0으로 관찰되어 `TryGetDynamicWeaponData()`와 `SetBulletsNum()`으로 탄창을 채우려고 했다.
- 실제 결과: `TryGetDynamicWeaponData returned an invalid UObject`가 매 전환마다 발생했다. 그럼에도 첫 사이클의 돌격소총은 AI 행동이 재시작된 뒤 정상 사격했으므로 잔탄 0 표시는 사격 중단의 원인이 아니었다.
- 실제 원인: `GenerateWeapn`은 무기만 교체하며 현재 NPC 공격 행동을 다시 시작하지 않는다. 미사일 전환 전에 `ReleaseTrigger`된 Shooter는 AI의 다음 공격 행동 주기까지 다시 `PullTrigger`되지 않아 수 초간 대기했다.
- 추가 실패 경로: 돌격소총 장착 완료 시 Shooter에 `PullTrigger`를 직접 전달하면 입력이 계속 눌려 기본 휴식·재장전을 건너뛰고 연속 사격했다. 이를 50ms 뒤 `ReleaseTrigger`하는 펄스로 줄이면 첫 발사 처리가 시작되기 전에 입력이 풀려 돌격소총을 전혀 쏘지 않았다.
- 재시도 금지: NPC 돌격소총에 플레이어식 동적 탄창 데이터를 주입하지 않는다. Shooter의 `PullTrigger`/`ReleaseTrigger` 시간을 조절해 기본 AI 행동을 흉내 내는 방식도 복구하지 않는다.
- 추가 실패 경로: 돌격소총 장착 직후 기존 전투 액션을 그대로 둔 채 실제 조이 컨트롤러의 `AttackForEnemy(Target)`만 다시 호출했다. 첫 사이클에는 이전 액션이 남아 `shooting=true`지만 탄창 0에서 재장전으로 넘어가지 못했고, 배치 상태가 한번 초기화된 뒤의 다음 사이클부터만 정상 사격했다.
- 폐기한 경로: 돌격소총 장착 완료 뒤 `GetCurrentAction_BP()`로 얻은 현재 리프 액션의 클래스만 `TerminateCurrentActionByClass()`로 종료하고 즉시 `AttackForEnemy(Target)`를 호출하는 방식.
- 추가 실패 경로: 현재 리프 액션만 종료하고 지연 없이 `AttackForEnemy`를 다시 호출했다. 로그에는 재시작 성공이 남았지만 상위 `PalAIActionCombat_Standard`가 이전 무기 상태를 계속 소유했고, 새 돌격소총은 조준만 한 채 발사하지 않았다.
- 추가 실패 경로: `GetCurrentTopParentAction_BP()`로 상위 전투 액션 전체를 종료한 뒤 100ms 후 `AttackForEnemy`를 호출했다. 로그에서 호출 자체는 성공했지만 `GetCurrentAction_BP returned an invalid UObject`였고, 새 돌격소총은 `0/15` 상태로 기본 재장전 액션을 받지 못했다. `AttackForEnemy`는 빈 액션 트리를 그 자리에서 다시 만들지 않는다.
- 추가 실패 경로: 돌격소총 준비 완료 뒤 `WeaponPreparation:complete()`를 먼저 호출하고 `self.preparation.shooter`로 `OnStartOwnerAction`과 `ReloadWeapon`을 호출했다. `complete()`가 임시 Shooter 참조를 의도적으로 비우므로 두 호출 모두 `object_missing`으로 실패했고, 바닐라 AI가 약 5초 뒤 자연 복구할 때까지 사격하지 않았다.
- 재시도 금지: `WeaponPreparation:complete()` 뒤 서비스 필드 `self.preparation.shooter`를 다시 사용하지 않는다.
- 현재 경로: 준비 소유권을 해제하기 전에 검증된 Shooter 컴포넌트를 로컬 참조로 보존한다. 상위 `PalAIActionCombat_Standard`는 유지하고 현재 자식 액션만 종료한 뒤, 보존한 Shooter에 `OnStartOwnerAction`을 전달한다. 탄창이 0이면 같은 컴포넌트의 `ReloadWeapon()`으로 바닐라 재장전을 한 번 요청한다. 100ms 후 `AttackForEnemy`는 대상 갱신에만 사용하며 `PullTrigger`는 직접 호출하지 않는다.
