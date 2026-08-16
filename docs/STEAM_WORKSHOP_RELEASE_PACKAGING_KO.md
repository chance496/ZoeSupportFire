# Palworld Steam 창작마당 릴리즈 패키징 매뉴얼

## 1. 목적

이 문서는 Palworld 모드의 **개발 원본을 Steam 창작마당과 공식 모드 로더가 인식하는 릴리즈 패키지로 변환하는 표준 절차**를 설명한다.

특정 모드, 기능, 버전, PC 경로에 의존하지 않는다. 프로젝트별 값은 아래 자리표시자로 표현한다.

| 자리표시자 | 의미 |
|---|---|
| `<PROJECT_ROOT>` | 모드 개발 원본 폴더 |
| `<RELEASE_ROOT>` | 릴리즈 출력 폴더 |
| `<PACKAGE_NAME>` | `Info.json`의 패키지 이름 |
| `<VERSION>` | 새 릴리즈 버전 |
| `<WORKSHOP_ROOT>` | Steam의 Palworld 창작마당 콘텐츠 폴더 |
| `<WORKSHOP_ITEM_ID>` | 해당 창작마당 항목 ID |

업로더에서 게시 버튼을 누르는 방법이 아니라 다음 과정을 다룬다.

```text
개발 원본 선별
→ 공식 설치 규칙 작성
→ 릴리즈 폴더 조립
→ 정적 검사
→ 깨끗한 설치 검사
→ 창작마당 항목 폴더에 전달
```

## 2. 공식 로더가 지원하는 패키지 유형

한 패키지에서 여러 유형을 함께 사용할 수 있다.

| 유형 | 용도 | 게임 설치 기준 위치 |
|---|---|---|
| `Lua` | UE4SS Lua 모드 | `Mods\NativeMods\UE4SS\Mods\<PACKAGE_NAME>` |
| `LogicMods` | Blueprint 및 로직 PAK | `Pal\Content\Paks\LogicMods` |
| `Paks` | 리소스 교체 PAK | `Pal\Content\Paks\~WorkshopMods` |
| `PalSchema` | PalSchema용 데이터 | `Mods\NativeMods\UE4SS\Mods\PalSchema\mods\<PACKAGE_NAME>` |
| `UE4SS` | UE4SS 코어 패키지 | `Mods\NativeMods\UE4SS` |

프로젝트에서 실제로 사용하는 유형만 선택한다. 빈 유형 폴더나 사용하지 않는 설치 규칙은 추가하지 않는다.

## 3. 입력과 출력

### 3.1 개발 원본

개발 원본에는 런타임 파일 외에도 다음 항목이 있을 수 있다.

- 소스 코드
- 테스트와 mock
- 빌드 도구
- 중간 산출물
- 백업 파일
- 로그와 검증 기록
- 여러 실험용 PAK
- 문서와 참고 자료

개발 원본 전체를 릴리즈로 복사하지 않는다.

### 3.2 릴리즈 패키지

릴리즈 패키지는 실행에 필요한 파일과 창작마당 메타데이터만 포함한다.

복합 패키지의 일반적인 예:

```text
<PACKAGE_NAME>-<VERSION>-Workshop\
├─ Info.json
├─ .workshop.json
├─ thumbnail.png
├─ Scripts\             # Lua 유형을 사용할 때만
├─ LogicMods\           # LogicMods 유형을 사용할 때만
├─ Paks\                # Paks 유형을 사용할 때만
└─ PalSchema\           # PalSchema 유형을 사용할 때만
```

## 4. 패키징 전 범위 확정

패키징 전에 이번 릴리즈에서 제공할 기능과 구성요소를 확정한다.

프로젝트별 릴리즈 프로필에는 최소한 다음 내용을 기록한다.

```text
패키지 이름
새 버전
사용할 설치 유형
필수 런타임 진입점
필수 PAK
필수 데이터 파일
외부 의존 패키지
포함할 기능
제외할 기능
검증 방법
```

프로젝트별 결정은 이 범용 매뉴얼이 아니라 각 프로젝트의 릴리즈 프로필이나 체크리스트에 둔다.

## 5. Info.json 작성

`Info.json`은 패키지 루트에 하나만 둔다. 이 파일이 있어야 공식 모드 로더가 해당 폴더를 모드 패키지로 인식한다.

기본 형태:

```json
{
  "ModName": "<DISPLAY_NAME>",
  "PackageName": "<PACKAGE_NAME>",
  "Thumbnail": "thumbnail.png",
  "Version": "<VERSION>",
  "DebugMode": false,
  "MinRevision": 00000,
  "Author": "<AUTHOR>",
  "Dependencies": [],
  "Tags": [],
  "InstallRule": []
}
```

### 5.1 필드 규칙

| 필드 | 규칙 |
|---|---|
| `ModName` | 사용자에게 표시할 이름 |
| `PackageName` | 설치 폴더와 활성화 식별자로 사용하며 영문과 숫자만 사용 |
| `Thumbnail` | 패키지 안에 실제로 존재하는 이미지 경로 |
| `Version` | 업데이트마다 변경할 문자열 |
| `DebugMode` | 일반 릴리즈는 `false` |
| `MinRevision` | 지원할 최소 Palworld 리비전 |
| `Author` | 제작자 이름 |
| `Dependencies` | 필요한 다른 모드의 정확한 `PackageName` 목록 |
| `Tags` | 실제 구성과 맞는 공식 태그 목록 |
| `InstallRule` | 포함 파일과 설치 유형의 대응 규칙 |

`DebugMode=false`이면 공식 로더는 현재 설치 버전과 창작마당 패키지의 `Version` 문자열이 다를 때 다시 설치한다. 내용이 바뀐 업데이트는 반드시 버전을 변경한다.

### 5.2 설치 규칙 예시

Lua:

```json
{
  "Type": "Lua",
  "Targets": [
    "./Scripts"
  ]
}
```

LogicMods:

```json
{
  "Type": "LogicMods",
  "Targets": [
    "./LogicMods/"
  ]
}
```

Paks:

```json
{
  "Type": "Paks",
  "Targets": [
    "./Paks/"
  ]
}
```

PalSchema:

```json
{
  "Type": "PalSchema",
  "Targets": [
    "./PalSchema/"
  ]
}
```

여러 유형을 사용하면 필요한 객체를 `InstallRule` 배열에 모두 넣는다.

`Targets`는 패키지 루트를 기준으로 한 상대 경로다. 폴더 이름과 대소문자, 마지막 `/`를 실제 패키지 구조와 일치시킨다.

전용 서버도 지원해야 한다면 공식 사양에 따라 별도의 규칙에 `"IsServer": true`를 지정한다.

## 6. .workshop.json 작성

`.workshop.json`은 Palworld Mod Uploader가 사용하는 창작마당 항목 메타데이터다.

```json
{
  "publishedfileid": "<WORKSHOP_ITEM_ID>",
  "changenote": "<CHANGE_NOTE>",
  "last_published_version": "<LAST_PUBLISHED_VERSION>"
}
```

규칙:

- `publishedfileid`는 대상 창작마당 항목 ID다.
- `changenote`에는 이번 패키지의 실제 변경만 기록한다.
- `last_published_version`은 아직 게시하지 않은 새 버전이 아니라 마지막으로 게시에 성공한 버전이다.
- 새 항목은 공식 업로더가 생성한 값을 사용한다.

## 7. 런타임 파일 선별

### 7.1 공통 제외 대상

일반적으로 다음 파일은 릴리즈에서 제외한다.

- 단위 테스트
- mock과 fixture
- 개발 도구
- 로그
- 임시 파일
- 백업 파일
- 증명 전용 코드
- 사용하지 않는 실험 자산
- 중간 빌드 산출물
- 소스 관리 메타데이터

단, 실제 런타임에서 읽는 파일은 이름과 관계없이 포함해야 한다.

### 7.2 Lua 의존성 선별

Lua 패키지는 진입점에서 시작해 `require` 의존성을 재귀적으로 따라간다.

```text
Scripts\main.lua
→ main.lua가 require하는 모듈
→ 각 모듈이 다시 require하는 모듈
→ 의존성이 끝날 때까지 반복
```

선별 규칙:

1. 진입점과 재귀 의존성에 포함된 파일만 복사한다.
2. `require`된 파일이 없으면 빌드를 실패시킨다.
3. 실행 중 동적으로 읽는 설정 파일과 데이터 파일도 별도로 포함한다.
4. 제외하려는 기능이 진입점이나 bootstrap에서 계속 `require`되고 있다면 먼저 연결을 정리한다.
5. 필요한 모듈을 단순히 릴리즈에서 빼면 다른 PC에서 `module not found`로 전체 Lua가 시작되지 않을 수 있다.

모든 릴리즈 Lua 파일에 문법 검사를 실행한다.

```powershell
Get-ChildItem -LiteralPath '<RELEASE_FOLDER>\Scripts' -Recurse -File -Filter '*.lua' |
    ForEach-Object {
        & luac -p $_.FullName
        if ($LASTEXITCODE -ne 0) {
            throw "Lua syntax failure: $($_.FullName)"
        }
    }
```

### 7.3 PAK 선별

릴리즈에는 검증된 최종 PAK만 포함한다.

확인할 내용:

- 선택한 설치 유형과 폴더가 맞는가
- 필요한 자산이 모두 들어 있는가
- 실험용 또는 제외 기능 자산이 남아 있지 않은가
- 같은 목적의 PAK가 중복되어 있지 않은가
- PAK 내부 mount point가 올바른가

`repak`을 사용하는 예:

```powershell
$repak = '<REPAK_PATH>'
& $repak info '<PAK_PATH>'
& $repak list '<PAK_PATH>'
```

프로젝트별 허용 경로와 금지 경로 목록을 릴리즈 프로필에 두고 PAK 목록을 자동 검사하는 것이 좋다.

### 7.4 PalSchema 데이터 선별

PalSchema 코어와 PalSchema 의존 모드의 데이터는 별개다.

PalSchema 유형을 사용하는 패키지는 해당 모드가 제공하는 데이터 파일을 `PalSchema` 폴더 아래에 포함한다.

예:

```text
PalSchema\items\...
PalSchema\pals\...
PalSchema\translations\...
```

실제로 사용하는 범주와 파일만 포함한다. PalSchema 코어가 필요하면 `Dependencies`에 코어 패키지의 정확한 `PackageName`을 추가한다.

### 7.5 선택적 보조 파일

UE4SS 구성에 따라 `enabled.txt` 같은 활성화 보조 파일을 사용할 수 있다. 사용할 경우 다음을 확인한다.

- 패키지에 파일이 실제로 존재한다.
- `Info.json.InstallRule`의 대상에 포함되어 있다.
- 프로젝트가 선택한 UE4SS 활성화 방식과 충돌하지 않는다.

## 8. 릴리즈 폴더 조립

권장 순서:

1. `<RELEASE_ROOT>` 아래에 새 버전 전용 staging 폴더를 만든다.
2. `Info.json`, `.workshop.json`, thumbnail을 복사한다.
3. 선택한 설치 유형별 런타임 파일만 복사한다.
4. Lua 의존성, JSON 문법, PAK 내용을 검사한다.
5. 파일 해시 목록을 만든다.
6. 필요하면 staging 폴더를 ZIP으로 만든다.

staging 폴더는 매 빌드마다 새로 조립한다. 이전 릴리즈 폴더 위에 새 파일만 덮어쓰면 삭제된 기능의 잔여 파일이 남을 수 있다.

## 9. 자동 빌드 스크립트 설계

반복 작업은 프로젝트별 빌드 스크립트로 자동화한다.

스크립트가 받아야 할 입력:

- 프로젝트 루트
- 출력 루트
- 버전
- 설치 유형 목록
- Lua 진입점
- 필수 파일 목록
- 제외 파일 목록
- PAK 허용·금지 경로
- Lua 컴파일러 경로
- PAK 검사 도구 경로

스크립트가 수행해야 할 작업:

1. 입력 경로를 절대 경로로 해석하고 출력 위치가 안전한지 확인한다.
2. 새 staging 폴더를 만든다.
3. 메타데이터를 검증한다.
4. Lua 의존성 폐쇄를 계산한다.
5. 선택한 런타임 파일만 복사한다.
6. JSON을 파싱한다.
7. Lua 문법을 검사한다.
8. PAK 내부 목록을 검사한다.
9. 필수 파일과 금지 파일을 검사한다.
10. 각 파일의 SHA-256 manifest를 만든다.
11. ZIP을 만들고 ZIP 자체의 SHA-256을 저장한다.

빌드가 성공하더라도 실제 게임 검증을 대체하지는 않는다.

## 10. 정적 검수

### 10.1 구조 검사

- 패키지 루트 바로 아래에 `Info.json`이 있는가
- 각 `InstallRule.Targets`가 실제 파일 또는 폴더와 일치하는가
- 사용하지 않는 유형 폴더가 없는가
- 동일한 폴더가 중첩되지 않았는가
- 개발 파일과 백업 파일이 없는가

### 10.2 JSON 검사

```powershell
Get-ChildItem -LiteralPath '<RELEASE_FOLDER>' -Recurse -File -Filter '*.json' |
    ForEach-Object {
        Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 |
            ConvertFrom-Json | Out-Null
    }
```

### 10.3 해시 검사

```powershell
Get-ChildItem -LiteralPath '<RELEASE_FOLDER>' -Recurse -File |
    Sort-Object FullName |
    ForEach-Object {
        $hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
        "$hash  $($_.FullName)"
    }
```

ZIP을 만들었다면 다음도 확인한다.

- staging과 ZIP의 파일 수가 같다.
- 상대 경로 목록이 같다.
- 각 파일의 SHA-256이 같다.
- ZIP 자체의 기록된 SHA-256과 실제 SHA-256이 같다.

## 11. 깨끗한 설치 검증

개발 PC의 기존 설치가 누락 파일을 대신 제공하지 못하도록 별도 검증 환경을 만든다.

권장 절차:

1. 게임을 종료한다.
2. 기존 설치 파일과 설정을 복구 가능한 위치에 백업한다.
3. 기존 패키지의 Lua, PAK, PalSchema, ManagedMods 설치를 격리한다.
4. 새 릴리즈의 파일만 공식 설치 결과와 같은 위치에 배치한다.
5. 게임을 실행한다.
6. 로더 로그에서 각 구성요소의 시작과 오류를 확인한다.
7. 전용 테스트 환경에서 실제 기능을 확인한다.
8. 게임을 종료한다.
9. 검증용 파일을 격리하고 기존 사용자 환경을 복원한다.
10. 백업과 복원된 파일의 해시를 비교한다.

검증 로그에서 확인할 공통 항목:

- 패키지가 활성화되었는가
- Lua 진입점이 시작되었는가
- `module not found`가 없는가
- PAK 또는 LogicMods가 로드되었는가
- PalSchema 데이터가 필요한 경우 등록되었는가
- 런타임 초기화 오류가 없는가
- 제외한 기능이나 자산이 로드되지 않는가

## 12. 창작마당 항목 폴더로 전달

검증을 통과한 릴리즈 폴더의 **내용물**을 다음 위치에 배치한다.

```text
<WORKSHOP_ROOT>\<WORKSHOP_ITEM_ID>
```

올바른 구조:

```text
<WORKSHOP_ROOT>\<WORKSHOP_ITEM_ID>\Info.json
```

잘못된 중첩 구조:

```text
<WORKSHOP_ROOT>\<WORKSHOP_ITEM_ID>\<PACKAGE_NAME>-<VERSION>-Workshop\Info.json
```

기존 항목 폴더의 내용을 교체하기 전에 복구 가능한 백업을 만든다. 이전 버전의 잔여 파일이 새 패키지에 섞이지 않도록 새 릴리즈 내용만 배치한다.

이 단계는 업로드 실행이 아니라 업로더가 읽을 창작마당 패키지 폴더를 준비하는 과정이다.

## 13. 업데이트 절차

기존 항목을 업데이트할 때의 표준 순서:

1. 프로젝트별 릴리즈 범위를 갱신한다.
2. 소스 코드와 자산을 확정한다.
3. `Info.json.Version`을 변경한다.
4. `.workshop.json`의 변경 내역을 갱신한다.
5. 새 staging 폴더를 조립한다.
6. 정적 검수를 통과시킨다.
7. 깨끗한 설치 검증을 통과시킨다.
8. 최종 해시를 기록한다.
9. 창작마당 항목 폴더에 릴리즈 내용만 전달한다.
10. 게시 성공 후 게시 버전 기록을 갱신한다.

## 14. 자주 발생하는 실패

| 증상 | 주요 원인 | 확인할 곳 |
|---|---|---|
| 게임의 모드 목록에 나타나지 않음 | `Info.json` 누락 또는 잘못된 JSON | 패키지 루트와 JSON 문법 |
| 활성화되지만 작동하지 않음 | 잘못된 설치 유형, 누락된 런타임 파일, 의존성 누락 | `InstallRule`, 로더 로그 |
| 개발 PC에서만 작동함 | 기존 로컬 설치가 누락 파일을 대신 제공 | 깨끗한 설치 검증 |
| Lua 전체가 시작되지 않음 | `require`된 모듈 누락 또는 문법 오류 | UE4SS 로그, `luac -p` |
| PAK가 로드되지 않음 | `Paks`와 `LogicMods` 혼동, 중첩 폴더, 잘못된 mount point | PAK 위치와 `repak info` |
| PalSchema 코어는 있는데 데이터가 없음 | 모드 자체의 PalSchema 파일을 패키지에 넣지 않음 | `PalSchema` 폴더와 로그 |
| 업데이트가 설치되지 않음 | 이전 게시와 같은 `Version` 사용 | `Info.json.Version` |
| 삭제한 기능이 계속 남아 있음 | 이전 릴리즈 위에 덮어써 잔여 파일이 남음 | 새 staging 조립 여부 |
| 업로더가 설치 규칙을 편집하지 못함 | 수동으로 수정한 복합 대상 규칙 | `Info.json` 직접 검토 |

## 15. 범용 체크리스트

- [ ] 프로젝트별 릴리즈 프로필이 확정되었다.
- [ ] 이번 릴리즈에서 사용할 설치 유형만 선택했다.
- [ ] `PackageName`이 유효하고 기존 항목과 일관된다.
- [ ] 새 `Version`을 지정했다.
- [ ] 의존 패키지 이름이 정확하다.
- [ ] `InstallRule`과 실제 폴더 구조가 일치한다.
- [ ] Lua 진입점에서 필요한 의존성을 모두 포함했다.
- [ ] 테스트, mock, 로그, 백업, 중간 산출물을 제외했다.
- [ ] 모든 JSON이 파싱된다.
- [ ] 모든 Lua가 문법 검사를 통과한다.
- [ ] PAK의 mount point와 내부 파일 목록을 확인했다.
- [ ] 필요한 PalSchema 데이터가 포함되었다.
- [ ] 필수 파일 검사와 금지 파일 검사를 통과했다.
- [ ] 파일 manifest와 ZIP 해시를 기록했다.
- [ ] 기존 설치가 없는 조건에서 로드 검증을 마쳤다.
- [ ] 실제 게임 기능 검증을 마쳤다.
- [ ] 검증 후 사용자 환경을 복원했다.
- [ ] 창작마당 항목 폴더에 릴리즈 내용물이 바로 배치되었다.

## 16. 문서 유지보수 원칙

이 문서를 다른 프로젝트에서도 계속 사용하려면 다음 원칙을 지킨다.

1. 특정 모드 이름, 기능, 버전, PC 절대 경로를 본문에 추가하지 않는다.
2. 프로젝트별 값은 별도 릴리즈 프로필이나 체크리스트에 기록한다.
3. 공식 로더의 설치 유형이나 `Info.json` 사양이 바뀔 때 이 문서를 갱신한다.
4. 일회성 장애 기록과 폐기 버전 경고는 프로젝트 작업 기록에 남기고 이 문서에는 넣지 않는다.
5. 실제로 재현된 범용 절차만 본문에 반영한다.
6. 예시는 자리표시자 또는 가상의 값만 사용한다.

## 17. 공식 참고 문서

- [Palworld Mod Package](https://github.com/pocketpairjp/PalworldModUploader/blob/main/PalworldModUploader/docs/en/02-Package.md)
- [Palworld Mod Uploader](https://github.com/pocketpairjp/PalworldModUploader/blob/main/PalworldModUploader/docs/en/03-ModUploader.md)
- [Info.json 및 공식 설치 규칙](https://github.com/pocketpairjp/PalworldModUploader/blob/main/PalworldModUploader/docs/en/04-Tech.md)
