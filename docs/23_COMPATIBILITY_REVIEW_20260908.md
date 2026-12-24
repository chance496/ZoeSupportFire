# 모드 공존 보완과 빛초롱 끊김 조사 — 2026-09-08

## 이번 변경의 원칙

공유 상태는 우리 모드가 실제로 바꾼 경우에만 복원하고, 그 사이 다른 값으로
바뀌었다면 새 값을 보존한다. 외부 기능이 인계받은 객체는 우리 쪽 참조만 해제한다.
공존 변경은 전투·헬기·보이스 운영 Lua 4개 파일에 한정했다. 추가로 실제 사용자
로그에서 확인한 파티 조회 실패에 대응하여 runtime의 재예약 조건 한 곳을 보강했다.

| 경로 | 확인한 충돌 | 변경 |
| --- | --- | --- |
| 미사일 보호 획득 | 선행 `IsIgnoreDamageRolling=true`를 현재 헬기 리스가 없다는 이유로 고아 취급하고 나중에 false로 바꿈 | 직접 바꾸지 않은 true는 소유하지 않음 |
| 회피 실패 진단 | 구르기 실패가 선행 true의 소유권 증거가 아닌데 플래그를 강제 해제 | 읽기·진단만 수행. 기록이 남은 자사 dirty lease 복구는 유지 |
| 미사일 보호 해제 | 피해율·반응 플래그·자세에 대한 다른 모드의 후속 변경을 이전 값으로 덮음 | 현재 값이 우리가 적용한 값일 때만 복원. 읽기 불가 시 강제 쓰기 생략 |
| 회피 충돌 응답 | 다른 모드가 Ignore 이후 Overlap으로 바꾼 값도 이전 Block으로 복원 | 현재 Ignore일 때만 원래 응답 복원 |
| 헬기 조준 속도 | 공유 PalGameSetting CDO를 다른 모드가 수정해도 하차 때 원래 값으로 덮음 | 현재 우리 적용값 1.0일 때만 원래 값 복원 |
| 외부 보이스 인계 | Voice Framework가 같은 조이 facial에서 발성 시작한 뒤 우리 cleanup이 입을 닫음 | 자기 오디오는 정지하되 외부가 쓰는 facial의 Stop 호출은 생략 |

값 비교만으로 **다른 모드가 똑같은 값을 다시 쓴 경우**까지 구분할 수는 없다.
모든 모드가 공통 소유권 프로토콜을 사용하지 않는 한 이 한계는 남는다. 또한 헬기
탑승 중 조준 속도 자체는 여전히 공유 CDO에 적용된다. 이번 보완은 후속 설정을
하차 정리로 덮는 문제를 줄이며, 그 설정 전체를 플레이어별로 분리한 것은 아니다.

## PAK 충돌 확대 방지

새 `Tools/Test-PakCompatibility.ps1`을 배포 빌더와 헬기 릴리스 검사에 연결했다.
`Mods/ZoeSupportFire/` 밖의 파일은 기본 거부하고, 현행 스톡 자산 11개만 PAK별
정확한 경로로 예외 등록했다. 예외별 사유·이전 계획은
`Tools/pak-compatibility-exceptions.json`에 있다.

현재 Logic 198파일 중 스톡 6파일, Native 16파일 중 스톡 16파일이다. 이는
uasset/uexp 쌍을 각각 센 수로, 총 스톡 자산은 11개다. 합성 검사로 정상 허용과
새 스톡 경로·타 모드 경로·비슷한 이름의 prefix·경로 탈출·미승인 ubulk·다른 PAK
예외 재사용의 거부를 확인했다. 경로 목록 완전성과 mount point도 확인한다.

이 검사는 **현재 충돌을 제거하는 기능이 아니다**. 검토하지 않은 공유 자산이
새로 추가되는 일을 막는다. 기존 예외를 검증 후 줄이는 것은 허용한다.

## 남은 자산 이전 순서

1. Native의 인간 파라미터 2개와 텍스트 4개가 첫 제거 후보다. 빌더는 이미
   PalSchema JSON을 읽으며 변경 값도 동일하다. PAK를 제외한 실제 후보에서
   한영 이름·설명·파트너 UI와 월드 재진입을 확인한 뒤 제거한다.
2. 아이템 테이블 3개는 런처 탄창 PAK 4 / Schema 8, 공격력 필드명·이름·등록
   시점 차이를 먼저 해소한다. 두 정의가 완전히 같다는 전제로 지우지 않는다.
3. SphereSaving 그림과 `partner_skill_icon.json`의 공유 `Human` 행을 모두
   조이 전용 경로/행으로 분리해야 한다. 그림만 옮겨서는 범위 분리가 끝나지 않는다.
4. 스톡 GrassBoss ShooterAnime 덮어쓰기는 실제 참조를 확인한 뒤 제거하거나
   조이 전용 참조로 옮긴다.

이번 후보의 DLL·두 PAK·PalSchema는 직전 후보와 동일하다. 자산 편집이나 새로운
게임 밸런스 변경은 포함하지 않는다.

## 빛초롱 탑승 중 주기적 끊김

현재 코드에서 확인한 후보는 `main.lua`의 CONTROL 프로필에 따른 **500ms 파티
관측**이다. `runtime.lua`는 자사 헬기의 native Ride 동안만 이 관측을 중단하므로
다른 팰 탑승 중에는 예약이 계속된다.

- trainer는 캐시하므로 매번 전역 검색한다는 설명은 맞지 않는다.
- controller가 정상이라면 5개 슬롯의 handle·개체 파라미터·ID·주소를 읽는다.
  controller가 없다면 슬롯 순회 전에 반환한다. 이전 설치본은 이런 실패가
  반복되어도 500ms 재예약을 유지했다. 아래와 같이 실패 경로만 보강했다.
- 비조이 ID는 전투용 actor 조회 전에 제외한다. 빛초롱을 조이로 오인하여 전투
  상태를 덮는 경로는 확인하지 못했다.
- 조이 미배치 때 target probe와 voice ambient는 중단된다. warmup은 완료·실패·
  시간 한도로 종료하므로 상시 반복 작업으로 분류하지 않았다.
- 네이티브 피해 경로는 조이와 현재 자사 헬기 탑승 플레이어 외에는 원래 함수를
  통과시킨다. 글라이더 비동기 로드 guard는 전역이지만 정상 Current 결과는
  허용한다. 이 guard가 빛초롱의 주기 끊김을 만들었다는 증거는 없다.

기존 사용자 로그에는 프레임 시간과 프로파일러 측정값이 없어 **우리 모드 원인으로
확정할 수 없다**. 전용 월드에서 GhostAnglerfish 조회도 현재 생성된 파티 actor를
찾지 못했으므로 이번 헬기 검증을 빛초롱 탑승 재현으로 계산하지 않는다.

### 감시가 다시 추가됐는지와 추가 수정

- 비교 시점의 `main.lua`, `runtime.lua`, `zoe_observer.lua`는 직전 실제 배포본
  `Build/SelfReview-20260908/Package/`와 각각 SHA256이 같았다. 이번 공존 작업이
  감시를 다시 켠 것은 아니다. 과거 0.9.48 기준은 CONTROL 500ms와 roster hook
  OFF였으며, 이전에 제거한 연속 슬롯 wake와 현재 주기 조회를 구분해야 한다.
- 사용자 원본 로그의 20:43:34.807에 `controller_probe_failed`가 있다. 이 경로는
  trainer 캐시를 지우므로 실패가 이어지면 전역 탐색까지 반복할 수 있다.
  WARN은 연속 실패 첫 회만 찍으므로 이 한 줄로 반복 횟수나 빛초롱 탑승과의
  시각 일치를 확정하지 않는다.
- CONTROL에서도 판독이 10회 연속 실패하면 기존 10초 재시도를 적용했다.
  정상 500ms 조회, roster OFF, 소환·회수 이벤트의 즉시 wake와 표본 예산,
  헬기 자체 탑승 때 조회 중단, 맵 전환 취소를 보존했다. 긴 대기 중 외부 상태만
  조용히 회복하면 다음 재조회까지 최대 10초가 걸릴 수 있다.
- 이전 실제 runtime으로 60초 가상 실패 구간의 121스캔/전역검색120회/다음500ms를
  재현했다. 수정 후 15스캔/검색14회/다음10000ms다. 정상·복구 후 각 40스캔은
  캐시를 유지했다. 이는 모의 API 호출량이며 실제 FPS 개선 수치가 아니다.
  증거: `party-probe-before.log`, `party-probe-after.log`.

기존 프로파일러를 사용하는 `Build/CompatibilityReview-20260908/Profiling/main.lua`를
사용자의 '성능 기록 켜기' 요청 후 로컬 세 설치에 적용했다. 변경은
performance_profiler_enabled=true 하나이며 WARN·15초 보고·GC 추가 프로브 비활성을
유지한다. source와 일반 배포 ZIP의 profiler는 OFF다. stage만 사용하는 모의 부팅에서
WARN에서도 `ZSFPERF|event=profiler_armed`가 생성되고 clock=true인 것을 확인했다.
다음 비교는 같은 장소·이동·파티에서 빛초롱 탑승 전후의 `once:zoe_party_observer`
소요 시간과 끊김을 확인하고, 필요하면 게임을 종료한 상태에서 ZSF 전체 ON/OFF를
백업 기반으로 비교한다. 조이를 파티에서 빼는 것만으로 ZSF 전체가 비활성되지는 않는다.
프로파일러 시간은 모드 작업 소요 시간이며 GPU 프레임 시간 측정은 아니다.
측정 후 `Build/CompatibilityReview-20260908/apply-final.ps1 -RestoreProfiler`로
main의 기존 설정만 복원할 수 있다. 다른 파일을 롤백하지 않는다.

## 검증과 후보

- 직전 실제 stage 모듈로 새 테스트를 실행해 전투·음성·헬기 충돌 실패를 재현했다.
  새 코드에서 모두 통과했다. 증거는 `combat-before.log`, `voice-before.log`,
  `helicopter-before.log`다.
- 최종 Lua 구문 **105개**, 독립 테스트 **55개**, 통합 테스트 **76개** 통과.
- source 39개·stage 36개 전역/구문 린트 0경고·0오류.
- stage 전용 부팅 diagnostics on/off, PAK 경로 검사 및 합성 거부 검사 통과.
- 최종 후보: `Build/CompatibilityReview-20260908/FinalPackage/ZoeSupportFire-0.9.52-Workshop`
- ZIP SHA256: `A9AD3543DA58D3FD2BAABAA4E42B6456EB5D8DC0981F270325D57C2863CF63A2`
- runtime SHA256: `355DDEC702226AD97AD88BEF9BC703B909E36A9BC9946DE1A8614F995C975D18`
- helicopter SHA256: `50FAD5FCA47858C16880463EB5878645A4CCBBF1AD961048DFA66B794D0C7BB1`

## 실게임 및 설치 결과

- 전용 월드 `조이 vs 릴린 모드 테스트`, PID12836, adapter session
  `1788870909-835283`에서 헬기 소환 후 탑승·하차 각 2회 확인했다.
  실제 LMB 1초 사격 dispatch18회와 해제 후 루프 취소를 확인했다.
- 탑승 2회 모두 조준 속도 0.20000000298023→1.0, 하차 2회 모두 원래 속도 복원.
  두 하차 뒤 조이 소총·대기 AI가 유효하고 trigger hold/request/shooting 모두 false.
  warmup55 완료, 저장 로그 ZSF ERROR0·Fatal/AV0. 제목 복귀 후 정상 게임 종료했다.
- 위 실게임은 공존 Lua 4파일 후보에서 진행했다. 마지막 runtime 실패 간격 보강과
  profiler ON은 이후 자동·부팅·설치 검사 후 적용했으며 실게임 재검증은 하지 않았다.
  빛초롱 탑승, 미사일 4발/20% 회피·수류탄, 희귀 외부 동시 쓰기를 이번 실행에서
  직접 재현한 것으로 계산하지 않는다.
- INFO 임시 설정을 WARN으로 복원하고 Inspector를 비활성화한 뒤, 사용자 요청에
  따라 profiler만 ON으로 적용했다. 21:53 최종 확인에서 게임 종료·Inspector OFF,
  source/stage Lua36 동일, ZIP57 동일, 세 설치 payload 각56개가 최종 stage와
  의도한 main 한 플래그 차이만을 포함하여 일치했다. mods.txt ZSF 등록은 1개이며
  BP 로더 뒤·Keybinds 앞 순서를 유지한다. 설치 회귀 검사도 PASS다.
- `UE4SS-live.log`, `runtime-receipts.json`, `final-automated-tests.json`,
  `installed-regression.log`, `final-verification.json`에 증거를 보관했다.
  실제 Workshop 원격 게시, 컴퓨터 종료, 세이브 직접 편집은 하지 않았다.

자동 테스트에서 외부 모드의 후속 쓰기를 모의했으며 모든 실재 모드 조합을
실게임에서 검증한 것은 아니다. 기존 스톡 PAK 덮어쓰기 위험은 여전히 남아 있다.
