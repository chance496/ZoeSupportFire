# 외부 리뷰 대조 및 수정 기록

작성: 2026-09-08 KST. 대상: 현재 작업 소스와 0.9.52 배포 구성.

리뷰에는 실제 결함과 타당한 유지보수 지적이 있다. 다만 현재 구현의 정리 경로,
명시된 밸런스 의도, 데이터 생성 방식까지 확인하면 일부 결론은 달라진다.
종합 5/10 같은 점수는 객관적으로 검증할 수 있는 결과가 아니므로 재사용하지 않는다.
작업 시작 전부터 수정된 파일이 많았으며, 이번 작업이 전체 작업 트리 차이를
만들었다고 해석하지 않는다. 관련 변경만 더했고 PAK·DLL을 일괄 롤백하지 않았다.

## 항목별 판정

| 리뷰 항목 | 판정 | 이번 처리와 남은 범위 |
| --- | --- | --- |
| 전투 두 파일의 미정의 `unwrap` | 확정 결함 | 두 파일에 지역 helper 추가. 실제 몽타주가 발견되는 분기와 구르기 플래그 복구를 일반 값·UE4SS wrapper 양쪽으로 검사했다. |
| 진단을 켜면 없는 모듈 require로 부팅 실패 | 배포 구성에서 확정 | 소스에는 `commands`·`diagnostics`가 있지만 배포 빌더가 제외한다. optional require·설치·상태 출력 실패를 WARN으로 남기고 부팅을 계속한다. |
| 맵 전환 때 헬기 정리 실패가 나머지 정리를 막음 | 확정 결함 | 맵 전환에서는 다른 서비스 정리와 이전 월드 타이머 취소까지 진행한다. 일반 reset의 승하차 확인 순서는 유지한다. |
| 맵 post 실패가 로그 없이 사라지고 영구 정지 | 확정 결함, 복구 조건 구분 필요 | pre/post 브리지 예외와 post 결과를 기록한다. 이전 월드 정리가 끝난 경우에만 새 월드 서비스 재개를 제한적으로 재시도한다. |
| teardown 부분 실패면 재시작 전까지 항상 사망 | 과장 | 해제 실패 훅을 계속 소유하고 다음 acquire에서 재해제하는 경로가 이미 있다. 해제가 성공한 뒤 새 root가 발행되는 반례를 검사했다. 실패한 네이티브 훅을 방치하고 새 root를 강제 발행하지 않는다. |
| 헬기 10Hz tick 예외가 루프를 취소 | 확정 결함 | 서비스 tick 진입을 보호하고 오류를 제한적으로 기록한다. 한 번 던진 뒤 다음 tick이 실제 registry의 두 스케줄 경로에서 계속되는지 검사했다. |
| 회피 쿨다운 중 피해 무효화 | 현재 명시된 밸런스 의도 | 소스는 피해 무효화 판정과 구르기 연출의 2초 상한을 분리하고, 쿨다운 중에는 무효화만 유지한다고 명시한다. 이번 버그 수정에 섞어 변경하지 않았다. |
| 음성 `os.time`의 1초 해상도 | 확정 결함 | 지원 대상 Windows 환경에서 초 미만 경과 시간을 제공하는 `os.clock`으로 기본 시계를 변경했다. 주입 시계 지원은 유지한다. |
| 파티 보호 주소에 조이 자신의 주소 사용 | 확정 결함, 보호 보강은 일부 미완료 | 전달된 실제 파티 팰 주소를 보존하고, 정보가 없으면 조이 주소로 꾸미지 않는다. 별도 파티 census로 전체 구성원을 판별하는 독립 보호는 아직 없다. |
| 살보 hook 플래그가 clear 뒤 남음 | 확정 결함 | clear 뒤 다음 월드에서 필요한 훅이 다시 등록되도록 상태를 초기화하고, 같은 월드 중복 등록은 막는지 검사했다. |
| 격리 시 수류탄 타이머 누수 | 해당 중앙 경로에서는 재현되지 않음 | 서비스의 참조 제거 뒤 runtime이 actor 세대를 갱신하고 타이머를 취소한다. spawn/impact/fuse 취소, 늦은 callback 무실행, 캡처된 record의 GC 해제를 실제 중앙 경로로 검사했다. |
| 헬기 방향 동기화 래치의 세션 누수 | 확정 결함 | 세션 토큰이 바뀌면 이전 래치를 폐기한다. 동일 세션의 비활성 상태는 유지하고 새 세션에서 다시 시도하는지 검사했다. |
| 스톡 DataTable·아이콘 PAK 덮어쓰기 | 실제 호환성 위험 | 아래 자산별 대조를 완료했다. 현재 데이터가 완전히 동등하지 않아 이번 후보에서 자산을 단순 삭제하지 않았다. |
| 멀티플레이 권한 차단·지원 범위 고지 부족 | 고지 부족 확정, 전투 권한 보강 미완료 | 싱글 실게임 확인, 리슨 호스트 설계 대상·회귀 미검증, 원격 클라이언트·전용 서버 미지원 범위를 배포 안내에 명시했다. 전투 전체에 새 네트워크 권한 게이트를 넣은 것은 아니다. |
| Info BOM·DLL 고지·한국어 전용 changenote | 확정 | BOM 제거, Native 태그와 한영 사용자 안내 추가, 기존 changenote 영어 번역 추가. 게시 ID와 마지막 게시 버전은 보존했다. |
| 큰 서비스 파일·많은 pcall·미호출 코드 | 유지보수 지적 타당, 수량과 제거 가능성은 별도 검증 필요 | 미호출 검색만으로 동적 callback·진단·설정 분기를 데드 코드라고 단정하지 않았다. 공통 Lease 추출, 파일 분할, 대량 삭제는 이번 결함 수정에 섞지 않았다. |
| GC 압력·기관총 빈 폴링 등 성능 수치 | 일부 조사 가치 있음, 이번 검증으로 수치 확정 안 함 | 실제 부하 계측 없이 프레임 드랍 원인·개선율을 주장하지 않는다. `Result.call` 성공 경로 변경은 별도 계약·성능 검증 대상으로 남긴다. |

## 코드 변경과 복구 경계

주요 변경은 [bootstrap](../Scripts/zsf/bootstrap.lua),
[native_target_observer](../Scripts/zsf/combat/native_target_observer.lua),
[dodge_counter](../Scripts/zsf/combat/dodge_counter.lua),
[missile_salvo](../Scripts/zsf/combat/missile_salvo.lua),
[combat observer](../Scripts/zsf/combat/observer.lua),
[runtime](../Scripts/zsf/runtime.lua),
[helicopter service](../Scripts/zsf/helicopter/service.lua),
[voice director](../Scripts/zsf/voice/director.lua)에 있다.

맵 재개 재시도 간격은 250/500/1000ms이며 최대 3회다. 이전 월드 정리가 실패한
경우에는 새 월드에서 옛 UObject 정리를 반복하지 않는다. 오류와 차단 상태를
드러내고 안전하게 정지하는 경계는 유지한다. 따라서 모든 종류의 정리 실패를
자동으로 복구한다고 표현하면 안 된다. 다음 맵 전환은 이전 재시도의 세대를
무효화하므로 복사해 둔 오래된 callback도 새 월드를 다시 재개할 수 없다.

헬기 tick 보호는 예외 한 번으로 스케줄러가 사라지는 문제를 고친 것이다.
tick 내부의 모든 부분 실행을 자동 롤백하거나 반복되는 원인 결함을 해결하는
범용 트랜잭션은 아니다. 반복 예외 로그는 제한하며 맵 로딩 중 tick은 실행하지 않는다.

회피 확률·쿨다운의 정책 변경, 파티 전체 census 보호, 전투의 네트워크 권한 차단은
이번 수정 완료 범위와 구분한다.

## PAK와 PalSchema의 실제 대조

현재 Logic PAK은 198파일이며 다음 스톡 테이블 3개를 포함한다.

- `Pal/DataTable/Item/DT_ItemDataTable`
- `Pal/DataTable/Item/DT_ItemDataTable_Common`
- `PalEditor/DataTable/DT_ItemActorClassDataTable`

Native PAK은 16파일이다. 인간 파라미터 2개, 글로벌 텍스트 2개, 한국어 텍스트
2개 등 테이블 6개와 `T_icon_skill_pal_SphereSaving`, 조이의 맨손 ShooterAnime
각각의 `.uasset/.uexp` 쌍을 포함한다.

현재 PAK 해시는 [1.0.4 자산 provenance](../NativeAssets/Compatibility104/PROVENANCE.json)의
감사본과 직접 대조해 일치를 확인했다. 아이템 덤프 입력과 최종 PAK 재추출본의
자산 6파일도 모두 동일한 SHA256이다. 기존 문서의 PASS라는 문구만 믿고 내용을
동등하다고 처리하지 않았다.

| 대조 대상 | PAK 내용 | 현재 PalSchema 내용 | 판단 |
| --- | --- | --- | --- |
| 두 아이템 테이블의 모드 행 | 각각 2,467행 중 `ZoeMultiGuidedMissileLauncher_NPC` 1행 | 런처와 `ZoeAssaultRifle_NPC` 2개 아이템 정의 | PAK에는 조이 소총 행이 없다. 전체가 같은 정의는 아니다. |
| 런처 탄창 | `MagazineSize=4` | `MagazineSize=8` | 직접적인 값 차이. 어느 값이 실게임에 최종 적용되는지 비교가 필요하다. |
| 런처 피해 계수 | `PhysicalAttackValue=1600` | `AttackValue=1600` | 같은 의도의 값이지만 필드 변환은 PalSchema 등록 계약을 따른다. |
| 런처 이름 | `OverrideName=ITEM_NAME_NPC_WEAPON` | 고유 `Name` 문자열 | 동일한 텍스트 정의가 아니다. |
| 런처 actorClass | Salvo BP의 generated class soft path | 같은 Salvo BP 경로 | 목적 클래스는 같다. Blueprint 자체를 제거하는 작업과 테이블 override 제거는 구분된다. |
| 인간 파라미터 GrassBoss 행 | 이름 `PARTNERSKILL_ZoeSupportFire`, 설명 `PAL_FIRST_SPAWN_DESC_ZoeSupportFire` | 같은 두 값 | 값은 동등하며 현재 빌더도 이 JSON에서 값을 가져온다. |
| 파트너 아이콘 | 스톡 SphereSaving 경로의 그림 교체 | `Human.TextureID=198`만 지정 | PalSchema 파일이 새 텍스처를 등록하지 않는다. PAK 제거만으로 같은 그림을 유지할 수는 없다. |

근거 파일: [런처 Schema](../PalSchema/items/zoe_multi_guided_missile_launcher.json),
[소총 Schema](../PalSchema/items/zoe_assault_rifle.json),
[인간 파라미터 Schema](../PalSchema/raw/human_parameter.json),
[아이콘 Schema](../PalSchema/raw/partner_skill_icon.json),
[인간 파라미터 빌더](../Tools/Build-HelicopterHumanParameterAssets.ps1),
[번역 빌더](../Tools/Build-HelicopterLocalizationAssets.ps1).
읽기 대조 자료는 [9/7 자산 감사 폴더](../Build/Compatibility104AssetAudit-20260907-195719/)의
`LoadFailureReadOnly`, `Verified104-*`, `Logic104Reextract`에 있다.

감사된 현행 Blueprint 12개의 import에서 아이템 테이블 직접 hard import는
발견되지 않았다. 따라서 Blueprint 때문에 테이블 override 제거가 불가능하다고
주장하지 않는다. 반대로 현재 4발/8발·이름·행 목록이 다른 상태에서 “같은 정의니까
빼기만 하면 된다”는 결론도 성립하지 않는다. 다음 자산 비교에서는 Schema 단독의
무기 등록·최종 탄창/피해 값·파트너 UI를 확인하고, 아이콘은 모드 전용 텍스처 경로를
먼저 마련해야 한다. 이번 후보에서 두 PAK와 관련 자산 바이너리는 바꾸지 않았다.

“정본 3중”은 구분이 필요하다. 인간 파라미터·번역 PAK 빌더는 이미 PalSchema
JSON을 입력으로 쓰므로 독립적인 편집 정본이 세 개라는 설명은 정확하지 않다.
런타임 배포에서 전체 테이블과 행 패치가 중복되는 호환성 문제는 여전히 남는다.

충돌은 **같은 전체 자산 경로를 덮는 PAK끼리** 발생한다. PalSchema로 다른 행을
추가하는 모드까지 전부 확정 충돌한다고 확대하지 않는다. 게임 패치도 매번 반드시
재빌드가 필요한 것은 아니다. 덮어쓴 테이블의 내용이나 직렬화 계약이 바뀌면
갱신·재검증해야 하며, 그대로 두면 신규 게임 데이터를 오래된 전체 테이블로 가릴 수 있다.

## 배포 검사 보강

[.luacheckrc](../.luacheckrc), [설치 도구](../Tools/Install-LuaLint.ps1),
[린트 검사](../Tools/Test-LuaLint.ps1)를 추가했다. 설치 도구는 지정한 luacheck
1.2.0 다운로드의 SHA256을 확인한다. 규칙은 `only = { "0", "1" }`이다.
구문·미정의 전역 읽기/쓰기·읽기 전용 전역 쓰기를 출하 검사에서 거부한다.
미사용 지역 변수, 스타일, 모든 pcall 반환값까지 검사했다는 뜻은 아니다.
규칙의 의미는 [Luacheck 공식 문서](https://luacheck.readthedocs.io/en/stable/cli.html)를
따른다. 음성의 기본 시계 선택은 지원 Windows CRT에서 `clock`이 경과 시간을
반환한다는 [Microsoft 문서](https://learn.microsoft.com/en-us/cpp/c-runtime-library/reference/clock?view=msvc-170)와
기존 런타임의 사용 방식에 맞췄으며, 플랫폼 전체에서 같은 의미라고 확대하지 않는다.

[Workshop 빌더](../Tools/Build-P2WorkshopRelease.ps1)는 실제 allowlist로 만든
스테이지를 린트하고, [독립 부팅 검사](../Tools/Test-WorkshopBootstrap.lua)를 실행한다.
이 검사는 새 Lua 프로세스의 `package.path`를 스테이지로만 지정하고 `package.cpath`를
비운다. 테스트 mock은 명시된 단일 파일에서 가져오며 생산 모듈이 소스 경로로
fallback하지 못하게 한다. 실제 배포에서 빠지는 두 진단 모듈의 부재를 확인하고,
진단 on/off 각각 부팅·관측 예약·정리 성공을 검사한다.

[Info.json](../Info.json)의 UTF-8 BOM을 제거했다. 빌더는 Info, Workshop tracker,
스테이지 JSON에 대해 BOM과 잘못된 UTF-8을 거부한다. `Native` 태그와
[한영 사용자 안내](../Workshop/README.txt)를 추가하여 DLL 포함 사실, 검증한
게임/선행 모드 버전, 지원 범위, 남은 스톡 자산 충돌을 고지한다. 이 안내는 배포
`README.txt`로 포함된다. DLL을 별도로 설치해야 하는 가짜 의존성은 추가하지 않았다.
Workshop changenote에는 기존 내용의 영어 번역을 추가했으며 게시 상태는 변경하지 않았다.

## 검증 결과와 후보

- 이전 실제 배포 스테이지를 새 전역 검사로 확인: 미정의 `unwrap` 8건 검출.
- 수정 소스 39파일 및 후보 스테이지 Lua 36파일: 선택한 전역·구문 규칙 경고 0.
- Lua 구문 98파일, standalone 검사 48개, 새 회귀 4개를 포함한 통합 검사 69개: 최종 PASS.
- 실제 스테이지의 독립 부팅: 진단 on/off 모두 부팅·관측 예약·정리 PASS.
- JSON 15개 파싱 PASS. BOM 및 잘못된 UTF-8 반례 2개 거부. PowerShell 구문·diff 검사 PASS.
- 전투 회귀에는 로드된 몽타주 분기, wrapper 플래그 복구, 두 차례 월드 훅 등록,
  전달된 파티 주소 보호, 격리 타이머·캡처 참조 해제를 포함한다.
- 수명 회귀에는 맵 정리 실패/예외, 독립 서비스 정리 예외, 일시/지속 재개 실패,
  오래된 재시도 무효화, 브리지 로깅, 훅 해제 재시도, 두 tick 스케줄 경로,
  세션별 방향 동기화 초기화를 포함한다.

관련 테스트: [전투](../Scripts/tests/p2_combat_review_regression_test.lua),
[수명·복구](../Scripts/tests/p3_review_lifecycle_recovery_test.lua),
[진단 누락](../Scripts/tests/p2_optional_diagnostics_test.lua),
[음성 시계](../Scripts/tests/p2_voice_clock_test.lua).

최종 후보 ZIP:
[ZoeSupportFire-0.9.52-Workshop.zip](../Build/ReviewAudit-20260908/FinalPackage/ZoeSupportFire-0.9.52-Workshop.zip).
57파일이며 SHA256은
`AAE315EF41E83AA6A7F549C94E27FDA5B39333478815E364D7E01CAD1D8B8B50`이다.
이름과 버전은 현재 개발 기준을 유지했으며 새 버전 게시 완료를 뜻하지 않는다.

## 로컬 적용·실게임 결과와 한계

전용 월드 `조이 vs 릴린 모드 테스트`에서 PID 21008, Runtime adapter session
`1788820391-222929`로 07:34~07:40 KST에 확인했다.

- 조이 소환·파트너 UI, 헬기 소환/탑승/하차 각각 2회 성공. 조이 소총·대기 AI와
  사격/트리거 false 복귀를 화면·로그·하차 후 Runtime 조회로 확인했다.
- 실제 LMB 1초 입력에 기관총 발사 dispatch 18회, 사격 루프 취소·트리거 해제 성공.
  적 명중/피해 18회라는 의미는 아니다. 사격을 놓은 뒤 하차했으며 사격 유지 하차
  시험으로 계산하지 않는다.
- 동일 프로세스에서 타이틀 복귀 후 같은 월드 재진입 1회, 새 플레이어·조이 주소와
  재소환 성공. 두 게임 월드에서 자산 55개 warmup 완료, native ready 및 맵 pre/post
  성공 결과를 확인했다. 맵 pre 정리 뒤 action_count=0이다.
- 이번 UE4SS 로그의 `ZSF|level=ERROR` 0, Fatal/AV 문자열 0, 실행 중 CTD 0.
  시작부터 있던 '직전 플레이 오류' 안내가 타이틀마다 표시됐으며, 이번 실행의
  크래시로 집계하지 않는다. 07:40 정상 UI 종료 후 게임 프로세스 부재를 확인했다.

실게임 대상은 첫 후보
`3C42AB98A9E6F344BD3031F4F69BA80BD2D5A738D6B61469F59479D1BE221D67`이었다.
종료 후 두 `unwrap` helper의 table 전용 제한을 제거하여 실제 UE4SS userdata
getter도 처리하도록 보강했다. 실제 Lua userdata fixture로 true/false 반환,
근접 몽타주·구르기 플래그와 타 기능의 소유 상태를 검사했고, 전체 자동 검사와
독립 배포 부팅 검사를 다시 통과한 것이 위 최종 ZIP이다. 이 마지막 두 helper
보강에 대해 실게임 전투를 추가 실행한 것은 아니다.

변경된 런타임 8파일·Info·안내문만 로컬 설치 세 곳에 적용했다. 최종 helper는
그중 두 파일만 다시 갱신했다. DLL·두 PAK·PalSchema는 기존 값 그대로다.
진단용 main.lua INFO 세 곳은 기존 WARN 원본 바이트로 복원했고, 임시 Inspector
enabled 표식만 제거했다. 설치 검사에서 발견된 ZoeSupportFire 중복 등록은
백업 후 앞쪽 1행만 제거하여 Blueprint loader 뒤의 단일 등록을 보존했다.
그 결과 소스·설치 회귀 검사가 통과했다. 중복이 생긴 원인은 이번에 규명하지 않았다.

최종 ZIP 57개 항목의 실제 압축 해제 스트림 해시=stage 일치, Lua 36개
source=stage 일치, 설치 세 곳의 payload 각각 56/56 일치다. 각 설치의 기존
Workshop tracker는 보존하여 비교에서 제외했고 실제 게시를 수행하지 않았다.

근거: [최종 검증 JSON](../Build/ReviewAudit-20260908/final-verification.json),
[실게임 로그](../Build/ReviewAudit-20260908/UE4SS-live.log),
[Runtime 조회 영수증](../Build/ReviewAudit-20260908/runtime-receipts.json),
[전체 자동 검사](../Build/ReviewAudit-20260908/final-full-stability.log),
[최종 설치 검사](../Build/ReviewAudit-20260908/final-installed-check-after-dedup.log).
[헬기 회귀 기록](01_HELICOPTER_REGRESSION_LEDGER.md)에도 결과를 이어 기록했다.

이번 실게임은 실제 미사일 4발·20% 회피/수류탄 전투 횟수, 멀티플레이,
Schema 단독 자산 호환성, 성능 향상을 새로 입증하지 않는다. 다음 전투 확인은
같은 전용 월드에서 근접 교전 중 사격 지속, 살보 4발, 구르기/수류탄과 살보 후
전투 복귀를 본다. 쿨다운 무굴림 무효화는 현재 의도대로 남아 있다.
