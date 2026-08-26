# 헬리콥터 작업 기준 및 회귀 기록

마지막 갱신: 2026-08-27 KST

이 문서는 헬리콥터 관련 수정을 처음부터 다시 시작하기 위한 문서가 아니다.
현재 설치본에서 이미 정상인 기능을 보존하면서 남은 결함만 고치기 위한 연속성
기록이다. 실제 소스, 현재 설치본, 최신 실게임 관찰이 이 문서보다 우선하며,
관찰이 바뀌면 이 문서를 함께 갱신한다.

## 현재 소스 변경 (미검증·미게시)

- Mod Options의 Helicopter 섹션 맨 앞에 기본값 `true`인
  `Enable Helicopter`를 추가하고 사용자 설정 세대를 6, 프레임워크 스키마
  세대를 9로 올렸다. `main.lua`의 기존 기능 플래그는 빌드 단위 상한으로
  유지하므로 사용자가 꺼진 빌드 기능을 메뉴로 다시 활성화할 수 없다.
- 라이브 OFF는 헬기 서비스를 `clear()`하지 않는다. 서비스 수명과 훅은
  유지한 채 별도 사용자 게이트로 신규 UI·소환·탑승·재소환과 전용 입력을
  차단한다. `APPROACHING`·`BOARDING`·`MOUNTED`는 기존 `begin_return()`을,
  `DISMOUNTING`·`RETURNING`·`DESTROYED`는 기존 종료 이유와 재시도를 그대로
  사용한다. `ABSENT`가 된 뒤에만 임시 파트너 스킬 컴포넌트를 제거한다.
- 다시 ON으로 바꾸면 현재 관찰 중인 조이를 한 번 재연결해 전용 파트너
  스킬 표면만 복구하며 헬리콥터를 자동 소환하지 않는다. 미사일·회피·수류탄·
  보이스 기능 플래그는 변경하지 않는다.
- 사용자 지시에 따라 이번 소스 변경은 자동·실게임 테스트와 Steam 게시를
  수행하지 않았다. 아래 0.9.41 PASS, 배포 파일과 해시는 이 변경 이전의
  확정 기록이며 새 옵션 포함 소스의 검증 또는 배포 근거로 해석하지 않는다.
- 2026-08-27 06:37 KST Palworld 프로세스 0개를 확인하고 새 옵션에 필요한
  Lua 3개만 `Win64Mods`와 `NativeMods` 활성 설치에 동일하게 동기화했다.
  `user_config.lua`는
  `F78248930ADEE64227B4BBC96364B690F6C50D3E31BD5DED86473932B28D6C2D`,
  `mod_options_bridge.lua`는
  `ED4367CDBA49883904167A50932F91AF16E80FEDF620F31FB7D7534F2901E087`,
  `helicopter/service.lua`는
  `85AD611E7196EBEAACBA80C51CA2CA0070A49FD1723B86B0FB0A32DEC3C7570B`다.
  직전 세 파일은
  `Archive/runtime-backups/20260827-063709-8aa05eb-helicopter-option-lua-deploy`
  에 보존했다. 이는 **미검증 로컬 동기화**이며 새 ZIP·PAK을 만들거나 Steam에
  게시하지 않았다.

## 최신 배포 기록 (0.9.41)

- 0.9.40 사용자 실게임에서 비전투 중 허공 사격이 다시 재현됐다. 헬기
  종료 경계는 stock `PalShooter`의 `ReleaseTrigger()`와
  `ChangeIsShooting(false, false)`를 함께 실행했지만, 별도 미사일 살보
  종단 경계는 성공한 `ReleaseTrigger()` 뒤 내부 `bIsShooting` 래치를
  그대로 둘 수 있었다. 이 경로가 마지막 헬기 조준 방향을 다시 소비할 수
  있었으므로 오류로 판정했다.
- 0.9.41은 미사일 살보의 조용한 시작 게이트, 정상·취소 종단, 고아 정리와
  사후 확인 모두에서 정확한 런처 트리거 해제와 정확한 조이 Shooter의 내부
  사격 상태 해제를 항상 한 쌍으로 실행한다. 런처나 Shooter의 객체 주소가
  현재 세대와 다르면 닫힌 상태로 실패하며, 세대 교체·액터 소멸에서도 남은
  타이머·관측자·트리거·사격 래치를 정리한다.
- 장전 모션 부재는 오류가 아니다. 전용 미사일 런처의 재장전 시작 이벤트는
  비어 있고 필수 탄약 0·무한 탄창이며, 탑승 기관총도 탄창을 소비하지 않는
  컴포넌트다. 지상 소총의 네이티브 장전 경로는 모드가 억제하지 않는다.
  따라서 장전 동작은 변경하지 않았다.
- 미사일 자산은 부모 발사 1회·지연 0개인 검증된 단발 어댑터로 복원했다.
  Lua가 실제 `OnShootBullet` 확인 뒤 다음 펄스를 500 ms 간격으로 전달하고,
  각 발은 450 ms 확인 제한과 발당 최대 3회 재시도를 갖는다. 실제 4발이 모두
  확인된 경우에만 별도 0 ms 종단 경계에서 성공 처리하며, 1~3발 부분 발사는
  성공으로 기록하지 않는다. 전체 살보 제한은 5초다.
- 미사일 집중 검사 3종, 미사일 관련 검사 13종, 전체 Lua 모의 검사 39개,
  단발 Blueprint 구조·PAK 검사와 소스·활성 설치 헬기 릴리스 검사가 모두
  PASS했다. 이후 전용 월드 `조이 vs 릴린 모드 테스트`에서 완전한 4발 살보
  7회를 연속 확인했다. 말미의 serial 8은 3발 뒤 활성 hate와 장착 런처
  컨텍스트를 잃어 CANCELLED됐으며, 앞선 7회 완료와 구분되는 정상 취소다.
- 같은 전투 세션에서 네이티브 피해 경계 이전 무효화, LEFT/RIGHT 구르기,
  전용 `BP_ZoePinkFragGrenade_NPC_C` 생성과 반격 종단 완료를 8회 확인했다.
  헬기 전용 필드에서는 소환·자동 탑승·하차·안전 착지·재소환·재탑승을
  확인했고, 두 번의 1.5초 입력에서 실제 `ShootBullet` 디스패치가 누적
  56회로 증가했으며 관측 주기는 18.22~22.23발/초, 호출 실패는 0회였다.
- Steam용 0.9.41 Workshop 스테이지는 53개 파일/33개 Lua로 생성했다.
  스테이지·ZIP의 경로와 내용, Logic/Native PAK 항목명에서 오토바이 관련
  표기는 모두 0건이며 배포 공용 코드·설정·메뉴 연결도 제거했다. 개발용
  전용 소스와 과거 기록은 릴리스에 포함되지 않는다.
- 운영 `OFF` 경로에서는 매초 실행되던 진단 전용
  `mounted_interact_census`를 생략한다. 실제 상호작용 입력 전달과 0.5초
  비활성 플래그 복구는 유지한다. 성능 프로필의 60.002초 탑승 유휴 구간에서
  이 진단은 계측 래퍼를 포함해 57회·160ms, 초당 2.667ms로 관측됐다.
  다른 범위와 합산하거나 정확한 CPU 절감치로 해석하지 않는다. 일반 배포 A/B 3회
  중앙값은 게임 CPU -0.106%p였고 20Hz 화면 캡처 프로브 간격은 p95
  +0.316ms, p99 -0.211ms로 혼재해 이 표본에서는 회귀를 식별하지
  못했으며 체감 FPS 향상은 주장하지 않는다.
- 확장 계측에서 매 tick 실행하던 `Coop`·`ReloadAndCoop` 키 매핑 반사
  조회가 최대 병목으로 확인됐다. 키 이름만 보관하는 1초 캐시로 바꾸고 완전한
  두 액션 조회만 커밋했다. 같은 입력 객체의 일시 실패에는 마지막 완전한
  매핑과 홀드 주기를 유지하고, 입력 객체 소멸·교체 시에는 둘 다 즉시
  폐기한다. 운영 OFF에서는 순수 진단인 `mounted_control_watchdog`도
  생략하며, 방향을 이미 확보한 경우 후속 컨트롤러·비주얼 조회와 INFO 진단
  할당을 중단한다. 기준선 59.797초와 후보 60.000초의 같은 전용 월드 탑승
  유휴 비교에서 헬기 tick 초당 포괄 비용은 36.072→14.400ms/s(-60.1%),
  키 매핑은 22.426→2.217ms/s(-90.1%)였다. 이는 중첩 계측 범위의 Lua
  비용으로, FPS나 전체 게임 CPU 개선율로 해석하지 않는다.
- 3차 계측은 `profile_semantics=shipping_parity`,
  `diagnostic_gates_enabled=false`인 같은 조건만 비교했다. 안정 탑승 구간은
  기준선 serial 3→6의 92.312초와 후보 serial 2→5의 130.267초다. 헬기
  tick은 10.616→10.463ms/s(-1.4%), 전투 컨텍스트 갱신은
  1.278→0.890ms/s(-30.4%), 캐시 본체는 0.932→0.368ms/s(-60.5%)였고,
  안정 유휴 조준 갱신은 172회·0.509ms/s에서 0회로 줄었다. 중첩 범위를
  제외한 상호작용 입력 고유 비용은 0.715→0.299ms/s(-58.2%), 기관총
  폴링 고유 비용은 0.151→0.093ms/s(-38.4%)였다. 전체 tick 변화에는
  매핑·방향 계측 변동이 섞이므로 큰 FPS 향상을 주장하지 않는다.
- 상호작용 입력은 키가 눌리지 않은 정상 경로에서 held-time 조회를 생략하고,
  눌림 또는 down-query 실패 때는 기존 폴백을 유지한다. 기관총 입력은
  컨트롤러를 한 번만 검증한 뒤 각 매핑 키를 직접 확인하며, 비활성
  트리거에서는 컴포넌트·조준 유효성 검사 전에 반환한다. 전투 컨텍스트는
  최초 확보, 준비 실패 복구, 컴포넌트 주소 또는 재사용 route 변경 때만
  조준을 다시 적용한다. 안정 재사용 경로에서는 반복 조준과 활성 슬롯
  텔레메트리를 생략하되 객체·route 교체 감시는 유지한다.
- 최종 성능 프로필 전용 F9 1.2초 입력에서 snapshot serial 2의 활성화·발사
  0회가 serial 3에서 활성화 1회, 루프 시작·정지·트리거 해제 각 1회,
  직접탄과 실제 `ShootBullet` 디스패치 각 21회로 증가했다. 관련 오류는
  0회였고 serial 4와 5에서도 발사 수가 21회로 유지돼 해제 뒤 추가 발사
  0회를 확인했다. F9 구간은 성능 A/B에서 제외했다.
- 미사일 Lua SHA-256은
  `BA509736CD066D898D4F3038D9745C31995EEBAA6A3DFE39B92404F978CD3A72`,
  헬기 서비스 Lua는
  `FB60AC3622BFE404DA58A59F4A0CA7CA0EA8152803FE01D726B798EE64026722`,
  Logic PAK은
  `E3735B460117CBB48E8D0462DDB601F1063FD2AB58CB6AF7CD9671121E35CF8E`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  DLL은
  `D0536E23DB106C0D9ECA1735E39C52038C894CE561713DDFE99CC4B2B4DE87F3`,
  ZIP은
  `5E46FCAFAACB855F54C3DD147B4C31D0CAE3D1C4B6F4582AE4EDFC2206093C55`,
  성능 스냅샷 ZIP은
  `F620FAD6BC6FB0E8EC1C40DE0FE0937D88BC46CFE6A09337FA422BDCA491D8B9`,
  F9 회귀 로그는
  `431996D18E9CE2914D862B92089295D67EAC751C33FB8F075607880107B84C48`다.
- 2026-08-26 23:38 KST 게임이 꺼진 상태에서 최종 0.9.41을 두 활성 Lua
  설치와 게임 PAK 위치에 운영 `log_level=OFF`로 배포했다. 직전 설치
  117개 파일은
  `Archive/runtime-backups/20260826-233803-c6332b30-local-full-check-deploy`에
  보존했다. 최종 ZIP은
  `Build/PerformanceFinal-20260826-233800/ZoeSupportFire-0.9.41-Workshop.zip`이다.
  스테이지와 두 설치본의 33개 Lua 스크립트 트리는 완전히 일치하고 서비스,
  DLL, Logic/Native PAK 복사본도 각각 단일 해시다. 성능 프로필은 활성 설치에
  0개이고 Runtime Inspector·전투실·헬기실은 모두 0, Palworld 프로세스도
  0이다. Steam 항목 `3774098973`의 `last_published_version`은 0.8.32이며
  로컬 Workshop 콘텐츠 폴더도 없어 0.9.41은 미게시 상태다.

## 이전 배포 기록 (0.9.40)

- 0.9.39 사용자 실게임에서 전투 중이 아닌 조이가 하차 뒤 지상에서 현재
  조준과 무관하게 마지막 헬기 조준 방향으로 계속 탄환을 발사했다. 첨부 화면
  시각과 07:31~07:33 로그가 같은 세션으로 일치한다.
- 헬기 커스텀 기관총은 원인이 아니다. 마지막 `WeaponUse`가 눌린 상태에서
  07:32:35 `native_ride_lost`가 시작됐지만, 커스텀 루프는 누적 438회
  `ShootBullet`에서 즉시 취소·해제됐고 이후 로그 종료까지 약 25초 동안
  추가 디스패치가 0회였다. 조준 오버라이드도 하차 때
  `IsOverrideTarget=false`로 정상 해제됐다.
- 실제 소유자는 조이 기본 `PalShooter`였다. 하차 후 +1초와 +2.5초에는
  `IsShooting=false`였지만 착지 보조가 AI 틱을 복구한 뒤 +5초부터
  `OtomoFollow`, +9초 `OtomoFollow`, +15초 `PalAIActionOtomoStandby`인
  비전투 상태에서도 `IsShooting=true`가 유지됐다. 기존 종료 코드는
  `ReleaseTrigger()` 호출 자체가 실패했을 때만
  `ChangeIsShooting(false, false)`를 실행했다. 그러나 무기 트리거 해제와
  `PalShooter` 내부 사격 래치는 별도 상태라, 성공한 Release 뒤 내부 래치만
  남아 마지막 라이드 조준 방향을 다시 소비할 수 있었다.
- 0.9.40은 모든 정확한 조이 stock `PalShooter` 세대에
  `ReleaseTrigger()`와 `ChangeIsShooting(false, false)`를 무조건 한 쌍으로
  실행한다. 탑승 중 기본 무기 차단 갱신, 차단 플래그 해제 전·후, raw shooter
  복원, 세션 종료 안전장치와 착지 보조의 첫 AI 복구 직전에 같은 종료 경계를
  적용했다. 착지 보조가 오래 살아 조이가 교체된 경우에는 캡처한 원래 조이만
  정리해 새 조이의 정상 사격을 건드리지 않는다.
- 즉시 경계를 빠져나온 네이티브 요청을 위한 제한 안전장치도 추가했다. 하차
  진단 중 AI가 `Follow/Standby`, 캐릭터 액션이 `none`, stock Shooter만
  `IsShooting=true`일 때 한 번만 종료한다. 실패하면 다음 진단에서 재시도하고
  성공한 뒤에만 완료한다. 전투 액션에는 작동하지 않으며 유효한 적이 생기면
  AI는 다음 틱에 정상 발사를 다시 요청할 수 있다.
- 커스텀 1200 RPM 기관총은 `ActorComponent`라 stock
  `PalShooterComponent` 열거에 포함되지 않는다. 커스텀 기관총 루프·탄환·피해,
  `WeaponUse` 매핑, 타깃 오버라이드와 저장된 조준 좌표, 지상 무기, 미사일과
  보너스 로켓 경로는 변경하지 않았다. 과거의 비행/조준 오버라이드 고착과
  이번 stock Shooter 래치 고착은 서로 다른 원인이다.
- `p2_map_lifecycle_test`, `p2_lifecycle_dispatcher_test`,
  `p2_runtime_transaction_test`, `p3_helicopter_service_test`,
  `p3_helicopter_finish_details_test`, `p3_helicopter_flight_snapshot_test`와
  소스·활성 설치 헬기 릴리스 검사가 모두 PASS했다. 테스트에는 성공한
  Release 뒤 `bIsShooting`이 남는 모형, 복수 Shooter 중복 제거, 커스텀
  기관총 제외, `Release -> ChangeIsShooting -> AI enable` 순서, 조이 세대
  교체, 유휴 안전장치 실패 재시도를 포함했다.
- 0.9.40 Workshop 패키지는 53개 파일/33개 Lua로 생성됐다. 서비스 Lua
  SHA-256은
  `5599E07438AFFB0D26EF473116E0715BB677BBF0EE49BC73A734483EA183B827`,
  Logic PAK은
  `A8D842D24B0CAF174080AEF75EF5B6113B11A4B8A77EFF6271B7B438DA370B26`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  DLL은
  `D0536E23DB106C0D9ECA1735E39C52038C894CE561713DDFE99CC4B2B4DE87F3`,
  ZIP은
  `08C03C2B783FFC4979725CEC897FC43F0877974FC72283361A1CBFE5EEBAAB56`다.
- 2026-08-26 07:51 KST 두 활성 Lua 설치와 게임 PAK 위치에 INFO 기록으로
  배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260826-075137-ed19ee75-local-full-check-deploy`에
  보존했다. 소스·스테이지·두 설치본 서비스 해시는 일치하고 설치 후 전체
  릴리스 검사도 PASS했다. 게임은 실행하지 않았고 Palworld 프로세스는 0개다.
  남은 실게임 판정은 사용자가 수행할 하차 뒤 허공 사격, 소환 UI,
  게임패드 RT·마우스 LMB 사격, 실제 피해, 하차·재소환 회귀다.

## 이전 배포 기록 (0.9.39)

- 0.9.38 사용자 실게임에서 헬기 소환과 탑승 기관총 입력·연사는 다시
  동작했다. 최신 세션 로그는 커스텀 `ShootBullet` 누적 488회와 증가하는
  Blueprint 카운터, 호출 실패 0회를 기록했다. 그러나 보이는 탄환이 적을
  통과하는 것처럼 보였고 실제 피해는 없었다. 따라서 0.9.38 최종 판정은
  소환·입력·연사 전달 PASS, 기관총 명중·피해 FAIL이다.
- 원인은 충돌이나 총구가 아니라 복제 원본에 남은 탄환 클래스였다. 커스텀
  컴포넌트의 `Const_BulletClass`가 적 헬기용
  `BP_AAMachineGunBullet_C`를 그대로 가리켰다. 이 탄환의
  `OnHitToActor`는 `IsWildNPC(OtherActor)`가 참이면 `MakeDamageInfo`와
  실제 피해 처리를 모두 건너뛴다. 릴린 같은 야생 Pal/NPC에게 탄환은
  닿아도 피해가 없는 사용자 관찰과 정확히 일치한다.
- 0.9.39는 커스텀 컴포넌트의 탄환 클래스만 조이 기본 NPC 소총이 실제
  사용하는 `BP_NormalBullet_NPC_C`로 교체했다. 이 탄환은 일반
  소유자·진영·피해 경로를 상속한다. 조이 소유권, 기관총 메시와
  `Socket_Muzzle`, 카메라 조준, `WeaponUse` 입력, 직접 `ShootBullet`
  단일 루프, 피해 48, 간격 0.05초, 탄속 30000, 산포 5도는 변경하지
  않았다. 대공 탄환 바이트코드나 게임 기본 자산은 오버레이하지 않았다.
- 생성기와 릴리스 검사는 원본 대공 탄환을 정확히 확인한 뒤 정상 NPC 탄환으로
  치환하며, 결과 자산에 정상 탄환 패키지·클래스·CDO가 각각 한 번만 있고
  대공 탄환 이름은 하나도 없음을 강제한다. import/export 폐쇄는 64/10으로
  유지됐다. 생성 자산 SHA-256은 uasset
  `96C048AF726601E68365EBD7CFA7FD3EBC47510BD9C15992CB7C465377BE6F48`,
  uexp
  `1A7DFBEF8F26705D7044304375175548164C1708F837CDCFBCDFDD9B9FC45CC0`다.
- 헬기 Lua 자동 테스트 5개와 소스·활성 설치 릴리스 검사가 모두 PASS했다.
  0.9.39 Workshop 패키지는 53개 파일/33개 Lua로 생성됐다. Logic PAK
  SHA-256은
  `A8D842D24B0CAF174080AEF75EF5B6113B11A4B8A77EFF6271B7B438DA370B26`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  ZIP은
  `C592E841FF28E6B33EE7A6F7EA67127B2208BBE2DC8E22D00D48E616D22A97BF`다.
- 2026-08-26 07:28 KST 두 활성 Lua 설치와 게임 PAK 위치에 INFO 기록으로
  배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260826-072841-e948a484-local-full-check-deploy`에
  보존했다. 게임은 실행하지 않았다. 남은 사용자 실게임 판정은 소환 UI,
  게임패드 RT·마우스 LMB 발사, 릴린에게 실제 피해와 피격 반응이 생기는지,
  관통처럼 보이던 현상이 사라지는지, 하차·재소환 회귀다.
- 같은 0.9.38 로그에서 보너스 로켓은 `SpawnBullet returned an invalid
  UObject`로 9회 실패했다. 기관총 무피해와는 별도 결함이며 이번 탄환 클래스
  수정에는 섞지 않았다.

## 이전 배포 기록 (0.9.38)

- 0.9.37 사용자 실게임에서 게임패드 소환은 정상 동작했지만 탑승 기관총은
  게임패드로 발사되지 않았다. 마우스 확인을 위해 게임을 재시작한 다음에는
  헬기 소환 UI 자체가 나타나지 않아 마우스 사격은 판정하지 못했다. 따라서
  0.9.37의 최종 판정은 소환 입력 PASS, 게임패드 기관총 FAIL, 재시작 UI
  FAIL이다.
- 06:55 KST 재시작 로그에서 0.9.37 Lua·PAK 해시는 활성 설치와 일치했고
  PalSchema의 헬기 아이콘·이름·파트너 스킬·파라미터 행도 모두 오류 없이
  등록됐다. UI 자산 또는 설치 실패가 아니라, 월드 진입 뒤 조이 관찰자가
  `WAITING_FOR_HOLDER`에 머문 채 파트너 컴포넌트 준비 이벤트를 다시 받지 못한
  것이 직접 증거다.
- 원인은 두 조건의 결합이었다. 맵 진입 전에
  `OnChangeOtomoActive` 수명주기 훅을 해제하고 진입 직후 같은 훅을 다시
  등록했는데, 현재 UE4SS는 훅 제거를 해당 함수가 다음에 실행될 때까지
  미룰 수 있다. 이 경우 예전 제거 요청이 새 등록까지 지운다. 동시에 초기
  관찰자는 홀더 준비 여부와 관계없이 0.5초 간격 10회 뒤 영구 정지해 복구
  경로도 사라졌다.
- 0.9.38은 수명주기 훅을 프로세스 동안 한 번만 유지한다. 맵 전환 중에는
  콜백만 정지시키고 맵 진입 뒤 같은 등록을 재활성화하므로 지연 해제가 새 훅을
  지울 수 없다. 초기 5초가 지나도 홀더가 아직 준비되지 않았으면 영구 정지하지
  않고 10초 저빈도 탐색을 계속하며, 실제 조이 상태가 확정된 뒤에만 유휴로
  전환한다.
- 게임 기본 입력은 `WeaponUse` 하나에 `LeftMouseButton`과
  `Gamepad_RightTrigger`를 함께 연결하고, 키 설정 UI도 `WeaponUse`를 사용자
  리맵의 소유자로 사용한다. 이전 서비스가 물리 `LeftMouseButton`만 세 곳에서
  직접 검사한 것이 게임패드 무반응의 원인이다. 0.9.38은 현재
  `PalPlayerInput`의 `WeaponUse` 매핑을 읽어 마우스·게임패드·사용자 리맵을
  같은 커스텀 1200 RPM 발사 루프로 전달한다. 매핑은 1초마다 갱신하고 중복
  키를 합치며, 얻지 못하면 임의 물리 키 폴백 없이 실패 닫힘으로 남는다.
- 조이 기본 `PalShooter` 차단과 커스텀 컴포넌트의 직접 `ShootBullet` 단일
  발사 권한은 그대로 보존했다. 서비스의 물리 LMB 호출과 `PullTrigger` 호출은
  릴리스 검사에서 금지된다. 따라서 이번 변경은 두 기관총을 다시 겹치게 하지
  않고 입력 경계만 게임의 정식 액션 매핑으로 바꾼다. Blueprint·Logic PAK·
  Native PAK은 변경하지 않았다.
- `p2_map_lifecycle_test`, `p2_lifecycle_dispatcher_test`,
  `p2_runtime_transaction_test`, `p3_helicopter_service_test`,
  `p3_helicopter_finish_details_test`와 소스·활성 설치 헬기 릴리스 검사가 모두
  PASS했다. 0.9.38 Workshop 패키지는 53개 파일/33개 Lua로 생성됐다.
  서비스 Lua SHA-256은
  `1B0E160E751F5AB837E5A963279335C9D38EE33D475453D734945B32B957EB29`,
  수명주기 디스패처는
  `992094118120DB7B5AA042DD2DD8D99B05A44609BFCC9C485EC503223D1B2E5A`,
  런타임은
  `4C5F573637295FE9F4BEFBC6FF7204724AA3D28AA7C74C2E2F37253915CC52EA`,
  Logic PAK은
  `C260082D1CFC7533C83A625A0F7C457B3E07E6FB411DD40F79B2CB43D28CC0CB`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  DLL은
  `D0536E23DB106C0D9ECA1735E39C52038C894CE561713DDFE99CC4B2B4DE87F3`,
  ZIP은
  `1B11C24EAD90EC3227B80D71368E0D090905BC8FE650027B709EF6C0678B3C0B`다.
- 2026-08-26 07:14 KST 두 활성 Lua 설치와 게임 PAK 위치에 INFO 기록으로
  배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260826-071434-57d4fb27-local-full-check-deploy`에
  보존했다. 소스·스테이지·두 설치본 해시는 일치하고 설치 회귀 검사도
  PASS했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았다. 남은 실게임
  판정은 재시작 직후 소환 UI, 게임패드 RT와 마우스 LMB 기관총, 커스텀
  1200 RPM 단일 탄도, 하차·재소환이다.

## 이전 배포 기록 (0.9.37)

- 0.9.36 사용자 실게임에서 게임패드 기본 파트너 스킬 요청은
  `helicopter_native_partner_request_queued` →
  `source=native_partner_skill_request`로 기존 큐에 전달됐고 실제 소환도
  정상 동작했다. 따라서 소환 입력 결함은 PASS다. 다만 RMB 조준 뒤 LMB에서
  사용자에게 보인 것은 기본 기관총뿐이고 추가한 1200 RPM 탄은 보이지 않아
  사격 판정은 **FAIL**이다.
- 같은 06:19 로그는 커스텀 컴포넌트가 피해 48, 간격 0.05초로 준비되고
  0.8566초 동안 직접 `ShootBullet`을 16회 호출했으며 Blueprint 카운터도
  정확히 16임을 보였다. 입력·루프·Blueprint 본문 디스패치까지는 살아 있다.
  `PullTrigger`는 실제로 자체 반복 타이머를 만들지만 0.9.27 이후 서비스는
  이를 호출하지 않는다. 타이머가 겹쳤다면 카운터가 약 32여야 하므로 사용자가
  의심한 두 기관총은 커스텀 타이머+직접 루프 중첩이 아니다. 0.9.37도 직접
  `ShootBullet` 루프 하나만 발사 권한으로 유지하고 `PullTrigger` 호출을
  릴리스 검사에서 금지한다. `ReleaseTrigger`는 생성·종료 시 잔여 타이머를
  지우는 안전장치로만 남긴다.
- 원본 `BP_CombatHeli`와 기관총 자산을 현재 게임 파일에서 다시 추출해 확인한
  결과, 기존 `(240.5333727, 0, 59.3855860)`은 총구가 아니라 숨겨진
  `CombatHeli_Gun_GEN_VARIABLE` 기관총 부품의 장착 기준점이다. 그 부품은
  `StaticMeshComponent`이고 원본 메시
  `/Game/Pal/Blueprint/Character/Machine/CombatHeli/TestMesh/CombatHeli_HeliMG`
  안에 실제 `Socket_Muzzle`이 있으며 로컬 위치는
  `(346.2220925, 0, 0)`이다. 헬기 본체 Skeleton에는 미사일 소켓만 있고
  기관총 소켓은 없다.
- 이전 구현은 빈 `SkeletalMeshComponent`를 장착 기준점에 놓고 `GunMesh`로
  넘겼다. 따라서 `ShootBullet` 본문이 호출돼도 `Socket_Muzzle`을 해석할 실제
  메시가 없었고, 탄 생성 위치가 동체 안쪽 기준점으로 무너지는 것이 이번
  관찰과 맞는다. 0.9.37은 원본 `CombatHeli_HeliMG`를 넣은 숨김
  `StaticMeshComponent`를 만들고, `DoesSocketExist`와 component-space
  `GetSocketTransform`으로 이름과 정확한 오프셋을 검증한 뒤에만 커스텀
  컴포넌트를 활성화한다. 검증 실패 시 잘못된 위치에서 쏘지 않고 닫힌다.
- 퇴역 기관총 함수는 과거 조이 `PalShooter` 무기를 Gatling으로 바꿨다가
  복구하던 실패 경로의 중복·미사용 정의들이다. 현재 직접 컴포넌트 경로에서는
  호출되지 않았으며, 두 번째로 발사되는 기관총의 정체도 아니었다. 해당 함수와
  더는 참조되지 않는 `shooter_state_lease.lua`, `weapon_identity.lua` 및 전용
  테스트를 삭제해 현재 기관총 경로가 하나만 남도록 정리했다. 서비스 메서드
  이름 296개를 재검사해 중복 정의는 0개다.
- 보너스 로켓 5%/10%는 확률 판정을 두 번 하거나 서로 다른 로켓 두 종류가
  있다는 뜻이 아니다. 정상 설정 기본값은 10%였지만 설정 객체가 없을 때만 쓰는
  서비스 내부 예비값이 오래된 5%로 남아 있던 단순 불일치였다. 예비값도 10%로
  맞춰 어느 진입 경로든 동일하다.
- 헬기 소환 토글은 사용자가 지정한 대로 자식 플레이어 컨트롤러의 기본
  `OnStartCoopRequest`만 관찰해 기존 큐로 넘긴다. 물리 F hold 소환 폴백과 관련
  상태·카운터를 제거해 같은 요청이 두 경로에서 중복될 수 없게 했다.
- 탑승 중 짧은 상호작용의 `Interact1=1`은 F 키 코드가 아니라 현재 빌드의
  `EPalInteractiveObjectActionType::Interact1` enum 값이다. 이 값은 엔진 함수
  인자라 유지한다. 실제 물리 키 판독은 제거하고 `PalPlayerInput`의 현재
  `Coop`/`ReloadAndCoop` 액션 매핑을 매 사이클 읽어 키보드·게임패드·사용자
  리맵을 같은 짧은 탭 어댑터로 전달한다. 매핑을 얻지 못하면 임의 F 폴백 없이
  실패 닫힘으로 남는다.
- `p3_helicopter_service_test`, `p3_helicopter_finish_details_test`,
  `p2_user_config_test`, 소스 및 설치 헬기 릴리스 검사가 PASS했다. 0.9.37
  Workshop 패키지는 53개 파일/33개 Lua로 생성됐고 서비스 Lua SHA-256은
  `408771A4BA65356670BEF1FC81F152B6E6A44CB458BACBCDB2050132E9702368`,
  Logic PAK은
  `C260082D1CFC7533C83A625A0F7C457B3E07E6FB411DD40F79B2CB43D28CC0CB`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  DLL은
  `D0536E23DB106C0D9ECA1735E39C52038C894CE561713DDFE99CC4B2B4DE87F3`,
  ZIP은
  `38CE316AB676EA185506FAE4B046379A7F50DA06AB310AB2077FE154D7FEC010`다.
- 2026-08-26 06:49 KST 두 활성 Lua 설치와 게임 PAK 위치에 INFO로
  배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260826-064904-6d299110-local-full-check-deploy`에
  보존했다. 소스·스테이지·두 설치본 서비스 해시는 정확히 일치하고 퇴역 모듈은
  세 위치 모두 0개다. 사용자 지시에 따라 게임·PIE는 실행하지 않았으며
  Palworld 프로세스는 0개다. 남은 실게임 판정은 RMB+LMB에서 실제 기관총
  총구로 커스텀 1200 RPM 탄만 나오는지, 짧은 상호작용의 게임패드/리맵,
  E/C·하차·재소환 회귀다.

## 이전 배포 기록 (0.9.36)

- 0.9.35 사용자 실게임 판정은 **FAIL**이다. 게임패드 파트너 입력에서 UI
  반응은 있었지만 `OnExec` 훅은 한 번도 발화하지 않았고
  `helicopter_native_partner_request_queued`도 없었다. 반대로 키보드 F 소환은
  `source=human_partner_guarded_hold`로 정상 동작했다. 따라서 `OnExec`는 입력
  요청이 아니라 그보다 뒤의 실행 lifecycle이라 이 빌드의 게임패드 경계로
  사용할 수 없다.
- 현재 게임 빌드의 `BP_PalPlayerController` cooked bytecode에서
  `OnStartCoopRequest`가 공개 Blueprint event로 존재하고 자식 Ubergraph로
  연결되는 것을 확인했다. 0.9.36은 로컬 플레이어 컨트롤러가 실제 발견된 뒤
  정확한 자식 경로
  `/Game/Pal/Blueprint/Controller/BP_PalPlayerController.BP_PalPlayerController_C:OnStartCoopRequest`
  관찰 훅만 지연 등록한다. 키보드·게임패드·리맵이 공유하는 기본 협동 요청을
  관찰하되 훅 안에서는 컨트롤러/현재 조이 컴포넌트 주소와 세대만 저장하고,
  다음 안정 틱이 기존 `schedule_partner_toggle` 큐로 전달한다. 다운스트림
  `OnExec/Start/Stop`, 전역 `OnOtomo_LongPressed`, 키 바인드 훅은 사용하지
  않는다. 대기 중인 네이티브 요청이 있으면 기존 F 안전 폴백은 앞질러
  디스패치할 수 없다.
- 같은 0.9.35 실게임 로그는 커스텀
  `BP_ZSFMountedMinigunComponent_C`가 0.05초/피해 48로 준비되고 약
  1.0396초 동안 `ShootBullet` 20회(약 19.24발/초)를 정상 디스패치했음을
  증명했다. 사용자에게 기본 기관총만 보였다는 판정과 함께 보면 커스텀 루프
  실패가 아니라 Native Ride가 다시 연 조이의 기존 `PalShooter + 지상 소총`이
  같은 LMB를 병행 처리한 것이 가장 타당하다. 커스텀 BP 내부에는 호출당 탄
  생성 경로가 하나이고 세션 컴포넌트도 하나뿐이다.
- 0.9.36은 탑승 확정과 2 Hz 전투 컨텍스트 갱신에서 정확한 현재 조이
  `PalShooter`에 전용 `SetDisableShootFlag(ZSFHelicopterMountedBaseWeapon)`
  lease를 적용한다. Shooter가 교체되면 새 세대도 차단하고, 하차 때 이 모드가
  소유한 FName 플래그만 모든 세대에서 해제한다. 조이의 지상 소총 장비,
  E/C ActiveSkillSlot, 조준 상태는 바꾸지 않는다. 따라서 탄 생성 권한은
  커스텀 1200 RPM 컴포넌트 하나이고 기존 pre-Ride raw trigger quiesce는
  이미 눌린 AI 연발을 끊는 용도로만 남는다.
- 실제 조작 계약은 **RMB 조준 + LMB 기관총 사격**, E/C 네이티브 탑승 스킬
  보존이다. 과거 원장 일부의 `RMB=기관총 발사`, `LMB=네이티브` 표현은 현재
  코드 및 사용자 실측과 맞지 않는 구기준이므로 보호 기준으로 사용하지 않는다.
  다만 커스텀 기관총 입력은 아직 물리 `LeftMouseButton` 폴링이다. 그래서
  이번 LMB 중첩 수정과 별개로 게임패드/리맵 기관총은 미검증이며, 다음 후보는
  정확한 조이 Shooter의 `PullTrigger/ReleaseTrigger` 요청을 세션 한정으로
  관찰해 기존 루프에 전달하는 것이다. 탑승 중 짧은 상호작용의 F/Interact1
  어댑터, 고정 기관총 총구 좌표, 퇴역 중복 함수 정의와 서비스 5%/설정 10%
  보너스 로켓 기본값 차이도 별도 정리 백로그다.
- 조이 Shooter 전용 플래그는 정상 종료 경로에서 두 차례 해제를 시도하고,
  실패한 lease를 버리지 않아 같은 종료 흐름 안의 일시 실패는 재시도된다. 다만
  `SetDisableShootFlag(false)`가 엔진 쪽에서 계속 실패하면 종료 뒤 별도 재시도
  스케줄은 없으므로 지상 사격 차단이 남을 수 있다. 배포 차단 결함은 아니지만
  사용자 하차 검증 때 함께 관찰할 P2 잔여 위험이다.
- 재현 단위 테스트는 자식 컨트롤러 요청 한정, 다른 컨트롤러 무개입, 다음 틱
  단일 디스패치, 같은 프레임 합치기, F 폴백 경합 차단, stale 컨트롤러·조이
  세대 거부, 조이 Shooter 플래그 재적용·교체 세대 추적·전수 복원을 검증한다.
  독립 Lua 테스트 27개, 모의 테스트 39개, 소스 및 스테이지 Lua 구문 검사,
  소스·두 활성 설치 릴리스 게이트가 모두 PASS했다. Blueprint/PAK 자산은
  변경하지 않았다.
- 서비스 Lua SHA-256은
  `3ED85B2D3174E95851645831DAD76BE74E3A0738445BF1859F0E2D88CCC23903`,
  Logic PAK은
  `C260082D1CFC7533C83A625A0F7C457B3E07E6FB411DD40F79B2CB43D28CC0CB`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  DLL은
  `D0536E23DB106C0D9ECA1735E39C52038C894CE561713DDFE99CC4B2B4DE87F3`,
  Workshop ZIP은
  `F731232618042B9C3206B90BA41A85FD7884D2EEE32602A2733B1B21F68ACC37`다.
- 2026-08-26 00:15 KST 0.9.36을 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260826-001523-0c5fab8b-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 남은 실게임 판정은 게임패드 소환 1회, RMB+LMB에서
  커스텀 1200 RPM만 보이는지, E/C·하차·재소환 회귀가 없는지다.

## 이전 배포 기록 (0.9.35)

- 사용자 실측은 키보드 헬기 소환은 정상이나 게임패드 파트너 스킬 입력은
  UI 반응만 있고 기존 Lua 소환 큐에 도달하지 않는 상태였다. 원인은 헬기
  토글이 `IsInputKeyDown(F)` 물리 키 폴링만 진입점으로 사용해, 게임이 이미
  처리한 컨트롤러·리맵 파트너 스킬 요청을 관찰하지 않았기 때문이다.
- 정확한 현재 조이의 임시 `PalPartnerSkillParameterComponent`에서 발생한
  `/Script/Pal.PalPartnerSkillParameterComponent:OnExec` 요청만 관찰한다.
  훅 안에서는 소환·하차나 네이티브 `OnExec/Start/Stop`을 호출하지 않고,
  컴포넌트 주소와 runtime/actor 세대만 저장한다. 다음 100 ms 안정 서비스
  틱이 기존 `schedule_partner_toggle` 큐로 전달하므로 기존 접근·탑승·하차·
  재소환 상태 기계와 0초 쿨다운 회피 계약을 그대로 사용한다.
- 다른 Pal 컴포넌트, 교체된 조이 세대, 맵 전환과 파괴 중 요청은 거부한다.
  같은 프레임의 중복 `OnExec`는 합치고, 동일 물리 입력이 기존 F 폴링에도
  보이면 native 요청이 해당 사이클을 소유해 한 번만 토글한다. 직접 F 경로는
  키보드 안전 폴백으로 보존했다.
- 재현 단위 테스트는 현재 조이 한정, 다른 컴포넌트 무개입, 훅 안 무소환,
  다음 틱 단일 디스패치, 같은 프레임 합치기, F 중복 방지, 탑승 중 stop,
  stale 세대 거부와 네이티브 lifecycle 무호출을 검증한다. 독립 Lua 테스트
  27개, 모의 테스트 39개, 소스 Lua 76개 구문 검사, 소스·스테이지·두 활성
  설치 릴리스 게이트가 모두 PASS했다. Blueprint/PAK 자산은 변경하지 않았다.
- 서비스 Lua SHA-256은
  `BEC3CA6A62658C1B42A93BD007B1E9AB742425013047C5E1EF0454DC97A9CC13`,
  Logic PAK은
  `C260082D1CFC7533C83A625A0F7C457B3E07E6FB411DD40F79B2CB43D28CC0CB`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  DLL은
  `D0536E23DB106C0D9ECA1735E39C52038C894CE561713DDFE99CC4B2B4DE87F3`,
  Workshop ZIP은
  `72AA38088A4C37B1167D031BFE925E1C7E013D1DABEF8B02AE13A5D5E1388B8A`다.
- 2026-08-25 23:46 KST 0.9.35를 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260825-234644-13ba8b33-local-full-check-deploy`에
  보존했다. 실게임 판정은 사용자가 수행한다. 도구가 띄운 게임 창은 사용자
  지시 직후 월드 진입 없이 정상 종료했다. 이후 23:47:40 KST에 새 Palworld
  세션이 시작됐으며 사용자 테스트 세션으로 보고 어떤 입력·종료도 하지 않았다.
  게임패드 1회 입력에서 `helicopter_native_partner_request_queued` 다음
  `helicopter_partner_toggle_dispatched source=native_partner_skill_request`와
  실제 헬기 도착을 함께 확인하면 최종 PASS다.

## 이전 배포 기록 (0.9.34)

- 2026-08-25 23:28 KST 사용자가 기관총 연사 속도를 최종적으로
  **1200 RPM**으로 지정했다. 조이 탑승 전용 단일 Blueprint CDO와 Lua의
  발사 간격을 `Const_ShootInterval=0.05` / 0.05초로 함께 변경했다. 20 ms
  폴링과 절대 마감, 최대 2발 따라잡기 구조는 유지하며 3초에 정확히 60회의
  `ShootBullet`을 디스패치하는 계약이다.
- 이번 변경은 연사 속도만 대상으로 했다. 탄퍼짐 5도, 고정 피해 48, 탄속
  30000, 무한 탄약, 카메라 중앙선·Visibility trace 조준 보정, 하단 기관총
  총구, 좌우 로켓 발사 위치와 기관총과 독립된 기존 보너스 로켓 설정을 모두
  보존했다. 0.9.33의 중복 착지 보조 lease 병합·AI Tick 재차단 수정도 그대로
  유지했다.
- UAssetWriter가 CDO 0.05/48/30000/5와 로컬 trigger 52-byte 직렬화를
  검증했고, `unreal_mcp`가 cooked Blueprint의 `ShootBullet` 공개 함수 구조를
  확인했다. Lua 76개 구문 검사, 헬기 종료·비행 스냅샷·서비스·사용자 설정
  테스트, 전체 모의 테스트 39개와 소스·스테이지·활성 설치 회귀 게이트가
  모두 PASS했다.
- 서비스 Lua SHA-256은
  `E9306370C0B04DC49E62193AC8E39912FFEDE7FAD42F3C8592456FA6C912BD42`,
  minigun UAsset/UExp는 각각
  `A1F64552EF217A8BF0F8BB1A0DCE8BE4959541F10C0656DF51A7415E728F2DC8` /
  `1A7DFBEF8F26705D7044304375175548164C1708F837CDCFBCDFDD9B9FC45CC0`,
  Logic PAK은
  `C260082D1CFC7533C83A625A0F7C457B3E07E6FB411DD40F79B2CB43D28CC0CB`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `D9100C0A4C447E631683A2276B8184007E6747BF06AA512A39438619E00C8B17`다.
- 2026-08-25 23:30 KST 0.9.34를 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260825-233011-dbd10fad-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 남은 실게임 판정은 1200 RPM 체감과 기존 하차·조준·
  몸 회전 수정에 회귀가 없는지다.

## 이전 배포 기록 (0.9.33)

- 2026-08-25 23:14 KST 사용자가 0.9.32 실게임에서 하차 뒤 조이가
  헬기의 마지막 조준점으로 계속 공격하고, 몸을 돌리지 못하며, 공중에
  한참 머무는 세 증상의 재발을 확인했다. 이번 로그에서 하차 직후
  `IsOverrideTarget=false`, `MovementType=0`, 중력 1, 이동 Tick 활성은
  정상이라 과거의 조준 플래그 잔존·비행형 오염 재발은 기각했다.
- 직접 원인은 같은 하차에 착지 보조가 두 번 생성되는 수명주기 경합이었다.
  23:13:59.798 `native_ride_lost` 보조가 시작된 뒤 4 ms 만에
  `session_finish_airborne` 보조가 다시 시작됐다. 첫 보조의 예약 콜백은
  자신이 교체됐다고 판단하며 새 보조가 소유한 조이 `ActionsComp` Tick을
  다시 켰다. 이후 공중에서 `BP_AIAction_FrontDashForLeave` 등의 전투
  루트모션이 재개되어 낙하 속도가 -31, -922, -68 등으로 반복 초기화됐고,
  31회·약 9.2초 뒤에야 워프 예비 경로로 착지했다. 이 공중 전투 상태가
  몸 회전·새 조준 갱신을 막아 세 증상을 한꺼번에 만들었다.
- 같은 조이에게 활성 착지 보조가 있으면 두 번째 호출은 새 owner를 만들지
  않고 정확한 기존 lease에 합친다. 교체된 옛 콜백은 새 owner의 AI Tick을
  복원할 수 없으며, 활성 보조는 공중 0.3초 샘플마다 `ActionsComp` Tick이
  다시 켜졌는지 재확인하고 즉시 끈다. 착지 확인, 조이 소실, 새 세션,
  전체 clear의 모든 출구에서 lease와 AI Tick을 함께 정리한다. 중복 호출은
  `helicopter_post_dismount_landing_assist_coalesced`, 네이티브 재활성화 수선은
  최종 요약의 `ai_reassertions`로 관찰한다.
- 재현 단위 테스트는 두 하차 호출이 동일 lease·단일 예약을 공유하는지,
  중간에 AI Tick을 강제로 다시 켜도 다음 샘플에서 꺼지는지, 착지 뒤에만
  AI가 복원되는지와 지상 하차가 stale lease를 남기지 않는지를 검증한다.
  Lua 76개 구문 검사, 헬기 종료·비행 스냅샷·서비스 테스트, 전체 모의
  테스트 39개, 소스·스테이지·활성 설치 회귀 게이트가 모두 PASS했다.
- 기관총 계약은 0.9.32와 동일한 탄퍼짐 5도, 1000 RPM, 고정 피해 48,
  무한 탄약이며 카메라 조준 보정과 기존 보너스 로켓 설정도 변경하지 않았다.
  서비스 Lua SHA-256은
  `13673B1FAE7B1DE645B006074CB789614542B2217BE54A6D4FA4FD1B50C17004`,
  Logic PAK은
  `1FDAB653E2C5FD5B3DEC36689BE993FC4541B1D5B9B63198A574CE488CEDE52B`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `555001026B187C92830CE652C9D7B937486D2DCCF16AAB4DBAF3498E0B56C80A`다.
- 2026-08-25 23:22 KST 0.9.33을 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260825-232237-74ef20cb-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 남은 실게임 판정은 공중 하차 직후 함께 낙하하는지,
  착지 뒤 조이가 새 표적으로 몸을 돌리고 새 조준점으로 공격하는지다.

## 이전 배포 기록 (0.9.32)

- 2026-08-25 23:07 KST 사용자가 기관총 탄퍼짐을 1도에서 5도로 올리도록
  지정했다. 조이 전용 단일 Blueprint CDO와 Lua 계약을
  `Const_ShootInterval=0.06`, `Const_WeaponDamage=48`,
  `Const_BulletSpeed=30000`, `Const_BulletAngle=5`로 생성·동기화했다.
  따라서 1000 RPM, 고정 피해 48, 무한 탄약, 카메라 중앙선·Visibility
  trace 조준 보정과 하단 기관총 총구는 그대로이며 탄퍼짐만 5도로 바뀌었다.
- 보너스 로켓은 직전 사용자 정정대로 기존 설정을 보존했다. 기관총과 독립된
  0.1초 판정 주기, Mod Options 기본 확률 10%와 선택지 0~90%, 서비스
  폴백 5%를 변경하지 않았다.
- cooked Blueprint의 `ShootBullet` 구조를 `unreal_mcp`로 확인했고,
  UAssetWriter가 CDO 0.06/48/30000/5와 로컬 trigger 52-byte 직렬화를
  검증했다. Lua 76개 구문 검사, 3초 50발(1000 RPM), 탄퍼짐 5도와 기존
  로켓 설정 보존, 헬기 종료·비행 스냅샷, 전체 모의 테스트 39개 및 소스·
  스테이지·활성 설치 회귀 게이트가 모두 PASS했다.
- 서비스 Lua SHA-256은
  `F0F62379485CABB496E662C42C33339C3BA776E2AE26DAF202A42E922E03248C`,
  minigun UAsset/UExp는 각각
  `A1F64552EF217A8BF0F8BB1A0DCE8BE4959541F10C0656DF51A7415E728F2DC8` /
  `9CDC1DF620A1CE2DD651CC7538F1D0615C800590EB3824B992A348634805D316`,
  Logic PAK은
  `12FF274AC5E84FA4182079E5DB3C662FEAC591DC5D0245229C97ACD11B7BA749`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `685F31A88D2E0270317FCCDB120D9F34BF789F5E4956EAACE7FB621AB35DC9A1`다.
- 2026-08-25 23:11 KST 0.9.32를 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260825-231109-fa7f0cc3-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 남은 실게임 판정은 1000 RPM과 5도 탄퍼짐의 체감뿐이다.

## 이전 배포 기록 (0.9.31)

- 2026-08-25 22:58 KST 사용자가 0.9.30의 1500 RPM은 빠르다고 판정해
  기관총을 1000 RPM으로 낮추고, 조준 보정 위에 의도적인 탄퍼짐 1도를
  복원하도록 지정했다. 단일 조이 전용 Blueprint CDO를
  `Const_ShootInterval=0.06`, `Const_WeaponDamage=48`,
  `Const_BulletSpeed=30000`, `Const_BulletAngle=1`로 다시 생성했다. Lua의
  절대 60ms 마감과 20ms 폴링·최대 2발 따라잡기도 같은 계약을 사용한다.
- 사용자는 처음에 보너스 로켓 확률을 종전의 10분의 1로 낮추도록 요청했지만,
  기관총 RPM과 로켓 판정의 관계를 확인한 뒤 **기존 설정 유지**로 정정했다.
  보너스 로켓은 기관총 탄환마다 판정하지 않고 독립된 0.1초 주기(10 Hz)로
  판정한다. 따라서 기관총 1500→1000 RPM 변경은 로켓 판정 횟수를 바꾸지
  않는다. Mod Options의 기존 확률 기본 10%, 선택지 0~90%, 저장 세대 v8과
  서비스 폴백 5%를 모두 0.9.30과 동일하게 보존했다.
- cooked Blueprint의 `ShootBullet` 구조를 `unreal_mcp`로 다시 확인했고,
  UAssetWriter가 CDO 0.06/48/30000/1과 로컬 trigger 52-byte 직렬화를
  검증했다. Lua 76개 구문 검사, 3초 50발(1000 RPM), 120ms 구간의 2발
  따라잡기, 탄퍼짐 1도, 기존 로켓 설정 보존, 헬기 종료 경로, 전체 모의
  테스트 39개와 소스·스테이지·활성 설치 회귀 게이트가 PASS했다.
- 서비스 Lua SHA-256은
  `4598A5297004B2CC8C3AF7E6CC2AB080BCE02A5E88B6C54B51FD9D2CC0D98630`,
  minigun UAsset/UExp는 각각
  `A1F64552EF217A8BF0F8BB1A0DCE8BE4959541F10C0656DF51A7415E728F2DC8` /
  `A16A3B21273FA6BBAB96A8A1372407CA95DE40D82F667CEA0113A5F3F3A8ED2B`,
  Logic PAK은
  `002C7185CECD9AE122EF9F6FC712C4345425BE88DB6C09226A68A813254015EB`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `D8D087143ED2F797CDECB274E2ED0E519230BD6B31990280D55C1CF0F13937C2`다.
- 2026-08-25 23:06 KST 0.9.31을 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260825-230623-479f8d06-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 남은 실게임 판정은 약 1000 RPM 체감, 조준 보정 위의
  1도 탄퍼짐, 기존 보너스 로켓 확률 설정 유지다.

## 이전 배포 기록 (0.9.30)

- 2026-08-25 22:37~22:38 KST 0.9.29 사용자 실게임 판정은 **기관총
  연사 속도 자체는 빨라졌지만, 피해 설정을 바꾼 뒤에는 다시 느려진 것처럼
  체감됐고 설정 피해량은 실제 피해에 영향을 주지 않았으며 조준점과 실제
  탄착점도 크게 어긋났다**는 것이다. 같은 세션 로그에는 약 19~20회/초의
  `ShootBullet` 디스패치와 피해 800→10→800 변경 때마다 D800/D010
  컴포넌트를 해제·재생성한 기록이 있다. 로그의 호출 수보다 사용자 화면
  판정을 우선하며, 설정 변경이 발사 컴포넌트 수명까지 끊던 구조를 폐기했다.
- 미니건 피해량을 Mod Options와 사용자 설정 스키마에서 완전히 제거했다
  (프레임워크 스키마 v8). 예전 저장 파일의 `machinegun_damage` 키가 남아
  서비스로 전달돼도 무시되며, 기관총 컴포넌트를 교체하거나 연사 시계를
  초기화하지 않는다. 피해별 `BP_ZSFMountedMinigunComponent_Dxxx` 12개
  자산과 런타임 선택표도 Logic PAK에서 제거했다. 기관총은 조이 탑승 세션에
  붙는 단 하나의 전용 Blueprint만 사용하고 피해는 CDO의 고정값 48이다.
  PalSchema 아이템 무기 경로는 사용하지 않으며 무한 탄약 계약도 유지한다.
- 단일 Blueprint CDO를 `Const_ShootInterval=0.04`,
  `Const_WeaponDamage=48`, `Const_BulletSpeed=30000`,
  `Const_BulletAngle=0`으로 다시 생성했다. 20ms 폴링과 절대 40ms 마감,
  최대 2발 따라잡기로 목표 25발/초(1500 RPM)를 유지한다. 이제 어떤 설정
  변경도 기관총 클래스를 바꾸지 않으므로 체감 공속이 설정 변경으로 되돌아갈
  경로가 없다.
- 정확도는 두 겹으로 수정했다. Blueprint의 피치·요 랜덤 탄퍼짐 ±4도를
  0도로 없앴고, 기존 `PlayerController:GetControlRotation()` 대신 실제
  화면을 그리는 `PlayerCameraManager:GetCameraRotation()`과 카메라 위치로
  중앙선을 만든다. 그 중앙선에 Visibility trace를 실행해 실제 충돌점을
  고른 뒤, 매 발사 마감 직전에 하단 기관총의 숨김 `GunMesh` 변환을
  `총구→충돌점` 방향으로 갱신한다. 100ms 헬기 틱 사이의 카메라 이동 때문에
  발사축이 뒤처지던 경로도 함께 제거했다. 트레이스가 실패하면 같은 카메라
  중앙선의 원거리 점으로 안전 폴백한다.
- 새 cooked Blueprint를 `unreal_mcp`로 검사해 `ShootBullet`, `PullTrigger`,
  `GetMuzzleTransform` 함수 구조가 유효함을 확인했다. `GetMuzzleTransform`은
  `GunMesh:GetSocketTransform("Socket_Muzzle")`를 사용하며, 현재 숨김
  SkeletalMeshComponent에는 실제 메시가 없어 Unreal의 표준 폴백으로 그
  컴포넌트 월드 변환이 총구 변환이 된다. 따라서 기존 하단 FrontMG 가이드
  위치와 좌우 로켓 `Mzl1_L`/`Mzl1_R` 위치는 보존했다.
- UAssetWriter 빌드·고정 CDO/직렬화 검증, Lua 76개 구문 검사, 1초 25발,
  지연 프레임 2발 따라잡기, 과거 피해 키 입력 뒤 동일 컴포넌트 유지,
  카메라 회전·Visibility 충돌점·발사 직전 조준 갱신, 헬기 종료 경로,
  전체 모의 테스트 39개, 소스·스테이지·활성 설치 회귀 게이트가 모두
  PASS했다. 서비스 Lua SHA-256은
  `63E991952D831939810552824F4A22F7D33C1C1F136FCA885FD716E35E18948B`,
  단일 minigun UAsset은
  `A1F64552EF217A8BF0F8BB1A0DCE8BE4959541F10C0656DF51A7415E728F2DC8`,
  Logic PAK은
  `1C350A369ECC4A7D8209AFC41341A231DCDDE7ABBF8F88E24CDEF6A4069F0441`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `EF293B690B8D2C564BA41531036766717FBF78C23DD1DA60DEB1A9D0EF9DECCC`다.
- 2026-08-25 22:55 KST 0.9.30을 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260825-225551-98abc1ed-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 남은 실게임 판정은 설정 메뉴에서 미니건 피해 항목이
  사라졌는지, 설정 변경 뒤에도 약 25발/초가 유지되는지, 조준점과 탄착점이
  일치하는지다.

## 이전 배포 기록 (0.9.29)

- 2026-08-25 22:16 KST 0.9.28 사용자 실게임에서 탄환은 계속 발사됐지만,
  설정 피해량을 800으로 바꿔도 체감 피해가 달라지지 않았고 연사 속도도
  기대보다 낮다는 결과를 받았다. 같은 세션 로그에는 Lua 설정값과 생성된
  인스턴스 판독값이 800으로 바뀐 반면, 실제 디스패치 캐던스는 대체로
  초당 17~19회였다. 따라서 로그의 인스턴스 판독값만으로 실제 탄환 피해와
  20발/초를 보장했다는 이전 판단을 철회한다.
- 조이 전용 복제 자산을 다시 덤프하고 `ShootBullet` bytecode를 검사한 결과,
  복제 Blueprint CDO에는 원본 값인 `Const_ShootInterval=0.1`,
  `Const_WeaponDamage=100`, `Const_BulletSpeed=30000`,
  `Const_BulletAngle=1`이 그대로 들어 있었다. 이 속성들은 인스턴스 편집
  비활성 플래그를 가지며, 0.9.28까지는 컴포넌트를 만든 뒤 Lua에서 값을
  덮어쓰고 판독하는 방식이었다. 0.9.29은 이 사후 덮어쓰기를 제거하고
  복제 무기 자산 자체의 CDO를 수정한다.
- 설정이 허용하는 피해량 `10, 20, 30, 40, 48, 60, 80, 100, 150, 200,
  300, 500, 800`마다 별도 Blueprint 클래스를 만들었다. 모든 클래스는
  CDO에 발사 간격 0.05초, 해당 피해량, 탄속 30000, 탄퍼짐 4를 직접
  저장한다. 설정 변경 시 현재 컴포넌트 속성을 쓰지 않고 해당 피해 클래스의
  컴포넌트로 교체하며, 생성 직후 네 CDO 값을 다시 읽어 계약과 다르면
  발사를 닫는다. 기본 피해 48은 기존 클래스 이름을 유지하고 나머지는
  `BP_ZSFMountedMinigunComponent_Dxxx` 이름을 사용한다.
- 이 탑승 기관총은 PalSchema 아이템 무기나 `PalShooter` 장착 무기가 아니다.
  조이 액터에 직접 붙이는 적 무장헬기 계열 `ActorComponent` 복제본이며,
  그 공개 `ShootBullet` 함수가 `BP_AAMachineGunBullet`을 생성한 뒤
  `SetWeaponDamage(Const_WeaponDamage)`를 호출한다. PalSchema는 모드의
  지상 소총·미사일 아이템에는 계속 필요하지만 이 기관총의 피해·연사 계약에는
  관여하지 않는다. Native Ride 입력이 별도 PalShooter 무기로 연결되지 않았던
  과거 전용 아이템 무기 경로는 다시 사용하지 않았다.
- 고정 지연 50ms 반복은 한 프레임이 늦을 때 그 지연이 계속 누적되어 실제
  호출이 초당 17~19회로 떨어질 수 있었다. 0.9.29은 25ms마다 상태를 확인하고
  절대 50ms 발사 시점을 전진시킨다. 늦어진 프레임에서는 최대 두 발까지
  따라잡아 목표 20회/초를 유지하며, 긴 멈춤 뒤 무제한 몰아쏘기는 막는다.
  무한 탄약, 조이 탑승 전용, 총구·좌우 로켓 위치, 사운드와 10Hz 보너스
  로켓 판정은 유지한다.
- UAssetWriter 빌드 및 13개 자산 CDO/직렬화 검증, Lua 구문 검사, 이상적
  1초 20발과 110ms 지연 프레임의 2발 따라잡기 단위 테스트, 피해 80→500→48
  실시간 클래스 교체, 헬기 종료 경로, 전체 모의 테스트 39개, 소스·스테이지·
  활성 설치 회귀 게이트가 PASS했다. 서비스 Lua SHA-256은
  `257EACE965FC8C961DE1DA7DFA093059FE5D2906C42373F6D7BAF38520E1B78E`,
  Logic PAK은
  `594396A12F0707956C6A49739DA5A9419E5A6CE931A47F580EB8672CF5057BCC`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `42C58532FDB8662F32951D7115D4F75DE74746BEA5004E2F92132637F22840FB`다.
- 2026-08-25 22:33 KST 0.9.29을 두 활성 Lua 설치와 게임 PAK 위치에
  INFO 기록으로 배포했다. 직전 설치 117개 파일은
  `Archive/runtime-backups/20260825-223316-b1818849-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았다. 남은 실게임
  판정은 피해 10과 800의 명확한 차이, 설정 변경 뒤 새 클래스 적용,
  LMB 유지 중 약 20발/초, 총구·좌우 로켓 위치와 정상 종료다.

## 이전 배포 기록 (0.9.28)

- 2026-08-25 21:56~21:57 KST 0.9.27 사용자 실게임 뒤 제공된 화면과
  설명으로 **탄환은 실제로 발사되고 있었고**, 결함은 총구 위치 불일치와
  기대보다 낮은 연사 속도였음이 확인됐다. 이전 판정은
  `CurrentShootCount=0`을 화면의 실제 탄환 유무와 동일시해 서로 다른
  관측 경로를 섞은 오판이다. 이 카운터는 현재 직접 디스패치 경로에서
  권위 있는 발사 성공 지표가 아니며, 탄환 부재의 증거로 사용하지 않는다.
- 0.9.27은 `ShootBullet` 호출 자체가 성공한 뒤에도 카운터가 그대로라는
  이유로 연속 3회 실패로 판정해, LMB를 누를 때마다 약 3회의 디스패치만
  보내고 루프를 강제 종료했다. 0.9.28은 이 차단을 제거했다. 게임 스레드의
  50ms 반복 호출은 디스패치가 성공하면 카운터 값과 무관하게 계속되며,
  실제 UFunction 호출 예외가 연속 3회 발생할 때만 안전 차단한다. 목표
  명령 캐던스는 초당 20회(1200 RPM, 원본 0.1초 기준의 2배)다.
  `helicopter_machinegun_dispatch_cadence_observed`는 이 모드가 소유한
  디스패치 수를 기록할 뿐, 실제 탄환 수의 대체 증거로 과장하지 않는다.
- 기관총 발사 위치는 중앙 폭장 소켓 `Mzl_Bomb`에서 제거했다. 현재 게임의
  원본 `BP_CombatHeli`를 다시 추출해 FrontMG가 `SetGunMesh`로 받는 숨김
  가이드 `CombatHeli_Gun_GEN_VARIABLE`을 확인했고, 그 정확한 헬기 로컬
  위치 `(X=240.5333727394957, Y=0, Z=59.38558602521957)`를 기체의
  전방·우측·상단 축으로 월드 변환해 사용한다. 좌우 로켓은 계속
  `Mzl1_L`/`Mzl1_R`에서 번갈아 발사한다.
- 조이 전용 헬기 한정, 무한 탄약, 설정의 미니건 피해량, 미니건 사운드,
  10Hz 보너스 로켓 판정은 유지했다. 조이 전용 컴포넌트와 Logic/Native
  PAK은 다시 생성하지 않아 0.9.26 이후 검증된 자산 직렬화를 보존했다.
- Lua 구문 검사, 카운터가 0인 채로 20회 연속 직접 디스패치되는 단위
  테스트, 실제 호출 예외 3회 시 안전 차단, 해제 뒤 낡은 콜백 무효화,
  헬기 종료 경로, 전체 모의 테스트 39개, 소스·스테이지·활성 설치 전용
  회귀 게이트가 PASS했다. 서비스 Lua SHA-256은
  `B4236094E628C33C0FDD557333E56BC677E42A9D34F654D59F01E8C08118C134`,
  Logic PAK은
  `9C8B8784DC00E24C4ABC5634A4F1612D003F366AB5E9F46BB673F1E10F4FA795`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `441D597C2A8A1CF1EBB853A773E677A3B3F99C2D73FE1A7B987A6573EBA248B6`다.
- 2026-08-25 22:11 KST 0.9.28을 두 활성 Lua 설치와 게임 PAK 위치에
  배포했다. 직전 설치는
  `Archive/runtime-backups/20260825-221109-dfe09bda-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 남은 실게임 판정은 LMB 유지 중 실제 탄환이 끊기지
  않고 약 20발/초로 보이는지, 탄환이 하단 기관총과 맞는 위치에서 나오는지,
  LMB 해제 시 정지하는지, 로켓이 좌우 발사구와 일치하는지다.

## 이전 배포 기록 (0.9.27)

- 0.9.26 실게임에서 `PullTrigger` 디스패치는 성공했지만 9.59초 동안
  노출된 발사 카운터가 0이어서, 당시에는 Blueprint 타이머 래퍼가 탄환을
  만들지 못했다고 해석했다. 0.9.27은 LMB 상승 에지에서 별도 게임 스레드
  반복 액션 하나를 만들고, 50ms마다 조이 전용 컴포넌트의 공개된 무매개변수
  `ShootBullet` Blueprint 본문을 직접 호출한다. 숫자 Ubergraph entry,
  고빈도 UFunction 훅, 수동 탄환 클래스 스폰은 사용하지 않는다.
- 0.9.27 배포 당시에는 각 발의 호출 전후 `CurrentShootCount`가 실제로
  달라져야 성공으로 기록했다. 디스패치만 성공하고 카운터가 움직이지 않으면
  실패로 처리해 연속 3회 뒤 발사 루프·사운드·트리거를 자동 종료했다.
  이후 사용자 화면에서 탄환 발사가 확인됐으므로 이 성공 조건은 잘못된
  진단 기준이었으며 0.9.28에서 폐기했다. 1초 단위 카운터 계측 또한 실제
  탄환이나 캐던스를 확정하는 자료가 아니라 참고용 진단값으로 강등했다.
  이 오류는 같은 LMB 유지 중에는 잠겨 100ms 감시 루프가 재시작하지 못하고,
  사용자가 LMB를 실제로 놓은 뒤에만 다음 시도를 허용한다.
  최종 자산의 `ShootBullet` bytecode를 다시 순회해
  `BeginDeferredActorSpawnFromClass`→`FinishSpawningActor`→`SetWeaponDamage`와
  `Add_IntInt` 카운터 증가가 함수 본문에 직접 있고 별도 사격 상태 게이트가
  없음을 확인했다.
- 발사 루프는 runtime/actor 세대 토큰 외에도 탑승 session token,
  mount serial, 컴포넌트 주소를 함께 캡처한다. 해제 시 스칼라 소유권을 먼저
  지우고 반복 액션을 취소한 다음 `ReleaseTrigger`와 사운드를 정리하므로,
  하차·재소환 뒤 취소 유예 중인 낡은 콜백은 새 세션을 발사하거나 멈출 수
  없다. 50ms 콜백 자체도 LMB 해제를 읽어 최대 한 주기 안에 멈춘다.
- 탄창·재장전 없는 무한 탄약, 설정의 미니건 피해량, 하단 중앙
  `Mzl_Bomb` 총구, 좌우 `Mzl1_L`/`Mzl1_R` 로켓 발사구, 미니건 사운드와
  10Hz 보너스 로켓 판정은 그대로 유지한다. 0.9.26에서 로드 안정성이
  확인된 조이 전용 자산과 Logic PAK은 바꾸지 않았다.
- Lua 구문 검사, 직접 발사/카운터 검증/3회 실패 차단/해제 후 낡은 콜백
  무효화 단위 테스트, 헬기 종료 경로 테스트, 전체 모의 테스트 39개,
  소스·스테이지·활성 설치 전용 회귀 게이트가 PASS했다. 서비스 Lua
  SHA-256은
  `9990AE4C86C5A58E82E9FD5ECEB4959A84A36CA42CCF28287A654209E5840FFC`,
  Logic PAK은
  `9C8B8784DC00E24C4ABC5634A4F1612D003F366AB5E9F46BB673F1E10F4FA795`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `48B62B07D58C249BC9F229CC56023C5F758C9A3B5ACB934BC70A31DB0B252665`다.
  소스·스테이지·두 활성 Lua 사본과 0.9.27 버전이 일치한다.
- 2026-08-25 21:42 KST 최종 활성 설치를 INFO 기록으로 갱신했다. 직전
  0.9.27 1차 후보 117개 파일은
  `Archive/runtime-backups/20260825-214243-ddd0b492-local-full-check-deploy`,
  그 전 0.9.26 설치는
  `Archive/runtime-backups/20260825-213954-e06017bd-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임·PIE는 실행하지 않았고 Palworld
  프로세스는 0개다. 사용자 실게임 판정 항목은 탑승 무크래시, 실제 탄환,
  약 20발/초, 하단 총구·좌우 로켓, LMB 해제 즉시 정지다.

## 이전 배포 기록 (0.9.26)

- 2026-08-25 21:30 KST 사용자 실게임에서 0.9.26은 부팅·월드 진입·
  헬리콥터 탑승을 통과했고, 0.9.25의 `Serial size mismatch`는 재발하지
  않았다. 게임도 테스트 뒤 정상 종료됐으며 새 크래시 폴더가 생기지 않았다.
  따라서 0.9.26 자산의 로드·탑승 안정성은 PASS다.
- 같은 세션에서 LMB는 21:30:02.297부터 21:30:11.884까지 약 9.59초
  유지됐고, 조이 전용 컴포넌트는 `Const_ShootInterval=0.05`, 피해 48,
  무탄창·무한 탄약 상태로 준비됐다. `AKE_GatlingGun_MiniGun_Shot` 루프와
  종료음, `PullTrigger`/`ReleaseTrigger` 디스패치는 모두 성공했다.
  그러나 1초 간격 계측 표본 전부에서 `CurrentShootCount=0`,
  `observed_shots=0`, `observed_shots_per_second=0.0`이었다. 당시에는 이를
  **FAIL(소리만 재생)**로 분류했지만, 이후 사용자 화면·설명으로 카운터가
  실제 탄환을 대표하지 않음이 드러났다. 따라서 이 표본으로 탄환 부재까지
  단정한 판정은 철회하며, 확정된 사실은 노출 카운터가 0이었다는 것뿐이다.
- 당시 결론: 동적으로 추가한 컴포넌트의 로컬 `PullTrigger` UFunction은
  `ProcessEvent` 자체는 반환하지만 노출 카운터를 올리지 않았다. 다음 후보는 숫자
  Ubergraph entry나 고빈도 훅을 쓰지 않고, 안전한 게임 스레드 반복 액션에서
  공개된 무매개변수 Blueprint `ShootBullet`을 0.05초마다 직접 호출하며
  호출을 모드 소유 캐던스로 관리하는 것이다. 카운터 증가는 성공 조건으로
  다시 사용하지 않는다.

- 0.9.25는 부팅·월드 진입까지는 통과했지만, 2026-08-25 20:13 KST
  사용자 실게임에서 헬리콥터 탑승 시 시작 60초 만에
  `LowLevelFatalError`로 종료됐다. 크래시 ID는
  `UECC-Windows-37AE70E541EF65D08B22FDA4305308D6_0000`이고,
  `FAsyncLoadingThread`가 조이 전용
  `BP_ZSFMountedMinigunComponent_C:PullTrigger`를 읽을 때
  `Serial size mismatch: Got 52, Expected 54`를 보고했다. 따라서
  0.9.25의 헬기 탑승 판정은 FAIL이며 해당 자산은 폐기한다.
- 원인은 0.9.25 생성기가 `PullTrigger`/`ReleaseTrigger`에서 `FUNC_Net`
  계열 플래그를 제거하면서 UFunction의 네트워크 전용 2바이트
  `RepOffset` 꼬리를 남긴 것이다. 현재 게임 원본의 두 함수는 각각
  export 54바이트·미해석 꼬리 10바이트이고, 로컬 함수로 바꾼 뒤에는
  52바이트·8바이트여야 한다. 0.9.25는 플래그만 로컬이면서 export 크기와
  꼬리는 여전히 54·10이라 비동기 로더가 정확히 2바이트 차이로 중단됐다.
- 사용자 크래시 직후 작업 폴더 전체를 되돌리지 않고 0.9.25에서 달라진
  `Info.json`, 헬기 `service.lua`, Logic PAK의 활성 사본 7개만 0.9.23
  값으로 복구했다. 복구 전 파일은
  `Archive/runtime-backups/20260825-201506-0925-serialization-crash-targeted-restore`에
  보존했다. 저장 파일과 다른 모드는 건드리지 않았다.
- 0.9.26 생성기는 두 트리거의 원본 플래그·10바이트 꼬리·0값을 먼저
  확인한 뒤 네트워크 플래그와 함수별 `RepOffset` 2바이트를 함께 제거한다.
  검증기는 두 함수가 로컬 플래그, export 52바이트, 꼬리 8바이트인지
  강제한다. Unreal MCP의 cooked Blueprint 함수 검사에서도 두 함수 모두
  조이 전용 패키지의 매개변수 없는 로컬 `BlueprintCallable`/
  `BlueprintEvent`로 확인됐다. 원본 발사 타이머와 `ShootBullet` bytecode,
  import 64개/export 10개는 유지했다.
- 수정 자산 UAsset SHA-256은
  `A1F64552EF217A8BF0F8BB1A0DCE8BE4959541F10C0656DF51A7415E728F2DC8`,
  UExp는
  `265DB3E443D1587DD9BD8C1D1F3D080D422746E189672F80576B5B8871C450D6`다.
  최종 Workshop PAK에서 두 파일을 다시 추출해 같은 해시와 52바이트
  로컬 함수 계약을 재검증했다. Logic PAK SHA-256은
  `9C8B8784DC00E24C4ABC5634A4F1612D003F366AB5E9F46BB673F1E10F4FA795`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `FAF92657C6159622ED90E261F1ED494D1ECDC86BAC9CAB2922FDDF0F56B0D7E3`다.
  활성 `service.lua`는 기능 변경 없이
  `4A6E170670D001A5C2DF88EFC45118FFFC3FA111DC561A1175F5CADB28908827`다.
- UAssetWriter Release 빌드, 자산 재읽기, Unreal cooked 함수 구조 검사,
  최종 PAK 재추출, Lua 헬기 단위 테스트, 전체 모의 테스트 39개,
  소스·스테이지·활성 설치 릴리스 게이트가 PASS했다. 활성 설치 버전은
  0.9.26이고 배포 직전 0.9.23 안전본은
  `Archive/runtime-backups/20260825-201946-ea9bb5c0-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임은 실행하지 않았고 Palworld 프로세스
  0개를 확인했다. 부팅·월드 진입·헬기 탑승·미니건 발사 및 실제 초당
  발사 수는 사용자 실게임 재검증 대기다.

## 이전 배포 기록 (0.9.25)

- 0.9.24 사용자 실게임 판정은 시작 불가 FAIL이다. 2026-08-25 19:57 KST,
  실행 23초 만에 `EXCEPTION_ACCESS_VIOLATION`이 주소 `0x10` 읽기에서
  발생했고 호출 스택 대부분이 UE4SS였다. 크래시 ID는
  `UECC-Windows-48FCF9764A74F29C70187EBB6B5ADB89_0000`이며, 이번에는
  강제 종료가 아닌 정상 실행 중 크래시다. 0.9.24를 즉시 폐기하고 활성본을
  0.9.23으로 정확히 복구했으며 저장 파일과 다른 모드는 건드리지 않았다.
  실패 설치는
  `Archive/runtime-backups/20260825-195928-c8b790de-local-full-check-deploy`와
  UE4SS/게임 크래시 덤프에 보존했다.
- 0.9.25는 위험했던 숫자 Ubergraph entry 181/186 직접 호출을 소스와
  설치본에서 완전히 제거한다. 현재 게임의
  `/Game/Pal/Blueprint/Character/Machine/CombatHeli/`
  `BP_CombatHeliRpidWeaponComponent`를 조이 전용
  `/Game/Mods/ZoeSupportFire/Helicopter/Weapons/`
  `BP_ZSFMountedMinigunComponent`로 복제했다. 원본의 import 64개/export
  10개와 발사 타이머·`ShootBullet` bytecode는 그대로 보존하고,
  `PullTrigger`/`ReleaseTrigger`에서 `Net`, `NetReliable`, `NetMulticast`
  플래그만 제거했다. 따라서 Lua는 숫자 진입점이나 수동 탄환 스폰 없이
  조이 전용 Blueprint의 일반 로컬 함수를 호출한다. stock 적 헬기 패키지는
  오버레이하지 않는다.
- 전용 자산 UAsset SHA-256은
  `A4D3DF210EFA066A507A989C0148E1571E3429087CDAAE37B0C3E2F21CA41D2E`,
  UExp는
  `4DA67EF23C70B13E8BCEAFE4FDD39BACD14123F26D52F026F489DA28F7B44BD4`다.
  0.05초(목표 1200 RPM), 조이 전용 피해량 설정, 구조적 무제한 탄약,
  동체 하단 `Mzl_Bomb` 발사점, 보너스 로켓의 0.1초 판정과
  `Mzl1_L`/`Mzl1_R` 교대 발사, 실제 `CurrentShootCount` 계측은 유지했다.
- 자산 재생성·함수 플래그·PAK 폐쇄 검증, Lua 구문 검사, 헬기 서비스와
  마무리 단위 테스트, 전체 모의 테스트 39개, 소스·스테이지·활성 설치
  릴리스 게이트가 PASS했다. 활성 `service.lua` SHA-256은
  `4A6E170670D001A5C2DF88EFC45118FFFC3FA111DC561A1175F5CADB28908827`,
  Logic PAK은
  `F4BE47626967D1D29CCE4A5AF2FA8583DD9B7867C06AEC0171466ED93C715D76`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `CF5B7EC756F4B9F2AA91110D83017AF0F2CC80C366C0146BA87920CB43B28D56`다.
  복구된 0.9.23 설치는
  `Archive/runtime-backups/20260825-200716-e74148c6-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 인게임 테스트는 하지 않았고 Palworld
  프로세스 0개를 확인했다.
- 2026-08-25 20:09~20:10 KST 사용자 실게임에서 0.9.25의 게임 부팅,
  월드 진입, 정상 종료가 PASS했다. 같은 세션 UE4SS 로그에서
  `runtime_started`, 맵 전환별 서비스 재개, `MainWorld_5` 플레이어 발견,
  자산 워밍업 완료를 확인했고 ZSF 오류와 새 크래시는 없었다. 종료 뒤
  Palworld 프로세스는 0개이며 최신 크래시 폴더는 여전히 19:57 KST의
  폐기된 0.9.24 크래시다. 이 세션에는 헬리콥터 생성·탑승·트리거 기록이
  없으므로 미니건 발사와 실제 초당 발사 수 판정만 사용자 테스트 대기다.

## 이전 배포 기록 (0.9.24)

- 0.9.23은 19:51:53부터 약 5초간 트리거가 유지됐음에도 실제
  `ShootBullet` 콜백과 `CurrentShootCount` 증가가 모두 0회였다. 이에
  cooked Blueprint에서 확인한 로컬 Ubergraph entry 181/186을 Lua가 직접
  호출하도록 만들었으나, 사용자 실행에서 위 UE4SS 시작 크래시가 발생했다.
  이 방식은 단위 테스트 통과 여부와 관계없이 안전하지 않은 실패 경로로
  분류하며 다시 사용하지 않는다.
- 실패 설치의 `service.lua` SHA-256은
  `6B66B7FD1899B6AA0EF649A80A81F17936D295D26B27C017A86C02225D5CBC79`,
  Logic PAK은
  `AC77CB4F4577EAC632F38BAAF8BA497F7C802AB8055B00ECA8905431C0F81EC6`,
  Workshop ZIP은
  `5F3B44714D6D0F0A77824AAF084157736C00DBCE3E3C97BD19DE39F983899DDF`다.

## 이전 배포 기록 (0.9.23)

- 0.9.22 사용자 실게임 판정은 미니건이 육안상 초당 5발도 되지 않는 것
  같아 FAIL이다. 같은 세션 로그는 컴포넌트가 `shoot_interval=0.05`로
  생성됐고 19:41:32.239부터 19:42:02.700까지 같은 주소의 트리거가 중단
  없이 유지됐음을 보여 입력 에지나 반복 Release가 원인은 아니다. 함께
  제출된 EXCEPTION_ACCESS_VIOLATION 창은 사용자가 게임을 강제 종료한 뒤
  나온 것이라고 확인했으므로 모드 크래시 증거에서는 제외한다.
- 현재 게임의 cooked `BP_CombatHeliRpidWeaponComponent`를 직접 추출해
  bytecode를 확인했다. `PullTrigger`는 `Const_ShootInterval`을 float로
  변환해 `K2_SetTimerDelegate(ShootBullet, loop=true)`에 넘기며,
  `ShootBullet`는 실제 실행마다 `CurrentShootCount`를 1 올린다. 따라서
  설정 로그만으로 발사 수를 추측하지 않고 이 BP 소유 누적값을 1초마다
  읽어 `helicopter_machinegun_cadence_observed`에 실제 콜백 수와 초당
  발사 수를 기록한다. 생성 직후 `Const_ShootInterval` 실값도
  `shoot_interval_readback`으로 남긴다. 고빈도 UE4SS 훅, 추가 투사체 스폰,
  직접 `ShootBullet` 호출은 추가하지 않았다.
- Lua 구문 검사, 헬기 단위 테스트, 전체 모의 테스트 39개와
  소스·스테이지·활성 설치 릴리스 게이트가 PASS했다. 소스와 활성 설치
  두 곳의 `service.lua` SHA-256은
  `DF7DBB0ABB8F5070342744D05A1908F3B2E4AD05E447F598DD6803219074F704`,
  Logic PAK은
  `AC77CB4F4577EAC632F38BAAF8BA497F7C802AB8055B00ECA8905431C0F81EC6`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `2BDEBEEBB00819BAA872D6A90306F1B0F818051D9E51860534219382726B5007`다.
  0.9.22 설치는
  `Archive/runtime-backups/20260825-194725-30133e8f-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 인게임 테스트는 하지 않았고 Palworld
  프로세스 0개를 확인했다.

## 이전 배포 기록 (0.9.22)

- 조이 탑승 세션에만 만드는 임시
  `BP_CombatHeliRpidWeaponComponent`의 `Const_ShootInterval`을
  `0.1 -> 0.05초`로 줄여 미니건 연사력을 600 RPM에서 1200 RPM으로
  정확히 두 배 올렸다. 발당 피해 설정, 4도 탄퍼짐, 탄속, 동체 하단
  `Mzl_Bomb` 발사점과 탄창·재장전 상태가 없는 무제한 탄약 계약은
  바꾸지 않았다. 적 헬기와 조이의 지상 무기는 영향을 받지 않는다.
- 미니건 공속 상승으로 보너스 로켓까지 두 배 자주 나오지 않도록 로켓
  판정 간격을 별도 `bonus_rocket_trial_interval=0.1초`로 분리했다. 기존
  로켓 확률·피해량과 초당 판정 횟수, 실제 발사 성공 때마다
  `Mzl1_L -> Mzl1_R`로 교대하는 좌우 무장 계약은 그대로다.
- Lua 구문 검사, 헬기 단위 테스트, 전체 모의 테스트 39개와
  소스·스테이지·활성 설치 릴리스 게이트가 모두 PASS했다. 소스와 활성
  설치 두 곳의 `service.lua` SHA-256은
  `EB9372D457A3C6547EB4A9BC7B29753204369AD1FB6A440579B76C93D3DDC522`,
  Logic PAK은
  `AC77CB4F4577EAC632F38BAAF8BA497F7C802AB8055B00ECA8905431C0F81EC6`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `9FDFDE8D861F4C33DF3E8F2F776C66A13A87BDC310C1D5CFF7263776F0985916`다.
  0.9.21 설치는
  `Archive/runtime-backups/20260825-193858-1366e259-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 인게임 테스트는 하지 않았고 Palworld
  프로세스 0개를 확인했다.

## 이전 배포 기록 (0.9.21)

- `Zoe Helicopter Minigun Damage` 설정은 조이 탑승 헬기에 세션 한정으로
  추가하는 `BP_CombatHeliRpidWeaponComponent`의 피해만 바꾼다. 적 헬기,
  조이 지상 소총, 플레이어 무기와 다른 팰에는 적용되지 않는다. 메뉴에서도
  한국어 라벨을 `조이 전용 헬기 미니건 피해량`으로 명확히 바꾸고 설정
  스키마 세대를 7로 올렸다.
- 현재 게임 `SK_AttackHelicopter_Skeleton`의 cooked socket 계약을 직접
  추출·확인했다. `Mzl_Bomb`은 root 상대 `(0, 0, 78.2629)`인 동체 하부
  중앙이고, `Mzl1_L`/`Mzl1_R`은 각각 Y `-242.50671`/`+242.50671`, Z
  `124.359607`인 좌우 무장 발사점이다. 미니건 조준용 컴포넌트는 이제
  `Mzl_Bomb`에서 시작하고, 보너스 로켓은 실제 발사에 성공할 때마다
  `Mzl1_L -> Mzl1_R` 순서로 번갈아 발사한다. 각 로켓은 선택된 발사점에서
  카메라 조준점까지 방향을 다시 계산한다.
- 설정·헬기 소켓 단위 테스트, 전체 모의 테스트 39개와 소스·스테이지·활성
  설치 릴리스 게이트가 PASS했다. 활성 설치와 일치하는 `service.lua`
  SHA-256은
  `B296F40986FA21688F1D8EB320B9EDBEE12FB219BDDC668642DB72A90222E9A0`,
  `user_config.lua`는
  `C7C6A76591B68F24FCCF86C024D971ACD7F18AF8852DB0AADA2AF157ABC431D0`,
  `mod_options_bridge.lua`는
  `45D89B33FBA386F8D1E26AFA23F252D1802305033C1FC7C1C7B60C7CAD663F12`다.
  Logic PAK SHA-256은
  `AC77CB4F4577EAC632F38BAAF8BA497F7C802AB8055B00ECA8905431C0F81EC6`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `22F8015574F82A3ABA09FEB1C03F68DB3DC9831E1DD62D4B0F40E989DE15F05C`다.
  0.9.20 설치는
  `Archive/runtime-backups/20260825-193039-add6dad6-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 인게임 테스트는 하지 않았고 Palworld
  프로세스 0개를 확인했다.

## 이전 배포 기록 (0.9.20)

- Mod Options의 헬리콥터 섹션에 `Helicopter Minigun Damage` / `헬기
  미니건 피해량` 프리셋을 추가했다. 기본값은 48이며 선택지는
  `10, 20, 30, 40, 48, 60, 80, 100, 150, 200, 300, 500, 800`이다.
  설정 스키마 세대를 6으로 올려 기존 설치에서도 새 항목이 다시 등록된다.
- 선택값은 다음 탑승에만 저장되는 값이 아니다. 탑승 전에는 새
  `BP_CombatHeliRpidWeaponComponent` 생성 시 적용되고, 탑승 중 변경하면
  현재 컴포넌트의 `Const_WeaponDamage`도 즉시 갱신되어 다음 탄부터
  반영된다. 발사 간격 0.1초와 무제한 탄약 계약은 변하지 않는다.
- 설정·헬기 단위 테스트, 전체 모의 테스트 39개와 소스·스테이지·활성
  설치 릴리스 게이트가 PASS했다. 활성 설치와 일치하는 `service.lua`
  SHA-256은
  `1F8185CC06176850050F901FD3BE7663E6CCFA9D30D82843B04D8F1332943F4D`,
  `user_config.lua`는
  `2CC9E025F028C018F6D4E8DEA3C5C0DE44EAF758DAA5CC36D121EF050196EB5D`,
  `mod_options_bridge.lua`는
  `D5AD8A3882EF685E5D2FF443DC29E6055895C9313233614D85690F5B3A40AD41`다.
  Logic PAK SHA-256은
  `AC77CB4F4577EAC632F38BAAF8BA497F7C802AB8055B00ECA8905431C0F81EC6`,
  Native PAK은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP은
  `7D745CF9FFBE45CA4AA1A1FE589C7D8301E164735608DA23C6CD9DDF3A6827D0`다.
  0.9.19 설치는
  `Archive/runtime-backups/20260825-080649-72c2f827-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임을 실행하지 않았고 Palworld 프로세스
  0개를 확인한 뒤 컴퓨터 종료를 예약한다.

## 이전 배포 기록 (0.9.19)

- 2026-08-25 사용자 실게임 판정: 0.9.18도 기관총 총알이 전혀 발사되지
  않아 FAIL이다. 진단 로그에서 Ride 직전 stock
  `BP_GatlingGun_NPC_GrassBoss`가 정확히 생성·장착됐고
  `IsInfinityMagazine=true`였지만, 탑승 중 `OnShootBullet`은 한 번도
  관측되지 않았다. 따라서 0발 진단값이나 탄창이 원인이 아니라 Native
  Ride가 교체된 `PalShooterComponent` 무기로 좌클릭을 전달하지 않는 것이
  현재 실패 원인이다. 하차 때 `GenerateWeapn(3, false)` 뒤에도 Gatling이
  남아 generator cache를 통한 복구 역시 신뢰할 수 없음을 확인했다.
- 0.9.19는 PalShooter 무기 교환과 generator map 임대를 완전히
  우회한다. 탑승 접근 때 조이 소유의 임시
  `BP_CombatHeliRpidWeaponComponent`와 숨은 조준용
  `SkeletalMeshComponent`를 만들고, 탑승 중 좌클릭 상승·하강 에지에서
  컴포넌트의 네이티브 `PullTrigger`/`ReleaseTrigger`를 직접 호출한다.
  조준용 컴포넌트는 매 tick 카메라 방향으로 갱신되며 헬기의 `Mzl1_R`
  위치를 사용한다. 하차·취소·세션 종료 때 타이머를 멈추고 두 임시
  컴포넌트를 제거한다. 조이의 지상 장착 무기, item map, 탄약 동적 데이터는
  처음부터 끝까지 변경하지 않는다.
- 기관총 계약은 발사 간격 `0.1초`(600 RPM), 발당 피해 `48`, 탄속
  `30000`, 산탄각 `4도`다. 이 컴포넌트에는 탄창·재장전 상태 자체가 없어
  탄약은 구조적으로 무제한이다. 보너스 로켓은 0.1초당 1회 판정하고 발당
  확률 5%를 유지한다. 사운드는 현재 게임 stock minigun의
  `AKE_GatlingGun_MiniGun_Shot`, `ShotLoop`, `ShotEnd`를 사용한다.
- Lua 구문 검사, 직접 컴포넌트 생성·입력 에지·네이티브 타이머·조준·정리
  단위 테스트, 전체 모의 테스트 39개와 소스·스테이지·활성 설치 릴리스
  게이트가 PASS했다. 활성 두 Lua 설치본의 `service.lua` SHA-256은
  `4BE5264B2B6E06FD1817E4C1CCA11B0943F3A95065E61E616A9AE2867C2D4BC9`,
  Logic PAK SHA-256은
  `AC77CB4F4577EAC632F38BAAF8BA497F7C802AB8055B00ECA8905431C0F81EC6`,
  Native PAK SHA-256은
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`,
  Workshop ZIP SHA-256은
  `AE49AABB7662820E3D526D0F6E8F7DC27490A71BCE43D5CD62D91C78C6C4E13F`다.
  0.9.18 설치는
  `Archive/runtime-backups/20260825-075938-b9ec06fb-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임 실행과 인게임 테스트는 하지 않았고,
  배포 전후 Palworld 프로세스 0개를 확인했다.

## 이전 배포 기록 (0.9.18)

- 2026-08-25 사용자 실게임 판정: 0.9.17 전용 type-3 기관총은 총알이
  전혀 발사되지 않아 FAIL이다. 로그에서는 전용 클래스 생성·장착 뒤에도
  발사 이벤트가 한 번도 나오지 않았고, NPC 무기의 null 동적 데이터에
  `RemainingBullets`를 쓰려는 오류가 반복됐다. 그런데 기존 코드는 null
  UObject 래퍼를 정상 데이터로 오인해 `internal_buffer_filled=true`와
  combat context ready를 기록했다. 하차 때도 type-3에서 같은 type-3을
  생성한 탓에 generator cache를 건너지 못해 전용 클래스가 남았다.
- 0.9.18은 실패한 전용 Blueprint
  `BP_ZSFHelicopterMachineGun`, 전용 PalSchema 아이템, 동적 탄약 주입을
  패키지와 활성 설치에서 모두 제거했다. Native Ride를 호출하기 **전에**
  조이의 기존 Shooter에 현재 게임의 stock
  `BP_GatlingGun_NPC_GrassBoss`(weapon type 11)를 생성·장착한다. Ride 뒤에는
  새 무기를 생성하지 않고 그 동일 actor만 검증·재결속한다. 하차·탑승 실패
  때 type-11 map은 `GatlingGun_NPC`, type-3 map은
  `ZoeAssaultRifle_NPC`로 되돌린 뒤 type 3을 생성하므로 실패했던 같은 타입
  cache 경로를 건너지 않는다.
- stock GrassBoss Gatling의 현재 cooked 계약은 발사 간격 `0.1초`(600 RPM),
  NPC 기본 피해 `30`이다. stock Zoe 소총의 `0.2초`/`40`과 비교하면 발당
  피해는 낮지만 기본 초당 피해는 `200 -> 300`으로 50% 증가한다. 탄약은
  NPC에게 없는 player dynamic data를 만들지 않고 해당 Gatling actor의
  native `IsInfinityMagazine=true`만 사용한다. 0발 진단값은 발사 준비의
  성공 조건으로 쓰지 않는다. 보너스 로켓 확률은 발당 5%를 유지한다.
- 적 무장헬기 `BP_CombatHeli_Field`의 `FrontMG`는
  `BP_CombatHeliRpidWeaponComponent_FrontMG`이며 자산 안에 고유 기관총
  Wwise event 참조는 없다. 확인되는 헬기 전용 이벤트는 프로펠러 loop와
  폭탄 낙하음이다. 실제로 재사용 가능한 기본 연사 사운드 경로는 stock
  Gatling이 참조하는 `/Game/Pal/Blueprint/Sound/BP_SoundSlot_Weapon_Minigun`
  및 `Weapon_Fire`/`Weapon_Fire_End` 루프이며, 현재 게임에는
  `AKE_GatlingGun_MiniGun_Shot`, `ShotLoop`, `ShotEnd` 계열이 있다. 따라서
  0.9.18은 별도 헬기음을 추측해 이식하지 않고 stock Gatling의 네이티브
  미니건 사운드 경로를 함께 사용한다.
- pre-Ride type-11 lease, Ride 뒤 생성 0회, native 무제한 탄창, type-11→3
  복구, null/무기 없는 하차 방어 단위 테스트와 소스·활성 설치 릴리스
  게이트가 PASS했다. Logic PAK SHA-256은
  `AC77CB4F4577EAC632F38BAAF8BA497F7C802AB8055B00ECA8905431C0F81EC6`,
  Workshop ZIP SHA-256은
  `2B56EC9F7E7D9654B2AA8037BD470D6A4202F5EE25797E1565A28E86EC7206C0`이다.
  0.9.17 설치와 제거된 전용 아이템은
  `Archive/runtime-backups/20260825-073245-888b7173-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 게임 실행과 인게임 테스트는 하지 않았다.

## 이전 배포 기록 (0.9.17)

- 2026-08-25 07:06 KST: 헬기 탑승 전용 기관총 후보를 로컬 설치했다.
  첨부 `BetterZoeMarksmanship_P.pak`은 stock 조이 소총의 발사 간격만
  `0.2 -> 0.1초`, 기본 조준 오차만 `4.0 -> 2.0`으로 바꾸며 피해와 소리는
  바꾸지 않는다는 것을 현재 게임 원본과의 cooked 함수 비교로 확인했다.
  이 후보는 stock 소총을 전역 덮어쓰지 않고 모드 전용
  `/Game/Mods/ZoeSupportFire/Helicopter/Weapons/BP_ZSFHelicopterMachineGun`을
  추가한다. 탑승 확정 뒤 기존 Zoe `PalShooterComponent`와 Native Ride를
  그대로 둔 채 type-3 generator의 두 item map만
  `ZoeHelicopterMachineGun_NPC`로 빌려 장착하고, 하차 전후에는 두 map과
  장착 무기를 `ZoeAssaultRifle_NPC`로 복구한다. 두 번째 Shooter,
  전용 RideMarker, `PalUniqueRideWeaponBase`는 사용하지 않는다.
- 전용 기관총 계약은 600 RPM(`0.1초`), NPC 기본 피해 `48`, stock 조준
  오차 `4.0`, stock AR 사운드 상속이다. 전용 인스턴스에만 네이티브
  `IsInfinityMagazine=true`를 적용해 재장전 없이 무제한 사격하며, 하차
  복구 때 false로 되돌린다. `MagazineSize=200`은 동적 데이터 역참조용 안전
  버퍼일 뿐 탄약 제한이 아니다. 발사 빈도 2배에 맞춰 보너스 로켓 발당 확률은
  `10% -> 5%`로 내려 초당 기대 로켓 수를 유지했다.
- 전용 Blueprint cooked 계약·Lua 기관총 교환/무제한 탄창/복구 단위 테스트,
  전체 Lua 모의 테스트 39개, 소스·활성 설치 릴리스 게이트가 PASS했다.
  완성 Logic PAK에는 전용 자산 2개만 있고 stock
  `BP_AssaultRifle_NPC_GrassBoss` 정확 경로는 없다. Logic PAK SHA-256은
  `3A950117F0544AECFC5A2A7AAAD331BBE353A528E5E73155E27BB10B4D150FDD`,
  Workshop ZIP SHA-256은
  `5143E2F70073D5125E3E77136741F9B998E6744B57C98F89EB25B985C1D75F21`이다.
  배포 전 상태는
  `Archive/runtime-backups/20260825-070400-427609d3-local-full-check-deploy`에
  보존했다. 사용자 지시에 따라 인게임 테스트는 실행하지 않았고, 월드 진입
  전에 게임을 종료한 뒤 Palworld 프로세스 0개를 확인했다. 실게임 판정은
  사용자가 수행한다.

- 2026-08-24 23:15 KST: 오토바이 글라이더를 형제 프로젝트
  `../ZoeMotorcycleGlider` 0.1.0으로 임시 분리했다. 독립 Unreal 경로는
  `/Game/Mods/ZoeMotorcycleGlider/Motorcycle`, Blueprint는
  `BP_ZMGMotorcycleVisualProxy`다. Unreal MCP로 Blueprint·5개 메시·2개 재질·
  10개 텍스처의 내부 참조를 모두 독립 경로로 재연결했고 컴파일·저장·재귀
  검증을 통과했다. Editor 18파일과 cooked 51파일의 보존 사본은 원본과
  SHA-256 불일치가 0건이다.
- 기존 `ZoeSupportFire`에서는 소스와 p4 테스트를 삭제하지 않고
  `motorcycle_enabled=false`, 조건부 서비스 로드, Mod Options v5 필터,
  Lua release 제외, Logic PAK 폐쇄 제거로만 비활성화했다. 기본 빌드는 과거
  base PAK에서 추출된 `Mods/ZoeSupportFire/Motorcycle/`도 임시 stage에서
  지우며, 재통합 시에만 `Build-HelicopterLogicPak.ps1 -IncludeMotorcycle`을
  사용한다. 소스·활성 설치 회귀 게이트가 모두 PASS했고 활성 ZSF 두 Lua
  설치본에는 오토바이 서비스가 없으며 활성 ZSF PAK에도 오토바이 경로가 없다.
- 독립 모드는 `zmg.*`, `ZoeMotorcycleGliderRuntimeV1`, `ZMGMOTO|` 네임스페이스를
  사용한다. 일반 글라이더/윙팩 게이트, 조향·가속·제동, 앞뒤 바퀴, Space 및
  저속 2초 하차, 낙하 피해 방지, 무기 관측의 정적 계약과 20개 release Lua
  구문 검사를 통과했다. 두 모드는 활성 목록에 각각 정확히 1개만 등록했다.
- ZSF Logic PAK SHA-256:
  `35FD0DEFDE855390276B76B85BDD64D6809A0F6AA913D3BB92BC6E7C70E7D23C`.
  ZSF Workshop ZIP SHA-256:
  `CF962D4E48D5FB911A9E1A4AA447A244E18E17BF9D619627760196ADD296A0A0`.
  독립 Logic PAK SHA-256:
  `EF99ADE39A77862A8D1A2D864E4B3A19DB4956BD9B86E1FA657895B7532B6A9D`.
  독립 Workshop ZIP SHA-256:
  `F4C1C176C3226B532E75743C38A3B0AE347C6CA756F35EA4FBF018C89CC7F919`.
  ZSF 배포 전 상태는
  `Archive/runtime-backups/20260824-231329-95fada93-local-full-check-deploy`,
  독립 모드 배포 전 상태는 형제 프로젝트의
  `Archive/runtime-backups/20260824-231642-873daebb`에 보존했다. 게임과 PIE는
  실행하지 않았고 UnrealEditor PID 7524는 종료하지 않았다.

- 2026-08-24 21:40 KST: 헬리콥터 코드·자산은 직접 수정하지 않고 오토바이
  시각 의존 폐쇄만 갱신했다. `BP_ZSFMotorcycleVisualProxy`의 최종
  `VisualRoot` 스케일은 `0.75`이며, 차체는 약 `203 x 92 cm`, 바퀴 지름은
  약 `65.6 cm`다. 저작 좌석 앵커의 최종 유효 위치는 운전자
  `(0,-6,78) cm`, 조이 `(0,-39,84) cm`다.
- 근검정 플럼·건메탈 바탕과 딥 퍼플→마젠타 포인트 재질을 적용했다. 두 바디
  재질은 Base Color/Normal/Roughness/Metallic/AO 10개 맵을 참조하며 Cook
  최대 해상도는 `1024`다. 정확 의존 폐쇄는 18 editor packages / 51 cooked
  files다.
- 런타임 바퀴 반경을 `32.80875 cm`로 맞추고 `visual_root_scale` 및
  `wheel_radius_cm`을 ZSFMOTO 감시·판독 계약에 추가했다. p4 오토바이 테스트,
  PowerShell 구문 검사, 소스 및 활성 설치 회귀 게이트가 통과했다. 게임과
  PIE는 실행하지 않았다.
- Logic PAK SHA-256:
  `E2BA1430DE2BBEB4607E6EC5D5A1434D828EA82A78308FF56406244C24210257`.
  Native PAK SHA-256:
  `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`.
  Workshop ZIP SHA-256:
  `BDE5841C06E52C73BAA5CF8A9DE9FA2D9FBB1BFC6D58A3611C9BB39BFA010829`.
  활성 설치 전 상태는
  `Archive/runtime-backups/20260824-214828-181dd0ab-local-full-check-deploy`에
  보존했다.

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
| 2026-08-26 23:38 | **0.9.41 탑승 핫패스 3차 최적화·최종 운영 배포**, 헬기 서비스 `FB60AC...026722`, Logic/Native PAK `E3735B...CF8E` / `1FAADA...1B443`, ZIP `5E46FC...093C55` | 같은 `shipping_parity`·진단 OFF 의미론의 안정 탑승 구간을 비교했다. 헬기 tick은 10.616→10.463ms/s(-1.4%), 전투 컨텍스트 갱신 1.278→0.890ms/s(-30.4%), 캐시 0.932→0.368ms/s(-60.5%), 유휴 조준 172→0회, 상호작용 입력 고유 비용 0.715→0.299ms/s(-58.2%), 기관총 폴링 고유 비용 0.151→0.093ms/s(-38.4%)였다. 전체 FPS 개선율은 주장하지 않는다. 정상 false-down held-time 생략, 기관총 컨트롤러 1회 검증·유휴 조기 반환, 안정 컨텍스트의 제한적 조준 재사용을 적용했고 최초·복구·주소/route 교체 검증은 보존했다. F9 1.2초 입력에서 직접탄·`ShootBullet` 각 21회, 루프 시작·정지·해제 각 1회, 오류 0이었으며 이후 두 구간 추가 발사 0회를 확인했다. 짧은 F·W·긴 F 하차·착지·재소환·재탑승도 정상이다. 미사일 SHA `BA5097...CD3A72`와 두 PAK는 불변이며 같은 날 4/4 살보 7회·완결 회피/수류탄 8회 근거를 유지한다. 최종 33개 Lua 트리 일치, 성능 프로필 0, `log_level=OFF`, 세 테스트 모드 0, 게임 프로세스 0이고 Steam은 미게시다. |
| 2026-08-26 22:34 | **0.9.41 탑승 핫패스 2차 최적화·최종 로컬 배포**, 헬기 서비스 `02F7E6...F576B`, Logic/Native PAK `E3735B...CF8E` / `1FAADA...1B443`, ZIP `35AD02...96DBA` | 확장 계측으로 매 tick 키 매핑 반사 조회를 병목으로 확인하고 안전한 1초 키 이름 캐시, 입력 객체 세대 무효화, 부분 실패 보존 계약을 구현했다. 운영 OFF 제어권 진단 생략과 방향 동기화 조기 종료도 적용했다. 같은 전용 월드 연속 구간에서 헬기 tick은 36.072→14.400ms/s(-60.1%), 호출 평균은 3,921.8→1,537.4µs(-60.8%), 키 매핑은 22.426→2.217ms/s(-90.1%)였다. 중첩 계측의 Lua 비용이며 FPS 개선율로 해석하지 않는다. 최적화본에서 짧은 F 탭·W 이동·1.2초 기관총 실제 디스패치 22회(실패 0)·긴 F 하차·안전 착지·재소환·재탑승을 확인했다. 미사일·회피와 두 PAK는 변경하지 않았고 같은 날 앞선 전용 전투 회귀 4/4 살보 7회·완결 회피/수류탄 8회 근거를 유지한다. 서비스 모의, 성능 스냅샷 전체, 소스·활성 설치 릴리스 검사가 PASS했다. 최종 설치는 `log_level=OFF`, 세 테스트 모드 0, 성능 프로필 잔존 0, 게임 프로세스 0이며 Steam은 미게시다. |
| 2026-08-26 21:16 | **0.9.41 탑승 진단 핫패스 최적화·전용 월드 최종 회귀**, 헬기 서비스 `A01AFC...7B962`, Logic/Native PAK `E3735B...CF8E` / `1FAADA...1B443`, ZIP `F97279...7775E` | 운영 OFF에서 1Hz `mounted_interact_census`만 생략하고 실제 입력 전달·0.5초 복구는 보존했다. 60.002초 계측 프로필에서 해당 진단의 포괄 비용은 57회·160ms·2.667ms/s였고, 일반 배포 3×30초 A/B는 CPU -0.106%p, 20Hz 화면 캡처 프로브 p95 +0.316ms, p99 -0.211ms로 혼재해 회귀와 체감 FPS 향상 어느 쪽도 식별하지 못했다. 전용 월드에서 4/4 완결 살보 7회, 전투 컨텍스트 상실 시 3발 정상 취소 1회, LEFT 6/RIGHT 2의 완결 회피·피해 차단·전용 수류탄 8회를 확인했다. 헬기는 소환·자동 탑승·하차·착지·재소환·재탑승과 실제 `ShootBullet` 성공 디스패치 56회(18.22~22.23/s, 실패 0)를 확인했다. Lua 문법 82개·모의 39개·릴리스/성능 프로필/PowerShell 7·5.1 입력 도구/모드 전환 검사가 PASS했다. 최종 설치는 `log_level=OFF`, 세 테스트 모드 0, 성능 프로필 잔존 0, 게임 프로세스 0이며 Steam은 미게시다. |
| 2026-08-26 08:40 | **0.9.41 허공 사격 래치·정확한 4발 살보·Steam 무오토바이 후보**, 미사일 Lua `BA5097...CD3A72`, Logic PAK `E3735B...CF8E`, ZIP `DD6504...03B` | 미사일 종단에도 `ReleaseTrigger`와 `ChangeIsShooting(false, false)`를 쌍으로 적용하고 세대 이탈 정리를 추가했다. 단발 BP에 Lua가 확인된 4발을 순차 전달하며 부분 1~3발은 실패한다. 장전 모션 부재는 무한 탄창 전용 무기의 정상 동작이라 변경하지 않았다. 미사일 집중 3종·관련 13종·전체 모의 39개·Blueprint/PAK·소스/활성 설치 검사가 PASS했다. Workshop 53파일/33 Lua와 ZIP·두 PAK에서 오토바이 경로·문구·항목 0건을 확인했다. 게임 프로세스 0개에서 로컬 설치했고 백업은 `20260826-083927-602db2b0-local-full-check-deploy`다. Steam 미게시, 사용자 실게임 확인 대기. |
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
| 2026-08-17 21:21 | 원거리 어그로 고착 대응: 미사일 거리 게이트·중화 철회, service.lua 7A0670..., weapon_director.lua 6344F... | 21:11 재보고(전투 후에도 같은 위치로 사격, 근처 공격자 조준 불가·몸 떨림, 질주-후퇴 반복) 분석: 하차 기록이 OverrideTargetLocation 에 헬기 최종 조준점 실좌표(6467,104850,2422)를 확인했으나 플래그는 false 였고, 하차 후 타깃 계열은 전부 VALID_ENEMY(살아있는 실제 적, 3개 액터)로 미사일이 8사이클 반복됐다. 종합하면 라이드 기관총이 어그로시킨 원거리 적 캠프가 하차 후에도 살아 있어 네이티브 AI 는 그쪽과 교전(질주)하고 오토모 리시가 되당기며(후퇴) 모드는 살보로 교전을 계속 갱신한 그림이다. 대응: (1) 자동 미사일에 300m 거리 게이트(target_context 의 기존 distance_m 활용, 표적당 1회 automatic_missile_target_too_far 로그, 예약 로그에 target_distance_m 추가) — 모드가 원거리 교전을 갱신하는 고리를 끊는다. 모의 편의값이던 테스트 distance 500m 는 250m 로 조정(범위 계약은 scope 문서에 없음). (2) 21:07 의 OverrideTargetLocation 중화(자기 위치 쓰기)는 철회 — 플래그를 무시하는 소비자가 있으면 '자기 자신 조준' 퇴화 해로 몸 떨림을 만들 수 있고 증상도 못 없앴다. 계측은 유지하고 프로브에 좌표 추적을 추가해 하차 후 재기록 주체 존재 여부를 판정한다. 남은 미해결: 네이티브 측 원거리 어그로 자체의 절단(하차 시 교전 해제)은 배틀 매니저 경로 조사 필요 — 거리 게이트로 모드발 갱신이 끊긴 뒤 자연 해제되는지 다음 실게임이 판정. 전체 독립 테스트 31개·모의 39개 PASS, 게임 프로세스 0개 배포, INFO 재활성. |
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
| 2026-08-22 06:56 | 0.7.4 헬기 2건: 지도 화살표 체제 게이트(이동=속도 방향/정지=카메라) + 탑승 상호작용 침묵 구멍 3개 봉합 + 1Hz 인구조사, service.lua B57A96...9F8888 | 사용자 보고: 탑승 중 지도 화살표 방향 불일치 + F 상호작용·근처 아이템 수집 불능. 5방향 조사 판정(현 빌드 탑승 로그 부재라 코드·덤프·이력 기반): 두 결함 모두 마지막 변경(0.6.3 ControlRotation 소스 전환·0.6.4 PlayerName 아이콘 판별, 커밋 99303ad 08-20 21:41)이 실게임 판정 없이 출하된 상태. [지도] 기록->그리기 파이프라인은 0.6.2 에서 수치 실증(이중 위젯 훅 + Is Local 플립 + 네이티브 GetPlayerInfoForMap 후킹, 쿼터니언 수학 무결). 유일한 미판정 고리가 소스 의미론: 카메라 요를 쓰는데 이 기체는 바닐라 비행 탈것과 달리 정지 중 카메라로 기수를 안 돌리고(속도 25 미만 무추적 + 2.0/3.2 이중 보간 지연) 카메라는 자유 궤도라 "보는 방향"이지 "가는 방향"이 아님(R1 ~65%). 수정: mounted_map_heading 체제 게이트 - 수평 속도 히스테리시스(진입 30/이탈 20)로 이동 중엔 GetVelocity 벡터 방향(source=velocity), 정지 중엔 ControlRotation(바닐라 의미론). 부가 봉합 3: ① 네이티브 정보 훅을 설치 플래그에 포함(1회 실패가 영구 미재시도이던 구멍), ② 협동 교정 - "유효하고 같을 때만 덮어쓰기"(종전 검사는 원격 아이콘까지 로컬 기수로 오염), ③ R2(위젯 훅 조용한 사망) 관측성 - 네이티브 쪽 1Hz helicopter_map_info_heading_probe 미러 + 위젯 훅 최종 발화 시각 기록 + 3초 정체 시 helicopter_map_icon_widget_hook_silent WARN(탑승당 1회). [상호작용] 0.6.1 실증: 탑승 진입이 InteractDisableFlags 를 올려둔 채 방치 -> IsEnableInteract=false + 후보 수집 0(아이템·석상·자동수집 전부 이 하나로 설명). 0.6.2 가 무명 기본 슬롯이 차단자임을 증명하고 해제 리스를 실었으나 판정 탭이 3세션째 미수집. 수정(Phase 1): ① 기본 슬롯 SetEnableInteract(true,false) 재해제의 first_call 1회 제한 제거 - 스톡이 탑승 후 재잠금하면 조용히 영구 비활성이 되던 구조적 구멍(그 자체가 유력 근본 수정), ② 해제 후에도 비활성이면 WARN helicopter_mounted_interact_still_disabled(침묵 탈출), ③ 릴리스 에지에서 native_seen 접기(스톡 전달 부활 시 이중 디스패치 예방), ④ 1Hz helicopter_mounted_interact_census - 기존 프로브 3종(후보/플래그/캡슐 프로파일/오버랩 인구/라이더 해석)을 한 이벤트로 - 탭 없이도 다음 탑승 로그만으로 R1a(물리 미중첩)/R1b(등록 차단)/R2(재비활성)/R3(조이 쪽 수집) 가지가 갈림. Phase 2 는 인구조사 판정별 사전 약속(R1b=캡슐 토글 재등록 킥, R3=SetOtomoCollisionProfile 재검토 또는 RequestPickup 진공, R4=입력 훅 전환) - 눈감고 출하 금지. 오프라인 전부 PASS(p3 소스 계약을 체제 게이트로 갱신), 게이트 토큰 7종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정(다음 탑승 1회로 자가판정): ① 이동 중 화살표=비행 방향·정지 중=카메라, probe 의 source/velocity_yaw/horizontal_speed/written_yaw 대조 ② census 의 interact_enabled 상시 true 여부(still_disabled WARN 0건 목표)와 candidates/오버랩 값 ③ widget_hook_silent WARN 발화 여부 ④ 협동은 후속(단일 플레이 무영향). |
| 2026-08-22 07:21 | 0.7.5 프로브 판정 3건 집행: 지도 신원 오판 수리 + 탈것 상호작용 컴포넌트 부착(바닐라 의미론 복원) + 근접 억제 상시 감시견, service.lua 54A19F...A36F74, native_target_observer.lua 475E22...7357EC | 0.7.4 첫 탑승 로그가 설계대로 자가판정을 냈다. [지도] map_icon_probe outcome=remote_icon 실증 - 0.6.4 PlayerName 신원 판별이 이 빌드의 래퍼 문자열 판독(RemoteUnrealParam 계열, TMap ToString 결함과 동족)으로 로컬 아이콘을 원격으로 오판, 보정 전면 스킵 -> 화살표가 동결된 폰 회전(-111 고정)을 그림. 체제 게이트 소스 자체는 정상 작동(probe: 이동 중 source=velocity written=-84, 정지 중 source=control_rotation - 기록값은 옳았고 그리기가 스킵된 것). 수리: comparable_text(래퍼 문자열이면 nil 강등) 로 캡처·비교 양측 정규화, 깨끗한 불일치만 원격, 판별 불가는 로컬 진행(협동 원격 보호는 네이티브 훅의 로컬 확정 게이트 담당). [상호작용] census 실증 - interact_enabled=true 상시(0.7.4 해제 수정 작동, 재비활성 가설 기각)인데 candidates=0 지속. 덤프 재해석으로 구조 확정: 스톡 인디케이터 캔버스 OnRide(위젯 L379002-05)가 "탈것 액터"의 PalInteractComponent 에 델리게이트를 바인딩하는데 조이는 NPC 라 그 컴포넌트가 없음 - 후보 수집이 플레이어 컴포넌트가 아니라 탈것 컴포넌트로 모이는 바닐라 의미론에서 바인딩 대상 자체가 부재. 수리: ride_components 에서 create_session_ride_interact_component(AddComponentByClass, 파트너 컴포넌트·라이드 마커와 동일 실증 패턴) - 스톡 경로가 스스로 바인딩, 0.5초 감시견에 ensure_ride_interact_enabled, 탭 디스패치는 후보 쥔 컴포넌트 우선(ride_actor -> player 폴백, dispatch_target 로그), census 에 zoe_interact_candidates/enabled 추가 + 오버랩 판독을 반환 형태 관용(table.pack + TArray 길이 색인)으로 수리(0.7.4 unavailable 의 원인). [근접] 소총·런처 들고 주먹질 재보고 - 2026-08-19 19:03 실증 구현(150ms 감시견, ed54601 의 E1' 전환 때 소실)을 native_target_observer 에 상시판으로 이식: zsf_zoe_melee_suppressor 자가 재예약 사슬(런타임 세대 토큰 - 액터 세대 토큰은 소환 전환 시 청소기에 끊김), 캐릭터 현재 액션이 BP_Action_NPC_MeleeAttack* 면 CancelAllAction, 구르기 등 무접촉, zoe_melee_preempted 로그+combat.melee_preempts 계수. 테스트: 관찰자 테스트에 근접 억제 레그(취소·재무장·비근접 무접촉), 정상 타이머 계약 1->2, 최소 지연 헬퍼를 쓰던 배치 루프 4곳을 관찰 키 직겨냥으로 교정. 전부 PASS, 게이트 토큰 6종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 지도 - 이동 중 화살표=비행 방향(remote_icon 0건 목표), ② 상호작용 - census 의 zoe_interact_candidates>0 근처 아이템에서, F 줍기·석상 작동, 자동 수집(안 되면 zoe_capsule_profile 대조가 다음 관문), ③ 주먹질 - zoe_melee_preempted 발화하며 육안 소멸(150ms 이내), ④ 무크래시. |
| 2026-08-22 07:40 | 0.7.6 유령 전투 순환 절단 + 소총 재부착 복원 + 액션 인구조사, missile_salvo.lua BD4748...C62F21, native_target_observer.lua E6A7DE...777519 | 0.7.5 실게임(07:22~07:27) 판정: 사용자 보고 3건(전투 후 맨손 전투자세 고착·쿨마다 허공 살보·중반부터 소총 사격 전면 차단)이 로그로 전부 해부됨. ① 유령 표적 순환: AI 가 Follow/Standby/FrontDashForLeave 로 전투를 떠난 뒤에도(post_release_probe 실증) 표적 캐시가 남아 쿨다운마다 살보 무장 -> 허공 발사 -> 복원 넛지(attacked=true)가 죽은 교전을 되살려 전투 자세 고착. 수리: 무장에 재점화와 같은 hate 게이트(target_in_combat_with_us) - 불통과 시 무장 거부 + 표적 캐시 청산(missile_salvo_ghost_target_cleared). ② 소총 침묵: serial 3 복원 직후부터 Combat_Standard 인데 shooter_is_shooting=false 영구화(retry_nudged 무효) - 매 살보 GenerateWeapn(3) 신품 교체가 AI 무기 핸들(PalNPCAIWeaponHandle)과 어긋나는 순간 조준 정체가 고착되는 재생성 룰렛. 수리: 재부착 우선 복원 - 무장 시 원본 소총 액터를 캡처(weapon_invariant_snapshot 둘째 반환), 종결 시 원본이 유효하면 ChangeWeapon(원본,true) 만으로 되돌림(restore_route=reattached; 주의 - 생성기 EquipWeapon 을 부르면 생성기의 WeaponActorBP=런처가 도로 장착됨, 모의에서 실증한 함정), 런처 액터는 숨김, 원본 소멸 시에만 재생성 폴백(restore_route=regenerated, 기존 재시도 유지). AI 핸들이 살보 전과 동일한 액터를 되받으므로 어긋날 이유 자체가 소거된다. ③ 근접 감시견 장님: 주먹질 육안 지속인데 zoe_melee_preempted 0건 - 캐릭터 GetCurrentAction 판독이 근접을 못 봄(원장 08-19 run13 의 "실서식지는 컨트롤러 AI 트리" 재확인). 수리(계측 우선): 감시견 틱에 액션 클래스 인구조사(30초마다 zoe_action_census 상위 5 클래스) - 실제 주먹질 클래스명을 다음 세션이 특정하면 표적 지정 제거를 잇는다(눈감은 레버 출하 금지). 참고: 정지 리스는 8/8 짝 확인(누수 무혐의), 매 finish 소총 재바인드 확인. 테스트: 재부착 계약으로 3파일 갱신(생성 1회·변이 짝은 ChangeWeapon 쌍, 정체 레그 재부착 검증), 전부 PASS, 게이트 토큰 5종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 전투 종료 후 살보·전투자세 소멸(ghost_target_cleared 발화 후 무장 0), ② 소총 사격이 세션 내내 유지(restore_route=reattached 지배, shooter_is_shooting=true 복원), ③ zoe_action_census 의 주먹질 클래스명 확보, ④ 맨손 고착 재현 여부. |
| 2026-08-22 07:52 | 0.7.7 생성기 포인터 복원(런처 고착·탑승 차단의 단일 뿌리) + 탑승 게이트 자가치유 + 수집 반경 700, missile_salvo.lua 706914..., service.lua 8a0a83... | 0.7.6 실게임(07:41~07:45) 판정: 사용자 보고 2건(첫 살보 후 런처만 계속 발사·헬기 호버링만 하고 탑승 불가)이 단일 뿌리로 수렴. 재부착 복원은 성공 판정(reattached+verified 2/2)이었지만 +3초 프로브의 magazine_size=8(런처 탄창, JSON 승리 확인 부수 수확)이 재장착을 폭로 - 재부착이 소총을 슈터 슬롯에 되돌려도 **생성기 WeaponActorBP 가 런처를 계속 쥐고 있어** AI 재교전 시 네이티브 기본 장착이 생성기의 무기를 도로 꺼내 듦. 같은 뿌리로 탑승 게이트도 차단: waiting_for_machinegun 이벤트가 weapon_identity=EPalWeaponType::MissileLauncher(14) 를 직접 지목, exact_assault_rifle 대기가 clearance_selected 20회 루프로 고착(복구 경로도 생성기 후보=런처라 무력). 옛 실증 루트가 굳이 재생성했던 이유가 바로 생성기 소유권이었다. 수리: ① 재부착 전에 set_member 로 생성기 WeaponActorBP 를 원본 소총으로 복원(주소 재판독 검증; 실패 시 WARN missile_salvo_generator_pointer_restore_failed + 재생성 폴백이 생성기를 재구축) - 회귀 테스트: 복원 후 생성기 포인터=재부착 소총 단언. ② 탑승 게이트 자가치유: 런처 등 비소총을 든 채 탑승이 시작돼도 즉시 실패하지 않고 생성기 소총 후보 복구 경로로 진행. ③ 수집 반경: 조이에게 세션 수명 광역 오버랩 구체(SphereComponent, OverlapAllDynamic, 반경 700=7m) 부착 - 아이템 트리거가 멀리서도 그녀의 상호작용 컴포넌트에 등록(마커와 같은 K2_DestroyComponent 정리). 부수 수확: 액션 인구조사 첫 채집 - 근접 클래스 부재, BP_NPCAction_WeaponUse x123 지배(이번 세션은 주먹질 무보고, census 계속 가동). 전부 PASS, 게이트 토큰 4종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 살보 후 소총 사격 재개(프로브 magazine_size=15 복귀), ② 전투 후 헬기 탑승 성공(waiting_for_machinegun 0건 또는 즉시 회복), ③ 탑승 중 수집 반경 체감 + census 후보 증가, ④ pointer_restore_failed 0건 목표. |
| 2026-08-22 07:59 | 0.7.8 잔존 런처 파괴(재부착의 마지막 배선), missile_salvo.lua 55fd99..., service.lua 832121... | 0.7.7 실게임(07:5x) 판정: 포인터 복원 성공(reattached+verified, 실패 0) + 탑승 복구가 소총 후보를 찾아 8회 디스패치 전부 ok - 그런데도 런처 재장착 반복("계속 꺼내는 행동"). 마지막 배선 확정: 은퇴 런처를 숨기기만 하고 살려둬서 소유 무기 명단에 공격력 1600 런처가 남았고, 네이티브 무기 선택이 복구 직후마다 도로 꺼내 듦. 재생성 방식에서 런처가 안 남은 건 생성기 스폰의 이전 무기 정리 - 재부착도 같은 종말 상태를 명시 파괴로 재현해야 한다. 수리: ① 재부착 검증 성공 시 record.launcher K2_DestroyActor, ② 재생성 재시도 경로에도 파괴(그 경로는 생성기 포인터가 이미 소총이라 스폰 정리가 런처를 못 치움), ③ 탑승 복구에 잔존 살보 런처 자가치유(우리 BP 클래스 파편 확인 후 파괴, helicopter_boarding_stray_launcher_destroyed). 좋은 소식 확정: 전투 종료 후 맨손 복귀는 유령 전투 수정의 정상 작동(비전투 네이티브 수납). 모의에 K2_DestroyActor + 파괴 계수 추가, 회귀 단언(복원 후 destroyed_weapons=1). 전부 PASS, 게이트 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 살보 후 소총 유지·재교전 시 런처 재장착 0건, ② 탑승 성공(stray_launcher_destroyed 발화 시 그것도 정상 치유), ③ destroyed 관련 크래시 무재현(장착 해제 후 파괴 순서 준수). |
| 2026-08-22 08:10 | 0.7.9 재부착 폐기 확정 -> 재생성 + AI 액션 재시작(핸들 정체의 근본 수리), missile_salvo.lua 27a59e... | 0.7.8 실게임(08:0x) 최종 판정: 재부착은 구조적으로 불가능. finish 는 reattached+verified 로 깨끗한데 +3초 프로브가 current_weapon=unreadable - 원본 소총은 런처 생성 시점에 네이티브 정리로 파괴되며(지연 소멸), 재부착 검증은 죽어가는 액터를 잡는다. 0.7.8 의 런처 파괴가 재장착 가림막을 걷어내자 맨손 질주로 노출("살보후 소총 복구가 안되 맨손으로 뛰어다녀"). 3세션 실증 요약: 생성기 포인터(0.7.7)·명단 잔존(0.7.8)·원본 지연 소멸(0.7.9) - 재부착의 배선은 이을수록 늘었고 마지막 것은 이을 수 없는 것이었다. 전환: 복원은 재생성 확정(0.7.3 계약 복원: GenerateWeapn(3) -> 생성기 표면 검증 -> 명시 ChangeWeapon+EquipWeapon), 재생성의 진짜 결함인 AI 무기 핸들 정체(0.7.5 serial 3: 신품 소총 + 기존 전투 트리 = 조준만 하고 발사 없음 영구화, 소프트 넛지 SetTargetAndNextAction 은 기존 트리 재사용이라 무효)는 restore_end 에 restart_zoe_ai_actions 로 수리 - 실증된 AllCancelAction_Logic_HardScript_Reaction(Instigator=조이) (+PriorThanSoftScript 폴백, 2026-08-18 하차에서 라이브 검증) 로 전투 트리를 재구축시켜 핸들이 새 소총에 다시 물리게 하고, 직후의 재점화 넛지가 새 트리를 표적에 건다. quiesce(헬기)·무변이 취소는 재시작 제외. 이로써 "이전 방식 vs 이 방식" 논쟁 종결: 이전 방식(재생성)이 맞았고, 부족했던 건 재시작 한 조각이었다. 모의에 AllCancel 지원 추가, 테스트 계약 재생성으로 복원(+ai_actions_restarted=true 단언), 전부 PASS, 게이트 토큰 교체(재부착 3종 제거, 재시작 3종 추가) 후 PASS, 게임 프로세스 0 배포(INFO 자동). 유지된 0.7.6~0.7.8 수확: hate 게이트+유령 청산, 정체 감시견, 탑승 게이트 자가치유+잔존 런처 파괴, 수집 구체 7m, 지도 신원 관용 판독. 판정: ① 살보 후 소총 복구+실사격 재개(finish 에 ai_actions_restarted=true, 프로브 shooter_is_shooting=true), ② 맨손 질주 0건, ③ 재시작이 유발할 수 있는 부작용 감시(살보 직후 잠깐의 액션 리셋 - 표적 재획득은 넛지가 담당), ④ 탑승·수집은 0.7.7~0.7.8 채점 항목 그대로. |
| 2026-08-22 08:39 | 0.8.0 지도 방향 소스 수준 전환: 폰 요가 체제 방향을 싣는다(교리 전환, 2d5df8a 선례 절차), service.lua b37ab4... | 사용자 지시: "덮어씌우는 방식 말고 현재 방향을 읽을 수 있게 우회" - 위젯 훅 덮어쓰기는 스톡 2Hz 기록자와의 구조적 경합이라 "가끔 맞고 가끔 안 맞음"이 한계. 3방향 조사 판정: ① 스톡 위젯 로컬 분기는 폰 ActorRotation 을 그대로 그린다 - 폰 요 자체가 참이면 훅 0개로 지도가 맞는다. ② 과거 "폰 회전 금지"는 두 겹: 읽기 금지는 "폰 요가 틀린 값"이라는 측정(이 수리가 전제를 바꿈), 쓰기 금지는 비지도 계보(0.4.1 100ms 덮어쓰기·P2 조준 스냅)의 상속 예방 - git 실증: 지도 캠페인에서 폰 회전 쓰기는 시도된 적도 실패한 적도 없다. 2d5df8a(0.6.9) 선례가 범위 한정 해제 절차를 확립. ③ 대안 기각: bUseControllerRotationYaw 는 카메라 추종(0.6.3 결함 재현), 프록시 부착 전환은 네이티브 Ride 좌석권 파괴+프록시 요 자체가 지연·동결 결함. 구현: sync_mounted_pawn_heading - MOUNTED 동안 10Hz(틱)+탑승 확정 1회, 체제 게이트 방향(mounted_map_heading 재사용)을 폰 요에 기록. 안전 계약 4중: 요만(피치·롤 보존), MOUNTED 이탈 즉시 구조적 정지(복원 없음 - 하차 방향이 비행 방향이 되는 건 배회 쓰레기보다 개선), 검증 재판독(래퍼 선례), 자가비활성(검증실패 5회 또는 15도 이상 되돌림 10회 누적 시 세션 내 OFF + WARN - 네이티브 기록자와의 싸움 금지). 컨트롤 회전 쓰기는 영구 금지 유지. 소유자 판별 프로브: 1Hz 프로브에 zoe_root_yaw/marker_component_yaw/pawn_vs_zoe_delta 추가(부착 합성/살아있는 기록자/자유 소유 3분류). 기존 훅 전부는 이번 릴리스 벨트로 유지 - 같은 값을 쓰므로 불일치 불가능, green 판정(전 구간 delta_after<=2도 + 화살표 육안 일치) 후 다음 커밋에서 위젯 훅 2종+Is Local 플립+PlayerName 판별+침묵 감시 은퇴, 한 릴리스 소크 후 네이티브 벨트도 은퇴(훅 0개 종착). 원장 뒤집기 동일 커밋: finish_details 의 SetActorRotation 금지를 범위 계약 단언(sync 존재+K2 쓰기+자가비활성+피치롤 보존)으로 교체, 컨트롤 회전 금지 존치. 전부 PASS, 게이트 토큰 5종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정(탑승 1회): ① helicopter_pawn_heading_sync 의 delta_after 전 표본 <=2도, verify_failures=0, reverts=0 ② 지도 화살표가 이동=비행 방향/정지=카메라와 육안 일치(열고 닫아도 일관) ③ sync_disabled WARN 발화 시 그 서명(되돌림=살아있는 기록자 -> 억제 스위치 후속 / 검증실패 -> 쓰기 표면 거부)이 다음 수선 결정 ④ 하차 방향·좌석 자세 이상 무. |
| 2026-08-22 08:48 | 0.8.1 근접 억제를 몽타주 층으로 + 수집 반경 1500, native_target_observer.lua 2ec30b..., service.lua 63923d... [전투 동결 해제] | 0.8.0 실게임 판정 2건. [지도 GREEN] helicopter_pawn_heading_sync 115표본: delta_after 전 구간 0~1도, verify_failures=0, reverts=3(표적 급선회 잡음, 임계 10 미만), 자가비활성 무발화 - 폰 요 소스 전환 성공, 사용자 지도 무보고(그들의 패턴상 정상 방증). 위젯 훅 복합체 은퇴는 한 릴리스 더 소크 후(예약 유지). [주먹질] 인구조사 2세션 연속 근접 액션 클래스 0 + WeaponUse 지배 + 육안 주먹질 동시 - 주먹질은 캐릭터 현재 액션 층에 나타나지 않는다(run13 의 "다중 진입로"의 최종 형태: 액션 우회 몽타주 직행). 대응 전환: 액션 클래스 감시(유지)에 몽타주 층 억제 추가 - 150ms 감시견이 GetMainMesh->GetAnimInstance(0.6.x 몽타주 재생의 라이브 실증 경로)->GetCurrentActiveMontage(덤프 L22887) 로 재생 몽타주를 관측, 이름에 _Melee 가 들면(후보: AM_NPC_NormalAttack_Melee) Montage_Stop(0.1, montage)(덤프 L22687) 로 즉시 정지 + zoe_melee_montage_stopped 로그 + combat.melee_montage_stops 계수. 30초 인구조사에 top_montages 추가(정지가 빗나가도 실제 몽타주명이 잡힘 - 다음 수선의 결정 근거). [수집 반경] 사용자: 호버링 고도 거리에서 상호작용 가능해야 - mounted_pickup_sphere_radius 700 -> 1500(15m). 전부 PASS, 게이트 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 주먹질 육안 소멸 또는 zoe_melee_montage_stopped 발화(빗나가면 top_montages 가 실명 지목) ② 호버링에서 F 수집·석상 작동 ③ 지도 화살표 지속 일관(소크) ④ 몽타주 정지의 부작용(정상 사격 모션 오정지) 무 - _Melee 파편은 사격·장전 몽타주와 불교차. |
| 2026-08-22 08:56 | 0.8.2 게임 정지(행) 근본 수리: 훅 콜스택 안의 동기 LoadAsset 금지 - 선로드를 예약 콜백으로 이동 + 추정 경로 제거, missile_salvo.lua 0a8e06... | 신규 크래시 계급 4: 게임 정지(행, 크래시 로그 없음). 2026-08-22 08:53 실게임: 소환 직후 사용자 공격 명령 순간 정지. 로그 종단이 native_target_hook_validated ALLOW(otomo_controller.AttackForEnemy) 이고 FIRST_HOSTILE_SETTLE·anim_prewarm 로그 0 - 실범은 0.7.3 의 애니 선로드. 공격 명령은 AttackForEnemy pre 훅의 직접 예약 경로를 타고, 첫 적대 관측의 정착 분기가 prewarm_launcher_animations 를 동기 호출해 **네이티브 훅 콜스택 안에서 LoadAsset x5**(그중 2 종은 존재 미확인 추정 경로) - 미존재 경로 로드가 로딩 시스템을 교착. 이전 세션들은 정착이 예약 관찰 경로(훅 밖)에서 발화해 무사했고, 이번이 훅 문맥 최초 진입("우연" 감각의 정체 - 재현 조건은 소환 직후의 수동 공격 명령). 수리: ① 선로드 호출을 schedule_unique("missile_salvo:anim_prewarm", 0ms) 예약으로 이동 - "변이는 예약 콜백으로" 법칙을 애셋 로드로 확장(영구 교리: **훅 콜스택 안에서 LoadAsset/load_packaged_object 금지**), ② 추정 경로 2종(AS_Idle/AS_Fire_MultiGuided) 영구 제거 - LoadAsset 은 실존 실증 경로에만(확정 3종 유지). 잔여 감사: ensure_registration 의 load_packaged_object 는 step_generate(예약 콜백) 소속 ✓, 헬기 ensure_map_icon_hook 의 load_asset 은 start/탑승 확정(예약 문맥) ✓. 멈춘 프로세스 종료 후 배포. 전부 PASS, 게이트 PASS(INFO 자동). 판정: 소환 직후 즉시 공격 명령 반복에도 무정지 + anim_prewarm 로그 발화(assets_loaded=3 기대) + 첫 살보 동결 재발 여부(경로 축소의 영향 관찰). |
| 2026-08-22 09:04 | 0.8.3 몽타주 억제 배치 수리(전투 후 사각 제거) + 버스트 조준 추적(정지 조기 해제), missile_salvo.lua 41d8c0..., native_target_observer.lua ff385b... | 0.8.1 실게임 판정: 몽타주 인구조사는 작동(AimFireLoop x47·RollLeft x11·Reload x11 포착)하는데 근접 몽타주 관측 0 + 사용자 전투 종료 후 주먹질 목격. 원인은 배치 실수 - 억제 블록이 현재 액션 판독 뒤에 있어 전투 종료 후 액션 슬롯이 비면 조기 반환(no_action)에 잘려 정확히 그 창에서 실행 불능. 수리: suppress_melee_montage 를 독립 함수로 추출해 조이 유효성 확인 직후(액션 판독 이전) 매 틱 실행 - 이제 전투 중·후 무관하게 근접 몽타주가 잡힌다(다음 세션 top_montages 가 실명 채집도 계속). [조준] 살보 중 표적이 튕겨나가면 조준 미추적 - 정지 리스가 버스트 동안 컨트롤러 ActionsComp 틱을 꺼 네이티브 조준 갱신까지 얼린 구조적 결과. 수리: 트리거 당김 성공 직후 정지 리스만 조기 해제(missile_salvo_stillness_released_early) - 장착 창 경합 방지 목적은 이미 달성됐고, 버스트 동안 네이티브 조준이 표적을 따라간다. 슈퍼아머·회피 양보·피해 감산은 복원까지 유지. 부작용 감시: 버스트 중 AI 재활성으로 이동/추가 발사 가능성 - 발수는 관찰자 계수가 4에서 닫고 정체 감시견 1.6s 가 꼬리를 지킨다. 전부 PASS, 게이트 토큰 1종 추가 후 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 전투 종료 후 주먹질 소멸 또는 zoe_melee_montage_stopped 발화(몽타주 실명 확보) ② 살보 중 표적 피격 이탈 시 조준·발사 방향 추적 ③ stillness_released_early 매 살보 발화 + 버스트 중 이상 이동 무 ④ 0.8.2 무정지 채점 계속. |
| 2026-08-22 17:14 | 0.8.4 근접 몽타주 표적 지목 조회(가림 해소) + 고착 피격 절단 + 수집 2500 + 지도 슬루, native_target_observer.lua 74c364..., service.lua 9b5e49... | 0.8.3 실게임 판정. [수집] pickup_sphere_ready radius=1500 x3 + zoe_interact_candidates 1~2 등록 - 구체는 작동(종전 영구 0 탈출). 사용자 요청으로 2500(25m) 확대. [주먹질] 사용자 정정: 소총 든 채 주먹질 애니 - 그런데 근접 몽타주 관측 여전히 0 + AimFireLoop 동시 재생 x47. 원인 판정: GetCurrentActiveMontage 는 몽타주 하나만 돌려줘 사격 루프가 근접 몽타주를 가린다(관측 사각). 수리: 알려진 근접 몽타주 자산 2종(AM_NPC_NormalAttack_Melee·AM_NPC_JumpAttack_Melee, 경로 덤프 실증)을 static_find 로 지목해 Montage_IsPlaying(덤프 L22733) 직접 조회 - 재생 중이면 그 자산을 Montage_Stop. 가림과 무관하게 잡힌다. 기존 활성 몽타주 파편 검사·인구조사는 벨트 유지. [피격 루프] AM_NPC_Female_Hit 이 30초 창 218연속(약 33초 연속 재생) 실측 - 정상 피격은 1초 미만 단발이므로 동일 몽타주 14틱(2초) 연속이면 병리로 절단(zoe_stuck_montage_stopped). 움찔거림 형태의 "주먹질" 후보도 함께 소거. [지도] 벨트(위젯 훅)와 폰 소스가 서로 다른 순간의 체제 값을 그려 "확확" 점프 - 이번엔 폰 쓰기에 슬루 제한(틱당 30도, 검증은 명령값 기준)으로 급반전을 완만화. 위젯 훅 복합체 은퇴는 다음 릴리스(이번 세션 reverts 3->9 증가 관찰로 소크 1회 연장 - 은퇴 전에 슬루 적용 후 revert 추이 재확인). 전부 PASS, 게이트 PASS, 게임 프로세스 0 배포(INFO 자동). 판정: ① 소총 주먹질 시 zoe_melee_montage_stopped(route=melee_montage_stops) 발화+육안 소멸 ② 경직 고착 시 stuck 발화 ③ 수집·F 25m 체감 ④ 지도 전환 완만+reverts 추이 ⑤ 무정지. |
| 2026-08-22 17:52 | 0.8.5 근접 소스킬: 근접 없는 무기 핸들 CDO + 컨트롤러 클래스 1회 기입(감시·폴링·훅 아님), native_target_observer.lua 5a0c2c..., BP_ZoeNPCAIWeaponHandle.uasset b3c41c... [08-09 do_not_retry 항목의 적법 재개] | 사용자 최후통첩: 시작 후 찾아 멈추는 방식 전면 기각, 원천 차단 요구, 재저작 전권 위임. 사용자가 제시한 08-19 결함 리뷰가 통제 교리로 복권됨(행동 차단 8시도 전패의 카운터 실증 - 입구는 열거 불가, 출구 감시는 기각). 5방향 조사 판정: 근접 선택은 데이터다 - PalNPCAIWeaponHandle:CombatAIParamMap(EPalWeaponType->PalNPCWeaponCombatInfo, 값 구조체 o:2A 에 MeleeAttackWithGun bool)이 결정 데이터고, 유일 소비자는 BP_AIAction_NPC_Combat_Gun_C:IsInMeleeAttackRange = GetIsMeleeAttackWithGun AND 근거리(덤프 L192533), 네이티브 오토모 트리의 C++ 직호출도 같은 핸들을 읽는다(UFunction 훅 전맹의 이유). 맨손 근접도 같은 맵의 CombatAIActionClass 선택을 지나므로 근접 트리 클래스 3종(MeleeWeapon -4/Katana -3/GiantClub -1) null 화로 도달 불능. 구현: ① 08-09 저작 자산 BP_ZoeNPCAIWeaponHandle(15키 전량 바닐라 복제 맵 보유, 현 mappings 로 왕복 무결 검증) 편집 - GatlingGun 의 유일 true 를 false 로(15키 전면 false, 전키 커버가 결락-폴백-네이티브-기본값 구멍을 막는 하중), 근접 3종 CombatAIActionClass 를 None 패턴(import 0)으로 null. UAssetGUI tojson/fromjson + 왕복 diff 내용 동일 확인. ② LogicPak 스테이징 그룹 추가(Mods/ZoeSupportFire/AI) + 게이트 pak 목록 등재, 리팩 확인. ③ 배선: 조이 라이프사이클 배치 이벤트에서 0ms 예약(훅 밖, 0.8.2 교리 준수) - load_packaged_object 로 클래스 로드, set_member 로 controller.WeaponHandleClass 기입(주소 재판독 검증), 현 핸들이 기본 클래스면 controller:SetupWeaponHandle() 1회로 게임 자체 구성 경로 재가동, zoe_handle_wired 로그에 P1(핸들 클래스 전/후)+P2(GetIsMeleeAttackWithGun 라이브 직문의) 동봉. 08-09 do_not_retry 는 수동 StaticConstructObject 금지였고 그 retry_condition(게임 자체 구성 경로 + 독립 수용 프로브)이 충족됨 - 사용자 전권 위임으로 적법 재개. ④ 0.8.4 몽타주 표적 조회는 수용 카나리아로 강등(3세션 무발화 시 150ms 사슬 통째 삭제 예정 - 근본이 서면 감시는 철거한다는 원칙). WeaponEquip=true 보험은 연출 재량이라 보류. 전부 PASS, 게이트 PASS(logic sha 갱신), 게임 프로세스 0 배포(INFO 자동). 판정(1세션 자가판정): ① zoe_handle_wired: class_ok=true·wired=true·handle_class_after=BP_ZoeNPCAIWeaponHandle_C·melee_flag_live=false ② 주먹질 육안 소멸 + 카나리아(montage_stopped) 0건 ③ 소총 지원사격 정상(Combat_Gun 유지·사격 파라미터 무변경) ④ 실패 서명별 다음 수: after 가 기본 클래스 지속=배선 문제(쿡드 컨트롤러 체인 격상), flag=true=결락 가설 오류(핸들 데이터 재검), 둘 다 정상인데 주먹질=핸들 밖 구동자(카나리아가 실명 채집). |
| 2026-08-22 18:12 | 0.8.6 핸들 배선 수리: 배치 시점 컨트롤러 부재를 유계 재시도로 + SetupWeaponHandle(무기 인자) 교정, native_target_observer.lua 95ad4e... | 0.8.5 첫 실게임: 주먹질 잔존 + zoe_handle_wired 가 실패를 정직하게 기록(class_ok=true / wired=false / 전 판독 unreadable / setup_dispatched=false). 해부 3건: ① 배치 라이프사이클 직후엔 GetController 가 아직 nil - 1회성 0ms 기입이 허공에 발사됨. ② SetupWeaponHandle 은 인자 있는 함수다(Weapon: PalWeaponBase, 덤프 L201017) - 무인자 호출은 애초 무효였다. ③ 구조 확정(덤프 전수): PalNPCAIWeaponHandle 타입 인스턴스 프로퍼티는 게임 전체에서 BP_NPCAIController_C:WeaponHandle(o:590) 하나뿐이고 WeaponHandleClass(o:5C8)·SetupWeaponHandle 도 같은 클래스 소유 - 그리고 조이의 실 컨트롤러가 바로 이 계열임이 그녀의 무기 생성기 BP 의 AsBP_NPCAIController 캐스트(덤프 L253671)로 실증된다(관찰 훅의 오토모 경로와 별개로 컨트롤러 클래스는 NPC 계열). 즉 0.8.5 레버는 표적이 옳았고 배선만 틀렸다. 수리: 배선을 유계 재시도 사슬로(500ms x 최대 20회, 성공 시 자가 종료 - 감시 아님), 성공 판정은 "살아있는 핸들 클래스=BP_ZoeNPCAIWeaponHandle_C AND GetIsMeleeAttackWithGun 라이브=false"(settled), SetupWeaponHandle 에 슈터의 현 무기를 인자로 전달, controller_class·attempt·retry 필드 추가. 클래스 기입 후에는 매 무기 교체(살보 사이클 포함)마다 게임 자신의 SetupWeaponHandle 이 우리 핸들을 재구성하므로 지속성은 게임이 보장한다. 전부 PASS, 게이트 PASS(INFO 자동). 판정: zoe_handle_wired 시퀀스가 attempt N 에서 settled=true 로 종결(controller_class 에 NPC 계열 확인), 이후 주먹질 육안 소멸 + 카나리아 0, 실패 시 attempt=20 소진 로그가 다음 단계(E3 네이티브 디투어, GetIsMeleeAttackWithGun [f:] 주소 확보 완료)를 격발한다. |
| 2026-08-22 18:21 | 0.8.7 배선 3차 수리: 침묵 pcall 의 세 번째 몰락 - 에러 문자열 강제 + 검증된 actor 소스, native_target_observer.lua e34493... | 0.8.6 실게임: 20회 전패인데 controller_class 도 retry 도 안 찍힘 - pcall 이 class_ok=true 직후, GetController 호출 지점에서 침묵 사망(라이프사이클 컨텍스트의 캡처 actor 가 콜론 호출을 못 받는 형태). 침묵 pcall 이 원인 은닉한 세 번째 사례(TMap ToString·PlayerName 래퍼와 동족). E3 성급 발사 억제: 덤프 [f:] 는 리플렉션 exec 래퍼 주소라 네이티브 직호출을 못 잡는다(#6 실패와 같은 함정) - E3 의 전제(후킹 가능한 단일 네이티브 본체) 미성립, 디스어셈블리 없인 쏘지 않는다. 수리: ① actor 소스를 검증된 것 우선으로 - root.missile_salvo_actor(restart_zoe_ai_actions 의 GetController 성공 실적 보유)를 1순위, 컨텍스트 캡처는 폴백. ② GetController 를 콜론 호출에서 ue:method_object 리플렉션으로. ③ 바깥 pcall 의 에러를 fields.error(160자 절단)로 반드시 로그 - 다음 실패는 문자열이 원인을 자백한다. 유계 재시도·settled 판정·Setup(무기) 전달 유지. 전부 PASS, 게이트 PASS(INFO 자동). 판정: zoe_handle_wired 가 settled=true 종결(주먹질 소멸 + 카나리아 0) 또는 error/retry 문자열이 정확한 다음 수를 지목. 실패가 "actor 확보 후에도 wired=false + 에러 문자열" 이면 그때 ClassProperty 쓰기 표면 자체를 의심(대안: 쿡드 컨트롤러 체인 - BP_ZoeNPCAIController 저작, 에디터+MCP 가동 확인됨). |
| 2026-08-22 18:27 | 0.8.8 배선 4차: 정본 주소 대조 actor 선별 + 플레이어 컨트롤러 가드, native_target_observer.lua d5eca5... | 0.8.7 실게임에서 강제 로그가 즉시 자백: controller_class=BP_PalPlayerController_C - 배선이 플레이어 컨트롤러에 기입 중이었다. 원인: missile_salvo_actor 가 이전 세대의 낡은 포인터였고 주소 재사용으로 플레이어 폰을 가리킴(0.8.7 이 그걸 "검증된 소스"로 1순위 승격한 것이 자충수 - 검증 실적은 살보 창 내 신선도 전제였다). 플레이어 컨트롤러엔 WeaponHandleClass 가 없으니 wired=false·판독 unreadable 전 증상이 이 하나로 정합. 수리: ① actor 선별을 정본 주소 대조로 - 런타임이 추적하는 배치 조이 주소(root.zoe.actor_address)와 일치하는 후보(컨텍스트 캡처 우선, salvo actor 폴백)만 선택. ② 컨트롤러 클래스에 PlayerController 가 보이면 기입 금지 + retry=player_controller_resolved 로 재시도(플레이어 상태 오염 방지 가드 - 이번 사고의 재발 방지). 유계 재시도·settled·에러 강제 로그 유지. 교훈(원장 승격): 액터 캐시는 세대 경계에서 주소 재사용으로 다른 액터가 된다 - 쓰기 전 정본 주소 대조 필수, 특히 플레이어 오염 가능 표면. 전부 PASS, 게이트 PASS(INFO 자동). 판정: zoe_handle_wired 의 controller_class 가 NPC/오토모 계열로 나오고 settled=true 종결 + 주먹질 소멸, 실패 시 error/retry 문자열이 다음 수(쿡드 컨트롤러 체인 저작 - 에디터+MCP 가동 확인) 지목. |
| 2026-08-22 18:57 | **0.8.9 주먹질 정체 확정·데이터 소스킬**: 주먹질은 근접이 아니라 맨손 슈터 애니 세트(BP_NPC_GrassBoss_ShooterAnime_None)의 PullTrigger=AM_Player_Female_Attack_None 재생 — 무기 애니 타입이 None으로 풀린 창에서 사격할 때마다 1회. 스톡 자산 uexp 오프셋 267/279 int32 두 개(-1→0) 8바이트 패치로 참조를 None으로 비워 Native_P 팩(스톡 DT 오버라이드 검증 통로)에 스톡 경로로 배송. fromjson 은 이 자산에서 자기 산출물 재파싱 실패 → 바이너리 패치만 허용(NativeAssets/ZoeShooterAnimeNoPunch/README.md). 죽은 핸들 배선 스케줄 중단(오토모 조이 컨트롤러 BP_MonsterAIController_Otomo_C 에는 WeaponHandleClass 부재 — 0.8.8 라이브 실증, 배선 대상 소멸). Native 팩 14→16파일, 금지 토큰 BP_NPC_GrassBoss → BP_NPC_GrassBoss.(확장자 경계) 협소화. native_target_observer.lua ffd92cdd..., Native_P 0DBEEB96... | 0.8.8 실게임 판정: 배선은 드디어 진짜 조이 컨트롤러에 닿았으나(class_ok=true) 그 계급에 핸들 표면이 없어 20/20 wired=false. 같은 세션 인구조사가 주먹질의 실체를 자백: 근접 액션 0건 + 근접 몽타주 0건 + 몽타주 전무(top_montages=none)인데 화면엔 주먹질 — 근접 가설 전체가 허상, 사격 몽타주는 링크드 슈터 레이어라 메인 인스턴스 조회에 안 잡힘(관측 공백의 원인). 판정 기준: (1) 미사일런처·무기 교체 창에서 주먹질 소멸(육안), (2) 소총·런처 정상 사격 연출 불변, (3) 무크래시·부팅 정상(스톡 BP 오버라이드 첫 배송 — 위젯류와 달리 리프 데이터 BP + 원본 바이트 보존이라 위험 낮음), (4) zoe_handle_wired 이벤트 0건(스케줄 중단 확인). 실패 시: 주먹질이 남으면 None 세트 외 경로(실근접 액션) 재조사 — 그때는 인구조사에 클래스가 찍혀야 함. |
| 2026-08-22 19:32 | **0.8.10 None 창 자체를 제거 - 무기 타입 오버라이드 리스**: 0.8.9 는 표적 오인으로 판정(잔존 주먹질). 재조사 확정 2건 - ① 쿡드 BP_NPC_GrassBoss 의 슈터 템플릿 맵은 리터럴 FName `EPalWeaponType::LaserMiningTool`(v=20) 단일 엔트리로 GrassBoss_None 을 연결(NameMap 실물 확인, 표시 오류 아님) - **None(v=0) 타입에는 미연결**, ② BP_NPC_Base 는 None 포함 10 키를 전부 null 청소 → 그녀의 맨손 폴백은 표준(성별 파라미터, 플레이어 여성 None 계열)이라 자산 패치는 스코프 위반. 수리 = 살보 보호 리스에 `PalShooterComponent:SetOverrideWeaponType(14)`(획득) / `ResetOverrideWeaponType`(해제) - None 창이 사라져 어떤 None 세트가 와도 잽·권투 자세 불가. 실효는 0.6.22 실게임 실증(발사 이펙트 등장·무크래시), 함수 실재 덤프 L57891/L57939, 리드백 프로퍼티 OverrideWeaponType o:B9C. 리셋 짝은 디스패치 성공(set.ok)에 묶어 리드백 실패의 타입 고착을 배제. 0.8.9 패치본은 무해 보험으로 팩 유지(README 정정판 참조). 검증: 목 계약 5단언 추가(set/reset 짝·리드백 verified·해제 후 0), 게이트 필수 토큰 4종 승격, 적대 리뷰 SHIP(수명주기 전 경로 release 도달·이중획득 불가·nil 안전 실증), 전 스위트 PASS. missile_salvo.lua, p2_actual_missile_salvo_test.lua, Test-HelicopterRelease.ps1 | 0.8.10 채점: (1) 런처 뽑는 순간 주먹질 소멸(육안), (2) protection_acquired 에 pose_override=true·pose_override_verified=true, released 에 pose_override_reset=true 전건, (3) 살보 후 소총 사격 연출 정상(리셋 후 오염 무 - 0.6.23 의 허리 운반 소견은 비장착 시대 산물, 장착 살보에선 실런처가 조준 기계장치를 구동), (4) 무크래시. 실패 시: verified=false 지속이면 리드백 형태 조사, 주먹질 잔존이면 다음 수 = 라이브 DefaultWeaponAnimeAssetMap(o:2D0, 로디드 오브젝트 맵) Add(None→패치된 GrassBoss_None 인스턴스)로 폴백 자체를 조이 한정 재배선. |
| 2026-08-22 19:53 | **0.8.11 전투 후 유령 사격의 근원 - 트리거 해제 쌍 수리**: 0.8.10 크래시 세션(96초)의 마지막 프로브가 근원을 자백 - current_action=OtomoFollow(전투 종료 정상)+무기 판독 불가인데 **shooter_is_shooting=true**: 살보가 당긴 방아쇠의 해제 사슬이 폴백 구조(:1608 `if not released`)라 무기 레벨 OnReleaseTrigger 성공 시 슈터 레벨 해제를 건너뛰었고, 슈터 bIsShooting 류 플래그는 별개 상태라 영구 걸림 → 무기 없는 사격 = 맨손 PullTrigger 반복 = "전투 끝나도 주먹질". 수리: release_trigger_chain 헬퍼(무기+슈터 무조건 쌍해제, ChangeIsShooting 폴백, missile_salvo_trigger_released 로그)를 finish/quiesce/clear 전 종단에, +3초 프로브에 병리쌍(사격중+무기없음) 한정 일회성 트리거 수리(trigger_repair). 크래시 판정: 워커 스레드 AV(스레드 부트스트랩 바닥, 모드 프레임 0, 리플렉션 함수 비근접 = 엔진 내부), 과거 2건(8-21)과 오프셋·주소 불일치로 동일 재발 아님, 귀속 미확정 - 다만 파괴된 무기를 참조하며 몇 분간 헛도는 사격 파이프라인(이번 근원)이 워커 스레드 스테일 포인터 AV 와 정합적이라 이 수리가 크래시 촉발원 제거 후보. 오버라이드 리스는 완벽 작동 실증(pose_override=true/readback=14/verified=true/reset=true 전건). 적대 리뷰 SHIP(스톡 사격 절단 불가·센티널 오발 불가·이중 해제 무해 실증). 게이트 토큰 3종 승격, 목 3단언 추가, 전 스위트 PASS. missile_salvo.lua, p2_actual_missile_salvo_test.lua, Test-HelicopterRelease.ps1 | 0.8.11 채점: (1) 전투 종료 후 공격 지속(주먹질 루프) 소멸, (2) missile_salvo_trigger_released shooter_released=true 전건, (3) 프로브 shooter_is_shooting: 무기 없을 때 false(또는 trigger_repair=true 1회 후 종식), (4) 런처 드로 주먹질 소멸 유지(0.8.10 채점 계승), (5) 크래시 재발 여부 관찰(재발 시 덤프 오프셋 대조 - 이번 5809bae 군과 동일하면 사격 파이프라인 외 원인 재수사). |
| 2026-08-22 20:38 | **0.8.12 주먹 꼬리 이벤트 청소 + 탑승 F 상호작용 범위 실험**: ① 0.8.11 실게임 "전투 후 주먹질 ~3방 후 소멸" — 잔여 창은 표적 해제~홀스터 완료 사이. 표적 해제 이벤트(CombatState:clear_target)가 고아 트리거 청소를 0ms/1200ms 일회쌍으로 예약(schedule_orphan_trigger_sweep), 병리쌍(사격중+무기없음)만 해제(missile_salvo_orphan_trigger_swept), 해체 중(active=false) 미예약 가드. ② 상호작용 조사 판정: F 프롬프트는 오브젝트 쪽 트리거(프로파일 InteractiveObject: QueryOnly, 타입 SystemVolume, Pawn/PlayerPawn/LiftedupPawn 만 overlap — 팩 DefaultEngine.ini 실증; 상자 반경 140/석상 캡슐 150×90)가 플레이어 폰과 겹칠 때다. 과거 요청 중 수집 반경(25m 구체)만 출고됐고 F 범위는 미출고였음을 확인. 탑승 세션 한정 실험 리스: 플레이어 폰에 LiftedupPawn(21) 타입·SystemVolume(18)만 Overlap·나머지 Ignore·QueryOnly 800 반경 구체(create_session_player_interact_sphere), 세션 종료 시 파괴. 채널 협소화를 반경보다 먼저, 부분 구성 실패 시 전부 파괴(적대 리뷰 F1 반영 — 부분 구성은 OverlapAllDynamic 광역 잔존 위험). 네이티브가 캡슐만 인정하면 무효과로 끝나는 실험. 적대 리뷰: F1 수정 후 SHIP(스케줄 중복 없음·토큰 세대 가드·해체 순서 실증). 게이트 토큰 6종 승격, 전 스위트 PASS. missile_salvo.lua, state.lua, service.lua, Test-HelicopterRelease.ps1 | 0.8.12 채점: (1) 전투 종료 후 주먹질 0~1방 이내 소멸(missile_salvo_orphan_trigger_swept 로그 발화 확인), (2) 탑승 중 석상·상자 F 프롬프트가 ~8m 에서 뜨는지(뜨면 실험 성공 — 도보 전역 확대는 사용자 선택 대기; 안 뜨면 네이티브 캡슐 필터 확정 → 오브젝트 쪽 반경 패치 경로만 남음), (3) helicopter_player_interact_sphere_ready configured=true, (4) 세션 종료 후 도보에서 범위 원복(구체 파괴) 확인. |
| 2026-08-22 21:27 | **0.8.13 주먹 루프의 진범 확정·근절 + 수집 50m + 언어별 텍스트**: ① 0.8.12 세션 법의학 - 살보 해제는 성공(shooter_released=true), 100ms 뒤 **우리 재교전 넛지가 탄창 0·예비 0 신품 소총의 방아쇠를 재압박**(native_reengage_nudged magazine=0) → 쏠 것이 없어 21초 걸림; FSM 은 MOVE_OR_AIM 동결이라 target_cleared 미발화(0.8.12 청소 무발화), 프로브는 "무기 있음"이라 수리 건너뜀. 수리: reload_restored_rifle(탑승 기관총 실증 충전 경로 재사용, 생성기 WeaponActorBP 폴백, 동적 데이터 부재 시 refill_failed 정직 보고 - 리뷰 F1) 를 restore_end 넛지 전 + 회수(quiesce) 꼬리(F2) + 프로브 백스톱, 프로브 병리 판정을 "무기 부재 또는 탄약 전무"로 확장(충전 실패 시 해제), 청소 훅을 실발화 신호(missile_salvo_ghost_target_cleared)에도 연결, 청소 병리쌍 동일 확장. 게이트 재개정: 재장전 금지("탄창=코스메틱") 를 0.8.12 실증으로 폐기, 충전 토큰 필수 승격. ② 수집 반경 2500→5000(사용자 "2배"). ③ 레벨 계수 조사 판정: 살보·기관총·로켓 전부 이미 조이 공격 스탯(레벨 성장)을 네이티브로 탑재(공격자=조이, Waza/Weapon 동일 처리 계급 - 브리지 실증). 차이는 기저 계수(살보 1600/소총 140/로켓 CDO)뿐 - 코드 무변경. ④ 파트너 스킬 설명 사용자 문안으로 교체 + 5개 언어(ko/en/ja/zh-Hans/ru) 전면 번역: PalSchema translations 4파일 신설(8→12), raw 갱신, 강제 기입 훅을 문화 불변 단일 문자열에서 게임 언어 판독(partner_skill_texts - GetCurrentLanguage, PalSchema 와 동일 원천)으로 전환, 쿡드 DT 재생성. 적대 리뷰 F1·F2 반영 후 전 스위트·게이트 PASS. missile_salvo.lua, service.lua, PalSchema/*, Test-HelicopterRelease.ps1, Build-P2WorkshopRelease.ps1, p3 테스트 | 0.8.13 채점: (1) 전투 후 주먹질 0~1방 소멸 + missile_salvo_rifle_reloaded remaining_bullets>0 + orphan_trigger_swept 또는 trigger_repair 발화 시 즉시 종식, (2) 살보 후 소총 사격 재개 개선(탄약 보유), (3) 수집 50m 체감, (4) 언어 설정별 스킬 텍스트(helicopter_partner_text_language language=?), (5) F 상호작용 8m 실험은 0.8.12 판정 계승(무효과 확인됨 - 네이티브 캡슐 필터 유력, 오브젝트 쪽 반경 패치만 잔여 경로). |
| 2026-08-22 21:44 | **0.8.14 언어 판독 결함 수리 - 훅이 한국어를 영어로 덮던 원인**: 0.8.13 실게임 로그 자백 - helicopter_partner_text_language language=FString: <주소>|matched=false. GetCurrentLanguage 의 FString 래퍼를 원시 tostring 으로 읽어 "ko" 판별 전멸 → 영어 폴백이 캐시 고정 → 파트너 스킬 훅이 DT 의 한국어를 영어로 덮음(사용자 목격 "한글을 좀 있다가 덮지"). 0.7.4 지도 신원 오판과 동족 결함(래퍼 관용 판독 사다리 미적용 - 반복 위반). 수리: 실증 사다리 comparable_text(unwrap→ToString→tostring+래퍼 강등) 적용 + 실패 판독은 캐시 금지(다음 호출 재판독, 성공 언어만 고정) + 로그는 상태 변화 시만. 구조 답변(사용자 질문 "처음부터 그 언어로 못 하나"): 원천은 PalSchema DT 행(언어별)이고 훅은 스톡 UI 가 행 ID 를 그대로 그리는 경우의 좁은 가드다 - 훅은 UI 판독 순간 출력 파라미터를 바꾸므로 언어 판독이 옳으면 첫 프레임부터 해당 언어이고 덮임이 보이지 않는다. service.lua | 0.8.14 채점: 한국어 설정에서 스킬명 "헬기 탑승"·새 설명이 처음부터 유지(영어 덮임 무), helicopter_partner_text_language language=ko|matched=true. |
| 2026-08-22 21:58 | **0.8.14 워크샵 릴리스 패키징 확정**, Workshop/.workshop.json | 사용자 지시("스팀 릴리즈 준비해")로 STEAM_WORKSHOP_RELEASE_PACKAGING_KO.md §13 순서 수행. .workshop.json 변경노트를 0.6.0 시절 문구에서 0.5.0 이후 누적(살보 재설계·결함군 원천 제거(주먹질/유령 사격/크래시/소총 소실)·헬기 개선(지도 방위·상호작용·수집 50m)·5개 언어·기존 기능 유지)으로 갱신, last_published_version=0.5.0 유지(§13-10: 게시 성공 후 0.8.14 로 갱신). 재스테이징·전체 게이트 PASS. 최종 산출물: Release/ZoeSupportFire-0.8.14-Workshop(스테이지, §8 평면 구조 검수: Info.json 0.8.14/main.lua log OFF·diagnostics false/PalSchema 12/LogicMods+Native_P/thumbnail/.workshop.json) + 동명 .zip, ZIP_SHA256=2D429BE11A0553FC8838FD4553359375A9A6679C3556F9212001FE83D35F6950. 게시는 사용자 몫: Palworld Mod Uploader 에서 항목 3774098973 폴더에 스테이지 내용물을 §12 평면 구조로 전달(중첩 금지, 기존 내용 백업 후 교체) 후 게시, 성공 시 last_published_version=0.8.14 갱신. §14 경고 재게: 게시 후 개발 PC 에서 본인 항목 구독 시 Workshop 설치가 개발 설치본을 덮어쓴 전례(2026-08-16) 있음. 주의: 0.8.13~0.8.14 의 실게임 판정(주먹 종식·언어 표시)은 아직 대기 상태로, 게시 전 1세션 확인 권장. |
| 2026-08-22 22:25 | **0.8.15 살보 발사음 추가**: 무음의 구조 원인 확정 - 스톡 발사음은 무기 BP 체인(OnShoot→BP_RocketLauncher::PlayFireSound→PalSoundUtility::PlaySoundByActor("Weapon_Fire"))이 무기별 사운드 슬롯 BP 로 해석하는데, ① 우리 살보 런처가 상속한 NPC 계열(스톡 BP_MultiGuidedMissileLauncher_NPC 포함)엔 사운드 슬롯 참조 자체가 없고 ② 스톡 다연장 슬롯(BP_SoundSlot_Weapon_MultiGuidedMissileLauncher)엔 Weapon_Fire 키 무매핑 + 전용 Fire 이벤트 자산 부재(팩 전수 실증). 커스텀 투사체·폭발도 오디오 무참조. 수리: 런처 계열의 실존 발사음 AKE_Weapon_RocketLauncher_Fire(팩 목록 실증 - 평범 로켓런처 슬롯의 Weapon_Fire 매핑 대상)를 발사 관측(on_burst_shot, 정체 재검증 후)마다 조이 위치에 PostEvent. 이벤트 해석은 예약 프리웜에서만(3단 사다리: static_find→load_packaged_object→load_asset, 캐시 자가 가드), 발사 시점엔 캐시+is_valid 만(훅 콜스택 LoadAsset 금지 준수). 재생 형태는 헬기 프로펠러 실증 패턴 그대로. 로그: missile_salvo_shot.fire_sound(디스패치 성공), anim_prewarm.fire_sound_ready. 적대 리뷰 SHIP(예약-한정 도달 실증·목 3단 무예외·주의 2건 비차단). 게이트 토큰 3종 승격, 전 스위트 PASS. 워크샵 스테이지 0.8.15 재확정(변경노트에 사운드 항목 추가), ZIP_SHA256=096A5A772642D3D126B256AACB898F73ECE3713DC2F9199B16EA06F96356148A. missile_salvo.lua, Test-HelicopterRelease.ps1, .workshop.json | 0.8.15 채점: (1) 살보 4발 각각 발사음 청취, (2) missile_salvo_shot fire_sound=true 전건 + anim_prewarm fire_sound_ready=true, (3) 무크래시·발사 정상 불변. 잔여 무음 표면(후속 후보): 미사일 비행 루프·폭발음(커스텀 폭발 BP_ZoeWazaExplosion 오디오 무참조 - 스톡 폭발음의 실제 출처는 네이티브 계층 추정, 재조사 필요 시 착수). 스팀 게시는 0.8.15 스테이지 사용(0.8.14 스테이지 폐기). |
| 2026-08-22 22:51 | **0.8.15 덮어쓰기: 폭발음 추가 + 비행음 제외 + 언어 캐시 제거**: ① 폭발음 - 모드 폭발 클래스(BP_ZoeWazaExplosion, ReceiveBeginPlay 실재 실증)의 BP pre 훅에서 AKE_General_Explosion(팩·덤프 실존) PostEvent. 이 클래스는 회피 반격 수류탄 폭발과 공유라 수류탄 폭발음도 겸용(둘 다 원래 무음 - 의도 수용, 리뷰 지적 명시). 훅은 HookRegistry 경유(해체 시 자동 해제 실증), 중복 등록=성공 처리(리뷰 F1), 재시도=월드 세션당 1회 주석 정정(리뷰 F3). ② 비행음 - 사용자 판정으로 제외("기존거 없으면 안써도 됨"): 스톡 미사일에 비행음 자체가 없고 스킬 사운드 대체를 붙이지 않는다. 부모 미사일 BeginPlay 훅 전면 미출고(스톡 탄 파급 원천 소거). ③ 언어 캐시 제거 - 21:54 실측 language=en: 부팅 직후 첫 UI 판독이 컬처 적용 전 "en"으로 성공 → 성공 캐시가 재판독을 차단 → 한국어 적용 후에도 영어 고정. partner_skill_texts 를 호출마다 재판독(리플렉션 1회, UI 판독 시만)·상태 변화 시만 로그로 재수정. 적대 리뷰 판정 반영(중복등록·스코프·주기 3건), 전 스위트·게이트 PASS, 워크샵 스테이지 0.8.15 재확정 ZIP_SHA256=D956CC834033CC05AC8D38F6E6EB0EBED1385F0A033FF06E7D538E9875698CCB. missile_salvo.lua, service.lua, bootstrap.lua, Test-HelicopterRelease.ps1, .workshop.json | 0.8.15 채점(갱신): (1) 살보 4발 발사음 + 미사일·수류탄 폭발음 청취, (2) missile_salvo_sound_hooks explosion_hook=true + sounds_ready=2, (3) 한국어 설정에서 스킬 텍스트가 시간이 지나도 한국어 유지 + helicopter_partner_text_language 가 세션 중 language=ko 로 전이 관측(부팅 직후 en→ko 재판독 실증), (4) 무크래시. |
| 2026-08-22 22:58 | 워크샵 재덮어쓰기 신고 후 0.8.15 전체 재설치 | 사용자 신고: 실수 구독으로 덮어씌운 듯 + "0.8.14로 재설치" 요청. 진단: 워크샵 콘텐츠 3774098973 폴더 부재·manifest 참조 0·오늘자 .bak 0·전 설치 표면(양쪽 main.lua 22:51/INFO, LogicMods 17:51, Native_P 21:10) 스테이지 해시 일치 - 덮어쓰기는 22:51 재배포가 이미 원복했거나 다운로드 미발생. 확실성 위해 0.8.15 스테이지 전체 재배포(-LogLevel INFO) + 게이트 PASS. 0.8.14 대신 0.8.15 로 설치한 사유: 0.8.15 = 0.8.14 전체 + 사용자 요청 사운드(발사음·폭발음) - 0.8.14 설치는 사운드 소실. **언어 판정 종결: 21:54 language=en 은 사용자가 테스트로 게임을 영어 설정한 것 - 0.8.14 판독 사다리 정상 작동 확인.** 캐시 제거(0.8.15)는 설정 전환 실시간 추종용으로 유지. §14 재경고: 구독 유지 시 다음 실행에서 재덮어쓰기 가능. |
| 2026-08-22 23:08 | **0.8.16 폭발음 교체·로켓 피해 상향·비행속도 상향**: ① 폭발음 - 0.8.15 실게임 "무음 또는 미미"(fire_sound=true 6건으로 발사음은 실증, explosion 은 재생 로그 부재라 판정 불가였음). AKE_General_Explosion → AKE_AirCrash_Explosion_Big(팩 실증) 교체 + on_explosion_begin_play 에 missile_salvo_explosion_sound posted=bool 로그 신설(무음 신고를 훅 미발화/디스패치 실패/감쇠로 분별 가능). ② 보너스 로켓 피해 - 스톡 CDO GetWeaponDamage 판독을 CONFIG.bonus_rocket_damage=1600(조이 살보 아이템 AttackValue 와 동일 - PalSchema json 과 쌍 유지 주석)으로 교체: 기저 일치 + 공격자 스탯 스케일 동일 = 피해 동일. ③ 비행속도 - flight_speed 1500→2000, flight_sprint_speed 2000→2500(사용자 지정 "기본 2000 가속 2500"), 가속률·감속률 불변. 테스트 속도 핀 8건 갱신, 게이트 토큰 교체(AKE_AirCrash_Explosion_Big + missile_salvo_explosion_sound), 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.16, ZIP_SHA256=2063B4A892E29022586E4C4DCB59FBC8CADE2C25C5CDBB476B8BF9AFFA9FFC5C. missile_salvo.lua, service.lua, p3 테스트, Test-HelicopterRelease.ps1, .workshop.json | 0.8.16 채점: (1) 미사일·수류탄 폭발음 청취(대형 이벤트) + missile_salvo_explosion_sound posted=true ≥4/살보 - posted 무발화면 훅 미발화 재수사·posted=true 인데 무음이면 이벤트 뱅크 재수사, (2) 로켓 체감 피해 상승, (3) 비행 기본 2000/Shift 2500 체감, (4) 무크래시. |
| 2026-08-22 23:19 | **0.8.17 폭발음 위치 재생 전환 + 기관총 2배 연사·로켓 확률 절반**: ① 폭발음 - 0.8.16 실게임 posted=false 5/5 로 원인 확정: BeginPlay pre 시점 폭발 액터는 컴포넌트 등록 전이라 액터 부착형 PostEvent 불가. 스폰 트랜스폼은 유효하므로 K2_GetActorLocation → AkGameplayStatics.PostEventAtLocation(이벤트·위치·방향·월드컨텍스트, 덤프 시그니처 실증) 위치 재생으로 전환, 실패 사유 route 필드(이벤트/액터/위치/디스패치 분별). ② 탑승 기관총 연사 2배 - 무기 인스턴스의 스톡 오버라이드 쌍 IsOverrideAnimRateScale(o:4F9)/OverrideAnimRateScale(o:4FC)=2.0 리스(무기 주소 멱등, ensure_mounted_machinegun_loaded 에서 적용, 세션 종료 사슬에서 원복 - helicopter_machinegun_rate_scaled 로그). ③ bonus_rocket_chance 0.10→0.05(사용자 지정 반대급부). 게이트 핀 갱신(로켓 확률·PostEventAtLocation 토큰), 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.17, ZIP_SHA256=54B15AF62C7460E1296DD023B0C9C375F712DC5A0899416A24FBDD27E18F7A87. missile_salvo.lua, service.lua, Test-HelicopterRelease.ps1, .workshop.json | 0.8.17 채점: (1) 미사일·수류탄 폭발음 청취 + missile_salvo_explosion_sound posted=true|route=posted ≥4/살보(실패 시 route 가 원인 지목 - 위치 재생도 무음이면 뱅크 미로드 확정 → 발사음 계열 이벤트로 대체 검토), (2) 기관총 연사 체감 2배 + helicopter_machinegun_rate_scaled applied=true(무효과면 연사 원천이 애니 배속이 아닌 것 - 재조사), (3) 로켓 빈도 절반 체감, (4) 하차 후 지상 소총 연사 정상(리스 원복 확인), (5) 무크래시. |
| 2026-08-22 23:31 | **0.8.18 연사 리스 원복→트윈 탄환 + 폭발음 무기 뱅크 겸용**: ① 연사 배속 리스 - 0.8.17 실게임 applied=true 인데 체감 불변(연사 원천≠애니 배속) → 사용자 지시로 전면 원복(적용·해제·CONFIG 삭제). 대체: 관측된 기관총 발마다 실장착 소총의 자기 탄 클래스(GetBulletClass, 변수명 rifle 로 게이트의 로켓-유도탄 금지 패턴과 구분)를 검증된 SpawnBullet 프리미티브로 1발 추가 스폰 = 투사체 2배(spawn_machinegun_twin_bullet; 피해·계수는 apply_stock_rocket_defaults damage_source="weapon" 확장으로 실소총 실값 복사; twin_bullets/failures 카운터). ② 폭발음 - 0.8.17 실게임 posted=true 6회에도 무음 = 위치 재생 API 정상·뱅크 미로드 확정(AirCrash 스킬 뱅크는 일반 플레이 미로드; event_unavailable 5회는 세대 경계 캐시 소실 - 0ms 재해석 자가 회복 추가). 폭발음을 가청 실증 뱅크(무기 총기)의 AKE_Weapon_RocketLauncher_Fire 굉음으로 겸용(위치 재생 유지). 게이트: 트윈 토큰 2종(헬기 목록), 로켓 확률 핀 0.05, 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.18, ZIP_SHA256=83E0B876640474B6E6121902743071725443A449C23A89A9A0C921C4AB495950. missile_salvo.lua, service.lua, Test-HelicopterRelease.ps1, .workshop.json | 0.8.18 채점: (1) 기관총 발당 2발(탄막 체감 2배) + twin_bullets 카운트 증가·failures 0, (2) 미사일·수류탄 폭발 위치에서 굉음 청취 + posted=true|route=posted(이것도 무음이면 위치 재생 API 의 리스너 무관 문제 - PostEvent(조이 부착) 폴백 재설계), (3) 로켓 빈도 절반, (4) 무크래시. |
| 2026-08-22 23:45 | **0.8.19 트윈 탄환 수리 + 로켓 10% 복귀 + 래그돌 강제하차 절단**: ① 트윈 - 0.8.18 실게임 전패 원인: 무기 GetBulletClass 는 BP 정의 함수라 리플렉션 호출이 인자 불일치 실패(로켓 경로가 이미 기록한 UE4SS 한계의 재발 - CDO GetBulletClass 무반환). NPC 소총 표준탄 BP_NormalBullet_NPC(라이브 덤프 실증)를 load_runtime_class 사다리로 직접 해석(load_twin_bullet_class 캐시). 실패 WARN 은 세션 최초 1회만(0.8.18 연사 중 트레이스백 범람 실측). ② bonus_rocket_chance 0.05→0.10(사용자 지정; 트윈은 굴림 미포함이라 독립). ③ 강제 하차 - 실측 해부: 피격 래그돌(Bp_Action_AliveRagdollTimer)이 0ms 청소 시점엔 미시작(액션 none)이라 비껴가고 물리 임계 뒤 시작 → native_ride_lost. 침입 반응 절단 2차 실행(300ms, schedule_unique 별도 키) 추가. 재탑승 자체는 전 이벤트 정상 발화 실측(사격도 재개) - "조작 불능"은 래그돌 하차 아수라장 정황으로 추정, 래그돌 절단으로 시나리오 원천 제거를 노린다. 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.19, ZIP_SHA256=A979DAEBA5FFE2677070C12E677BD3332996247C7455CB3FBA44FD55C3B8C31A. service.lua, Test-HelicopterRelease.ps1, .workshop.json | 0.8.19 채점: (1) 기관총 발당 2발 체감 + twin_bullets 증가·failures 0, (2) 탑승 중 대형 피격에도 강제 하차 소멸(래그돌 절단 발화 시 mounted_hit_reaction 계열 로그), (3) 로켓 10% 체감, (4) 폭발음(0.8.18 무기 뱅크 굉음) 청취 - 판정 계승, (5) 무크래시. |
| 2026-08-22 23:59 | **0.8.20 탑승 직후 크래시 수리 - 미초기화 무기 사격 봉쇄**: 23:48 크래시(AV read null+0x7e8, 스택=게임→UE4SS 훅 디스패치→Lua 3중 호출→게임 네이티브) 법의학: 세션 59초, 배치 4초 만의 초고속 탑승에서 신품 소총의 ownWeaponDynamicData 가 nullptr(크래시 141ms 전 유일한 하드 에러 "Tried setting member variable 'RemainingBullets' but UObject instance is nullptr" 실증) - 그 상태로 기관총 사격 경로 개방 → 네이티브가 널 동적 데이터를 판독하다 AV. 19:37 워커 스레드 크래시와는 오프셋·스택 전면 불일치(별개 사건 확정). 수리: ensure_mounted_machinegun_loaded 가 동적 데이터를 선검증(널이면 기입·ReloadWeaponImmediate·직접 충전 전부 금지, WARN 1회, ready=false 반환) + cache_mounted_combat_context 가 ready=false 면 슈터 개방 없이 false 반환(탑승 틱 재시도 = 초기화 완료 시 자가 회복; 탄수 판독 불가와는 별개 신호로 오탐 봉쇄 방지). 트윈·폭발음·래그돌 절단은 이 세션에서 실행 0회(무혐의 실증). 목 무기 공장에 ownWeaponDynamicData 기본 탑재. 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.20, ZIP_SHA256=5C137AC63D9573B653D4D2F561782095354D6FB8A6A8EC2377D177DEE46C8DA1. service.lua, p3 테스트 | 0.8.20 채점: (1) 배치 직후 즉시 탑승+RMB 에도 무크래시(미준비 시 helicopter_machinegun_not_ready 1회 후 수초 내 사격 가능), (2) 기존 기능 판정 계승: 트윈 발당 2발·폭발음·래그돌 하차 소멸·로켓 10%, (3) 정상 탑승(무기 정착 후)은 동작 불변. |
| 2026-08-23 00:26 | **0.8.21 트윈 탄환 전면 은퇴 - 크래시 진범을 미니덤프 스택에서 체포**: 두 크래시(23:48·00:02)의 스택이 프레임 단위 동일. 미니덤프 크래시 스레드 스택에서 ProcessEvent 파라미터 원형 복원: {조이, 클래스, FTransform(월드 좌표+단위 쿼터니언), enum=1(AlwaysSpawn), 조이, 조이} = **SpawnBullet — 트윈 탄환 스폰**. 결함 기전: RIP 명령 mov eax,[rcx+10h], RCX=0x7D8 = 널 객체의 오프셋 0x7D8 컨테이너를 클래스 키로 해시 조회(MurmurHash fmix32 시퀀스) - BP_NormalBullet_NPC 를 우리 손으로 LoadAsset 한 클래스로 SpawnBullet 하면 스톡 탄환 풀/관리 체계가 널 관리자를 조회. 0.8.18까지는 GetBulletClass 결함이 스폰 도달을 막아 은폐했고 0.8.19 수리가 첫 실행=즉사(트윈은 단 한 번도 성공 이력 없음). 사용자 RMB 즉시 사격이 두 세션 공통 방아쇠(로그상 관측 0회=스폰 내부 사망이라 무logged). 조치: 트윈 기계 전면 삭제(스폰·로더·상수·호출부·카운터·게이트 토큰), apply_stock_rocket_defaults damage_source 원복. 대체 화력 2배 = **데이터 레벨**: PalSchema 아이템 ZoeAssaultRifle_NPC(AttackValue 280=스톡 140x2, actorClass=스톡 BP_AssaultRifle_NPC_GrassBoss - 외형·동작·정체검사 불변, TypeB=WeaponAssaultRifle 스톡 행 검증) 신설 + 생성기 WeaponIDMap/Otomo 의 타입3 을 검증된 살보 맵 패치 사슬로 교체(fail-open: 실패 시 스톡 소총 유지). 지상·탑승 공히 소총 피해 2배. 부수: 탑승 틱 감사에서 잠재 위험 표면 다수 식별(원장 별도 과제 - action_gate 클래스 LoadAsset in 브리지 콜스택 등) - 이번 크래시와 무관 판정이나 후속 감사 대상. PalSchema 12→13, 게이트 토큰 갱신, 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.21, ZIP_SHA256=91503328FEC5ACA6D9D4CDAAD05A82AC131E050F75559C65A2F69B1199C38A13. missile_salvo.lua, service.lua, PalSchema/items/zoe_assault_rifle.json, 목·게이트 | 0.8.21 채점: (1) 탑승+즉시 RMB 무크래시(트윈 소멸), (2) 소총 피해 2배 체감(지상·탑승) + 등록 로그 rifle_route=patched/preexisting, (3) 소총 정상 장착·복원 불변(actorClass 동일), (4) 로켓 10%·폭발음·래그돌 절단 판정 계승. |
| 2026-08-23 01:04 | **0.8.23 살보 후 조준-정체의 근원 - 빈 소총에 무한 탄창**: 사용자 보고(살보 후 조준만, 강타 넉백 후 복귀)를 로그가 완전 해부 - rifle_reloaded 20/20 이 native_reload=true 인데 remaining_bullets=0(지상 소총엔 ReloadWeaponImmediate RPC 도 RemainingBullets 직접 기입도 실제 무효 - 탑승 기관총과 달리), +3초 프로브도 탄창 0·예비 0 실측. 즉 재생성 소총은 늘 빈 채로 남아 조준만 했고, 넉백의 AI 재구축이 네이티브 재장전을 돌려야 복귀했다(0.8.13 의 "충전" 은 착시 - reloaded 반환이 낙관). 수리: 살보 런처 CDO 의 검증된 길 그대로 - 복원 소총 인스턴스에 IsInfinityMagazine=true(덤프 실재, 리드백 검증, infinity_set 로그) - 탄약 부기 자체 소거. 병리쌍(사격중+탄약전무) 판정 2곳(청소·프로브)에 무한 탄창 예외 반영(합법 사격 절단 방지). 이전 RPC/직접기입 충전 경로 삭제. 참고: 0.8.22(별도 세션, fcb0f71)의 소환 팬아웃·예약 이동 위에 적층. 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.23, ZIP_SHA256=69472AC8DBC74FA0DA887760DD37C7D6C9C15E5916619A1A7FB23D09A74AB454. missile_salvo.lua, Test-HelicopterRelease.ps1 | 0.8.23 채점: (1) 살보 후 소총 사격 즉시 재개(조준-정체 소멸) + missile_salvo_rifle_reloaded infinity_set=true 전건, (2) 넉백 없이도 지속 사격, (3) 첫 소총(살보 전)은 스톡 탄약 그대로 - 첫 살보 복원부터 무한, (4) 전투 후 유령 사격 재발 없음(무한 탄창이 병리쌍 판정을 우회하지만 트리거 쌍해제·전투사멸 청소가 소유), (5) 무크래시. |
| 2026-08-23 01:10 | **0.8.24 조준-정체: 탄창 가설 기각(사용자 정정 채택) + 소총 확보 후 AllCancel 재구축**: 사용자 지적("탄창 수와 무관, NPC 는 원래 0발")이 옳았다 - 0.8.23 무한 탄창 후에도 정체 지속("일단 안됨") + 신규 프로브 rifle_refill=skipped(탄약 변수 소거)로 탄창 무관 확정, "NPC 탄창=코스메틱" 구교리 복권. 진짜 근원 = 0.7.5부터의 AI 핸들-트리 정체이며, 판별 증거: 복원 시점 AllCancel 은 ai_actions_restarted=true 10/10 이었는데 정체 7/10 지속(0.8.22 세션) - **취소 시점이 소총을 아직 안 든 때라 무효**. 사용자 실측 해빙제 = 넉백 = "소총 든 상태의 전 액션 강제 취소". 수리: +3초 프로브가 정체(전투 액션+비사격) 확인 시 - 소총 확보 후 시점 - restart_zoe_ai_actions(AllCancel, 시그니처를 액터 인자로 리팩)를 그 자리에서 실행 + 넛지 + 정체 지속 대비 +3초 프로브 1회 추가(살보당 최대 2회, 유계 이벤트 구동). stall_ai_restarted 로그. 무한 탄창은 유지(탄약 변수 제거 계측 가치 + 무해). 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.24, ZIP_SHA256=FCC5817EB42467A55BDB95032CF2FF94BA8B9CA2E97F2AD453333B6ADB744543. missile_salvo.lua, Test-HelicopterRelease.ps1 | 0.8.24 채점: (1) 살보 후 정체 시 +3초 내 자동 복귀(stall_ai_restarted=true 발화 후 사격 재개), 2차 프로브까지도 정체면 다음 수 = 넉백의 실제 경로 해부(BlowAway 리액션 디스패치 모사) 착수, (2) 넉백 불요 확인, (3) 무크래시·기존 판정 계승. |
| 2026-08-23 01:17 | **0.8.25 무한 탄창 긴급 철회 - 0.8.23 이 넉백 회복로마저 봉쇄했었다**: 사용자 보고("이번 전투는 넉백이고 뭐고 첫 살보 후 0발") 해부 - serial1 프로브1 정체→AllCancel 재구축(stall_ai_restarted=true)→프로브2 shooting=TRUE 인데 실사격 0: **0.8.24 의 재구축은 실효(트리거 재개 실증), 발사만 안 나감 = IsInfinityMagazine 이 "재장전 불필요" 상태를 만들어 네이티브 재장전 액션을 봉쇄, 발사는 여전히 탄창>0 요구 → 넉백(재구축)으로도 못 푸는 영구 무사격**. 무한 탄창 이전엔 재구축→빈탄창→네이티브 재장전→사격의 자연 회복이 있었다. 조치: 탄약 기계 전면 은퇴(reload_restored_rifle·infinite 헬퍼·프로브 refill 레그·스윕/프로브 무한탄창 예외·게이트 토큰 4종 삭제) - 빈 탄창은 신선한 트리의 네이티브 재장전이 스스로 해결한다는 원칙으로 복귀. 프로브 트리거 수리는 무기 부재 한정으로 환원(빈탄창+사격중=재장전 직전의 합법 상태). 유지: 0.8.24 프로브 시점 AllCancel(+2차 프로브) - 이번 세션 트리거 재개 실증으로 옳은 수리 확인. 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.25, ZIP_SHA256=EEE4EB4A305168F0987F5BCE897EE69BF8493E9C2FD269878749C2900FE459F3. missile_salvo.lua, Test-HelicopterRelease.ps1 | 0.8.25 채점: (1) 살보 후 소총 사격 재개(정체 발생 시 +3초 자동 재구축→재장전→사격), (2) 넉백 자연 회복로 복원 확인, (3) stall_ai_restarted=true 후 다음 프로브 shooting=true + 실사격 동반, (4) 2차 프로브까지 정체 지속 표본 발생 시 다음 수 = BlowAway 리액션 경로 해부·모사, (5) 무크래시. |
| 2026-08-23 01:21 | 0.8.26 프로브 1초 단축(사용자 지정) + 오판 가드: POST_RELEASE_PROBE_DELAY_MS 3000→1000. 순수 단축은 정상 회복(스핀업, 소총 미확보) 을 정체로 오판해 매 살보 불필요 AllCancel 위험 → 정체 판정에 weapon_present(소총 확보) 조건 추가(미확보=회복 중), 반복 프로브 1→2회(1/2/3초 삼중 검사로 기존 3초 커버리지 유지, 살보당 최대 3회 유계). 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.26, ZIP_SHA256=C41F39D12C0EF25106BA9169A6C7B72F4C1DF70ACAACB59769D4DE98B1D5A2BF. missile_salvo.lua | 0.8.26 채점: 0.8.25 채점 계승(살보 후 사격 재개, 정체 시 이제 +1~3초 자동) + 정상 살보에서 stall_ai_restarted 오발화 없음(스핀업 중 미발화). |
| 2026-08-23 06:47 | **0.8.27 긴 전투 런처 침묵의 근원 - AllCancel 잔향이 고스트 게이트를 오발시켰다**: 사용자 보고(긴 전투에서 런처 미사용, 재소환 즉발) 타임라인 해부(06:41~06:43): 표적 확보→즉시 살보→종료 수초 뒤 ghost_target_cleared(no_active_hate)→표적 가뭄 24~57초→네이티브 훅 재확보 즉시 살보 - 3사이클 반복 실증. 원인: **복원·정체수리의 AllCancel(HardScript_Reaction)이 헤이트 상태를 초기화**해, 전투 중인데도 다음 무장 검사에서 no_active_hate 오판 → 표적 폐기. 재소환 즉발은 신선 헤이트라 게이트 통과 - 동일 원리의 대조군. 수리: restart_zoe_ai_actions 가 시각 기록(last_ai_restart_clock), 고스트 게이트는 재구축 후 10초(GHOST_GRACE_AFTER_RESTART_S) 유예 - 유예 중엔 표적 유지+무장만 보류(missile_salvo_ghost_check_deferred), 헤이트 재형성 즉시 다음 관측에서 무장. 진짜 전투 종료는 유예 경과 후 관측이 정상 청산(유령 순환 방지 계약 유지). 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.27, ZIP_SHA256=69D93A473C4A2E2EE9D0C671F8D36EE749648ADCDB8E2600C94123C8384CAB4B. missile_salvo.lua, Test-HelicopterRelease.ps1 | 0.8.27 채점: (1) 긴 전투에서 살보가 15초 쿨다운마다 지속(가뭄 소멸) + ghost_check_deferred 발화 후 재무장 로그, (2) 전투 종료 시 유령 살보 재발 없음(유예 10초 뒤 정상 청산), (3) 살보 후 소총 사격 재개(0.8.25~26 계승), (4) 무크래시. |
| 2026-08-23 06:58 | **0.8.28 헤이트 재표적 - 폐기 대신 갈아타기**: 0.8.27 실게임 "여전함" 해부 - 유예는 작동(ghost_check_deferred 발화)했으나 ① 살보1 폐기는 재구축 18초 뒤 no_active_hate(유예 밖), ② 신규 사유 hate_elsewhere 실측 = **전투 중인데 헤이트 초점이 다른 적으로 이동**. 구조 원인 확정: 난전에서 헤이트 초점은 계속 옮겨가는데 살보 표적은 드문 AttackForEnemy 검증에만 갱신 → 폐기 시 표적 가뭄(이번 실측 115초). 별건 확정: 살보 후 소총 사격 재개는 해결(사용자 확인 - 0.8.25/26 판정 종결). 수리: target_in_combat_with_us 가 조이의 현재 최고 헤이트 대상을 3번째 반환(기존 호출자 무영향), 살보 고스트 분기는 비전투 판정+헤이트 대상 존재 시 폐기 대신 **재표적** - 안전 평가(Safety:evaluate, 사망·아군 검증) ALLOW 한정으로 표적 캐시를 현재 헤이트 대상으로 교체(route=hate_retarget), 무장은 다음 관측이 새 표적으로 게이트 재통과하며 수행. no_active_hate(유예 밖)는 기존대로 청산(유령 계약 유지). 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.28, ZIP_SHA256=E4782CC687B9CD87731D25271B00534C5EE5C564EC5DF5AA80377889551CCC6D. missile_salvo.lua, native_target_observer.lua, Test-HelicopterRelease.ps1 | 0.8.28 채점: (1) 긴 난전에서 살보 15초 주기 지속 + missile_salvo_target_retargeted 발화(가뭄 소멸), (2) 재표적 대상이 항상 적대(안전 평가 실효 - 아군·시체 살보 무), (3) 전투 종료 시 유령 살보 재발 무, (4) 무크래시. |
| 2026-08-23 07:10 | **0.8.29 살보 침묵의 3중 구멍 봉합 - 재예약 경로의 해부 완결**: 0.8.28 "똑같음" 해부로 무장 사슬 전체를 완결 추적. 확정 사실: ① 살보가 표적을 죽인다(살보 직후 DEAD 판정 실측) → 표적 갱신 필요가 매 살보 발생, ② 갱신은 AttackForEnemy 훅 + 쿨다운 웨이크의 현재액션 프로브 둘뿐인데 훅은 지속 전투에서 66~115초에 1회, ③ 프로브는 3중으로 막혀 있었다: (a) 헤이트 게이트 - 난전에서 적의 최고 헤이트는 플레이어·타 팰 지향 + 오토모 조이 자신의 헤이트는 공백이라 "그녀가 지금 쏘는 적"조차 비전투 판정, (b) 표적 불변(event_merged) 시 예약 스킵 - 같은 적과 계속 싸우면 쿨다운 만료에도 재예약 없음, (c) 일과성 실패 후 재시도 부재 - 웨이크는 쿨다운이 있어야만 도는데 실패는 쿨다운을 안 건다. 수리 3종: (a) 게이트 확장 - 호출자가 "현재 액션 표적"임을 보증하면(action_targeted) 표적에 헤이트가 존재하는 한 교전 인정(engaged_by_action; 중립 팰은 헤이트 자체가 없어 기존 방어 계약 유지), (b) merged 에도 예약 낙하(중복은 reserve 의 쿨다운·action_id 가 차단), (c) arm_probe_retry - 일과성 실패(중립거부·불안정·신원) 시 3초 재시도 쿨다운으로 웨이크 사슬 순환(평시엔 선행 게이트가 재시도를 안 걸어 자연 소멸 - 상시 폴링 아님). 0.8.27 유예·0.8.28 재표적은 reserve 쪽 보조로 유지. 전 스위트·게이트 PASS. 워크샵 스테이지 0.8.29, ZIP_SHA256=F418396F22DB7CD00FB73EDE5CF72422F69B9474DCB1E182017DFA8E4309C53D. native_target_observer.lua, Test-HelicopterRelease.ps1 | 0.8.29 채점: (1) 긴 난전에서 살보 15~18초 주기 지속(가뭄 소멸) - current_action_target_missile_reservation 발화 반복, (2) 중립 팰 살보 재발 무(engaged_by_action 는 헤이트 보유 표적 한정), (3) 전투 종료 시 유령 살보 무 + 평시 probe_retry 미발화, (4) 무크래시. |

| 2026-08-23 07:35 | **0.8.30 난전 살보 침묵 4차 봉합 - 프로브 재시도 전면화**: 0.8.29 후에도 "난전중엔 영 쏘질 못하네" - 세션 로그 해부: 재시도는 probe_retry:native_target_unstable 1회만 발화, 사슬은 무재시도 출구에서 사망(주범: 난전의 무표적 리액션 순간 zoe_current_action_target_empty). 수리(native_target_observer.lua): 프로브의 일과성 출구 전부에 arm_probe_retry 3.5초 - dodge_busy / target_empty(액션 클래스 Standby·Follow 는 평시로 보고 무재시도) / neutral_rejected / unstable·identity / 예약 거부(ok+false). 상시 폴링 방지 이중 게이트: ① missile_ready_at==0(이번 세대 미교전)이면 재시도 전면 금지 - 평시 오토모 기본 액션(BP_AIAction_OtomoDefault_C)도 무표적이라 여기 걸린다(목 트레이스로 실증, 배치 직후 target_empty 오발이 살보 테스트 92행을 잡음), ② 연속 재시도 4회 상한 + 예약 성공·경계 훅 발화가 스트릭 리셋(전투 종료 후 최대 4회 후 자연 소멸). 재시도 3.0초는 수류탄 3000ms 안전신관과 지연 서명 충돌(p2_dodge_counter_test 411행) - 3.5초 채택. 컨트롤러/액션컴포넌트/현재액션 부재 출구는 평시 유휴와 구분 불가라 재시도 비채택. 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP B9226174). | 판정: 난전 중 살보 간격 ~15-18초 복귀 여부, probe_retry 사유 분포(target_empty 가 다수 기대), 전투 종료 후 재시도 루프 소멸(≤4회), 중립 팰 살보 0건, current_action_target_missile_reservation 발화 빈도. |
| 2026-08-23 08:11 | **0.8.31 난전 살보 침묵 - 웨이크 사슬 구조 결함의 전면 수리(워크플로 3중 감사 기반)**: 0.8.30 세션 로그(07:37~40) 완전 해부 - 살보 1~3은 15.000초+10~17ms 정밀 주기로 완벽 작동(쿨다운 웨이크가 캐시 표적을 재검증 없이 자동 발사), 07:39:10 ghost_target_cleared(hate_elsewhere) 후 난전 60초+(WeaponUse x120→135 인구조사·회피 무효화 77→109) 동안 살보 이벤트 0. 확정 구조 사실 3: ① **AttackForEnemy 훅은 세션 전체 0회 발화**(등록은 정상) - 표적 획득은 프로브 경로 단 1회, 폴백이 아니라 부재. ② **재시도 웨이크(schedule_service_observation)는 프로브에 닿지 않는다** - 그 사슬은 observe→reserve만 돌고, 프로브 호출자는 파티 문맥 디스패치+5초 폴백 루프뿐이며 폴백은 네이티브 이벤트(무로그 merged 포함)에서 정지 후 재기동 없음. 캐시가 빈 뒤엔 reserve 머리 no_hostile_target 즉사 = 0.8.30식 수리는 한 스텝 뒤 재현(감사 HOLE A). ③ **0.8.28 헤이트 재표적은 사문** - Safety:evaluate에 trainer_address/zoe_address 없는 문맥을 넘겨 항상 UNKNOWN 불허(전 로그 retargeted 0건 실증). 부수: probe_retry:initial(3.5s)이 FIRST_HOSTILE_SETTLE 5.0s를 73µs 만에 덮어 단축(start_cooldown 재사용의 대가). 수리: (1) arm_probe_retry = 순수 웨이크 - 쿨다운 무변이, 3.5초 뒤 **프로브 직접 실행**+관측 1회, 미교전 세대 금지·4회 상한(예약 승인=arm_salvo·검증된 자기 경계 훅만 리셋, 유예는 스트릭 면제), schedule_unique 중복 흡수. (2) 유령 게이트에 액션 표적 1급 증거 사다리: 캐시=액션 표적이면 engaged_by_action+Safety(주소 포함 문맥) 재평가로 예약 진행(missile_salvo_action_engagement), 다른 적이면 **정본 accept_native_target로 재표적**(route=action_retarget - 직접 캐시 기입은 verdict 오염·부분 기입 계급이라 금지), 전투 중 청산은 재관측 웨이크(retry_armed=true), 평시(Standby/Follow) 청산만 무장 없이 소멸. 헤이트 재표적도 accept 경로로 교체(사문 해소). (3) 사슬 사망 지점 봉합: 죽은 캐시 target_context err(clear_native_candidate 정본 청소+웨이크), no_hostile+캐시 잔존, 구르기 대기 소진(8x300ms), 사거리 초과 어그로 절단 후 오염 캐시. (4) 프로브: 판독 실패는 캐시 생존∨스트릭>0일 때만 재시도(평시 자연 소멸), Safety 거부·accept err도 재시도, 훅 스트릭 리셋을 소유자 검증 뒤로 이동. 신규 p2_ghost_gate_test(평시 청산 무장 無/전투 청산 무장/action_retarget/engagement/쿨다운 불가침 5계약), 목에 헤이트 표면 추가(기본 판독불가=기존 fail-open 불변; GetAIActionComponent 덮어쓰기는 베이스 목 AllCancel 계약 파괴라 금지 확인). 전체 스위트+신규 PASS, 게이트 토큰 9종 추가, 빌드·배포(INFO)·게이트 PASS(ZIP A9BE31F0). 잔여 위험(수용): 훅 직후 신선 캐시 vs 낡은 액션 표적의 재표적 왕복(3.5초 자가 치유), nil 관측 문맥의 웨이크 소비(희귀). | 판정: 난전 장기전에서 살보 15~18초 주기 지속(청산 후에도 probe_retry_armed→재획득→salvo_start 사슬), action_engagement/action_retarget 발화 분포, 평시 재시도 루프 부재(≤4회 소멸), 중립 팰 살보 0, FIRST_HOSTILE_SETTLE 5.0초 온전(단축 무), 무크래시. |
| 2026-08-23 08:52 | **0.8.32 조준·회전 동결(구버그 재발)의 근본 - 고아 ActionsComp 틱**: 사용자 보고 "몸을 못돌리는 현상... 그쪽으로만 총 쏘고 아무것도 없는데". 부수 확인: 0.8.31 살보 사슬은 실작동(08:36~38 세션에서 살보 5회 ~19초 주기, action_retarget 발화 08:38:05, 재소환 불요). 로그 해부: hold_still already_disabled x2(08:37:27/46 - 0.8.30 세션에도 1회), 프로브 tick=false 실측 2회 중 **08:37:52 는 current_action=Combat 인데 tick=false = 리액션 종료 복구가 유실된 동결 상태**(리액션 중 false 인 08:36:55 와 구분됨). 기전: 네이티브는 경성 리액션(BP_AIAction_Damage/Stun/BlowAway/DodgeStep/LargeDown - 헬기 모듈이 이미 명명한 집합) 동안 컨트롤러 ActionsComp 틱을 끄고 **리액션 종료가 다시 켠다**. 우리 AllCancel(살보 종료 복원 restart_zoe_ai_actions 매회 + 정체 수리 + 헬기 하차 청산)이 그 리액션을 죽이면 다시 켤 주인이 사라져 조준·회전이 동결된 채 사격만 지속(shooter 는 액션 층 무관). 2026-08-20 "동결 정지"와 동일 계급 - 0.8.31 로 살보 캐던스가 복구되며 AllCancel x 리액션 충돌 확률이 급증해 재발. 수리(승계 의무): ① restart_zoe_ai_actions - AllCancel 성공 직후 틱이 꺼져 있으면 재활성+리드백(zoe_ai_tick_reenabled route=ai_restart_successor_duty), ② 헬기 dispatch_zoe_ai_all_cancel 동일(탑승 격리 리스 ai_action_component_tick_isolated 존중; 낙하 보조의 의도적 정지는 취소 후 자기 순서로 다시 꺼 공존), ③ post_release_probe 에 고아 수리 분기 - tick=false + 현재 액션이 Combat 류(Reaction/Damage/Stun/BlowAway/Down 제외) + 살보 비진행 + 헬기 비격리 시 재활성(route=post_release_probe_orphan_repair; 08:37:52 형을 1~2초 내 회수, 유계 프로브라 감시견 아님). 틱 변이는 무변이 게이트 원칙대로 SalvoStillness 모듈(reenable_if_disabled)이 소유 - 게이트가 미사일 파일 내 SetComponentTickEnabled 를 정확히 거부해 구조를 강제했다. 목 액션 컴포넌트에 틱 표면 추가+살보 테스트 승계 계약 단언(복원 전 false 주입 -> 복원 후 true+로그). 전체 스위트 PASS, 게이트 PASS(ZIP 60AA5434). | 판정: 난전에서 조준·회전 잠금 소멸(적 없는 방향 고정 사격 무), zoe_ai_tick_reenabled 발화 분포(restart/probe 경로), already_disabled 진입 살보 후에도 소총 조준 회전 정상, 살보 15~19초 주기 유지, 무크래시. |
| 2026-08-23 09:1x | **0.8.32 스팀 창작마당 게시 완료(사용자 실행)** - 아이템 3774098973 이 0.5.0 에서 0.8.32 로 갱신됐다. 게시 성공에 맞춰 릴리스 기준선 이동: Workshop/.workshop.json 의 last_published_version 0.5.0 -> 0.8.32, Build-P2WorkshopRelease.ps1 의 트래커 검증 핀도 동일 갱신(다음 릴리스는 0.8.32 대비 증분이 된다 - 변경노트의 "0.5.0 이후 누적" 문구는 다음 버전 범프 때 "0.8.32 이후" 로 고쳐 쓸 것). 재빌드·게이트 PASS 로 logic_sha256=81F0837A... 가 게시 직전 빌드와 동일함을 확인(업로드 내용물과 소스 일치 - ZIP 컨테이너 해시만 스테이징 mtime 때문에 다름). 커밋 4a35198. | 판정 불요(절차 기록). 다음 릴리스 체크: 빌더가 0.8.32 트래커를 요구하므로 게시 성공 전에는 핀을 다시 올리지 말 것. |
| 2026-08-23 09:39 | **0.9.0 사용자 설정 시스템(신규 기능)**: 사용자 요청(인게임에서 헬기 속도·로켓·수류탄·미사일 피해·보이스 등 조정). 워크플로 3중 조사(값 흐름·입출력 표면·저장 위치)로 확정한 설계 - ① 설정 파일 Pal\Saved\Config\ZoeSupportFire.lua(유일하게 창작마당 재설치·배포 스윕·스팀 무결성 검사 전부 생존; IterateGameDirectories 로 절대경로 유도, 목 환경엔 이 API 가 없어 테스트가 실파일을 안 만듦; Lua 테이블 형식 = 파서 불요+한국어 주석 자가 문서화; 빈 환경 load 샌드박스+스키마 클램프), ② 인게임 채팅 명령 !zsf(help/list/reload/reset/<이름> <값>) - PalPlayerState:EnterChat 네이티브 pre 훅(사용자 설치본 UE4SS 콘솔 비활성 실측이라 콘솔 명령 불가; 훅 안에선 텍스트 추출만, 처리·저장·공지는 0ms 예약), 피드백 PalUtility.SendSystemAnnounce(덤프 실증 평문 시그니처). 조정 11종 전부 라이브 표면: 회피 확률(DodgePolicy.CHANCE 매 판정 재판독), 수류탄 피해·속도(상수를 DodgeCounter.TUNING 가변 테이블로 승격 - 중력은 탄도 짝이라 고정), 살보 주기(TacticalWeaponPolicy.DEFAULTS 매 쿨다운 재판독), 로켓 확률·피해(헬기 CONFIG 매 발 재판독), 헬기 속도(CONFIG+탑승 중이면 이동컴포넌트 속도 필드 즉시 재기입 - 응결 배수 유지·이동모드 꼬리 무접촉), 수집 반경(다음 탑승), 보이스(부팅 기능 플래그와 AND - 테스트·빌드 게이트 불침범), 미사일 피해(무기(PalWeaponBase)엔 쓰기 표면이 없어(델리게이트 판독뿐) PalBullet:SetWeaponDamage 유일 실증 프리미티브 - 모드 전용 투사체 BP_ZoeMultiGuidedMissileProjectile ReceiveBeginPlay pre 훅(우리 런처만 발사 = 소유자 필터 불요)에서 예약 기입, 프리웜 자가 재등록). 부수 결함 2건 동수 수리: find_delayed_by_delay 목 헬퍼의 pairs 해시 비결정(무관한 할당 변화로 150ms 파티 웨이크 vs 수류탄 수명 검사 선택이 뒤집힘 - 최신 우선 결정화), 훅 수 단언 기준선 +1(채팅 훅). 신규 p2_user_config_test(로드·클램프·미지 키·라이브 적용·채팅 갱신·영속·보정·거부·리셋 9계약) 일발 PASS, 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP 5883C293, Lua 117파일). last_published 핀은 0.8.32 유지(게시 후 갱신 규칙). | 판정: 첫 부팅에 설정 파일 자동 생성, !zsf help/list 공지 표시, !zsf rocket 0.3 등 즉시 반영+파일 영속, !zsf voice off 침묵, missile_damage_override_applied 발화, 재시작 후 파일 값 유지, 무크래시. |
| 2026-08-23 12:22 | **0.9.1 Mod Options Framework 연동(사용자 발견 반영)**: 사용자가 창작마당에서 'Mod Options Framework'(PalModOptions 0.1.15, 아이템 3771664251, MIT)를 구독 - 워크숍 검색이 놓쳤던 것을 사용자가 정정했다. 패키지 동봉 DEVELOPER_API.md(499줄)+DeveloperSDK 로 계약 확정: 소비자 SDK 2파일(PalModOptionsClient.lua/pmo_json.lua)을 Scripts 루트에 동봉(문서 지시·MIT), register_when_ready(schema, cb) 1회 콜백, apply_mode=event, 저장은 프레임워크 측 ini, 세대(generation) 비교 sync 를 소비자의 기존 이벤트에서 호출(상시 폴링 금지 계약 - 우리 근접 감시 150ms 사슬에 1초 스로틀로 탑재). 구현: zsf/mod_options_bridge.lua - UserConfig.SCHEMA 에서 스키마 자동 생성(11옵션+섹션3, ko 라벨=기존 desc, en 라벨 신설, initial_values=현 설정값 이관), 등록 성공 시 채택(adopt_values: 클램프 일괄 적용+Saved 파일 미러 - 프레임워크 제거 후에도 값 유지), **선택 연동**(Dependencies 불변: 부재·실패 시 파일+채팅 폴백 완전 동작; 필수 전환은 Info.json 한 줄). 메뉴 활성 시 채팅 기입·reset 은 메뉴로 리다이렉트(이중 출처 방지 - 메뉴는 우리 쪽 쓰기 API 가 없어 채팅 변경이 메뉴 표시와 어긋나고 다음 Apply 가 덮는다), 조회(list/개별 표시)는 유지. 빌더 require-걷기가 zsf.* 한정이라 SDK 2파일 명시 등재. 테스트: p2_user_config_test 에 스텁 클라이언트 레그(스키마 형태·등록 채택·채팅 리다이렉트·세대 sync·파일 미러 5계약). 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP AA2C0E87, Lua 123파일). | 판정: 게임 시작 후 ESC > Mod Options > '조이 강화 모드' 페이지 표시(한국어 라벨), 기존 설정값 이관 확인, Apply 시 mod_options_applied 로그+즉시 반영(회피·로켓 등), 메뉴 활성 중 !zsf 기입 리다이렉트 공지, 프레임워크 구독 해제 시 파일+채팅 폴백 정상. |
| 2026-08-23 12:28 | **0.9.2 설정 표면 단일화(사용자 지정)**: 채팅 명령(!zsf/EnterChat 훅)과 Saved 설정 파일 표면을 전면 은퇴 - **값의 출처는 Mod Options 메뉴 하나**, 프레임워크 부재 시 스키마 기본값 전용. 삭제: chat_commands.lua(모듈째), user_config 의 파일 IO(경로 해석·load/save·set/reset/reload)·IterateGameDirectories 캡처·initial_values 이관(이전 저장소가 없어졌으므로). 유지: user_config = 스키마+기본값+라이브 적용 엔진, mod_options_bridge(등록·adopt·세대 sync). 훅 수 단언 정정 중 **0.9.0 의 귀속 오류 발견**: 통합 테스트의 +1 훅은 채팅이 아니라 살보 투사체 피해 훅이었다(채팅 훅은 EnterChat static_find 가 통합 목에서 실패해 등록된 적 없음). 투사체 훅에 서비스 활성 가드 추가(salvo 비활성 부팅에서 등록 안 함 - run.lua 콘솔 케이스 count=0 복원, 통합 정상 부팅 count=5 정확 귀속). p2_user_config_test 재작성(기본값 부팅·스키마 형태·채택 클램프·세대 sync·스로틀 4계약). 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP BAFD32AE, Lua 121파일 - 채팅 모듈 -2). | 판정: 부팅 기본값 정상, Mod Options 페이지 표시·Apply 즉시 반영, 프레임워크 미설치 시 기본값 동작·무오류(mod_options_unavailable INFO 1회), 채팅 !zsf 무반응(은퇴 확인). |
| 2026-08-23 12:38 | **0.9.3 메뉴 UX·적용 3건(사용자 실측 반영)**: 12:30~33 세션 로그로 0.9.2 연동 실작동 확정(mod_options_registered + Apply 4회 1초 내 반영: pickup 8000->20000->기본, speed 4000/5000 live_speeds=true). '적용 안 됨' 체감의 실범 = **탑승 중 수집 반경 변경이 기존 구체를 리사이즈하지 않음**(다음 탑승부터만; 사용자가 테스트한 항목이 정확히 pickup) -> apply_user_tuning 이 ride_pickup_sphere 를 SetSphereRadius 로 즉시 리사이즈. ② 투사체 피해 훅이 매 부팅 registration_failed ERROR 스팸(BP 클래스는 첫 런처 스폰 전 미로드) -> static_find 대기 게이트(native_target ensure_boundary 계약, 프리웜 자가 재시도; 통합 목 훅 수 4로 원복 - 0.9.2 의 +1 귀속도 재정정). ③ **숫자 입력 상자 -> 프리셋 드롭다운(enum) 전면 전환**(사용자: 슬라이더 요청 -> 프레임워크 v0.1.15 에 슬라이더 타입 부재(boolean/integer/number/text/enum/keybind/section 뿐, 소스 확인) -> 차선 = 클릭 선택 enum; 타이핑 상자는 백스페이스가 메뉴를 닫는 실측 문제도 있음). 10개 숫자 항목에 5~9단 프리셋(기본값 '*' 표기, 확률은 % 라벨), enum 값 = 안정 십진 문자열, 스키마 version 2(구 숫자 저장값은 프레임워크 검증에서 기본값 폴백 - 계약 명시 동작). 채택 경로는 clamp 의 tonumber 가 문자열 그대로 소화. 테스트: 숫자 항목 전원 enum·기본값 choices 포함 계약 추가, enum 문자열 채택 검증. 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP 49BFB5F8). | 판정: 드롭다운 선택만으로 조정 가능(타이핑 0), 탑승 중 pickup 변경 즉시 체감, ERROR 스팸 소멸+첫 살보 후 missile_damage_override_applied, 무크래시. |
| 2026-08-23 12:55 | **0.9.4 수집 반경의 진짜 첫 동작 + 메뉴 5개 언어**: 사용자 정정('수집은 처음부터 적용 안 됐던 것 같다, 딱 붙어야 먹어짐')이 옳았다 - 덤프 해부로 확정: 바닐라 자동 수집 = **드롭 아이템 자신의 상호작용 트리거 x 플레이어 폰 겹침**(PalMapObjectDropItemModel:OnInteractBegin) 이라 조이/플레이어에 구체를 붙이는 접근으로는 반경이 절대 늘지 않는다. 0.7.7~0.9.3 의 수집 구체는 **소비 코드가 아예 없는 무기여 표면**이었다(0.8.4 '작동 실증'은 F-상호작용 후보 계수의 오귀속). 수리 = 능동 진공: 탑승 틱 0.5초 주기로 FindAllOf(PalMapObjectDropItem) -> 반경(설정값) 내 -> actor:GetModel() -> bAutoPickedUp 스킵 -> **model:RequestPickup(bByAutoPickup=true)**(바닐라 자동 수집의 실경로; 서버 내부 RequestPlayerId 검증이라 소유권 안전). helicopter_vacuum_pickup INFO(요청>0 시만). 구체 생성 기계는 게이트 토큰 호환 위해 잔류(무해; 은퇴는 백로그). ② 설정 메뉴 5개 언어: 스키마 i18n(ja/zh-Hans/ru) + ko(desc)/en(label) - 제목·설명·섹션3·항목11 전부(프레임워크 labels/titles/descriptions 맵). 모드 기본 번역의 일본어는 기존재 확인(PalSchema/translations/ja 실사용 일본어). 테스트: 진공 유닛(반경 내/외·bAutoPickedUp 스킵·RequestPickup(true) 검증)+라벨 4로케일 계약. 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP E72B9128). | 판정: 탑승 중 설정 반경(기본 50m)에서 드롭 빨림 체감+helicopter_vacuum_pickup 발화, 반경 변경 즉시 반영, 언어 전환 시 메뉴 번역, 다중 드롭 소굴에서 프레임 저하 무, 무크래시. |
| 2026-08-23 13:02 | **0.9.5 수집 진공 비용 재설계(사용자 부하 지적 반영)**: 0.9.4 의 FindAllOf(전역 오브젝트 배열 전수 스캔) 0.5초 주기는 실부하 요인이 맞다 - 폐기. 대체: 이미 조이에게 붙어 있는 수집 구체의 **엔진 오버랩 목록 판독**(GetOverlappingActors, 0.7.4 census 의 관용 다중 반환 판독+TArray 길이·색인 프로토콜 실증 형태 그대로) - 브로드페이즈는 엔진이 상시 유지하므로 우리 비용은 반경 안 액터 수에만 비례. 3중 상한: 1초 주기(VACUUM_INTERVAL_SECONDS) / 순회 256 / 스윕당 수집 요청 16. 드롭 판별은 모델 클래스 정본(DropItemModel; 비 맵오브젝트는 GetModel pcall 로 자연 탈락). **반경 0 = 기능 완전 끄기**(라벨 5개 언어에 0=끄기 명기) - 실측에서 문제면 사용자가 즉시 무효화 가능(기능 제거 여부는 실측 후 결정, 사용자 합의). 수집 구체가 드디어 실소비자를 얻어 존재 이유 회복. 테스트: 오버랩 기반 유닛으로 교체(드롭 모델만·bAutoPickedUp 스킵·비드롭 모델 무접촉·RequestPickup(true)). 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP 2974149B). | 판정: 탑승 수집 체감+helicopter_vacuum_pickup, 드롭 밀집 지역 프레임 저하 무(핵심), 반경 0 설정 시 완전 침묵, 무크래시. |
| 2026-08-23 13:41 | **0.9.6 수집 기능 은퇴·메뉴 한국어 폴백·ZOE Overhaul 개명(사용자 지정 3건)**: ① 수집 범위 기능 전면 삭제(사용자 판정 '안되네') - 진공·수집 구체(create/destroy_session_ride_pickup_sphere)·CONFIG.mounted_pickup_sphere_radius·옵션 항목·게이트 토큰 3종까지 원단위 제거(0.7.7부터 이어진 무기여 표면 계보 종결; 바닐라 밀착 수집은 네이티브 그대로). destroy 래퍼가 쥐고 있던 플레이어 상호작용 구체 해체는 호출부로 직접 이관. ② 메뉴가 한국어 설정을 안 따라가는 원인 = **프레임워크 v0.1.15 자체 버그**: localization.refresh 가 GetCurrentLanguage 의 FString 래퍼를 원시 tostring 으로 읽어(우리 0.8.14 함정과 동일) 이 UE4SS 빌드에선 항상 'en' - 우리 대응 = 기본 라벨을 한국어로 두고 labels 에서 ko/en 키를 의도적으로 비워 localized() 폴백이 한국어 기본 라벨로 떨어지게 함(ja/zh-Hans/ru 맵은 유지 - 프레임워크가 감지를 고치면 즉시 살아남). ③ 노출 이름 ZOE Overhaul: Info.json ModName(게임 모드 관리 UI 표시명)·Mod Options 페이지 제목·변경노트 헤더 - 내부 식별자(PackageName ZoeSupportFire·폴더·스키마 id)는 불변(설치 호환). 스키마 version 3(항목 삭제+라벨 재구성; 기존 메뉴 저장값은 기본값 폴백). 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP 41BEB9C9). 창작마당 아이템 제목은 스팀 페이지에서 사용자가 직접 수정. | 판정: 게임 모드 목록·Mod Options 페이지에 ZOE Overhaul 표시, 메뉴 항목 한국어 표시, 수집 항목 소멸, 무크래시. |
| 2026-08-23 13:44 | **0.9.7 메뉴 라벨 영어 기본(사용자 지정)**: 0.9.6 한국어 폴백의 트레이드오프(영어권 사용자도 한국어 표시)를 사용자가 기각 - 기본 라벨을 영어로 통일. ko/ja/zh-Hans/ru 4개 로케일 맵은 전부 동봉 유지 - 프레임워크 v0.1.15 언어 감지 버그(FString 원시 tostring)가 고쳐지는 즉시 언어별 표시 자동 활성. 스키마 version 3 유지(라벨은 코스메틱). 전체 스위트 PASS, 빌드·배포(INFO)·게이트 PASS(ZIP A0311C5A). | 판정: 메뉴 전 항목 영어 표시, ZOE Overhaul 제목, 수집 항목 부재, 무크래시. |
| 2026-08-23 15:45 | **0.9.8 조이 오토바이 글라이더 대체 후보**: 보유 파티에 생존 조이가 있고 싱글플레이어에서 플레이어가 낙하 중일 때 두 번째 Space/글라이더 시작을 가로채 BP_ZSFMotorcycleVisualProxy 를 플레이어에 부착한다. 원본 플레이어 폰·Shooter·무기 입력은 그대로 보존해 탑승 중 무기 사용 경로를 유지한다. 조이식 흑자색·마젠타 재질, 차체·전후륜·핸들 계층과 속도 기반 바퀴 회전/조향을 구성했다. 주행/질주 속도는 Mod Options(기본 1600/2500 cm/s), Space 재입력 하차, 수영·등반·조이 상실·월드 전환 안전 하차, **수평 속도 50 cm/s 미만이 연속 2초면 사유와 무관하게 강제 하차**, 장착 중 낙하 피해 기준점 갱신 및 공중 하차 후 착지까지 보호를 구현했다. ZSFMOTO 독립 기록과 Read-MotorcycleEvidence.ps1 판독기를 추가했고 완전 세션 판정은 훅·장착·무기 경로·낙하 보호·저속 강제 하차를 모두 요구한다. BP 컴파일/저장 PASS, 오토바이 의존 패키지 19개 cook 산출 확인(종료코드 1은 기존 미버전 헬기 원본 2개 스캔 오류뿐), UAsset 8개 검증 PASS, 전체 Lua 39개·p2 설정·p4 오토바이 모의 PASS, 소스/활성 설치 회귀 게이트 PASS. Logic PAK SHA256 45F82C5DB36AA22113F5976040B2E02F2676D64B58133F42543000F4B6E2B9E7, Workshop ZIP SHA256 032250AE3BD598817F5D6CB8650BFF27546B38F9A23044CF3F5B3C5E4C5C12BC. 최신 후보를 로컬 게임 폴더에 배포하고 이전 설치는 Archive/runtime-backups/20260823-154517-60956f3f-local-full-check-deploy 로 보존했다. 사용자 지시대로 게임과 PIE는 실행하지 않았고 모딩킷은 종료하지 않았다. | 사용자 인게임 판정 대기: 조이 보유/미보유 게이트, 공중 Space 장착, 지상 주행·바퀴 회전·조향, 탑승 사격, Space 하차, 50 cm/s 미만 연속 2초 강제 하차, 공중 하차 후 착지 피해 0, 기존 헬기·미사일·회피·보이스 회귀 없음. 테스트 후 Read-MotorcycleEvidence.ps1 -RequireCompleteSession 결과로 판정한다. |
| 2026-08-23 15:50 | **0.9.8 감시 완결·최종 재배포**: 기존 읽기 전용 PalShooterComponent:OnShootBullet 공유 관측기에 오토바이 소비자를 추가해 원본 Shooter 소유권은 건드리지 않으면서 탑승 중 플레이어의 실제 발사를 ZSFMOTO weapon_shot 으로 증명한다. 감시 판독의 완전 세션 조건을 시각 컴포넌트 3종 정상·원본 글라이더 억제·50 cm/s 이상 이동 중 바퀴 각 변화·실사격·공중 Space 하차의 착지 보호 승계·저속 2초 하차의 같은 mount_serial 쌍까지 확대했다. p4 에 실제 Shooter 소유자 필터·발사 카운터 계약을 추가했고 전체 39개+p2+p4, 소스/활성 설치 게이트 모두 PASS. Logic PAK은 불변(SHA256 45F82C5DB36AA22113F5976040B2E02F2676D64B58133F42543000F4B6E2B9E7), 최종 Workshop ZIP SHA256 6F65D6DADA2ADA37A7D9300E60D307A372B067AAF2203084460BCBC923E80763. 최신 Lua를 다시 배포했고 직전 설치는 Archive/runtime-backups/20260823-155012-82b95491-local-full-check-deploy 로 보존했다. 게임/PIE 미실행, 모딩킷 유지. | 사용자 인게임 판정 대기. 한 로그에서 (1) 공중 Space 장착→이동·사격→공중 Space 하차·착지, (2) 재장착→50 cm/s 미만 2초 강제 하차를 수행하면 Read-MotorcycleEvidence.ps1 -RequireCompleteSession 이 전 계약을 판정한다. |
| 2026-08-23 20:33 | **0.9.9 실제 글라이더 경계 수리·일반 글라이더 전용 게이트**: 사용자 실게임 판정은 조이 보유 상태에서도 일반 글라이더가 그대로 전개되어 FAIL. 같은 세션의 UE4SS 로그는 PalGliderComponent:CanGliding/StartGliding 및 PalPlayerController:OnJump 훅 등록(13~18)과 `eligible=true/ready`까지 증명했지만 `glider_boundary`·`mount_rejected`·`mounted`가 모두 0건이어서, 최신 플레이어가 실제로 실행하는 `/Game/Pal/Blueprint/Component/Glider/BP_GliderComponent_C:OnStartGliding` BP 오버라이드가 기존 네이티브 경계를 우회한 것이 직접 원인으로 확정됐다. 해당 BP를 읽어 들인 뒤 **script pre-hook**을 추가했고(현 UE4SS에서 BP post-hook은 발화하지 않는 기존 실측 반영), 다음 게임 스레드 경계에서 원본 글라이더를 취소·숨긴다. `CanGliding`을 강제로 true로 바꾸던 경로는 제거해 바닐라 판정을 보존했다. 장착 계약은 `PalGliderComponent:IsEquipGlider()==true`이면서 `player.PalJetpackGlider:IsEquipJetpackGlider()==false`일 때만 통과하며, 일반 글라이더 없음·윙팩 장착·장비 상태 판독 실패는 전부 fail-closed로 원본 동작을 건드리지 않는다. 감시에는 BP 경계·일반 글라이더·윙팩·현재 글라이더 이름을 추가했고 판독기의 실시간 공유 읽기, 숫자형 50/2000 비교, 무기 발사 집계 출력 오류도 수정했다. p4에서 실제 BP 훅 경로·일반 글라이더 장착 성공·미장착/윙팩 거부 및 원본 취소 0회·기존 바퀴/저속/Space/낙하 보호/사격 계약 PASS, 전체 소스 및 활성 설치 회귀 게이트 PASS. Logic PAK SHA256 `45F82C5DB36AA22113F5976040B2E02F2676D64B58133F42543000F4B6E2B9E7`, Native PAK SHA256 `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`, Workshop ZIP SHA256 `A100DD52C05DAEF2176D5ACBFF6BAE4808193636A0078C0EED78AAE6F603B7FB`. INFO 감시로 배포했고 직전 설치는 `Archive/runtime-backups/20260823-203303-86e73daf-local-full-check-deploy`에 보존했다. 게임/PIE는 실행하지 않았고 UnrealEditor는 계속 유지했다. | 사용자 재판정: (1) 일반 글라이더 장착+조이 보유에서 공중 Space가 오토바이로 교체, (2) 글라이더 미장착은 효과 없음, (3) 윙팩 장착은 윙팩 그대로, 이후 주행·사격·Space/저속 하차·낙하 피해 0. 새 로그에는 `bp_on_start_gliding=true`, `glider_boundary source=bp_on_start_gliding ordinary_glider=true wingpack=false`, `mounted`가 순서대로 있어야 한다. |
| 2026-08-23 20:39 | **0.9.10 싱글플레이 판별 FString 수리(0.9.9 사용자 FAIL 직접 귀속)**: 새 사용자 세션에서 BP script 훅은 정상 등록·발화했고 `ordinary_glider=true`, `wingpack=false`, `equipment_reason=ordinary_glider_equipped`가 3회 확인됐다. 모든 시도가 정확히 `mount_rejected reason=singleplayer_only_unknown`에서 끝났으므로 시각 자산·장비 게이트 이전 문제가 아니라 마지막 네트워크 모드 안전 게이트가 직접 차단점이었다. 오브젝트 덤프의 `/Script/Pal.PalUtility:GetNetMode:ReturnValue`는 `StrProperty(FString)`이며, 이 UE4SS 빌드에서 원시 `tostring`은 내용이 아니라 `FString:<주소>`를 돌려준다. 판독을 `unwrap -> ToString -> tostring`으로 바꿔 실제 `Standalone`을 수용하고 `Client/Server`는 계속 거부한다. 장비 확인 뒤의 낙하·네트워크·시각 자산 거부도 동일 equipment probe를 유지하도록 보강해 다음 로그가 판정 근거를 잃지 않게 했다. p4는 실런타임과 같은 ToString 전용 FString 모의에서 Standalone 장착 PASS, Client 거부·원본 글라이더 취소 0회 PASS, 기존 일반 글라이더/윙팩·바퀴·저속·Space·낙하 보호·사격 계약 PASS. 소스/활성 설치 회귀 게이트 PASS. Workshop ZIP SHA256 `4659264F1D5D6D6B455DD9D10D19353F134695EE4B97622FE9DE1861CB57F73D`, 서비스 Lua SHA256 `F4EEF610B0243F0979762531ED9BDED72465DFDC6AFEAC72E170DA9622495585`; INFO 감시로 재배포했고 직전 설치는 `Archive/runtime-backups/20260823-203942-1b6c1bdd-local-full-check-deploy`에 보존했다. 게임/PIE 미실행, UnrealEditor 유지. | 사용자 재판정: 일반 글라이더+조이 상태에서 한 번만 공중 Space. 성공 시 같은 경계 뒤 `mounted net_mode=standalone`과 `stock_glider_suppressed`가 즉시 남아야 한다. 실패해도 새 `mount_rejected`의 정확한 다음 사유를 그대로 판독한다. |
| 2026-08-23 20:53 | **0.9.11 BP 글라이더 훅 재진입 정지 수리·장착 파이프라인 감시**: 사용자 실게임 순서는 조이 미소환 상태에서 일반 글라이더 정상 → 조이 소환 → 점프 중 두 번째 Space였고, 그 순간 게임이 무응답이 됐다. 종료된 세션의 UE4SS 기록은 20:45:05.220 `glider_boundary source=bp_on_start_gliding ordinary_glider=true wingpack=false equipment_reason=ordinary_glider_equipped`에서 정확히 종단하며 그 뒤 `mount_rejected`·`mount_failed`·`visual_components`·`mounted`가 모두 0건이다. 따라서 정지 범위는 조이 소환이 아니라 **BP `OnStartGliding` script pre-hook 안에서 동기 실행하던 `mount()` 파이프라인**으로 귀속됐다(당시 단계 감시가 없어 `IsDead`/네트워크/자산 로드/actor spawn 중 개별 한 호출까지는 단정하지 않음). 수리는 훅에서 장착을 직접 실행하지 않고 `zsf_motorcycle_deferred_mount` 1ms one-shot만 남겨, 조이 생존·헬기 세션·낙하·네트워크·시각 클래스·actor spawn·이동/낙하보호 설정 전부를 훅 반환 뒤 게임 스레드 경계에서 수행한다. 중복 훅은 `schedule_unique`로 병합하고 파티 컨텍스트 변경·조이 상실·clear/dismount는 미실행 예약을 취소한다. 성공 뒤에만 원본 글라이더 취소를 별도 예약하므로 글라이더 미장착·윙팩·조이 미소환·멀티플레이 거부는 원본 동작을 건드리지 않는다. `mount_deferred`, `mount_deferred_dispatch`, `mount_deferred_probe`와 `eligibility_begin`부터 `mount_complete`까지 단계별 `mount_stage`를 추가했고, 실제 AsyncRegistry의 성공값이 boolean이 아니라 native handle인 계약도 모의·감시에 반영했다. 판독기는 최신 경계 뒤 상태를 `MOTORCYCLE_EVIDENCE PIPELINE` 한 줄로 분류하며 기존 실패 로그도 `stopped_inside_glider_hook_before_defer`로 재현했다. p4는 훅 직후 상태 ABSENT·visual 0·지연 콜백 뒤 장착·성공 뒤에만 글라이더 억제, 미장착/윙팩/Client 거부, lifecycle 예약 취소, 기존 바퀴·사격·저속 2초·Space·낙하 무피해 계약 PASS. 소스/활성 설치 회귀 게이트 PASS. 서비스 Lua SHA256 `A606615EF8D5923701A9FFD2D63177A2FA6D6F6468A9CDB6AA4379A81CB1697D`, Workshop ZIP SHA256 `2C9EBCAE4EC015D70DF2F6CE91E28D0FD5B99D11FA2D247F6C15EF1C1053A723`; Logic/Native PAK은 각각 `45F82C5DB36AA22113F5976040B2E02F2676D64B58133F42543000F4B6E2B9E7` / `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`로 불변. INFO 감시로 활성 설치했고 직전 설치는 `Archive/runtime-backups/20260823-205455-84a91da4-local-full-check-deploy`에 보존했다. 사용자 지시대로 게임/PIE는 실행하지 않았고 UnrealEditor PID 16320은 유지했다. | 사용자 재판정: 일반 글라이더 장착+조이 소환 후 점프 중 두 번째 Space 1회. 새 기록은 `glider_boundary → mount_deferred accepted=true → mount_deferred_dispatch → mount_stage ... → mounted` 순서여야 한다. 다시 정지하거나 거부돼도 `Read-MotorcycleEvidence.ps1`의 PIPELINE 및 마지막 stage/reason만으로 다음 차단점을 판정한다. 이후 주행·바퀴·사격·Space/저속 하차·착지 피해 0을 확인한다. |
| 2026-08-23 21:10 | **0.9.12 재소환 재탑승 크래시·Space 하차 수리**: 사용자 실게임에서 첫 오토바이 장착은 성공했지만 Space 하차가 되지 않아 조이 소환해제로 강제 종료했고, 재소환 뒤 다시 장착할 때 게임이 크래시했다. 종료 세션은 mount serial 1·2의 정상 장착과 `party_context_cleared` 하차(`movement_restored=true`, `visual_destroyed=true`)를 기록한 뒤, 재소환 후 세 번째 시도에서 `visual_class_begin`을 마지막으로 끝났다. CrashContext는 GameThread의 UE4SS 프레임에서 `EXCEPTION_ACCESS_VIOLATION reading 0xffffffffffffffff`였으므로 이전 actor와 함께 수명이 끝난 `visual_class` UObject wrapper를 `ensure_visual_class()`의 캐시 fast-path에서 `IsValid`로 다시 역참조한 결함으로 귀속했다. 수리는 시각 클래스를 장착 세션 사이에 캐시하지 않고 매 장착마다 정본 object path로 새 wrapper를 획득하며, actor 파괴·파티/플레이어 컨텍스트 변경에서 참조를 먼저 폐기한다. `visual_class_lookup_begin/complete` 및 load 단계를 추가해 같은 계열 실패를 정확히 판독한다. Space는 최신 플레이어 경로에서 `PalPlayerController:OnJump`가 한 번도 발화하지 않은 로그를 반영해, 기존 헬기에서 검증된 `IsInputKeyDown(FKey SpaceBar)`를 50ms 장착 틱에서 상승 에지로 직접 읽는다. 장착을 만든 첫 Space는 반드시 한 번 놓아야 다시 눌렀을 때만 하차하며 `space_dismount_input source=controller_poll`로 증명한다; 기존 점프 훅은 보조 경로로 유지한다. 판독기에 `space_controller_poll_observed`를 완전 세션 필수 계약으로 추가했다. p4는 낡은 wrapper를 건드리면 즉시 실패하는 poison 모의, **장착→조이 소환해제→재소환→재장착**, Space 유지/해제/재입력, 일반 글라이더·윙팩 게이트, 저속 2초 하차, 바퀴, 무기, 낙하 무피해 전부 PASS. 소스·활성 설치 릴리스 게이트 PASS. 서비스 Lua는 source/stage/Win64Mods/NativeMods 모두 SHA256 `92DB037C89CA0F62B7C3AF63EBF16B55DA167A6C1E0F86876020147F79125648`, Workshop ZIP SHA256 `E4083D1B42A2B684ABA96C7885286E9C286F1B5B47C43ACA3BA280EAFE3FC282`; Logic/Native PAK은 각각 `45F82C5DB36AA22113F5976040B2E02F2676D64B58133F42543000F4B6E2B9E7` / `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`로 불변. INFO 감시 활성 설치, 직전 설치는 `Archive/runtime-backups/20260823-210933-015ed515-local-full-check-deploy`에 보존했다. 사용자 지시대로 게임/PIE는 실행하지 않았고 UnrealEditor PID 16320은 계속 유지했다. | 사용자 재판정: (1) 오토바이 장착 뒤 첫 Space를 놓고 다시 Space → 즉시 하차, (2) 재장착→조이 소환해제→재소환→다시 장착하여 무크래시, (3) 공중 하차·착지 피해 0. 새 로그에는 `space_dismount_input source=controller_poll` 뒤 `dismounted reason=spacebar`, 재장착마다 `visual_class_lookup_begin → visual_class_lookup_complete visual_class_valid=true → mounted`가 있어야 한다. |
