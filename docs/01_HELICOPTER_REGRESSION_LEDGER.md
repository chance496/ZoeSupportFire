# 헬리콥터 작업 기준 및 회귀 기록

마지막 갱신: 2026-08-20 23:25 KST

이 문서는 헬리콥터 관련 수정을 처음부터 다시 시작하기 위한 문서가 아니다.
현재 설치본에서 이미 정상인 기능을 보존하면서 남은 결함만 고치기 위한 연속성
기록이다. 실제 소스, 현재 설치본, 최신 실게임 관찰이 이 문서보다 우선하며,
관찰이 바뀌면 이 문서를 함께 갱신한다.

## 두 계획의 관계

### 계획 A: 0.4 기준 헬리콥터·조준 상태 안정화

첫 계획은 다음 공통 원인을 고치는 것이었다.

- 탑승·사격이 빌린 조이 상태를 세션 단위로 복구한다.
- 실패한 탑승을 성공으로 확정하지 않는다.
- 플레이어와 조이의 실제 Actor 회전을 100ms마다 덮어쓰지 않는다.
- 카메라 방향을 사격, VisualProxy, 지도 UI 용도로 분리한다.
- 초기화, 맵 전환, 훅 설치·제거를 트랜잭션으로 만든다.
- 헬기 사용 뒤에도 미사일 4발과 회피·수류탄 기능이 정상이어야 한다.

### 계획 B: 0.4 기준 0.4.1 업데이트

사용자가 구현을 승인한 두 번째 계획은 계획 A를 구체화하고 다음 내용을
수정한 최종 기준이다.

- 입력 기준선은 `Release/ZoeSupportFire-0.4-Workshop`의 실제 0.4 내용이다.
  작업 폴더 전체를 롤백하지 않고 대상 파일만 대조한다.
- 결과 버전은 0.4.1이며 Steam에는 게시하지 않는다.
- `ShooterStateLease`는 모드가 실제로 쓴 값만 소유한다. 현재 값이 마지막
  모드 쓰기와 같을 때만 원래 값으로 되돌린다.
- 새 구조는 Actor·Controller 회전을 쓰지 않으므로 회전 스냅샷과 복구도
  하지 않는다.
- 탑승 성공은 한 틱으로 제한하지 않고 최대 수 틱/수백 ms 동안 정확한
  라이더와 객체를 재확인한다.
- 하차 재확인은 100ms 간격, 최대 2초로 제한한다. 확인되지 않으면 신규
  탑승과 사격을 차단하는 오류 상태로 닫는다.
- 탑승 서비스의 100ms 드라이버는 가능하면 UE4SS의 네이티브 반복 액션 한
  개를 사용한다. 매 틱 완료 콜백을 새로 등록하지 않는다.
- `ViewSnapshot`은 추가 로켓 발사가 실제로 대기 중일 때만 만든다. 기체의
  시각적 방향은 VisualProxy Blueprint가 수평 속도와 플레이어 ControlRotation을
  읽어 계산하며 Lua가 W/A/S/D와 회전 필드를 매 틱 반사 호출하지 않는다.
- 맵과 훅 수명, 서비스 시작 실패를 역순 정리 가능한 트랜잭션으로 만든다.
- 미사일은 Salvo 자식 BP의 1발 + 0.65초 간격 3발 계약을 유지한다.
- DodgeCounter는 선택된 피해를 즉시 무효화하고, 미사일 행동 중이면
  구르기와 수류탄만 행동 종료 뒤 실행하는 정책을 유지한다.

계획 B 이후 사용자가 확정한 입력/UI 결정은 계획 원문보다 우선한다.

- 파트너 스킬과 탑승 UI를 숨기거나 막지 않는다.
- LMB, E, C는 조이의 기본 네이티브 스킬 입력으로 남긴다.
- LMB 기관총 기능은 사용하지 않는다.
- RMB는 헬기 기관총 사격이며 표시 문자열도 기관총 사격이어야 한다.
- 실게임 플레이 테스트는 사용자가 수행한다.

## 현재 0.5.2 기준선

현재 후보와 설치본은 다음 식별값을 기준으로 한다. 이 값은 정상 기능의
비교 기준이지 모든 결함이 해결됐다는 PASS 표시는 아니다.

| 항목 | 값 |
|---|---|
| 테스트 릴리스 폴더 | `Release/ZoeSupportFire-0.5.2-Workshop` |
| `Info.json` SHA-256 | `A97C84929B6180E57FF2C89AA36A1FEEB5DA11D25EFA14F46D0624315FAC1C7F` |
| `main.lua` SHA-256 | `AB224206DF1B4E9D309C7BA135C6CA233120CD6DDC24DBAFAB2C4CC06458CCE3` |
| `service.lua` SHA-256 | `B3BEFD3278E04C39E8CF199C792124D5FB9575D5DE39BDCB2703AB5A95F9EC84` |
| `combat/dodge_counter.lua` SHA-256 | `EE1A0AA5CE2E92DFCFEE1083793E3D99E4F18B49B13C3E478391F0FF141884E6` |
| `runtime.lua` SHA-256 | `1A479F1961C6FCEDDF0662043EBC5F7C3299B7782B78E9E11BCD3278394FC8D5` |
| `voice/director.lua` SHA-256 | `C5B9B694A8E22616E103C258707E6236F7BC921F292075609155FAE2F446B808` |
| LogicMods PAK SHA-256 | `230C196D85C1FCBA48C96AE186B4FAA00082D8C9C73AF56412816ABEE59CF17E` |
| Native PAK SHA-256 | `6453B0D4B8136E62B354703FDE23D2EEDCE2D55ACCC3259388548F7CB85EE295` |
| 네이티브 DLL SHA-256 | `4401E9194B501F2A04AB6E964C3B12E6682A72B4A3698C813B27F0F64CE8649E` |
| 테스트 ZIP SHA-256 | `7CDAD06637811E7FAC19A4E7228447604845C19746CCFB2B71ABBFED29B0BD28` |
| 버전 | `Info.json.Version = 0.5.2` |
| 게시 상태 | `last_published_version = 0.5.0`, 0.5.2 패키지 준비 완료·미게시 |

2026-08-15 사용자가 최신 실게임에서 확인한 상태:

- UI·소환·하차·재소환·반복 탑승·RMB 사격이 정상이다.
- 하차 뒤 조이 투사체가 헬기의 마지막 조준점으로 날아가던 문제가 해결됐다.
- 전투 중 탑승 조작과 순간 SP 0 표시 문제도 더 이상 재현되지 않았다.
- 새 관찰은 탑승 중 조이가 거의 무적으로 느껴진다는 것이다. 소스상 무적
  플래그는 없고 모든 탑승 피해가 30%로 축소되고 있었다. 18:35 후보는 이를
  고정 50% 피해로 변경했으며 플레이어 실게임 확인을 기다린다.
- 19:12 후보는 기존 전투·헬리콥터 자산을 유지한 채 대기 4개, 낚시 시작
  4개, 스피어 포획 성공 3개, 실패 3개 보이스와 정확한 게임 이벤트 훅을
  추가했다. 자동 검사와 설치본 해시 검사는 통과했고 실게임 음성 확인은
  사용자가 수행한다.
- 헬기 탑승 뒤 전체 화면 프레임이 약 1초 주기로 끊기며 하차하면 즉시
  정상으로 돌아온다. 사용자는 20:45의 Lua 반복 액션·핫패스 개선 후보가
  증상을 개선하지 못했다고 확인했다. 따라서 one-shot 콜백 누적은 현재
  결함의 주원인 가설에서 제외한다.
- 21:05 실시간 비교에서 이동 탑승, 하차 이동, 정지 탑승 표본을 수집했다.
  정지 탑승에서도 약 1.14초 CPU 리듬이 남았고 GPU 사용률에는 같은 주기가
  없었다. 페이지 폴트와 읽기 증가는 이동 탑승에서 커졌지만 정지 표본의
  큰 군집은 약 7.82초 간격이라 1초 끊김의 직접 원인은 아니다.
- 실제 게임 `AS_AttackHelicopter`는 30 fps, 0.96666664초 애니메이션이다.
  그러나 21:17 후보에서 stock 애니메이션을 첫 포즈에 정지해도 사용자가
  끊김을 체감했고, 21:35 정지 탑승 표본에도 약 1.116초 CPU 리듬이 남았다.
  실제 하차 표본에서는 같은 주기의 상관이 크게 감소했다. 따라서 애니메이션
  반복 경계는 원인에서 제외한다.
- 21:44 후보는 stock 프로펠러 애니메이션을 정상 반복으로 복구하고 탑승
  중 VisualProxy Blueprint Actor Tick만 정지했다. 사용자가 끊김이 그대로라고
  확인했고 Runtime에서 실제 탑승 actor의 Tick이 `false`인 것도 확인했다.
  따라서 VisualProxy Blueprint Tick 그래프는 원인에서 제외한다.
- 21:54 보이는 헬기 외형 SkeletalMesh 컴포넌트 Tick 정지 후보도 사용자 체감을
  개선하지 못했다. 20 Hz 화면 캐던스 프로브는 정지 30초와 이동
  25초 표본에서 50 ms를 넘는 완전 동일 프레임 구간을 잡지 못했다.
  따라서 헬기 외형의 렌더링·포즈 갱신 경계는 주원인에서 제외한다.
- 같은 실행의 시스템 가용 메모리는 약 1.04 GB였고, 16초 표본에서
  `Pages Input/sec` 최대 574, 게임 페이지 폴트 최대 2033/s였다.
  메모리 압박은 이 PC에서 스터터를 키울 수 있다. 그러나 사용자가 별도의
  32 GB 메모리 PC에서도 같은 증상을 확인했으므로 메모리 용량·스와핑은
  탑승 전용 끊김의 주원인에서 제외하고 환경별 증폭 요인으로만 남긴다.
- 22:27 PartnerSkill 컴포넌트 Tick만 정지한 후보에서도 큰 끊김은 남았고 당시
  component 상태를 직접 읽지 못해 변경을 되돌렸다. 사용자는 이후 비교에서
  이 후보가 렉의 강도를 조금 줄였던 것 같다고 재평가했다.
- 사용자는 탑승 서비스 감시 주기를 100 ms에서 250 ms로 낮춘 후보에서도
  같은 끊김을 확인했다. 이 변경은 원인에서 제외하고 100 ms 기준으로 복구했다.
- 정확히 1000 ms 간격인 음성 관찰과 5초 watchdog 음성 표본을 탑승 중
  중지한 후보에서도 사용자가 같은 끊김을 확인했다. 주기 일치는 우연이었으며
  음성 변경은 정확히 원복했다.
- 이후 사용자가 지역 발견과 헬기 탑승만 남기는 이벤트 전용 음성을 선택했지만,
  헬기 탑승 대사가 나오지 않는 회귀가 확인됐다. 07:50 후보는 별도 결함 수정을
  추가하지 않고 생산 설정의 `voice_event_only`를 제거해 0.5.0의 전체 음성 동작을
  복구했다. 현재 설치본은 1초 일반 관찰, 5초 watchdog 표본과 대기·소환·전투·
  피격·저체력·낚시·포획 훅을 다시 사용한다. 음성 폴링은 이미 프레임 결함의
  주원인에서 제외됐으며, 탑승 중 전체 파티 스캔 우회는 그대로 유지한다.
- 앞선 SkeletalMesh A/B가 멈춘 대상은 보이는 헬기 외형뿐이었다. Native Ride는
  조이 Actor와 캐릭터 메쉬를 숨겨도 그 메쉬의 애니메이션·포즈 계산을 중지하지
  않는다. 숨겨진 조이 `GetMesh()` Tick을 중지한 후보도 큰 끊김을 없애지는
  못했지만 기능 회귀가 관찰되지 않아 제한된 부하 절감으로 유지한다.
- 자산을 다시 직접 해석한 결과 커스텀 PartnerSkill Blueprint에는 Tick 그래프가
  없고 CDO의 `PrimaryComponentTick.bStartWithTickEnabled`도 `false`다. 따라서
  탑승 중 실제로 켜지는 Tick은 게임 본체의 네이티브 상태 관리다. 현재 설치본은
  이 Tick이 실제로 켜진 경우에만 `MOUNTED` 동안 끄고, F toggle-off와 stock
  `GetOffFromPal`보다 먼저 정확한 원래 상태를 복구한다. 원래 꺼져 있으면 끝까지
  꺼진 채로 두며, 보이는 헬기·카메라·이동·RMB와 100 ms 입력 감시는 유지한다.
- stock `BP_MonsterAIControllerBase`와 `BP_AIAction_OtomoDefault`를 추출해 확인한
  결과 조이 AI controller는 `PalAIActionComponent`를 소유하고 기본 동료 행동이
  적 검색·추적·행동 트리를 지속 평가한다. 현재 진단 후보는 `MOUNTED` 확정 뒤
  이 정확한 조이 인스턴스의 AI 행동 컴포넌트 Tick만 조건부로 중지한다.
  controller 자체를 비활성화하거나 `SetActiveAI`를 호출하지 않으며, F toggle-off와
  stock `GetOffFromPal`보다 먼저 같은 controller·component·세대일 때만 원상복구한다.
  원래 꺼진 Tick은 켜지 않는다. 이 후보만 적용된 실게임에서는 주기적 끊김이
  그대로였으므로 주원인은 아니며, 기능 회귀 없는 제한된 부하 절감으로 유지한다.
- 01:34 실게임 A/B에서 `MOUNTED` 동안 `runtime.lua`의 전체 파티
  `observer:scan()`을 우회하자 주기적 프레임 끊김이 사라졌다. Native Ride가
  조이의 일반 배치 상태를 일시적으로 해제해 관찰 기준선을 흔들고, 500 ms 파티
  복구 스캔을 반복시킨 것이 원인이었다. 헬기 탑승·HP·Ride 손실·하차는 별도
  네이티브 반복 틱이 계속 담당하며, 하차 시 Otomo 활성 변경 훅이 파티 관찰을
  즉시 깨운다.
- 사용자는 조준 중 기관총 입력이 간헐적으로 플레이어 무기 사용으로 바뀌고
  타이틀 복귀 전까지 고착되는 현상을 보고했다. 소스에서 플레이어 Shooter의
  실제 `ZSFHelicopterMounted` 플래그가 아니라 Lua Boolean만 신뢰하는 조기 반환,
  한 번 성공하거나 2초 실패하면 다시 확인하지 않는 전투 컨텍스트를 확인했다.
  08:07 후보는 차단한 모든 플레이어 Shooter를 주소별로 기록해 0.5초마다 같은
  고유 플래그를 재적용하고, 하차 시 기록된 전부에서 해제한다. 조이 Shooter와
  무기 주소도 같은 주기로 검증하며 장기 실패 뒤에도 같은 Ride 세션에서 재시도한다.
  이 검사는 캐시된 두 Actor의 컴포넌트만 읽고 전체 파티 스캔은 수행하지 않는다.
- 14:22 실게임에서 정확한 돌격소총만 Ride 기관총으로 허용한 후보의 기관총
  발사를 사용자가 확인했다. 따라서 미사일 런처를 기관총 컨텍스트로 잘못
  고정하던 결함은 해결 확인으로 옮기며, 해당 exact-weapon 경계는 이후 피격
  수정에서도 보존한다.
- 00:27 게임 실행 직전에 Steam Workshop 항목 `3774098973`의 공개 0.5.0
  패키지가 활성 LogicMods PAK과 실제 UE4SS `NativeMods` Lua를 덮어썼다.
  활성 Logic PAK은 공개본 `D827E4...08538`, `service.lua`는
  `43CB15...AC4A`, `runtime.lua`는 `DB8295...151B`, 음성 director는
  `401725...E504`였고 최신 로그도 낚시·포획 훅 설치를 기록했다. 따라서 그
  실행은 현재 AI 행동 Tick·이벤트 전용 음성 후보를 검증한 실행이 아니다.
  사용자가 구독 해제한 뒤 Workshop 콘텐츠 폴더와 manifest 참조가 모두 사라진
  것을 확인하고, 00:31에 현재 테스트 릴리스를 다시 배포했다. 설치 관리자가
  만든 Lua `.bak` 29개와 PalSchema `.bak` 8개는 런타임 경로에서 제거해 배포
  백업 폴더에 보존했다. 이후 설치 검사는 현재 기준 해시로 통과했다.

## 절대 보존할 회귀 기준

다음 항목은 방향 버그나 다른 헬기 결함을 고칠 때 함께 깨뜨리면 안 된다.
새 후보는 하나라도 실패하면 배포 후보가 아니다.

| 기능 | 보호 기준 |
|---|---|
| 파트너 UI | 아이콘과 소환 UI가 보이며 음영 처리된 0초 쿨 UI를 새로 만들지 않음 |
| 첫 소환 | 헬기가 도착하고 탑승 전에 사라지지 않음 |
| 탑승 유지 | 평시와 전투 중 모두 모드가 스스로 `GetOff`를 호출해 강제 하차시키지 않음 |
| 하차 | 플레이어가 다시 보이고 조이는 일반 모드·충돌·전투 상태로 복귀하며 크래시 없음 |
| 재소환 | 하차 뒤 다시 소환되고 두 번째 탑승·하차가 가능함 |
| 헬기 사격 | RMB 기관총이 한 발 뒤 멈추지 않고 네이티브 연사를 유지함 |
| 기본 입력 | LMB/E/C는 조이의 네이티브 스킬이며 모드가 숨기거나 소비하지 않음 |
| 일반 무기 | 플레이어 리볼버가 헬기 기관총 대신 발사되지 않음 |
| 전투 기능 | 미사일 4발, 회피 피해 무효화, 구르기·수류탄이 유지됨 |
| 탑승 피해 | 일반 회피를 실행하지 않고 모든 탑승 피격의 50%를 조이 HP가 받음 |
| 패키징 | stock UI 패키지나 오래된 헬기 PAK을 중복 탑재하지 않음 |

## 해결 확인된 결함

- 하차 후 투사체 방향 오염: 탑승 전 `OverrideTarget` lease와 실제 소총이
  읽는 ride target을 추적하고, 확인된 GetOff 뒤 Ride가 남긴 플래그만
  해제하도록 수정했다. 사용자가 실게임 해결을 확인했다.
- 전투 중 탑승 직후 이동 소유권 경합: 네이티브 Ride와 전투 준비 확인을
  분리한 뒤 사용자가 더 이상 재현되지 않음을 확인했다.
- 탑승 직후 순간 SP 0 표시: SP 세션 변경 뒤 사용자가 더 이상 재현되지
  않음을 확인했다.
- 미사일 런처의 Ride 기관총 고정: 탑승 전·후 무기 후보를 exact
  `AssaultRifle`로 제한했고, 사용자가 실게임에서 기관총 발사를 확인했다.

## 현재 미해결 결함

### P1: 피격 정지와 착륙 후 탑승 대기 실게임 확인

- 플레이어 Shooter에 적용한 `ZSFHelicopterMounted` 차단 플래그를 엔진이
  초기화하거나 Shooter 인스턴스를 교체해도 이전 코드는 Lua Boolean 때문에
  다시 쓰지 않았다.
- 플레이어 입력 차단을 조이 기관총 준비와 분리했다. 탑승 중 발견한 Shooter를
  주소별 lease로 보존하고 0.5초마다 현재 객체들에 플래그를 재적용하며, 하차 시
  기존·교체 객체 모두에서 정확한 고유 플래그를 제거한다.
- `combat_context_ready`와 `combat_context_exhausted`는 더 이상 영구 latch가 아니다.
  조이 Shooter·`GetHasWeapon()` 주소가 바뀌면 기존 `ShooterStateLease`와 aim-speed
  lease를 반환한 뒤 새 객체로 재획득하며, 2초 이상 실패해도 0.5초 간격으로
  계속 복구한다.
- 엔진 플래그 초기화, 다중·교체 플레이어 Shooter, 조이 Shooter·무기 교체,
  장기 실패 후 복구와 하차 전체 해제를 단위 테스트로 확인했다. 실제 조준·연사와
  하차 후 플레이어 무기 정상화는 사용자 실게임 확인 대기다.
- 13:14~13:15 진단 실행에서는 플레이어 controller/control-pal/rider/marker와
  조이 controller 주소가 끝까지 같고 `ActionsComp` Tick도 다시 켜지지 않았다.
  대신 재탑승 직전 조이의 캐릭터 `ActionComponent`에서 회피 구르기가 시작돼
  Ride 확정 뒤까지 남았고, 같은 탑승의 `GetHasWeapon()`은 비어 있어
  `combat_ready=false`가 계속됐다. 따라서 이 실행의 이동 정지는 조작권 탈취가
  아니라 잔존 캐릭터 액션이며, 이동 복귀 뒤 사격 불능은 별도 무기 참조 결함이다.
- 현재 후보는 헬기 호출 시 활성/지연 회피를 정리하고 접근·탑승 세션의 피해를
  새 회피 액션으로 보내지 않는다. Ride 직전 실제 캐릭터 `ActionComponent`를
  비우지 못하면 탑승을 실패 처리해 잠긴 상태로 진입하지 않는다. 탑승 중에는
  모드 전용 movement key로
  blow velocity·lean back을 막고 `DisableLargeDown`의 정확한 원래 값만 하차 전에
  복구한다.
- 13:46 후보의 빈 무기 복구는 `WeaponGenerator.WeaponActorBP`의 종류를 확인하지
  않았다. 사용자가 미사일 4발 행동 도중 탑승한 뒤 자신의 사격 명령마다 기관총
  대신 로켓만 계속 발사된다고 확인했다. 당시 generator가 소유한 미사일 런처를
  `ChangeWeapon`으로 다시 연결해 Ride 기관총으로 고정한 것이 직접 원인이다.
- 현재 후보는 접근 중 기존 미사일 행동을 즉시 끊지 않고, 정확한
  `EPalWeaponType::AssaultRifle(3)`가 Shooter에 돌아온 뒤에만 `Ride()`를 시작한다.
  빈 슬롯 복구도 generator 후보가 정확한 돌격소총일 때만 허용하며, 탑승 뒤
  외부 교체가 생겨도 무기 종류 검증 전에 조이 Shooter를 다시 활성화하지 않는다.
  미사일·알 수 없는 무기는 fail-closed로 거부한다. 사용자는 이 후보에서 실제
  기관총 발사를 확인했다.
- 같은 후보에서 헬기가 착륙한 뒤 오래 대기하는 현상은 `APPROACHING`이 전체
  무기 director를 중지하면서, 탑승 게이트가 요구하는 미사일 종료와 돌격소총
  복귀도 함께 중지시킨 교착이었다. 현재 후보는 접근 전에 이미 소유한 미사일
  4발 행동과 그 돌격소총 반환 트랜잭션만 100 ms 전환 루프에서 끝낸다. idle
  `EVALUATING` 상태에는 적용하지 않아 접근 중 새 미사일 행동은 시작하지 않으며,
  `BOARDING` 이후에는 종전대로 director를 완전히 중지한다.
- 14:22:14 실게임 action 이벤트에서 조이 피격 직후
  `BP_AIAction_BlowAway_C`가 `ActionsComp`에 들어와 기존 전투 행동을 약 0.42초
  중단한 사실을 확인했다. player controller나 Ride 소유권 손실이 아니며 기존
  movement 플래그와 component Tick 격리만으로는 직접 delegate가 넣는 행동을
  막지 못했다. 현재 후보는 stock `BP_AIADamageReaction_C:OnDamageReaction`의
  pre-hook에서 정확히 `MOUNTED`인 현재 조이만 판별하고, by-value 반응 구조체의
  blow/large-down/lean-back/stun과 blow velocity를 지운다. HP·50% 피해 계약,
  다른 Pal과 하차 상태는 건드리지 않고 전투 행동을 강제 종료하지도 않는다.
  훅 설치 실패는 모드 전체를 비활성화하지 않으며 상태 지표로 확인할 수 있다.
- 미사일 중 호출 뒤 남은 발사·소총 복귀·즉시 탑승, 연속 피격 중 이동·조준 유지,
  기관총 보존과 반복 하차·재탑승은 사용자 실게임 확인 대기다.

### P2: 탑승 프레임 페이싱 실게임 확인

- 20:45 후보의 네이티브 반복 액션, ride target 0.5초 제한, 조건부 카메라
  스냅샷, Blueprint 방향 계산은 유지한다. 사용자가 프레임 증상은 그대로라고
  확인했으므로 이 변경을 해결 근거로 취급하지 않는다.
- 관리자 권한 없는 WPR/PresentMon은 OS 접근 거부로 프레임타임 캡처가
  불가능했다. 대신 같은 실행에서 프로세스 CPU·스레드 CPU·메모리·페이지
  폴트·I/O·GPU를 이동 탑승/하차 이동/정지 탑승으로 비교했다.
- 이동 탑승은 34.0초 동안 페이지 폴트 약 4192/s, 하차 이동은 약 828/s였지만,
  정지 탑승도 약 1.14초 CPU 리듬을 유지했다. 정지 중 VisualProxy 위치는
  13.5초 동안 완전히 동일했고 GPU에는 대응 주기가 없었다. 월드 스트리밍과
  GPU 포화는 주원인에서 제외하며, 페이지 폴트는 별도의 메모리 압력 증폭
  요인으로 본다.
- game PAK에서 추출한 stock 애니메이션의 `SequenceLength`는
  `0.9666666388511658`, TargetFrameRate는 30이다. 이 루프를 정지한 21:17
  후보에서도 사용자가 끊김을 확인했으므로 길이의 근접성은 우연이었고,
  애니메이션 반복 경계 가설은 기각한다.
- 21:35 실제 정지 탑승 19.85초 표본의 1.116초 CPU 자기상관은 0.344였고,
  두 번째 실제 탑승 19.84초 표본도 같은 주기에서 0.253이었다. 실제 하차 뒤
  19.87초 표본은 같은 주기에서 0.076으로 감소했다. 하차 표본의 평균 CPU는
  오히려 더 높았으므로 단순 CPU 포화가 아니라 탑승 전용 반복 작업이다.
- 21:44 A/B는 애니메이션을 `PlayAnimation(..., true)`로 원복하고 탑승 중
  VisualProxy Actor Tick만 껐다. 사용자 체감상 끊김이 유지됐고 Runtime이
  탑승 actor의 Tick `false`를 직접 확인했으므로 이 가설도 기각한다.
- 21:54 과거 A/B 후보는 VisualProxy Actor Tick을 다시 켜고 탑승 중
  `HelicopterVisual:SetComponentTickEnabled(false)`만 적용한다. 하차와 복귀
  시에는 component Tick을 즉시 복구한다. 방향·기울기는 정상 갱신되지만
  프로펠러 정지는 허용된 진단 표시다.
- 해당 후보는 Lua 모의 테스트 38개, 헬기 서비스 단위 테스트, Lua 문법, 헬기 전용
  소스·설치본 검사가 통과했다. LogicMods `230C19...CF17E`, Native PAK
  `6453...295`, DLL `4401...49E`는 이전 정상 해시와 동일하고, 변경된
  `service.lua` `3FE1...FF62`만 로컬 설치했다.
- 실게임에서 같은 끊김이 남아 SkeletalMesh 평가 가설은 기각했고,
  component Tick은 정상으로 복구했다.
- 20 Hz 화면 캐던스 프로브를 추가해 정지 탑승 30초는 중복 2.003%,
  이동 탑승 25초는 1.603%였고 둘 다 최대 동일 화면 구간은 50 ms였다.
  이 프로브는 1초 전체 화면 정지는 부정하지만, 실제 present frametime이 아니므로
  짧은 프레임 스파이크는 정밀하게 측정하지 못한다. PresentMon과 WPR은
  현재 권한에서 모두 액세스 거부로 실행되지 않았다.
- 동일 세션의 시스템 가용 메모리는 약 1.04 GB였고,
  `Pages Input/sec` 최대 574.172, 게임 페이지 폴트 최대 2032.548/s였다.
  스와핑·메모리 압박은 이 PC에서 증상을 키우는 증폭 요인이다. 사용자가
  별도의 32 GB 메모리 PC에서도 같은 탑승 끊김을 확인했으므로 메모리 부족은
  탑승 전용 트리거가 아니며 주원인 가설에서 제외한다.
- 22:27에는 VisualProxy의 모든 시각 Tick을 정상 복구하고 일시적으로
  PartnerSkill 컴포넌트 Tick만 분리했다. 전용 월드의 정지·이동 각 30초
  화면 표본에서 최대 동일 구간은 역시 50 ms였지만, 사용자는 끊김을
  계속 체감했다. 실행 중 component Tick 속성을 독립적으로 읽지는 못했으므로
  이 가설은 약화됐지만 완전 기각으로 표시하지 않는다. 후보 코드는 제거했다.
- 사용자는 헬기 서비스 주기를 100 ms에서 250 ms로 낮춘 후보에서도 같은
  끊김을 확인했다. 따라서 헬기 서비스 반복 빈도 자체는 원인에서 제외하고,
  입력·수명 확인 주기를 원래 100 ms로 복구했다.
- `VOICE_INTERVAL_MS = 1000`인 일반 음성 관찰과 5초 watchdog 음성 표본을
  `MOUNTED` 동안 제거한 후보에서도 사용자가 같은 끊김을 확인했다. 음성
  UObject 관찰은 충분 원인이 아니므로 해당 변경과 전용 테스트를 제거하고
  원래 음성 동작을 복구했다.
- 사용자의 후속 기능 결정에 따라 한때 지역 발견·헬기 탑승 이벤트 전용으로
  축소했지만, 탑승 대사가 나오지 않는 회귀 때문에 07:50에 생산 설정의
  `voice_event_only`를 제거했다. 현재는 일반 1초 음성 관찰, 5초 watchdog 음성
  표본과 전체 게임플레이 음성 훅을 다시 사용한다. 이벤트 전용 구현 자체는
  진단용 선택지로 남아 있지만 0.5.2 생산본에서는 활성화하지 않는다.
- 과거 21:54 SkeletalMesh A/B는 `helicopter_visual`만 멈췄다. 실제 Native Ride
  소유자인 숨겨진 조이 `BP_NPC_GrassBoss`의 캐릭터 메쉬는 별도 컴포넌트이며,
  `SetActorHiddenInGame`과 `SetVisibleCharacterMesh(false)`만으로는 component Tick과
  포즈·애니메이션 평가가 중지되지 않는다.
- 숨겨진 조이 `GetMesh()` Tick 후보도 사용자가 같은 큰 끊김을 확인해 원인
  가설에서는 기각했다. 다만 화면에 보이지 않는 컴포넌트만 대상으로 하고
  하차 전 복구 순서가 입증돼 일반 부하 절감으로 현재 후보에 유지한다.
- 커스텀 `BP_ZoePartnerSkillParameterComponent` 자산은 `FuncMap`이 비어 있어
  Blueprint Tick 그래프가 없고, CDO도 `bStartWithTickEnabled=false`다. 탑승 중
  실제로 켜진 Tick만 네이티브 상태 작업이며, 모드는 timed effect/cooldown을
  사용하지 않고 `bIsExecuting=false`, 별도 toggle HUD 이벤트와 100 ms F 입력을
  직접 소유한다.
- 현재 누적 최적화는 PartnerSkill Tick을 탑승 확정 뒤에만 조건부로 중지한다.
  런타임 세대·Actor 세대·조이 주소·컴포넌트 주소가 모두 같은 lease만 복구하며,
  F toggle-off 이벤트와 `GetOffFromPal`, containment, finish, clear보다 먼저
  복구한다. 원래 꺼진 컴포넌트에는 lease를 만들지 않아 cleanup이 임의로 켜지
  않는다.
- stock 자산의 `BP_MonsterAIControllerBase` CDO는 `AIActionComponent`와
  `ActionsComp`를 같은 `PalAIActionComponent`로 연결하고 기본 행동 자동 실행을
  켠다. 실객체 `BP_MonsterAIController_Otomo`에는 가정했던
  `GetAIActionComponent()`가 없고 상속된 `ActionsComp` 속성만 있어, 이전 코드는
  실게임에서 매번 component 탐색에 실패했다. `BP_AIAction_OtomoDefault`는 적
  검색·가까운 공격 대상 선택·동료 기본 행동을 수행한다. 현재 후보는 controller
  전체가 아니라 이 `ActionsComp` Tick만 `Ride()` 성공 직후 같은 게임 스레드에서
  lease로 중지해 네이티브 Ride와 전투 행동의 이동 소유권 경합을 차단한다.
  동일 controller·component·Zoe·런타임/Actor 세대가 유지될 때만 하차 전에
  복구하며, 원래 비활성인 component는 절대 켜지 않는다. 실게임 결과 전까지
  원인 확정으로 취급하지 않는다.
- 보이는 VisualProxy Actor Tick, 헬기 SkeletalMesh·프로펠러 애니메이션과
  100 ms 입력/수명 주기는 기능·표현·응답성 영향 때문에 누적하지 않았다.
  기존 네이티브 반복 액션과 핫패스 반사 호출 감소는 유지한다.
- Lua 문법, 런타임 트랜잭션·음성·헬기 단위 테스트, Lua 모의 테스트 38개,
  소스·설치본 검사가 통과했다. 단위 테스트는 원래 꺼진 PartnerSkill Tick을
  절대 켜지 않는 것, toggle-off가 복구 상태를 보는 것, 두 컴포넌트가 모두
  `GetOffFromPal` 전에 복구되는 것에 더해 AI 행동 component의 동일한 lease
  규칙과 `SetActiveAI` 미사용을 검증한다. `service.lua`
  `FC1FB7...DC5D8A`, `runtime.lua` `B3B4CD...FFF4`, `voice/director.lua`
  `C5B9B6...6B808`이 소스·stage·설치본에서 일치하며 LogicMods
  `230C19...CF17E`, Native PAK `6453...295`, DLL `4401...49E`와 양쪽 활성
  항목 각각 1개는 정상 기준선과 동일하다.

### P4: 탑승 중 상호작용(줍기·조각상)과 지도 방향 (0.6.1 후보)

사용자 보고(2026-08-20): 탑승 중 (1) 지도의 플레이어 방향 표시가 틀리고,
(2) 아이템 획득이 안 되고, (3) 조각상(빠른이동) 상호작용이 안 된다.
셋 모두 일반 날탈에서는 정상이다.

- 08:04~08:07 세션 퍼포먼스 훅 스코프가 상호작용 결함의 계열을 실증했다:
  `PalInteractComponent:StartTriggerInteract` pre 훅이 도보 창(serial 2·5·9·
  10·11)에서는 각 1회씩 발화했지만 `MOUNTED` 창에서는 0회다. 지상 소환이
  PalLongPressObject 부재 때문에 Lua F-hold 어댑터를 요구했던 것과 같은
  계열로, 휴먼 파트너 탑승은 스톡 입력이 짧은 F 를 인터랙트로 전달하지
  않는다. 스톡 충돌 프리셋 해독상 후보 수집은 살아 있어야 한다
  (`InteractiveObject` 트리거는 Pawn·PlayerPawn 오브젝트를 Overlap 하고,
  라이더의 `RidingCharacter` 프리셋은 SystemVolume 채널 Overlap 을 유지).
- 0.6.1 후보의 탑승 인터랙트 어댑터: `MOUNTED` 100 ms 틱에서 짧은 탭
  (0.65초 미만, 같은 사이클에 네이티브 전달 무관찰, 열린 상호작용 없음,
  하차 hold 미소비)을 놓는 순간에만 캐시된 로컬 InteractComponent 로
  `StartTriggerInteract(Interact1)`+`EndTriggerInteract` 한 쌍을 재생한다.
  재진입 가드가 자체 디스패치를 네이티브 전달로 오인하지 않게 하고,
  네이티브가 전달한 사이클·hold 하차·열린 메뉴는 전부 무접촉 통과다.
  0.65초 hold 하차 계약과 지상 F-hold 소환 계약은 변경되지 않았다.
- 진단: 매 디스패치와 탑승 확정마다 후보 수(`InteractiveObjects`),
  `IsEnableInteract`, 플레이어·조이 캡슐 충돌 프로파일을 INFO 로 남긴다.
  실게임 탭 한 번으로 수집 결함(candidates=0, 충돌 프로파일 계열)과 전달
  결함(candidates>0)이 분리된다.
- 지도 방향: run14 이후 소스는 시각 프록시 메시 컴포넌트 월드 yaw 이며,
  BP 재해독으로 `HelicopterVisual` 월드 회전이 `MakeRotator(틸트 roll,
  틸트 pitch, 액터 yaw)` 를 3.2 interp 로 추종하고 액터 yaw 는 수평속도
  25 초과에서만 ControlRotation yaw 를 2.0 interp 로 추종함을 확인했다 —
  컴포넌트 월드 yaw = 화면의 기수 방향이고 메시 상대 오프셋은 없다.
- **0.6.1 실게임 판정(20:29~20:33, 탑승 4회)**: (1) 상호작용 —
  `helicopter_mounted_interact_baseline` 4회 전부 `candidates=0` +
  `interact_enabled=false`, 플레이어 캡슐은 스톡 `RidingCharacter`.
  즉 탑승 진입이 플레이어 `PalInteractComponent` 를 **플래그로 비활성**
  상태로 남기고, 그 비활성이 후보 수집(오버랩 등록)까지 막는다. 탭
  재생은 발화했지만(start_ok=true) 후보가 없어 무의미했다. 줍기·조각상·
  탑승 자동 수거가 모두 이 하나의 상류 결함으로 설명된다. (2) 지도 —
  기록한 시각 yaw 는 제어/기체 방향과 정확히 일치(-55 ≡ 305 = control)
  했고 폰 yaw 는 169/131/-50 으로 배회했는데 사용자 스크린샷의 화살표는
  폰 yaw 와 일치했다. 위젯 재해독으로 원인을 특정: **화살표 기록자는
  UpdateMapInfo 하나가 아니라 `SetPlayerStateMapInfo`(~2 Hz,
  GetPlayerInfoForMap 소비자)가 하나 더 있고**, 같은 SelectRotator(폰
  ActorRotation, MapInfo 회전, Is Local) 패턴으로 미훅 상태에서 즉시
  덮어썼다. run13 의 "편집 소비돼도 화살표 불변"도 이걸로 설명된다.
- **0.6.2 후보**: (1) `SetPlayerStateMapInfo` 에 동일한 pre 훅(파라미터
  회전 편집 + Is Local 플립)을 추가 등록하고, 부분 실패 재시도가
  duplicate_registration 을 성공으로 집계하게 했다. heading 프로브는 1초
  스로틀. (2) 탑승 확정 시 `InteractDisableFlags` 의 TMap 을 판독해
  true 로 걸린 이름만 정확히 `SetEnableInteractByFlagName(name, true)`
  로 해제하고, 그 이름들을 세션 목록에 담아 탭·0.5초 감시에서 같은
  이름이 재설정될 때만 다시 해제한다. 세션 중 새로 나타나는 이름(RMB
  조준 등)은 목록 밖이라 그대로 존중하며 하차 시 아무것도 복구하지
  않는다. 이름 있는 차단자가 없는데도 비활성이면 진입 시 1회만 기본
  슬롯(`SetEnableInteract(true)`)을 해제한다. 해제 전/후 플래그 문자열과
  결과가 `helicopter_mounted_interact_flags_cleared` 로 남는다.
- 남은 위험: 비활성 중 이미 트리거 안에 있던 오브젝트는 해제 후에도
  재진입 전까지 후보 등록이 안 될 수 있다(탑승 확정 시점 해제라 실제
  영향은 접근 순서상 제한적). 사용자의 "헬기가 너무 커서" 가설은 이번
  판정으로는 판별 불가 — 해제 후에도 조각상 옆에서 `candidates=0` 이
  계속되면 그때 수집(거리·트리거 반경) 계열로 이동한다.
- **0.6.2 실게임 판정(20:52~21:02, 탑승 9회)**: (1) 플래그 해제 유효 —
  차단자는 바닐라 **`Default` 슬롯**(탑승 시작 시 스톡이 이름 없는
  `SetEnableInteract(false)` 로 걸고, 바닐라 라이드 흐름만 되풀어 줌)
  이었고, 9회 전부 해제 후 `interact_enabled=true`. `PlayerRadialMenu`
  는 원래 false 로 무접촉. (2) 그러나 `candidates=0` 지속 — 프롬프트
  부재의 직접 원인은 이제 후보 등록 하나로 좁혀졌다. (3) 지도 이중
  훅은 발화·소비 모두 정상(기록값=기체 시각 방향). 사용자 판정
  "맞을 때도 있고 아닐 때도 있다"의 정체는 시각 소스 자체의 의미론 —
  기체는 수평속도 25 초과에서만 2.0/3.2 이중 interp 로 카메라를 늦게
  쫓고 호버링에서는 마지막 이동 방향에 동결된다. 바닐라 날탈은 정지
  중에도 탈것이 카메라로 돌아서 화살표가 항상 카메라를 따른다.
- **0.6.3 후보**: (1) 지도 기록 소스를 ControlRotation yaw 우선으로
  교체(시각→프록시 순 폴백). run14 의 ControlRotation 기각은 당시 미훅
  `SetPlayerStateMapInfo` 가 폰 회전으로 화살표를 덮어쓰던 시기의 오염된
  판정이므로 무효로 처리한다(현재는 기록값이 그대로 그려짐이 프로브로
  실증됨). (2) 탭 시점에 플레이어·조이 캡슐의 `GetOverlappingComponents`
  센서스(전체/Interact 클래스 수·첫 항목 이름)와
  `PalUtility.FindRiderByRidingActor(조이)` 역방향 라이더 해석 결과
  (player/nil/other)를 기준선·디스패치 로그에 남긴다 — 물리 오버랩
  부재(고도·트리거 반경 계열)와 등록 실패(라이더 해석 계열)를 다음
  실행 한 번으로 가른다. "탑승 인식 자체가 안 되는 것 아니냐"는 사용자
  가설의 직접 검증 지표다. (3) 병행 세션의 회피 전멸·수납 몽타주·살보
  조준 수정(5641ba2)과 같은 트리에서 통합 빌드했다.
- 같은 세션 08:07 에 소환 4연속 `boarding_clearance_unavailable` 실패가
  기록됐다. 이번 후보 범위 밖이며 별도 조사 대상으로 남긴다.
- 검증: Lua 모의 테스트 39개, 헬기 서비스 테스트(탑승 인터랙트 6건 +
  플래그 해제 규칙 + 이중 지도 훅 등록, finish-details 훅 수 7 갱신),
  source-only·설치본 릴리스 검사 통과. LogicMods `7F315C...`, Native PAK
  `6453B0...`, DLL `4537B0...` 은 0.6.0 과 동일하고 변경 파일은
  `service.lua` `71DE63...` 와 버전 메타뿐이다. 실게임 확인 대기:
  탑승 중 조각상 F·아이템 줍기·드랍 위 통과 자동 수거·지도 방향
  (탑승 중 지도 열기), `helicopter_mounted_interact_flags_cleared` 의
  플래그 이름 확인, 기존 보호 기준(hold 하차·기관총·소환/하차/재소환).

### P3: 탑승 피해 50% 실게임 확인

- 탑승 중에는 일반 20% 확률 회피·구르기·수류탄 경로를 실행하지 않는다.
- 네이티브 브리지가 모든 탑승 피격의 `DamageInfo`를 50%로 줄이고, 브리지가
  없을 때만 `AdditionalEnemyReceiveDamageRate = 0.50`이 같은 계약을 담당한다.
- 두 경로는 한 세션에서 중첩되지 않으며 무적 플래그나 사후 HP 환불은 없다.
- Lua 5.4 문법, 전체 단위 테스트, 네이티브 Release 빌드, 소스·설치 릴리스
  검사는 통과했다. 실제 적 공격으로 조이 HP가 감소하는지는 사용자 확인
  대기다.

## 실패 경로와 재시도 조건

### 전용 RideMarker + 두 번째 Shooter + PalUniqueRideWeaponBase 전체 경로

관찰된 회귀:

- 기관총이 한 발 뒤 멈춤
- 음영 처리된 0초 UI 재발
- 하차 후 재소환 또는 재탑승 실패
- 탑승 직후 자동 하차
- 하차 중 `EXCEPTION_ACCESS_VIOLATION` 주소 `0x178`
- 조이 일반 무기 또는 미사일이 사라지거나 방향이 오염됨

현재 릴리스 검사는 `BP_ZSFZoeUniqueRideWeapon_C`, 전용 RideShooter,
수동 `SetupUniqueWeapon` 경로를 퇴역 경로로 금지한다. 이 실험을 폴더 단위로
복구하거나 통째로 다시 적용하지 않는다. 재검토하려면 현재 게임 빌드의
stock 일렉판다에서 마커, Shooter, 무기, GetOff의 정확한 소유·파괴 순서를
입증하고, 현재 정상 데이터의 해시를 유지한 별도 후보에서 한 경계씩
검증해야 한다.

### stock `WBP_Map_IconPlayer` 패키지 교체

관찰된 결과:

- 게임 부팅 중 `AsyncLoading.cpp` 1395
- `WBP_Map_IconPlayer Package_LoadSummary has zero prerequisites, but has not been queued`

stock 지도 UI 패키지를 PAK으로 교체하지 않는다. 지도 방향은 런타임의 로컬
위젯 인스턴스만 갱신하거나, 안전한 접근 근거가 없으면 해당 보정을 생략한다.

### 기타 금지 경로

- 작업 폴더 또는 릴리스 전체 롤백/덮어쓰기
- 보관된 구형 DLL로 현재 DLL 교체
- `PushChildAction`, `StaticConstructObject` 무기 교체
- 장착 무기에 대한 직접 `ShootBullet`·`OnPullTrigger`·반복 Lua 발사
  (2026-08-19 주석: 이 금지는 장착 무기 트리거를 Lua 가 대신 당기던 실패
  경로에 대한 것이다. E1' 이후의 미사일은 헬기 보너스 로켓과 같은
  `BP_PalBulletCreator.SpawnBullet` 비장착 직접 생성 경로를 쓰며, 이는
  실증된 허용 경로다)
- `TerminateCurrentActionByClass`로 전투 액션 강제 종료
- 별도 Character `EnableInput` 헬기
- PalWeaponBase 파생 BP를 비장착 소품 액터로 스폰 (2026-08-19 22:44 첫 살보 무장 AV 크래시; 재시도는 에디터에서 Actor 파생 전용 소품 BP를 만든 뒤에만)
- 실패했던 직접 피해 훅 경로
- 실제 Player/Zoe ActorRotation을 지도·사격 보정에 사용

## 변경 절차

1. 수정 전 현재 소스, 릴리스, 설치본의 대상 파일 해시를 기록한다.
2. 원인과 직접 관계있는 파일만 수정한다. 정상 UI·소환·사격·하차 경로를
   함께 교체하지 않는다.
3. 정상 UI·PalSchema·미사일 자산·DLL을 변경하지 않았다면 이전과 해시가
   같은지 검사한다.
4. 단위 테스트는 코드 문자열 존재만 확인하지 말고 상태 전환과 소유권
   조건을 검증한다.
5. 게임 프로세스가 실행 중이면 빌드, PAK 교체, Lua 재로드를 하지 않는다.
6. 게임 종료 뒤 문법, 전체 테스트, 릴리스 검사, PAK 목록과 설치본 해시를
   확인한 다음에만 로컬 설치한다.
7. 실패 후보를 되돌릴 때 저장소 전체나 릴리스 폴더를 복사하지 않는다.
   해당 후보에서 바꾼 정확한 파일과 변경 덩어리만 되돌린다.
8. 각 실게임 결과를 아래 기록에 추가하고 Knowledge 카드도 갱신한다.

## 실게임 회귀 순서

사용자가 새 후보를 테스트할 때 한 번의 실행에서 가능한 범위만 확인한다.

1. UI와 버전 표시
2. 첫 소환과 탑승 유지. 현재 후보에서 프로펠러·방향·기울기는 모두
   정상 갱신되어야 한다.
3. 정지 탑승 30초와 이동·카메라 회전 30초 동안 약 1초 주기 끊김 확인
4. RMB 연사 중에도 같은 프레임 페이싱 확인
5. LMB/E/C 네이티브 스킬 입력. 현재 AI 행동 component 후보에서 특히 필수
6. 하차 시 크래시·플레이어 가시성·조이 일반 모드
7. 하차 직후 조이의 네 방향 일반 사격/미사일 방향
8. 재소환과 두 번째 탑승·하차
9. 조이가 전투 중일 때 소환, 10초 유지, 조작·속도·SP 표시
10. 미사일 4발과 회피·수류탄
11. 탑승 중 같은 적 공격을 받아 조이 HP가 고정 50% 비율로 감소하는지 확인
12. 탑승 후 조준·기관총 연사를 반복하고 무기 전환도 해본 뒤, 플레이어 총이
    대신 발사되지 않는지와 하차 후 플레이어 총이 즉시 정상화되는지 확인

## 실행 기록

| 시각 | 후보 | 결과 |
|---|---|---|
| 2026-08-15 | `service.lua` `7F86...1431` | UI·Ride가 현재 실행에서 유지됨. 전투 직후 조작/SP는 일시 불안정 뒤 정상화. 하차 후 투사체 방향 오염은 여전히 재현됨. |
| 2026-08-15 18:08 | `service.lua` `9B79...B962` | 실증상 주입 테스트, 전체 Lua 검사, 소스/설치 릴리스 검사 통과. 0.4.1 로컬 설치 완료. 하차 후 투사체 방향은 플레이어 확인 대기. |
| 2026-08-15 18:35 | `service.lua` `43CB...C4A`, DLL `5AB8...9972` | 사용자가 이전 방향·탑승·SP 결함 해결을 확인. 탑승 피해를 회피 없는 고정 30%에서 50%로 변경. 전체 검사와 로컬 설치 통과, 실게임 피해 확인 대기. |
| 2026-08-15 19:12 | LogicMods `D827...8538`, ZIP `8F80...BE3` | 보이스 14개와 이벤트 연결 추가. 전체 Lua 모의 테스트 37개, 보이스·워밍업 단위 테스트, 전용 릴리스 및 설치본 해시 검사 통과. 사용자가 실게임 테스트 예정. |
| 2026-08-15 19:24 | `조이 강화 모드` 0.5.0, ZIP `1AA5...6D6B` | 표시 이름과 버전을 갱신하고 도보 회피 20%, 회피 피해 숫자 억제, 새 조이 음성을 포함한 Workshop 패키지 생성. 회피 정책·통합 테스트와 헬리콥터 소스 릴리스 검사 통과. |
| 2026-08-15 20:45 | `service.lua` `2474...74C0`, LogicMods `230C...F17E`, ZIP `69BB...9657` | 탑승 100ms one-shot 콜백 누적을 네이티브 반복 액션 하나로 교체하고 카메라·입력·회전 반사 호출을 핫패스에서 제거. VisualProxy가 이동 중 ControlRotation yaw를 직접 추종하도록 변경. Blueprint 검증 14개, Lua 모의 테스트 38개, 직전 PAK 대비 VisualProxy 2개만 변경됨을 확인했고 소스·설치 릴리스 검사 통과. 활성 설치 완료, 실게임 프레임 확인 대기. |
| 2026-08-15 21:05 | 20:45 후보 실게임 | 사용자가 프레임 끊김 개선 없음 확인. 이동 탑승/하차 이동/정지 탑승 성능 표본을 비교해 GPU·이동 스트리밍·Lua one-shot을 주원인에서 제외. 정지 탑승 약 1.14초 CPU 리듬과 0.9667초 stock 헬기 애니메이션 반복의 일치를 확인. 검사 후 PID 16156의 정확한 Palworld 실행 경로만 강제 종료하고 잔여 프로세스 없음 확인. |
| 2026-08-15 21:17 | `service.lua` `D96E...767D`, ZIP `3860...8AB` | stock 애니메이션을 첫 포즈에 정지해 0.9667초 반복 경계만 제거한 A/B 후보. Lua 모의 테스트 38개와 헬기 소스·설치 검사가 통과했고 PAK/DLL 해시는 유지됨. 로컬 설치 완료, 사용자 실게임 확인 대기. |
| 2026-08-15 21:26 | 활성 설정 회귀 복구 | 사용자가 모드 자체가 비활성으로 표시됨을 확인. 최신 UE4SS 로그에는 Lua·PalSchema·Blueprint가 모두 정상 로드됐지만 `PalModSettings.ini`에서 `ActiveModList=ZoeSupportFire`만 배포 스크립트에 의해 제거된 상태였다. 항목을 정확히 1개로 복구하고 배포 스크립트가 이를 보존하도록 수정했다. 같은 A/B 후보를 다시 배포한 뒤 게임 활성 목록과 UE4SS 목록에 각각 정확히 1개가 유지됐고, 전체 설치 검사는 LogicMods `230C...F17E`, Native PAK `6453...295`로 통과했다. 게임은 종료 상태를 유지했다. |
| 2026-08-15 21:39 | 21:17 애니메이션 정지 후보 실게임 | 사용자가 끊김을 계속 체감했다. 화면과 Runtime으로 실제 탑승·하차를 확인하고 이동 탑승 29.84초, 정지 탑승 19.85초와 19.84초, 실제 하차 19.87초를 기록했다. 정지 탑승 두 표본은 약 1.116초 CPU 리듬을 반복했지만 하차 표본에서는 같은 주기 상관이 크게 줄었다. 애니메이션 루프 가설을 기각하고, 정확한 Palworld PID 65720을 강제 종료한 뒤 일치 프로세스 0개와 Runtime 오프라인을 확인했다. |
| 2026-08-15 21:44 | `service.lua` `3B2B...B973`, ZIP `AF80...F096` | stock 반복 애니메이션을 복구하고 탑승 중 VisualProxy Blueprint Actor Tick만 정지한 A/B 후보. Lua 모의 테스트 38개, 헬기 단위 테스트, 소스·설치 릴리스 검사가 통과했다. 활성 목록은 정확히 1개를 유지했고 PAK/DLL 해시는 변경되지 않았다. 로컬 설치 완료, 사용자 실게임 확인 대기. |
| 2026-08-15 21:50 | 21:44 Actor Tick 후보 실게임 | 사용자가 끊김이 그대로라고 확인. Runtime 화면으로 실제 헬기 탑승을 확인했고 `BP_ZSFHelicopterVisualProxy_C`의 Actor Tick이 실제 `false`였다. 후보 미적용 가능성을 제외하고 Blueprint Actor Tick 가설을 기각했다. 정확한 Palworld PID 19644를 강제 종료한 뒤 일치 프로세스 0개를 확인했다. |
| 2026-08-15 21:54 | `service.lua` `3FE1...FF62`, ZIP `CFFF...DD09` | Actor Tick과 방향·기울기를 복구하고 탑승 중 SkeletalMesh component Tick만 정지한 A/B 후보. Lua 모의 테스트 38개, 헬기 단위 테스트, 소스·설치 릴리스 검사가 통과했다. 활성 목록은 양쪽에 정확히 1개이며 PAK/DLL 해시는 변경되지 않았다. 로컬 설치 완료, 사용자 실게임 확인 대기. |
| 2026-08-15 22:16 | 21:54 SkeletalMesh Tick 후보 실게임 | 헬기 탑승을 Runtime으로 확인하고 정지 30초·이동 25초 20 Hz 화면 캐던스를 수집했다. 둘 다 최대 동일 화면 구간은 50 ms였지만 사용자는 끊김을 계속 체감했다. 가용 메모리 약 1.04 GB, `Pages Input/sec` 최대 574.172, 게임 페이지 폴트 최대 2032.548/s로 메모리 압박을 증폭 요인으로 확인했다. PresentMon·WPR은 권한 거부로 실행 불가. 정확한 PID 67260을 강제 종료한 뒤 잔여 0개를 확인했다. |
| 2026-08-15 22:30 | `service.lua` `921B...16EF`, ZIP `6C75...594` | VisualProxy Actor·SkeletalMesh Tick을 복구하고 탑승 중 PartnerSkill component Tick만 정지하는 A/B를 전용 월드 `조이 vs 릴린 모드 테스트`에서 실행했다. 정지·이동 각 30초 화면 표본의 최대 동일 구간은 50 ms였고 프로펠러 표시도 복구됐지만, 사용자는 끊김을 계속 체감했다. 실행 중 component 속성을 직접 읽지 못해 가설은 약화로만 표시하고 변경은 제거했다. 게임은 이후 이미 종료된 상태였고 정확 경로 일치 프로세스 0개를 확인했다. |
| 2026-08-15 22:39 | `service.lua` `8A07...A845D`, ZIP `D817...E528` | 모든 시각·PartnerSkill 컴포넌트 Tick을 정상 복구하고, 네이티브 Ride가 이동·시각을 소유하는 동안 Lua 서비스 감시 주기만 100 ms에서 250 ms로 낮춘 A/B 후보. 반복 반사 조회·할당 압력을 60% 줄인다. Lua 모의 테스트 38개, 헬기 단위 테스트, 소스·설치본 검사가 통과했고 PAK/DLL 기준선을 유지한 채 로컬 설치했다. 게임 프로세스는 0개이며 플레이어 실게임 비교 대기. |
| 2026-08-15 22:59 | 22:39 감시 주기 후보 실게임 | 사용자가 같은 렉이 계속된다고 확인했다. 4 Hz 감시 주기 가설을 기각하고 헬기 서비스 주기를 100 ms로 복구했다. 게임은 사용자 확인 뒤 이미 종료됐고 Runtime 오프라인·게임 프로세스 0개를 확인했다. |
| 2026-08-15 23:08 | `service.lua` `FDDFF...2197`, `runtime.lua` `E60E...0730`, `voice/director.lua` `436F...13FD`, ZIP `3BAC...5E30` | 증상과 정확히 일치하는 별도 1000 ms 음성 관찰 루프를 발견했다. Native Ride가 조이를 파티 슬롯에서 제거해도 `MOUNTED` 특례가 매초 UObject·전투·HP·플레이어 위치·회전 관찰을 계속하고 있었다. 현재 후보는 탑승 중 일반 음성 폴링과 watchdog 음성 표본만 중지하고 탑승·지역·게임플레이 이벤트 음성은 즉시 한 번 실행한다. Lua 문법, 런타임·음성·헬기 단위 테스트, 모의 테스트 38개, 소스·설치본 검사와 세 파일 설치 해시 일치가 통과했다. PAK/DLL은 정상 기준선 그대로이며 게임 프로세스 0개, 플레이어 실게임 확인 대기. |
| 2026-08-15 23:23 | 23:08 음성 폴링 후보 실게임 | 사용자가 끊김이 똑같다고 확인했다. 정확한 1초 주기의 음성 루프도 주원인에서 제외하고, 이벤트 전용 변경과 테스트를 정확히 원복해 기존 음성 동작을 복구했다. 게임은 이미 종료 상태이며 Runtime 오프라인을 확인했다. |
| 2026-08-15 23:27 | `service.lua` `C95C2...C060F`, `runtime.lua` `05540...CDE0E`, `voice/director.lua` `40172...E504`, ZIP `C3FC...CED3` | 이전 SkeletalMesh 후보가 보이는 헬기 외형만 멈췄고 숨겨진 조이 본체 메쉬는 계속 평가된다는 별도 경계를 확인했다. 현재 후보는 탑승 확정 뒤 조이 `GetMesh()` component Tick만 중지하고 stock `GetOffFromPal` 전에 원래 상태를 복구한다. Lua 문법, 런타임·음성·헬기 단위 테스트, 모의 테스트 38개, 소스 패키징·배포·설치본 검사가 통과했고 세 파일의 소스·stage·설치 해시가 일치한다. 양쪽 활성 항목은 각각 1개, 게임 프로세스는 0개이며 플레이어 실게임 확인 대기. |
| 2026-08-15 23:33 | 23:27 숨겨진 조이 Mesh Tick 후보 실게임 | 사용자가 끊김이 그대로라고 확인해 숨겨진 조이 Mesh Tick을 주원인 후보에서 제외했다. 다만 탑승 중 화면에도 쓰이지 않는 Mesh만 원래 활성 상태였을 때 임시 중지하고, 하차 처리 전에 같은 인스턴스에 한해 복구하는 경계는 기능 영향이 낮은 부하 절감으로 유지했다. |
| 2026-08-15 23:40 | `service.lua` `49534...A4AFC`, ZIP `92CDF...34C`, LogicMods `230C...F17E`, Native PAK `6453...EE295`, DLL `4401...649E` | 사용자 재평가에 따라 PartnerSkill component Tick 격리를 누적 저부하 후보로 다시 적용했다. 자산 덤프에서 해당 Blueprint에는 Event Tick/Blueprint 함수가 없고 CDO의 `PrimaryComponentTick.bStartWithTickEnabled=false`임을 확인했다. 구현은 실객체 Tick이 실제 활성일 때만 탑승 확정 뒤 중지하며, UI toggle-off와 stock `GetOffFromPal` 전에 동일 component·Zoe·세대가 유지될 때만 원상복구한다. 원래 비활성인 객체는 켜지 않는다. 보이는 VisualProxy Actor Tick, 헬기 SkeletalMesh/프로펠러, 100 ms 입력·생존 감시, 기존 음성 동작은 유지했다. Lua 문법과 관련 단위 테스트, 모의 테스트 38개, 소스·stage·설치본 검사 및 활성 항목 각 1개를 확인했고 게임 프로세스는 0개다. 실게임 성능과 F 하차·재소환·RMB 회귀 확인 대기. |
| 2026-08-16 사용자 비교 | 23:40 누적 저부하 후보 및 별도 32 GB PC | 사용자는 PartnerSkill Tick 격리가 강도를 약간 줄인 듯하나 큰 탑승 끊김은 동일하다고 확인했다. 또한 별도의 32 GB 메모리 PC에서도 증상이 같다고 확인해 메모리 부족을 주원인에서 제외했다. 숨겨진 Zoe Mesh와 조건부 PartnerSkill Tick 격리는 기능 영향이 낮은 누적 부하 절감으로 유지한다. |
| 2026-08-16 00:10 | `service.lua` `FC1FB...DC5D8A`, `runtime.lua` `D889E...F8470A5`, `voice/director.lua` `C5B9B...6B808`, ZIP `31225...7BDE9` | stock `BP_MonsterAIControllerBase`와 `BP_AIAction_OtomoDefault`에서 조이 controller가 소유한 `PalAIActionComponent`와 기본 동료 행동 트리를 확인했다. 탑승 확정 중 이 component Tick만 조건부로 중지하고 toggle-off 및 stock `GetOffFromPal` 전에 정확한 동일 인스턴스만 복구하는 진단 후보를 설치했다. controller 전체 비활성화와 `SetActiveAI`는 사용하지 않는다. 음성은 사용자 결정에 따라 지역 발견·헬기 탑승 이벤트만 남겼다. Lua 문법, 관련 단위 테스트, 모의 테스트 38개, 소스·stage·설치본 검사와 해시 일치가 통과했고 Logic/Native PAK 및 DLL은 기준선을 유지한다. 실게임 프레임과 LMB/E/C·RMB·F 하차·재소환 확인 대기. |
| 2026-08-16 00:32 | Workshop `3774098973` 덮어쓰기 진단 및 복구 | 00:27 Steam 설치가 실제 UE4SS `NativeMods`의 공개본 Lua 8개와 활성 Logic PAK을 `Release/ZoeSupportFire-0.5.0-Workshop`과 정확히 같은 파일로 덮었으며 Lua·PalSchema `.bak`도 만들었다. 최신 로그의 낚시·포획 훅으로 이전 음성 코드 실행까지 확인했으므로 해당 실행은 00:10 후보 테스트에서 제외한다. 사용자 구독 해제 뒤 Workshop 콘텐츠와 manifest 항목이 모두 0개인 것을 확인하고 현재 테스트 릴리스를 재배포했다. 오래된 `.bak` 37개는 `Archive/runtime-backups/20260816-003123-2c65b59b-local-full-check-deploy`로 이동 보존했다. 설치 릴리스 검사 통과, 활성 목록 각 1개, 잔여 `.bak` 0개, 게임 프로세스 0개다. |
| 2026-08-16 07:34 | 0.5.2, `runtime.lua` `B3B4...FFF4`, ZIP `4386...DD71` | 탑승 중 반복 파티 복구 스캔 차단으로 사용자가 끊김 해결을 확인한 코드를 0.5.2로 패키징했다. 사용자 수정 853×480 썸네일을 반영했으며 Lua 회귀 테스트 25개, 소스·설치 릴리스 검사, ZIP 44개 파일·금지 파일 0개와 설치 해시 일치를 확인했다. Workshop 항목은 미게시 상태이고 로컬 설치만 완료했다. |
| 2026-08-16 07:50 | 0.5.2 음성 복구, `main.lua` `AB2242...8CCE3`, ZIP `144CFB...DC5E` | 헬기 탑승 대사가 나오지 않는 이벤트 전용 음성 구성을 철회하고 0.5.0 전체 음성 관찰·게임플레이 훅을 생산 설정에서 복구했다. 음성 director와 헬기 서비스는 변경하지 않았고 탑승 중 전체 파티 스캔 우회도 유지한다. Lua 모의 테스트 38개, 음성·런타임·헬기 단위 검사, 소스·설치 릴리스 검사와 44파일 Workshop 재패키징을 통과했으며 로컬 설치를 갱신했다. |
| 2026-08-16 08:07 | 0.5.2 플레이어 무기 차단 복구, `service.lua` `5F95B6...20AAB`, ZIP `0433B3...D1179` | 플레이어 사격 차단을 주소별 다중 Shooter lease로 교체하고 0.5초 idempotent 재적용을 추가했다. 조이 Shooter·무기 컨텍스트도 주기적으로 재검증하며 영구 exhausted 상태를 제거했다. 플래그 초기화·플레이어 Shooter 교체·조이 Shooter/무기 교체·장기 실패 후 회복·하차 전체 해제 테스트, Lua 모의 테스트 38개와 소스·설치 릴리스 검사를 통과했다. PAK·DLL·프레임 끊김 해결용 파티 스캔 우회는 변경하지 않았고 로컬 설치를 갱신했다. |
| 2026-08-16 08:25 | Workshop 재덮어쓰기 후 0.5.2 재배포 | 사용자가 Workshop 재덮어쓰기를 확인하고 구독을 해제했다. Workshop 콘텐츠 `3774098973` 경로가 없고 manifest 참조가 0개인 상태에서 현재 0.5.2 stage를 Win64Mods·NativeMods·활성 Logic/Native PAK·PalSchema에 다시 배포했다. `service.lua`의 소스·stage·두 설치본 해시 `5F95B6...20AAB`가 일치하고 설치 릴리스 검사가 통과했으며 게임 프로세스는 0개다. 배포 전 설치본 94개 파일은 `Archive/runtime-backups/20260816-082519-5a398772-local-full-check-deploy`에 보존했다. |
| 2026-08-16 12:32 | 전투 중 반복 재탑승 조작권 경합 수정, `service.lua` `391442...C3DA9`, ZIP `38254B...BF43A` | 여섯 번째 탑승 직전 `PalAIActionCombat_Standard`가 시작됐고 탑승 확정 뒤에도 `helicopter_zoe_ai_action_tick_active`였던 실게임 로그를 확보했다. 원인은 존재하지 않는 `GetAIActionComponent()`만 조회해 실제 `ActionsComp` Tick lease가 한 번도 적용되지 않은 것이었다. 현재 실객체 속성 및 class fallback으로 component를 찾고 `Ride()` 성공 직후 다음 Tick 전 중지하며, 모든 하차·실패 경로에서 동일 객체의 원래 상태를 복구한다. 플레이어 Shooter 다중 lease와 0.5초 무기 차단 갱신은 유지했다. 헬기 단위 테스트, Lua 모의 테스트 38개, 0.5.2 패키징, 소스·stage·양쪽 설치본 해시 및 전체 설치 검사가 통과했다. PAK·DLL·파티 스캔 우회는 변경하지 않았고 게임 PID 24868은 증거 수집 후 강제 종료했다. |
| 2026-08-16 12:38 | 12:32 AI Action one-shot 후보 실게임 실패 | 사용자가 전투 중 재탑승 뒤 헬기 조작을 다시 잃고 사망했다. 사망 직후 Runtime은 헬기 프록시 `FlightMode=2`와 유효한 조이 Actor를 계속 관찰했으나 생산 설정의 `log_level=OFF` 때문에 `ActionsComp`가 탑승 도중 다시 활성화됐는지와 플레이어 컨트롤 객체가 바뀐 정확한 순간은 기록되지 않았다. 따라서 `ActionsComp`를 한 번 찾지 못한 문제는 실제 결함이었지만, 한 번만 끄고 Lua 스냅샷 존재만 신뢰한 수정은 충분하지 않은 것으로 판정한다. |
| 2026-08-16 12:56 | 재활성화 방지 및 무기 갱신 분리 후보, `service.lua` `D7E9E1...C23839`, ZIP `B2B304...B1D57D` | 캐시된 `ActionsComp` Tick을 100 ms 서비스 틱마다 실제로 읽고 다시 켜졌으면 즉시 중지하며, 0.5초마다 조이 controller/component 주소도 재확인해 교체된 정확한 객체로 lease를 이전한다. 원래 Tick이 꺼져 있던 component는 false 기준선을 기록해 하차 시 절대 켜지지 않는다. 플레이어 무기 결함 수정은 주소별 Shooter 차단만 0.5초 갱신하고, 준비가 끝난 조이 Shooter·기관총·`ShooterStateLease`는 더 이상 같은 주기로 반복 교체하지 않도록 분리했다. PlayerController의 rider/control-pal/low-body/pawn 주소와 marker·조이 controller는 캐시 객체에서만 0.5초 change-only 진단한다. AI 재활성화·controller 교체·원복 및 player-only guard 단위 테스트, 헬기 테스트와 Lua 모의 테스트 38개, 전체 Lua 문법 66개, 소스·설치 릴리스 검사를 통과했다. 배포 ZIP은 `log_level=OFF`이고 로컬 실게임 설치만 같은 코드에 change-only INFO를 켰으며 양쪽 `service.lua` 해시가 일치한다. Workshop 구독 콘텐츠 0개, 게임 프로세스 0개에서 배포했고 백업은 `20260816-125817-be90cd4e-local-full-check-deploy`다. 실게임 재탑승 확인 대기다. |
| 2026-08-16 13:15 | 12:56 후보 실게임 피격·재탑승 진단 | 첫 탑승에서 연속 피격 직후 Native Ride가 실제로 끊겼다. 마지막 재탑승에서는 player controller/control-pal/rider/marker와 조이 controller 주소가 유지되고 `ActionsComp` 재활성화도 없었지만, 탑승 0.69초 전 시작된 `BP_NPCActionStep_Right`가 Ride 뒤까지 남았다. 이동은 액션 종료 뒤 돌아왔고, 동시에 조이 Shooter의 장착 무기 참조가 없어 `combat_ready=false`와 저빈도 재시도가 지속돼 기관총은 복구되지 않았다. 조작권 탈취 가설을 기각하고 캐릭터 액션 잔존과 무기 참조 공백을 독립 원인으로 분리했다. |
| 2026-08-16 13:46 | 피격·재탑승 복구 후보, `service.lua` `F7C1BC...885A60`, `dodge_counter.lua` `EE1A0A...1884E6`, ZIP `C0B843...5FA0F` | 헬기 시작 시 현재/지연 회피를 종료하고 세션 중 새 회피 액션을 차단하며 Ride 직전 캐릭터 `ActionComponent`가 비었는지 검증한다. 탑승 동안 모드 전용 movement key로 blow/lean 반응과 large-down을 제한하고 GetOff 전에 정확히 복구한다. 비어 있는 `GetHasWeapon()`은 기존 `WeaponGenerator.WeaponActorBP`를 최대 1초 간격으로 다시 장착하고, player 차단과 Zoe 무기 컨텍스트는 중복 호출 없이 0.5초마다 갱신한다. 액션 정리·피격 반응 lease·무기 복구·Shooter 기준선 복구 테스트, 헬기/회피/음성/lease 통합 테스트, Lua 66개 문법, 0.5.2 빌드·소스/설치 릴리스 검사가 통과했다. 소스·stage·Win64Mods·NativeMods의 service 해시가 일치하며 PAK/DLL은 기존 기준선을 유지한다. 게임 프로세스 0개에서 로컬 배포했고 백업은 `20260816-134553-b5a49d33-local-full-check-deploy`다. 실게임 확인 대기다. |
| 2026-08-16 14:14 | 미사일을 기관총으로 잘못 고정한 회귀 수정, `service.lua` `94F0AA...112DE`, ZIP `7299D7...09249` | 사용자가 미사일 행동 중 탑승 뒤 직접 내린 사격 명령이 계속 로켓으로 실행되고 기관총은 발사되지 않는다고 정정했다. 13:46 후보가 비어 있는 Shooter를 복구할 때 generator의 현재 `WeaponActorBP`를 무기 종류 확인 없이 연결해, 진행 중인 미사일 런처를 Ride 기관총 컨텍스트로 고정한 것이 원인이었다. 접근 중에는 기존 미사일 행동과 소총 복귀를 허용하고, 정확한 AssaultRifle만 탑승 게이트·빈 슬롯 복구·탑승 전투 컨텍스트를 통과하게 변경했다. 탑승 뒤 wrong-type 무기는 Shooter를 다시 열기 전에 거부한다. 미사일/소총 게이트와 탑승 후 외부 교체 회귀 테스트, 헬기·회피·음성·Shooter lease·전체 Lua 모의 테스트, Lua 66개 문법, 0.5.2 빌드 및 소스/설치 헬기 릴리스 검사가 통과했다. Logic/Native PAK과 DLL은 기존 해시를 유지하며 양쪽 설치본 service 해시는 source/stage와 일치한다. 게임 프로세스 0개에서 배포했고 백업은 `20260816-141339-89bbad1b-local-full-check-deploy`다. 실게임 확인 대기다. |
| 2026-08-16 14:45 | 착륙 대기 교착·피격 BlowAway 차단 후보, `service.lua` `B3BEFD...F9EC84`, `runtime.lua` `1A479F...4FC8D5`, ZIP `7CDAD0...B0BD28` | 사용자가 14:14 후보에서 기관총 발사를 확인했다. 착륙 대기는 `APPROACHING`이 이미 진행 중인 미사일→소총 반환까지 중지한 교착으로 특정해 접근 전에 시작된 정확한 무기 트랜잭션만 완료하도록 좁게 다시 깨웠다. 14:22 실게임 이벤트에서 피격마다 `BP_AIAction_BlowAway_C`가 조이 `ActionsComp`에 약 0.42초 들어오는 것을 확인해, 탑승 중 정확한 조이의 `OnDamageReaction` 반응 구조체만 pre-hook으로 무력화했다. 행동 강제 종료, HP·피해율, 일반 Pal 반응과 기존 기관총 코드는 건드리지 않았다. 전체 독립 Lua 테스트 29개, 모의 테스트 38개, Lua 66개 문법, 소스·설치 헬기 릴리스 검사와 source/stage/양쪽 설치 해시 일치가 통과했다. Logic PAK `230C19...CF17E`, Native PAK `6453B0...EE295`, DLL `4401E9...649E`는 유지됐다. Workshop 콘텐츠·manifest 참조 0개, 활성 항목 각 1개, 게임 프로세스 0개에서 배포했고 백업은 `20260816-144459-5f415eb6-local-full-check-deploy`다. 실게임 피격·미사일 중 호출 확인 대기다. |
| 2026-08-17 18:33 | 살보 정리 교착·근접 억제 범위 수정, `weapon_director.lua` `5E9B9A...45C6A9`, `runtime.lua` `F89053...06D05F` | 사용자가 헬기 탑승 불가 재발(접근 타임아웃 반복)과 전진·후진 진동을 보고했다. `UE4SS.log` 순서 분석으로 원인을 특정했다. 살보 3발 중 헬기 세션이 시작되면 `quiesce_for_helicopter` 가 살보 기록만 회수하고 `MISSILE_LAUNCHER_READY` 를 그대로 남겼다. `observe()` 는 기록도 종단 근거(`native_missile_terminal_*`)도 없는 그 상태를 `weapon_event_driven_missile_salvo_active` 로 읽어 매번 조기 복귀했고, 소총 복원이 시작되지 않아 탑승 게이트가 같은 `weapon_address=2881022363888` 런처를 무한정 기다렸다. 상태가 남아 이후 세션도 같은 자리에서 막혔다. 정리 시 런처 장착 사실(`launcher_equipped`)을 남기고 상태를 `EVALUATING` 으로 내려 다음 관찰이 "런처 장착 + 액션 없음 + 살보 없음" 복원 경로를 타게 했고, 인계가 살아 있고 살보가 종단인 구간에서는 100 ms 전이 관찰자를 유지해 헬기 도착 전에도 복원이 굴러가게 했다. 근접 억제 훅은 두 결함이 있었다. `GetWeaponHandle` 이 out 파라미터 래퍼로 돌아와 `GetAddress()` 가 파라미터 저장소(`-4097`)를 가리켰고, 훅 콜백도 같은 방식으로 읽어 모든 NPC 가 같은 값으로 일치할 수 있었다. 또 콜백이 pre 자리에 등록돼 반환 파라미터가 오지 않았다. 양쪽 모두 `get()` 으로 벗겨 실제 객체 주소를 읽고, 힙 포인터로 볼 수 없는 값은 패치를 아예 거부하며, 콜백을 post 로 옮겼다. 억제 범위는 런처 단계(살보·활성 액션·`MISSILE_LAUNCHER_READY`·런처 장착) 안으로 좁혀 소총을 든 조이는 원래 근접 AI 를 쓴다. 이는 접근-금지-후퇴(`BP_AIAction_Leave_BackStep`) 반복의 억제 쪽 요인을 제거한다. 세대마다 한 줄인 `melee_with_gun_query_observed` 로 훅 발화·조이 한정·창 내외를 다음 로그에서 확인한다. 신규 회귀 테스트(`p2_helicopter_quiesce_melee_scope_test.lua`)와 `p2_runtime_transaction_test.lua` 추가 단언은 수정 전 코드에서 실패함을 확인했고, 독립 Lua 테스트 30개와 모의 테스트 39개가 통과했다. PAK·DLL 은 손대지 않았다. 게임 프로세스 0개에서 배포했고 백업은 `20260817-183614-0b11460d-local-full-check-deploy` 다. 실게임 확인 대기다. |
| 2026-08-17 18:57 | 체공 고착·마지막 조준점 사격의 비행 스냅샷 수명 수정, `service.lua` `286D89...` | 사용자가 하차 후에도 조이가 공중에서 떨어지지 않고 그 상태에서 모든 공격이 마지막 조준점으로만 나간다고 재보고했다. 원인은 비행 스냅샷 수명 세 결함의 결합이다. (1) `snapshot_zoe_flight` 가 가드 없이 매 탑승마다 덮어써, 이전 복원이 유예된 채 재탑승하면 비행 중 상태(MovementType=Fly, mode=5)를 원본으로 캡처하고 복원이 '비행'을 충실히 복원했다. (2) `restore_zoe_flight` 는 캐시된 `static_parameter` 가 무효면 유예만 하고 재시도 주체가 없었다. (3) `finish_session` 이 미소비 스냅샷을 폐기해 MovementType=Fly 가 영구 잔존했고, 기존 failsafe 는 MovementMode 5만 고쳐 파트너 AI 가 조이를 비행 팰로 다시 띄웠다. 체공 상태에서는 지상 전투 액션이 못 돌아 조준이 멎고 사수가 마지막 조준점으로만 사격한다. 수정: 미소비 스냅샷 덮어쓰기 금지(`helicopter_zoe_flight_snapshot_preserved`), 복원 시 static parameter 재획득과 비행 오염값의 지상 소독(`movement_mode_sanitized`), `finish_session` 의 마지막 복원 재시도와 MovementType failsafe(`helicopter_zoe_movement_type_failsafe_grounded`), 미소비 스냅샷 보존(맵 전환은 `clear()` 가 정리), 보존 스냅샷은 세션 표식(`owner_session_token`)으로 하차 게이트에서 제외. 신규 `p3_helicopter_flight_snapshot_test.lua` 는 수정 전 코드에서 실패를 확인했고 전체 독립 테스트 31개·모의 39개 PASS. 배포 백업 `20260817-185733-c106fe9f-local-full-check-deploy`, 배포본에 INFO 로깅 재활성(직전 재배포가 OFF 로 덮은 것을 복구). 실게임 확인 대기다. |
| 2026-08-17 19:28 | 체공 재보고 로그 분석과 하차 후 물리 프로브 연쇄, service.lua A32445... | INFO 로그가 남은 19:11 세션에서 헬기 두 세션 모두 정상 종료(비행 복원 complete=true, MovementType failsafe 발화 0회)를 확인했다. 그런데도 조이는 마지막 하차부터 게임 종료까지 공중에 남았다: 하차 +2초 프로브가 movement_mode=3(낙하), 그 상태로 공중에서 미사일 3발 발사, 4발째 SALVO_TIMEOUT_5S 실패, 소총 복원 중 종료. 낙하 모드로 공중에 정지한 채라는 것이므로 18:57의 비행 스냅샷 수명 결함과는 다른 잔존 원인이 있다(중력 미적분·발밑 액터·틱 정지·시간 배율 후보). 소유자를 특정하기 위해 하차 프로브를 2·5·9·14·20초 연쇄로 확장하고 위치 Z·속도·이동 모드·GravityScale·이동 컴포넌트 틱·CustomTimeDilation·MovementType·MovementBase(발밑에 얹힌 액터의 클래스/주소)를 기록하게 했다. 낙하 모드+정지 속도가 2회 연속 확인되면 un-stick failsafe 가 이동 틱을 되살리고 StopMovementImmediately 후 걷기(1)로 강제해 중력 적분을 재개한다(위치·회전은 쓰지 않음). 프로브의 IsShooting 이 UFunction 객체를 찍던 결함도 호출로 고쳤다. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, 배포본 INFO 재활성. 다음 실게임 로그의 helicopter_post_dismount_probe(probe_serial 1~5)와 helicopter_post_dismount_unstick 이 판정 근거다. |
| 2026-08-17 19:38 | 매 하차 체공 재현 대응: 하차 직후 물리 정규화, service.lua 52C1F0... | 사용자가 매 하차마다 조이가 공중에 남는다고 확정했고 un-stick 9초 지연도 애매하다고 했다. 결정적 재현이므로 하차 경로 자체의 결함으로 보고, 스톡 입력 하차 시 네이티브 Ride 종료와 모드 복원 사이(라이드 소실 감시 0.3초+서비스 틱) 조이 쪽 잔존 상태가 살아남는 창을 원인 후보로 특정했다. 기존 프로브는 AI 액션만 읽고 라이드 잔존 액션이 남는 캐릭터 액션 컴포넌트를 안 봤다. 대응: (1) 하차 완료 직후 helicopter_zoe_dismount_normalized 가 캐릭터 액션·GravityScale·CustomTimeDilation·이동/액터 틱을 기록하고 비정상값을 즉시 정상화하며 pre-ride 에서 검증된 CancelAllAction 선점을 하차에도 적용한다(위치·회전 불변). (2) 프로브 연쇄를 1·2.5·5·9·15초로 가속해 un-stick 이 약 2.5초에 발화한다. (3) un-stick 에 캐릭터 액션 선점·중력·시간 배율 복구·모드 프록시 발밑 액터 파괴(ZSFHelicopter 클래스 한정)를 추가했다. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. 다음 로그의 dismount_normalized(하차마다 1줄)가 잔존 상태의 정체를, 프로브/un-stick 이 잔여 체공 여부를 판정한다. |
| 2026-08-17 19:42 로그 분석 | 세 버그 재보고의 원인 확정 (19:42 세션, INFO+확장 프로브) | (1) 근접 주먹질: melee_with_gun_patch_skipped — 무기 핸들의 GetAddress 가 래퍼를 벗겨도 쓰레기 값(-4097)이라 억제 훅이 아예 설치되지 않았다. 훅 식별을 핸들 주소 캐시에서 '질의마다 핸들의 ShooterHuman 주소를 조이 actor_address 와 비교'로 재설계했다. (2) 체공: 확장 프로브가 물리값 전부 정상(중력 1, 틱 on, 시간배율 1, MovementType 0, 발밑 없음)인데 낙하 속도가 -66→0→-2230→-61 로 요동함을 기록 — 공중 하차 후 전투 AI 의 회피·대시 스텝(루트모션)이 낙하를 계속 리셋해 초당 약 30cm 만 하강하며 사실상 날아다닌다. 지상 하차 4건은 전부 정상(mode=1, BP_Ground 위)이라 문제는 공중 하차 한정. 하차마다 도는 착지 보조를 추가: 낙하/비행 모드 + 발밑 없음인 동안 0.3초 간격으로 잔존 캐릭터 액션을 선점해 중력이 이기게 하고, 착지하면 즉시 손을 뗀다(구르기 존중, 위치·회전·속도 불변, helicopter_post_dismount_landing_assist 요약 로그). (3) 탑승 기관총 불발: 6회 탑승 모두 machinegun_enabled=true 인데 탑승 중 발사 이벤트 0. 대량 피격 기록(45회)이 있는 세션의 기관총은 접근 중 재생성된 소총이었다 — 오늘 탑승 교착 수정으로 처음 가능해진 '살보 중단→소총 재생성→탑승' 경로. 재생성 소총의 재장전이 AI 액션 틱 억제로 불가능해 빈 탄창이라는 가설로 별도 조사 진행. |
| 2026-08-17 20:27 | 세 버그 통합 수정: 근접 식별 재설계·착지 보조·탑승 기관총 탄창 보증, service.lua 31D3AC..., weapon_director.lua 333FA3... | (1) 근접 주먹질: 무기 핸들 GetAddress 가 이 빌드에서 쓰레기 값(-4097)이라 억제 훅이 설치 자체가 안 됐다(melee_with_gun_patch_skipped). 식별을 '질의마다 핸들의 ShooterHuman 주소를 조이 actor_address 와 비교'로 재설계했다(오브젝트 덤프에서 속성 존재 확인). (2) 체공: 확장 프로브로 물리값 전원 정상 + 낙하 속도 -66→0→-2230→-61 요동을 실측 — 공중 하차 후 전투 AI 의 회피·대시 루트모션이 낙하를 리셋해 초당 30cm 만 하강. 하차마다 도는 착지 보조 추가: 낙하/비행 모드 + 발밑 없음인 동안 0.3초 간격으로 캐릭터 액션을 선점해 중력이 이기게 하고 착지하면 손을 뗀다(구르기 존중, 위치·회전·속도 불변). (3) 탑승 기관총 불발: 별도 조사로 확정 — 재생성 NPC 소총은 탄창 0/15 로 스폰(로그 5회 전부), 라이드 RMB 는 현재 장착 슬롯을 쏘며, 탑승 중엔 AI 액션 틱 억제로 유일한 재장전 주체가 못 돌고, 기존 즉시 재장전 호출은 dynamicData=nil 이라 no-op 였다. HEAD 에서 됐던 이유는 탑승 교착 때문에 이 경로가 아예 불가능했기 때문. 탑재 컨텍스트 캐시마다 GetRemainBulletCount 확인→ReloadWeaponImmediate_ToServer(0, ownWeaponDynamicData)→그래도 0 이면 RemainingBullets 직접 충전(재확인)을 수행하고 machinegun_enabled 에 탄수를 반영한다(helicopter_mounted_machinegun_loaded 로그). 지상 경로의 nil dynamicData 도 수정. 적대적 리뷰가 착지 보조·프로브 연쇄의 전투 타깃 스코프 토큰 결함(타깃 사망 시 연쇄 영구 중단)을 잡아 액터 스코프 토큰으로 교체하고 소스 검증을 테스트에 고정했다. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. 실게임 확인 대기: melee_with_gun_query_observed(zoe_handle=true·overridden), helicopter_post_dismount_landing_assist(outcome=grounded), helicopter_mounted_machinegun_loaded·remaining_bullets>0 와 실제 RMB 발사. |
| 2026-08-17 20:37 | 착지 보조 v2(AI 틱 정지)·기관총 탄창 게이트 제거, service.lua EE3FF4... | 20:32 세션 실측: (1) 착지 보조가 41회 반복·33회 캐릭터 액션 선점에도 z=2989 를 유지 — AI 가 0.3초 안에 스텝을 재발급해 선점만으로는 지지 않는다. 보조를 강화해 공중(낙하/비행+발밑 없음)인 동안 AI 액션 컴포넌트 틱을 정지하고(스텝 재발급 차단) 착지·중단·한도·조이 소실 등 모든 출구에서 복원한다. 구르기 중에는 개입하지 않는다. (2) 기관총 단발·간헐 불발의 범인은 직전 빌드의 탄창 게이트: GetRemainBulletCount 가 충전 후에도 0 을 유지하는데(실발사는 됨 — 이 판독은 NPC 소총에서 신뢰 불가) 게이트가 이를 빈 탄창으로 읽어 machinegun_enabled=false → mounted 컨텍스트가 0.5초마다 재캐시(context_cached 95회)되며 그때마다 ReleaseTrigger 가 연발을 끊었다. 게이트를 제거하고 판독은 진단 전용으로 강등, 충전 시도(즉시 재장전+직접 충전)는 무기당 1회로 제한했다 — 어제 0발→오늘 단발 전환이 즉시 재장전 디스패치의 효과임을 뒷받침한다. (3) 근접 억제 설치 확인(patch_ok=true, ShooterHuman 식별)·주먹질 소멸 사용자 확인. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. 다음 로그 판정: landing_assist outcome=grounded(ai_tick_suspended=true), context_cached 탑승당 1회, RMB 연발. |
| 2026-08-17 20:54 | 런처 휘두르기 억제를 실행 지점 선점으로 교체, weapon_director.lua 22656B... | 사용자 확인: 착지 정상(20:47 로그 3회 전부 outcome=grounded·ai_tick_suspended=true·2초 내), 기관총 연발 정상(context_cached 탑승당 1회). 남은 결함은 런처 근접 휘두르기. 20:47 로그에서 GetIsMeleeAttackWithGun 질의 훅이 등록됐지만 관찰 0회 — 조이의 네이티브 전투 액션(PalAIActionCombat_Standard)이 이 함수를 C++ 에서 직접 호출해 UFunction 훅을 거치지 않는다(어제 주먹질 소멸은 탄창 수정의 효과였음). 결정 대신 실행을 잡도록 교체: 휘두르기 액션 BP_Action_NPC_MeleeAttackWithGun 의 OnBeginAction(BP 구현이라 VM 경유·훅 확실 발화)을 post 훅으로 잡고, GetActionCharacter 가 조이이며 런처 단계면 0ms 예약으로 캐릭터 ActionComponent CancelAllAction 을 실행한다(훅 내 게임플레이 호출 금지 준수, 액터 스코프 토큰, BP 지연 로드 대비 load_asset 재시도, 소총 단계·타 NPC 무개입). 죽은 질의 훅은 무해하므로 유지(BP 경유 경로 대비). melee_swing_begins/preempts 카운터와 세대당 1회 melee_swing_preempted 로그 추가. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. 판정: 런처 단계 근접 시 휘두르기가 시작 직후 끊기는지, melee_swing_preempted 발화 여부. |
| 2026-08-17 21:07 | BOARDING 인계 교착 수정·조준 잔존 계측/중화, service.lua 50AA10..., untime.lua F1550E... | 사용자 확인: 런처 휘두르기 억제 동작(21:00 로그에 melee_swing 훅 등록). 신규 보고 2건. (1) 헬기가 머리 위까지 왔는데 탑승하지 않고 전투 후 풀림 — 21:00 로그로 확정: 살보 중단 소환에서 접근이 짧으면 소총 복원이 끝나기 전에 BOARDING 으로 넘어가는데, is_helicopter_weapon_handoff_active 가 APPROACHING 한정이라 BOARDING 에서 무기 서비스가 유예되고 탑승 게이트의 wake 도 유예 응답만 받아 런처를 무기한 대기(clearance_selected 반복, weapon_state 무진행). 인계 창을 APPROACHING+BOARDING 으로 확장 — 소총이 돌아오면 launcher_equipped 가 꺼져 인계가 스스로 닫히므로 BOARDING 중 신규 미사일 예약은 여전히 불가. (2) 비전투→전투 전환 시 헬기 최종 조준점으로 사격, 조준 자세와 투사체 방향 불일치 — 하차 프로브의 is_override_target 은 16회 전부 false 라 플래그 잔존은 아님. 하차 정규화에 조준 잔존 계측을 추가(IsOverrideTarget, OverrideTargetLocation 좌표, RideCameraRotation pitch/yaw 기록)하고, 플래그가 남았으면 강제 해제 + OverrideTargetLocation 을 조이 현재 위치로 중화(플래그 꺼진 정상 소비자에게는 읽히지 않는 값). 다음 재현 로그의 dismount_normalized 필드가 잔존 저장소를 지목한다. 근접 억제의 품질 개선(선점 대신 근원 수정)은 후속 과제로: 1순위 — 모드 소유 커스텀 런처 BP(Salvo_NPC)의 전투 정보에서 MeleeAttackWithGun 플래그 자체를 데이터 수준에서 끄는 경로 조사(조이 전용 무기라 부작용 없음), 2순위 — 네이티브 브리지 DLL 에 GetIsMeleeAttackWithGun 디투어 추가(빌드·크래시 민감). 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. |
| 2026-08-17 21:21 | 원거리 어그로 고착 대응: 미사일 거리 게이트·중화 철회, service.lua 7A0670..., weapon_director.lua  6344F... | 21:11 재보고(전투 후에도 같은 위치로 사격, 근처 공격자 조준 불가·몸 떨림, 질주-후퇴 반복) 분석: 하차 기록이 OverrideTargetLocation 에 헬기 최종 조준점 실좌표(6467,104850,2422)를 확인했으나 플래그는 false 였고, 하차 후 타깃 계열은 전부 VALID_ENEMY(살아있는 실제 적, 3개 액터)로 미사일이 8사이클 반복됐다. 종합하면 라이드 기관총이 어그로시킨 원거리 적 캠프가 하차 후에도 살아 있어 네이티브 AI 는 그쪽과 교전(질주)하고 오토모 리시가 되당기며(후퇴) 모드는 살보로 교전을 계속 갱신한 그림이다. 대응: (1) 자동 미사일에 300m 거리 게이트(target_context 의 기존 distance_m 활용, 표적당 1회 automatic_missile_target_too_far 로그, 예약 로그에 target_distance_m 추가) — 모드가 원거리 교전을 갱신하는 고리를 끊는다. 모의 편의값이던 테스트 distance 500m 는 250m 로 조정(범위 계약은 scope 문서에 없음). (2) 21:07 의 OverrideTargetLocation 중화(자기 위치 쓰기)는 철회 — 플래그를 무시하는 소비자가 있으면 '자기 자신 조준' 퇴화 해로 몸 떨림을 만들 수 있고 증상도 못 없앴다. 계측은 유지하고 프로브에 좌표 추적을 추가해 하차 후 재기록 주체 존재 여부를 판정한다. 남은 미해결: 네이티브 측 원거리 어그로 자체의 절단(하차 시 교전 해제)은 배틀 매니저 경로 조사 필요 — 거리 게이트로 모드발 갱신이 끊긴 뒤 자연 해제되는지 다음 실게임이 판정. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. |
| 2026-08-17 21:30 | BLOCKED 잔류 런처의 복원 불능 수정, weapon_director.lua 44D478... | 21:26 보고(헬기 머리 위 대기 + 조이가 런처 들고 조준만 하고 발사 없음 + 전투 후 맨손 주먹질) 로그 분석: 근거리(21m, 거리 게이트 정상 통과) 미사일 예약이 EQUIP_VERIFICATION_BOUNDARY 로 준비 실패 → 디렉터 BLOCKED(15초 백오프) + 런처 장착 잔류. 복원 경로의 BLOCKED→ACTION_ACTIVE 는 불법 전이라 소총 복원이 매번 조용히 실패하고, 세션 중 신규 예약 금지로 BLOCKED 를 풀 계기도 없어 탑승 게이트가 런처를 무한 대기했다. 발사 불능 런처를 든 AI 는 맨손 근접(MeleeAttack — 훅이 잡는 MeleeAttackWithGun 과 다른 액션)으로 폴백. 수정: (1) 복원 시작 시 BLOCKED/RECOVERING 이면 합법 경유지 EVALUATING 으로 먼저 내린 뒤 ACTION_ACTIVE 로 간다. (2) quiesce 도 BLOCKED/RECOVERING+런처 장착이면 상태를 내려 인계가 복원을 굴릴 수 있게 한다. 신규 회귀 단언(2b)이 수정 전 코드에서 실패함을 확인. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. EQUIP_VERIFICATION_BOUNDARY 준비 실패 자체의 원인은 별건으로 남김(15초 백오프로 자체 회복, 이제 복원도 즉시 가능). |
| 2026-08-17 21:39 | 공중 하차의 근본 재정의: 트레이너 옆 워프 복귀, service.lua E77560... | 21:35 재보고(공중부양 재발+공격지점 고정) 로그: 착지 보조가 AI 틱 정지+선점 35회를 12초간 수행해도 낙하 속도가 -8~-89 로 캡(정상 종단 -2000+)되고 한 프로브는 +186 상승까지 기록 — 물리 밖 개입이 상존해 물리·AI 억제로는 종결 불가함을 실측으로 확정했다. 접근을 전환: 공중 하차는 원본에 존재하지 않는 상태이므로, 하차의 의미를 원본이 낙오 오토모에 하는 일과 같게 '트레이너 옆 지상 복귀'로 정의한다. 착지 보조의 1순위 경로를 워프로 교체 — 공중 확인 시(구르기 중 제외) 기존 teleport 헬퍼(K2_TeleportTo 스윕+검증 폴백)로 플레이어 옆(+200,0,0)에 1회 복귀시키고, 실패 시에만 기존 중력 보조(AI 틱 정지+선점)로 폴백한다. 회전은 조이 현재 값 유지(회전 변경 아님), 위치 쓰기는 공중 고착 확인 후 1회로 한정되어 기존 트랜스폼 금지 규칙(폴링 쓰기·하차 중 맹목 텔레포트)의 대상이 아니다. 요약 로그에 warped 필드 추가. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. 판정: 공중 하차 후 1초 내 트레이너 옆 착지(landing_assist outcome=grounded, warped=true), 공격지점 고정 동반 소멸. |
| 2026-08-18 06:21 | 공중 하차 재설계: 비행 유지 후 플레이어 착지 시 워프(사용자 제안 채택), service.lua F4CBFE... | 21:39 빌드 실측: 워프 2회 모두 warped=true 였으나 두 번째는 활공 중인 플레이어 옆(=공중)으로 워프해 25회차까지 중력 보조가 갈렸다 — 사용자 지적대로 '플레이어 옆 워프'는 플레이어가 글라이더로 체공하는 동안은 공중 재배치일 뿐이다. 착지 보조를 사용자 제안 구조로 재설계: 공중 하차 확인 시 조이를 임시로 비행 팰(MovementType=Fly + MOVE_Flying, 원본이 이해하는 상태)로 되돌려 정상 비행 AI 가 소유하게 하고(호버·조준·추적 원본 동작 — 낙하 모드 고착·조준 고정·질주-후퇴 원천 소멸), 플레이어가 지상(걷기 모드)으로 돌아온 순간 옆(+200,0,0)으로 워프한 뒤 지상 팰로 복귀시킨다. 한도는 활공 대응으로 60초(200회x0.3초), 모든 출구(착지 확인·중단·한도·조이 소실·세션 개시)에서 release_flight 가 지상 복귀를 보장한다. 비행 유지 실패 시에만 기존 중력 보조(AI 틱 정지+선점)로 폴백. 요약 로그에 flight_held 필드 추가. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. 판정: 공중 하차 후 조이가 비행 상태로 대기하다 플레이어 착지 시 옆에 나타나는지(landing_assist outcome=grounded, flight_held=true, warped=true). |
| 2026-08-18 06:36 | 에스코트 하강: AI 배제 헬기 추적 + 착지 시 복귀·이함 연출, service.lua 7B8A39... | 사용자 확인: 착지 워프 성공. 요청: '같이 내려오는 그림'(헬기 형상 유지·하강 동행) + 전환 시 헬기가 하늘로 올라가는 연출 + 조이 AI 가 공중 전투로 안 내려올 위험 차단. 구현: 착지 보조 1순위를 에스코트로 교체 — 공중 하차 확인 시 (1) 하차 직후 RETURN 으로 떠나던 세션 프록시(헬기 외형·자체 BP 비행)를 회수해 소유권을 보조로 이전(controller_actor 해제로 세션 정리와 분리)하고 FlightMode=APPROACH·TargetActor=플레이어·ArrivalRadius=0 으로 연속 추적 하강시킨다(AI 없음 — 스킬·공격·불복종이 구조적으로 불가능). (2) 조이 본체는 완전 동결: AI 틱 정지 + 이동 모드 None + 은닉 + 콜리전 오프. (3) 플레이어가 지상(걷기)으로 돌아오면 조이를 옆(+200)으로 워프·동결 해제·표시·콜리전 복구하고, 프록시는 RETURN 모드로 하늘로 올라간 뒤 return_seconds+0.5초에 정리(quiesce+destroy) — 요청한 이함 연출. 프록시 회수 실패 시 임시 비행 팰 전환(직전 빌드), 그것도 실패 시 중력 보조로 단계 폴백. 모든 출구(착지·중단·한도 60초·조이 소실·새 세션)에서 동결 해제·프록시 정리 보장. helicopter_landing_escort_started 로그와 요약 escort 필드 추가. 프로펠러 소리는 세션 소유권 간섭을 피해 이번엔 생략(무음 에스코트, 폴리시 후보). 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. |
| 2026-08-18 06:45 | 착지 보조 v4: 같이 낙하(전투 액션 취소), 에스코트·비행 유지 폐기, service.lua ADD067... | 06:36 에스코트 실게임: 조이 동결이 안 먹혀 조이와 헬기가 따로 날았고, 사용자가 접근 자체를 기각하며 결정적 관찰을 제공 — 공중 하차 낙하 실패는 전투 중 하차에서만 발생. 이것이 21:35 의 미스터리를 푼다: AI 틱을 동결하면 전투 액션이 마지막으로 등록한 이동 요청이 지워지지 않은 채 얼어붙어 낙하를 깎는다(동결이 보존한 것이 바로 원인). 답은 동결이 아니라 취소다. v4 구현: 하차 순간(+0ms 동기 실행) 캐릭터 액션 선점 + PalAIActionComponent:AllCancelAction_Logic_HardScript_Reaction(폴백 AllCancelActionPriorThanSoftScript)로 전투 AI 액션을 취소해 이동 요청 잔재를 청소하고, AI 틱을 잠시 멈춰 낙하 중 재교전을 차단. 조이는 보이는 채로 플레이어와 함께 자유낙하하고 착지(2회 확인)하면 AI 복원. 헬기는 세션의 정상 RETURN 으로 하늘로 떠난다(별도 연출 불필요). 낙하 정체(0.3초당 30cm 미만 x2)면 전투 청산 재시도, x4 + 플레이어 착지면 옆 워프 예비 경로. 에스코트·비행 유지 코드는 전부 제거. helicopter_freefall_started 로그, 요약에 combat_cancelled·stuck_samples 필드. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. 판정: 전투 중 공중 하차에서 조이가 플레이어와 같이 떨어지는지(freefall_started 후 landing_assist outcome=grounded·stuck_samples=0), 취소 루트 유효성(combat_cancelled=true). |
| 2026-08-18 08:00 | 근본판 5종: AllCancel Instigator 수정·탑승 피격 반응 근절·원거리 어그로 절단·지도 방향 정렬·근접 플래그 데이터 경로 종결, service.lua A68EC1...12EFDF, weapon_director.lua 979CC1...559BEE | 06:47 실게임 로그 판정: 하차 3회 전부 combat_cancelled=false, 세 번째는 stuck_samples=2·warped=true — 사용자 관찰("낙하가 아니라 워프")과 일치. 원인 확정: AllCancelAction_Logic_HardScript_Reaction·AllCancelActionPriorThanSoftScript 는 둘 다 Instigator(ObjectProperty) 인자를 요구하는데(오브젝트 덤프) 인자 없이 불러 매 디스패치가 예외로 죽었다. 조이를 instigator 로 넘기게 수정하고 실패 지점(component 부재/디스패치 실패)을 combat_cancel_route 로 구분 보고 — ③ 진단 정확화 완료. (2) 탑승 피격 조작 불능: 같은 로그에서 피격 16회 전부 blow/stun=false 인데 증상 재현 — 스톡 BP_AIADamageReaction 해석(바이트코드+지역변수) 결과 OnDamageReaction 이 아니라 OnEachDamage 가 확률 플린치(RandomFloatInRange)·사이드스텝(HasSideStep)을 밀어 넣으며, 기존 플래그 억제·브리지 zero 는 이 경로를 못 막는다. 틱 정지된 ActionsComp 에 들어온 반응 액션은 스스로 끝나지 못하고 이동 요청을 쥔 채 남는다(13:15 스텝 잔존·14:22 BlowAway 와 정합). 대응 2중: (a) 컨트롤러 AIA 컴포넌트의 IsIgnoreDamageRolling 을 탑승 리스로 true(원래 true 면 미소유, GetOff 전 정확 복원) — 주사위 자체를 데이터로 잠그는 1차 스위치, (b) 피격 훅이 0ms 예약으로 현재 액션을 읽어 반응 클래스 집합(BP_AIAction_Damage/BlowAway/DodgeStep/Stun/HumanStun/LargeDown)일 때만 수정된 AllCancel 로 청소+캐릭터 액션 선점, 탑승당 6회 상세 로그(mounted_hit_reaction_observed)로 메커니즘 실증. 얼어붙은 Combat_Standard 는 침입자로 취급하지 않는다. (3) 원거리 어그로 절단 ②: 스톡 그래프에서 배틀 매니저 경로 확인(SetHateEnemiesToOtomo→GetBattleManager→GetConflictEnemies) — PalBattleManager:RemoveEnemyActor_AllPlayer(Escape)로 플레이어 충돌 목록에서 제거해 재동기화 고리를 끊고, 조이 컨트롤러 HateSystem 의 ChangeHate 음수로 재표적을 차단. 발동점 2곳: 하차 정규화(현재 표적이 300m 밖일 때)·거리 게이트 too_far(표적당 세대별 1회, ranged_aggro_cut 로그). (4) 지도 방향 ≠ 헬기 방향: WBP_Map_IconPlayer:UpdateMapInfo 바이트코드 완전 해독 — 로컬이면 플레이어 폰 ActorRotation.Yaw 를 Arrow.SetRenderTransformAngle 에 쓴다. 탑승 중 폰 회전과 VisualProxy 시각 방향의 괴리가 원인. UpdateMapInfo post 훅이 갱신 직후 로컬 위젯의 Arrow 각도만 프록시 yaw 로 덮는다(스톡 패키지 무접촉·회전 무접촉·지도 갱신 시에만 발화 — 원장이 허용한 유일 형태). 과거 퇴역 목록의 문자열 금지는 실제 금지 대상(패키지 PAK 탑재·회전 쓰기)을 정밀 단언으로 교체하고 PAK 목록 수준 금지를 릴리스 검사에 신설. (5) 근접 플래그 ① 데이터 경로 종결: 스톡·커스텀 런처 BP 전체(uasset 매핑 파싱), DT, BP_NPCAIWeaponHandle 3개 변형 CDO 를 전수 조사 — MeleeAttackWithGun 은 어떤 편집 가능 자산에도 없고(스톡 핸들 CDO 는 전부 false) 조이의 true 는 네이티브 C++ CDO 기본값이며, CombatAIParamMap 은 이 UE4SS 빌드에서 Lua 로 열 수 없음(TrivialObject, 08-17 실측). 따라서 uasset 편집 경로는 불가능으로 종결하고 검증된 OnBeginAction 선점을 정규 메커니즘으로 유지 — 더 깊은 근본은 브리지 DLL 의 핸들 맵 1회성 메모리 쓰기(디투어 아님)뿐이며 후속 승인 대상으로 남긴다. 신규 회귀 테스트: Instigator 전달·이중 실패 정직 보고, IsIgnoreDamageRolling 리스 소유권, 침입 반응 분류·청소, 어그로 절단 스톡 API·세대별 1회·하차 근거리 무개입, 지도 정렬 안전 형태 고정. 전체 독립 테스트 30파일·모의 39개·소스/설치 릴리스 검사 PASS, PAK·DLL 무변경, 0.6.0 스테이지 재빌드 후 게임 프로세스 0개 배포(백업 20260818-080028-6cd98938), 배포본 INFO 재활성. 판정: combat_cancelled=true+combat_cancel_route, 탑승 피격 중 조작 유지+mounted_hit_reaction_observed 의 침입 클래스, 하차 후 질주-후퇴 소멸+ranged_aggro_cut, 탑승 중 지도 화살표=기체 방향. |
| 2026-08-18 20:57 | 08:00 후보 실게임 판정 + 무기 인계 순환 대기·장착 차단 수정, weapon_director.lua(quiesce mid-cycle arm), weapon_preparation.lua(장착 전 액션 선점), service.lua(피격·지도 계측 강화) | 20:41 세션(로그 회전 전 확보)과 재시작 세션 판정. 해결 확인: 하차 4회 전부 combat_cancelled=true(AllCancelAction_Logic_HardScript_Reaction 경유)·낙하 정상 착지(워프 0회) — Instigator 수정 유효. ignore_damage_rolling 리스 적용됨. 신규 계측이 탑승 피격 중 캐릭터 액션 침입(BP_NPCActionStep_Right) 1회 포착·선점 성공을 기록. 실패 재보고 2건 원인 확정: (1) 헬기가 머리 위에서 소멸 = approach_timeout. 기점은 살보 소진 → 소총 재생성 후 장착 검증 실패(EQUIPPED_REFERENCE_NOT_OBSERVED 20샘플) — 인접 적에게 맨손 근접(발사 불능 폴백, 사용자가 본 주먹질)이 도는 동안 ChangeWeapon/EquipWeapon 이 반영되지 않았다. 이후 디렉터 BLOCKED, 소환마다 무기 사이클 도중 quiesce 가 3회 연속 assault_restore_armed=false — 세션 시작 시 런처 사이클 도중이면 장착 관찰자는 launcher_equipped 참이어야 돌고 인계는 그 관찰자가 있어야 열리는 순환 대기로 탑승 게이트가 굶었다(clearance_selected 반복 → 타임아웃 → 세션 정리로 헬기 소멸). 수정: quiesce 가 진입 시점 상태(REQUESTING/WAITING/ACTION_ACTIVE 또는 requested_weapon 런처·소총)를 취소 전에 붙잡아 launcher_equipped 를 선제 기록하고 RECOVERING 경유로 EVALUATING 까지 내려 인계를 연다(소총이 실제로 남아 있으면 다음 관찰이 플래그를 꺼 인계 자동 폐쇄). request_equip 은 디스패치 직전 소유 캐릭터 액션 슬롯을 비운다(빈 슬롯 무개입·구르기 존중, weapon_equip_action_preempted 로그). (2) 탑승 피격 경직 여전 — 피격 대부분이 액션 침입 없이도 경직 체감. 액션 층이 아니라는 뜻이므로 mounted_hit_reaction_observed 를 침입 없어도 기록하게 바꾸고 이동 모드·속도·CustomTimeDilation 을 동봉해 다음 로그가 비액션 층(이동 정지·시간 배율·기타)을 판정하게 했다. (3) 지도 화살표 여전 — helicopter_map_icon_heading_aligned 0회인데 실패 로그도 0회(실패 가시성 부재). helicopter_map_icon_probe(세대당 결과별 1회: not_mounted/proxy_missing/widget_missing/remote_icon/apply_failed/applied)를 추가하고 위젯 클래스 load_asset 을 등록 전으로 옮겨 시작 시 ERROR 소음을 제거했다. 다음 로그의 프로브 부재=훅 미발화(다른 갱신 경로), apply_failed=쓰기 실패로 원인이 갈린다. 신규 회귀 테스트 2c(무기 사이클 도중 quiesce 인계 무장, 소총 반환 중 동일 계약). 전체 독립 30파일·모의 39개·소스 릴리스 검사 PASS, PAK·DLL 무변경, 게임 종료 확인 후 0.6.0 재빌드·배포, 배포본 INFO 재활성. 판정: 살보 직후 소환에서 탑승 성공(quiesce armed=true·approach_timeout 0회), 주먹질 소멸(weapon_equip_action_preempted 후 장착 성공), mounted_hit 관찰의 이동/시간 필드, map_icon_probe 결과. |
| 2026-08-18 21:16 | 20:57 후보 실게임 판정 + 문워크·탑승 모드 파손·지도 직접 정렬·크래시 강화, weapon_preparation.lua(선점을 검증 중간 1회로), service.lua(피격 모드 재확립·지도 직접 갱신·restore_ai 검증) | 크래시 런 로그(재소환 직전 UE4SS AV 0x0000020200321351) 판정. 해결 확인: 주먹질 소멸(사용자 확인). 신규 회귀 2건 + 잔존 2건 원인: (1) 문워크(맞으면서 미끄러짐) — 장착 전 캐릭터 액션 선점이 15회 발화, 정상 무기 사이클마다 전투 액션을 끊어 루트모션 없는 슬라이드를 만들었다. 선점을 wait_or_fail 의 검증 중간(10/20샘플, EQUIPPED_REFERENCE_NOT_OBSERVED 지속 시)으로 옮겨 정상 사이클(1~3샘플 관측)에서는 절대 돌지 않게 축소. (2) 탑승 중 '지멋대로 이동·사격' — 8회 탑승 중 1회 native_ride_lost. mounted_hit 관찰 10건 전수에서 time_dilation=1.0(히트스톱 기각), 9건 슬롯 공백인데 그중 2건 movement_mode=3(낙하) — 피격 처리가 탑승 이동 모드를 낙하로 떨어뜨려 조작 공백(경직)을 만들고 진행되면 라이드가 끊긴다(끊긴 뒤 조이 AI 가 소총 교전, 프록시 외형이 따라다녀 '헬기가 지멋대로'로 보임). 피격 0ms 패스에 모드 재확립 추가: 탑승 중 mode=3 이면 즉시 5(비행)로 되돌린다(위치·회전·속도 불변, mounted_mode_reasserts 카운터·mode_reasserted 필드). (3) 지도 화살표 여전 — 프로브 0회로 UpdateMapInfo 훅 미발화 확정(스톡 화살표의 실갱신 경로가 아님). 탑승 중 0.25초 간격으로 로컬 아이콘 위젯 인스턴스(FindFirstOf 1초 캐시, Is Local=false 제외)의 Arrow 각도를 프록시 yaw 로 직접 쓰는 경로로 교체. 훅·프로브는 증거용 유지. (4) 크래시 — 마지막 레코드가 조이 재배치 완료(combat ACQUIRE_TARGET) 직후. 특정 불가하나 이번 빌드에서 처음 실행되기 시작한 네이티브 호출 노출면을 강화: 착지 보조 restore_ai 가 60초 수명 동안 소환 플랩으로 죽은 컴포넌트에 SetComponentTickEnabled 를 보내지 않게 유효성 검증 추가(pcall 은 네이티브 AV 를 못 잡는다). 미해결 근본: 피격→모드 파손·스텝 푸시의 원천 차단은 브리지 DLL 의 PlayAction 거부(탑승 중 조이 컴포넌트로의 캐릭터 액션 푸시 차단)가 정공이며 사용자 승인 대기. 전체 독립 29파일+위생·모의 39 PASS, PAK·DLL 무변경, 게임 프로세스 0(크래시 종료)에서 0.6.0 재빌드·배포, INFO 재활성. 판정: 문워크 소멸, 탑승 피격 시 경직·ride_lost 소멸(mode_reasserted 발화 여부), 지도 화살표 = 기체 방향(applied_direct 프로브), 재소환 크래시 재현 여부. |
| 2026-08-18 21:47 | 근본판(DLL): 조이 액션 컴포넌트로의 스텝·근접 PlayAction 게이트 + 지도 각도 소스 교체, main.dll B4CFBB...72F3FD, service.lua·dodge_counter.lua·weapon_preparation.lua | 21:28 실게임 판정. 확인/잔존: 문워크·크래시 소멸(사용자). 잔존 3건 원인 실측 후 근본 수정. (1) 지멋대로 이동·피격 경직: mounted_hit 관찰에서 character_action=BP_NPCActionStep_Left/Right 반복 확인 — 전투 AI 의 사이드스텝 루트모션이 조이 캐릭터 ActionComponent 에 push 돼 옆으로 미끄러진다(0ms Lua 취소는 한 프레임 늦어 미봉). movement_mode=3 낙하도 1건(mode_reasserted=true 로 복구됨 — 20:57 수정 유효). (2) 런처 휘두르며 발사: melee_swing_preempted 0회 = OnBeginAction 훅 미발화, 근접 모션이 다른 경로로 들어온다. (3) 지도 화살표: applied_direct 발화(직접 쓰기 실행)인데도 방향 틀림 — 프록시 Actor yaw 가 화면 기체 방향과 다르다(VisualProxy 는 Actor 회전이 아니라 속도·ControlRotation 으로 방향 생성). 근본 수정: (1)(2) DLL 액션 게이트 — 브리지가 이미 후킹한 PlayAction/PlayActionByType 에 게이트를 얹어, 조이 캐릭터 ActionComponent 로 들어오는 차단 클래스를 큐에서 제거(current 실행 액션 무접촉, try_promote_queued_dodge 와 같은 검증 레이아웃 재사용 — 불일치면 무동작이라 크래시 아님). 정책은 Lua(헬리콥터 서비스)가 소유: 탑승 중이면 BP_NPCActionStep_Left/Right, 지상 런처 단계면 BP_Action_NPC_MeleeAttackWithGun/MeleeAttack 차단. 브리지는 250ms 마다 ZSF_NativeActionGateContextV1 로 (활성, 조이 컴포넌트 주소)를 pull 하고, 조이 컴포넌트의 PlayAction 일 때만 ZSF_NativeActionGateDecisionV1 로 클래스 판정(평상시 Lua 왕복 0). 콜백 없으면 게이트 무동작(하위 호환), Lua detach 시 게이트 닫힘. ABI ready 계약(v2)은 불변. (3) 지도 각도 소스를 프록시 Actor yaw → 플레이어 ControlRotation yaw 로 교체(원장 계획 B 가 VisualProxy 에도 쓰는 소스, 폰 ActorRotation 아님). 세 후보(proxy/control/player actor yaw)를 helicopter_map_icon_heading_applied 로그에 남겨 다음 실행이 확정. 빌드: vcvars 최소 PATH 에 VS Installer 경로 누락으로 vswhere 실패 → 빌드 스크립트 수정. main.dll 게임 서명·6 RVA 검증 통과, 24064B. 신규 회귀 테스트: 게이트 정책(탑승=스텝, 런처=근접, 컨텍스트 격리, 닫힘). 전체 독립 30·모의 39·소스 릴리스 검사 PASS, LogicMods PAK 불변·main.dll 갱신, 게임 종료에서 0.6.0 재빌드·배포, INFO 재활성. 판정: 탑승 피격 시 옆 미끄러짐·경직 소멸(게이트 제거 발화), 런처 휘두르기 소멸, 지도 화살표 방향(control_yaw 로그로 소스 확정). |
| 2026-08-18 22:04 | 액션 게이트 크래시 수정: 큐 포인터 가독성 검사 + SEH 가드 + fault kill switch, main.dll 71DEF3...0E0014 | 21:28 배포 실게임에서 크래시 — 콜스택에 main_7ffac4620000(우리 DLL) 프레임, 0xffffffffffffffff(=-1) 읽기 AV. Lua 로그로 게이트 발화 확인(action_gate_classes_resolved + native_ride_confirmed 후 전투 중 크래시). 원인 확정: try_remove_queued_action 이 컴포넌트 0x178 에서 읽은 queue_data 포인터를 **가독성 검사 없이 queue_data[0] 역참조** — 컴포넌트가 초기화·재할당 중이면 그 슬롯이 유효 TArray 가 아니라(쓰레기/-1) 역참조가 AV. try_promote_queued_dodge 는 같은 코드지만 damage 콜백 컨텍스트(회피 준비로 비운 컴포넌트) 한정이라 안전했고, 게이트는 임의 시점의 조이 PlayAction 마다 도라 불안정 창에 노출됐다. 3중 방어: (1) queue_data[0] 접근 전 is_readable_region(queue_data, 8) — 쓰레기 포인터는 미차단으로 스킵(크래시 아님), action_object_class 도 0x10~0x18 읽기 전 is_readable_region(action, 0x18) 추가(is_valid_game_object 는 0x10 만 보장). (2) 두 메모리 접근 본체를 SEH(__try/__except)로 감싸 남은 AV 도 크래시 대신 -1 반환으로 흡수(C++ 객체 없는 순수 함수라 unwinding 미혼용). (3) SEH 가 fault 를 잡으면 g_action_gate_faulted kill switch 로 세션 내 게이트 영구 비활성(component_is_gated·pull 이 즉시 닫음) — 반복 fault 원천 차단, 스톡 액션 흐름 복귀. 유효한 큐일 때만 차단하므로 정상 작동은 유지. Build-NativeDodgeBridge.ps1 서명·6 RVA 검증 통과, 25088B. 게임 서명·RVA 불변(훅 위치 동일). 게임 종료(크래시)에서 0.6.0 재빌드·배포, LogicMods PAK 불변·main.dll 갱신, INFO 재활성. 판정: 크래시 재현 여부, 크래시 없으면 스텝/근접·휘두르기 소멸 여부(게이트 정상=차단, 스텝 재발=is_readable 이 다 걸러 미차단 또는 kill switch → 접근 방식 재설계 필요), 지도 화살표. |
| 2026-08-18 22:19 | 액션 게이트 비활성(크래시 격리): dodge_counter.lua ACTION_GATE_ENABLED=false | SEH 가드 빌드(71DEF3)에서 **같은 크래시 재현** — main 프레임, 0xffffffffffffffff 읽기 AV. 결정적: SEH 로 감싼 두 지점(큐 제거·클래스 읽기)이 원인이 아님이 확정. 원인 재특정: play_action_hook 이 조이 컴포넌트 PlayAction 마다 lua_action_gate_blocks 로 **UE4SS Lua 를 재진입**하는데, PlayAction 은 게임 액션 시스템 내부에서 불려 그 지점의 Lua 재진입이 UE4SS 훅 처리 스택과 충돌한다(damage_entry_hook 의 Lua 호출은 안전한 별도 지점이라 무사했다). SEH 는 C++ 코드의 AV 만 잡고 UE4SS 내부 dispatch 크래시는 못 잡는다. 크래시부터 100% 멈추기 위해 게이트 콜백을 전역 미등록(ACTION_GATE_ENABLED=false) — 브리지 pull 이 콜백을 못 찾아 게이트 무동작, DLL 재빌드 불필요·하위 호환. 브리지의 게이트/SEH 코드는 남지만 호출되지 않는다. 스텝/근접은 mounted_hit 0ms 선점(미봉)으로 폴백, 런처 휘두르기는 재미해결. 전체 독립 28+위생·모의 39 PASS, DLL(71DEF3) 불변, 게임 종료에서 재배포, INFO 재활성. **미해결 근본(다음 근본판)**: play_action_hook 에서 Lua 호출을 제거하고 브리지가 네이티브만으로 판정하게 재설계 — 조이 컴포넌트 주소·차단 클래스 주소 배열·컨텍스트를 안전한 지점(on_update pull)에서 캐시하고, 훅에선 순수 정수 비교 + SEH 큐 제거만. 이러면 Lua 재진입 크래시가 구조적으로 불가능. 판정: 게이트 off 에서 크래시 소멸 여부(소멸=게이트 확정→재설계 착수, 잔존=게이트 무관 다른 원인). |
| 2026-08-18 22:54 | 게이트 off 실게임 판정 + 3건 수정: 지도 전 인스턴스 쓰기·세션 종료 공중 보조 재개·맨손 근접 훅, service.lua·weapon_director.lua·ue.lua(find_all) | 22:38 세션(게이트 off): **크래시 소멸 — Lua 재진입 원인 확정.** 재발 3건 판정·수정: (1) 지도: applied 로그에서 proxy_actor_yaw=-169(=191°)와 control_yaw=193 이 사실상 같은 각도 — 두 시도가 같은 값을 썼는데도 사용자에겐 틀림 = **쓴 값이 보이는 화살표에 반영 안 됨**. FindFirstOf 단일 캐시가 나침반 등 다른 인스턴스를 잡은 것으로 판정, FindAllOf 전 인스턴스 수집(1초, Is Local=false 제외) 후 로컬 전부에 0.25초 쓰기로 교체(ue:find_all 신설, applied_count·instance_count 로그). (2) 하늘 고착 재발: 낙하 자체는 combat_cancelled=true 전부 정상이나 **superseded_by_new_session 2건이 final_mode=3(낙하 중 양보)** — 낙하 중 재소환하면 보조가 새 세션에 양보하고, 그 세션이 하차 없이 끝나면 재개 주체가 없어 전투 루트모션 체공이 재발. finish_session 끝에 공중 확인 시 보조 재개(helicopter_session_finish_airborne, 지상 종료 무비용). (3) 런처 휘두르기: WithGun 훅 발화 0 인데 휘두름 재현 — 실체는 **맨손 근접(BP_Action_NPC_MeleeAttack)**(21:30 폴백 관찰과 일치). 같은 OnBeginAction 선점을 그 클래스에도 등록(zsf_zoe_bare_melee_begin). 전진-후퇴 진동은 근접 시도 루프의 표면으로 보고 선점 복구와 함께 재관찰. 마지막 landing_assist(iterations=60, warped=true)는 활공 추적의 정상 예비 경로. 테스트: 훅 수 3 갱신·find_all 가드. 전체 독립 30·모의 39·소스 릴리스 검사 PASS, PAK·DLL 불변, 게임 종료에서 재배포, INFO 재활성. 판정: 월드맵 화살표(instances_collected·applied_count 로그), 재소환 뒤 체공 소멸(session_finish_airborne), 휘두르기·진동 소멸(bare 훅 발화), 크래시 무재현 지속. |
| 2026-08-18 23:08 | READY 참조 블립 관용: 소총 복원 취소·15초 BLOCKED 의 근본 수정, weapon_preparation.lua | 22:56 실게임 판정: 체공 재소환(2)·크래시(4) 재현 안 됨(사용자+로그), 지도(1)는 미확인. 잔존 1건 — "미사일에서 소총으로 안 돌아오고 맨손 접근". 로그로 원인 확정: 소총 복원 사이클이 생성 후 네이티브 기본 장착으로 READY 확정(complete_readiness_evidence, change/equip_requests=0)됐는데, **직후 관찰에서 사수 무기 참조가 한 순간 UNKNOWN(장착 애니메이션 스왑 블립)** → inspect 의 UNKNOWN 분기가 READY 상태 확인 없이 request_equip 을 불러 READY→REQUESTING_EQUIP 불법 전이 → 액션 취소(weapon_action_cancelled) → 디렉터 ACTION_ACTIVE→RECOVERING→BLOCKED(15초 백오프) → 그 15초 동안 발사 수단 부재로 맨손 접근. 백오프 후엔 native_attack_observed 로 EVALUATING 복귀·다음 미사일 사이클 정상(소총은 실제로는 장착돼 있었음 — 부기만 붕괴). 수정: UNKNOWN 분기 진입 시 state==READY 면 새 장착을 디스패치하지 않고 wait_or_fail("READY_REFERENCE_BLIP") 로 잠깐 기다린다. 블립이 지나면 다음 관찰이 references_match 로 복귀하고, 지속되면 wait_samples 누적(reset_verification 은 wait_samples 를 건드리지 않음 — 확인)으로 20샘플(2초) 뒤 READY→FAILED 정상 실패. 전용 inspect 단위 하네스가 없어 통합 테스트로 커버(전체 독립 30·모의 39 PASS) — 하네스 신설은 후속. PAK·DLL 불변, 게임 종료에서 재배포, INFO 재활성. 판정: 살보 후 소총 복원 유지(illegal_weapon_transition·BLOCKED 소멸, READY_REFERENCE_BLIP 발화 시 자연 복귀), 맨손 접근 소멸, 지도 화살표(전 인스턴스 쓰기) 확인. |
| 2026-08-18 23:28 | 지도 프레임 승부: WBP_Map_Body "Update Player Icon" post 훅 덮어쓰기, service.lua | 23:06 실게임(블립 수정 이전 런) 판정 2건. (1) 지도 화살표가 정지 상태에서 맞는 방향↔틀린 방향 왕복 — instances_collected=1(인스턴스 1개뿐)+applied(control 341°)로 **우리 쓰기가 보이는 화살표에 닿고 있음**이 확정됐고, 왕복은 스톡 실시간 갱신자와의 쓰기 싸움이다. 스톡 팩 해석으로 갱신자 특정: WBP_Map_Body 의 Tick 이 매 프레임 "Update Player Icon" 에서 GetPlayerInfoForMap 트랜스폼(탑승 중엔 폰 회전 11° — 기체 방향 341°와 30° 어긋남)을 아이콘에 다시 쓴다. 4Hz 유지 쓰기로는 구조적으로 못 이긴다. 그 함수의 post 훅에서 같은 프레임에 캐시된 아이콘 전부의 화살표 각도를 ControlRotation yaw 로 덮어쓰게 했다(지도 열려 있을 때만 발화, 탑승 중에만 동작, 위젯 렌더 각도 외 무접촉 — 허용 형태 유지). 방향 계산·쓰기를 mounted_map_heading/write_map_icon_heading 헬퍼로 추출해 훅·0.25초 유지 루프(수집·진단·폴백 강등)가 공유한다. (2) 전투 종료 후 맨손 허공 주먹질 — 이 런은 23:08 블립 수정 이전이라 READY 블립→복원 취소→15초 BLOCKED 창의 증상이며(bare 근접 훅은 런처 단계 밖이라 무개입이 설계대로), 블립 수정이 창 자체를 없애므로 새 빌드에서 재판정한다. 훅 수 단언 7 갱신. 전체 독립 30·모의 39·소스 릴리스 검사 PASS, PAK·DLL 불변, 게임 종료에서 재배포, INFO 재활성. 판정: 탑승 중 지도 화살표가 흔들림 없이 기체 방향 고정(map_icon_frame_overrides 카운터), 살보 후 소총 복원 유지·맨손 주먹질 소멸(블립 수정 첫 실게임). |
| 2026-08-18 23:53 | 지도 소스 교정(GetPlayerInfoForMap 반환 회전 편집)·장기 전투 표적 무효 차단 완화, service.lua·weapon_director.lua | 23:19 실게임(블립 수정 포함, frame 훅 포함) 판정 3건. 확인: 블립 수정 유효 — 맨손이 15초 지속에서 무기 교체 순간 1~2회 주먹질로 축소(사용자). 그 잔여는 교체 창의 근접 시도로, 근본은 보류 중인 Lua-없는 네이티브 게이트 재설계다. (1) 지도 왕복 지속 — frame 훅이 등록됐는데도 깜빡임 = 스톡 각도 기록이 함수 post 훅 이후(페인트/다른 경로)에 남는다. 격상: 데이터 소스 자체를 교정 — PalPlayerState:GetPlayerInfoForMap 은 BP(Update Player Icon)가 VM 으로 부르는 네이티브 함수라 post 훅이 확실히 발화하고, 반환 PalPlayerInfoForMap.Transform(FTransform@0x10)의 회전 쿼터니언을 탑승 중 ControlRotation yaw 로 바꾼다(z=sin(y/2), w=cos(y/2); 위치·스케일 무접촉; GetPlayerController 로 원격 상태 제외, 읽기 실패는 단일 플레이어로 간주). 스톡 파이프라인이 스스로 우리 회전을 그리므로 경합이 구조적으로 사라진다. frame 훅·0.25초 루프는 2차 방어로 유지. (2) 장기 전투 미사일 공백 — 표적이 죽는 순간의 일시 무효(director_target_invalid → BLOCKED 15초) 실측. 액션이 없을 때 이 3개 일시 코드(invalid/changed/stale_generation)는 BLOCKED 대신 이번 관찰만 건너뛰어 다음 틱의 재표적으로 즉시 회복하게 완화. 살보당 15초 쿨다운은 설계값으로 유지. (3) 훅 수 단언 8 갱신. 전체 독립 30·모의 39·소스 릴리스 검사 PASS, PAK·DLL 불변, 게임 종료에서 재배포, INFO 재활성. 판정: 지도 화살표 고정(map_info_rotation_overridden 로그), 장기 전투에서 미사일 리듬 유지(target_churn 스킵 후 BLOCKED 부재), 무기 교체 주먹질(게이트 재설계 전 잔여) 빈도. |
| 2026-08-19 00:23 | 근본판 2건 완성: Lua-없는 네이티브 액션 게이트(ABI v2)·지도 합성 회전, main.dll 9A2CDF...569A7A, service.lua·dodge_counter.lua | 사용자 지시로 네이티브 근본판 착수("크래시 무서워 말고"). 직전 실게임 판정: map_info_rotation_overridden 발화(150°)에도 화살표 불변 — **로컬 화살표는 GetPlayerInfoForMap 을 소비하지 않음** 확정(아이콘 바이트코드의 IsLocal→폰 ActorRotation 경로). 주먹질 증가는 소총 복원 정상화로 무기 교체(=근접 창)가 15초마다 도는 구조적 결과. 수정 (1) **네이티브 게이트 재설계**: 훅 안 Lua 재진입(크래시 원인)을 구조적으로 제거 — ZSF_NativeActionGateContextV2 가 8값(활성·조이 캐릭터 ActionComponent 주소·mounted·launcher·차단 클래스 주소 4개: 스텝L/R·근접 2종)을 반환하고, 브리지 on_update(안전 지점)가 250ms 마다 캐시. play_action(_by_type) 훅은 **캐시된 정수 비교만으로** 차단을 판정해 SEH 큐 제거를 수행한다(원본 호출 후 방금 큐된 그 액션만 제거, current 무접촉, is_readable_region+SEH+fault kill switch 3중 방어 유지). 차단 행렬: 탑승=스텝L/R+근접2, 런처 단계=근접2. v1 decision 콜백은 폐기. (2) **지도 합성 회전**: 자식(Arrow) 각도는 스톡이 어떤 경로로든 계속 되쓰므로 경합 불가 — 자식을 두고 **부모(아이콘 위젯) 회전 = 목표(ControlRotation yaw) − 현재 자식각**으로 화면 합을 목표에 고정(100ms 유지, 프레임 훅도 같은 합성 경로 공유, finish_session 에서 부모 0 복원). 렌더 회전은 부모+자식 합성이라 스톡 갱신 시점과 무관하게 합이 유지된다. 소스 훅(map_info)·프레임 훅은 트랜스폼 소비자 대비 2차 방어로 유지. 게이트 정책 테스트 v2 시그니처 갱신. 전체 독립 30·모의 39·소스 릴리스 검사 PASS, LogicMods PAK 불변·main.dll 갱신(25088B, 게임 서명·6 RVA 검증), 게임 종료에서 재배포, INFO 재활성. 판정: 크래시 무재현(재진입 제거 검증), 무기 교체 주먹질·탑승 스텝 소멸(게이트 제거 발화, gate_removals), 지도 화살표 고정(합성). |
| 2026-08-19 06:54 체크포인트 | 게이트 v2 실게임 실패 판정·결함 특정, 코드 무변경(인계) | 사용자 판정: 아무것도 안 고쳐짐 — 주먹질이 미사일 발사 내내, 전투 종료 후에도 한참 지속. 지도도 불변. 크래시는 보고 없음(재진입 제거는 유효). 코드 재검토로 게이트 무동작의 유력 결함 특정: **try_remove_queued_action 이 회피 승격의 전제(current_action==nullptr && queue_count==1)를 그대로 재사용** — 회피 경로는 사전에 컴포넌트를 비우므로 맞지만, 전투 중 조이는 항상 현재 액션(WeaponUse 등)을 갖고 있어 게이트의 제거 조건이 절대 성립하지 않고 매번 no-op 였다. 게이트는 켜졌지만(action_gate_classes_resolved 확인) 기능적으로 아무것도 제거하지 않았다. **다음 세션 착수 순서**: (1) seh_remove_queued_action 재작성 — current_action 요구 제거, queue_count 를 1..8 로 유계 확인 후 count*8 바이트 가독성 검사, queue_data[0..count-1]에서 방금 큐된 액션을 찾아 memmove 압축·count-1 (전부 SEH 안). (2) 제거 발화의 가시화 — 브리지 카운터(g_action_gate_removals)를 Lua 로 노출(방법: pull 콜백의 반환을 소비하는 대신, 다음 pull 때 인자로 전달하거나 ready 채널 재사용) 또는 진단 빌드 1회. (3) 전투 종료 후에도 지속되는 주먹질 — 06:54 로그 스냅샷(zsf_run11_checkpoint.log)에서 종료 후 근접 창(launcher_phase/타깃 상태) 분석. (4) 지도 합성 불변 — 같은 스냅샷에서 map_icon 프로브·applied 카운트 판독 후, 부모 회전이 무시되는 경우 Image_105(본체 이미지)까지 포함한 회전 또는 아이콘 트리의 실제 각도 소유 위젯 재특정. 스냅샷 로그: scratchpad/zsf_run11_checkpoint.log (336KB). 트리는 380c257 에서 클린, 이 행이 체크포인트다. |
| 2026-08-19 07:35 | 체크포인트 4항목 전부 근본판: 유계 큐 탐색·압축 제거 + 제거 카운터 가시화 + BP post 훅 결함 확정·죽은 훅 3종 제거 + 지도 Is Local 플립, main.dll CAA02E...ED97C7 25600B, service.lua·weapon_director.lua·dodge_counter.lua | 06:54 체크포인트의 착수 순서를 그대로 실행. (1) **큐 제거 재작성**: seh_remove_queued_action 에서 current_action==nullptr 전제(전투 중 절대 불성립 = no-op 원인)를 제거하고 유계(1..8) 큐를 count*8 바이트 가독성 검사 후 뒤에서부터 탐색, 일치 항목을 앞당김 압축 + count-1 (전 과정 SEH·fault kill switch 불변, 실행 중 액션 무접촉). 이로써 게이트 무동작 동안 큐에 적체됐다 전투 종료 후 순차 재생되던 근접 백로그 — "전투 종료 후에도 한참 주먹질"의 정체 — 도 원천 소멸한다. (2) **제거 가시화**: 브리지가 250ms pull 의 인자로 g_action_gate_removals 누적값을 전달(Lua 는 초과 인자 무시라 상호 호환), dodge_counter 가 서비스로 중계, 서비스가 증가분만 helicopter_action_gate_removals{removals,delta} 로 로그 — 게이트 발화의 수치 증명. (3) **run11 계측 판독**: hook_registry 의 before_bridge(no-op 프리 콜백) 스코프는 매 창 발화하는데 :after 스코프가 0 인 훅이 지도 2종+UpdateMapInfo — **이 UE4SS 빌드에서 BP 스크립트 훅의 post 콜백은 발화하지 않는다**가 통일 원인. 과거 "UpdateMapInfo 미발화 = 갱신 경로 아님"(22:38)은 오독이었고 실제로는 15초당 10~15회 실행 중. 같은 결함으로 근접 OnBeginAction 선점 2종도 등록만 된 시체였고, GetIsMeleeAttackWithGun 질의 훅은 조이 경로가 C++ 직호출로 우회(발화 0)하면서 타 총기 NPC 질의마다 Lua 왕복 비용만 지불 — 3종 전부 제거(suppress_melee_with_gun 일식 삭제, 게이트가 큐 수준에서 대체). 06:53:05 의 SetTargetAndNextAction TrivialObject 는 살보 후 현재 액션이 OtomoFollow(전투 이미 종료)여서 그 메서드가 없던 것 — 결함 아님, 폴백 경로가 정상 처리. (4) **지도 근본판**: 스톡 팩 재해독으로 Setup Player Icon 이 지도 열 때마다 아이콘을 파괴·재생성함을 확인 — find_all 캐시는 여전히 '유효'한 고아를 붙들어 합성 쓰기가 보이지 않는 위젯에만 갔다(불변의 원인). UpdateMapInfo 는 SelectRotator(폰 ActorRotation, MapInfo 회전, Is Local)로 로컬이면 폰 회전을 Arrow 에 쓴다. 근본 수정: UpdateMapInfo **pre 훅**(발화 실증됨)이 탑승 중 로컬 아이콘의 Is Local 을 끄고 0ms 예약이 복원 — 본문이 원격 분기로 (이미 발화 확실한 native GetPlayerInfoForMap post 훅이 기체 방향으로 교정한) MapInfo 회전을 스스로 그린다. 인스턴스 캐시·10Hz 유지 루프·합성 쓰기·map_body 프레임 훅 전부 삭제(Lua 의 위젯 각도 쓰기 0 — 테스트로 서비스 전역 금지 고정), Is Local 의 여타 소비자는 바이트코드 전수 확인 결과 생성 시 코스메틱과 PvP 전용 가시성뿐이라 플립 창 무해, 복원 유실도 비탑승 회전이 폰 회전과 동값이라 퇴화 없음. v1 잔재 action_gate_blocks 도 삭제. 프레임 비용: 10Hz 리플렉션 루프·1s find_all 스캔·전 NPC 근접 질의 Lua 왕복이 사라지고 새 경로는 지도 열림 중 ~1Hz 플립뿐. 테스트: 게이트 정책 테스트에 카운터 로그 커버리지 추가, 지도 형태 단언을 새 허용 형태(Is Local 플립 + SetRenderTransformAngle 서비스 전역 부재)로 교체, 퇴역 목록 6종 추가, 훅 수 단언 8→7, quiesce 테스트에서 melee 설치 섹션 제거. 전체 독립 30파일·모의 39+43+26·p1c0 PASS, 소스 릴리스 검사 PASS, main.dll 재빌드(게임 서명·6 RVA 검증, 25600B), 0.6.0 스테이지 재빌드·게임 프로세스 0 배포(백업 20260819-073258-6c8000ac), 배포본 INFO+ZSFPERF 재활성. 판정: helicopter_action_gate_removals 발화(탑승 스텝·런처 근접 제거 수치), 미사일 발사 중·전투 후 주먹질 소멸, 탑승 중 지도 화살표 = 기체 방향(map_icon_probe outcome=local_flip_applied, 왕복·불변 소멸), 크래시 무재현, ZSFPERF 에서 맵 관련 잔여 비용 확인. |
| 2026-08-19 07:50 | 게이트 집행을 승격 지점으로 이동: AdvanceActionQueue 퍼지 훅 + 경로 판별 카운터 4종, main.dll 4537B0...F1A9AA 26624B, service.lua·dodge_counter.lua | 07:35 빌드 실게임(run12, 66초, 사용자 강제 종료 — 크래시 아님) 판정: 게이트 컨텍스트는 정상 활성(action_gate_classes_resolved 07:39:09)인데 helicopter_action_gate_removals **0회**, 살보 창(07:39:26 시작→1발 후 :31 salvo_failed)에 맨손 주먹질 재현(스크린샷), :44 assault_rifle_restored_without_target 후 허공 주먹질 — 살보 창에서 적체된 큐 백로그가 12~15초 재생되는 타임라인과 정합. 결론: PlayAction/PlayActionByType 훅 RVA 를 전투 AI 의 push 가 지나지 않는다(reflected 경로 전용 — 회피 승격이 그 훅으로 동작했던 이유). 수정: (1) **집행을 승격 경계로 이동** — 이미 RVA·시그니처 검증돼 있던 AdvanceActionQueue(0x2BD60D0)를 인라인 후킹, 게이트 컴포넌트면 승격 직전에 유계(1..8) 큐를 스캔해 차단 클래스를 전부 퍼지(엔트리별 ClassPrivate 가독성 검사, 전 과정 SEH, fault kill switch 공유, 잔존 항목 순서 보존). 어떤 네이티브 경로로 큐에 들어왔든 실행되려면 승격을 지나야 하므로 우회가 구조적으로 불가능하다. 내부 호출자(회피 승격)는 트램폴린을 직접 쓰므로 재진입 없음. PlayAction 훅 제거는 조기 제거+텔레메트리로 유지. (2) **경로 판별 카운터**: pull 인자를 4종(playaction_removals·promotion_purges·gated_play_actions·blocked_class_matches)으로 확장, 서비스가 helicopter_action_gate_stats 로 로그(제거·퍼지·일치 증가 시 + 게이트 컴포넌트 첫 목격 시 1회, hits 단독 증가는 침묵 — 전투 중 스팸 방지). 다음 런이 '전투 push 가 어느 경로로 들어오는가'를 수치로 확정한다. 부수 관찰: run12 의 salvo_failed(4발 중 1발)는 표적 사멸로 인한 정상 실패 경로로 보이며 별건 관찰 유지. 전체 독립 30파일·모의 39+43+26·p1c0 PASS, 소스 릴리스 검사 PASS, main.dll 재빌드(게임 서명·6 RVA 검증, 26624B), 0.6.0 스테이지 재빌드·게임 프로세스 0 배포(백업 20260819-074830-a5b2ee0f), 배포본 INFO+ZSFPERF 재활성(PowerShell 인코딩 파손 → 스테이지 원본에서 python 재패치, loadfile 파싱 검증). 판정: helicopter_action_gate_stats 의 promotion_purges>0 이면 승격 경로 확정+주먹질 소멸 기대, gated_play_actions=0 이면 PlayAction 훅 무목격 확정(제거 0 의 원인 증명), 살보 중·전투 후 주먹질 소멸 여부, 지도 화살표(이번에 확인 예정), 크래시 무재현(신규 훅 1종 추가됨). |
| 2026-08-19 08:06 | 근접의 실제 서식지 특정(컨트롤러 AI 트리)·살보 창 AI 전투 정지·지도 파라미터 편집+쓰기 검증, weapon_director.lua·service.lua (DLL 불변 4537B0) | 07:50 빌드 실게임(run13, 사용자 강제 종료·크래시 없음) 판정: 지도는 local_flip_applied + map_info_rotation_overridden(285°) **둘 다 발화했는데 화살표 불변**, 게이트 스탯은 gated_play_actions=1·matches=0·purges=0 — 살보(07:53:26~31) 중 근접이 보였는데 카운터 전원 0. **확정: 근접(BP_Action_NPC_MeleeAttack*)은 캐릭터 PalActionComponent 가 아니라 컨트롤러 GetAIActionComponent 의 액션 트리(Combat_Standard 자식)에서 실행된다** — restart_native_assault_combat 가 쓰는 GetCurrentTopParentAction_BP/GetCurrentAction_BP/TerminateCurrentActionByClass 구조가 그 증거이며, 캐릭터 쪽 RVA 3곳(PlayAction·ByType·큐 승격)의 게이트는 처음부터 다른 컴포넌트의 파이프라인을 지키고 있었다. 수정 (1) **살보 창 AI 전투 정지**: 미사일 예약 직후 suspend_native_combat_for_salvo 가 검증된 프리미티브만으로 창을 닫는다 — 현재 자식 액션 종료(TerminateCurrentActionByClass, 이동 요청 청소 = 동결 전 취소 규칙) 후 컨트롤러 PalAIActionComponent SetComponentTickEnabled(false)(탑승 리스와 같은 수단). 복원은 restart_native_assault_combat 진입부(정상·실패 복원 공통 경로)가 무조건 풀고, quiesce_for_helicopter(헬기 인계)와 observe 워치독(창 닫힘 후 잔존 회수)이 이중 안전망. 살보 발사는 모드 소유(무기 BP+트리거)라 AI 정지와 무관 — 탑승 기관총이 같은 조건에서 발사되는 선례. 근접 자식이 아예 시작되지 못하므로 살보 중 주먹질과 종료 후 백로그 재생이 함께 소멸해야 한다. (2) **지도 편집을 파라미터로 이동**: run13 이 '적용 로그는 찍히는데 화면 불변'이었으므로 쓰기 유효성 자체를 검증한다 — UpdateMapInfo pre 훅이 MapInfo 파라미터의 Transform 회전(본문이 읽는 프레임 메모리 — 전파 보장)을 기체 방향 쿼터니언으로 직접 쓰고 새 래퍼 체인 재독으로 param_rotation_verified/ineffective 프로브를 남기며, Is Local 플립도 쓰기 후 재독 검증(local_flip_applied vs local_flip_write_ineffective)으로 바꿨다. 네이티브 반환 편집 훅은 2차 방어로 유지. 다음 로그의 프로브 조합이 남은 가설(파라미터 편집 유효/무효 × 플립 유효/무효)을 완전 판별한다. 신규 회귀 테스트: 정지-종료-틱·멱등·재개 1회·무정지 no-op(모의 AI 트리). 전체 독립 30파일·모의 39+43+26·p1c0 PASS, 소스 릴리스 검사 PASS, DLL 불변, 0.6.0 스테이지 재빌드·게임 프로세스 0 배포(백업 20260819-080601-f33ad8ee), 배포본 INFO+ZSFPERF 재활성. 판정: native_combat_suspended_for_salvo/resumed 쌍 발화와 살보 중 주먹질 소멸, 미사일 4발 정상 발사(AI 정지와의 간섭 여부), 전투 종료 후 허공 주먹질 소멸, 지도 프로브(param_rotation_*·local_flip_*) 조합과 화살표 방향, 크래시 무재현. |
| 2026-08-19 19:03 | 런처 근접 워치독(150ms 규칙 집행)·지도 소스를 시각 컴포넌트 월드 yaw 로 교체+보정 프로브, service.lua (DLL 불변 4537B0) | 19:03 이전 실게임(run14) 판정. **정지 검증**: native_combat_suspended_for_salvo(18:54:02, terminated_child=none) 발화·살보 3발 발사(표적 사멸 조기 종료 — AI 정지와 발사 무간섭 확인)·restore 에서 정상 resumed. 그런데 정지 창 안에서 주먹질 시작 — 컨트롤러 PalAIActionComponent 틱 정지로는 이 근접의 시작을 못 막는다(결정이 다른 층에서 옴). 동시에 **promotion_purges=1→2 — 승격 퍼지가 최초 발화**: 큐를 경유하는 근접은 잡히고, 화면에 도달한 개체는 그마저 우회했다. 진입로 다중성이 3빌드에 걸쳐 수치로 확정. 대응: 경로 추적을 종료하고 규칙 자체를 집행 — 150ms 워치독 (maintain_launcher_melee_watchdog)이 런처 창에서 캐릭터 현재 액션 클래스가 BP_Action_NPC_MeleeAttack* 이면 실증된 CancelAllAction 으로 즉시 제거(구르기 등 타 클래스 무접촉, 창 밖 비용은 150ms 당 boolean 1개, launcher_melee_preempts 카운터+세대당 1회 로그). 기존 정지·퍼지·PlayAction 텔레메트리는 유지(다층 방어+계측). **지도 판정**: param_rotation_verified + local_flip_applied 둘 다 재독 검증 통과 — 쓰기 소비가 증명됐고 화살표가 처음으로 입력에 반응(사용자: 우측 이동 시 유사 방향). 남은 오차는 소스 괴리로 판정 — 카메라 ControlRotation 은 기체 시각 방향과 이동 상태에 따라 어긋난다. mounted_map_heading 1순위 소스를 화면에 보이는 기체 그 자체 — helicopter_visual(시각 프록시 스켈레탈 메시 컴포넌트)의 K2_GetComponentRotation().Yaw — 로 교체(부재 시 ControlRotation 폴백). 상수 오프셋 가능성 대비 5회마다 helicopter_map_heading_probe(control/visual/written yaw)를 남겨 다음 보고와의 대조로 즉시 보정 가능하게 했다. 전체 독립 30파일·모의 39+43+26·p1c0 PASS, 소스 릴리스 검사 PASS, DLL 불변, 0.6.0 스테이지 재빌드·게임 프로세스 0 배포(백업 20260819-190302-302e6668), 배포본 INFO+ZSFPERF 재활성. 판정: 살보 중 주먹질이 시작 즉시 끊기는지(launcher_melee_preempted 발화·150ms 이내 소멸), 전투 후 허공 주먹질 소멸, 지도 화살표 = 기체 시각 방향(안 맞으면 heading_probe 세 값과 화면 방향의 차이 보고), 크래시 무재현. |
| 2026-08-19 21:44 | E1' 근본 재설계: 무기 인계 상태공간 삭제·비장착 직접 생성 살보, missile_salvo.lua(신규)·shot_observer.lua(신규)·weapon_director/preparation/state/action.lua(삭제)·runtime.lua·bootstrap.lua·service.lua·dodge_counter.lua·native_target_observer.lua·observer.lua·voice/director.lua·main.lua (DLL 불변 4537B0) | run14 판정(AI 트리 정지 중에도 주먹질 시작 + 승격 퍼지 부분 포착)으로 진입로 추적 노선을 종료하고, 외부 검토 채택에 따라 결함의 공유 상태 자체를 제거했다. **구조**: 소총과 CurrentWeapon 은 바닐라 AI 가 영구 단독 소유한다. 미사일 4발은 무기 생성·장착·복원 없이, 검증된 비장착 경로(헬기 보너스 로켓·회피 수류탄과 동일한 BP_PalBulletCreator CDO 의 native SpawnBullet)로 조이 spine_03 소켓 위에서 직접 생성된다. 투사체 BP_ZoeMultiGuidedMissileProjectile 는 스톡 유도 미사일 클론이라 소유 캐릭터 기준 최근접 적을 스스로 획득하며(BuildJson "Find Target Actor" 확인), 피해 스칼라는 기존 살보 런처 클래스 CDO 에서 복사해 동등성을 유지한다. 새 상태머신은 IDLE→ARMED→FIRING(+쿨다운 데이터)뿐이고 발사는 500ms one-shot 콜백 4개({runtime,actor,action_id} 토큰 검증)다. 구르기 중 발사는 150ms 유계 연기, 표적 전멸 시 잔여 발사 폐기, 헬기 세션 시작 시 취소만 한다(무기·AI 복원 자체가 없음). **삭제**: 준비 10상태+디렉터 12상태 기계(~5,600줄), 150ms 근접 워치독, 살보 창 AI 전투 정지, 액션 게이트 런처 컨텍스트(탑승 스텝 게이트는 보존, DLL 은 launcher=false 만 수신), 회피의 살보 연기·rifle 재장전 관측 훅, 소총 복원·강제 재장전·BLOCKED 백오프 전 계열. OnShootBullet 관측은 헬기 기관총 전용 shot_observer.lua 로 분리(미사일은 더 이상 그 경계를 쓰지 않아 헬기 미사용 시 훅 0개). **불변조건 게이트**: missile_salvo.lua 에 장착 교체·무기 생성·재장전·트리거·액션 취소·AI 틱 정지 토큰이 하나라도 있으면 릴리스 검사가 실패하고(Test-HelicopterRelease 12종 금지 토큰), run_p1b 는 무기 사이클 모듈 부재를 감시하는 퇴역 감시로 전환했다. 전체 스택 테스트(p2_actual_missile_salvo_test)가 4발 스폰 + 무기 변이 카운터 전부 0 + salvo_start/finish 불변조건 로그(rifle_stable=true)를 단언한다. MeleeAttackWithGun(소총 든 근거리 개머리판)은 스톡 소총 동작이므로 별도 과제로 분리한다. 전체 독립 27파일·모의 39+p1a+p1b/p1c0 감시 PASS, 소스 릴리스 검사 PASS, 0.6.0 스테이지 재빌드(45파일·lua 30)·게임 프로세스 0 배포(백업 20260819-214434-3b69e0f0), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 미사일 4발이 어깨 위에서 직접 생성·유도되는지(missile_salvo_shot 4행), (2) 살보 전후 salvo_start/finish 의 current_weapon_address 동일 + rifle_stable=true + 소총 탄창 불변, (3) 살보 중·전투 후 맨손 주먹질(BP_Action_NPC_MeleeAttack) 소멸 — MeleeAttackWithGun 은 별도 집계, (4) 살보 중 소총 사격 병행(동시 사격 허용 설계), (5) 회피 발동 시 살보가 유예 후 재개되는지, (6) 헬기 소환·탑승·기관총·하차 회귀 무영향, (7) 크래시 무재현. |
| 2026-08-19 22:22 | 연출 근본 수정: 착용 런처 + 표적 유도 발사, missile_salvo.lua·통합 모의·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1·00_CURRENT_SCOPE.md (DLL 불변 4537B0) | 21:46 빌드 실게임 사용자 판정 2건: (1) 런처가 안 보이고 미사일이 조이 근처 허공에서 스폰됨 — 최초 모딩 의도("조이가 다연장미사일런처를 사용")에서 이탈, (2) 미사일이 조준 방향이 아니라 허공으로 날아감. 원인 (1)은 검증 빌드에서 연출 절반을 임의로 후순위화한 것, (2)는 투사체 바이트코드 해독으로 확정 — 표적 획득이 "소유자 컴포넌트의 OverrideTargetLocation 주변 최근접 적(반경 500m)" 구조라 비장착 스폰에선 검색 중심이 무효 → 유도 미개입 → 스폰 방향(위)으로 직진. 수정: **착용 런처** — 스톡 몸체 메시 SK_Weapon_RocketLauncher_003(총구 소켓 "Muzzle" 보유, 스톡 BP가 DoesSocketExist로 질의함을 덤프로 확인)에 pak 동봉 핑크 재질 MI_ZoeMultiGuidedMissileLauncher를 입힌 SkeletalMeshComponent를 AddComponentByClass로 조이 spine_03에 등짐 부착(탑승 마커·헬기 프록시와 동일 실증 프리미티브, SetSkeletalMeshAsset 사용 — 출하 리플렉션에 SetSkeletalMesh 없음). 배치 동안 상시 착용해 팝인 없음, 회수 시 K2_DestroyComponent. **발사** — 미사일은 착용 런처의 Muzzle 소켓 월드 변환에서 생성되고, 발사 직전 컴포넌트 월드 회전을 발사 방향으로 돌려 발사구와 궤적이 일치한다. **유도** — 초기 속도를 현재 교전 표적(+높이 60, 위 성분 0.18 혼합) 지향으로 바꿔 유도 실패 시에도 표적에 명중하고, 스폰된 미사일 객체에만 표적을 직접 심는다: PalCharacter 프로퍼티(획득 함수의 out 소비 후보) + ProjectileComp의 네이티브 호밍(bIsHomingProjectile·HomingTargetComponent=표적 루트·가속 9000). 무기·사수·액션 상태 쓰기는 여전히 0회이며 릴리스 검사 금지 토큰 12종 불변, 필수 토큰에 연출 계약 4종(SK_Weapon_RocketLauncher_003·SetSkeletalMeshAsset·MI_ZoeMultiGuidedMissileLauncher·HomingTargetComponent) 추가. 00_CURRENT_SCOPE에 연출 요구를 기능과 동급의 필수 요구로 명문화. 전체 스택 테스트가 착용·부착 소켓·재질·발사구 발사·표적 심기·호밍·구르기 유예/재개까지 단언. 전체 독립 테스트·모의 PASS, 소스 릴리스 검사 PASS, 0.6.0 스테이지 재빌드·게임 프로세스 0 배포(백업 20260819-222232-8eb2253f), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 배치 직후 조이 등에 핑크 런처 보임, (2) 살보 시 런처가 표적 쪽으로 돌며 발사구에서 미사일 4발 발사, (3) 미사일이 표적으로 날아가 명중/근접 폭발(missile_salvo_shot의 native_homing/homing_component/target_property 필드), (4) 등짐 위치·각도 어색하면 missile_launch_probe와 스크린샷으로 오프셋 보정, (5) 무기 불변조건(rifle_stable=true)·맨손 주먹질 소멸 유지, (6) 헬기 회귀 무영향. |
| 2026-08-19 22:40 | 연출 재수정: 꺼내 드는 런처 소품 + 월드 속도 직접 기록, missile_salvo.lua·mock_ue4ss·통합 모의·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1·00_CURRENT_SCOPE.md (DLL 불변 4537B0) | 22:22 빌드 실게임 사용자 판정: 등짐 거치는 불합격("런처를 매고 다니는 연출은 진짜 아니다") — 원하는 것은 이전 장착 시절처럼 살보 때 소총 대신 런처를 자연스럽게 꺼내 드는 연출. 미사일은 등 뒤로 출발한 뒤 표적으로 유도됨(유도는 정상 동작 확인) — 초기 속도가 스폰 회전 규약에 의존한 것이 원인. 수정: **꺼내 드는 런처** — 살보 예약 시 진짜 살보 런처 BP(BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC)를 BeginDeferredActorSpawnFromClass+FinishSpawningActor 로 소품 스폰(Owner=조이, 충돌 OFF)하고, 소총 액터의 부착 소켓 이름을 그대로 읽어(GetAttachSocketName) 같은 손 소켓에 SnapToTarget 부착 — 위치 추측 0. 부착 성공 후에만 소총을 SetActorHiddenInGame(true)로 시각 숨김(장착·무기 상태 무접촉), 350ms 뒤 첫 발. 종단(완료·취소·quiesce·clear) 시 소총 되보임+소품 파괴, observe 안전망이 고아 소품·숨은 소총을 회수. 살보마다 새로 꺼내는 연출이라 상시 착용 없음. 등짐 컴포넌트 경로 전부 삭제. **발사 방향** — 헬기 보너스 로켓의 실증 패턴으로 초기 속도를 월드 공간에 직접 기록(bInitialVelocityInLocalSpace=false, Velocity=표적방향×1600, Activate): 스폰 회전 규약과 무관하게 발사구에서 표적으로 출발, 기존 표적 심기(PalCharacter+네이티브 호밍)는 유지. 무기 변이 금지 토큰 12종 불변, 필수 토큰을 꺼내기 계약(BeginDeferredActorSpawnFromClass·GetAttachSocketName·missile_launcher_drawn/stowed·HomingTargetComponent)으로 교체. 00_CURRENT_SCOPE 연출 절을 "꺼내 들기 필수·등짐 불합격·등 뒤 출발 불합격"으로 재명문화. 전체 스택 테스트가 소품 스폰·손 소켓 부착·소총 숨김/복원·발사구 출발·월드 속도·유도 심기·quiesce 복원까지 단언. 전체 독립 테스트·모의 PASS, 소스 릴리스 검사 PASS, 0.6.0 스테이지 재빌드·게임 프로세스 0 배포(백업 20260819-224009-6bc6beb8), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 살보 시작 시 소총이 사라지고 런처가 손에 나타남(missile_launcher_drawn, rifle_hidden=true), (2) 미사일 4발이 런처 발사구에서 표적 방향으로 출발·유도·명중(missile_salvo_shot velocity_set=true), (3) 살보 종료 시 런처 소멸·소총 복귀(missile_launcher_stowed), (4) 살보 중 소총 사격은 숨김 상태로 병행될 수 있음(설계상 허용 — 거슬리면 다음 후보에서 직렬화 검토), (5) 무기 불변조건(rifle_stable=true)·맨손 주먹질 소멸 유지, (6) 헬기 회귀 무영향, 크래시 무재현. |
| 2026-08-19 22:52 | 크래시 조치: 무기 BP 소품 스폰 폐기, 손 소켓 메시 컴포넌트로 교체, missile_salvo.lua·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 22:40 빌드 실게임에서 UE4SS 프레임 최상단 EXCEPTION_ACCESS_VIOLATION(0xFFFFFFFFFFFFFFFF 읽기) 크래시. 원인 특정: UE4SS.log 종단이 22:44:56(하차 후 지상 교전, 프로브 4회, 살보 이벤트 전무)이고 초기 미사일 쿨다운 만료가 22:45:02.7 — 크래시 시점이 첫 살보 무장 창과 정합하며, missile_launcher_draw 계열 로그가 하나도 없어 사망 지점은 무장 직후의 런처 소품 스폰으로 특정된다. 22:40 빌드의 신규 실행 코드 중 그 창에서 처음 도는 것은 PalWeaponBase 파생 BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC 를 BeginDeferredActorSpawnFromClass+FinishSpawningActor 로 소품 스폰하는 경로뿐이다 — 채택 리뷰가 명시적으로 경고한 계열("무기 베이스 파생 BP 는 BeginPlay/Owner 설정에서 장착 문맥을 전제할 수 있다 - Emitter 는 NOT PalWeaponBase"). 대조군: 22:22 빌드는 동일 세션 구성(하차·교전·살보 완주)을 크래시 없이 통과했고 그 빌드의 시각 프리미티브는 AddComponentByClass 스켈레탈 메시 컴포넌트였다. 조치: **무기 BP 소품 스폰 삭제**(BeginDeferred/FinishSpawning/K2_DestroyActor 소품 경로 전부 제거)하고, 런처 시각을 실증 프리미티브로 재구성 — AddComponentByClass(SkeletalMeshComponent) + SetSkeletalMeshAsset(스톡 SK_Weapon_RocketLauncher_003) + SetMaterial(핑크 MI) + 소총 루트의 GetAttachSocketName 으로 읽은 손 소켓에 SnapToTarget 부착. 연출(소총 숨김→손에 런처→발사구 발사→복원)·월드 속도·유도 심기·소총 숨김 fail-closed·orphan 회수 전부 유지. draw 진입 INFO(missile_launcher_draw_started)를 추가해 다음 크래시 시 사망 지점이 로그에 남게 했다. **금지 경로 추가: PalWeaponBase 파생 BP 의 소품(비장착 액터) 스폰 — 재시도는 에디터에서 Actor 파생 전용 소품 BP 를 만든 뒤에만.** 전체 독립 테스트·모의 PASS, 소스 릴리스 검사 PASS(필수 토큰을 SetSkeletalMeshAsset 계약으로 교체), 0.6.0 스테이지 재빌드·게임 프로세스 0 배포(백업 20260819-225252-eb20b3b3), 배포본 INFO+ZSFPERF 재활성. 판정: 이전 판정 기준 전부 + 첫 살보 무장 통과(크래시 무재현, missile_launcher_draw_started→drawn→shot 4행→stowed 연쇄 확인). |
| 2026-08-19 23:26 | 크래시 재발 조치: 미검증 투사체 쓰기 3종 제거 + 꺼내기 2단계 연출, missile_salvo.lua·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 22:52 빌드 실게임에서 살보 1발째 직후 프리즈 → UE4SS Fatal Error(crash_2026_08_19_23_14_46.dmp). 덤프 자체 해석(파이썬 미니덤프 파서, 도구는 스크래치): EXCEPTION_ACCESS_VIOLATION READ 0xFFFFFFFFFFFFFFFF, RIP=UE4SS.dll+0x950240, 폴팅 스레드 124/171이며 게임 스레드(0)·워커(165)도 같은 루틴 안 - 22:44 1차 크래시와 동일 시그니처(-1 읽기 AV). 로그 교차: missile_salvo_shot(shot=1, homing_component=true)이 23:14:46.211, 덤프 23:14:46.523 - 유도 기록 0.3초 뒤 사망. **진단 정정: 22:52 원장 항목이 지목한 무기 BP 소품 스폰은 1차 크래시의 원인이 아니다**(1차 로그에 missile_salvo_start 자체가 없어 그 경로는 실행 전; 다만 리뷰 경고 위반이므로 금지 유지). 22:22 빌드(살보 완주, 무크래시)와 22:52 빌드의 투사체 쓰기 차이는 월드 속도 블록이 아니라 함께 실린 미검증 3종 - HomingTargetComponent(TWeakObjectPtr 약참조 쓰기: UE4SS가 원시 포인터를 인덱스/시리얼 쌍에 잘못 기록하면 정확히 이런 임의 스레드 resolve AV를 만든다), PalCharacter 프로퍼티 쓰기, ProjectileMovement Activate 재호출. 조치: 세 쓰기 전부 삭제, 초기 속도는 헬기 보너스 로켓이 세션 단위로 실증한 필드 4종(InitialSpeed/MaxSpeed/bInitialVelocityInLocalSpace/Velocity)만 기록. 유도는 스톡 투사체 BP의 자체 표적 획득(지상 교전에서 사수 조준점이 살아 있어 작동 - 22:22 실게임 관측)에 맡기고, 초기 속도가 표적 지향(+상향 0.18 혼합)이므로 유도 부재 시에도 명중권. 연출 추가: "뿅 하고 생긴다" 지적에 대해 꺼내기 2단계 - 살보 무장 시 소총이 먼저 사라지고(홀스터), 320ms 뒤 런처가 나타나며(reveal 콜백, 토큰 가드·stow 시 취소), 700ms에 첫 발. 릴리스 필수 토큰을 revealed·bInitialVelocityInLocalSpace로 갱신. 전체 독립 테스트·모의 PASS, 소스 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260819-232622-cd5474ce), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 살보 다수 완주에서 프리즈/AV 무재현(핵심), (2) 홀스터→등장→발사 2박자 연출 확인, (3) 미사일이 발사구에서 표적 방향 출발(velocity_set=true), 유도 여부는 관찰만(스톡 획득 실패 시 직진 명중), (4) 기존 무기 불변조건·주먹질 소멸·헬기 회귀 유지. 재크래시 시 dmp 파일명과 로그 마지막 3줄이면 다음 단계(브리지 Lua 진입 직렬화 검토)로 간다. |
| 2026-08-19 23:34 | 탄도 수정: 궤도 선회 제거(속도 하향·정조준·스톡 튜닝 무접촉), missile_salvo.lua (DLL 불변 4537B0) | 23:26 빌드 실게임: 크래시 무재현(AV 수정 유효), 그러나 미사일이 표적 주위를 빙빙 도는 궤도에 갇힘 - 사용자 진단 그대로 선회각 부족. 원인: 발사 속도 1600 강제 + 스톡 MaxSpeed 상향 + 상향 혼합 0.18 로 초기 방향이 표적을 벗어나, 스톡 유도 가속으로는 선회 반경(속도^2/가속)을 좁히지 못함. 조치: 발사 속도 1000으로 하향하되 스톡 MaxSpeed 를 읽어 절대 초과하지 않고(min), 스톡 튜닝 필드(MaxSpeed/InitialSpeed)는 쓰지 않으며(쓰기 2종으로 축소: bInitialVelocityInLocalSpace/Velocity), 초기 방향을 표적 정조준(상향 0.05)으로 변경 - 애초에 보정할 각이 거의 없어 유도 부담 최소화. 발사 속도를 shot 로그(launch_speed)에 기록. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260819-233437-e275021f), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 미사일이 발사구에서 표적으로 직행·명중(빙빙 돌기 소멸), (2) 크래시 무재현 유지, (3) 2박자 꺼내기·무기 불변조건·주먹질 소멸·헬기 회귀 유지. 필요 시 속도(1000)와 상향(0.05)은 상수 두 개로 즉시 재조정 가능. |
| 2026-08-19 23:42 | 관통 수정: 풀링 미사일 스톡 충돌 상태 복원, missile_salvo.lua·통합 모의·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 23:34 빌드 실게임: 미사일이 지형·표적을 전부 통과하고 폭발하지 않음. 원인은 이미 저장소에 문서화돼 있던 SpawnBullet 풀링 동작 - "SpawnBullet 은 이전에 폭발한 풀링 객체를 되돌려줄 수 있다"(service.lua initialize_bonus_rocket 주석, IsExploded=true·충돌 비활성). 스톡 무기의 네이티브 발사 경로는 이를 복원하지만 우리 직접 생성 경로는 복원 없이 발사해 관통이 났다. 조치: 헬기 보너스 로켓의 실증 복원 시퀀스를 매 발사에 이식 - 베이스 포인터 복원(CollisionComp/ProjectileMovement), IsExploded=false, ResetLifeTimer, SphereComp SetCollisionEnabled(1)+SetGenerateOverlapEvents(true)+Activate(true), movement SetUpdatedComponent(sphere)+속도 기록 후 Activate(true), 액터 충돌·표시 복원, StaticMesh/Niagara 트레일 재표시. SetComponentTickEnabled 는 금지 토큰이라 쓰지 않음(비행은 이미 정상이라 불필요 판단). 통합 모의가 풀링 상태(IsExploded=true·충돌 꺼짐)를 기본으로 시뮬레이트하고 전체 스택 테스트가 발당 복원 8종을 단언. shot 로그에 collision_restored/exploded_reset 추가. 릴리스 필수 토큰에 IsExploded·ResetLifeTimer 추가. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260819-234227-c47a689f), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 미사일이 지형·표적 명중 시 폭발(관통 소멸), (2) 직행 명중·크래시 무재현·2박자 꺼내기·무기 불변조건 유지. |
| 2026-08-19 23:53 | 착탄 크래시 근본 조치: 네이티브 착탄 경로 포기, 기폭 소유권 인수(근접/시한 신관 + 회피 실증 폭발 스폰), missile_salvo.lua·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 23:42 빌드 실게임: 동일 시그니처 AV(0xFFFFFFFFFFFFFFFF 읽기, 게임 코드 깊은 스택). 로그 교차로 사망 시점 = 1발째 최초 착탄: shot=1(23:45:01.8)·shot=2(02.3) 기록 후 0.2초 내 사망, 두 발 모두 collision_restored=true·**exploded_reset=false** - 복원 pcall 번들이 첫 프로퍼티 쓰기에서 실패해 중단됐고(IsExploded/CollisionComp/ProjectileMovement 는 이 계열에 없거나 쓰기 불가) 충돌만 켜진 채 준비 안 된 네이티브 착탄 경로가 사상 처음 실행되다 죽었다. 교훈: 헬기 보너스 로켓의 풀 복원 계약은 BP_Explosion_* 계열 전용이며 BP_HomingMissile_* 계열로 이식되지 않는다. 조치: **네이티브 착탄에 베팅하지 않는다** - 충돌은 SpawnBullet 이 준 비활성 상태 그대로 두고(이 상태의 비행은 두 세션 무크래시 실증), 표시·트레일·속도만 관리하며, 발마다 근접/시한 신관을 단다: 120ms one-shot 체인(발당 최대 38틱 유계, 세대 토큰 가드 - 살보 종료 후에도 비행 지속, 조이 회수 시 자연 만료), 표적 220u 이내 또는 시한 도달 시 **회피 수류탄의 실증 기폭 블록 그대로** BeginDeferredActorSpawnFromClass(BP_ZoeWazaExplosion_C - 미사일 BP 의 GetExplosionClass 바이트코드가 반환하는 바로 그 클래스) + Instigator=조이 + SetPower(런처 CDO 780, PVP 스칼라는 회피와 동일) + FinishSpawningActor 로 폭발을 스폰하고 미사일을 은퇴(StopMovementImmediately/Deactivate/숨김/충돌해제/K2_DestroyActor). teardown 시 잔여 비행 조용히 회수. 전체 스택 테스트가 신관 무장 4발·근접 기폭(위력 780 단언)·시한 기폭·정확히 4회 폭발·스톡 충돌 무접촉까지 단언. 릴리스 필수 토큰을 기폭 계약(BP_ZoeWazaExplosion_C·SetPower·missile_detonated)으로 교체. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260819-235325-13f8d73b), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 미사일이 표적 근접에서 폭발·피해(관통 소멸), (2) 빗나간 발은 4.5초 공중 자폭, (3) 착탄 크래시 무재현(핵심), (4) 직행·2박자 꺼내기·무기 불변조건·주먹질 소멸·회피·헬기 유지. 한계 기록: 지형 직격 기폭은 근접·시한 신관으로 근사(트레이스 프리미티브 실증 후 개선 후보). |
| 2026-08-20 00:06 | 직렬화 + 검증 무장 + 반동: missile_salvo.lua·통합 모의·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 23:53 빌드 실게임 사용자 확인: 크래시 무재현·근접 폭발 동작. 남은 지적 4건을 이번 후보가 처리한다. (1) **동시 사격 직렬화(사용자 지시)**: 런처를 든 동안 소총 사격을 게임 자체 프리미티브 SetDisableShootFlag("ZSFMissileSalvo", true)로 정지 - 헬기가 탑승 중 플레이어 무기에 쓰는 이름 붙은 사격 금지 플래그와 동일하며 무기·탄약·장착 변이가 아니다. stow(완료·취소·quiesce·회수)마다 해제하고 observe 고아 안전망에 잠금 잔존도 포함. 무기 존재는 유지되므로 맨손 폴백 조건(무기 없음)은 만들지 않는다 - 다만 이 플래그 하의 NPC AI 반응은 실게임 관찰 대상. (2) **"왜 자꾸 문제가 생기나"의 구조적 답 + 0.12초 폴링 해소**: 장착 시절 네이티브 발사 파이프라인이 해주던 4역(방향·충돌 무장·유도·모션)을 재구축하는 과정이며, 23:45 크래시는 반쪽 무장(포인터 미기록+충돌만 ON)이 원인이었으므로 이번에는 IsExploded/CollisionComp/ProjectileMovement 쓰기를 발마다 개별 검증하고 **셋 다 확인된 발만 충돌을 무장**한다(arm_native_impact). 무장 성공 시 착탄·지형 폭발은 엔진이 처리하고 신관은 0.5초 간격 시한 안전망(9틱)으로 후퇴 - 폴링 우려와 땅속 자폭 실패가 함께 소멸. 무장 실패 발만 기존 0.12초 근접 신관이 기폭을 소유(fail-closed). shot 로그에 native_armed 기록. (3) **발사 동작 부재**: 발마다 런처를 발사 반대 방향 12u 킥 후 140ms 뒤 복귀(K2_AddWorldOffset, stow 시 취소). (4) 잔여 한계: 무장 실패 폴백 발의 지형 직격은 여전히 근사. 전체 스택 테스트가 직렬화 잠금/해제·검증 무장 5종·넷 모드 신관(500ms·9틱)·착탄 시뮬레이션 시 무폭발 회수·시한 자폭 위력 780·반동 킥까지 단언. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS(필수 토큰 +SetDisableShootFlag·arm_native_impact), 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-000648-6d4dee88), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 살보 중 소총 사격 정지·종료 후 재개(직렬화), (2) shot 로그 native_armed=true 및 미사일 접촉·지형 직격 폭발, (3) 크래시 무재현, (4) 반동 킥 시인, (5) 살보 중 맨손 근접이 나오면 플래그-AI 상호작용으로 분류해 재검토. |
| 2026-08-20 00:16 | 네이티브 무장 3진 아웃 폐기 + 런처 표적 조준 + 최근접 통과 신관, missile_salvo.lua·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 00:06 빌드 실게임: 살보 1발째 "발사 직전" 동일 시그니처 AV(UE4SS 프레임 37개, -1 읽기). 로그가 사망 지점을 정확히 가리킴 - missile_launch_probe(00:11:07.591)는 찍히고 missile_salvo_shot 이 없음. 그 구간의 유일한 신규 코드 = arm_native_impact 의 상속 프로퍼티 접근(IsExploded/CollisionComp/ProjectileMovement 쓰기+읽기확인). 이로써 이 투사체 계열의 상속 프로퍼티는 UE4SS 리플렉션 경유 접근이 **3연속 AV**(23:14 유도 쓰기, 23:45 복원 번들+반쪽 무장 착탄, 00:11 무장 읽기확인)로 확정 유죄 - 접근 자체를 영구 금지하고 네이티브 착탄 무장 실험을 종료한다. 안전 표면은 SCS 멤버(ProjectileComp/SphereComp/Niagara)의 메서드 호출과 Velocity 계열 필드 쓰기뿐. 기폭은 사용자가 실게임으로 검증한 신관 설계(23:53)가 확정판. 이번 후보의 개선 2건: (1) **런처 표적 조준** - "들고만 있다"의 진의는 조준 부재였다는 사용자 교정에 따라, 매 발마다 런처 컴포넌트 월드 회전을 발사 방향으로 기록(K2_SetWorldRotation, 등짐 빌드 22:22 세션 실증 호출). 직렬화로 사격 조준 자세가 사라진 것도 이것이 보상한다. (2) **최근접 통과 기폭** - 신관에 접근 창(600u) 내 최소 거리를 추적해, 다시 멀어지기 시작하면(+60u) 그 자리에서 기폭. 빗나간 발이 지형까지 날아가 땅속 시한 자폭하던 실패를 표적 옆 폭발로 바꾼다. 신관 폴링 비용은 발당 최대 38틱×4발(위치 읽기 2회/틱)로 유계이며 ZSFPERF 로 계측 가능. 직렬화(SetDisableShootFlag)·반동 킥·2박자 꺼내기 유지. 전체 스택 테스트가 근접·최근접 통과·시한 3경로와 조준 기록·정확히 4회 폭발을 단언. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS(필수 토큰 교체: K2_SetWorldRotation·closest_approach), 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-001609-a2d119a3), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 살보 완주 크래시 무재현(핵심 - 00:06 빌드의 유죄 코드 완전 제거), (2) 런처가 표적 방향으로 돌며 발사, (3) 빗나간 발이 표적 근처에서 폭발(땅속 자폭 소멸), (4) 직렬화·반동·기존 기준 유지. |
| 2026-08-20 00:25 | 자세·반동 개선(가드 준수 형태), missile_salvo.lua·p2_actual_missile_salvo_test (DLL 불변 4537B0) | 00:16 빌드 실게임 사용자 판정 2건: (1) 몸은 딴 곳을 보는데 런처만 표적으로 돌아 어깨 뒤로 쏘는 자세(스크린샷) - 직렬화로 사격 조준 자세가 사라진 부작용, (2) 반동 킥이 순간이동 2회라 딱딱함. 1차 수정안(발사 순간 조이 몸 yaw 스냅)은 릴리스 보호 테스트 "missile salvo cannot write actor/controller rotation"(p3 finish details - 지도 방위·회전 오염 결함군의 재발 방지 가드)이 정확히 거부했고, 가드를 존중해 철회 - 배포는 스테일 스테이지로 한 번 나갔으나(00:24 백업) 즉시 정상 빌드로 재배포. 채택 형태: (1) **원뿔 제한 조준** - 런처 월드 회전을 몸 전방 기준 yaw ±60도·pitch [-25,45]로 클램프해 표적을 향하되 어깨 뒤 그림을 차단. 몸까지 표적을 보는 진짜 발사 모션은 액터 회전 없이는 불가하므로 에디터 BP 액션 후보로 원장에 남긴다. (2) **부드러운 반동** - 킥 12u→6u, 복귀를 50ms 간격 3단계 체인으로 분할. 전체 스택 테스트가 액터 회전 무기록·원뿔 준수(몸 전방 대비 ≤60도)·조준 기록을 단언, p3 가드 PASS 복원. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS, 0.6.0 재빌드(ZIP 3295517E)·게임 프로세스 0 배포(백업 20260820-002553-e22d3361), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 몸 반대편 표적에도 런처가 어깨 뒤로 넘어가지 않는지, (2) 반동이 순간이동처럼 보이지 않는지, (3) 살보 완주 크래시 무재현·직렬화·근접/최근접/시한 기폭 유지. 한계 기록: 몸이 표적을 등진 채 살보가 시작되면 런처는 원뿔 경계(60도)까지만 돌고 미사일은 표적으로 날아간다 - 완전한 몸 조준은 BP 액션(에디터) 과제. |
| 2026-08-20 00:36 | 발사 자세를 조이 스톡 몽타주로 교체, missile_salvo.lua·통합 모의·p2_actual_missile_salvo_test·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 00:25 빌드 실게임 사용자 판정: 조이가 사격 자세를 전혀 취하지 않은 채 런처 소품만 앞뒤로 움직여 "무반동총" 수준 - 원래 발사 애니메이션을 쓰라는 지시. 조치: 게임 팩에서 AssetRegistry.bin 을 UnrealPak 필터 추출(-Filter *AssetRegistry*)해 그녀 스켈레톤(Player Female)용 스톡 몽타주 경로를 확보 - AM_Player_Female_Draw_MissileLauncher(미사일런처 꺼내기), AM_Player_Female_Fire_HeavyWeapon(중화기 발사 자세; 다연장 런처 전용 Fire 몽타주는 스톡에 없음 - Reload/Draw 만 존재, 발사는 조준 상태 기반으로 추정). 구현: reveal 박자에 꺼내기 몽타주, 발마다 발사 몽타주를 GetMainMesh→GetAnimInstance→Montage_Play(1.0, 기본 5인자)로 재생 - 읽기+자기 몸 애니메이션 재생뿐, 무기·액션·회전 무접촉. 기계 소품 반동(K2_AddWorldOffset 킥/복귀)은 전면 삭제. 실패 시 1회 WARN(missile_montage_play_failed) 후 무애니메이션 발사 지속(fail-open). 전체 스택 테스트가 꺼내기 1회+발사 4회 몽타주 재생·기계 반동 0회를 단언. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS(필수 토큰 +Montage_Play·양 몽타주명), 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-003649-470887f1), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 꺼낼 때 실제 꺼내기 모션, (2) 발마다 중화기 발사 자세(몸이 반동을 먹는 모션), (3) 소품 미끄러짐 소멸, (4) Montage_Play 크래시 무재현(신규 리플렉션 - 관찰 필수), (5) fire_animation=true 로그 확인, (6) 발사 자세가 어색하면 대체 후보 AM_Player_Female_Fire_GrenadeLauncher 로 상수 교체. |
| 2026-08-20 00:44 | 소총 잔존·마지막 발 동시 사격 수정, missile_salvo.lua·p2_actual_missile_salvo_test (DLL 불변 4537B0) | 00:36 빌드 실게임 사용자 판정 2건: (1) 살보 동안 돌격소총이 그대로 보임 - 원인: 스톡 꺼내기/발사 몽타주의 무기 표시 노티파이가 우리가 숨긴 소총을 되살림(몽타주 도입의 부작용), (2) 마지막 미사일에 소총 사격이 겹침 - 원인: 4발째 스폰 즉시 finish→stow 로 사격 잠금이 풀려 4발째 비행 중 소총 재개. 조치: (1) **숨김 재단언** - 몽타주 재생 뒤(REHIDE 450ms 원샷)와 매 발마다 SetActorHiddenInGame(true) 멱등 재단언으로 노티파이의 되살리기를 덮어씀, (2) **지연 수납** - 정상 완료(COMPLETED)의 stow(소총 복귀+잠금 해제+런처 파괴)를 600ms 늦춤(STOW_KEY 원샷, 토큰 가드). 취소·quiesce·회수 계열은 즉시 원상 복구 유지. observe 고아 안전망은 지연 수납 예약이 있으면 양보(예약이 소유자). 전체 스택 테스트가 마지막 발 직후 "아직 런처 들고 소총 숨김+잠금" 상태와 지연 수납 후 완전 복원을 단언. 전체 독립 테스트 PASS, 소스 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-004401-f31e499a), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 살보 전 구간 소총 비가시, (2) 마지막 미사일과 소총 사격 무겹침(발사 재개는 수납 후), (3) 꺼내기·발사 몽타주 유지, (4) 크래시 무재현. |
| 2026-08-20 06:54 | 살보 보호 창(슈퍼아머+회피 양보+피해 50%) + 노티파이 제거 몽타주 클론, missile_salvo.lua·dodge_counter.lua·통합 모의·양 테스트·Build-HelicopterLogicPak.ps1·Test-HelicopterRelease.ps1·NativeAssets/ZoeSalvoAnimations (DLL 불변 4537B0) | 00:44 빌드 실게임 2건 + 크래시 1건. 크래시: 동일 -1 AV, 로그가 시점을 특정 - 00:49:47.31 회피 굴림+반격 수류탄 생성과 00:49:47.37 살보 꺼내기(serial=9)가 동시 진행 중 사망. 8회의 살보는 무사했고 회피와 살보가 겹친 드문 박자가 사인 - 사용자 지정 설계("슈퍼아머 주고 회피 끄고 피해감소 50%")가 정확히 이 겹침 계급을 제거한다. 구현: (1) **살보 보호 창** - draw 성공 시 획득, stow(지연 포함)에서 해제. 슈퍼아머 = 헬기 탑승이 세션 검증한 리스 그대로(이동 SetBlowVelocityDisableFlag/SetLeanBackDisableFlag "ZSFMissileSalvo" + 반응 DisableLargeDown + 컨트롤러 AI IsIgnoreDamageRolling, 전 항목 원상 추적), 피해 50% = AdditionalEnemyReceiveDamageRate 0.50 스냅샷/복원(헬기 탑승 폴백과 동일 레버, 지상 전용이라 스택 없음). 회피 양보 = handle_direct_hit 최상단에 헬기 패스스루와 동형의 is_protection_window 게이트(굴림·수류탄이 창 안에서 시작 불가; 창 밖 회피는 종전대로). 회피 단독 테스트는 창을 스텁해 격리하고, 창 시나리오는 양보→창 닫힘 후 정상 굴림으로 재작성. (2) **소총 깜빡임 근본 제거(사용자 지시: 폴링 금지)** - 원인 확정: 스톡 draw 몽타주의 노티파이 3건(BP_AnimNotifyState_HiddenWeapon ×1, PalAnimNotifyState_WeaponControl ×2)이 재생 중 현재 무기를 되살림(fire 몽타주는 노티파이 0건 - 유일 원천). 게임 팩에서 두 몽타주를 추출(UnrealPak -Filter), UAssetWriter dump→JSON 치환(패키지·오브젝트 개명 + draw 의 Notifies 배열 비움)→build 로 모드 소유 클론 AM_ZoeSalvoDraw/AM_ZoeSalvoFire 를 생성(라운드트립 검증: 개명 완료·Notifies 0·SlotAnimTracks·SequenceLength·AS_ 시퀀스 참조 보존), NativeAssets/ZoeSalvoAnimations 에 저장(README 에 재생성 절차), LogicPak 스테이징+릴리스 필수 엔트리 4건 추가, 살보 상수를 클론 경로로 전환. 100ms 재단언 체인·발당 재단언 전부 삭제(되살릴 주체가 자산 수준에서 소멸). 전체 스택 테스트가 보호 창 5항목 획득/해제·회피 양보 판정(MISSILE_SALVO_PROTECTION_PASSTHROUGH)·클론 몽타주 재생을 단언. 전체 독립 테스트 PASS, LogicPak 재빌드에 몽타주 4파일 확인, 소스+pak 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-065446-27d352a9), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 살보 중 피격에도 플린치·다운·굴림 없이 몽타주 완주(슈퍼아머), (2) 살보 중 회피·반격 수류탄 무발동, 창 밖 회피 정상(양보 게이트), (3) 살보 중 받는 피해 절반, (4) 소총·런처 동시 노출 완전 소멸(노티파이 제거 - 핵심), (5) 크래시 무재현(굴림+살보 동시 진행 계급 제거), (6) 몽타주 클론 재생 확인(missile_montage_play_failed 부재). |
| 2026-08-20 07:05 | 몽타주 로더 결함 수정 + GrassBoss 무기 생성기 오버라이드 제거, missile_salvo.lua·Build-HelicopterLogicPak.ps1·Test-HelicopterRelease.ps1 (DLL 불변 4537B0) | 06:54 빌드 실게임 사용자 판정: 살보 모션이 미재생(가만히)이거나 재장전 모션이 보임. 로그가 원인을 확정 - fire_animation=false x16, draw_animation=false x4, missile_montage_play_failed 0건 = Montage_Play 에 도달조차 못 함. 원인: ensure_montage 가 load_asset 에 패키지 경로가 아니라 객체 경로를 넘긴 로더 결함. 스톡 몽타주 시절에는 플레이어가 항상 로드해 둔 자산이라 static_find 가 즉시 잡아 결함이 가려졌고, 클론은 아무도 선로드하지 않아 결함이 드러났다. "재장전 모션"은 사격 잠금 중 빈 탄창에 대한 AI 의 네이티브 재장전(우리 몽타주가 재생됐다면 발마다 stop-all 로 덮였을 것). 수정: ensure_montage 를 3단 로더로 교정 - static_find(객체) → load_packaged_object(패키지+이름; 헬기 핑크 텍스처의 pak 자산 검증 로더) → load_asset(패키지)+static_find, 실패 시 1회 WARN(missile_montage_asset_unavailable). **생성기 감사·제거**: BP_NPCWeaponGenerator_GrassBoss 오버라이드는 장착 시대에 커스텀 런처 클래스(ZoeMultiGuidedMissileLauncher_NPC)를 GrassBoss 무기 유형 맵에 등록하던 자산으로 확인(BuildJson NameMap). E1' 이후 무기 생성 0회·살보 CDO 는 모드 pak 의 BP 클래스에서 직접 로드하므로 완전한 유물이며, 조이 개체가 아니라 GrassBoss 클래스 전체(야생 보스 포함)에 걸리는 유일한 항목이었다. LogicPak deprecated 필터에 추가해 pak 에서 삭제하고 릴리스 기대 목록에서 제거(정확 일치 비교라 잔존 시 게이트가 실패한다). 재빌드 pak 검증: 생성기 부재·몽타주 4파일 존재. 이로써 모드의 모든 런타임 효과가 조이 인스턴스 + 모드 소유 자산 범위로 닫힌다. 전체 독립 테스트 PASS, 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-070511-1e2d04d5), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 살보 로그 fire_animation=true·draw_animation=true(핵심 - 로더 검증), (2) 꺼내기 모션 + 발마다 중화기 발사 자세 시인, (3) 가만히/재장전 겉모습 소멸(재장전은 몽타주 stop-all 로 덮임 - 잔존 시 별도 후보), (4) 야생 GrassBoss 무기 정상(스톡 생성기 복귀), (5) 소총·런처 동시 노출 무재현(노티파이 제거 클론이 이제 실제 재생됨). |
| 2026-08-20 07:17 | 꺼내기 완주·수납 모션·구르기 유예, missile_salvo.lua·통합 모의·p2_actual_missile_salvo_test·Build-HelicopterLogicPak.ps1·Test-HelicopterRelease.ps1·NativeAssets/ZoeSalvoAnimations(+AM_ZoeSalvoStow) (DLL 불변 4537B0) | 07:05 빌드 실게임 사용자 판정: 발사 자세 합격, (1) 꺼내기 모션 부재 - 로그는 draw_animation=true x4, 즉 재생됐지만 0.667초 몽타주가 700ms 첫 발의 stop-all 에 380ms 만에 잘려 핵심 구간이 안 보임 → 첫 발을 1050ms 로 늦춰 완주 보장, (2) 소총 복귀 모션 부재 → 스톡 AM_Player_Female_Draw_AssaultRifle 을 추출·클론(AM_ZoeSalvoStow, Notifies 2건 제거·개명, 라운드트립 검증) 후 정상 완료의 지연 수납에서만 재생(취소·회수·헬기 계열은 즉시 원상 복구 유지), (3) 구르기 중 트리거 시 맨손+허공 발사 → 사용자 지정대로 살보 예약 자체를 구르기 밖으로 유예: reserve 진입에서 is_dodge_rolling 이면 300ms 재시도 체인(최대 8회=2.4초, 구르기 창 800ms 를 덮음, 세대 토큰 가드, teardown 취소), 종료 즉시 무장. 부수 확인: BP_NPCWeaponGenerator_GrassBoss 제거의 헬기 영향 없음 - 헬기의 두 참조는 생성기의 WeaponActorBP 를 읽어 "정확히 돌격소총" 검증만 하며(탑승 기관총 복구 게이트) 소총 매핑은 스톡 생성기 원본 항목이라 무관, 쓰기 0회. 전체 스택 테스트가 구르기 중 무예약+roll_wait 300ms 예약+종료 후 무장·지연 수납의 소총 재꺼내기 몽타주 재생을 단언. 전체 독립 테스트 PASS, LogicPak 재빌드(몽타주 6파일), 릴리스 검사 PASS(+AM_ZoeSalvoStow·missile_salvo_roll_deferred 토큰, +pak 엔트리 2), 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-071732-834a86c6), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 꺼내기 모션이 눈에 보이는지(1050ms 완주), (2) 살보 종료 시 소총 재꺼내기 모션, (3) 구르기 중 살보 무발동·종료 직후 정상 무장(맨손 발사 소멸), (4) 발사 자세·동시 노출 무재현·크래시 무재현 유지. |
| 2026-08-20 07:28 | 기저 크래시 계급 특정(상류 UE4SS 훅 디스패처 경합) + 피격 훅 세션 스코프, service.lua·p3 테스트 2건 (DLL 불변 4537B0) | 07:20 크래시(crash_2026_08_20_07_20_41.dmp): 살보 시작 8초 전, 지상 교전·피격 중 사망 - 살보 코드 전체가 무관한 **기저 계급**임이 확정됐다(22:44 1차 크래시와 동일 프로필). 덤프 자체 해석: AV READ 0x4d, RIP=UE4SS.dll+0x950ed9(23:14 덤프의 +0x950240 과 같은 함수 영역), 폴팅은 워커 스레드 2개(121·163) 동시 진입, 게임 스레드 무관, 스택에 동일 프레임 반복 패턴. 이 지문은 UE4SS-RE#1372 와 정확히 일치: "피격류 고빈도 함수에 RegisterHook + 초기화 중 오브젝트 참조 → Lua 훅 디스패처가 Lua 진입 전에 무효 포인터를 역참조(pcall 무력) → 반복 프레임 콜스택, 보고 오프셋 0x94x~0x95xxxx" - 미해결 상류 버그. 검색된 통상 해법 bUseUObjectArrayCache=false 는 이 기계에 이미 적용돼 있었다(별개 결함). 우리가 가진 레버 = 핫 경로에서 우리 훅을 치우는 것: 모드의 최다 빈도 UE4SS 훅 zsf_helicopter_ai_damage_reaction(BP_AIADamageReaction:OnDamageReaction - 피격마다 발화, 창당 18~36회, 콜백 목적은 탑승 피격 처리뿐이라 지상에서는 즉시 반환하면서도 디스패처 경합 표면은 그대로 노출)을 **헬기 세션 스코프로 전환**: set_bp_state 가 수명을 소유 - ABSENT 이탈 시 설치, ABSENT 복귀 시 UnregisterHook(hook_registry:unregister 경유). 지상 전투에서 피격당 UE4SS Lua 디스패치가 0회가 된다. 잔여 노출은 저빈도 훅(partner_restriction 등)과 브리지 자체 경로로, 완전 해소는 상류 수정 또는 UE4SS 업그레이드 몫이라 재발 시 대응을 원장에 남긴다. p3 테스트 2건을 세션 스코프 계약(부트스트랩 미설치→세션 시작 설치→ABSENT 해제, 필수 훅 수 7→6)으로 갱신. 전체 스윕 PASS, 릴리스 검사 PASS, 0.6.0 재빌드·게임 프로세스 0 배포(백업 20260820-072857-05068e64), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 지상 전투·피격 세션에서 크래시 빈도(기저 계급의 통계 관찰 - 발생 시 dmp 파일명 보고), (2) 탑승 피격 반응 억제가 세션 중 정상(훅 스코프 이동 검증), (3) 07:17 빌드의 모션 3종(꺼내기 완주·수납 모션·구르기 유예)은 크래시로 미검증 - 이번 세션에서 함께 판정. |
| 2026-08-20 07:41 | 0.6.0 워크샵 릴리스 패키징 확정, Workshop/.workshop.json | 사용자 승인("됐다")에 따라 0.6.0 워크샵 배포 준비를 STEAM_WORKSHOP_RELEASE_PACKAGING_KO.md §13 순서로 완료. Info.json Version=0.6.0(기존), .workshop.json 변경노트를 8월 16일 최적화 후보 시절 문구에서 실제 0.6.0 내용(살보 무기 교체 제거 재설계·꺼내기/발사/수납 모션·직렬화·보호 창·신관 기폭·크래시 결함군 제거·훅 세션 스코프·성능 개선·기존 기능 유지)으로 갱신, last_published_version=0.5.0 유지(게시 성공 후 0.6.0 으로 갱신하는 것이 §13-10). 재스테이징·게이트 통과, 최종 산출물: Release/ZoeSupportFire-0.6.0-Workshop(스테이지) + 동명 .zip, ZIP_SHA256=1BF4C061BAE4C9D48358725506BF745769BF7831789C0A9EF8757BC96A31A682. 스테이지 검증: 구조 9항목(§8 평면 구조), main.lua log OFF·프로파일러 off, LogicMods pak 4,350,439B(살보 몽타주 3종 포함·GrassBoss 생성기 오버라이드 제거본), Native pak, PalSchema, 썸네일. 게시는 사용자 몫: 업로더에서 항목 3774098973 에 스테이지 내용물을 §12 평면 구조로 전달 후 게시, 성공 시 last_published_version 을 0.6.0 으로 갱신. 주의(§14 + 2026-08-16 사고 기록): 게시 후 본인이 항목을 구독하면 Workshop 설치가 개발 설치본을 덮어쓴 전례가 있으므로 개발 PC 에서는 구독을 피하거나 덮어쓰기를 예상할 것. |
| 2026-08-20 20:26 | P4 탑승 인터랙트 어댑터 + 지도 heading 프로브/폴백, service.lua `0558A8...518D` (LogicMods `7F315C...`·Native `6453B0...`·DLL `4537B0...` 불변), 0.6.1 미게시 테스트 스테이지 ZIP `B47BA3...8A9B` | 사용자 보고 3건(탑승 중 지도 방향·아이템 획득·조각상 상호작용 불가) 착수. 08:0x 세션 훅 스코프로 탑승 중 StartTriggerInteract 0회/도보 정상 발화를 실증해 전달 결함 계열을 특정, 짧은 탭만 Interact1 로 재생하는 탑승 어댑터와 후보 수·enable·캡슐 프로파일 진단, 지도 소스별 yaw 프로브(매 갱신)·프록시 폴백 수정을 담았다. 모의 39 + 헬기 테스트(신규 6건) + source-only/설치 검사 통과, 로컬 배포·INFO/프로파일러 재활성 완료. 실게임 판정 대기(조각상 F·줍기 F·탑승 중 지도 열기·보호 기준 회귀). 08:07 소환 4연속 boarding_clearance_unavailable 은 별도 조사 대상으로 기록만 남김. |
| 2026-08-20 20:47 | P4 판정 반영 2차 후보: SetPlayerStateMapInfo 이중 훅 + InteractDisableFlags 세션 해제, service.lua `71DE63...` (pak/DLL 불변), 0.6.2 미게시 테스트 스테이지 ZIP `9AD18A...601B` | 0.6.1 실게임 판정 확보: 탑승 4회 전부 candidates=0 + interact_enabled=false(플레이어 캡슐은 스톡 RidingCharacter) — 탑승 진입이 인터랙트를 플래그 비활성으로 남기는 상류 결함 특정. 지도는 기록 yaw 가 기체 방향과 일치하는데 화살표는 폰 yaw 를 따름 — 위젯 재해독으로 미훅 2차 화살표 기록자 `SetPlayerStateMapInfo`(~2 Hz) 특정, run13 불변 미스터리 해소. 후보는 2차 기록자 동일 pre 훅 + 확정 시점 플래그 정밀 해제(세션 이름 목록 한정 재해제, 하차 무복구)를 담았다. 모의 39 + 헬기 테스트 확장 + 릴리스/설치 검사 통과, 로컬 배포·INFO 재활성 완료. 실게임 판정 대기. |
| 2026-08-20 21:19 | 회피 전멸·살보 후 떨림·발사 위치 요동 조치, dodge_counter.lua·missile_salvo.lua·service.lua·p2/p3 테스트 (DLL 불변 4537B0) | 20:49~21:04 세션 사용자 판정 3건. 로그 전수 판독: (1) **회피 전멸** - dodge_start_failed_hit_preserved x23("GetCurrentAction 무효 UObject"/rolling_action_not_observed), 첫 실패가 3번째 하차(20:55:44) 직후 20:55:45 로 살보(20:55:59)보다 앞서고, 프로브는 WeaponUse 액션을 정상 관측(액션 시스템 자체는 건강) - 굴림 액션만 즉사. 유력 원인: IsIgnoreDamageRolling(피격 구르기 무시)의 고아 true - 한 번 새면 이후 모든 획득(헬기 리스·살보 보호)이 "이미 true = 외부 소유"로 오인해 owned=false 로 흡수, 영영 복원되지 않는다(세션 리스 짝 9/9·14/14 균형이라 이번 세션 유출원은 특정 불가 - native_ride_lost 복원 경로 의심). 조치 3중: (a) 굴림 즉사 시 플래그를 읽어 무소유 true 면 즉시 false 수리+증거 로그(dodge_rolling_flag_probe, 세션 예산 6회 - false 로 읽히면 가설 반증이므로 그 값이 다음 단서), (b) 헬기·살보 양쪽 획득이 무소유 true 를 고아로 판정해 소유권 회수(original=false) → 다음 복원이 지상 기본값으로 되돌림, (c) p3 소유권 테스트를 회수 계약으로 갱신. (2) **살보 후 조준 떨림·사격 불가** - shooting_disabled=false x40 으로 잠금 잔존 무혐의, 유력 원인은 수납 몽타주(stop-all)가 잠금 해제 직후 재개된 AI 사격 몽타주를 밟는 순서 - 사격 잠금·보호 창 해제를 수납 몽타주 종료 뒤 750ms 원샷(combat_release)으로 이연(정상 완료만; 취소·회수·헬기는 즉시 복원 유지, observe 고아망은 예약에 양보). (3) **미사일 발사 위치 요동** - 발마다 조준 재수행이 몸 회전·원뿔 경계와 상호작용해 발사구가 널뜀 - 조준을 살보당 1회(첫 발)로 축소, 이후 몸을 따라 자연 회전. 참고: salvo_start 17 vs finish 14 불일치는 missile_salvo_startED(부트스트랩 공지) 오검출로 판명 - 살보 14/14 완결, 잔존 창 없음. 전체 독립 테스트 PASS(지연 combat_release·회수 계약 반영), 릴리스 검사 PASS, 0.6.2 재빌드·게임 프로세스 0 배포(백업 20260820-211955-7da1cc8f), 배포본 INFO+ZSFPERF 재활성. 판정: (1) 회피 반격 부활(핵심 - dodge_rolling_flag_probe 로그의 flag 값 보고 요망), (2) 살보 종료 후 소총 사격 정상 재개·떨림 소멸, (3) 4발 발사 위치 안정, (4) 크래시 무재현·기존 기준 유지. |
| 2026-08-20 21:23 | P4 3차: 지도 소스 ControlRotation 교체 + 탭 오버랩 센서스 + FindRiderByRidingActor 검증, service.lua (pak/DLL 불변), 병행 세션 회피/살보 수정(5641ba2)과 통합한 0.6.3 미게시 테스트 스테이지 ZIP `4D448F...F3CD0` | 0.6.2 실게임 판정: Default 플래그 해제 유효(9회 전부 enable=true, 차단자는 바닐라 Default 슬롯) — candidates=0 지속으로 결함이 후보 등록 하나로 좁혀짐. 지도 이중 훅 정상, "가끔 맞음"의 정체는 시각 소스의 호버 동결·이중 interp 지연으로 특정 — 바닐라 의미론(카메라 yaw)으로 소스 교체, run14 기각은 미훅 2차 기록자 시기의 오염 판정으로 무효 처리. 모의 39 + 헬기 테스트 확장 + 릴리스/설치 검사 통과, HEAD=배포 일치 확인, INFO 재활성. 실게임 판정 대기(지도 상시 카메라 방향·탭 시 오버랩/라이더 해석 수치). |
| 2026-08-20 21:41 | P4 4차: 지도 아이콘 신원을 Is Local → MapInfo PlayerName 대조로 교체, 결과별 카운터, service.lua (pak/DLL 불변), 0.6.4 미게시 스테이지 ZIP `C46BD2...4C93` | 0.6.3 실게임 판정 2건. (1) rider_resolution=player 확정 — 월드 역방향 라이더 해석은 정상이라 "탑승 인식 불가" 가설 기각, 상호작용 잔여 결함은 후보 등록만 남음(이번 세션 탑승 중 F 탭 없음 → 센서스 수치는 다음 탭 대기). (2) 지도 "한참 기다리면 한 번 수정"의 원인 특정 — 로컬 아이콘이 Is Local=false 상태로 갱신되는 호출을 종전 훅이 원격으로 오인 스킵했고, 스킵된 본문은 비보정 스톡 MapInfo 회전을 그대로 그림(스킵=오답 기록, 통과=정답 기록의 교대가 간헐 수정의 정체). 신원을 PlayerName 대조로 바꿔 Is Local=false 호출도 파라미터만 교정하고(플립 불필요 분기 신설), 진짜 원격(이름 불일치)만 스킵한다. probe 결과별 누적 카운터를 heading 로그에 실어 다음 실행이 스킵/교정 비율을 수치로 판정한다. 모의 39 + 헬기 테스트(신원 4케이스 추가) + 릴리스/설치 검사 통과, 배포=소스 일치, INFO 재활성. |
| 2026-08-20 21:57 | 전투 인계 1차(병행 세션 컨텍스트 만료로 이관): 교전 게이트 + 살보 정지 lease, native_target_observer.lua·missile_salvo.lua·salvo_stillness.lua(신규), 0.6.5 미게시 스테이지 ZIP `85F965...F837` (pak/DLL 불변) | 21:2x 세션 판정 4건 인계. 로그 해부: 첫 표적 사망(21:28:05) 후 AttackForEnemy 가 중립 "?" 팰을 새 표적으로 지정(21:28:25)했고, probe_current_action_target 이 조이의 현재 액션 표적(그 중립 팰)을 15초 쿨다운마다 재수락해 살보 3~5를 재예약 — "전투 끝났는데 계속 사격"의 전체 경로 특정. (1) hate 기반 교전 게이트: 표적의 hate 최고 대상이 조이/트레이너를 향하거나 조이의 hate 가 표적을 향할 때만 수락, 중립은 거부 + AttackForEnemy pre 파라미터 무효화(pcall, 실패 시 관찰 전용), hate 판독 불가면 fail-open 으로 정상 전투 무영향. 양쪽 수락 경로(훅+프로브)에 동일 적용, 주소별 1회 INFO + neutral_target_rejections 카운터. (2) 살보 창 정지: 보호 창 동안 조이 controller ActionsComp Tick 을 lease 로 정지(켜져 있던 것만 소유, 헬기 lease 존중)하고 잔여 속도 1회 제거 — 발사 창의 달리기·런처 덜렁·자세 붕괴 차단, 해제는 다른 복구보다 먼저. 무변이 릴리스 게이트(SetComponentTickEnabled 토큰 금지)를 지키려 정지 lease 는 salvo_stillness 모듈로 분리. 게이트 6케이스+lease 3케이스 신규 테스트 포함 전체 통과, 배포=소스 일치, INFO 재활성. 실게임 판정 대기: 중립 팰 무시(거부 카운터), 살보 중 정지·자세, 전투 종료 후 사격 중단, 투사체 방향(정상 전투에서 재확인). |
| 2026-08-20 22:09 | 전투 인계 2차(크래시 대응): 게이트·정지 lease 를 훅 스택 밖으로 이전, missile_salvo.lua·native_target_observer.lua, 0.6.6 미게시 스테이지 ZIP `1B57B8...CF39` (pak/DLL 불변) | 크래시 2건 정리: 20:54 덤프는 0.6.2 시절(전투 수정 이전) 발생으로 기저 UE4SS 훅 디스패처 계급의 지속 재발이 확정됐고, ~22:01 Epic 다이얼로그 크래시(-1 읽기, UE4SS 프레임 최상단)는 0.6.5 지상 교전·피격 중 발생. 0.6.5 는 AttackForEnemy pre 훅 콜백 안에서 hate 판독(ProcessEvent 재진입)과 — 훅 경유 arm 시 — draw/acquire_protection 의 정지 lease(AI ActionsComp Tick 조작)를 동기 실행했는데, 이는 기저 경합의 표면을 키우는 위치라 전부 예약 경로로 이전했다: 훅 콜백은 0.6.4 이전과 동일하게 복원(게이트·파라미터 무효화 없음), 교전 게이트는 쿨다운 프로브(기존)와 첫 발사 직전(fire_next_shot, +1.1s 예약)에서만 평가, 중립이면 표준 쿨다운 시작 후 CANCELLED - 표적이 반격해 hate 가 생기면 다음 주기가 정상 교전. 정지 lease 도 첫 발사 직전 획득으로 이동(missile_salvo_hold_still 로그), AttackForEnemy 파라미터 무효화는 폐기(거부는 관찰 전용) - 스톡 소총의 중립 사격은 미해결로 남기고 안전한 억제 경로를 별도 과제로 둔다. 신규/기존 테스트 전체 통과, 배포=소스 일치, INFO 재활성. 런처-모션 정렬은 정지 lease 적용 후 그림 기준으로 다음 후보에서 그립 오프셋 튜닝 예정. |
| 2026-08-20 22:30 | 전투 인계 3차(연출·간헐 소총): 런처 그립 오프셋 + 살보 종료 +3초 소총 상태 프로브 + 해제 실패 소유 유지, missile_salvo.lua, 0.6.7 미게시 스테이지 ZIP `0787D0...FBEBE` (pak/DLL 불변) | 사용자 스크린샷 2장 판정: 런처 후면 발사관 뭉치(그립 뒤 X=-54, 스켈레톤 실측)가 유휴·피격 자세에서 얼굴을 침범 - 부착 상대 오프셋 X+20/Z-4 로 후면을 머리에서 뗌(피격이 발사 몽타주를 끊는 0.5초 플래시는 다음 발사가 자체 복원하며, 완전한 움찔 억제는 훅 표면 증가 없이는 불가라 보류). 간헐 "런처 뒤 소총 불능"은 22:1x 세션 18회 살보 전부 해제 정상(18/18 쌍 일치)이라 플래그 고착 단독으로 설명 불가 - 발생 순간을 잡도록 완료 살보마다 +3초에 무기 클래스·현재 액션·AI 틱·잔존 잠금/보호를 남기는 missile_salvo_post_release_probe 추가(정리·회수 경로는 예약 안 함, teardown 위생 테스트로 검증). release_rifle_fire 는 반사 실패 시 소유를 유지해 observe 고아 안전망(protection 포함 확장)이 재시도한다. 전체 테스트 통과, 배포=소스 일치, INFO 재활성. |
| 2026-08-20 23:02 | 크래시 계급 근본 확정·수정: 브리지 업데이트 스레드 Lua 전면 제거, zoe_damage_bridge.cpp, 새 DLL `E8CF7A...8846`, 0.6.8 미게시 스테이지 ZIP `02FB6D...36AE` (Lua·pak 불변) | **기존 "상류 UE4SS 훅 디스패처 경합" 판정 폐기.** 덤프 3개 전수 UNWIND_INFO 언와인드(스크래치 도구, 구판 덤프 +0x950240/+0x950ed9 재현으로 파서 검증) 결과: 사망 스레드는 매번 게임 스레드가 아니라 **UE4SS 모드 업데이트 스레드**이며, 경로는 on_update → pull_action_gate_context → ZSF_NativeActionGateContextV2 lua_pcall → Lua VM 내부(ltable 조회 / traceback 중 luaH_next / userdata __index 디스패처 +0x18 null 참조)다. 동시 시각 게임 스레드는 피격 훅의 ZSF_NativeDamageRouteV2/DecisionV2 로 같은 lua_State 안에 있었고 UE4SS 의 API 단위 락에 블록돼 있었다 — 두 OS 스레드가 한 lua_State 를 펌핑한 전형적 오염이라 사망 RIP 이 매번 달랐던 것(−1/0x4d/0x63/0x18). +0x950xxx 는 훅 디스패처가 아니라 정적 링크된 Lua 5.4 ltable.c 내부로 판명. 2026-08-18 "액션 훅 내 Lua 재진입 크래시" 관찰도 같은 교차 스레드 경합의 오독으로 재판정(동일 스레드 중첩 Lua 는 피격 경로가 상시 안전 수행). 상류 조사: 설치본은 최신 실험판(c838a8ac)이고 #1372 는 미해결·무관 확인. **0.6.8 수정**: on_update 는 원자 요청 플래그만 세우고, 게임 스레드 인라인 훅 4곳 진입부의 service_lua_requests_on_game_thread() 가 ready 통지·게이트 풀을 대신 수행 — lua_State 는 게임 스레드 단독 펌핑이 불변식이 된다. on_lua_start_self 의 직접 통지도 플래그로 대체(통지 전까지는 설계된 반사 폴백이 피해 계약 유지). 모의 39 + 릴리스/설치 검사 통과, 3위치 DLL 해시 일치, INFO 재활성. 실게임 판정 대기: 전투·회피 폭풍에서 크래시 무재현이 유일 판정 기준. |
| 2026-08-20 23:13 | 살보 자세 근본: 첫 발 직전 몸-표적 일회 정렬 + 꺼내기~첫 발 유휴 공백 충전, missile_salvo.lua·살보 테스트 계약 개정, 0.6.9 미게시 스테이지 ZIP `AB37A1...E356` (pak/DLL 불변) | 사용자 스크린샷 판정(보스전): 런처만 월드 조준되고 몸은 딴 곳을 봐 자세 붕괴 - 원인은 몸 회전의 소유자 부재. 정지 lease 가 창 동안 AI 회전 소유권을 비우므로 첫 발 직전 K2_SetActorRotation yaw 일회 스냅(피치·롤 0)이 소유권 경합 없이 성립 - 00:25 의 상시 스냅 기각과 구별되는 일회·정지 창 한정 계약으로, "살보 무회전" 보호 테스트를 "정확히 1회·yaw 만" 계약으로 개정해 상시 스냅 재발은 계속 차단한다. 꺼내기(0.667s)와 첫 발(1.05s) 사이 0.4s 유휴 공백은 680ms 시점의 발사 몽타주(AM_Player_Female_Fire_HeavyWeapon 클론, 2s) 선행 재생으로 충전 - 노티파이 없는 클론이라 포즈 외 부작용 없음, 첫 발 재시작이 이어받음. 그립 오프셋 X+20/Z-4 유지(정렬 후 재평가). 전체 테스트 통과, 배포=소스 일치, INFO 재활성. 판정 대기: 살보 중 몸이 표적을 보는지, 꺼내기~첫 발 자세 연속성, 런처 그립 밀착도(스크린샷 1장이면 오프셋 미세 조정 1회로 마감). |
| 2026-08-20 23:25 | 살보 연출 4차(견착) + 정지 헛복구 수리, missile_salvo.lua·salvo_stillness.lua·테스트, 0.6.10 미게시 스테이지 ZIP `8E6DF8...976B` (pak/DLL 불변) | 사용자 지정: 미사일런처는 어깨 견착 형상이 목표(발사관이 카메라를 향한 것 자체는 표적 방향이라 무관). (1) 견착 월드 배치 - 손 소켓 추종은 몽타주·피격 상태에 따라 허리 들림·얼굴 침범으로 무너지므로, 등장·조준 정착(680ms)·첫 발 조준 시점마다 액터 좌표계 오른어깨 자리(전방+10/우+16/상+6, 발사관 중심선은 그립+23이라 어깨선+29)에 런처 그립을 월드 배치한다. 그립 상대 오프셋(X+20/Z-4)은 배치가 대체해 0으로 회귀. (2) "쏘고 나서 벌벌 떨며 정지"의 원인 실측 - +3초 probe 가 살보 3·4에서 protection_released 이후에도 actions_tick_enabled=false + 동결된 FrontDashForLeave/Stun 액션을 포착(창 중 컴포넌트 교체·해제 실패로 lease 복구가 현재 컴포넌트에 닿지 않는 사례). release_and_repair 가 lease 복구 후 현재 ActionsComp 의 꺼진 Tick 을 검증·수리하고(헬기 소유 정지는 무접촉), protection_released 에 restored/repaired 결과를 실어 다음 세션이 수치 판정한다. 신규 수리 테스트 3케이스 포함 전체 통과, 배포=소스 일치, INFO 재활성. 판정 대기: 어깨 견착 형상(스크린샷 1장이면 상수 1회 미세조정), 살보 후 즉시 전투 복귀(떨림·정지 소멸), stillness_repaired 발화 여부. |
| 2026-08-21 00:40 | 근본 원인 3건 일괄 수정(0.6.11): 견착 자세를 애니메이션에 반환(AM_ZoeSalvoHold 신규 pak 에셋 + 월드 배치 전면 삭제·게이트 금지), 첫 소환 15초 침묵 제거(FIRST_HOSTILE_SETTLE 2초), 구르기-사격 분리(공격 소유자 양보 + 연출 쿨다운 4초 + 무조건 무효화). missile_salvo.lua·dodge_counter.lua·salvo_stillness.lua·게이트·테스트·목 동시 개정, 스테이지 ZIP `78CEDF...8DE7` (DLL 불변 E8CF7A) | 0.6.10 실게임 로그(23:27 세션, 살보 14회)+스크린샷 판정으로 원인 3건 특정. (1) **허리 부유·손 미파지의 진짜 원인은 자세 소유자 부재**: 팔월드의 런처 파지는 무기 타입이 고르는 베이스 포즈(AS_Player_Female_Aim_MissileLauncher)인데 살보는 소총 포즈 그대로였고, 유일한 자세 몽타주(draw, UpperSlot)를 680ms 의 발사 몽타주(AdditiveSlot 반동 델타, stop-all)가 밟아 팔이 유휴로 낙하 - 월드 배치는 캡슐 중심(=허리)+6 기준 원샷이라 증상만 이동시켰다. 수정: AS 조준 시퀀스를 감싼 UpperSlot 루프 클론 AM_ZoeSalvoHold 가 680ms 부터 창 내내 자세 소유(발마다 Montage_IsPlaying 재확인), 발사 몽타주는 stop-all 없이 겹침, 월드 배치·회전 쓰기는 삭제 후 릴리스 게이트 금지 토큰으로 봉인, 정렬 노브는 소켓 공간 그립 오프셋 1개. 부수: SetOverrideWeaponType(14)/ResetOverrideWeaponType lease-프로브(missile_salvo_pose_probe)로 스톡 베이스 포즈 전환 여부를 계측(홀드가 주 메커니즘, 오버라이드는 판정용 - 조이 애니 맵 구조상 무효 가능성 높음), 몽타주 재생 길이 로그(missile_montage_length, 0.0=슬롯 사망). (2) **전투 중 첫 소환 멍때림 = 월드당 1회 15초 초기 쿨다운**(로그: 소환 77ms 만에 표적 ALLOW 후 15.01초 완전 침묵): FIRST_HOSTILE_SETTLE 2초로 교체. (3) **살보 후 소총 침묵 = 구르기 폭풍**(로그: 해제 직후 10초에 구르기 5회, BP_NPCAction_WeaponUse_C 강제취소 2회 - 8dd8443 정지 수리는 14/14 정상 작동 확인): 구르기가 WeaponUse 소유 슬롯을 절대 선점하지 않고(양보), 연출 쿨다운 4초/1회 상한, 회피 무효화는 구르기 성패와 무관하게 무조건 적용(피격 보존 폴백 은퇴 - dodge_nullified_without_roll 로 계측). 부가 프로브: 잔탄 0 미스터리용 GetMagazineSize/GetInventoryBulletCount, 정지 lease 획득 사유(acquired/already_disabled/실패 분별). 전체 오프라인 테스트 통과(살보·회피 신규 계약 케이스 포함), 릴리스 게이트 PASS(필수·금지 토큰 개정 동반), 게임 프로세스 0 배포, 설치본 2곳 INFO 재활성. 판정 대기(수치): 살보 스크린샷 - 양손 파지·발사관 우어깨·허리 부유 무 / 모든 missile_montage_length>0 / pose_probe 의 anim_info_changed 값 / 전투 중 첫 소환 ALLOW→salvo_start ≤3초 / 살보 사이 소총 사격 재개 + WeaponUse 선점 이벤트 0건 + 구르기 ≤1회 per 4초 + 보스 압박 하 dodge_nullified_without_roll>0 / protection_released 의 pose_override_reset=true 전건 / magazine_size·inventory_bullets 값 / 크래시 무재현. |
| 2026-08-21 06:45 | 0.6.11 첫 실행 크래시 근본 조치(0.6.12): 포즈 오버라이드 프로브 전면 삭제 + 해당 리플렉션 계열 게이트 금지, missile_salvo.lua·게이트·살보 테스트, 덤프 보존 Evidence/crashes/20260821-063508-pose-probe, 스테이지 ZIP `2A4744...4D8B` (pak·DLL 불변) | 실게임(06:35, 전투 중 첫 소환): 2초 정착은 설계대로 작동(표적 ALLOW 06:35:06.342 → salvo_start 06:35:08.356, Δ2.01초)했으나 `missile_launcher_draw_started`(08.3561) 직후 로그 종단, 게임 AV(read 0x34ec6ff0003). 덤프 확증: UEMinidump 08.47 생성(draw_started +110ms 동기), **크래시 스레드 GameThread**(교차 스레드 계급 아님), PCallStackHash 7B6CB24604FB893ECF3A5D3A7D4CE9977CCB5D6F, 스택 = 게임 훅 디스패치 → UE4SS Lua 체인(중첩 Lua 사이클 다수) → **Lua 발 UFunction 호출(UE4SS+26ef37 → Palworld+364dccd)이 게임 코드 5프레임(+357c4d9→+2ae5b0b→+b94977→+33cd029)에서 AV**. draw_started 와 pose_probe 로그 사이 구간에서 0.6.10 대비 유일한 신규 네이티브 표면 = 포즈 프로브 블록이고, 그 첫 호출이 TMap 다수를 담은 구조체를 값으로 반환하는 애니메이션 정보 조회(이 저장소 전례 없는 호출 형태), 2차 호출은 타입 14 오버라이드 기록 후라 조이의 애님 맵에 없는 타입의 에셋 해석 경로도 용의선상 - 어느 변형이든 가해자 집합은 프로브 블록 내부로 닫힌다. 조치: 프로브 블록(정보 조회 2회·오버라이드 set/reset·pose lease·pose_probe 이벤트) 전면 삭제 - 자세 주 메커니즘은 처음부터 홀드 몽타주였으므로 기능 손실 0. 게이트에 금지 3토큰 신설(lua_missile_salvo_pose_probe_present). 살보 테스트는 오버라이드 표면 무접촉(0회)을 단언으로 반전. 미검증 잔여: AM_ZoeSalvoHold 는 크래시가 reveal 이전이라 아직 한 번도 재생되지 않았다 - Montage_Play 는 실증 3클론과 동일 계열이고 길이 0.0 로그가 실패를 특정한다. 전체 오프라인 테스트 통과, 게이트 PASS, 배포, INFO 재활성. 판정 대기: 직전 엔트리의 수치 목록에서 pose_probe 항목만 제거하고 동일(견착 스크린샷 / montage_length / 첫 소환 Δ≤3초 / 살보 간 소총 재개·구르기 상한 / 크래시 무재현). |
| 2026-08-21 07:25 | 0.6.12 실게임 판정 반영 3건(0.6.13): 즉시 무장(초기 지연 삭제), 전신 견착(AM_ZoeSalvoHoldFull, DefaultSlot), 회피 우선 복원(4초 상한 단독) + **사격 불능의 진짜 뿌리 = 재점화 부재 판정·수정**(native_reengage_nudged). missile_salvo·dodge_counter·native_target_observer·게이트·테스트, 스테이지 ZIP `8A6EB4...E912` (DLL 불변) | 0.6.12 실게임(06:47, 5살보 20미사일 무크래시): 크래시 소멸·홀드 몽타주 재생 확인(montage_length: draw 0.667/hold 1.367/fire 2.0/stow 0.667 - 슬롯 사망 0건), 정지 복원 5/5. 사용자 판정 3건+탄창 프로브 판정: (1) 소환 즉시 교전 요구 - 2초 정착도 대기다: 초기 지연 블록 자체를 삭제, 첫 적대 관측 즉시 무장. (2) 견착 상체는 합격이나 **하체가 일반 서기와 섞임**: 홀드가 UpperSlot 이라 다리가 베이스 포즈로 남던 것. 조이 자신의 스톡 몽타주 4종(수면/앉기/식사/작업)이 전원 DefaultSlot 사용 - 그녀의 AnimBP 에 전신 슬롯 실재 증명 - 동일 조준 시퀀스의 DefaultSlot 클론 AM_ZoeSalvoHoldFull 신설, 런타임은 전신 우선·길이 0 이면 상체 폴백. (3) 회피가 사격보다 우선(사용자 지정): 공격 소유자 양보 삭제, 구르기는 무엇이든 선점하되 4초당 1회 상한이 굶주림을 단독 방지, 상한 중 회피도 무효화는 적용. (4) **탄창 0 판정 완료 - 코스메틱**: magazine_size=15/잔탄0/보유0 은 발사 중인 일반 NPC 소총(BP_AssaultRifle_NPC)과 동일 구성(IsUnnecessaryDynamicData=true, 동적 탄약 데이터 자체가 없음 - CDO 바이트 대조), NPC 사격 경로(PalAIActionCombat_Standard→WeaponUse 몽타주)는 탄약 카운터를 아예 참조하지 않고, 0/15 표시로 정상 사격한 과거 기록 존재(Knowledge 08-08). **사격 불능의 진짜 뿌리는 ed54601 이 지운 재점화**: 살보 창이 닫혀도 WeaponUse 가 조준 단계에서 맴돎("떨면서 사격 안 함"). 2026-08-09 실게임 PASS 기록(native-owner-action-restore)의 경로를 관찰자 모듈로 이식 - 완료 해제 직후 AttackForEnemy(표적) 재주입 + 살아 있는 전투 부모 액션에 SetTargetAndNextAction/StartNextAction_Event 로 무기 사용 액션 재요청(무기·탄약 무접촉, 취소 경로는 무발화). 프로브에 shooter bIsShooting 추가. 부수 발견(비긴급): LogicMods 의 DT_ItemDataTable 전체 사본이 현 빌드 대비 3행 낡음(무기 무관) - 추후 재생성 권장. 전체 테스트·게이트 PASS, 배포, INFO 재활성. 판정 대기(수치): 소환→첫 살보 ≤1.5초 / 스크린샷 - 다리 벌린 전신 견착(hold_missile_launcher_full 길이>0, 폴백 미발화) / 살보 후 소총 실사격 재개(native_reengage_nudged 발화 + 사격 몽타주/탄환, shooter_is_shooting=true 표본) / 구르기 선점 복원 + ≤1회 per 4초 / 크래시 무재현. |
| 2026-08-21 07:52 | 보스룸 진입 크래시 근본 수정(0.6.14): **디투어 시그니처 확장** - 후킹 5종 전부 4-레지스터(rcx/rdx/r8/r9) 선언·원형 전달, PlayAction 게이트 클래스 판정을 반환 액션 객체 읽기로 교정. zoe_damage_bridge.cpp 재빌드(DLL D0536E, 26624B), 덤프 보존 Evidence/crashes/20260821-072337-playaction-hook, 스테이지 ZIP `02F95B...45DF` | 실게임(07:23, 조이 소환 후 보스룸 상호작용): 월드 전환 → 재소환 → dodge_native_bridge_ready(37.0446) → 50ms 뒤 GameThread AV read -1. 3중 병렬 포렌식(덤프 언와인드+.pdata / 브리지 소스 감사 / 로그 타임라인)의 교차 종합, 신뢰도 ~92%: **play_action_hook 의 타입 선언이 실제 ABI 보다 좁았다**(2인자 선언, 실제 PlayAction 은 R8 에 액션 UClass 운반). 훅 진입부의 Lua 펌프가 휘발성 R8 을 파괴(덤프: R8=0x7ffffffffffffffc, 올바른 클래스 0x217cf560780 은 호출자 스택 [rsp+0x48]에 온존)한 채 원본을 불러, 원본 내부 IsChildOf 워크가 비정규 주소를 읽고 사망(Palworld+2bcd40b, main+2449 리턴). 수 주 무증상의 이유: 대부분의 액션은 3인자 선언된 ByType 경로 + 유휴 펌프는 R8 무접촉 - "직접 PlayAction + R8 클래스 + 펌프가 실제 Lua 를 서비스"의 3중 우연(=브리지 ready 직후 첫 소환/재소환 창)이 필요했다. 오늘 두 국면 모두 그 창이다. **부수 결함 동시 교정**: 게이트가 RDX 슬롯을 클래스로 오인해 역대 클래스 매치 0건이던 것을 반환 액션의 실제 클래스 읽기로 교체(과거 "게이트 발화·제거 0" 미스터리 해명). 배제된 가설: 크로스스레드(단일 스레드 확증), ready 핸들러 UE 부작용(이 세션 NATIVE_ONLY_FAIL_CLOSED - UE 호출 0건 로그 확증), UE4SS 훅 플러시(06:47 세션이 동일 플러시 생존). 게이트 PASS, 배포(설치 DLL 해시 D0536E 확인), INFO 재활성. 판정 대기: 보스룸 재현 시나리오(소환→진입) 무크래시 / 0.6.13 항목(즉시 살보·전신 견착·재점화 후 실사격·회피 우선) 동시 채점 / 탑승 세션에서 gate class_matches 최초 비영(신규 활성 경로 주시). |
| 2026-08-21 08:02 | 0.6.14 실게임 판정 반영(0.6.15): 정지 lease 등장 시점 선획득, 홀드 시작 1000ms(꺼내기 완주 후), 수납 직전 홀드 0.1s 컷, 소켓 공간 반동 킥, 회피 상한 2초(사용자 지정), MaxWalkSpeed 프로브. missile_salvo·dodge_counter·테스트, 스테이지 ZIP `CD0B16...9ADA` (pak·DLL 불변 - DLL D0536E 유지) | 0.6.14 실게임: **크래시 소멸**(디투어 4-레지스터 확장 판정 합격). 사용자 판정 4건: (1) 살보 중 미끄러짐 - 정지 lease 가 첫 발(1.05s)에야 걸려 그 전엔 걸어다니는 다리 위에 전신 자세가 얹힘: 등장(320ms) 예약 콜백에서 선획득(hold_still 에 at=reveal/first_shot 필드), 첫 발 획득은 폴백. (2) 전환 연출 소실 - 전신 홀드(DefaultSlot)가 680ms 에 시작돼 꺼내기(987ms 완주) 후반과 상체 슬롯을 덮음: 홀드 시작을 1000ms 로 이동, 첫 발(1050ms)의 재확인이 안전망. (3) 소총 복귀 후 잠깐 미끄러짐 - 전신 홀드 블렌드아웃 잔존: 수납 몽타주 직전 Montage_Stop 0.1s 로 명시 컷, 하체 로코모션 즉시 복귀. (4) 발사 반동 소실 - 전신 슬롯이 가산 반동 레이어를 가림: 발사 순간 그립 소켓 공간 킥(X-6/Z+1.5, 120ms 후 원위치, 월드 좌표 무접촉 - 게이트 금지와 무관, apply_grip_transform 공유 헬퍼). 과거 "기계 반동 단독" 기각과 달리 이번엔 전신 견착 자세 위의 보조 채널이다. (5) 회피 상한 4→2초(사용자 지정). (6) "이동속도 느려진 기분" - lease 는 속도 무접촉이므로 post_release_probe 에 MaxWalkSpeed 실측 추가(기준 이탈 시 외부 원인 판정). 전체 테스트·게이트 PASS, 배포, INFO 재활성. 판정 대기(수치): 살보 전 구간 제자리 고정(미끄러짐 무) / 꺼내기·수납 모션 가시 / 발마다 런처 반동 킥 가시 / 소총 복귀 즉시 정상 보행 / max_walk_speed 값 일정 / 구르기 ≤1회 per 2초 / 무크래시. |
| 2026-08-21 08:16 | 0.6.15 실게임 판정 반영(0.6.16): 초기 정착 5초 복원(사용자 지정), 소총·런처 동시 노출 방어(지연 스폰 재숨김), 소켓 킥 은퇴 → 무기 고유 리로드 펌프 몽타주(AM_ZoeSalvoPump 신규 pak 에셋, ReloadBullet 마커 구간 배속 재생), 재점화 hate 게이트, MaxWalkSpeed 판독 경로 교정. 스테이지 ZIP `22D08C...2F03` (DLL 불변 D0536E) | 사용자 판정 4건: (1) "시작하자마자 런처로 바뀜" - 즉시 무장(0.6.13) 회귀 지정: FIRST_HOSTILE_SETTLE 5.0초 복원, 소환 직후엔 소총 교전이 먼저. (2) 첫 살보에 소총·런처 동시 노출 - 소환 직후 무장에서 draw 시점에 소총 액터 미스폰(경합)으로 숨김 실패 판정: ensure_rifle_hidden 이 등장·첫 발 시점에 늦게 온 소총을 재숨김+사격 잠금(5초 정착 자체도 경합 제거). (3) 소켓 킥 "무기만 까딱거려 어색" - 은퇴. 대체: 스톡 다연장 런처 리로드 몽타주의 노티파이·분기마커 제거 클론 AM_ZoeSalvoPump(DefaultSlot, 길이 3.33s/RateScale 0.6)를 발사마다 ReloadBullet 마커 직전(1.9s)부터 배속 2.0 재생 - 발사 순간 "레버를 당기는" 게임 제작 모션. (4) "안 뛰고 걸어만 다님" - 0.6.15 의 MaxWalkSpeed 프로브가 unreadable(직접 프로퍼티 접근 실패): member 판독+GetMaxSpeed 폴백으로 교정. 유력 기전 차단: 재점화 넛지가 끝난 전투의 낡은 표적으로 AttackForEnemy 를 재주입하면 전투 보행이 고착될 수 있어, hate 게이트(target_in_combat_with_us)를 넛지 앞에 배치 - 살아 있는 교전에만 재점화(native_reengage_skipped 로 계측). 전체 테스트·게이트 PASS, pak 재빌드, 배포, INFO 재활성. 판정 대기(수치): 소환→소총 교전 먼저·첫 살보 ~5초 / 소총·런처 동시 노출 무 / 발사마다 펌프 모션 자연스러움(어색하면 PUMP_START/RATE 상수 1회 보정) / max_walk_speed 수치 판독 성공·기준 일치 / reengage_skipped 발화 상황 기록 / 무크래시. |
| 2026-08-21 20:14 | 0.6.16 실게임 판정 반영(0.6.17): 발사 모션을 게임 유일의 비가산 견착 발사 애니로 교체(AM_ZoeSalvoFireFull = 에그런처 파트너 스킬 발사 클론, DefaultSlot, 1.333s, 배속 2.2), 펌프·가산 발사 몽타주·발마다 홀드 재확인 전부 은퇴(단일 몽타주 체계), 소총 겹침 근본 대체(스톡 SetHiddenAttachWeapon 이름 플래그 lease), 속도 프로브 3단 폴백+실패 지점 로그. 스테이지 ZIP `A597D9...FAC2` (DLL 불변 D0536E) | 사용자 판정 4건: (1) 5초 정착 - 0.6.16 반영분 유지 확인. (2) 첫 살보 소총·런처 동시 노출 잔존 - 5초 정착으로 스폰 경합은 사라졌으나 이제 소환 직후 실제로 소총을 쏘는 중이라(재점화 효과) 게임 사격 로직이 액터 숨김을 되살리는 것으로 판정: 스톡 부착 무기 숨김 플래그(SetHiddenAttachWeapon, 벌목·채광 액션 프리미티브)를 draw·ensure 에서 걸고 수납이 해제(lease - 고아망·프로브 포함). (3) "사격이 왜 장전 모션" - 정당. 탐색 결과 런처류 발사 AS 는 전부 가산 델타(HeavyWeapon/GrenadeLauncher/SkyGrenade 모두 AAT_RotationOffsetMeshSpace - **기존 AM_ZoeSalvoFire 가 안 보이던 이유 그 자체**)이고, 인간 스켈레톤 유일의 비가산 견착 발사는 에그런처 파트너 스킬 발사(1.333s) - 노티파이(Ak 사운드 1건) 제거 클론 AM_ZoeSalvoFireFull 로 교체. (4) "2발째쯤 잠깐 떨림" - 발마다 홀드 재확인→가산 발사→펌프의 3중 몽타주 교대 churn 판정: 발사당 몽타주 1개(FireFull, 배속 2.2=0.6s)로 단일화 - 발사 간격 0.5s 가 꼬리를 이어받아 슬롯 공백·교대 모두 소멸. 부수: max_walk_speed 프로브가 두 세션 연속 unreadable - member/GetMaxSpeed/속도벡터 3단 폴백 + speed_probe_route(실패 지점) 로그로 교정. 전체 테스트·게이트 PASS(필수 토큰 Fire→FireFull·Pump 제거·SetHiddenAttachWeapon 추가, pak 목록 +FireFull), pak 재빌드, 배포, INFO 재활성. 판정 대기(수치): 소총·런처 동시 노출 0건(attach_hidden=true 전건) / 발사 모션이 "발사"로 읽힘 / 살보 중 떨림 무 / max_walk_speed 수치 판독(route 로그) / 무크래시. |
| 2026-08-21 20:30 | 0.6.17 실게임 판정 반영(0.6.18): 발사기 부착을 왼손(에그런처 규격) 소켓으로 이동. missile_salvo.lua·목·테스트·게이트, 스테이지 ZIP `8D67C9...E03D` (pak·DLL 불변) | 사용자 판정: 발사(반동) 순간 발사기가 혼자 어깨 뒤로 크게 돎(스크린샷). 원인 실증: 발사 모션의 원본 리그(에그런처)는 **왼손 소켓(Socket_Weapon_L)이 발사관을 어깨에 받치고 오른손이 치는 구조** - BP_EggLauncher 의 GetEquipSocketName 바이트코드가 Socket_Weapon_L 을 반환. 우리 발사기는 소총의 오른손 소켓(치는 손)에 붙어 있어 치는 동작을 따라 돌았다. SK_PalHuman_Skeleton 소켓 36종 전수(어깨 거치 전용 소켓은 부재, 스켈레톤 수준이라 조이 메시 공유 확인) 근거로 부착을 Socket_Weapon_L 로 이동(DoesSocketExist 확인 후, 부재 시 소총 소켓 폴백; attach_socket 로그). 부수 효과: 소총(오른손)과 소켓 동거 해소 - 겹침 이중 방어. 잔여 관찰 항목: 꺼내기·홀드 단계(오른손 계열 클론) 중 왼손 파지 미세 어긋남 가능 - 나타나면 홀드를 에그런처 아이들(AS_Player_Female_EggLauncherIdle) 클론으로 교체하는 후속 경로가 준비돼 있다. 전체 테스트·게이트 PASS(필수 토큰 +Socket_Weapon_L), 배포, INFO 재활성. 판정 대기: 발사 순간 발사관이 어깨에 고정(회전 무) / 겹침 0건 / 홀드·꺼내기 파지 자연스러움. |
| 2026-08-21 20:38 | 0.6.18 실게임 판정 반영(0.6.19): 에그런처 발사 클론 은퇴(허리 파지 리그 - 견착 요구와 불일치), 부착 오른손 소켓 복귀(합격 견착 리그), 발사감 = 가산 반동 + 총구 연막(NS_RocketLauncher_Smoke, 나이아가라 SpawnSystemAtLocation). 스테이지 ZIP `36AA27...5C69` (pak·DLL 불변) | 사용자 판정 "모션 제대로 가져온 거 맞아?" - 정당: 에그런처 리그는 발사관을 몸 앞 허리에 드는 무기라 견착과 어긋났다(선택 미스 인정). 멀티 3인칭 반론("플레이어 모션이라도 있을 것")에 대한 에셋 수준 답: **멀티에서 보이는 런처 발사 = 조준 베이스 포즈 + 가산 반동 + 총구 이펙트의 합성**이고 별도 전신 발사 클립은 게임에 없다(런처류 Fire AS 전수 = AAT_RotationOffsetMeshSpace). 스켈레톤 SlotGroups 실증: DefaultSlot=DefaultGroup / AdditiveSlot=AdditiveGroup / UpperSlot=WeaponGroup - **홀드와 가산 반동은 그룹이 달라 동시 재생 합법**(0.6.14 "충돌" 가설 폐기, 당시 반동은 재생됐으나 미묘했던 것). 구현: 오른손 소켓 복귀 + 발사마다 가산 반동 몽타주(홀드 위 겹침) + 런처 BP 참조 연막을 발사구 위치에 스폰(muzzle_smoke 로그). 에그런처/펌프 클론은 pak 에만 잔존. 전체 테스트·게이트 PASS(토큰: FireFull→Fire·Socket_Weapon_L 제거·NS_RocketLauncher_Smoke/SpawnSystemAtLocation 추가), 배포, INFO 재활성. 판정 대기: 견착 유지 + 발사마다 연막·반동 - 발사감 합격 여부 / 발사기 회전 무 / 무크래시. |
| 2026-08-21 20:46 | 0.6.19 실게임 판정 반영(0.6.20): 발사관 반동 킥 복귀(후퇴 -8 + 피치업 ~5도 회전, 110ms, 소켓 공간 - 이번엔 견착·연막 위의 보조 채널), +3초 프로브의 조준-정체 감지 시 재점화 1회 추가. 스테이지 ZIP `7E0052...4851` (pak·DLL 불변) | 로그+판정: muzzle_smoke 8/8 스폰 확인(시각 임팩트는 부족 판정), max_walk_speed=420 일정 판독 성공(속도 저하 실체 없음 - 바닐라 보행 선택으로 종결), 가산 반동은 재생돼도 그녀의 AnimBP 에 소비 노드가 없는 것으로 최종 판정(몸 반동 불가 확정 - ABP 편집 없이는). 대응: 발사관 자체의 반동 킥(0.6.15 기각은 킥 단독일 때 - 지금은 견착+연막 합성의 보조, 회전이 들어가 실반동처럼 읽힘). "첫 살보 후 무공격, 둘째는 복귀": 첫 살보 +3초 실측 = Combat_Standard·tick 정상·is_shooting=false(조준만) + 재점화 성공에도 미발사 - 프로브가 이 상태를 감지하면 재점화를 그 자리에서 1회 더(retry_nudged 로그). 전체 테스트·게이트 PASS, 배포, INFO 재활성. 판정 대기: 발사감(연막+킥) 합격 여부 / 첫 살보 후 소총 재개(retry_nudged 효과) / 무크래시. 남은 에스컬레이션 옵션(합격 실패 시): 그녀의 AnimBP pak 편집으로 가산 슬롯 노드 주입 - 대형 작업이라 별도 승인 필요. |
| 2026-08-21 20:58 | **신규 크래시 클래스 기록: 부팅(타이틀 진입) 중 UE4SS 내부 -1 AV** - 코드 무변경, 증거 보존만(Evidence/crashes/20260821-205558-boot-callback-gc: 덤프+컨텍스트+부트 로그 전문) | 0.6.20 첫 부팅: 로그인 맵에서 ZoeSupportFire ModActor 2회 스폰(2147481799/2147481798 - 동일 맵 중복) + 타이틀 맵 1회, FCallbackGarbageCollector "Freed invalid callbacks" 2회(20:55:53.8/56.8) 직후 "map start"(58.324) +0.45초에 사망. PCallStack: 게임 UFunction 디스패치 → UE4SS 훅 디스패치(+3e0425/+3e08de) → UE4SS 내부(+3d72e3→+2c40b3→+2b1f89→+2b1eb1→+87bd84)에서 -1 읽기 - **게임플레이 코드(살보·킥·재점화) 실행 전**이며 우리 Lua 스택 프레임 부재. 형상 판정: 레벨 전환(로그인→타이틀)에서 BP 콜백 해제 GC 와 훅 디스패치가 경합하는 UE4SS 모드로더 수명 문제(69aa8b5 시절 지목된 상류 표면과 동류, 이번엔 부팅 한정). 수십 회 부팅 중 최초 관측 - 저확률 경합. 우리 쪽 개입 지점 없음(부팅 창은 프레임워크 소유). 대응 방침: 재발 시(2회째) 로그인 맵 ModActor 중복 스폰의 원인(BPModLoader 스캔 경로 중복 여부)과 로더 설정을 파는 별도 과제로 승격. 관찰 지침: 부팅 크래시는 이 클래스로 분류하고 게임플레이 채점(0.6.20 판정 대기 항목)과 혼동하지 말 것. |
| 2026-08-21 21:08 | 몸 반동 구현(0.6.21, 사용자 지정 "반동은 몸으로 받는다"): 발사마다 메시 컴포넌트를 액터 공간 피치 +7도 선곱 + 후방 5 이동으로 젖혔다가 110ms 뒤 원본 복원(발사관 킥·연막과 동기). 스테이지 ZIP `8EBC12...B100` (pak·DLL 불변) | 애니메이션 채널(가산 슬롯)은 그녀의 AnimBP 미소비로 확정 상태 - 남은 몸 채널은 메시 컴포넌트 상대 트랜스폼. 축 추측 없음: 원본 상대 트랜스폼을 살보 시작에 **쿼터니언 그대로 판독**해 protection lease 로 보존(회전자 변환 규약 리스크 제거), 젖힘은 부모(캡슐=액터) 공간 피치 쿼터니언을 **선곱**(new = Δ * 원본)해 메시의 자체 축 배치와 무관하게 정확히 "몸이 뒤로 기움"이 된다. 복원은 반동 리셋(110ms)·protection 4개 해제 경로 전부에서 원본 절대값으로. 젖힘 방향이 반대로 보이면 BODY_RECOIL_PITCH_DEG 부호 1회 반전이 유일 노브. 발사 합성 = 몸 젖힘 + 발사관 킥 + 총구 연막(+ shot 로그 body_recoil 필드). 전체 테스트·게이트 PASS, 배포, INFO 재활성. 판정 대기: 발사마다 몸이 뒤로 훅 젖혀지는지(방향 포함) / 잔상·자세 오염 무(복원 정상) / 첫 살보 후 소총 재개(retry_nudged) / 무크래시. |
| 2026-08-21 21:21 | **진짜 런처 모션 발견·연결(0.6.22)**: NPC 표준 인간 데이터셋(조이 상속)이 EPalWeaponType::MissileLauncher(14) → BP_NPC_ShooterAnime_MultiGuidedMissileLauncher 를 매핑함을 덤프 실증(전 15타입 일관 매핑, gap ~830B) - **NPC 로켓병의 런처 조준·발사 기계장치가 스위치 하나 거리**. 세터/리셋만 격리 재개(등장 콜백=예약 경로, protection lease, readback 검증), 구조체-반환 판독은 영구 금지 유지. 밀랍인형 채널(통짜 메시 기울이기·발사관 킥) 전면 삭제. 오버라이드 확인 시 홀드 몽타주 생략(네이티브 베이스 포즈가 주인), 미확인 시 홀드 폴백. 스테이지 ZIP `0F1BA4...E523` (pak·DLL 불변) | 사용자 판정 "통짜 밀랍인형" - 정당, 즉시 은퇴. "미사일런처 사용 모션이 없는 거냐" - **있다**: 무기 타입이 켜는 데이터 주도 애니 세트가 그것이고, 그녀의 소총 사격이 자연스러운 것도 같은 기계장치다. 0.6.11 의 크래시 금지는 실범(구조체-값 반환 판독, 덤프상 UFunction 5프레임 심부 - 단순 열거형 세터와 불일치)과 세터를 한 묶음으로 처리한 과잉이었다(AGENTS.md:17 재검토 조항 적용, 원장 06:45 포렌식 참조). 리스크 브리핑: 세터 단독 크래시 가능성은 낮으나 0 이 아님 - 이번 실행이 그 판정이다. 실패 양상별 폴백: readback 미확인 → 홀드 몽타주 자동, 크래시 재발 → 세터도 영구 금지 복귀 + 홀드 체계 확정. 전체 테스트·게이트 PASS(세터/리셋 필수 토큰 승격, 판독만 금지 유지), 배포, INFO 재활성. 판정 대기: 살보 중 런처 전용 조준 자세(다리 지지 포함)와 발사 반동이 네이티브로 나오는지 / pose_override=true·pose_override_reset=true 전건 / 소총 복귀 정상(리셋 후 소총 애니 오염 무) / 무크래시. |
| 2026-08-21 21:26 | 자세 조합 확정(0.6.23): 오버라이드(네이티브 발사 기계장치) + 견착 조준 홀드(항상 강제). 스테이지 ZIP `139544...2BE6` (pak·DLL 불변) | 0.6.22 실게임 스크린샷 판정: 오버라이드는 켜졌으나(발사 이펙트 등장) 자세가 허리 운반 - 네이티브 베이스는 조준 상태가 아니면 IdlePoseMap(허리 운반)을 고르고, 합격받은 어깨 견착은 AimBase 쪽이다. 0.6.22 가 "네이티브가 주인"이라며 홀드를 생략한 것이 원인 - 홀드(전신 조준 클론, DefaultSlot)는 항상 재생으로 복귀해 네이티브 대기 포즈를 덮고, 오버라이드는 그 아래에서 발사 기계장치(반동 소비·이펙트)를 담당한다. 전체 테스트·게이트 PASS, 배포, INFO 재활성. 판정 대기: 살보 중 어깨 견착 복귀 + 발사 이펙트/반동 공존 / 무크래시. |
| 2026-08-21 22:11 | 0.7.0 구조 전환: 장착식 살보 복원(E2) + AI 복귀 1급 처리, missile_salvo.lua B57603...9F8F91, runtime.lua 68F0CB...34A0B0, Test-HelicopterRelease.ps1 0EB1EF...0FA2B0 | 사용자 최종 판정: 몽타주 합성 연출은 0.6.13~0.6.23 내내 애니메이션 시스템과 싸우는 구조적 미봉책("어깨 견착 홀드의 열화판, 네이티브 자세가 새어 나옴") — 근본 수정 지시와 함께 과거 장착식을 버린 이유(살보 후 AI 미복귀)를 같이 고치라는 조건부 승인. 감사 결과 과거 포기 근거였던 크래시는 이후 반증된 크로스스레드 버그였고 상태기계 부기 결함은 전부 현행 구제책으로 매핑됨. 구현: 무장 시 동기 변이 0(전부 0ms 예약 사슬), 조용 게이트(트리거 강하 후 재관측, 10표본 한도) → 생성기 WeaponIDMap/WeaponIDMap_Otomo 패치(Add(14)+Find 재판독) → GenerateWeapn(14,false) → WeaponActorBP 클래스 검증 → 정지 리스+숨김→분홍 MI→ChangeWeapon+EquipWeapon→재도색→공개 → GetHasWeapon 파편+보간 검증 → 회피 양보(150ms×40) 후 BP 필드 기입·검증 + OnPullTrigger 1회(쿡드 BP 가 0.5초 간격 4발) + ShotObserver 로 주소·클래스 검증 계수 + 5초 감시견 → 완주 시 OnReleaseTrigger→ReleaseTrigger→ChangeIsShooting(false) 해제 사슬 → GenerateWeapn(3,false) 복원 + 클래스 동등성 검증(재시도 1회, 실패해도 degraded 로 무장 유지·맨손 종결 금지) → 보호 해제 + nudge_native_engagement(hate 게이트) + 3초 후 조준 정체 재넛지 프로브. 소총 연사 겹침은 조용 게이트가, 첫 5초 정착은 FIRST_HOSTILE_SETTLE 이 유지. 헬기 창은 quiesce(동기 복원, restore_mode=quiesced, 넛지 생략). 게이트 필수 토큰을 장착식 계약으로 교체(EQUIPPED_SALVO_WINDOW, GenerateWeapn, ChangeWeapon, EquipWeapon, OnPullTrigger, bSalvoActive_Zoe, restore_verify, rifle_class_stable, nudge_native_engagement 등), 금지 토큰은 월드쓰기·리로드·틱 직접 조작·구조체 반환 리플렉션만 유지. 전 오프라인 테스트 PASS(p2_actual_missile_salvo: bursts=2 shots=8 weapon_mutations=paired, p2_native_target_observer: 조용 게이트 선강하 검증 포함), 게이트 PASS, 게임 프로세스 0 배포, INFO 재활성. 판정 체크리스트(다음 세션 로그·육안): ① 연출 — 발사기가 손에 보이고 네이티브 견착·발사 모션과 총구 화염이 나오는가(장착식이므로 몸 반동·손 파지는 게임이 담당), 소총 겹침 0건. ② 발사 — salvo_start 후 shots=4, 발사구→표적 유도 확인. ③ AI 복귀 — missile_salvo_finish 에 rifle_class_stable=true·restore_mode=verified(재시도 시 restore_retry<=1)·nudged=true, 3초 프로브에서 shooter_is_shooting=true 또는 retry_nudged 후 재사격, 살보 간 소총 교전 육안 확인. ④ 페이싱 — 소환 후 첫 살보 5초 정착, 살보 간 15초, 회피 우선(roll_deferred 후 완주). ⑤ 안정 — 무크래시, 시작/종료 짝 균형, restore_mode=degraded 0건 목표(발생 시 로그 첨부 조사). |
| 2026-08-21 22:47 | 0.7.1 등록 실패 진단·변이 게이트: verify-first 맵 패치 + 에러 문자열 보존 + 무변이 취소 즉시 종료, missile_salvo.lua 0B4F9F...32FD24, Deploy-HelicopterTestBuild.ps1 7BFECD...ED5A34, Test-HelicopterRelease.ps1 E24BCD...D585A9 | 0.7.0 첫 실게임(22:16~22:18 로그): 살보 3회 전부 missile_salvo_registration maps_patched=0(launcher_class=true) -> weapon_map_patch_failed CANCELLED shots=0. 더 나쁜 2차 피해: 취소 경로가 변이 0회인데도 restore_begin 이 무조건 GenerateWeapn(3)으로 살아있는 소총을 파괴 재생성했고, restore_verify 가 GetHasWeapon(비조준 운반 중 공백)을 게이트로 폴링해 21표본x2=4.3초 타임아웃 - 사용자 스크린샷의 맨손 멍때림이 정확히 이 창(finish 에 current_weapon=unreadable, rifle_class_stable=false, 3초 뒤 프로브에선 소총 판독 정상 - 넛지로 재교전한 뒤에야 슈터가 다시 듦). 다각도 조사(덤프·git·UE4SS·PalSchema·코드 5방향) 판정: ① "UE4SS 3.0.1 은 TMap 불가"는 기각 - 설치 DLL 은 배너만 3.0.1 인 c838a8ac 메인라인(2026-07, TMap Lua 지원 포함)이고 실패는 조용한 nil 이 아니라 던지는 에러인데 bare pcall 이 문자열을 전부 버려 장님이었음. ② 옛 장착 루트는 2026-08-08~10 라이브 실증(맵 패치 6/6, 살보 6/6, 실미사일 관측) - 전부 08-14 UE4SS DLL 교체 이전. ③ 0.5.2 부터 pak 에 GrassBoss 생성기 CDO 오버라이드(14->런처 아이템 구움)가 있어 Find 선판독만으로 통과 가능성 있는데 기존 코드는 Add 성공까지 요구. ④ 생성기는 BP_NPC_Base_C:CreateWeapon 이 재생성마다 SpawnObject 로 새로 만드는 일회용 - 세대 단위 등록 메모는 낡은 인스턴스를 가리킴. 수정: (a) ensure_registration verify-first 재작성 - Find 선판독(정답이면 preexisting 통과, Add 생략), Add/Find 를 Result.call 로 감싸 read_err/find_pre/add_ok/add_err/find_post/route 를 맵별(normal_/otomo_)로 이벤트에 보존, generator_class·generator_address 기록, 메모를 (세대,생성기 주소) 키로 교정. (b) 변이 게이트 - record.weapon_mutated 를 GenerateWeapn(14) 디스패치 직전 참으로, restore_begin/quiesce/clear 의 GenerateWeapn(3) 전부 게이트, 무변이 취소는 재생성·폴링 0회로 restore_mode=no_mutation 즉시 종료(보호 해제·넛지·쿨다운은 유지). (c) 복귀 검증 표면을 생성기 소유권(generator.WeaponActorBP 클래스)으로 교체 - 슈터 GetHasWeapon 은 AI 재교전 전까지 구조적으로 비므로 게이트 부적격(+3초 프로브가 재는 값), finish 에 generator_weapon_class·weapon_mutated 필드 추가, no_mutation 은 시작 스냅샷으로 stable 판정. (d) 근본 재발 방지 - Deploy-HelicopterTestBuild.ps1 에 -LogLevel 스위치(배포 직후 설치본 2곳 main.lua 자동 재기록, 수동 INFO 재활성 단계 은퇴). 모의에 Add 예외·부재 키 Find 예외·선패치 맵 옵션 추가, 신규 p2_salvo_registration_failure_test(무변이 취소 무접촉 + 진단 문자열 보존 + verify-first 완주) 포함 오프라인 28+1 전부 PASS, 게이트 토큰 7종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정 체크리스트(다음 세션): ① missile_salvo_registration 에 normal_route/otomo_route 와 실패 시 에러 문자열이 찍히는가 - preexisting 이면 즉시 발사 기대, patch_failed 면 add_err 문자열이 다음 수선(C++ 백스톱 여부)의 결정 근거. ② 등록 실패가 나도 소총 유지(weapon_mutated=false, restore_mode=no_mutation, 맨손·멍때림 0건, 소총 교전 계속). ③ 등록 통과 시 0.7.0 체크리스트 그대로(shots=4, restore_mode=verified, rifle_class_stable=true, nudged=true). ④ 무크래시. |
| 2026-08-22 06:08 | 0.7.2 판독 한 줄이 범인: 맵 값 형태 관용 판독(fname_text) + 등록 관용 통과 사다리, missile_salvo.lua 4EBF80...1ACACA | 0.7.1 진단이 첫 실게임(06:03 로그)에서 즉시 범인을 지목: 살보 3회 전부 generator_class=BP_NPCWeaponGenerator_GrassBoss_C(쿡드 오버라이드 사용 확인), normal_find_pre 가 값을 돌려받았고(쿡드 CDO 가 이미 14 보유) normal/otomo_add_ok=true(Add 양쪽 성공)인데, find_pre/find_post 전부 ":968: attempt to call a nil value (method 'ToString')" - 이 UE4SS 계열의 TMap Find 는 NameProperty 값을 FName 유저데이터가 아니라 평문 문자열로 돌려줘서 found:ToString() 판독 한 줄이 죽고, 그 판독 실패가 등록 전체를 patch_failed 로 오판했다(otomo 선판독의 "Map key not found." 던짐도 예측대로 실증). 변이 게이트는 완벽 작동: 세 취소 모두 weapon_mutated=false, restore_mode=no_mutation, restore_samples=0, rifle_class_stable=true - 0.7.0 의 맨손 4.3초 창 소멸, 소총 유지. 수정(사용자 지침 "모든 경우의 수 + 놓아주기" 반영): ① fname_text 관용 판독 - unwrap -> 평문 문자열 그대로 -> pcall ToString -> tostring 폴백. ② 등록 통과 사다리 - 정확 일치 preexisting/patched 는 기존대로, 값 문자열 복원이 불가해도 Add 무예외 + 키 존재면 patched_unverified_text 로 통과. 문자열 판독은 하드 게이트가 아니다: 오항목 방어는 하류 생성 검증(WeaponActorBP 클래스가 우리 런처 BP 인지, 아니면 generate_verify_timeout)이 전담하므로 안전. ③ 모의에 weapon_map_value_shape(plain_string=라이브 거울, no_tostring_userdata=불투명 값) 추가, 등록 테스트 3부(라이브 거울: prepatched 평문 맵 -> Add 0회 preexisting -> 4발 완주)·4부(불투명 값 -> patched_unverified_text -> 4발 완주) 확장. 오프라인 28+1 전부 PASS, 게이트 토큰 2종(fname_text, patched_unverified_text) 추가 후 PASS, 게임 프로세스 0 배포(-LogLevel INFO 자동). 다음 세션 기대: normal_find_pre=ZoeMultiGuidedMissileLauncher_NPC(평문) -> normal_route=preexisting -> 즉시 GenerateWeapn(14) -> 장착 -> 4연발. 판정: ① registration 에 preexisting/patched 계열 route + maps_patched>=1, ② missile_salvo_equipped·triggered·shots=4, ③ 복귀 restore_mode=verified·rifle_class_stable=true·nudged=true, ④ 발사 실패가 남으면 다음 관문은 생성 검증(generate_verify_timeout 시 WeaponActorBP 클래스 문자열)이 알려준다. |
| 2026-08-22 06:27 | 0.7.3 발사 성공 후 3결함 수리: 적응형 정체 감시견 + 즉시 소총 재장착 + 애니 선로드 + 탄창 프로브, missile_salvo.lua 2D69B4...CFBB68, 아이템 JSON MagazineSize 8 | 0.7.2 첫 실게임(06:12~06:13): 장착 살보가 드디어 발사됨(등록 patched_unverified_text 로 통과 - Find 반환은 RemoteUnrealParam 이라 tostring 폴백이 받음, 관용 사다리 실증). 사용자 보고 3건과 로그 대조: ① 살보 4회 중 3회가 3발 후 4번째 무산(shots_fired=3) - 발사 간격 ~0.65초에 4번째만 실종, 탄창 고갈 시 지연 발사 무산 + 장전 개시로 추정(아이템 정의 MagazineSize=4 가 JSON·쿡드 DT 두 곳). ② 매번 마지막 탄 후 5.1초 동결 꼬리 - 감시견이 발마다 5000ms 전체로 재무장돼 4번째를 5초 내내 기다리며 런처 장전 모션 재생("장전 모션 한다고 한참 있다가 무기가 바껴"). ③ 첫 살보만 "모션이 굳어서 안움직였어" - 이후 정상은 캐시 효과, 무기 BP·투사체·MI 는 월드 웜업이 이미 로드하므로(BP_ZSFAssetWarmup uexp 실측) 잔여 용의자는 캐릭터 런처 애니 소프트 참조의 최초 동기 로드. 복귀·재교전은 전 살보 완벽(restore_mode=verified·rifle_class_stable=true·nudged=true, 살보 간 소총 교전 사용자 확인). 수정: (a) BURST_STALL_MS=1600 - 발마다 감시견을 정체 창으로 재무장, 만료 시 shots>=1 이면 COMPLETED reason=burst_stalled(부분 버스트 성공, 즉시 복귀), 무발사만 CANCELLED. 동시에 감시견 무장을 풀 이전으로 이동(동기 완주 뒤 무장하면 종결 기록 위로 되살아나는 순서 결함). (b) restore_verify 성공 시 소총 명시 재장착(ChangeWeapon+EquipWeapon, 2026-08-08 실증 순서) - 빈 탄창 런처의 장전 모션을 선점하고 무기를 즉시 되돌림. (c) FIRST_HOSTILE_SETTLE 시작 시 세대당 1회 런처 애니 5종 선로드(missile_salvo_anim_prewarm, 확정 3: AS_Aim/AM_Draw/AM_Reload_MultiGuided + 추정 2, 실패는 계수만). (d) PalSchema JSON MagazineSize 4->8(쿡드 DT 는 4 유지 - 어느 쪽이 이기는지 미지) + 장착 검증 시 launcher_magazine/launcher_magazine_max 프로브 - 8이면 JSON 승리로 4발+무장전, 4면 DT 승리라 다음 수선에서 DT repack(놓아주기: 프로브가 요구할 때만). 회귀 테스트 5부(3발 정체 -> 1600ms 감시견 -> COMPLETED burst_stalled -> 명시 재장착) 추가, 오프라인 전부 PASS, 게이트 토큰 4종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 살보 꼬리 - 마지막 탄 후 ~1.6초 내 소총 복귀, 장전 모션 잔상 소멸, finish reason 분포(all_shots_fired vs burst_stalled). ② launcher_magazine 값(8=JSON 승/4=DT 승) 과 shots=4 여부. ③ 첫 살보 - anim_prewarm assets_loaded 수(5 기대, 추정 2종 실패 시 3)와 동결 재현 여부. ④ 무크래시·복귀 지표 유지. |
