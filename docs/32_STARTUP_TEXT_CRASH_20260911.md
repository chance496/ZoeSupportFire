# 다른 PC의 시작 중 크래시 / 2026-09-11

사용자는 새 구독 후 게임 시작 중 두 번 충돌하고 세 번째 실행에서 정상 작동했다고
보고했다. 제공한 덤프 한 개를 분석했다. 두 실패 회차가 같은 원인인지는 아직 모른다.

## 확인된 충돌

- 제공 파일: UEMinidump.dmp, CrashContext.runtime-xml, CrashReportClient.ini.
- 덤프 시각: 2026-09-11 21:47:53 KST. 프로세스 수명은 디버거 기준 7초.
  XML의 SecondsSinceStart=0을 정확한 경과 시간으로 사용하지 않는다.
- GameThread에서 `EXCEPTION_ACCESS_VIOLATION`, 쓰기 주소 `0x1000000008`.
- 충돌 스택의 `main_7fff390b0000`은 모듈 원본 경로로 **PalSchema/dlls/main.dll**임을
  확인했다. 조이 DLL은 다른 주소 `0x7fff67730000`이며 이 활성 호출 스택에 없다.
- UE4SS의 일치하는 PDB로 `FText::operator=`와 `FProperty::CopyCompleteValue`를
  해석했다. 새 텍스트를 대입하고 이전 값의 참조 수를 감소시키는 명령에서,
  이전 참조 관리 포인터 `0x1000000000` 때문에 실패했다.
- 게임 EXE에는 전체 PDB가 없다. 디버거의 가까운 공개 심볼 `ImPlot::TagYV`는
  실제 충돌 함수명으로 사용하지 않는다.

| 모듈 상대 주소 | 확인된 호출 경로 |
|---|---|
| PalSchema +0x6b9f9 | 원본 UDataTable::Serialize 뒤 변경 콜백 |
| PalSchema +0x88c8d, +0x88b1d | UDataTableRegistry 등록 콜백 |
| PalSchema +0x7735e, +0x764b0 | 복합 테이블의 `_Common` 부모에 raw 변경 적용 |
| PalSchema +0x76083, +0x76609 | 기존 행을 찾아 EditRow 실행 |
| PalSchema +0x76e34, +0x8c598, +0x90e15 | JSON 텍스트 속성 적용 |
| UE4SS +0x401506, +0x3b315e | FText 대입 및 속성 복사 |
| 게임 +0x1d112b5 | 이전 FText 참조 수 감소 중 잘못된 주소 쓰기 |

PalSchema 경로는 실제 DLL 명령어를 공식 0.6.7 소스와 대조한 결과다. PalSchema의
일치하는 PDB가 있는 것처럼 해석하지 않는다. 기존 행 처리이므로 신규 행의
메모리 초기화만 바꾸는 수정을 이번 덤프의 해결책으로 삼지 않는다.

## 해석과 한계

직접 실패한 작업은 PalSchema raw 텍스트 교체다. 알려진 CraftItemCount 및
ApplyDataMap 시그니처 누락 자체를 처리하다가 발생한 예외가 아니다. 조이 DLL의
초기 후킹 경쟁 또는 업데이트 스레드 Lua 실행이라는 앞선 가설보다 이 스택이
직접적인 근거다. 다만 활성 스택에 없는 모드의 선행 메모리 손상까지 배제하지 않는다.

덤프가 작아 정확한 테이블명·행 ID·입력 JSON 파일은 복원하지 못했다. 따라서
PalSchema의 결함인지, 조이 데이터의 적용 순서인지, 다른 모드와의 상호작용인지
최종 확정하지 않는다. AlwaysWinFishing DLL도 로드돼 있었지만 이 스택에는 없다.

조이의 `raw/partner_skill_text.json`은 Common 및 복합 테이블 이름 양쪽에 같은
논리 텍스트를 지정한다. PalSchema는 복합 테이블 이름의 raw 변경도 Common 부모에
적용하므로 동일 행의 반복 수정이 가능하다. 이 구조는 덤프의 기존 행 수정 경로와
맞지만, 정확한 입력을 지목하는 증거를 대신하지 않는다. 재시도마다 메모리 배치와
로딩 순서가 달라지는 경우 간헐 실패가 가능하다는 것은 가설이다. 첫 구독 전용
실패라고 확정하지 않는다.

## 준비한 다음 비교

비교 대상은 활성 Schema의 `ZoeSupportFire/raw/partner_skill_text.json` 한 파일이다.
이를 빈 JSON 객체로 바꿔 초기 raw 텍스트 적용을 우회한다. 번역 파일은 유지한다.
번역 로더는 GameInstanceInit 단계에서 실행되고 누락된 텍스트 행도 추가하므로,
같은 논리 문구를 이후 번역 경로에서 제공할 수 있다. 모든 화면에서 표시 시점까지
동일하다는 보장은 없으므로 시작 성공과 파트너 UI를 함께 확인한다.

비교 도구는 `Build/SubscriptionCrash-20260911/TextRouteTest/`에 준비했다.
기존 파일 해시가 기준과 같을 때만 적용하고, 원본은 PalSchema 검색 경로 밖에
백업한다. 복구 시에도 해시를 확인한다. 공식 재설치/업데이트가 파일을 다시
덮어쓰면 비교 조건이 사라질 수 있다.

다른 PC에서 완전히 종료한 뒤 여러 번 실행해 타이틀 진입을 비교하고, 전용
`조이 vs 릴린 모드 테스트` 월드를 사용할 수 있으면 파트너 이름·설명·헬기 UI를
확인한 뒤 게임을 종료한다. 실패하면 재실행 전에 UE4SS.log와 새 덤프를 보존한다.
세이브 편집·삭제는 하지 않는다. 한 번의 성공을 간헐 충돌 해결로 기록하지 않는다.

배포용 비교 ZIP은 같은 상위 폴더의 `ZoeSupportFire-0.9.53-Startup-TextRoute-Test.zip`이다.
사용자의 버전명 확인 요청에 따라 0.9.53을 파일명에 명시했다. 앞서 전달한
`Zoe-Startup-TextRoute-Test.zip`과 내용/SHA256은 같으며 기존 링크도 유지한다. 네 파일만
포함하며 덤프나 사용자 식별 정보는 포함하지 않는다. APPLY.cmd/RESTORE.cmd로
덤프의 게임 설치 위치를 대상으로 적용/복구한다. 실제 설치를 건드리지 않는
모의 경로에서 Windows PowerShell 5.1로 적용·중복 적용·복구·중복 복구·원본 불일치
거부·변경된 대상의 복구 거부·재적용·재복구의 8회 실행을 검사했다. 원본과 최종
복구 해시는 같다. 6개 번역 파일의 정규화한 테이블/행 쌍 4개 보존도 확인했다.
이는 도구/데이터 검사이며 실게임 충돌 해결이나 UI 표시 검증은 아니다.

위 내용은 최초 분석·비교 도구 준비 시점의 기록이다. 이후 사용자 비교 결과와
0.9.54 반영 상태는 아래에 기록한다.

## 보존 근거

`Build/SubscriptionCrash-20260911/`에 첨부 원본과 아래 분석을 보존했다.

- `cdb-initial.txt`: 모듈 실제 경로, 수명, 예외 레지스터, 해석된 스택.
- `cdb-pal-text.txt`: PalSchema 텍스트 호출 및 메모리.
- `native-analysis-disassembly.txt`, `native-analysis-ftext.txt`: 독립 명령어 분석.
- `local-binary-identities.json`: 비교용 로컬 바이너리 해시/PE 정보.
- `palschema-route-evidence.md`, `cdb-existing-row.txt`: 기존 행·복합 테이블 처리 명령어.
- `helper-verification.json`, `translation-coverage.json`: 비교 도구와 번역 데이터 검사.

덤프 SHA256: `31769B58060E7402060B6F0796CF011CFEB1222004877C1F373029A5F11AB4D5`.
덤프 모듈과 로컬의 PE timestamp/이미지 크기는 게임 `6A97E443/0A011000`,
UE4SS `6A92FE50/01338000`, PalSchema `6A9A7883/001EE000`,
조이 `6AA2BF36/00011000`로 일치한다. 이 식별 정보의 일치를 원격 파일 전체의
SHA256 검증으로 확대하지 않는다.

공식 버전 소스: [raw 테이블 처리](https://github.com/Okaetsu/PalSchema/blob/0.6.7/src/Loader/PalRawTableLoader.cpp),
[번역 로더](https://github.com/Okaetsu/PalSchema/blob/0.6.7/src/Loader/PalLanguageModLoader.cpp),
[테이블 직렬화 연결](https://github.com/Okaetsu/PalSchema/blob/0.6.7/src/Loader/PalMainLoader.cpp).

## 사용자 비교 결과 및 0.9.54 반영 / 2026-09-11 22:54 KST

- 사용자는 비교 패치 적용 상태에서 약 5회 실행하고 창작마당 재구동 3회 후
  각 1회 정도 추가 실행해, 합계 약 8회 충돌이 없었다고 보고했다. 정확한 횟수나
  각 실행의 다운로드·파일 해시를 별도로 수집한 통제 실험은 아니다.
- RESTORE와 창작마당 재구독 뒤에는 한 번 다시 충돌했고, 재적용 뒤에는 충돌하지
  않았다고 보고했다. 이 재발의 새 덤프는 받지 않아 같은 스택인지 확인하지 못했다.
- 사용자가 파트너 이름·설명/UI가 유지되는 것을 직접 확인했다.
- 원본 복구 때의 재발은 우회 방향을 지지한다. 작은 표본의 간헐 오류이므로 완전
  해결, 모든 다른 PC에서의 재현 방지, 첫 구독 전용 결함으로 확정하지 않는다.

### 최종 변경 범위

`PalSchema/raw/partner_skill_text.json`을 삭제하지 않고 빈 객체 `{}`와 LF로
유지했다. 파일이 남아 있어 업데이트 시 구형 raw 내용도 교체할 수 있다. 초기
테이블 직렬화 중의 중복 텍스트 수정을 제거하고 기존 번역 로더 경로를 사용한다.
6개 번역 파일은 바이트 단위로 유지했다. Lua·네이티브 DLL·PAK는 수정하지 않았다.

소스 버전은 0.9.54이며 준비 패키지는
`Release/ZoeSupportFire-0.9.54-Workshop.zip`이다. 기존 최종 0.9.53 stage와 비교해
58파일 중 변경은 `Info.json`, `.workshop.json`, `PalSchema/raw/partner_skill_text.json`
3개뿐이다. 나머지 55파일과 ZIP 내부 58파일의 stage 대비 SHA256 일치를 확인했다.
Steam 업로드는 수행하지 않았다. `.workshop.json`의 기존 게시 이력 필드는 보존했다.

- ZIP SHA256: `46E37DCE37C41EB90067B9C2DBFDE1E3FA8D557F8DF1CD0202226D0B07603861`
- raw SHA256: `CA3D163BAB055381827226140568F3BEF7EAAC187CEBD76878E0B63E9E442356`
- DLL SHA256: `58CA4DD8EEA2C726D757B3167A913F54B2EE009DBB067751941517210CB54E10`
- Logic PAK SHA256: `CF3061662BC9E79F3ACD8268390ECB7CD474B4C666CFAEFDF33AD84A83331D17`
- Native PAK SHA256: `1EF9AC1853E301E630C98F4B0805BD4FDF8464046AD87C222148183729473016`

### 검사 및 로컬 적용

- 새 `Tools/Test-PartnerTextRoute.ps1`은 raw 텍스트 재도입을 거부하고 6개 번역의
  필수 4개 테이블/행 쌍과 비어 있지 않은 문구, 두 설명 ID의 일치를 검사한다.
  Windows PowerShell 5.1에서 정상 fixture 1개 허용, 위험 fixture 8개 거부했다.
- 전체 소스·설치 헬기 검사, 네이티브 수명/UE4SS 16 export 계약, PAK 호환 검사,
  배포 Lua 37개 구문·lint(경고/오류 0), 배포 bootstrap on/off 검사를 통과했다.
- 검사 스크립트의 필수파일 변수 선언 누락으로 첫 빌드가 중단됐다. 선언 1줄을
  복원한 뒤 소스 검사와 최종 패키징을 통과했다. 실패 빌드로 배포하지 않았다.
- 공식 재구독이 만든 원본 `.bak` 하나가 새 source 해시와 달라 설치 검사에
  걸리는 것도 재현했다. 기존 manifest 소유·Schema 하위·.bak 조건을 유지하며
  `raw/partner_skill_text.json`의 알려진 0.9.53 원본 SHA256만 추가 인정했다.
  실제 백업/InstallManifest는 변경하지 않았고 설치 검사도 최종 통과했다.
- 이 PC의 NativeMods·Win64Mods·로컬 창작마당 구독 캐시에는 각각 Info와 raw만,
  ManagedMods에는 Info만 갱신했다(7파일). 이미 `{}`였던 활성 PalSchema는 유지했다.
  게시 관련 메타데이터와 사용자 설정, 세이브는 변경하지 않았다.
- 3개 payload에서 각 56파일(게시 메타데이터/지원 README 제외), 총 168파일이
  새 stage와 일치한다. 변경 전 payload가 0.9.53과 일치함도 먼저 확인했다.
  원본은 `Build/SubscriptionCrash-20260911/LocalPermanent-20260911-225353/`에 보존했다.
- 로컬 비교 패치 실행 PID30152는 번역 로더 ko 초기화와 타이틀/월드 ModActor
  로그, 월드 화면을 관찰했다. 세계 선택 입력과 세계 이름을 확인하지 않았고
  프로세스 종료 원인도 확인하지 못해 전용 월드 UI·전투 PASS 또는 정상 종료로
  확대하지 않는다. 최종 게임 프로세스는 OFF이며 새 전투 회귀 실행은 하지 않았다.

이번 범위의 검사와 배포 결과는 `workshop-0.9.54-build-final.log`,
`release-0.9.54-verification.json`, `local-0.9.54-application.json`,
`partner-text-installed-gate-after-backup-fix.log`, `LocalUIValidation/UE4SS-after.log`
에 보존했다(모두 `Build/SubscriptionCrash-20260911/` 아래).

### 다음 사용자 비교

이 PC에는 0.9.54 준비본의 실제 변경이 적용돼 있다. 다음 일반 실행에서 시작과
파트너 UI를 확인하고, 플레이 검증은 전용 `조이 vs 릴린 모드 테스트` 월드를
사용한 뒤 종료한다. 다른 PC는 전달된 비교 패치를 유지하거나 0.9.54 배포 후 같은
조건으로 확인한다. 0.9.54 적용 뒤 옛 비교 도구의 RESTORE를 실행하면 구형 raw가
다시 들어갈 수 있으므로 해당 복구 도구를 새 버전에 사용하지 않는다. 다시 충돌하면
재실행 전 로그와 새 덤프를 확보해 이번 스택과 비교한다.

## 사용자 정정: 이 PC는 수정 전에도 무재현

사용자는 이 개발 PC에서 수정 요청 전부터 원래 창작마당 구독본으로 충돌이
재현되지 않았다고 명확히 했다. 따라서 이번 로컬 캐시 수정이 과거 무재현의
이유라는 설명은 적용되지 않는다. 이 PC의 수정 후 성공을 패치 효과의 A/B 증거로
사용하지 않는다. 문제 PC의 사용자 비교 결과와 구분한다.

보존한 `LocalUIValidation/UE4SS-before.log`에는 22:19:23 UE4SS 시작, 22:19:51
PalSchema raw 초기화/조이 등록, 22:19:58 번역 초기화, 22:20:08 ModActor 로딩이
있다. 알려진 누락 시그니처 두 개도 기록돼 있다. 문제 덤프의 프로세스 수명은
7초다. 로그 시작 기준이 서로 달라 직접적인 성능 비교는 하지 않지만, 동일 배포
내용만으로 모든 실행의 초기화 진행과 객체 상태가 동일하다고 볼 수는 없다.

덤프의 유효하지 않은 이전 FText 참조가 만들어진 원인은 여전히 미확정이다.
직렬화 직후 기존 행 수정 및 Common/복합 경로의 반복 적용 구조를 고려하면
초기화 순서·객체 상태에 영향을 받는 결함이 가능한 설명이다. 특정 하드웨어,
캐시, 경쟁 상태, 초기화 누락이나 선행 메모리 손상 중 하나를 확정하지 않는다.

## 사용자 추가 단서: 로컬 개발 설치와 창작마당 업데이트 이력

사용자는 이 PC에서는 계속 로컬 모드 테스트를 했고, 문제가 난 다른 PC에서는
창작마당 업데이트만 계속 받았다고 설명했다. 두 환경의 설치 이력이 같다는
전제는 두지 않는다. 새 구독 당시 신고와 함께 보존하며, 첫 구독 전용 현상으로
한정하지 않는다.

현재 `Tools/Deploy-HelicopterTestBuild.ps1`은 검증 stage에 없는 Lua, dlls와
설치본/활성 PalSchema 파일을 별도 백업으로 이동한다. 실제 공식 재구독의 로컬
InstallManifest에는 기존 파일을 .bak로 보관한 이력이 확인된다. 공식 업데이트가
삭제/이름 변경된 파일을 항상 제거하는지, 반대로 다른 PC에 실제 구형 로드 대상이
남아 있는지는 확인하지 못했다. 두 설치 방식의 잔여 파일 차이는 비교 후보이며
확정 원인이 아니다. .bak가 있다는 사실만으로 PalSchema 중복 로딩을 주장하지 않는다.

이 PC도 패치 전 partner_skill_text.json의 해시가 원래 0.9.53과 일치했다.
따라서 이 PC가 애초부터 해당 raw 우회를 사용해서 정상이라는 설명은 근거가 없다.
기존 덤프의 게임/UE4SS/PalSchema/조이 모듈 PE 식별 정보도 로컬과 일치하지만,
다른 PC의 실제 전체 payload/추가파일 해시는 아직 확보하지 못했다.

다음 비교는 다른 PC의 실제 활성 경로, 창작마당 캐시와 설치본 해시, 추가 Schema,
PAK 목록 및 의존 DLL의 일치 여부다. 0.9.53/0.9.54 58파일과 4개 핵심 바이너리의
로컬 기준은 `Build/SubscriptionCrash-20260911/install-comparison-baselines.json`에
보존했다. 현재 패치를 유지한 상태에서도 추가 파일과 나머지 payload 비교는 가능하므로
원본 복구나 재설치를 먼저 요구하지 않는다.

추가 확인: 보존된 0.9.30·0.9.40·0.9.53 stage의 PalSchema는 각각 13파일이며,
0.9.53 대비 삭제된 경로는 없었다. 이 세 표본은 과거의 모든 게시 버전을 대변하지
않지만, 업데이트 이력만으로 구형 Schema가 남았다고 단정할 근거도 아니다.

수집 도구는 `Build/SubscriptionCrash-20260911/Zoe-Install-State-Collector.zip`으로
준비했다. Collect-InstallState.ps1/COLLECT.cmd/README_KO.txt 3파일만 포함하며,
로컬 수집 결과는 ZIP에서 제외했다. Windows PowerShell 5.1로 이 PC에서 1회 실행해
설치 경로 5개/파일 239개, 활성 Schema JSON 13개, PAK 목록 3개, 오류·경고 0을
확인했다. 게임/모드 대상은 읽기만 하고 결과 JSON만 kit/results에 쓴다. 파일 본문,
세이브, 로그, 개인정보 환경변수는 복사하지 않으며 게임 실행·재설치·전송은 없다.
ZIP 내부 3파일 해시도 원본과 일치한다.
SHA256: `24C8B15A11A90296DDDC045B6188976BDF10B7A7855809C39763D7AE2B7E4D31`.
문제 PC에서 현재 패치를 유지한 채 수집한 installation-state.json과 비교하는 것이
다음 단계다. 이번 후속 조사로 모드 소스/릴리스/활성 설치를 추가 변경하지 않았다.
