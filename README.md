# 조이 강화 모드

내부 패키지 식별자는 기존 설치·에셋·세이브 호환성을 위해 `ZoeSupportFire`를 유지한다.

현재 핵심 개발 문서는 세 개다.

1. `AGENTS.md`: 현재 목표와 작업·테스트 기준
2. `docs/00_CURRENT_SCOPE.md`: 미사일·회피·오토바이 기능의 동작 요구사항
3. `docs/01_HELICOPTER_REGRESSION_LEDGER.md`: 헬리콥터 두 계획의 연속성, 현재 기준선, 보호 기능과 실패 경로

`NativeAssets` 아래 README는 해당 자산의 현재 구조를 설명한다. `Knowledge`와 `dist`는 과거 기록 또는 배포 산출물이며 현재 개발 지시문이 아니다.

헬리콥터는 `ESC > Mod Options > ZOE Overhaul > Helicopter`의
`Enable Helicopter`에서 전체 기능을 끌 수 있으며 기본값은 켜짐이다. 진행 중인
탑승 세션에서 끄면 정상 하차·귀환 정리를 마친 뒤 전용 UI와 새 소환을
비활성화한다. 다시 켜도 자동 소환하지 않고 현재 조이의 전용 UI만 복구한다.

오토바이 글라이더는 안정화 기간 동안 형제 프로젝트
`../ZoeMotorcycleGlider`가 단독 소유한다. 이 저장소에는 재통합용 소스와
테스트만 보존하고, 현재 런타임·Mod Options·Logic PAK에는 포함하지 않는다.

오토바이 사용자 테스트 뒤에는 형제 프로젝트의
`Tools/Read-MotorcycleEvidence.ps1 -RequireCompleteSession`으로 일반 글라이더
전용 발동, 윙팩 제외, 주행·사격·두 하차 경로의 `ZMGMOTO|` 감시 기록을
한 번에 판정한다.
