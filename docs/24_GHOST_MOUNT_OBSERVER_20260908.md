# 빛초롱 탑승 시 파티 관찰 지연 수정

## 확인한 원인과 변경

사용자가 일반 월드 시험을 명시적으로 허용한 뒤 `Palpagos Islands`의 빛초롱
(GhostAnglerfish, 68레벨)을 직접 소환·탑승했다. Steam 오프라인, 싱글플레이,
조이는 회수 상태, 파티 구성은 그대로였다. 모든 입력은 게임 창을 확인한 뒤
실행했고, 세이브 파일을 직접 읽거나 편집하지 않았다.

탑승 시 원래 플레이어 폰의 `GetController`가 유효 객체를 반환하지 않았다.
기존 관찰자는 이를 불확실한 관찰로 격리하고 trainer 캐시를 폐기했으므로,
다음 시도마다 `FindFirstOf(PalPlayerCharacter)`가 전체 UObject를 재검색했다.
10회 실패 후 10초 재시도는 빈도만 줄였고 검색 한 번의 큰 비용은 남았다.

`zoe_observer.lua`의 정상 `GetController` 경로는 그대로 유지했다. 실패할 때만
GameplayStatics에서 현재 로컬 조종자를 찾고, `IsLocalController == true`,
`GetRiderCharacter`와 trainer의 주소 일치, 양쪽 World 주소 일치를 모두 확인한다.
새 조종자·탑승자·월드 참조는 지연 콜백 사이에 보관하지 않는다. 판별 실패 시
기존 격리, 캐시 폐기, 제한된 재시도와 맵 전환 차단을 유지한다.

CONTROL 500ms, roster OFF, 실패 10초 재시도 설정은 변경하지 않았다.
헬기 코드, DLL, PAK, Schema, 전투 설정도 이번 변경 대상이 아니다.

## 실게임 비교

프로파일러 ON, WARN, 15초 집계, GC 추가 프로브 OFF, RuntimeInspector OFF.
다른 설치 모드는 유지했다. 시간은 프로파일러의 Lua 콜백 작업시간이며
엔진/GPU 프레임 시간이 아니다.

| 구간 | 관찰 횟수 | 호출 가중평균 | 최대 |
| --- | ---: | ---: | ---: |
| 수정 전 탑승, PID8272 serial31–56 | 43 | 30.093ms | 35ms |
| 수정 전 하차, PID8272 serial58–72 | 450 | 0.616ms | 4ms |
| 수정 후 탑승, PID8684 serial13–19 | 209 | 2.215ms | 5ms |
| 수정 후 하차, PID8684 serial24–32 | 270 | 0.581ms | 4ms |
| 수정 후 재탑승, PID8684 serial35–42 | 240 | 2.246ms | 5ms |

수정 후 해당209회 모두 `party_controller_local_rider` 성공 집계와 일치했다.
관찰 실패 경고와 fallback 실패 집계는 없었다. 정착된 정상 관찰은 약500ms로
복귀하므로 총 작업량은 이 구간 기준 2.975→4.371ms/초다. 따라서 총 CPU 사용량
감소나 FPS 증가로 표현하지 않는다. 확인한 개선은 반복되던 큰 단일 콜백 지연의
제거다. 짧은 W/S 이동 후 하차에서도 체력5412/5412와 정상 UI를 확인했다.

동일800×540 영역을30Hz로30초씩 표본 추출한 화면 비교는 다음과 같다.
이 지표는 같은 화면이 반복된 정도이며 FPS 측정이 아니다.

| 구간 | 표본 | 동일 화면 반복 | 실제 시간 기준 최장 반복 | 100ms 초과 반복 |
| --- | ---: | ---: | ---: | ---: |
| 수정 전 탑승 | 900 | 19 | 62.033ms | 0 |
| 수정 후 첫 탑승 | 900 | 21 | 67.976ms | 0 |
| 수정 후 하차 | 900 | 20 | 62.046ms | 0 |
| 수정 후 재탑승 | 900 | 18 | 67.876ms | 0 |

화면 표본 자체의 뚜렷한 개선은 입증하지 못했다. 재실행 사이의 시간대·카메라·
메모리 상태도 달라 전체 렌더링 비용을 엄밀히 비교한 시험은 아니다. 다른 팰,
원격 멀티플레이, 사망·리스폰 중 승하차, 모든 체감 끊김의 해소는 실게임 미검증이다.

## 검사와 증거

- 106 Lua 구문, 56 독립 테스트, 통합 테스트, 전역 린트 통과.
- 새 회귀 검사는 탑승40회 전역 trainer 재검색 추가0, 하차 fallback 조회0,
  초기2표본, 재탑승, 새 wrapper 주소 비교, 맵 전환 뒤 이전 객체 접근0을 확인한다.
  로컬 판정·탑승자·월드 등24종의 실패에서도 격리와 캐시 폐기를 유지한다.
- 후보1/2의 cached PlayerState 경로는 실제 탑승에서 실패했다.
  단계 계측이 `cached_state:verification_failed`를 확인했으므로 최종 소스와
  테스트에서 해당 경로를 제거했다. 자동 검사 통과만으로 출하하지 않았다.
- 증거 폴더: `Build/GhostMountLive-20260908/NormalWorld/`, `FrameCadence/`.
  `control-final.log`, `candidate3-mounted1.log`, `candidate3-dismounted1.log`,
  `candidate3-stability.log`, `observer-candidate3-install.json` 참조.
- 운영 관찰자 SHA256:
  `912EFAB5ED37A84700B1596FF2D753C93FF23DDE3FD756FF2439E866CA884B33`.
  로컬 세 설치의 해당 파일만 교체했다. main의 성능 기록 ON 설정은 유지했다.

최종 실행은 승하차2회와 짧은 이동 뒤 빛초롱을 회수하고, 제목 화면 복귀 후
게임을 정상 종료했다. 전체 실행 로그의 조종자 실패·fallback 실패·ZSF ERROR·
Fatal/AV는 모두0이다. 설치 파일의 기존 헬기·전투 회귀 검사도 통과했다.

배포 후보는 `Build/GhostMountLive-20260908/FinalPackage/`에 보관했다.
이전 최종 패키지와 비교해 관찰자 한 파일만 달라졌고 source-stage Lua36,
각 설치 payload56이 일치한다(main profiler ON 예외). stage36 린트 및 진단
on/off 독립 부팅을 통과했다. ZIP SHA256은
`7F5A627D8C0480288ED319E88AD2F17CEEB9976E4EBA8EAADC9118BFF29B8B63`.
원격 Workshop 게시나 컴퓨터 종료는 하지 않았다.
