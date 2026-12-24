# ZoeSalvoAnimations

살보 연출용 몽타주 클론들. `/Game/Mods/ZoeSupportFire/Animation/` 에
마운트되어 `missile_salvo.lua` 가 `Montage_Play` 로 재생한다.

| 자산 | 원본(게임 팩) | 변경 |
| --- | --- | --- |
| `AM_ZoeSalvoDraw` | `/Game/Pal/Animation/Character/Player/Female/MissileLauncher/AM_Player_Female_Draw_MissileLauncher` | `Notifies` 3건 제거(BP_AnimNotifyState_HiddenWeapon ×1, PalAnimNotifyState_WeaponControl ×2) + 패키지·오브젝트 개명 |
| `AM_ZoeSalvoFire` | `/Game/Pal/Animation/Character/Player/Female/HeavyWeapon/AM_Player_Female_Fire_HeavyWeapon` | 패키지·오브젝트 개명(원본 노티파이 0건) |
| `AM_ZoeSalvoStow` | `/Game/Pal/Animation/Character/Player/Female/AssaultRifle/AM_Player_Female_Draw_AssaultRifle` | `Notifies` 2건 제거 + 패키지·오브젝트 개명. 정상 완료의 지연 수납에서 소총을 다시 꺼내 드는 모션 |
| `AM_ZoeSalvoHold` | `/Game/Pal/Animation/Character/Player/Female/MissileLauncher/AS_Player_Female_Aim_MissileLauncher` (몽타주 골격은 `AM_ZoeSalvoDraw` 클론 재사용) | 애님 참조를 aim 시퀀스로 교체, `SequenceLength`·세그먼트 타이밍을 시퀀스 길이(1.3667s)로 일치, 단일 섹션 `Default` 의 `NextSectionName` 을 자기 자신으로 지정해 무한 루프, `Notifies` 0건, `UpperSlot`. 살보 창 동안 런처를 어깨에 거치한 채 유지하는 홀드 포즈 |
| `AM_ZoeSalvoHoldFull` | `AM_ZoeSalvoHold` 클론(동일 aim 시퀀스 참조, 동일 1.3667s 자기 루프, `Notifies` 0건) | 슬롯만 `UpperSlot` → `DefaultSlot`. 살보 창 동안 하반신까지 덮는 전신 조준 자세(브레이스 스탠스) 용도. 슬롯 근거: 게임 팩의 조이 본인 전신 몽타주 `AM_GrassBoss_Stand_SleepLoop`·`AM_GrassBoss_GroundSit`·`AM_GrassBoss_Stand_Eat`·`AM_GrassBoss_CommonWork` 와 `AM_NPC_Female_GroundSit`·`AM_Player_Female_ElectricShock`·`AM_Player_Female_Damage` 가 전부 `DefaultSlot` 재생(전부 `SK_PalHuman_Skeleton`; 유일한 예외 `AM_NPC_Female_Hit` 는 `AdditiveSlot`). 런타임은 Full 을 먼저 시도하고, 이 슬롯이 그녀의 AnimBP 에서 죽어 있으면 `UpperSlot` 홀드로 폴백한다 |
| `AM_ZoeSalvoPump` | `/Game/Pal/Animation/Character/Player/Female/MissileLauncher/AM_Player_Female_Reload_MultiGuidedMissileLauncher` | `Notifies` 2건 제거(PalAnimNotifyState_WeaponControl ×1, AnimNotify_PlayMontageNotify "ReloadBullet" ×1) + 짝인 `BranchingPointMarkers` 1건 제거(빈 `Notifies` 를 인덱싱하지 않도록) + 슬롯 `UpperSlot` → `DefaultSlot`(HoldFull 과 동일 근거) + 패키지·오브젝트 개명. 발사 1회당 재생하는 펌프/재장전(re-rack) 모션. 섹션 `Default` 단일, 루프 없음(자연 종료). `SequenceLength` 3.3333332538604736s·`RateScale` 0.6 원본 유지 — 런타임이 샷 간격에 맞춰 상승된 재생 속도를 계산한다 |
| `AM_ZoeSalvoFireFull` | `/Game/Pal/Animation/Character/Player/Female/AM_Player_Female_EggLauncherShot` (참조 시퀀스 `AS_Player_Female_EggLauncherShot`) | `Notifies` 1건 제거(AnimNotify_AkEvent "EggLauncher_01_Slap" ×1; `BranchingPointMarkers` 는 원본에 없음) + 슬롯 `UpperSlot` → `DefaultSlot`(HoldFull 과 동일 근거) + 패키지·오브젝트 개명. 발사 1회당 재생하는 어깨 견착 런처 **발사** 모션 — 게임 내 유일한 비가산(non-additive) 견착 런처 발사 시퀀스(플레이어가 콜로서스버드 에그런처를 어깨에 얹고 쏘는 파트너 스킬). 플레이어/NPC 의 RocketLauncher·MissileLauncher·HeavyWeapon `Fire_*` 시퀀스는 전부 `AAT_RotationOffsetMeshSpace` 가산 델타라 베이스 재생 불가, `AM_NPC_Fat_Attack_HeavyWeapon` 은 개틀링 스핀 근접 공격이라 제외. 섹션 `Default` 단일, 루프 없음(자연 종료). `SequenceLength` 1.3333333730697632s·`RateScale` 없음(=1.0) — 런타임이 샷 간격(500ms)에 맞춰 재생 속도를 계산한다 |

## 왜 노티파이를 제거했나

스톡 draw 몽타주의 무기 표시 노티파이는 재생 중 캐릭터의 현재
무기(=조이의 돌격소총)를 되살린다. 살보 연출은 소총을 시각적으로 숨긴
상태이므로, 노티파이가 소총·런처 동시 노출 깜빡임을 만들었다
(2026-08-20 00:49 실게임 판정). 재단언 폴링 대신 자산 수준에서
원인을 제거했다. 애니메이션 데이터 자체는 스톡 `AS_` 시퀀스를 그대로
참조하므로 게임 업데이트로 시퀀스가 개선되면 자동 반영된다.

## 재생성 절차

1. `UnrealPak Pal-Windows.pak -Extract <dir> -Filter="*<montage>*"`
2. `UAssetWriter dump <uasset> <Mappings.usmap> <json>`
3. 패키지 경로·오브젝트명 치환 + 몽타주 export 의 `Notifies` 배열 비우기
4. `UAssetWriter <json> <out.uasset> <Mappings.usmap>`
5. `Tools\Build-HelicopterLogicPak.ps1` 이 이 디렉터리에서 스테이징한다

루프 몽타주(`AM_ZoeSalvoHold`)는 3단계에서 추가로: 참조 시퀀스의
`SequenceLength` 를 덤프해 몽타주의 `SequenceLength`·`SegmentLength`·
`AnimEndTime` 에 동일하게 기입하고, 섹션의 `NextSectionName` 을 자기
섹션명(`Default`)으로 설정한다(`IsZero` 를 `false` 로 바꿔야 직렬화됨).

## Palworld 1.1 이전

몽타주 7개의 속성 저장을 번호 방식에서 이름 방식으로 바꿨다. 값은 그대로다.
새로 만든 몽타주도 `UAssetWriter tag-properties`로 변환한 뒤 넣는다. 배경은
`NativeAssets/Compatibility111/README.md`에 있다.
