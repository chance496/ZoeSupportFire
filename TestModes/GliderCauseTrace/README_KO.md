# 글라이더 최초 요청 원인 대조 진단 — 로컬 전용

목적은 프리셋 왕복 중 장비 글라이더 요청을 누가 시작했는지와 조이 측 개입의
인과를 구분하는 것이다. 기존 복구 및 네이티브 stale-load guard는 유지한다.
사용자가 체감상 정상이라고 해도 guard가 낡은 완료를 차단했을 수 있으므로
체감 결과와 요청/완료 기록을 함께 본다. 이 진단본을 창작마당에 배포하지 않는다.

## 첫 시험: baseline

1. 사용자가 평소 방법으로 게임을 실행한다. Steam 오프라인 설정은 유지한다.
2. 이전에 시험했던, 질풍수리가 포함된 프리셋이 있는 같은 일반 월드를 사용한다.
   전용 테스트 월드에는 그 프리셋이 없다고 사용자가 확인했으므로 이번에는 쓰지 않는다.
3. 변경 전에 한 번 글라이딩한다. 같은 두 프리셋을 왕복하고 돌아올 때마다 바로
   글라이딩한다. 왕복 3회만 한다. 전투·헬기 소환/탑승·옵션 변경은 섞지 않는다.
4. 게임을 완전히 종료하고 정상/비정상 여부를 알려준다. **켜 둔 채 기다릴 필요 없다.**

다음 프로필은 첫 로그에서 실제 진단 활성과 요청 경로를 확인한 뒤 고른다.
사용자에게 모든 프로필을 연속 시험하도록 요구하지 않는다.

## 비교 프로필

| 프로필 | 현재 생산 설정과의 유일한 의도적 기능 차이 |
| --- | --- |
| baseline | 없음. 동일 기능에 제한된 추적만 추가 |
| no_restriction | 조이 헬기의 정확한 IsRestrictedByItems 후크 등록 한 곳 생략 |
| no_partner_setup | 헬기 파트너 준비의 두 진입점 생략, 결과는 명시적으로 unavailable |
| no_warmup | 기존 asset_warmup_enabled 옵션만 false |
| no_helicopter | 기존 helicopter_enabled 옵션만 false; 조이 모드 전체 제거가 아님 |

모든 비교는 동일 DLL/관찰 코드, 동일 월드·프리셋·동작을 사용한다. 프로필 변경 시
완전 종료→복원→다음 설치→새 실행이 필요하다. 실행 중 재로드/핫 스위치는 금지한다.
원인 후보를 끈 실행에서 해당 요청/차단 양상이 달라지고, 다시 baseline으로 돌렸을
때 돌아오는지 A/B/A로 비교한다. 간헐적 문제이므로 한 번 정상인 결과는 무관의 증명이 아니다.

## 기록과 해석 한계

- DLL의 `glider-cause-trace.log`: 시작 상태, 모듈 base, 요청 진입/복귀, 게임이
  이미 만든 캡처의 복사, 적용 직전 완료/guard 판정, 호출 스택, PID/TID/QPC.
- `UE4SS.log`의 `ZSFCAUSE|`: 조이 파트너 준비·워밍업의 동기 구간과 실제 제한
  override 시각. 새 UObject 조회·타이머·자산 로드는 추가하지 않는다.
- `zoe-glider-guard.log`: 기존 guard의 지원/차단/종료 요약을 별도로 유지한다.
- native 요청 최대 128개/기록 1024개, Lua 기록 512개 및 메서드별 수명 구간당
  최대 4회. `REQUEST_CAP_REACHED`/`RECORD_CAP_REACHED` 이후의 무기록은 정상 판정이 아니다.
- `request_id`는 **관찰자가 부여한 진입 번호**이며 엔진 비동기 token이 아니다.
  `candidate_request_id`는 미완료 weak index·serial·path가 하나일 때의 후보다.
  같은 키 중복, 캡처 누락/충돌이면 후보를 0으로 두고 모호함을 기록한다.
  주소 재사용, 순서 추측, 단순 시각 근접으로 요청 발행자를 확정하지 않는다.
- `CAPTURE_COPY`의 request_scope_association은 동기 요청 구간 내 관찰이다.
  원래 완료가 동기로 실행된 경우와 복사/이동된 캡처 주소도 고려해야 한다.
  Lua 구간 안에 native 요청이 있었는지는 동일 실행·스레드의 스택과 함께 검토한다.
- guard가 기록한 blocked_stale는 선택과 다른 완료가 도착했다는 직접 증거다.
  어떤 모드 개입이 그것을 유발했는지는 별도 대조 결과가 필요하다.
- 진단 자체의 스택 수집/로그 비용이 타이밍을 바꿀 수 있다. 재현되지 않으면
  무죄나 해결로 처리하지 않고 관찰 범위·누락·상한을 먼저 확인한다.

## 관리 명령 (사용자가 직접 실행할 필요 없음)

저장소에서 다음 도구를 사용한다. Prepare는 격리된 Build 산출물만 만든다.

```powershell
./Tools/Glider-CauseTrace.ps1 -Operation Prepare
./Tools/Glider-CauseTrace.ps1 -Operation Install -Mode baseline
# 아래 이름은 Install이 실제 출력한 백업 이름으로 지정한다.
./Tools/Glider-CauseTrace.ps1 -Operation Collect -BackupName GliderCauseInstall-YYYYMMDD-HHMMSS
./Tools/Glider-CauseTrace.ps1 -Operation Restore -BackupName GliderCauseInstall-YYYYMMDD-HHMMSS
```

실제 활성 로더 한 곳의 DLL·main.lua·임시 helper 3파일만 다룬다. 설치 전 원본과
로그를 보관하며, 14개 보호 Lua 및 소스-설치 일치를 확인한다. 진단 DLL의 입력
소스가 빌드 후 바뀌었으면 설치를 거절한다. 생산 DLL/Lua, PAK, mods.txt, 기존
릴리스 ZIP, 창작마당 다운로드, Steam 설정, 세이브는 변경하지 않는다.
복원은 이 설치 시점 원본으로만 한다. 새로 생긴 helper는 삭제 대신 백업 안으로
옮긴다. Collect로 로그를 확보한 다음 복원하며, 다음 게임 실행 전에 수집해야 한다.

실게임 결과 전에는 빌드/격리 계약 검사를 실게임 활성 또는 원인 규명 PASS로
기록하지 않는다. 헬기 회귀 기준은 `docs/01_HELICOPTER_REGRESSION_LEDGER.md`,
기존 증거는 `docs/10_GLIDER_INITIAL_WRITER_AUDIT_20260905.md`를 확인한다.
