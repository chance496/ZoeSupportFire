ZoeSupportFire 0.2.6 - P1A 관찰 전용 빌드 (실게임 검증 완료)

현재 범위
- P0 로딩·수명주기 기반은 실게임 검증까지 완료되었습니다.
- P1A는 게임이 이미 보유한 전투 타깃 증거를 읽고 ALLOW, DENY, UNKNOWN으로 판정만 합니다.
- 타깃 우선순위는 플레이어, 현재 활성 파티 팰, 조이의 네이티브 액션 순서입니다.
- 아군·중립·죽음·비활성·판정 불명·주소 변경 타깃은 선택하지 않습니다.
- 각 소스의 current/top/controller route를 모두 읽은 뒤 안정된 주소만 후보로 합칩니다.
- 주소 없는 placeholder는 후보나 안전 판정으로 보내지 않고 DEBUG route 진단으로만 남깁니다.
- 선택된 타깃은 주소, presence epoch, 세대 토큰으로만 추적하며 UObject를 다음 틱까지 보관하지 않습니다.
- 현재 선택이 이번 틱의 네이티브 증거에 계속 있고 ALLOW이면 route 우선순위가 바뀌어도 유지합니다. 증거가 사라지면 유예 없이 즉시 해제합니다.

반드시 비활성인 기능
- 무기 생성, 교체, 조준, 발사, 트리거 해제, 재장전
- 네이티브 AI 공격·이동 명령
- 자동 부활
- 헬리콥터 호출·생성·지원
- 탑승, 입력, 카메라 전환
- 플레이어/조이 숨김, 이동 모드, 충돌 변경
- Pak 및 PalSchema 변경

진단 상태
- combat_observation_enabled=true
- combat_control_enabled=false
- weapon_control_enabled=false
- automatic_revive_enabled=false
- helicopter_enabled=false
- mounting_enabled=false
- gameplay_mutation_count=0

콘솔 명령
- 정식 이름: zsf.status, zsf.reset, zsf.dumpcaps
- 별칭: zsf_status, zsf_reset, zsf_dumpcaps
- 등록과 해제 API가 모두 있을 때만 안전하게 등록됩니다.
- 현재 확인된 UE4SS 빌드처럼 해제 API가 없으면 명령이 나타나지 않는 것이 정상입니다.

로컬 검사
- Lua 5.4 경로를 직접 전달:
  Tools\Test-P1A.ps1 -LuaCompiler <luac.exe> -LuaInterpreter <lua.exe>
- 또는 환경 변수 사용:
  ZSF_LUA54_LUAC, ZSF_LUA54_LUA
- Lua 5.4 도구가 없거나 버전이 다르면 검사를 건너뛰지 않고 실행 방법이 포함된 오류로 종료합니다.
- P1A 검사는 P0 회귀, 동시 실행 격리, P1A Mock, route/presence fixture, 금지 API, PowerShell 문법, 릴리스 구성을 함께 확인합니다.

주의
- Mock PASS는 실게임 PASS가 아닙니다.
- 첫 P1A 실게임에서 발견된 change-only 진단 결함은 P1A.1에서 수정했습니다.
- P1A.1은 전체 UE4SS 로그, 수행된 수동 안전 관찰, 시간순 에피소드 검사, 배포·보호 파일 해시 검증을 모두 통과해 종료되었습니다.
- 같은 주소의 급속 재선택은 0건이었고, 살아 있는 타깃 회수 경계는 `zoe_not_deployed`로 확인되었습니다.
- P1B 무기 생성·부착과 P1C 발사는 아직 시작하지 않았습니다.
- 실제 전투에서 네이티브 타깃 후보가 나오지 않으면 세계 검색이나 강제 타깃 쓰기로 우회하지 않습니다.
- 원형 0.2.6은 Archive\0.2.6-prototype\ 아래 SHA-256 manifest와 함께 보존됩니다.
