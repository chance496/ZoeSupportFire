# 헬리콥터 하차 수명 결함 조사 / 2026-09-13

> 정정(2026-12-23): 이 문서는 0.9.57을 미게시 후보로 적고 있지만, 이후 창작마당에 게시됐다.

## 요청과 판정 범위

Steam 댓글의 `It keeps crashing whenever i exit the helicopter.`를 사용자가 전달했다.
예전부터 하차 충돌 신고가 있었다는 설명이며, 신고자의 로그·덤프·설치 파일은
확보할 수 없다. 사용자는 모드 충돌을 전제하지 말고 헬기 하차 자체를 조사하도록
요청했다. 다른 모드의 존재나 개발 PC의 무재현만으로 원인을 귀속하지 않는다.

이번에 확인한 것은 **현재 생산 함수가 허용되는 동기 재진입 순서에서 폐기된
객체를 다시 조회하거나 새 세션 상태를 바꾸는 결함**이다. 모의 검사의 재현은
그 경계의 결함을 입증하지만, 원격 댓글의 실제 크래시 원인과 같다는 증거는 아니다.
이전 비행 중 `get` 충돌·시작 중 PalSchema 충돌과도 같은 원인으로 묶지 않는다.

### 후속 댓글에 따른 범위 변경

수정본 비교 도중 사용자가 신고자의 후속 댓글 `Nevermind it's clashing with
the PalSync mod.`를 전달했다. 따라서 해당 신고에는 **PalSync 병용 시 충돌이라는
신고자 확인**이 추가됐다. 이 PC에서 PalSync 조합을 재현하거나 그 내부 원인을
분석한 것은 아니다. 아래 자체 수명 결함은 독립적인 모의 재현 근거이며 PalSync
호환성 수정이나 원래 신고의 원인 확정으로 표현하지 않는다. 추가 실게임 시나리오는
중단하고 진행 중인 실행을 정상 종료한 뒤 임시 service 두 파일과 Inspector를 원복한다.
검증한 소스·0.9.57 후보는 별도로 보존하고 게시하지 않는다.

## 확인한 결함과 수정

1. **액션 취소 뒤 객체 재조회.** `preempt_zoe_character_action`이
   `CancelAllAction` 뒤 취소된 액션의 진단 정보를 조회했다. 취소가 캐릭터 수명을
   끝내면 같은 호출과 그 상위 물리 정상화가 이전 컴포넌트·이동 객체에 계속 접근했다.
   진단 문자열은 취소 전에 복사하고, 취소 뒤 수명 문맥이 달라지면 즉시 중단한다.

2. **낙하 보조의 취소·AI Tick 후속 실행.** 캐릭터/AI 액션 취소나 Tick 복원이
   회수·세대 변경을 일으켜도 fallback 취소, Tick 재조회·정지, 다음 낙하 예약이
   이어질 수 있었다. 초기 실행과 지연 실행 모두 같은 수명·보조 작업 소유권을
   검사하며, 퇴역한 작업은 객체 복원 없이 자기 Lua 참조만 폐기한다.

3. **기관총 파괴 뒤 남은 aim 참조.** `release_mounted_machinegun_context`는
   기관총과 aim mesh를 지역 변수로 보관했다. 첫 파괴 중 실제 회수 퇴역 함수가
   재진입하면 공개 참조는 지워져도 지역 aim 참조를 다시 검증했다. aim 파괴 중 새
   탑승 세션이 생기면 이전 정리가 새 기관총 식별자와 준비 상태까지 지웠다.
   정리 진입의 수명 문맥을 사격 중단·각 파괴 뒤 확인해 후속 접근과 쓰기를 막는다.

4. **SP 복원 후 상위 하차의 계속 실행.** `restore_passengers`는 시각 snapshot을
   복사한 뒤 SP를 복원했다. `SetSP`의 동기 콜백에서 맵/조이 퇴역이 발생하면 SP
   helper는 중단했지만 호출자가 이후 공유 상태·이전 시각 snapshot 복원을 계속했다.
   native GetOff의 authoritative OFF 확인 **뒤**, snapshot 복사와 SP 복원
   **앞**에서 문맥을 잡고 후속 변경 경계를 검사한다. 정상 GetOff 자체의
   deployment serial 변경에는 이 엄격한 검사를 걸지 않는다.

생산 동작 변경은 `Scripts/zsf/helicopter/service.lua`의 위 경계로 한정한다.
신규 검사는 `Scripts/tests/p3_dismount_action_lifetime_test.lua`와
`Scripts/tests/p3_dismount_combat_lifetime_test.lua`다. `Info.json`은 0.9.57로
올렸으며 배포 메타데이터·최종 파일 목록은 아래 완료 기록에서 확정한다.
네이티브 DLL·PAK·Schema를 이 결함 때문에 변경하지 않는다. 기존 작업 폴더를
롤백하거나 과거 소스를 덮어쓰지 않았고, 비교 원본은
`Build/DismountExitAudit-20260913/before/service.lua`에 별도 보존했다.

## 수정 전후 검사

생산 함수를 불러와 native 취소·파괴·SP 콜백에서 실제 회수/맵 퇴역을 실행한다.
퇴역한 UObject 모형은 조회 횟수를 기록하고 즉시 실패하게 해, Lua `pcall`로
실패를 삼켜도 잘못된 접근 자체를 검사한다. 실제 게임의 크래시 재현과 구분한다.

| 비교 | 수정 전 원본 | 수정 후 |
| --- | --- | --- |
| 액션·물리 정상화·낙하 보조 14항목 | 정상 3 PASS, 결함 11 FAIL | 14 PASS |
| 전투 정리·SP·하차 문맥 9항목 | 정상 4 PASS, 결함 5 FAIL | 9 PASS |

전투 검사의 정상 항목은 두 컴포넌트 정리, trigger release 중 기존 회수 보호,
SP/flags 일회 복원, 정상 GetOff 중 deployment 변경 뒤 하차 완료다. 실패했던
5항목은 기관총 파괴 중 회수 두 호출 경로, aim 파괴 뒤 새 세션 오염,
SP 중 맵 퇴역, SP 중 조이 회수다. 최종 9개를 수정 전 원본에 각각 실행해 집계했다.

최종 전체 안정성 검사는 **Lua 구문 122개·독립 69개·통합 76항목 PASS**다.
소스 헬기 검사는 PASS이며 공용 stock PAK 경로는 Logic/Native 모두 0개다.
추가 14+9항목도 최종 전체 검사에 포함됐으며 `final-tests.json`에 개별 결과를 보존했다.

근거는 `Build/DismountExitAudit-20260913/`에 있다.

- `action-before-final.log`, `action-after-final.log`
- `combat-before-final.log`, `combat-extended-current.log`
- `combat-aim-replacement-before.log`, `combat-sp-recall-before.log`,
  `combat-getoff-generation-before.log`
- `full-stability.log`, `full-stability-final.log`, `final-tests.json`, `helicopter-source.log`

## 실게임 기준선과 중단된 수정본 비교

수정본 적용 전 창작마당 **0.9.56, PID 32192**에서 전용 월드의 실제 하차
**3회·CTD 0회**를 관찰했다. 이는 기존 구독본의 기준선이며 이번 소스 수정의
효과를 입증하는 실행이 아니다. 일반 F 하차, 같은 조이 재탑승 및 클릭 사격 입력
후 하차, E 회수·재소환 뒤 Space 상승·W 이동 및 클릭 입력 후 공중 하차를 포함했다.
세 하차 뒤 조이·기본 소총은 유효하고 사격·트리거는 false였으며 마지막 프록시는
부재였다. 플레이어 가시성·착지·이동도 확인했다. WARN 로그의 클릭 입력 접수를
투사체 생성 증거로 확대하지 않는다. 낙하 피해가 관찰돼 무피해 착지는 PASS가 아니다.
`baseline-live/summary.json`, `runtime-receipts.json`, `UE4SS.log`에 보존했다.
로그 ZSF ERROR 및 Fatal/AV/unhandled 검색 결과는 0이며, 메뉴로 정상 종료했다.

수정본은 Native 및 Workshop의 `Scripts/zsf/helicopter/service.lua` **2파일만**
임시 적용했다. 기존 구독 metadata 0.9.56을 유지한 비교이며 적용 service는
0.9.57 패키지와 동일한 SHA256이었다. PID32812 시작 후 두 파일 해시를 재확인했다.
월드 선택 화면에서 전용 월드를 선택했지만 진입 클릭이 foreground 검사에 거부됐고,
이어 PalSync 후속 댓글에 따라 추가 시도를 중단했다. **수정본 월드 진입 0회·하차
0회**이며 수정본 실게임 PASS가 아니다. 월드 선택에서 타이틀로 돌아간 뒤 종료 클릭도
foreground 검사에 거부됐다. 이후 runtime과 프로세스 검사로 OFF를 확인했지만 정확한
종료 입력은 확인하지 못했으므로 수정본의 정상 메뉴 종료 PASS는 기록하지 않는다.

## 최종 완료 기록

- 최종 Lua 구문 122·독립 69·통합 76항목 PASS. 신규 수명 검사 23항목 포함.
- 0.9.57 배포 60파일·39 Lua의 빌드/구문/lint/bootstrap·헬기·PAK·native 계약 PASS.
  ZIP 60항목 전부 stage와 해시 일치. 0.9.56 ZIP과 차이는 service·Info·changenote
  3파일뿐이고 추가/삭제 0이다. `package-verification.json`, `package-delta.json` 참고.
- 임시 service 두 파일은 각각 이전 SHA256
  `0EBEA650C852A5D8FAB2D91336B528041F597854982C2BB97B201109603086B1`로 원복했다.
  비교 전의 Native/Workshop 생산 파일 97개가 모두 일치했다. 임시 Inspector만
  로드 경로 밖 `inspector-retired/`로 이동하고 현재 mods.txt의 해당 행만 제거했다.
  기존 Win64 IPC와 다른 모드 등록은 유지했다. `final-runtime-restoration.json`에
  게임 프로세스 0·Inspector 폴더/등록 없음·불일치 0을 기록했다.
- 소스와 `Release/ZoeSupportFire-0.9.57-Workshop.zip`은 별도 보존했다. Steam 게시·
  구독 설정 변경·세이브 직접 편집/삭제는 하지 않았다. 테스트 월드의 정상 자동 저장만 가능했다.
- ZIP `FD4C8A0B52A70A0820DBE671AF269EB966240769F68C917915743AF7D9ACFC23`.
- service `4C681B65036FCE929BB2D0F9D61328C3FA4CD2AC6B5C4A63D4853ED6A91A7C6C`.
- DLL `58CA4DD8EEA2C726D757B3167A913F54B2EE009DBB067751941517210CB54E10`.
- Logic PAK `CF3061662BC9E79F3ACD8268390ECB7CD474B4C666CFAEFDF33AD84A83331D17`.
- Native PAK `1EF9AC1853E301E630C98F4B0805BD4FDF8464046AD87C222148183729473016`.
- 원격 신고는 PalSync 병용 충돌이라는 신고자 정정으로 기록한다. 이 자체 수명 보완이
  해당 조합을 해결한다는 실험 근거는 없다.

후속 PalSync 실제 구독본 조사는 [37번 기록](37_PALSYNC_COMPATIBILITY_20260913.md)에
이어진다. 그 조사에서 같은 0.9.57 미게시 후보에 중복 승하차 이벤트 제거를 추가해
Release ZIP을 갱신했다. 위 FD4C… ZIP은
`Build/PalSyncCompatibility-20260913/before/ZoeSupportFire-0.9.57-pre-PalSync.zip`에
원래 해시 그대로 보존했으며, 현재 Release 파일의 해시·설치 상태는 37번 기록을 따른다.
