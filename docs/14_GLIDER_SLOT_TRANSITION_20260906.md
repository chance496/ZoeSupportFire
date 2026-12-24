# 질풍수리 슬롯 교환: 요청 경로 확인 및 미리 로딩 비교

최신 상태, 2026-09-06 12:21 KST: standalone에서도 같은 loadout 경로/stale 2건,
사용자 정상. 비교 진단을 정리하고 원래 모드 복원 후 0.9.50 워크숍 준비 완료·미게시.
현재 상태는 `docs/17_GLIDER_WORKSHOP_PREP_20260906.md`. 아래는 앞선 비교 기록이다.

현재 상태, 2026-09-06 07:43 KST: **baseline 사용자 정상. 낡은 완료 차단 3건
(월드 진입 1건, 슬롯 교환 중 2건)을 확인하고, 같은 두 프리셋의 no_warmup 비교본을 적용했다.**
다음 실게임 결과는 대기 중이며 게임은 종료 상태다.

## 확인한 실행과 범위

사용자 보고는 “문제없어”. 새 실행 PID 9300 / native TID 15884이며 자료는
`Build/GliderCauseInstall-20260906-070705/Session-20260906-073546/`에 보관했다.
원본 로그 3개, `events.csv`, `analysis.json`, `install-manifest.xml`이 있다.

- baseline PROFILE_INSTALLED/BOOTSTRAP_READY 07:33:12.8671187/12.9074500.
  warmup spawn/load_helper_class begin/end 07:33:43.819~43.823, Lua 마커 64개 연속.
- native 44행: 요청 8/캡처 복사 16/복귀 8/완료 8/시작·모듈 4.
  현재 선택 허용 5, 낡은 완료 차단 3, expired 0이다. 요청·weak·path·component·
  실제 캡처 복사와 유일 완료 후보를 8/8 연결했다. ordinal 연속/QPC 단조,
  상한·incomplete·미완료·guard 비활성 기록·ZSF ERROR·Fatal/access violation 0.
  native 주기적 heartbeat/종료 STOP 부재라는 기록 한계는 계속 유지한다.
- 파티 표본 19개, 구성 구간 7개에서 같은 5개체를 유지했다. 조이는 슬롯 0,
  WhiteAlienDragon은 1, CactusDoll_Dark는 2로 고정이다. Eagle과 CatMage만
  슬롯 3/4를 교환했다. Eagle 위치는 4→3→4→3→4→3→4로 세 왕복이다.
  Eagle parameter `1906018885856`은 같고, Eagle 준비 후 class 주소는
  `1910015412736`으로 유지됐다. actor 주소는 세 번의 복귀에서 새로 바뀌었다.
  활공 true 표본은 7개, Lua 사후 복구 변경 기록은 0이다.

| 요청 쌍 Good/Eagle | 발생 구간 | Good 결과 | Eagle 완료 뒤 Good 완료 |
| --- | --- | --- | --- |
| 1/2 | 월드 진입 | stale 차단 | 아니오 |
| 3/4 | 07:34:11, Eagle 슬롯 3→4 | stale 차단 | 아니오 |
| 5/6 | 07:34:22, Eagle 슬롯 3→4 | stale 차단 | 아니오 |
| 7/8 | 07:34:31, Eagle 슬롯 3→4 | 당시 Good 선택과 일치해 허용 | 아니오 |

슬롯 방향은 요청 앞뒤 구성 표본을 연결한 것이다. 슬롯 4→3인 세 구간에서는 추가
요청이 없고 actor도 유지됐다. 3→4인 세 구간은 모두 Good→Eagle 요청을 발행했으며
그중 두 구간의 Good 완료가 Eagle 선택 이후 도착했다. 두 완료가 같은 millisecond인
쌍도 QPC/ordinal상 Good이 먼저다. 이번 실행을 “Eagle 적용 뒤 Good이 세 번 덮었다”거나
“보호가 없었으면 이번에도 반드시 화면 버그가 났다”고 해석하지 않는다.
그 완료 역전 자체는 이전 실행에서 확인된 별도 증거다.

## 새로 연결한 게임 요청 경로

현재 설치 게임 실행 파일을 읽어 `.pdata` 범위, 실제 명령어, 이름/함수 포인터 쌍을
요청 3/5/7의 동일한 스택과 연결했다. 원본 실행 파일 SHA와 상세 근거는 같은 수집 폴더의
`new-request-route.json`, `new-request-route-disasm.txt`에 있다. 분석은 읽기 전용이다.

| 스택 복귀 RVA | 해당 등록 함수 | 등록 쌍 RVA |
| --- | --- | --- |
| 0x2B52383 | RequestApplyLoadoutData (0x2B52310) | 0x77DE5D0 |
| 0x2A180F3 | RequestApplyPalLoadoutData_ToServer (0x2A18020) | 0x75FF3A0 |
| 0x292E047 | OnUpdateOtomoHolderSlot (0x292DF90) | 0x747EE00 |

OnUpdateOtomoHolderSlot의 0x292E042는 공통 선택 연결 함수 0x2C1C130을 호출한다.
즉, 이번 Good 요청은 프리셋 데이터 적용 → 슬롯 갱신 → 공통 글라이더 선택 경로다.
이후 Eagle 요청 4/6/8은 이전에 확인한 OnCompletedAllCharacterInitialized 경로와 같다.
unwind 범위가 전체 C++ 함수와 항상 같다는 뜻은 아니며, 스택 밖 비동기/이전 모드 처리의
영향까지 배제하지 않는다. 이번 실행의 backend loadout 적용 경로를 확인한 것이며,
이전 PID 24356의 미응답 UI 조작 질문을 소급해서 확정하지 않는다.

조이의 새 파티 진입이나 이탈 없이도 위 요청 경로가 발생했다. 다만 조이가 계속 있는
시험이므로 조이 존재 자체나 모드 전체가 필요한지는 아직 분리되지 않았다.

## 적용한 다음 비교

기존 baseline 진단 3파일만 검증된 원본으로 복원하고 no_warmup을 설치했다.
복원 검증은 위 수집 폴더의 `restore-verification.json`, 새 설치 백업/검증은
`Build/GliderCauseInstall-20260906-074152/manifest.xml` 및 `verification.json`이다.

| 현재 설치 파일 | SHA-256 |
| --- | --- |
| dlls/main.dll | 3F782CD95EB02E94279F5001D4339985BB5821AE8F96674368DCE08078487B76 |
| Scripts/main.lua | BF367DFEE79846E8F6F730E620B15E1C517C0FF2826BBF07544F109FD10D6157 |
| Scripts/zsf_test/glider_cause_profile.lua | 85D6B6D97AD39A37E25037F89A989CEDC978BC0237C071C5E2D325DD67E6A64A |

변경 옵션은 asset_warmup_enabled=false 하나다. 헬기·전투·음성·guard·Lua 복구는 유지한다.
설치 3파일/보호 Lua 14개/기존 native 입력 7개/PAK 2개 해시 검증 완료.
이미 검사된 진단 산출물을 재사용했으며 생산 코드·자산 수정, 재빌드, 계약 테스트 반복은 없다.

방금 사용한 두 프리셋과 5개체/순서를 그대로 유지한다. 조이는 같은 자리에 둔 채,
프리셋을 3회 왕복하면서 매 전환 직후 활공하고 게임을 완전히 종료한다.
앞선 no_warmup은 Eagle 슬롯을 고정한 직접 교체였으므로 이번 슬롯 교환과 다른 시험이다.

```powershell
./Tools/Glider-CauseTrace.ps1 -Operation Collect -BackupName GliderCauseInstall-20260906-074152
```

다음 결과에서는 warmup scope 부재와 같은 슬롯 교환을 먼저 검증하고, 초기 진입과
교환 중 요청을 따로 센다. 같은 3→4 요청/차단이 계속되면 이 경로에 warmup은 필요하지
않다는 근거로 기록한다. 미재현이면 같은 조건 baseline 재확인으로 반복성을 먼저 확인한다.
원인 판정과 다음 시험 적용까지 이어가는 기본 사이클을 유지한다.
