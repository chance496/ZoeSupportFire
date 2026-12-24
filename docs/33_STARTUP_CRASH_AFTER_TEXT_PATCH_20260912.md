# 0.9.54 시작 충돌과 0.9.55 등록 방식 변경 / 2026-09-12

## 현재 상태: 0.9.55 설명 UI 사용자 확인 / 최종 패키지·로컬 적용 완료

후속 상태: 사용자가 창작마당 구독으로 비교하려고 로컬 모드 전체 비활성화를 요청했다. 아래의 직접 로컬 적용본은 현재 실행 경로 밖에 보관했다. 소스·0.9.55 배포 ZIP·구독 설정은 유지한다. [2026-09-12 비활성화 기록](34_WORKSHOP_ONLY_20260912.md).

사용자는 개별 raw 항목을 계속 차단하기보다 텍스트 처리 방식을 바꾸자고 요청했다.
이에 따라 아래의 초기 증거 수집 계획보다 구조 변경을 우선했다. 0.9.55 첫 후보는
조이의 PalSchema raw 5개와 translations 6개를 모두 빈 객체로 유지하고, 문구는
조이 UI에 직접 제공하며 필요한 두 파트너 행은 월드 준비 후 Lua로 등록한다.
아이템 등록 두 파일과 기존 DLL·PAK는 유지한다.

첫 로컬 실행은 이전 설치 백업이 복원되어 신구 코드가 섞였으므로 후보 검증으로
사용하지 않는다. 이를 바로잡은 두 번째 실행에서는 새 등록 경로의 파트너 실행
조건과 헬기 탑승 준비가 확인됐다. 그러나 사용자가 확인한 화면에서 이름·아이콘은
정상이었고 설명은 기본 인간 설명으로 남았다. 따라서 첫 0.9.55 후보의 설명 UI는
FAIL이며, 실제 화면이 사용하는 설명 포맷 함수 두 개에 대한 후속 보완 대상이다.
실게임 종합 PASS나 다른 PC의 간헐적 시작 충돌 해결로 확대하지 않는다.

### 최종 후속 결과

- 현재 게임 PAK의 상세/팰박스/툴팁 그래프가 `GetFormatedFirstActivatedInfoText` 및 `GetFormatedFirstActivatedInfoTextFixedRank`를 사용하는 것을 확인했다. 두 native post hook에서 조이만 판정해 기존 다섯 언어 설명을 직접 반환한다. 일반 경로는 실제 `GetIndividualCharacterParameterByIstanceID`와 `GetCharacterID`로 확인하며 공용 텍스트 행을 다시 만들지 않는다.
- PID 8848의 `01:32:43.604`에 `helicopter_partner_ui_description_overridden`, `character_id=GrassBoss`, 한국어 헬기 설명을 확인했고 사용자도 **“헬기 설명이 정상으로 보여요”**라고 답했다. 앞선 전용 테스트 월드 확인과 구분하여 UI 보완 PASS로 기록한다. `Build/StartupRouteRewrite-20260912/ui-confirmed-8848.log` 보존.
- 같은 실행의 메뉴 복귀에서 기존 `250 * 2 ^ n` 식이 float를 생성해 UE4SS의 정수 예약 API가 거부하는 오류 1건을 발견했다. `math.floor`로 정수를 전달한다. 정수 타입 회귀 검사는 수정 전 FAIL, 후 PASS이며 최종 1행 보완은 새 게임 실행 없이 자동 검사로 확인했다. 다음 실제 맵 진입은 정상 복구됐지만 그 사실을 오류 부재로 오해하지 않는다.
- 최종 전체 검사: Lua 구문 117개, 독립 65개, 통합 76개 PASS; source 헬기·PAK·native 계약·배포 38 Lua lint 및 bootstrap PASS. 다섯 언어·다른 캐릭터·비활성·lookup 실패·두 formatter의 실제 BP 인자 순서를 검사했다.
- 최종 ZIP: `Release/ZoeSupportFire-0.9.55-Workshop.zip`, SHA256 **D8818CD7CE8F577790AFBB27F9ABC32BE4A93687531835E3A6434E7F2DF4F40F**. 파일 59개. `FinalPackage`에서 별도로 재빌드해 이전 stage에는 변경된 runtime 파일만, 그 앞 UI 보완에는 service 파일만 교체했다. 후보 ZIP들은 `before-description-fix` 및 `before-integer-delay-fix`에 보존한다.
- Native/Win64의 관련 파일과 활성 Schema만 적용했다. 상세 INFO 로그를 WARN으로 복원하고 profiler OFF·Inspector OFF·게임 OFF로 정리했다. Inspector의 이번 빈 활성 표시 파일은 삭제 대신 `enabled.txt.disabled-after-zoe-text-20260912`로 보존했다. 소스 DLL과 두 PAK, 세이브는 변경하지 않았다.
- 구독 해제 후 `PalModSettings.ini`에는 조이 공식 등록 항목이 없고 ManagedMods/조이도 없다. UE4SS 로컬 등록은 활성이라 실게임에서 모드가 작동했다. 전체 설치 게이트는 정확히 `pal_mod_zoe_not_enabled_once actual=0` 한 항목 FAIL이며 다른 설치 내용 검사에 오류는 없었다. 사용자 구독 해제 상태를 임의로 재등록하거나 이 검사 실패를 숨기지 않았다. 소스/패키지 검증과 직접 로컬 적용 증거를 별도로 기록한다.
- 다른 PC의 시작 충돌 재시험은 아직 없다. 공용 raw·번역 등록 경로를 제거한 구조적 이점과 원격 크래시 해결 증명은 구분한다. 이번 변경에는 전투 중 새 반복 작업이 없지만 상세 검증 로그의 성능 영향과 사용자가 말한 끊김 원인은 실측하지 않았으며 무관하다고 단정하지 않는다.
이 문서의 뒤쪽 0.9.54 분석과 당시 무수정 상태는 이 구조 변경 전의 조사 기록이다.
아래 초기 0.9.55 ZIP 해시 역시 최종 배포 승인을 뜻하지 않으며, UI 보완 후의
산출물·검증·실게임 결과는 별도 후속 기록으로 구분한다.

## 사용자 결과와 판단

사용자는 수정본을 직접 창작마당에 업로드하고 구독한 뒤에도 시작 충돌이 났다고
보고했다. 00:39:32와 00:39:56의 큰 덤프 두 개, 같은 두 사건의 UE 크래시 자료를
제공했다. 이 결과로 0.9.54를 시작 충돌의 충분한 해결책으로 볼 수 없다. 앞선 약
8회 무재현은 유지하되 해결 판정으로 사용하지 않는다.

0.9.54 로컬 배포 stage의 `.workshop.json`도 last_published_version=0.9.54를 기록한다.
이것과 사용자 게시 보고는 보존하지만, 원격 PC가 실제 읽은 Schema 해시의 확인을
대신하지 않는다. 이번 자료에는 UE4SS.log, 설치 상태, 실제 raw JSON은 없다.

## 원래 실패 경로

| 사건 | 원래 UE 덤프에서 확인한 경로 | 직접 실패 |
|---|---|---|
| 09-11 21:47 | PalSchema 복합 테이블 → 기존 행 EditRow → FText 대입 | 이전 참조 정리, EXE+0x1d112b5, 쓰기 0x1000000008 |
| 09-12 00:39:32 | PalSchema 일반 테이블 → 새 행 AddRow → FText 생성 | 작은 메모리 할당, EXE+0x33e8bba, 읽기 0x100 |
| 09-12 00:39:56 | PalSchema 일반 테이블 → 새 행 AddRow → 속성 이름 변환 | 작은 메모리 할당, EXE+0x33e8bba, 읽기 0x2d300000000 |

두 새 사건 모두 GameThread, UE 덤프의 프로세스 수명 약 6초다. XML의
SecondsSinceStart=0을 실제 경과 시간으로 사용하지 않는다.

첫째는 일치하는 UE4SS PDB로 `FText::FText` 및
`UKismetTextLibrary::Conv_StringToText`, 둘째는 `FField::GetName`, `FName::ToString`을
확인했다. 두 번째는 속성 이름을 얻는 도중이므로 해당 JSON 값 자체가 FName이라는
뜻은 아니다. PalSchema +0x75980/+0x7606f는 실제 DLL과 0.6.7 소스의 AddRow 경로,
+0x7737d는 일반 테이블 경로와 일치한다.

실패 명령은 작은 메모리 블록 목록에서 다음 주소를 읽는 `mov rax,[rsi]`다.
덤프에서 목록 머리가 각각 0x100/0x2d300000000으로 유효하지 않음을 확인했다.
메모리 할당 시 이미 잘못된 상태를 만난 것이며, 이를 처음 훼손한 쓰기/해제나
담당 모드까지 이 명령 하나로 특정할 수 없다. EXE에는 전체 PDB가 없어 가까운
공개 심볼인 ImPlot/AK/ags를 실제 함수명으로 쓰지 않는다.

## 큰 덤프만 보면 놓치는 점

큰 UE4SS 덤프의 `.ecxr`는 작은 UE 덤프와 같은 RIP/실패 주소/할당기 상태를
가지지만 RSP와 일부 레지스터가 다르다. 첫 사건은 UE RSP=0x36db7b9e0,
큰 덤프 RSP=0x36db7ef60이다. 둘째는 UE RSP=0xe93a17be20,
큰 덤프 RSP=0xe93a17ef80이다.

큰 덤프의 호출자는 설정 저장 문자열 nowrite/MultiprocessSaveConfig를 참조한다.
이는 크래시 처리 중 같은 손상 상태에서 발생한 후속 실패와 부합한다. 원래
스택 영역도 뒤의 처리에 덮여 있어 RSP만 바꿔 원래 호출을 복원할 수 없다.
원래 실패 경로 판단에는 작은 UE 덤프와 XML의 일치하는 스택을 사용하고,
큰 덤프는 남아 있는 메모리 자료를 보충하는 데 사용한다. 두 컨텍스트를
동일한 것으로 합치지 않는다. 초기의 큰 덤프만 본 'PalSchema 프레임 없음'은
원래 실패의 분류로 사용하지 않는다.

## 남긴 raw 항목과 PalSchema 수명 검사

현재 게임 Pal-Windows.pak에서 DT_PartnerSkill/DT_PartnerSkillParameter를 직접
추출해 현재 1.0.4 매핑으로 해석했다. DevName, SkillName,
ActiveSkill_MainValue_Overview_EditorOnly는 FName이다. 이름/설명 override ID도
현재 게임 검증 자료에서 FName이다. 나머지 실제 지정 값은 수치/불리언/열거형/
구조체/빈 배열이다. 빈 텍스트·아이콘 파일에는 지정 값이 없다.

따라서 정상 0.9.54의 남은 조이 raw 항목만으로 첫 새 FText 생성 스택이 설명되지
않는다. 원격에 다른 내용/추가 raw가 있는지, 이전 손상으로 속성 정보가 달라졌는지는
아직 모른다. 사용자의 업데이트 적용을 부정하거나 구형 파일 잔류로 단정하지 않는다.

PalSchema 0.6.7의 FManagedStruct는 실제 DLL에서도
Malloc(GetStructureSize) → InitializeStruct(1) → 속성 적용 → AddRow →
DestroyStruct(1) → Free 순서를 확인했다. 새 충돌은 현재 임시 행의 속성 적용 중이며,
해당 행의 테이블 삽입/소멸 전이다. 초기화 호출이 빠졌거나 그 임시 행이 이미
해제됐다고 주장할 근거가 없다. 이전 작업, 반영된 구조체 정보/UE4SS 구현,
다른 코드의 메모리 손상까지 배제한 결과는 아니다.

공식 소스와 실제 DLL 대응 근거는
`Build/SubscriptionCrash-20260912/context_raw_route_audit.md`에 있다.
[PalSchema 0.6.7 raw 처리](https://github.com/Okaetsu/PalSchema/blob/0.6.7/src/Loader/PalRawTableLoader.cpp),
[관리 구조체](https://github.com/Okaetsu/PalSchema/blob/0.6.7/src/SDK/Structs/Custom/FManagedStruct.cpp).

## 복원한 것과 남은 한계

두 새 사건의 게임·UE4SS·PalSchema PE 식별 정보와 문제 PC 환경은 이전 자료와
같다. 새 덤프의 로드 모듈 목록에는 조이 DLL이 보이지 않는다. 이것은 Schema
데이터의 설치/로드 여부나 모드 활성 여부를 대신하지 않는다.

표/행/속성의 FName 인덱스와 테이블 객체 일부는 남아 있다. 둘째는 표 0x16ae0c,
행 0x5d3185, 속성 0x569045와 속성 길이 8을 확인했다. 이름풀, JSON과 문자열
페이지가 두 종류의 덤프 모두에 빠져 있어 정확한 이름/파일을 복원하지 못했다.
첫 큰 덤프에 DT_SkillNameText_Common 문자열은 남아 있지만 활성 raw/현재 처리
테이블이라고 연결할 수는 없다. 8글자라는 이유만으로 TextData를 확정하지 않는다.

## 초기 다음 비교: 이후 구조 변경을 우선

초기 덤프 분석 직후에는 기존 텍스트 우회를 유지하고 문제 PC가 실제 읽는 파일을
비교할 계획이었다.
기존 수집기에 각 조이 설치본의 Info/Schema JSON, 실제 활성 Schema, 현재 UE4SS.log를
함께 보존하는 기능을 더해 한 ZIP으로 전달할 수 있게 준비했다. 파일 복사 해시를
확인하고, 게임/모드/설정/세이브는 변경하지 않는다. 충돌 뒤 다음 실행 전에
캡처하는 것이 로그와 해당 실패 회차를 연결하는 데 유리하다.

결과에서 원래 raw 내용이 발견되면 게시 원본/구독 캐시/실제 설치 중 어디서
다른 파일이 사용됐는지 먼저 좁힌다. 정상 raw가 확인되면 다른 Schema 또는
더 앞선 메모리 손상을 비교할 근거로 삼는다. 원격 파일을 확인하지 않은 채
전투 코드·PAK를 롤백하거나 임의의 추가 필드를 제거하지 않는다.

이 초기 덤프 분석 단계에서는 모드 source/릴리스/활성 설치/세이브를 추가 수정하지 않았다.
0.9.54 ZIP SHA256은 `46E37DCE37C41EB90067B9C2DBFDE1E3FA8D557F8DF1CD0202226D0B07603861`,
텍스트 빈 객체 SHA256은 `CA3D163BAB055381827226140568F3BEF7EAAC187CEBD76878E0B63E9E442356`로
유지한다. 새 실게임 PASS는 없다.

후속 사용자 요청으로 다음 작업은 아래의 0.9.55 구조 변경과 실게임 비교로
바뀌었다. 수집 도구는 원격 설치 상태를 확인할 보조 수단으로 남기며, 도구 실행이나
회신을 먼저 요구해 구조 변경을 중단하는 방식으로 사용하지 않는다.

## 0.9.55 첫 후보: 시작 중 테이블 등록에서 분리

- 이전에 배포한 raw 5개·translations 6개 경로는 삭제하지 않고 모두 `{}`로 유지한다.
  구독 업데이트가 이전 파일을 치환할 수 있게 하며, 두 폴더 아래의 다른 JSON/JSONC에
  내용이 옮겨져도 배포 검사가 거부한다. 소총·미사일의 items 두 파일은 그대로다.
- 한국어·영어·일본어·중국어 간체·러시아어 문구는 기존 Lua 언어 선택과 조이 전용
  UI 결과에 직접 FText를 반환하는 경로를 사용한다. 기관총 표시도 번역 테이블 조회
  없이 같은 언어 문구를 사용한다. 공용 텍스트 DataTable이나 인간 행의 설명 ID를
  시작 중에 수정하지 않는다.
- `Scripts/zsf/partner_data.lua`는 DT_PartnerSkill와 DT_PartnerSkillParameter의
  ZoeSupportFire 두 행만 등록한다. 현재 게임의 테이블·행 구조체·속성 형식·열거형을
  확인하고 두 테이블 모두 사전 검사한 뒤 누락된 행을 추가한다. 이미 존재하는 행과
  추가 후 다시 읽은 행의 값도 검증하며, 충돌하는 행을 덮어쓰거나 삭제하지 않는다.
- 등록은 기존 지연 bootstrap의 게임 스레드·플레이어/월드 준비 조건 뒤에 수행한다.
  제목 화면에서는 대기하고 준비 실패 시 재시도한다. 리로드·맵 전환에서는 현재
  객체를 다시 확인하며 이전 행 포인터를 보관하지 않는다.
- 소환·승하차·기관총·무소모 SP·미사일 4발·회피 수류탄의 기존 동작을 보호 대상으로
  유지한다. 이 후보는 DLL과 두 PAK를 다시 만들지 않았다.

첫 후보의 검사 결과는 Lua 구문 117개, 독립 시험 65개, 통합 76개 항목 PASS다.
소스 헬기·PAK 계약, 배포 Lua 38개 구문/lint 및 bootstrap도 통과했다. 시작 경로
검사는 정상 1/위험 11 fixture, 설치 백업 검사는 허용 11/거부 5 fixture가 통과했다.
이 모의 검증은 아래 실게임에서 확인된 설명 UI 누락을 잡지 못했으므로 UI 검증
완료 근거로 사용하지 않는다.

첫 패키지는 59파일·Lua 38개이며 초기 ZIP SHA256은
`476870D3D88173F3F5CCF234DE016E6DB11D51BF675C8AD80A91BFB29D42B439`다.
이는 설명 UI 보완 전 후보의 식별자다. 후속 수정 후 ZIP 해시는 달라져야 하며
최종 배포본 해시로 인용하지 않는다. DLL은
`58CA4DD8EEA2C726D757B3167A913F54B2EE009DBB067751941517210CB54E10`,
Logic PAK는 `CF3061662BC9E79F3ACD8268390ECB7CD474B4C666CFAEFDF33AD84A83331D17`,
Native PAK는 `1EF9AC1853E301E630C98F4B0805BD4FDF8464046AD87C222148183729473016`으로
직전 기준을 유지했다. 이 후보를 창작마당에 게시한 것으로 기록하지 않는다.

## 첫 실행: 이전 로컬 백업 복원으로 후보 비교 무효

01:17:49에 관련 파일만 백업·적용한 뒤 01:17:59의 PID 31576 실행에서는 NativeMods의
bootstrap, deferred_bootstrap, runtime, helicopter/service 네 Lua가 이전 내용으로
돌아갔다. 활성 Schema 10개도 복귀했고 검증용 INFO main은 WARN으로 돌아갔다.
Info의 0.9.55, 새 partner_data 모듈과 Win64 쪽 후보 파일은 남아 신구 파일이 섞였다.

사용자는 이 실행에 문제가 없었고 게임을 종료했다고 말했다. 이는 PC를 종료했다는
뜻이 아니다. 파일 혼합을 확인했으므로 이 관찰을 새 등록 방식의 성공으로 집계하지
않는다.

01:00:36에 수집한 설치 목록에는 Native 백업 38개와 활성 Schema 백업 13개가 있었다.
실행 후 51개가 모두 없어졌고, 되돌아간 네 Lua의 해시는 각
`20260911-220418.lua.bak`의 당시 해시와 정확히 일치했다. 적용 직전 별도 보존한 네
파일의 해시와도 일치한다. ManagedMods/ZoeSupportFire가 사라지고 PalModSettings의
활성 목록에서 조이가 빠졌으며, 창작마당 캐시에는 빈 Scripts 디렉터리만 남았다.

이 자료는 시작 시 구독 해제에 따른 설치 정리가 이전 로컬 백업을 복원·소비한
설명과 강하게 일치한다. 과거 공식 manifest에서도 같은 원본 경로와 timestamped
백업의 복원 매핑을 확인했다. 다만 이번 복원을 수행한 프로세스의 파일 작업 기록과
해당 시점의 현행 manifest 사본은 없어 행위자 자체를 직접 확정하지 않는다.
이 로컬 설치 변화는 앞선 다른 PC 시작 충돌의 원인 확정과 별개다.

## 두 번째 실행: 새 등록과 탑승 준비 확인, 설명 UI 실패

관련 Native Lua 네 파일과 활성 Schema 열 파일을 다시 후보 내용으로 맞춘 뒤
01:22:30 무렵 PID 17128로 실행했다. Native bootstrap은 후보 해시
`140317DBDD65A5A7D2B615AA8415F50960F1CB0243A5BE065CC7A514E6A71D2C`와 일치했고,
실제 활성 partner_skill.json도 `{}`였다. 사용자는 전용 월드
`조이 vs 릴린 모드 테스트`임을 확인했다.

- 01:23:21 로그에 새 runtime_started가 기록됐다.
- 01:23:29 파트너 컴포넌트는 skill_name=ZoeSupportFire이며 can_exec,
  can_exec_coop, player_trigger, has_active_skill, toggle이 모두 true,
  restricted=false, verified=true였다.
- 01:23:44 기관총 컴포넌트·탑승 SP 준비와 helicopter_mounted_combat_ready가
  기록됐다. 이 로그만으로 모든 사격·승하차·재진입 회귀 검증까지 완료했다고
  판정하지 않는다.
- 사용자 화면에서는 파트너 이름 `헬기 탑승 Lv2`와 아이콘이 정상이었으나 설명은
  `인간은 팰...`로 시작하는 기본 설명이었다. 설명 문구 유지 요구는 FAIL이다.

현재 UI 자산의 호출 경로를 확인하니 해당 설명 화면은 GetPalFirstActivatedInfo
getter 대신 `PalUIUtility:GetFormatedFirstActivatedInfoText` 및
`GetFormatedFirstActivatedInfoTextFixedRank`를 사용했다. 기존 getter만 대상으로 한
모의 시험은 이 실제 화면 경로를 다루지 못했다. 두 네이티브 포맷 함수에서 조이의
출력만 바꾸는 보완과 실제 화면 재확인이 다음 비교다. 원래 문자열 테이블 수정으로
돌아가거나 전체 코드·릴리스를 롤백하는 방식은 사용하지 않는다.

두 번째 실행의 부분 성공과 UI 실패를 분리해 보존한다. 원격 PC의 시작 충돌 해결,
모든 화면·언어·맵 재진입 또는 전투 동작의 종합 PASS는 아직 확정하지 않는다.

## 보존 자료

초기 덤프 분석 자료는 `Build/SubscriptionCrash-20260912/` 아래에 있다.

- inputs.json: 원본 3파일의 크기/해시, 사본 해시 일치.
- UECrashes/: 경로 검증 후 풀어 놓은 두 UE 크래시 폴더.
- context_pair_evidence.md, context_xml_summary.json: 사건/컨텍스트 대응.
- context_tinystack_1.txt, context_tinystack_2.txt: 원래 UE 예외 스택.
- dump1_initial.txt, dump1_threads-code.txt, dump1_original-frames.txt: 첫 사건의 큰/작은 스택·명령어.
- dump1_name-search.json, dump1_heap-keys.txt, dump1_fname-resolve.txt: 이름/heap 복원 시도와 누락.
- dump2_analysis.md 및 dump2_*: 둘째 원래/후속 실패, 할당기 상태와 복원 한계.
- context_raw_route_audit.md, context_raw_field_types.json, context_current_assets/: 현재 데이터 형식과 관리 구조체 감사.

구조 변경과 로컬 비교 자료는 `Build/StartupRouteRewrite-20260912/` 아래에 있다.

- full-stability-final.log, helicopter-source-gate-final.log, build-0.9.55.log: 첫 후보의 자동 검사와 초기 패키지 결과.
- text-route-gate-ps51.log, text-route-gate-pwsh.log, retired-schema-backup-gate-ps51.log: 시작 경로와 설치 백업 fixture 결과.
- applied-20260912-011749/: 관련 파일 적용 직전 백업, deployment-plan.json, 검증용 임시 설정 기록.
- after-launch-drift.json, user-run-mixed-31576.log: 첫 실행의 네 Lua 해시 차이와 혼합 설치 실행 로그.
- 백업 존재·해시의 실행 전 근거는 `Build/SubscriptionCrash-20260912/StartupEvidenceKit/results/20260912-010036-693/installation-state.json`이다.
- 두 번째 PID 17128의 이벤트는 당시 Native UE4SS.log에서 확인했다. 별도 보존본과 후속 UI 수정의 최종 검사·해시는 마무리 기록에 추가한다.
