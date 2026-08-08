# 기술 설계

## 1. 기존 4발 다연장 미사일 우선 확인

저장소에서 다음 자산과 연결을 먼저 찾는다.

- 조이 전용 무기 Blueprint 또는 Data Asset/Data Table row
- 탄창 또는 장탄 수 설정
- 발사 모드
- 미사일 projectile class
- muzzle socket 또는 spawn transform
- 조이가 해당 무기를 선택·장착하는 기존 호출 경로

현재 무기가 정상 동작하면 재작성하지 않는다. 필요한 부분만 수정한다.

## 2. 권장 Blueprint 진입점

조이 또는 조이 전투 컴포넌트에 아래와 동등한 함수를 둔다.

```text
RequestFullSalvo(TargetActor)
BeginFullSalvo(TargetActor)
FireNextSalvoRound()
PauseSalvoForDodge()
ResumeSalvoAfterDodge()
FinishFullSalvo()
BeginDodgeEvade(AttackerActor)
SpawnDodgeGrenade(TargetActor)
FinishDodgeEvade()
```

실제 프로젝트 명명 규칙에 맞게 이름은 바꿔도 된다.

## 3. 전탄 발사 상태

최소 필드:

```text
bSalvoActive: bool
SalvoRemaining: int
SalvoTarget: Actor
SalvoInterval: float
```

기본 흐름:

```text
RequestFullSalvo(Target)
→ 유효한 Target 저장
→ bSalvoActive = true
→ SalvoRemaining = 4
→ 무기를 한 번 준비
→ FireNextSalvoRound 반복
→ 각 정상 projectile 생성 후 SalvoRemaining -= 1
→ 0이면 FinishFullSalvo
```

발사 간격은 자산의 기존 값이 있으면 그것을 우선한다. 없다면 눈으로 연속 발사로 보이는 짧은 간격을 사용하고, 최종 값은 플레이어가 조정한다.

### 네이티브 무기 발사 경로가 막히는 경우

`CanShoot`, `IsReloading` 같은 상태 때문에 두 번째 발부터 막힌다면 Lua에서 상태를 계속 감시하지 않는다.

우선순위:

1. 무기 Blueprint의 탄창·연사·발사 설정 수정
2. 무기 Blueprint 내부에서 4발 burst 처리
3. 그래도 막히면 해당 조이 전용 무기의 muzzle에서 projectile을 직접 4회 생성

세 번째 방식에서도 시각적으로는 사용자가 만든 조이 전용 다연장 미사일을 사용한다.

## 4. 피해 무효화 방식

진짜 무적 회피를 위해 피해가 HP에 반영되기 전에 개입해야 한다.

우선순위:

1. Blueprint 또는 게임 능력 시스템의 pre-damage 이벤트에서 피해 취소
2. 현재 SDK/UE4SS에서 실제 피해 함수의 입력 damage 값을 Lua hook으로 0 처리
3. post-damage 체력 복구는 임시 진단용으로만 사용

post-damage 복구는 즉사 공격을 막지 못하므로 최종 구현으로 채택하지 않는다.

### 피해 판정 흐름

```text
Incoming damage to Zoe
→ bDodgeActive인가?
   → Yes: damage = 0, 추가 행동 없음
   → No: RandomFloat <= 0.5 ?
      → Yes: damage = 0, BeginDodgeEvade(Attacker)
      → No: 원래 피해 유지
```

확률 판정은 공격 한 건당 한 번만 한다.

## 5. 구르기와 무적

최소 필드:

```text
bDodgeActive: bool
bGrenadeSpawnedThisDodge: bool
DodgeAttacker: Actor
```

구르기 시작:

```text
bDodgeActive = true
bGrenadeSpawnedThisDodge = false
구르기 애니메이션 또는 기존 dodge action 시작
짧은 지연 또는 기존 montage notify에서 수류탄 생성
```

구르기 종료:

```text
bDodgeActive = false
bGrenadeSpawnedThisDodge = false
중단된 salvo가 있으면 재개
```

애니메이션 종료 이벤트가 안정적이면 그것을 사용한다. 불안정하면 구르기 실제 길이와 비슷한 단일 fallback timer만 둔다.

## 6. 구르는 중 수류탄 발사

별도 투척·발사 애니메이션은 사용하지 않는다.

수류탄은 다음 위치 중 프로젝트에서 가장 안정적인 위치에서 생성한다.

1. 조이 mesh의 적절한 socket
2. 조이 actor 위치 + 앞쪽/위쪽 작은 offset

표적 우선순위:

1. 이번 피해를 준 공격자
2. 조이의 현재 전투 대상
3. 둘 다 없으면 수류탄 생성 생략

수류탄 처리:

- owner와 instigator를 조이로 설정한다.
- 생성 직후 조이와의 충돌을 무시하거나 self-hit이 발생하지 않는 기존 설정을 사용한다.
- 기존 수류탄 projectile이 homing을 지원하면 목표 액터를 지정한다.
- 일반 물리 projectile이면 목표 위치를 향하도록 launch velocity를 계산한다.
- `bGrenadeSpawnedThisDodge`로 한 번의 구르기에서 1발만 생성한다.

## 7. Lua bridge 최소화

Lua가 필요한 경우 구조는 아래 수준으로 제한한다.

```text
Damage hook
→ 대상이 현재 조이인지 확인
→ Blueprint의 IsDodgeActive 또는 동등 상태 확인
→ 피해를 0으로 바꿀지 결정
→ 성공 시 BeginDodgeEvade 호출
```

Lua에 미사일 발사 타이머, 미사일 카운터, 구르기 애니메이션 FSM을 중복 구현하지 않는다.
