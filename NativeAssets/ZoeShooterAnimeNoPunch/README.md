# ZoeShooterAnimeNoPunch — 주먹질 연출의 데이터 소스킬 (0.8.9)

> 2026-12-24: 이 패치본은 지금 배포하는 PAK에 들어 있지 않다. 주먹질의 원인은 게임의 사격 액션이
> 잊어버리는 방아쇠 타이머였고, `Scripts/zsf/combat/shooting_end.lua`가 그 타이머를 지운다.
> 설명은 `docs/39_HELICOPTER_REFACTOR_AND_NEW_ZOE_20261223.md`의 "주먹질의 원인"에 있다.

## 0.8.10 정정 — 이 패치는 표적을 빗나갔다

0.8.9 실게임에서 런처 뽑는 순간의 주먹질이 잔존했다. 재조사(쿡드
BP_NPC_GrassBoss 판독 + 라이브 열거형 덤프 대조)로 확정된 사실:

- 쿡드 BP_NPC_GrassBoss 의 PalShooter 컴포넌트 템플릿은
  `DefaultWeaponAnimeAssetBPSoftClassMap` 에 단 한 엔트리
  **`EPalWeaponType::LaserMiningTool`(v=20) → BP_NPC_GrassBoss_ShooterAnime_None_C**
  만 가진다. NameMap 에 리터럴 FName 으로 존재하므로 표시 오류가 아니다.
  즉 이 자산은 **None(v=0) 타입에 연결돼 있지 않다.**
- BP_NPC_Base 템플릿은 None 포함 10 키를 전부 null 로 비운다. 그녀의
  실제 None(맨손) 폴백은 표준 세트(성별 파라미터 경유, 플레이어 여성
  None 세트 계열)로 해석된다 — 플레이어 자산 패치는 스코프 위반이라
  손대지 않는다.
- 따라서 주먹질의 실살처리는 **살보 보호 리스의 무기 타입 오버라이드**
  (`PalShooterComponent:SetOverrideWeaponType(14)` 획득 시 /
  `ResetOverrideWeaponType` 해제 시)다. None 창 자체가 사라지므로 어떤
  None 세트가 선택되든 잽·권투 자세 모두 나올 수 없다. 세터 실효는
  0.6.22 실게임에서 이미 실증(오버라이드 발동 + 무크래시), 함수 실재는
  덤프 L57891/L57939, 리드백 프로퍼티 OverrideWeaponType o:B9C.

이 패치본(GrassBoss_None 잽 무력화)은 LaserMiningTool 타입이나 향후
재배선을 대비한 무해한 보험으로 팩에 유지한다. 아래 0.8.9 서술의
"조이 전용 맨손 세트" 규정은 위 정정으로 대체된다.

## 무엇이 주먹질이었나 (0.8.8 세션 판정)

주먹질은 근접 공격이 아니다. 같은 세션의 계측이 세 가지를 동시에 증언했다:

- 근접 액션 클래스: 인구조사 전 기간 0건 (top_classes = WeaponUse 뿐)
- 근접 몽타주: 표적 Montage_IsPlaying 0건, GetCurrentActiveMontage 전 기간 none
- 그런데 화면에는 주먹질이 보임

남는 유일한 설명: **사격 그 자체가 맨손 애니 세트로 재생되고 있었다.**
`BP_NPC_GrassBoss_ShooterAnime_None`(조이 전용 GrassBoss 맨손 세트)의
`AnimeInfo.AnimationMap[EWeaponAnimationType::PullTrigger]`가
`AM_Player_Female_Attack_None`(맨손 타격 몽타주)을 가리킨다. 무기 애니
타입이 None으로 풀린 창(살보 무기 교체·재생성 윈도)에서 방아쇠를 당길
때마다 이 몽타주가 한 번씩 재생된 것이 "주먹질"이다. 사격 몽타주는
링크드 슈터 애니 레이어에서 재생되므로 메인 애니 인스턴스 조회(우리
인구조사)에는 절대 잡히지 않는다 — 관측 공백의 원인.

같은 이유로 0.8.5~0.8.8의 근접 핸들 캠페인(MeleeAttackWithGun)은 존재하지
않는 현상을 겨냥했다. 조이(오토모)의 컨트롤러는
`BP_MonsterAIController_Otomo_C`이고 이 계열엔 `WeaponHandleClass`
프로퍼티 자체가 없다(0.8.8 라이브 로그 실증) — 핸들 배선은 구조적으로
불가능하며 0.8.9에서 스케줄을 중단했다.

## 편집 내용

원본: `Pal-Windows.pak`의
`Pal/Content/Pal/Blueprint/Character/NPC/ShooterAnimeBP/BP_NPC_GrassBoss_ShooterAnime_None.{uasset,uexp}`

패치: **uexp 오프셋 267, 279의 int32 두 개를 -1 → 0으로.** 이 두 값은
`AnimationMap[PullTrigger].PoseMap{Stand, Crouch}`의 몽타주 import 참조
(-1 = AM_Player_Female_Attack_None)다. 0 = None. 구조·크기·오프셋·
NameMap·import 테이블 전부 원본 그대로 — 8바이트만 다르다.

None 오브젝트 참조는 이 구조체 계열의 바닐라 형태다(RidingAnimationMap의
RidingAnimationInfo 내부에 0 참조가 원본부터 존재). 몽타주가 None이면
발사 시 재생할 것이 없을 뿐, 발사·판정·소총/런처 세트는 무관하다.
소총 세트(AssaultRifle)·런처 세트(MultiGuidedMissileLauncher)는 이 자산과
별개이므로 정상 사격 연출은 그대로다.

## 왜 fromjson이 아니라 바이너리 패치인가

UAssetGUI 1.1.0의 fromjson 산출물은 이 자산에서 자기 자신조차 재파싱하지
못했다(tojson 무출력·무오류). 직렬화 왕복이 불완전한 자산은 fromjson으로
배송하지 않는다. 바이너리 패치본은 UAssetGUI tojson으로 재파싱 검증
완료 — 원본과의 파싱 결과 차이는 정확히 두 값(-1→0)뿐.

## 재생성 절차

```bash
UnrealPak.exe Pal-Windows.pak -Extract <dir> -Filter="*GrassBoss_ShooterAnime_None*"
node -e "const fs=require('fs');const b=fs.readFileSync('BP_NPC_GrassBoss_ShooterAnime_None.uexp');b.writeUInt32LE(0,267);b.writeUInt32LE(0,279);fs.writeFileSync('BP_NPC_GrassBoss_ShooterAnime_None.uexp',b)"
# 검증: UAssetGUI tojson 후 원본 json과 diff — 두 Value(-1→0)만 달라야 함
```

배송: `Build-HelicopterNativePak.ps1`이 `ZoeSupportFire_Native_P.pak`
(스톡 DT 오버라이드가 이미 살아있는 검증된 통로)에 스톡 경로로 싣는다.

SHA256:
- uasset bb90da5d4bd7bc2bad67beb90abffe45d1e8261c2b51b07406afe7d8467c235e
- uexp   feef18cc09f2b273597a43ff53f398abc5cf89c11c36e3740016f10141179189
