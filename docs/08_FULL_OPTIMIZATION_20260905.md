# 추가 최적화 및 자산 빌드 검증 — 2026-09-05

공개 버전은 0.9.49 그대로다. 이 작업의 로컬 수정은 아직 창작마당에 게시하지 않았다.
앞선 안정화 수정은 보존했고, 이번에는 아래 반복 호출·자산 준비·배포 검사만 변경했다.
모든 크래시 제거 또는 실제 FPS 향상을 보증하는 보고서가 아니다.

## 반영 범위

- `Scripts/zsf/helicopter/service.lua`: compact reflection의 호출당 배열 2개와
  캡처 함수를 제거했다. 매 호출의 최신 `IsValid`와 예외 격리는 유지한다.
  nil/false 첫 반환값, 많은 인수, 중첩 호출, callable proxy의 기존 계약을 검사했다.
- 같은 파일의 `load_object`: 이미 로드된 유효한 자산이면 재로딩을 건너뛴다.
  없거나 무효하면 원래 로딩 경로를 사용하고, 로딩 후 무효 객체는 반환하지 않는다.
  객체 주소·UFunction·생존 여부를 장기 캐시하지 않는다.
- `BP_ZSFAssetWarmup`: 기존 55개와 음성 우선순위·100ms당 2개 요청을 보존하고,
  마지막 음성 요청 뒤에 헬기 관련 6개의 선택적 비동기 준비를 추가했다.
  두 개마다 100ms 대기를 두며, 새 Tick·반복 탐색·소환/UI 준비 조건은 없다.
  결과 참조는 기존 월드 소유 준비 액터가 유지하며 월드 종료 시 함께 해제된다.
  선로딩한 자산의 메모리 상주량은 증가할 수 있다. 저사양 PC의 메모리/VRAM 영향은 미측정이다.
- `helicopter_prefetch_finished`는 6회 시도가 끝났다는 뜻이며 모두 유효하다는
  보증은 아니다. 실패·느린 준비에도 실제 호출의 유효성 검사와 원래 로더가 남는다.
- 에디터 `ModActor`의 중복 warmup ChildActor를 제거하여 현재 배포본의 단일
  Lua 소유 구조와 맞췄다. PAK의 기존 검증된 ModActor 두 파일은 변경하지 않았다.

네이티브 피해 경로에 조이 주소를 캐시해 남의 피해를 미리 제외하는 안은 반영하지
않았다. 재배치/종료 시점의 동기화와 주소 재사용 구분을 보장하지 않은 필터는
오분류 위험이 있어 현재의 수명 검사 경로를 유지했다. 이번 작업의 운영 DLL은 불변이다.

## 에디터 원본 불일치와 cook

사용자가 연 모딩킷 원본은 142노드의 과거 V-A였지만 실제 배포본은 321노드 V-B였다.
초기 수정 초안을 배포하지 않고 별도 백업했다. 보관된 V-B 에디터 원본의 정확한
SHA-256을 확인한 후 해당 준비 자산 하나만 다시 불러와 MCP로 변경했다.
작업 폴더·릴리스 전체를 되돌리지 않았다.

- MCP 읽기 비교: 기존 EventGraph 321개 노드 보존. 기존 연결 제거 0개.
  `voice_requested_count=45`의 비어 있던 then 출력 하나에 새 체인만 연결했다.
- `RecordCoreCompletion` 및 `RecordVoiceCompletion` 함수의 전체 노드/핀 동일.
- 새 노드 16개: 비동기 로드 6, 결과 참조 저장 6, Delay 3, 완료 신호 1.
- 최종 EventGraph 337개. cook 바이트코드: LoadAsset 61, Delay 26,
  IsValid 10, Add_IntInt 4, EqualEqual_IntInt 2. ReceiveTick 없음.
- MCP 컴파일·저장 성공. 최종 단일 패키지 cook 종료 코드 0, 오류 0, 경고 47.
  경고는 모딩킷 Wwise/Python 등 환경 항목이며 경고 없는 빌드라고 주장하지 않는다.
- 원본 헬기 SK/AS 파일은 unversioned editor input 오류가 있었다.
  최종 cook에서 해당 두 파일이 있는 경로를 **그 commandlet의 자산 검색에서만**
  제외하고, NoRefs로 수정 패키지 하나만 빌드했다. 원본 파일·프로젝트 설정은 불변이다.
- PAK 198개 항목을 실제 추출·해시 비교했다. warmup uasset/uexp 2개만 변경,
  나머지 196개 동일. Native PAK도 불변이다.

`Tools/Test-HelicopterPrefetch.ps1`은 원본/게임용 자산 해시, 기존 구조 보존 계약,
61개 로딩 및 26개 대기 바이트코드와 실제 PAK 안의 두 파일까지 확인한다.
동일 경로의 과거 PAK를 넣으면 거부되는 회귀 시험도 통과했다.
기존 빌드 및 릴리스 검사에서 이 검사를 호출해 오래된 자산 혼입을 막는다.

## 측정 결과와 한계

| 측정 범위 | 수정 전 | 수정 후 | 해석 |
| --- | ---: | ---: | --- |
| Lua compact 호출 임시 할당 | 496 B/회 | 0 B/회 | 20,000회 × 7회, GC 정지 구간의 중앙값 |
| 같은 호출 시간 | 0.950 μs/회 | 0.300 μs/회 | 엔진이 없는 Lua 5.4 단독 측정 |
| 탑승 유휴 tick 평균 | 1.105 ms | 1.081 ms | 실제 게임의 계측된 모드 함수만 측정. 사실상 유사 |
| 첫 기관총 준비 구간 | 51 ms | 24 ms, 다음 실행 25 ms | 각 실행 첫 표본. OS 캐시·장면 차이가 있어 확정 개선율 아님 |

비교 로그: BaselineProfile serial 4–6, AfterProfile serial 1–3.
전자는 830회/88.672 profile-clock초, 후자는 1,148회/122.997 profile-clock초다.
두 구간 모두 mounted 상태, synthetic fire 0, timing errors 0, CONTROL 500ms,
운영 WARN 및 비싼 진단 비활성 조건이다. profile-clock은 실제 FPS 측정이 아니다.
탑승 tick의 상태별 최대값은 8→10ms여서 최악 지연까지 개선됐다고 주장하지 않는다.

## 게임 및 자동 검사

전용 월드 `조이 vs 릴린 모드 테스트`만 사용했다. 세이브 직접 편집/삭제는 없고
타이틀 복귀 시 게임의 정상 저장만 발생했다.

- PID 11592 실행: 준비 액터 1개, Tick=false, core 10/10, voice 45/45,
  23개 음성 배치, loaded_assets=55, ready=true, warmup_failed=false 확인.
- 같은 실행에서 헬기 UI·소환·탑승 유지·하차 2회·재소환·조이 회수 확인.
  하차 뒤 조이 원래 소총과 대기 AI, shooting/reloading 및 세 트리거 false 확인.
- PID 15904 재시작: 준비 액터 1개, 완료 신호와 6개 non-null 참조 문자열을
  확인했다. 참조 문자열만으로 각 UObject의 별도 IsValid 검사까지 주장하지 않는다.
- 실게임의 정상적인 소총 전투, 4발 실제 미사일, 회피 20%와 수류탄, 적중 피해,
  지속 기관총 연사, 저사양/다른 PC 장시간 테스트는 이번 후보의 새 PASS가 아니다.
  일반 우클릭은 fire loop/탄환 계측이 없어 사격 검증으로 계산하지 않았다.
- Lua 구문 88개, 독립 시험 39개, 통합 시험 함수 62개, 네이티브 수명/실패 주입
  계약 통과. 새 compact 호출 시험은 수정 전에 임시 배열 2,000회로 실패하고,
  수정 뒤 배열 0회 및 최신 유효성 검사 1,000회로 통과했다.
- 소스 릴리스, PAK 새 자산 검사 및 오래된 PAK 거부 검사 통과.

## 로컬 측정 도구 보수

- 운영 WARN/CONTROL/슬롯 훅 비활성 옵션으로 비교 조건을 맞췄다.
- 현재 네이티브 함수 경계에 맞춰 임시 계측 코드를 삽입하고 기존 Lua 수명 잠금과
  종료 검사를 검증한다. 운영 네이티브 코드와 DLL을 바꾸는 빌드가 아니다.
- 실행 중 열린 UE4SS.log를 읽을 수 있도록 공유 읽기를 사용하며, 실제 열린
  쓰기 핸들을 둔 회귀 시험도 추가했다.
- 공개 버전 추적 검사의 과거 0.9.43 상수를 없앴다. 유효한 버전 형식과
  마지막 게시 버전이 현재 버전보다 높지 않은지 확인하며 모드/창작마당 ID는 유지한다.
- 초기 F9 테스트는 AlwaysWinFishing의 옵션과 충돌했다. ON으로 바뀐 상태는
  즉시 OFF로 원복했고 그 모드의 소스는 수정하지 않았다. Ctrl+Alt+F9도 같은
  기본 키를 발동시켰으므로 F9는 폐기했다.
- 최종 도구는 비어 있다고 명확히 확인된 F8/F7만 등록하고 등록 상태를 보고한다.
  불확실/누락/예외/이미 사용 중인 경우 자동 보고만 유지한다. 이번 실행에서는
  두 키 모두 false였으므로 F7을 누르지 않았으며 연사를 검증 완료로 처리하지 않았다.
  등록 거절의 세부 원인은 아직 구분하지 않았다.
  API 원형 확인에는 [현재 UE4SS 소스](https://github.com/UE4SS-RE/RE-UE4SS/blob/2281fa31/UE4SS/src/Mod/LuaMod.cpp#L1330)를 참고했다.

## 파일 식별과 증거

- 헬기 Lua: `0A6796472997C61E81D9912E722FB3C79F279E3491300FF0C2A1B1DDC9BA078F`
- Logic PAK: `67FE37839298DE9557270DD7E541218992D15691AFAC37D9BDE05475566DA827`
- 운영 DLL 불변: `FC133A70DCB839B054B250ACB4FD89AC94CAF020620AF93748B8B56BE921AE87`
- Native PAK 불변: `1FAADA4A76C32C90A8474790BC10BD76648EA628192DCAAB87A6DB6FC921B443`
- 자산 원본/게임용 파일별 해시: `NativeAssets/HelicopterPrefetch/PROVENANCE.json`.
- 작업 전 백업: `Build/FullOptimization-20260905/Before`, `EditorBefore`,
  `BaselineInstallBefore`, `AfterInstallBefore`.
- MCP 노드 비교: 같은 Build 폴더의 `PINNED_BLUEPRINT_MCP.json`,
  `FINAL_BLUEPRINT_MCP.json`. 실게임 읽기: `AFTER_RUNTIME_INSPECTION.json`,
  `FINAL_RUNTIME_INSPECTION.json`.
- 측정 로그: `BaselineProfile/UE4SS.log`, `AfterProfile/UE4SS.log`,
  `FinalFireProfile/UE4SS.log`.

## 최종 종료·정리·설치 확인

- PID 15904는 2026-09-05 15:09:50 KST에 정상 메뉴로 종료했으며, 종료를 기다리던
  프로세스 핸들에서 ExitCode=0을 수집했다. 15:14 최종 검사에서도 게임 프로세스 없음.
- 최종 로그에 ZSF ERROR 0개, `EXCEPTION_ACCESS_VIOLATION`/`Fatal error:` 0개.
  로컬 최신 크래시 폴더는 2026-09-02 그대로이며 새 덤프는 없다. 타이틀에 표시된
  이전 오류 안내창은 이번 변경 전부터 나타났으므로 새 크래시의 증거로 분류하지 않았다.
- 측정용 main.lua/DLL/시험 Lua의 배포 해시 9/9를 확인한 뒤 main.lua/DLL만
  기존 운영 파일로 복원했다. 개선된 helicopter/service.lua와 Logic PAK는 유지했다.
  세 루트의 시험 Lua 파일 3개와 직접 만든 Inspector enabled.txt만 제거했고,
  원래 비활성 표지와 측정 패키지/백업은 남아 있어 복구할 수 있다.
- 게임 관리자가 중복으로 넣은 Zoe 등록 하나만 제거해 BP 로더 뒤 단일 등록을
  유지했다. 변경 전 mods.txt는 `FinalFireProfile/mods-before-cleanup.txt`에 보존했다.
- NativeMods/Win64Mods/로컬 Workshop의 배포 Lua 35개 **105/105**, 주요 파일
  **15/15** 및 게임 활성 Logic PAK가 운영 소스/새 패키지와 일치한다.
  실제 설치 릴리스 검사 PASS, 관리자가 만든 정상 PalSchema 백업 13개도 보존했다.
  모딩킷 MCP 조회에서 저장하지 않은 콘텐츠 패키지/맵 모두 0개였다. 모딩킷은 열어 뒀다.
- 최종 상태·파일별 해시: `Build/FullOptimization-20260905/FINAL_INSTALL_VERIFICATION.json`.
- 운영 후보 압축본: `Build/FullOptimization-20260905/Production/ZoeSupportFire-0.9.49-Workshop.zip`
  (55파일, Lua 35개, 계측 미포함).
  SHA-256: `39BA21A2BBDA886519B0DFD634227598A63EF0BB366B1DE16CC3AE11C2C5661A`.
  기존 공개 릴리스 폴더는 덮어쓰지 않았고 버전 변경/창작마당 업로드는 하지 않았다.
  로컬 Workshop 내용은 Steam이 다시 내려받으면 공개본으로 덮일 수 있다.
