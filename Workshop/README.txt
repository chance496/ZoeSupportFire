ZOE Overhaul

[한국어]
필수 모드: UE4SSExperimentalPW, PalSchema.
검증 조합: Palworld 1.1.1.106792, UE4SS 4.0.0, PalSchema 0.6.73.
배포물에는 UE4SS가 로드하는 Windows x64 네이티브 DLL인 dlls/main.dll이
포함됩니다. 피해 무효화와 행동 제어에 사용하며, 게임 빌드가 검증된 버전과
일치하지 않으면 네이티브 기능을 활성화하지 않습니다.

실게임 확인 범위는 싱글플레이입니다. 협동의 로컬 리슨 호스트는 설계상
대상이지만 멀티플레이 회귀 검증은 완료하지 않았습니다. 원격 클라이언트와
전용 서버는 지원하지 않습니다.

현재 PAK는 조이 모드 전용 자산만 포함하며 게임의 공용 자산을 덮어쓰지
않습니다. 조이 데이터는 PalSchema로 등록하고 파트너 아이콘은 조이 요청에만
적용합니다. 같은 조이 데이터나 동작을 바꾸는 다른 모드와는 충돌할 수 있습니다.

[English]
Required mods: UE4SSExperimentalPW and PalSchema.
Verified combination: Palworld 1.1.1.106792, UE4SS 4.0.0, PalSchema 0.6.73.
This package includes dlls/main.dll, a Windows x64 native DLL loaded by UE4SS.
It implements damage cancellation and action control. Native features remain
disabled when the game build does not match the verified version.

Single-player is the tested configuration. The local listen-host is an intended
co-op configuration, but multiplayer regression testing is incomplete. Remote
clients and dedicated servers are unsupported.

The current PAKs contain only ZoeSupportFire assets and do not replace stock
game assets. PalSchema registers Zoe's data, and the partner icon is applied
only to Zoe requests. Mods that change the same Zoe data or behavior can still
conflict.
