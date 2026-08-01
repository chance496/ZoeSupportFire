ZoeSupportFire 0.2.6 - P0 기반 버전

이 소스 트리는 현재 P0(로드 가능하고 관찰 가능한 기반)만 구현합니다.

현재 동작
- 버전이 지정된 단일 런타임 루트: ZoeSupportFireRuntimeV1
- 구조화된 ZSF 로그와 기능(capability) 점검
- 중앙 지연 작업/훅 등록부와 멱등 teardown
- 파티의 Zoe(GrassBoss) 핸들 및 배치 actor 주소 읽기 전용 관찰
- 등록/해제 API가 모두 있을 때만 진단 명령 등록:
  zsf.status, zsf.reset, zsf.dumpcaps
- UE4SS 명령 파서는 공백에서만 명령 이름을 분리하므로 점(.)을 지원합니다.
  같은 기능의 별칭 zsf_status, zsf_reset, zsf_dumpcaps도 함께 등록합니다.
- 현재 확인한 공식 UE4SS 소스에는 해제 API가 없으므로 해당 빌드에서는 명령을
  등록하지 않고 diagnostic_commands_unavailable 로그를 남깁니다.

P0에서 의도적으로 비활성화된 기능
- 무기 생성/교체/발사/재장전
- 전투 대상 선정과 자동 부활
- actor 생성, 헬리콥터, 탑승, 입력, 카메라
- 플레이어 숨김, 이동 모드, 충돌 변경

주의
- 이 버전은 mock 테스트 결과만으로 게임 내 PASS를 주장하지 않습니다.
- 원형 0.2.6 코드는 Archive/0.2.6-prototype/에 SHA-256 manifest와 함께 보존됩니다.
- Paks와 PalSchema는 P0에서 변경하지 않았습니다.

Lua 5.4 검사 실행
- Tools\Test-P0.ps1에 -LuaCompiler 및 -LuaInterpreter 절대 경로를 전달하거나,
  ZSF_LUA54_LUAC 및 ZSF_LUA54_LUA 환경 변수를 지정할 수 있습니다.
- 도구가 없거나 Lua 5.4가 아니면 검사를 건너뛰지 않고 실행 방법이 포함된 오류로
  종료합니다.
- Tools\Test-Release.ps1은 기본적으로 소스 투영을 검사하며 Scripts\tests를 배포 제외로
  취급합니다. 실제 스테이징 폴더는 -ReleaseRoot 경로로 다시 검사해야 하며, tests,
  Tools, Archive 같은 개발 전용 파일이 들어 있으면 실패합니다.
