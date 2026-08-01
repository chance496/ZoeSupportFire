ZoeSupportFire 0.2.6 - P1C0 네이티브 트리거 소유권 감사 후보 (실게임 검증 전)

현재 범위
- P0 로딩·수명주기 기반, P1A 안전 타깃 관찰, P1B 정확한 돌격소총 준비는 실게임 검증까지 완료되었습니다.
- P1C0는 조이의 기존 네이티브 AI가 호출하는 트리거·탄환 경로와 발사 중단 상태를 관찰만 합니다.
- 런타임 계약은 runtime_mode=P1C0_TRIGGER_OWNERSHIP_AUDIT, gameplay_scope=OBSERVATION_ONLY입니다.
- P1B에서 실게임으로 확인한 기존 돌격소총만 ADOPTED_EXISTING으로 채택합니다. P1C0 정책은 ADOPT_EXISTING_ONLY이며 생성·교체·장착을 요청하지 않습니다.
- 관찰 후보는 PullTrigger, ReleaseTrigger, SetShootingHold, OnShootBullet, ShootOneBullet의 정확한 반영 UFunction 경로입니다.
- 실제 에피소드는 확인된 조이 shooter/weapon 주소, P1A ALLOW 타깃, 네이티브 트리거 진입, countable shot 경로가 모두 대응할 때만 시작합니다.
- 중단은 같은 shooter의 bIsShooting, bIsRequestPullTrigger, bIsHoldTrigger, bIsShootingHold가 모두 strict false인 표본 2회를 연속 확인해야 확정합니다.
- 필요한 실게임 증거는 살아 있던 타깃의 사망 중단 1회와, 살아 있는 두 번째 타깃을 둔 조이 회수 중단 1회입니다.
- 정확한 훅 또는 발사 횟수 경로가 없거나 증거가 모순되면 우회 제어를 추가하지 않고 UNKNOWN/BOUNDARY로 종료합니다.

반드시 비활성인 기능
- Lua의 PullTrigger, ReleaseTrigger, SetShootingHold 호출
- 조준, 발사, 재장전, 네이티브 AI 억제
- 네이티브 타깃·공격·이동 쓰기
- 무기 생성·교체·장착
- 자동 부활
- 헬리콥터 호출·생성·지원
- 탑승, 입력, 카메라 전환
- 플레이어/조이 숨김, 이동 모드, 충돌 변경
- Pak 및 PalSchema 변경

진단 상태
- combat_observation_enabled=true
- combat_control_enabled=false
- trigger_audit_enabled=true
- weapon_preparation_enabled=true
- weapon_preparation_policy=ADOPT_EXISTING_ONLY
- weapon_generation_enabled=false
- weapon_equip_enabled=false
- weapon_fire_enabled=false
- aim_control_enabled=false
- reload_control_enabled=false
- movement_control_enabled=false
- native_ai_suppression_enabled=false
- gameplay_enabled=false
- gameplay_scope=OBSERVATION_ONLY
- approved_weapon_mutation_count=0 이어야 합니다.
- unexpected_gameplay_mutation_count=0 이어야 합니다.

콘솔 명령
- 정식 이름: zsf.status, zsf.reset, zsf.dumpcaps
- 별칭: zsf_status, zsf_reset, zsf_dumpcaps
- 등록과 해제 API가 모두 있을 때만 안전하게 등록됩니다.
- 현재 확인된 UE4SS 빌드처럼 해제 API가 없으면 명령이 나타나지 않는 것이 정상입니다.

로컬 검사
- Lua 5.4 경로를 직접 전달:
  Tools\Test-P1C0.ps1 -LuaCompiler <luac.exe> -LuaInterpreter <lua.exe>
- 또는 환경 변수 사용:
  ZSF_LUA54_LUAC, ZSF_LUA54_LUA
- Lua 5.4 도구가 없거나 버전이 다르면 검사를 건너뛰지 않고 실행 방법이 포함된 오류로 종료합니다.
- P1C0 검사는 P0·P1A·P1B 회귀, P1C0 Mock, 모든 Lua 5.4 구문, 단일 전역 루트, protected-call 소유권, gameplay mutation 부재, PowerShell 문법, 로그 판정기 PASS/FAIL/UNKNOWN 고정 샘플, 릴리스 무결성을 확인합니다.
- 실게임 로그 판정:
  Tools\Test-P1C0-TriggerLog.ps1 -LogPath <UE4SS.log> -SequenceStatus PERFORMED -ManualGameplayObservation PASS

주의
- Mock PASS는 실게임 PASS가 아닙니다. 현재 P1C0 실게임 상태는 UNKNOWN입니다.
- P1C0는 네이티브 AI의 평소 발사를 관찰하는 감사 단계이며 Lua가 추가 사격을 만들면 실패입니다.
- 중립 팰 5초 관찰, 타깃 사망 중단, 살아 있는 타깃에서의 조이 회수 중단, 재소환과 빠른 이동/정상 종료를 한 번의 전체 로그로 보존해야 합니다.
- P1B의 ADOPTED_EXISTING 경로는 실게임 검증 완료입니다. EQUIPPED_EXISTING과 GENERATED_AND_EQUIPPED는 Mock 검증만 되었고 P1C0에서는 정책상 실행되지 않습니다.
- 실제 전투에서 정확한 훅이나 네이티브 타깃 후보가 나오지 않으면 강제 발사, 세계 검색, 강제 타깃 쓰기로 우회하지 않습니다.
- P1C1, P1C2, 다른 무기, 헬리콥터 기능은 시작하지 않았습니다.
- 원형 0.2.6은 Archive\0.2.6-prototype\ 아래 SHA-256 manifest와 함께 보존됩니다.
