# 약 2초 간격 순간 끊김 후속 비교 — 2026-09-09

사용자는 탑승 중 약 2초마다 아주 짧은 끊김이 남는다고 보고했다. 직전
Zoe 패치가 FPS나 전체 끊김을 해결했다는 판정으로 확대하지 않고 새 로그를
분석했다. 근거 폴더는 `Build/MountedCompatibility-20260909/User2Second-0802/`다.

## 최신 사용자 실행

- PID30276, 07:59:45 시작, 로그 마지막08:02:17. 원본 `UE4SS-user.log`
  SHA256 `1C3089F78EB919BB9B9B7E29D6150CCFD5FD11A60CCE190C1DAA0135F0D2B858`.
- 안정된 일반 탑승 serial6–8의 local rider/party 관찰은90회, 평균2.3111ms,
  최대5ms. 파티 관찰은500ms 간격이며 이 구간에 전역 trainer 검색 tally는 없다.
  따라서 예전의 지속적인 전역 파티 재검색이 재발했다고 판정하지 않는다.
- 전환 창의 party 최대69/102ms는 실제 측정된 지연이다. 안정 창 평균으로 이
  지연이나 계측 밖 순간 끊김을 배제하지 않는다. 15초 집계로 프레임과2초 주기를
  시간상 대응시킬 수 없다. 상세는 `user-log-analysis.json`에 보관했다.
- 이번 로그의 릴리 모드도 활성 상태다. 일반 월드 입장 뒤 `NO_PARTY_LILY`가
  기록되었으며, 릴리 무기 서비스의 시작과 2000ms 반복 예약이 유지되는 코드다.

## 2초와 일치하는 불필요 검색

현행 소스와 실제 설치본의
`LilyOverhaul/Scripts/lo/dev/spear_weapon_swap.lua`는 조사 시작 시 해시가
`953D706888A05B6355ADAD4AF013FFBCC56296DAD9D816A222894EAF08083D88`로 같았다.

이 서비스는 매2000ms `probe_pak_override()`와 `probe_anime_map()`을 호출한
다음에야 파티 릴리의 배치 여부를 검사했다. 두 진단 함수는 각각 `FindAllOf`로
ForestBoss를 찾고, 찾지 못하면 완료 표시를 하지 않아 다음 틱에도 다시 검색한다.
따라서 릴리가 없는 일반 월드에서도2초마다 전체 객체 검색2회가 반복될 수 있다.
이 작업은 조이 profiler의 범위 밖이다. 주기가 일치하는 구체적인 후보이나
해당 검색과 실제 화면 끊김을 동시 계측한 결과는 아니다.

최소 수정은 두 진단 호출을 기존 파티 액터 확인과 미배치 조기 반환 뒤로
이동하는 것이다. 기존2초 예약, 미배치 시 dash/slam/combo 정리, 소환 이벤트의
100ms wake, 배치된 릴리의 무기·전투 동작은 그대로 유지한다. 새 객체 캐시나
다른 스케줄러를 추가하지 않는다.

수정 전 새 회귀 검사에서60초/30틱의 전체 검색 횟수가60회여서 실패했다.
수정 뒤 같은 검사에서 NO_PARTY_LILY와 PARTY_LILY_RECALLED 각각0회였다.
월드에 별도 교회 NPC가 있어도 미배치 진단을 실행하지 않고, 뒤이어 실제
파티 릴리를 소환하면 두 진단과 창 외형 적용이 다시 수행되는 것을 검사했다.
이는 Lua 모의 실행 결과이며 실게임 개선 수치로 환산하지 않는다.

## 비교 설정

조이의 두 로컬 설치에서 `performance_profiler_enabled`를OFF로 복원했다.
소스와 최종 패키지는 원래OFF이며, 두 설치 payload57파일이 이제 예외 없이
최종 stage와 일치한다. 네이티브 glider guard가 실행 중 만든 별도 로그는
payload 비교에서 구분하여 보존했다. WARN 로그와 Inspector OFF는 유지한다.
설정·파일 확인은 `profiler-off-receipt.json`에 기록했다.

다음 사용자 테스트에서는 같은 일반 탈것과 비슷한 이동 경로에서 약2초 간격
끊김이 줄었는지 확인한다. profiler OFF와 불필요 Lily 검색 제거를 함께 적용한
비교이므로, 체감이 개선되어도 두 변경의 기여도를 각각 수치로 분리하지 않는다.

## 최종 적용 및 검증

08:10에 Lily 소스의 수정 파일 한 개를 실제 활성
`Mods/NativeMods/UE4SS/Mods/LilyOverhaul/Scripts/lo/dev/spear_weapon_swap.lua`에
복사하고 SHA256 `F4FA59E9DD5017567CEFFECF00DB118BD5D640B0B70FA18AAEEAACCF3B6774CB`
일치를 확인했다. 원본은 `spear_weapon_swap-before.lua`, 설치 영수증은
`lily-idle-deploy-receipt.json`에 보관했다. Lily PAK·설정과 Zoe 기능 코드는
변경하지 않았다. 조이 성능 기록은OFF, 게임도OFF다.

Lily의 `Tools/Run-Tests.ps1` 전체 통과: Lua32개 구문/전역쓰기,
테스트 묶음11개, core48개, 맵/재시작100회, combo63개 assertion.
기존 소스를 새 테스트에 주입한 실패 증거와 최종 성공은 각각
`lily-idle-before-regression.log`, `lily-idle-regression.log`에 보관했다.
파티 주소 nil/unknown, 배치 상태이나 실제 액터를 일시적으로 찾지 못하는
경우에도 진단 검색이 추가되지 않는 회귀 검사를 포함한다.

별도 읽기 검토에서 acquire_forestboss는 일반 월드에서5초 월드 확인 뒤
반환하며, spear_funnels도 미배치 시 전역검색 전에 반환함을 확인했다.
모든 다른 모드의 순간 부하가 없다고 판정한 것은 아니다. 이 패치 적용 뒤
실게임 체감 비교는 아직 수행하지 않았다.
