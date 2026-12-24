#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#ifndef ZSF_NATIVE_DIAGNOSTICS
#define ZSF_NATIVE_DIAGNOSTICS 0
#endif
#ifndef ZSF_GLIDER_CAUSE_TRACE
#define ZSF_GLIDER_CAUSE_TRACE 0
#endif
#include <windows.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <exception>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include "ue4ss_lifecycle.hpp"
#include "glider_load_guard.hpp"
#include "mounted_sp_guard.hpp"
#if ZSF_GLIDER_CAUSE_TRACE
#include "glider_cause_trace.hpp"
#endif

namespace
{
    // The public wrapper is bypassed by live combat callers.
    // Hook the shared implementation body identified by 1.0.3 combat stacks.
    // The corresponding 1.1.1 body, registered action/popup wrappers, member
    // operands and reflection records are checked by native_game_contract
    // against the current executable before building.
    constexpr std::uintptr_t kDamageEntryRva = 0x2C56100;
    constexpr std::uintptr_t kResolveOwnerRva = 0x33C8AC0;
    // PalActionComponent::PlayAction queues a newly-created action. The
    // component normally promotes that queue on its next update, which is too
    // late for a synchronous damage rejection decision. While the Lua damage
    // callback is starting Zoe's roll, hook the two public queueing routes and
    // run the component's normal queue-transition routine immediately.
    constexpr std::uintptr_t kPlayActionRva = 0x2BF0D80;
    constexpr std::uintptr_t kPlayActionByTypeRva = 0x2BF0F70;
    // The queue transition is the body of UPalActionComponent::TickComponent
    // (its only caller is that vtable slot). It ticks the running action with
    // the DeltaTime still held in XMM1, so the second slot is a float.
    constexpr std::uintptr_t kAdvanceActionQueueRva = 0x2BF5490;
    // PalDamagePopUpManager::AddDamagePopUp. The direct native body is used
    // rather than the reflected exec wrapper so a rejected hit can be stopped
    // before the multicast delegate copies it into the UI queue. Since 1.1
    // the reflected route enters through a thunk that clears the deferred flag
    // in R9B, and the body returns the popup id: the damage route keeps that id
    // and later replaces the pending number with the applied damage.
    constexpr std::uintptr_t kDamagePopupRva = 0x2EE7400;
    // The game's own "no popup" id. The display ignores ids it does not hold.
    constexpr std::uint64_t kNoDamagePopupId = ~std::uint64_t{0};
    // Current registered SetSP exec and the direct riding-skill caller both
    // reach this body. It writes SP/overheat without checking infinity SP.
    constexpr std::uintptr_t kSetSPRva = 0x2C5D060;
    constexpr std::size_t kCurrentSPOffset = 0x4B0;
    constexpr std::uint32_t kExpectedImageSize = 0x09C95000;
    constexpr std::uint32_t kExpectedTimestamp = 0x6B20E3DB;

    constexpr std::size_t kAttackerOffset = 0x48;
    constexpr std::size_t kNativeDamageOffset = 0x00;
    constexpr std::size_t kBasePowerOffset = 0x04;
    constexpr std::size_t kBlowAttackOffset = 0x0D;
    constexpr std::size_t kLeanBackOffset = 0x0E;
    constexpr std::size_t kBlowVelocityOffset = 0x10;
    constexpr std::size_t kBlowVelocitySize = 0x18;
    constexpr std::size_t kAttackTypeOffset = 0x58;
    constexpr std::size_t kWeaponTypeOffset = 0x59;
    constexpr std::size_t kHitLocationOffset = 0x60;
    constexpr std::size_t kHitLocationSize = 0x18;
    constexpr std::size_t kEffectType1Offset = 0x90;
    constexpr std::size_t kEffectType2Offset = 0x9C;
    constexpr std::size_t kDamageReactionOffset = 0xD4;
    constexpr std::size_t kCameraShakeOffset = 0xD9;
    constexpr std::size_t kForceRagdollSizeOffset = 0xDA;
    constexpr std::size_t kStatusIdOffset = 0x118;
    constexpr std::size_t kHumanStunOffset = 0x125;
    constexpr std::size_t kExplosionOffset = 0x126;
    constexpr std::size_t kCurrentActionOffset = 0x170;
    constexpr std::size_t kActionQueueDataOffset = 0x178;
    constexpr std::size_t kActionQueueCountOffset = 0x180;
    // Upper bound for the pending-queue search. The stock component queues a
    // handful of actions at most; a count outside [1, 8] means a torn or
    // foreign layout and the gate removes nothing.
    constexpr std::int32_t kActionQueueMaxScan = 8;

    constexpr char kLuaModName[] = "ZoeSupportFire";
    constexpr char kLuaRouteCallback[] = "ZSF_NativeDamageRouteV2";
    constexpr char kLuaDecisionCallback[] = "ZSF_NativeDamageDecisionV2";
    constexpr char kLuaReadyCallback[] = "ZSF_NativeBridgeOnReady";
    // Optional action gate (ABI v2). on_update only raises a pull-request
    // flag on the 250 ms cadence; the actual Lua pull runs at a game-thread
    // hook entry via service_lua_requests_on_game_thread() and caches
    // everything the gating decisions need as atomics. History: the
    // 2026-08-18 in-hook crash that motivated the old on_update pull was
    // re-diagnosed on 2026-08-20 via full dump unwinds as the cross-thread
    // lua_State race itself - on_update runs on UE4SS's update thread, and
    // pumping the shared state there while the game thread ran the damage
    // callbacks corrupted the VM. Same-thread nested Lua from hooks is what
    // the damage path has always done safely; a second OS thread is the one
    // forbidden ingredient. An absent callback leaves the gate inert.
    constexpr char kLuaActionGateContextCallback[] =
        "ZSF_NativeActionGateContextV2";
    // Standard UObjectBase::ClassPrivate offset. PlayActionByType creates the
    // action from an enum, so the concrete class is read from the returned
    // object here rather than from an argument.
    constexpr std::size_t kObjectClassPrivateOffset = 0x10;
    constexpr std::uint64_t kActionGatePullIntervalMs = 250;
#if ZSF_NATIVE_DIAGNOSTICS
    constexpr char kLuaPopupEventCallback[] = "ZSF_NativeDamagePopupEvent";
#endif
    constexpr std::int32_t kMountedDamagePercent = 50;
    constexpr bool kVerboseDiagnostics = false;

    constexpr unsigned char kDamageEntrySignature[] = {
        0x48, 0x8B, 0xC4,
        0x48, 0x89, 0x58, 0x20,
        0x55,
        0x56,
        0x57,
        0x41, 0x54,
    };
    // Four whole instructions; none use RIP-relative addressing or branches.
    constexpr unsigned char kSetSPSignature[] = {
        0x48, 0x89, 0x5C, 0x24, 0x10, 0x57, 0x48, 0x83, 0xEC, 0x40,
        0x48, 0x83, 0xB9, 0x78, 0x01, 0x00, 0x00, 0x00,
    };
    constexpr unsigned char kResolveOwnerSignature[] = {
        0x40, 0x53,
        0x48, 0x83, 0xEC, 0x20,
        0x48, 0x8B, 0xD9,
        0x48, 0x85, 0xC9,
    };
    constexpr unsigned char kPlayActionSignature[] = {
        0x48, 0x89, 0x5C, 0x24, 0x10,
        0x48, 0x89, 0x7C, 0x24, 0x18,
        0x55,
        0x48, 0x8D, 0xAC, 0x24, 0xE0, 0xFE, 0xFF, 0xFF,
    };
    constexpr unsigned char kPlayActionByTypeSignature[] = {
        0x48, 0x89, 0x5C, 0x24, 0x10,
        0x48, 0x89, 0x74, 0x24, 0x18,
        0x48, 0x89, 0x7C, 0x24, 0x20,
        0x55,
        0x48, 0x8D, 0xAC, 0x24, 0xE0, 0xFE, 0xFF, 0xFF,
    };
    constexpr unsigned char kAdvanceActionQueueSignature[] = {
        0x40, 0x53,
        0x56,
        0x41, 0x54,
        0x48, 0x83, 0xEC, 0x50,
        0x48, 0x8B, 0xF1,
    };
    constexpr unsigned char kDamagePopupSignature[] = {
        0x4C, 0x8B, 0xDC,
        0x49, 0x89, 0x5B, 0x10,
        0x45, 0x88, 0x4B, 0x20,
        0x49, 0x89, 0x4B, 0x08,
        0x55,
    };

    constexpr std::uint64_t kPopupTokenLifetimeMs = 250;
    constexpr std::size_t kPopupTokenCapacity = 16;
    constexpr std::uint64_t kLuaAttachRetryMs = 250;

    enum class PopupEvent : std::int64_t
    {
        Detected = 1,
        Suppressed = 2,
        Expired = 3,
        Consumed = 4,
    };

    enum class DamageRoute : std::int64_t
    {
        Foreign = 0,
        Zoe = 1,
        MountedZoe = 2,
    };

    enum class DamageDecision : std::uint8_t
    {
        Pass = 0,
        Mounted = 1,
        Reject = 2,
    };

    enum class AttackType : std::uint8_t
    {
        Waza = 0,
        Weapon = 1,
        Turret = 2,
        SlipDamage = 3,
        Mine = 4,
        WorkActionAttack = 5,
        LaserMiningTool = 6,
    };

    bool is_direct_attack(std::uint8_t value)
    {
        return value == static_cast<std::uint8_t>(AttackType::Waza)
            || value == static_cast<std::uint8_t>(AttackType::Weapon)
            || value == static_cast<std::uint8_t>(AttackType::Turret)
            || value == static_cast<std::uint8_t>(AttackType::Mine);
    }

    // 후킹(디투어)된 게임 함수는 전부 4개 레지스터 인자 슬롯(rcx/rdx/
    // r8/r9)을 선언하고 진입값 그대로 원본에 전달한다. 선언이 실제
    // ABI 보다 좁으면 컴파일러가 미선언 휘발성 레지스터를 보존하지
    // 않아, 훅 진입부의 Lua 펌프가 그 레지스터를 파괴한 채 원본이
    // 실행된다 - 2026-08-21 07:23 덤프가 이를 레지스터 수준에서 실증:
    // PlayAction 의 실제 3번째 인자(R8=액션 UClass)가 펌프 뒤 파괴돼
    // 원본 내부 클래스 검증이 -1 을 읽고 죽었고, 올바른 값은 호출자
    // 스택에 그대로 남아 있었다. 4-슬롯 선언·원형 전달은 진입 레지스터
    // 보존을 컴파일러가 보장하므로 바닐라와 동일한 상태로 원본이 돈다.
    // (호출자 입장인 ResolveOwner 는 디투어가 아니므로 실제 인자만.)
    // 부동소수 인자는 XMM 슬롯으로 오므로 정수로 선언하면 보존되지 않는다.
    // 반환값도 계약이다: 원본이 돌려주는 값은 그대로 호출자에게 넘긴다.
    using DamageEntryFunction = void(__fastcall*)(void*, void*, void*, void*);
    using DamagePopupFunction = std::uint64_t(__fastcall*)(void*, void*, void*, void*);
    using ResolveOwnerFunction = void*(__fastcall*)(void*);
    using PlayActionFunction = void*(__fastcall*)(void*, void*, void*, void*);
    using PlayActionByTypeFunction = void*(__fastcall*)(void*, void*, void*, void*);
    using AdvanceActionQueueFunction = void(__fastcall*)(void*, float, void*, void*);
    using SetSPFunction = void(__fastcall*)(void*, std::int64_t, void*, void*);

    using GetLuaStateByModNameFunction = void*(__fastcall*)(const char*);
    using LuaIsGlobalFunction = bool(__fastcall*)(const void*, std::string_view);
    using LuaPrepareFunctionCall = void(__fastcall*)(const void*, std::string_view);
    using LuaCallFunction = void(__fastcall*)(const void*, std::int32_t, std::int32_t);
    using LuaGetStackSize = std::int32_t(__fastcall*)(const void*);
    using LuaDiscardValue = void(__fastcall*)(const void*, std::int32_t);
    using LuaSetInteger = void(__fastcall*)(const void*, std::int64_t);
    using LuaSetBool = void(__fastcall*)(const void*, bool);
    using LuaIsBool = bool(__fastcall*)(const void*, std::int32_t);
    using LuaGetBool = bool(__fastcall*)(const void*, std::int32_t);
    using LuaIsInteger = bool(__fastcall*)(const void*, std::int32_t);
    using LuaGetInteger = std::int64_t(__fastcall*)(const void*, std::int32_t);
    using LuaAutoConstructObject = void(__fastcall*)(const void*, void*);
    using LuaNativeFunction = int(__fastcall*)(const void*);
    using LuaRegisterFunction = void(__fastcall*)(const void*, const std::string&,
        LuaNativeFunction const&);
    using LuaGetModRef = void*(__fastcall*)(const void*);
    using IsInGameThreadRawFunction = bool(__fastcall*)();

    struct InlineHook
    {
        unsigned char* target{};
        unsigned char* trampoline{};
        unsigned char original[32]{};
        std::size_t length{};
    };

    struct LuaApi
    {
        GetLuaStateByModNameFunction get_lua_state_by_mod_name{};
        LuaIsGlobalFunction is_global_function{};
        LuaPrepareFunctionCall prepare_function_call{};
        LuaCallFunction call_function{};
        LuaGetStackSize get_stack_size{};
        LuaDiscardValue discard_value{};
        LuaSetInteger set_integer{};
        LuaSetBool set_bool{};
        LuaIsBool is_bool{};
        LuaGetBool get_bool{};
        LuaIsInteger is_integer{};
        LuaGetInteger get_integer{};
        LuaAutoConstructObject auto_construct_object{};
        LuaRegisterFunction register_function{};
        LuaGetModRef get_mod_ref{};
        IsInGameThreadRawFunction is_in_game_thread_raw{};
    };

    struct HelicopterDamageReactionSnapshot
    {
        unsigned char blow_attack{};
        unsigned char lean_back{};
        unsigned char blow_velocity[kBlowVelocitySize]{};
        unsigned char effect_type_1{};
        unsigned char effect_type_2{};
        unsigned char damage_reaction{};
        unsigned char camera_shake{};
        unsigned char force_ragdoll_size{};
        unsigned char status_id{};
        unsigned char human_stun{};
    };

    struct DamageHitKey
    {
        void* damage_info{};
        void* defender{};
        void* attacker{};
        std::int32_t native_damage{};
        std::int32_t base_power{};
        std::uint8_t attack_type{};
        std::uint8_t weapon_type{};
        bool is_explosion{};
        unsigned char hit_location[kHitLocationSize]{};
    };

    struct DamageDecisionToken
    {
        DamageHitKey hit{};
        std::uint64_t created_at_ms{};
        DamageDecision decision{DamageDecision::Pass};
        bool active{};
    };

    // These shipping-layout offsets are corroborated by direct field accesses
    // in the current Palworld-Win64-Shipping damage implementation. Editor
    // FName has a different case-preserving layout, so the ModdingKit editor
    // struct must not be used to infer these later bytes.
    HelicopterDamageReactionSnapshot suppress_helicopter_damage_reaction(
        void* damage_info)
    {
        HelicopterDamageReactionSnapshot snapshot{};
        auto* bytes = static_cast<unsigned char*>(damage_info);
        snapshot.blow_attack = bytes[kBlowAttackOffset];
        snapshot.lean_back = bytes[kLeanBackOffset];
        std::memcpy(
            snapshot.blow_velocity,
            bytes + kBlowVelocityOffset,
            kBlowVelocitySize);
        snapshot.effect_type_1 = bytes[kEffectType1Offset];
        snapshot.effect_type_2 = bytes[kEffectType2Offset];
        snapshot.damage_reaction = bytes[kDamageReactionOffset];
        snapshot.camera_shake = bytes[kCameraShakeOffset];
        snapshot.force_ragdoll_size = bytes[kForceRagdollSizeOffset];
        snapshot.status_id = bytes[kStatusIdOffset];
        snapshot.human_stun = bytes[kHumanStunOffset];

        bytes[kBlowAttackOffset] = 0;
        bytes[kLeanBackOffset] = 0;
        std::memset(bytes + kBlowVelocityOffset, 0, kBlowVelocitySize);
        bytes[kEffectType1Offset] = 0;
        bytes[kEffectType2Offset] = 0;
        bytes[kDamageReactionOffset] = 0;
        bytes[kCameraShakeOffset] = 0;
        bytes[kForceRagdollSizeOffset] = 0;
        bytes[kStatusIdOffset] = 0;
        bytes[kHumanStunOffset] = 0;
        return snapshot;
    }

    void restore_helicopter_damage_reaction(
        void* damage_info,
        const HelicopterDamageReactionSnapshot& snapshot)
    {
        auto* bytes = static_cast<unsigned char*>(damage_info);
        bytes[kBlowAttackOffset] = snapshot.blow_attack;
        bytes[kLeanBackOffset] = snapshot.lean_back;
        std::memcpy(
            bytes + kBlowVelocityOffset,
            snapshot.blow_velocity,
            kBlowVelocitySize);
        bytes[kEffectType1Offset] = snapshot.effect_type_1;
        bytes[kEffectType2Offset] = snapshot.effect_type_2;
        bytes[kDamageReactionOffset] = snapshot.damage_reaction;
        bytes[kCameraShakeOffset] = snapshot.camera_shake;
        bytes[kForceRagdollSizeOffset] = snapshot.force_ragdoll_size;
        bytes[kStatusIdOffset] = snapshot.status_id;
        bytes[kHumanStunOffset] = snapshot.human_stun;
    }

    // RouteV2 extension: 1000 + remaining percent for Zoe, 2000 + percent
    // for the rider. Legacy route 2 retains the default 50% Zoe contract.
    bool is_mounted_route(DamageRoute route)
    {
        const auto value = static_cast<std::int64_t>(route);
        return route == DamageRoute::MountedZoe
            || (value >= 1000 && value <= 1100)
            || (value >= 2000 && value <= 2100);
    }

    std::int32_t scale_mounted_damage(std::int32_t value,
        std::int32_t percent = kMountedDamagePercent)
    {
        if (value <= 0)
        {
            return value;
        }
        const auto scaled =
            static_cast<std::int64_t>(value) * percent;
        // Round positive scaled hits up; zero percent fully absorbs the hit.
        return static_cast<std::int32_t>((scaled + 99) / 100);
    }

    unsigned char* g_game_base{};
    std::size_t g_game_size{};
#if ZSF_NATIVE_DIAGNOSTICS
    HMODULE g_dll_module{};
    HANDLE g_log_file{INVALID_HANDLE_VALUE};
    SRWLOCK g_log_lock = SRWLOCK_INIT;
#endif
    InlineHook g_damage_hook{};
    InlineHook g_damage_popup_hook{};
    InlineHook g_play_action_hook{};
    InlineHook g_play_action_by_type_hook{};
    InlineHook g_advance_action_queue_hook{};
    DamageEntryFunction g_damage_original{};
    DamagePopupFunction g_damage_popup_original{};
    PlayActionFunction g_play_action_original{};
    PlayActionByTypeFunction g_play_action_by_type_original{};
    AdvanceActionQueueFunction g_advance_action_queue{};
    ResolveOwnerFunction g_resolve_owner{};
    LuaApi g_lua{};
    std::atomic<const void*> g_lua_instance{};
    // Stop waits for an already-running native Lua transaction; new hook
    // transactions fail open while it owns this lock. Recursive acquisition
    // permits nested native helpers on the same game thread, never another VM
    // thread. The host's same-name start callback is the sole state owner.
    std::recursive_mutex g_lua_lifetime_mutex;
#if ZSF_NATIVE_DIAGNOSTICS
    std::atomic<std::uint64_t> g_entry_calls{};
    std::atomic<std::uint64_t> g_direct_hits{};
    std::atomic<std::uint64_t> g_rejected_hits{};
    std::atomic<std::uint64_t> g_popup_detected{};
    std::atomic<std::uint64_t> g_popup_suppressed{};
    std::atomic<std::uint64_t> g_popup_tokens_consumed{};
    std::atomic<std::uint64_t> g_popup_tokens_expired{};
    std::atomic<std::uint64_t> g_lua_call_attempts{};
#endif
    std::atomic<std::uint64_t> g_lua_unavailable{};
    std::atomic<std::uint64_t> g_lua_failures{};
    // Action gate state. g_action_gate_active is refreshed from Lua on a slow
    // cadence; the PlayAction hooks only consult Lua when the exact cached Zoe
    // action component is the target, so ordinary combat pays no Lua round trip.
    std::atomic<bool> g_action_gate_active{};
    std::atomic<bool> g_action_gate_faulted{};
    std::atomic<bool> g_action_gate_mounted{};
    std::atomic<bool> g_action_gate_launcher{};
    std::atomic<std::uintptr_t> g_action_gate_component{};
    // Blocked action classes, cached from Lua: [0]=step left, [1]=step right,
    // [2]=bare melee, [3]=melee with gun. Zero means "not resolved".
    std::atomic<std::uintptr_t> g_action_gate_step_left{};
    std::atomic<std::uintptr_t> g_action_gate_step_right{};
    std::atomic<std::uintptr_t> g_action_gate_melee_bare{};
    std::atomic<std::uintptr_t> g_action_gate_melee_gun{};
    std::atomic<std::uint64_t> g_action_gate_next_pull_ms{};
    // Route-attribution telemetry, reported to Lua with every context pull.
    // run12 (2026-08-19 07:39) showed a live gate with zero removals while
    // melee was visibly playing, so the counters distinguish "the PlayAction
    // hooks never see combat pushes" from "seen but not matched".
    std::atomic<std::uint64_t> g_action_gate_removals{};
    std::atomic<std::uint64_t> g_action_gate_promotion_purges{};
    std::atomic<std::uint64_t> g_action_gate_component_hits{};
    std::atomic<std::uint64_t> g_action_gate_class_matches{};
    std::atomic<bool> g_bridge_operational{};
    std::atomic<bool> g_bridge_initialized{};
    std::atomic<bool> g_bridge_retired{};
    HMODULE g_pinned_hook_module{};
    std::atomic<bool> g_popup_hook_operational{};
    std::atomic<bool> g_ready_notified{};
    // 2026-08-20 crash-class fix: Lua may only ever run on the game thread.
    // Three crash dumps proved the fatal pattern was this module pumping the
    // shared lua_State from UE4SS's update thread (the on_update gate pull /
    // ready notify) while the game thread was concurrently inside the same
    // state via the damage hooks. UE4SS's per-API critical section cannot
    // make the two threads' multi-call sequences atomic, so the VM corrupts
    // and dies at varying internals (AV reads -1 / 0x4d / 0x63). on_update
    // now only raises these request flags; the game-thread hook entries
    // service them right before their own Lua work.
    std::atomic<bool> g_gate_pull_requested{};
    std::atomic<bool> g_ready_notify_requested{};
    std::atomic<std::uint64_t> g_next_attach_attempt_ms{};
    thread_local bool g_inside_lua_callback{};
    thread_local bool g_inside_action_promotion{};
    SRWLOCK g_popup_token_lock = SRWLOCK_INIT;
    DamageDecisionToken g_damage_tokens[kPopupTokenCapacity]{};

    void write_text(const char* text)
    {
#if ZSF_NATIVE_DIAGNOSTICS
        if (g_log_file == INVALID_HANDLE_VALUE || text == nullptr)
        {
            return;
        }
        AcquireSRWLockExclusive(&g_log_lock);
        DWORD written{};
        WriteFile(
            g_log_file,
            text,
            static_cast<DWORD>(std::strlen(text)),
            &written,
            nullptr);
        ReleaseSRWLockExclusive(&g_log_lock);
#else
        (void)text;
#endif
    }

    bool is_readable_region(const void* pointer, std::size_t length)
    {
        if (pointer == nullptr || length == 0)
        {
            return false;
        }
        const auto begin = reinterpret_cast<std::uintptr_t>(pointer);
        if (begin > static_cast<std::uintptr_t>(-1) - length)
        {
            return false;
        }
        MEMORY_BASIC_INFORMATION region{};
        if (VirtualQuery(pointer, &region, sizeof(region)) != sizeof(region)
            || region.State != MEM_COMMIT
            || (region.Protect & (PAGE_GUARD | PAGE_NOACCESS)) != 0)
        {
            return false;
        }
        constexpr DWORD readable = PAGE_READONLY
            | PAGE_READWRITE
            | PAGE_WRITECOPY
            | PAGE_EXECUTE_READ
            | PAGE_EXECUTE_READWRITE
            | PAGE_EXECUTE_WRITECOPY;
        if ((region.Protect & readable) == 0)
        {
            return false;
        }
        const auto region_begin = reinterpret_cast<std::uintptr_t>(
            region.BaseAddress);
        const auto region_end = region_begin + region.RegionSize;
        return begin >= region_begin && begin + length <= region_end;
    }

    bool is_valid_game_object(void* object, std::size_t required_size = 0x10)
    {
        // Current shipping UObject checks reject pending-kill/unreachable flags
        // with this same mask. VirtualQuery is a preliminary bounds check;
        // memory can disappear before the actual header read. Keep those reads
        // inside a small SEH boundary, without swallowing any engine call.
        if (required_size < 0x10 || !is_readable_region(object, required_size))
        {
            return false;
        }
        __try
        {
            void* vtable{};
            std::uint32_t flags{};
            std::memcpy(&vtable, object, sizeof(vtable));
            std::memcpy(
                &flags,
                static_cast<unsigned char*>(object) + 0x08,
                sizeof(flags));
            return vtable != nullptr
                && is_readable_region(vtable, sizeof(void*))
                && (flags & 0x60000000U) == 0;
        }
        __except (EXCEPTION_EXECUTE_HANDLER)
        {
            return false;
        }
    }

    DamageHitKey make_damage_hit_key(void* defender, void* damage_info)
    {
        DamageHitKey key{};
        key.damage_info = damage_info;
        key.defender = defender;
        if (damage_info == nullptr)
        {
            return key;
        }
        const auto* bytes = static_cast<const unsigned char*>(damage_info);
        std::memcpy(&key.attacker, bytes + kAttackerOffset, sizeof(key.attacker));
        std::memcpy(
            &key.native_damage,
            bytes + kNativeDamageOffset,
            sizeof(key.native_damage));
        std::memcpy(
            &key.base_power,
            bytes + kBasePowerOffset,
            sizeof(key.base_power));
        key.attack_type = bytes[kAttackTypeOffset];
        key.weapon_type = bytes[kWeaponTypeOffset];
        key.is_explosion = bytes[kExplosionOffset] != 0;
        std::memcpy(
            key.hit_location,
            bytes + kHitLocationOffset,
            kHitLocationSize);
        return key;
    }

    bool damage_token_matches(
        const DamageHitKey& expected,
        const DamageHitKey& observed)
    {
        if (expected.defender != observed.defender
            || expected.attacker != observed.attacker)
        {
            return false;
        }
        if (expected.damage_info == observed.damage_info)
        {
            return true;
        }
        return expected.native_damage == observed.native_damage
            && expected.base_power == observed.base_power
            && expected.attack_type == observed.attack_type
            && expected.weapon_type == observed.weapon_type
            && expected.is_explosion == observed.is_explosion
            && std::memcmp(
                expected.hit_location,
                observed.hit_location,
                kHitLocationSize) == 0;
    }

    std::uint64_t prune_damage_tokens_locked(std::uint64_t now)
    {
        std::uint64_t expired{};
        for (auto& token : g_damage_tokens)
        {
            if (token.active
                && now - token.created_at_ms > kPopupTokenLifetimeMs)
            {
                token = {};
                ++expired;
            }
        }
        return expired;
    }

    std::uint64_t store_damage_token(
        const DamageHitKey& hit,
        DamageDecision decision)
    {
        const auto now = GetTickCount64();
        AcquireSRWLockExclusive(&g_popup_token_lock);
        std::uint64_t expired = prune_damage_tokens_locked(now);
        DamageDecisionToken* destination{};
        for (auto& token : g_damage_tokens)
        {
            if (!token.active)
            {
                destination = &token;
                break;
            }
        }
        if (destination == nullptr)
        {
            destination = &g_damage_tokens[0];
            for (auto& token : g_damage_tokens)
            {
                if (token.created_at_ms < destination->created_at_ms)
                {
                    destination = &token;
                }
            }
            ++expired;
        }
        destination->hit = hit;
        destination->created_at_ms = now;
        destination->decision = decision;
        destination->active = true;
        ReleaseSRWLockExclusive(&g_popup_token_lock);
        if (expired != 0)
        {
#if ZSF_NATIVE_DIAGNOSTICS
            g_popup_tokens_expired.fetch_add(expired, std::memory_order_relaxed);
#endif
        }
        return expired;
    }

    bool consume_damage_token(
        const DamageHitKey& hit,
        DamageDecision& decision,
        std::uint64_t& expired)
    {
        const auto now = GetTickCount64();
        AcquireSRWLockExclusive(&g_popup_token_lock);
        expired = prune_damage_tokens_locked(now);
        bool matched{};
        for (auto& token : g_damage_tokens)
        {
            if (token.active && damage_token_matches(token.hit, hit))
            {
                decision = token.decision;
                token = {};
                matched = true;
                break;
            }
        }
        ReleaseSRWLockExclusive(&g_popup_token_lock);
        if (expired != 0)
        {
#if ZSF_NATIVE_DIAGNOSTICS
            g_popup_tokens_expired.fetch_add(expired, std::memory_order_relaxed);
#endif
        }
        if (matched)
        {
#if ZSF_NATIVE_DIAGNOSTICS
            g_popup_tokens_consumed.fetch_add(1, std::memory_order_relaxed);
#endif
        }
        return matched;
    }

    void clear_damage_tokens()
    {
        AcquireSRWLockExclusive(&g_popup_token_lock);
        for (auto& token : g_damage_tokens)
        {
            token = {};
        }
        ReleaseSRWLockExclusive(&g_popup_token_lock);
    }

    void reset_lua_attach_window()
    {
        const auto now = GetTickCount64();
        g_next_attach_attempt_ms.store(now, std::memory_order_release);
        g_ready_notified.store(false, std::memory_order_release);
    }

    void log_event(
        const char* event,
        void* defender = nullptr,
        void* attacker = nullptr,
        std::uint8_t attack_type = 0,
        void* damage_info = nullptr,
        void* reaction_component = nullptr)
    {
#if ZSF_NATIVE_DIAGNOSTICS
        char line[640]{};
        std::snprintf(
            line,
            sizeof(line),
            "event=%s tick=%llu component=%p defender=%p attacker=%p attack_type=%u damage_info=%p entries=%llu direct=%llu rejected=%llu popup_detected=%llu popup_suppressed=%llu popup_consumed=%llu popup_expired=%llu lua_unavailable=%llu lua_failures=%llu\n",
            event,
            static_cast<unsigned long long>(GetTickCount64()),
            reaction_component,
            defender,
            attacker,
            static_cast<unsigned int>(attack_type),
            damage_info,
            static_cast<unsigned long long>(g_entry_calls.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_direct_hits.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_rejected_hits.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_popup_detected.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_popup_suppressed.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_popup_tokens_consumed.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_popup_tokens_expired.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_lua_unavailable.load(std::memory_order_relaxed)),
            static_cast<unsigned long long>(g_lua_failures.load(std::memory_order_relaxed)));
        write_text(line);
#else
        (void)event;
        (void)defender;
        (void)attacker;
        (void)attack_type;
        (void)damage_info;
        (void)reaction_component;
#endif
    }

    template <typename FunctionType>
    FunctionType export_by_name(HMODULE module, const char* name)
    {
        if (module == nullptr || name == nullptr || name[0] == '\0')
        {
            return nullptr;
        }
        const FARPROC address = GetProcAddress(module, name);
        if (address == nullptr)
        {
            return nullptr;
        }

        // Refuse forwarded or non-code exports. A decorated C++ export name
        // includes the function signature, so an ABI change fails closed
        // instead of silently resolving an unrelated ordinal after UE4SS
        // inserts or removes exports.
        MEMORY_BASIC_INFORMATION region{};
        if (VirtualQuery(
                reinterpret_cast<const void*>(address),
                &region,
                sizeof(region)) != sizeof(region)
            || region.AllocationBase != module
            || region.State != MEM_COMMIT
            || (region.Protect & (PAGE_GUARD | PAGE_NOACCESS)) != 0)
        {
            return nullptr;
        }
        constexpr DWORD executable = PAGE_EXECUTE
            | PAGE_EXECUTE_READ
            | PAGE_EXECUTE_READWRITE
            | PAGE_EXECUTE_WRITECOPY;
        if ((region.Protect & executable) == 0)
        {
            return nullptr;
        }
        return reinterpret_cast<FunctionType>(address);
    }

    bool resolve_lua_api()
    {
        HMODULE ue4ss = GetModuleHandleW(L"UE4SS.dll");
        if (ue4ss == nullptr)
        {
            g_lua = {};
            return false;
        }

        // Resolve by stable export identity, never by ordinal. UE4SS commit
        // 2281fa31 shifted these entries by 74 slots without changing their
        // ABI; ordinal lookup consequently called unrelated functions and
        // crashed at startup. The decorated names below encode the C++
        // signatures, so reordering stays compatible while an ABI change
        // leaves lua_ok false and prevents hook installation.
        LuaApi resolved{};
        resolved.get_lua_state_by_mod_name =
            export_by_name<GetLuaStateByModNameFunction>(
                ue4ss,
                "get_lua_state_by_mod_name");
        resolved.is_global_function = export_by_name<LuaIsGlobalFunction>(
            ue4ss,
            "?is_global_function@Lua@LuaMadeSimple@RC@@QEBA_NV?$basic_"
            "string_view@DU?$char_traits@D@std@@@std@@@Z");
        resolved.prepare_function_call = export_by_name<LuaPrepareFunctionCall>(
            ue4ss,
            "?prepare_function_call@Lua@LuaMadeSimple@RC@@QEBAXV?$basic_"
            "string_view@DU?$char_traits@D@std@@@std@@@Z");
        resolved.call_function = export_by_name<LuaCallFunction>(
            ue4ss,
            "?call_function@Lua@LuaMadeSimple@RC@@QEBAXHH@Z");
        resolved.get_stack_size = export_by_name<LuaGetStackSize>(
            ue4ss,
            "?get_stack_size@Lua@LuaMadeSimple@RC@@QEBAHXZ");
        resolved.discard_value = export_by_name<LuaDiscardValue>(
            ue4ss,
            "?discard_value@Lua@LuaMadeSimple@RC@@QEBAXH@Z");
        resolved.set_integer = export_by_name<LuaSetInteger>(
            ue4ss,
            "?set_integer@Lua@LuaMadeSimple@RC@@QEBAX_J@Z");
        resolved.set_bool = export_by_name<LuaSetBool>(
            ue4ss,
            "?set_bool@Lua@LuaMadeSimple@RC@@QEBAX_N@Z");
        resolved.is_bool = export_by_name<LuaIsBool>(
            ue4ss,
            "?is_bool@Lua@LuaMadeSimple@RC@@QEBA_NH@Z");
        resolved.get_bool = export_by_name<LuaGetBool>(
            ue4ss,
            "?get_bool@Lua@LuaMadeSimple@RC@@QEBA_NH@Z");
        resolved.is_integer = export_by_name<LuaIsInteger>(
            ue4ss,
            "?is_integer@Lua@LuaMadeSimple@RC@@QEBA_NH@Z");
        resolved.get_integer = export_by_name<LuaGetInteger>(
            ue4ss,
            "?get_integer@Lua@LuaMadeSimple@RC@@QEBA_JH@Z");
        resolved.auto_construct_object = export_by_name<LuaAutoConstructObject>(
            ue4ss,
            "?auto_construct_object@LuaType@RC@@YAXAEBVLua@LuaMadeSimple@2@"
            "PEAVUObject@Unreal@2@@Z");
        resolved.register_function = export_by_name<LuaRegisterFunction>(
            ue4ss,
            "?register_function@Lua@LuaMadeSimple@RC@@QEBAXAEBV?$basic_string@DU?"
            "$char_traits@D@std@@V?$allocator@D@2@@std@@AEBQ6AHAEBV123@@Z@Z");
        resolved.get_mod_ref = export_by_name<LuaGetModRef>(ue4ss,
            "?get_mod_ref@RC@@YAPEAVLuaMod@1@AEBVLua@LuaMadeSimple@1@@Z");
        resolved.is_in_game_thread_raw = export_by_name<IsInGameThreadRawFunction>(ue4ss,
            "?IsInGameThreadRaw@Unreal@RC@@YA_NXZ");

        const bool complete = resolved.get_lua_state_by_mod_name != nullptr
            && resolved.is_global_function != nullptr
            && resolved.prepare_function_call != nullptr
            && resolved.call_function != nullptr
            && resolved.get_stack_size != nullptr
            && resolved.discard_value != nullptr
            && resolved.set_integer != nullptr
            && resolved.set_bool != nullptr
            && resolved.is_bool != nullptr
            && resolved.get_bool != nullptr
            && resolved.is_integer != nullptr
            && resolved.get_integer != nullptr
            && resolved.auto_construct_object != nullptr;
        g_lua = complete ? resolved : LuaApi{};
        return complete;
    }

    void restore_lua_stack(const void* lua, std::int32_t baseline)
    {
        if (lua == nullptr)
        {
            return;
        }
        std::int32_t current = g_lua.get_stack_size(lua);
        while (current > baseline)
        {
            g_lua.discard_value(lua, -1);
            --current;
        }
    }

    // Event-driven mounted SP protection. No SP polling or timer is installed.
#include "mounted_sp_runtime.inl"

    void notify_popup_event(PopupEvent event, std::uint64_t count = 1)
    {
#if ZSF_NATIVE_DIAGNOSTICS
        std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock);
        if (!lua_guard.owns_lock()) { return; }
        if (count == 0 || g_inside_lua_callback)
        {
            return;
        }
        const void* lua = g_lua_instance.load(std::memory_order_acquire);
        if (lua == nullptr
            || !g_lua.is_global_function(lua, kLuaPopupEventCallback))
        {
            return;
        }
        const std::int32_t baseline = g_lua.get_stack_size(lua);
        g_inside_lua_callback = true;
        try
        {
            g_lua.prepare_function_call(lua, kLuaPopupEventCallback);
            g_lua.set_integer(lua, static_cast<std::int64_t>(event));
            g_lua.set_integer(lua, static_cast<std::int64_t>(count));
            g_lua.call_function(lua, 2, 0);
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
        }
        catch (...)
        {
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            g_lua_failures.fetch_add(1, std::memory_order_relaxed);
            log_event("POPUP_EVENT_NOTIFICATION_FAILED");
        }
#else
        (void)event;
        (void)count;
#endif
    }

    bool notify_lua_ready()
    {
        std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock);
        if (!lua_guard.owns_lock()) { return false; }
        if (!g_bridge_operational.load(std::memory_order_acquire)
            || g_ready_notified.load(std::memory_order_acquire)
            || g_inside_lua_callback)
        {
            return false;
        }
        const void* lua = g_lua_instance.load(std::memory_order_acquire);
        if (lua == nullptr
            || !g_lua.is_global_function(lua, kLuaReadyCallback)
            || !g_lua.is_global_function(lua, kLuaRouteCallback)
            || !g_lua.is_global_function(lua, kLuaDecisionCallback))
        {
            return false;
        }
        const std::int32_t baseline = g_lua.get_stack_size(lua);
        g_inside_lua_callback = true;
        try
        {
            register_mounted_sp_api(lua);
            g_lua.prepare_function_call(lua, kLuaReadyCallback);
            g_lua.set_bool(
                lua,
                g_popup_hook_operational.load(std::memory_order_acquire));
            g_lua.set_integer(lua, 2);
            g_lua.call_function(lua, 2, 0);
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            g_ready_notified.store(true, std::memory_order_release);
            log_event("LUA_READY_NOTIFIED");
            return true;
        }
        catch (...)
        {
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            g_lua_failures.fetch_add(1, std::memory_order_relaxed);
            log_event("LUA_READY_NOTIFICATION_FAILED");
            return false;
        }
    }

    DamageRoute lua_damage_route(void* defender)
    {
        std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock);
        if (!lua_guard.owns_lock()) { return DamageRoute::Foreign; }
        if (g_inside_lua_callback)
        {
            return DamageRoute::Foreign;
        }
        const void* lua = g_lua_instance.load(std::memory_order_acquire);
        if (lua == nullptr
            || !g_lua.is_global_function(lua, kLuaRouteCallback))
        {
            return DamageRoute::Foreign;
        }

        const std::int32_t baseline = g_lua.get_stack_size(lua);
        g_inside_lua_callback = true;
        try
        {
            g_lua.prepare_function_call(lua, kLuaRouteCallback);
            g_lua.set_integer(
                lua,
                static_cast<std::int64_t>(
                    reinterpret_cast<std::uintptr_t>(defender)));
            g_lua.call_function(lua, 1, 1);
            if (!g_lua.is_integer(lua, -1))
            {
                restore_lua_stack(lua, baseline);
                g_inside_lua_callback = false;
                g_lua_failures.fetch_add(1, std::memory_order_relaxed);
                log_event("DAMAGE_ROUTE_NON_INTEGER", defender);
                return DamageRoute::Foreign;
            }
            const auto route_value = g_lua.get_integer(lua, -1);
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            if ((route_value >= 1000 && route_value <= 1100)
                || (route_value >= 2000 && route_value <= 2100))
            {
                return static_cast<DamageRoute>(route_value);
            }
            if (route_value == static_cast<std::int64_t>(DamageRoute::Zoe))
            {
                return DamageRoute::Zoe;
            }
            if (route_value
                == static_cast<std::int64_t>(DamageRoute::MountedZoe))
            {
                return DamageRoute::MountedZoe;
            }
            return DamageRoute::Foreign;
        }
        catch (...)
        {
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            g_lua_failures.fetch_add(1, std::memory_order_relaxed);
            log_event("DAMAGE_ROUTE_FAILED", defender);
            return DamageRoute::Foreign;
        }
    }

    bool lua_should_reject_v2(
        void* defender,
        void* attacker,
        std::uint8_t attack_type,
        std::uint8_t weapon_type,
        bool is_explosion,
        void* damage_info,
        bool popup_boundary)
    {
        std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock);
        if (!lua_guard.owns_lock()) { return false; }
        if (g_inside_lua_callback)
        {
            return false;
        }

        // UE4SS supplies the matching Lua instance through the same-name C++
        // mod lifecycle callback. Looking the mod up here performs an exported
        // cross-module RTTI search inside the damage call and is not safe.
        const void* lua = g_lua_instance.load(std::memory_order_acquire);
        if (lua == nullptr)
        {
            const auto count = g_lua_unavailable.fetch_add(1, std::memory_order_relaxed) + 1;
            if (count <= 3)
            {
                log_event("LUA_STATE_UNAVAILABLE", defender, attacker, attack_type, damage_info);
            }
            return false;
        }
        std::uint64_t call_sequence{};
#if ZSF_NATIVE_DIAGNOSTICS
        call_sequence = g_lua_call_attempts.fetch_add(1, std::memory_order_relaxed) + 1;
        if constexpr (kVerboseDiagnostics)
        {
            if (call_sequence <= 3)
            {
                log_event("LUA_CALL_BEGIN", defender, attacker, attack_type, damage_info);
            }
        }
#endif
        if (!g_lua.is_global_function(lua, kLuaDecisionCallback))
        {
            const auto count = g_lua_unavailable.fetch_add(1, std::memory_order_relaxed) + 1;
            if (count <= 3)
            {
                log_event("LUA_CALLBACK_UNAVAILABLE", defender, attacker, attack_type, damage_info);
            }
            return false;
        }
        if constexpr (kVerboseDiagnostics)
        {
            if (call_sequence <= 3)
            {
                log_event("LUA_CALLBACK_FOUND", defender, attacker, attack_type, damage_info);
            }
        }

        const std::int32_t baseline = g_lua.get_stack_size(lua);
        g_inside_lua_callback = true;
        try
        {
            g_lua.prepare_function_call(lua, kLuaDecisionCallback);
            g_lua.auto_construct_object(lua, defender);
            g_lua.auto_construct_object(lua, attacker);
            g_lua.set_integer(lua, attack_type);
            g_lua.set_integer(lua, weapon_type);
            g_lua.set_bool(lua, is_explosion);
            g_lua.set_integer(
                lua,
                static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(damage_info)));
            g_lua.set_bool(lua, popup_boundary);
            g_lua.call_function(lua, 7, 1);
            if constexpr (kVerboseDiagnostics)
            {
                if (call_sequence <= 3)
                {
                    log_event("LUA_CALL_RETURNED", defender, attacker, attack_type, damage_info);
                }
            }
            if (!g_lua.is_bool(lua, -1))
            {
                restore_lua_stack(lua, baseline);
                g_inside_lua_callback = false;
                g_lua_failures.fetch_add(1, std::memory_order_relaxed);
                log_event("LUA_NON_BOOLEAN_RESULT", defender, attacker, attack_type, damage_info);
                return false;
            }
            const bool reject = g_lua.get_bool(lua, -1);
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            return reject;
        }
        catch (const std::exception& error)
        {
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            g_lua_failures.fetch_add(1, std::memory_order_relaxed);
#if ZSF_NATIVE_DIAGNOSTICS
            char line[1024]{};
            std::snprintf(
                line,
                sizeof(line),
                "event=LUA_EXCEPTION error=%s defender=%p attacker=%p attack_type=%u damage_info=%p\n",
                error.what(),
                defender,
                attacker,
                static_cast<unsigned int>(attack_type),
                damage_info);
            write_text(line);
#else
            (void)error;
#endif
            return false;
        }
        catch (...)
        {
            restore_lua_stack(lua, baseline);
            g_inside_lua_callback = false;
            g_lua_failures.fetch_add(1, std::memory_order_relaxed);
            log_event("LUA_UNKNOWN_EXCEPTION", defender, attacker, attack_type, damage_info);
            return false;
        }
    }

    void log_action_event(
        const char* event,
        void* component,
        void* queued_action,
        void* current_action,
        std::int32_t queue_count)
    {
#if ZSF_NATIVE_DIAGNOSTICS
        if (!kVerboseDiagnostics
            && std::strcmp(event, "ROLL_QUEUE_NOT_EXACT") != 0
            && std::strcmp(event, "ROLL_QUEUE_PROMOTION_FAILED") != 0)
        {
            return;
        }
        char line[512]{};
        std::snprintf(
            line,
            sizeof(line),
            "event=%s tick=%llu component=%p queued_action=%p current_action=%p queue_count=%d\n",
            event,
            static_cast<unsigned long long>(GetTickCount64()),
            component,
            queued_action,
            current_action,
            queue_count);
        write_text(line);
#else
        (void)event;
        (void)component;
        (void)queued_action;
        (void)current_action;
        (void)queue_count;
#endif
    }

    struct DodgeQueueSnapshot
    {
        void* current_action{};
        void** queue_data{};
        std::int32_t queue_count{};
        void* first_queued_action{};
    };

    bool snapshot_dodge_queue(void* component, DodgeQueueSnapshot& snapshot)
    {
        snapshot = {};
        // Header validity alone says nothing about the queue fields. Check the
        // full field range, then guard every copy against invalidation between
        // VirtualQuery and the read. The single-entry read is all promotion
        // needs; multi-entry queues are never traversed or changed here.
        if (!is_valid_game_object(component,
                kActionQueueCountOffset + sizeof(std::int32_t))) return false;
        __try
        {
            const auto* bytes = static_cast<const unsigned char*>(component);
            std::memcpy(&snapshot.current_action, bytes + kCurrentActionOffset,
                sizeof(snapshot.current_action));
            std::memcpy(&snapshot.queue_data, bytes + kActionQueueDataOffset,
                sizeof(snapshot.queue_data));
            std::memcpy(&snapshot.queue_count, bytes + kActionQueueCountOffset,
                sizeof(snapshot.queue_count));
            if (snapshot.current_action == nullptr && snapshot.queue_count == 1)
            {
                if (!is_readable_region(snapshot.queue_data, sizeof(void*))) return false;
                std::memcpy(&snapshot.first_queued_action, snapshot.queue_data,
                    sizeof(snapshot.first_queued_action));
            }
            return true;
        }
        __except (EXCEPTION_EXECUTE_HANDLER)
        {
            snapshot = {};
            return false;
        }
    }

    struct ActionPromotionScope
    {
        ActionPromotionScope() { g_inside_action_promotion = true; }
        ~ActionPromotionScope() { g_inside_action_promotion = false; }
    };

    bool try_promote_queued_dodge(void* component, void* queued_action)
    {
        if (!g_inside_lua_callback
            || g_inside_action_promotion
            || component == nullptr
            || queued_action == nullptr
            || g_advance_action_queue == nullptr
            || !is_valid_game_object(queued_action))
        {
            return false;
        }

        DodgeQueueSnapshot before{};
        if (!snapshot_dodge_queue(component, before)) return false;

        // prepare_roll_slot() guarantees an empty component. Requiring one
        // exact queued object keeps this bridge from advancing unrelated game
        // actions if the live layout or call path ever changes.
        if (before.current_action != nullptr
            || before.queue_data == nullptr
            || before.queue_count != 1
            || before.first_queued_action != queued_action)
        {
            log_action_event(
                "ROLL_QUEUE_NOT_EXACT",
                component,
                queued_action,
                before.current_action,
                before.queue_count);
            return false;
        }

        {
            // Keep reentry blocked only around the existing engine call. A C++
            // exception must propagate normally and still release this flag.
            ActionPromotionScope promotion;
            // 큐 전환만 앞당기는 호출이라 흐른 시간은 0 이다. 쓰레기
            // DeltaTime 이 실행 중 액션의 틱으로 들어가지 않게 명시한다.
            g_advance_action_queue(component, 0.0F, nullptr, nullptr);
        }

        // Starting an action can run callbacks that retire its component.
        // Obtain a new validated snapshot instead of reusing pre-call reads.
        DodgeQueueSnapshot after{};
        const bool promoted = snapshot_dodge_queue(component, after)
            && after.current_action == queued_action
            && after.queue_count == 0
            && is_valid_game_object(after.current_action);
        log_action_event(
            promoted ? "ROLL_QUEUE_PROMOTED" : "ROLL_QUEUE_PROMOTION_FAILED",
            component,
            queued_action,
            after.current_action,
            after.queue_count);
        return promoted;
    }

    void close_action_gate()
    {
        g_action_gate_active.store(false, std::memory_order_release);
        g_action_gate_mounted.store(false, std::memory_order_release);
        g_action_gate_launcher.store(false, std::memory_order_release);
        g_action_gate_component.store(0, std::memory_order_release);
    }

    // Pull the complete gate context from Lua on a slow cadence: {active,
    // component, mounted, launcher, step_l, step_r, melee_bare, melee_gun},
    // passing the cumulative removal counter so Lua can surface it in logs.
    // A missing callback (older Lua) clears the gate. Called only from
    // service_lua_requests_on_game_thread() at a game-thread hook entry -
    // never from the update thread (2026-08-20 crash-class fix) - and the
    // gating decisions themselves work purely on the cached integers.
    void pull_action_gate_context()
    {
        std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock);
        if (!lua_guard.owns_lock()) { return; }
        if (g_action_gate_faulted.load(std::memory_order_acquire))
        {
            // A caught fault retired the gate for the session.
            close_action_gate();
            return;
        }
        const void* lua = g_lua_instance.load(std::memory_order_acquire);
        if (lua == nullptr || g_inside_lua_callback
            || !g_lua.is_global_function(lua, kLuaActionGateContextCallback))
        {
            close_action_gate();
            return;
        }
        const std::int32_t baseline = g_lua.get_stack_size(lua);
        g_inside_lua_callback = true;
        bool ok = false;
        bool active = false;
        bool mounted = false;
        bool launcher = false;
        std::uintptr_t component{};
        std::uintptr_t step_left{};
        std::uintptr_t step_right{};
        std::uintptr_t melee_bare{};
        std::uintptr_t melee_gun{};
        try
        {
            g_lua.prepare_function_call(lua, kLuaActionGateContextCallback);
            // Cumulative gate telemetry rides along as arguments so Lua can
            // log firings and attribute the melee route numerically. Lua
            // ignores extra arguments, so an older script stays compatible.
            g_lua.set_integer(
                lua,
                static_cast<std::int64_t>(
                    g_action_gate_removals.load(std::memory_order_relaxed)));
            g_lua.set_integer(
                lua,
                static_cast<std::int64_t>(
                    g_action_gate_promotion_purges.load(
                        std::memory_order_relaxed)));
            g_lua.set_integer(
                lua,
                static_cast<std::int64_t>(
                    g_action_gate_component_hits.load(
                        std::memory_order_relaxed)));
            g_lua.set_integer(
                lua,
                static_cast<std::int64_t>(
                    g_action_gate_class_matches.load(
                        std::memory_order_relaxed)));
            g_lua.call_function(lua, 4, 8);
            // Returns land in call order: the first value is deepest.
            if (g_lua.is_bool(lua, -8) && g_lua.is_integer(lua, -7)
                && g_lua.is_bool(lua, -6) && g_lua.is_bool(lua, -5)
                && g_lua.is_integer(lua, -4) && g_lua.is_integer(lua, -3)
                && g_lua.is_integer(lua, -2) && g_lua.is_integer(lua, -1))
            {
                active = g_lua.get_bool(lua, -8);
                component = static_cast<std::uintptr_t>(
                    g_lua.get_integer(lua, -7));
                mounted = g_lua.get_bool(lua, -6);
                launcher = g_lua.get_bool(lua, -5);
                step_left = static_cast<std::uintptr_t>(
                    g_lua.get_integer(lua, -4));
                step_right = static_cast<std::uintptr_t>(
                    g_lua.get_integer(lua, -3));
                melee_bare = static_cast<std::uintptr_t>(
                    g_lua.get_integer(lua, -2));
                melee_gun = static_cast<std::uintptr_t>(
                    g_lua.get_integer(lua, -1));
                ok = true;
            }
            restore_lua_stack(lua, baseline);
        }
        catch (...)
        {
            restore_lua_stack(lua, baseline);
            g_lua_failures.fetch_add(1, std::memory_order_relaxed);
            ok = false;
        }
        g_inside_lua_callback = false;
        if (!ok || !active || component == 0)
        {
            close_action_gate();
            return;
        }
        g_action_gate_component.store(component, std::memory_order_release);
        g_action_gate_mounted.store(mounted, std::memory_order_release);
        g_action_gate_launcher.store(launcher, std::memory_order_release);
        g_action_gate_step_left.store(step_left, std::memory_order_release);
        g_action_gate_step_right.store(step_right, std::memory_order_release);
        g_action_gate_melee_bare.store(melee_bare, std::memory_order_release);
        g_action_gate_melee_gun.store(melee_gun, std::memory_order_release);
        g_action_gate_active.store(true, std::memory_order_release);
    }

    // Game-thread service point for the update thread's Lua requests. Called
    // at the top of every inline hook, i.e. on the game thread and outside
    // any Lua callback, so the lua_State is only ever pumped from the one
    // thread that also runs every other Lua callsite (damage route/decision,
    // UE4SS's own Lua hooks and scheduled actions). Servicing before the
    // hook's own work also means a pending gate refresh lands before the
    // very action decision that needs it.
    void service_lua_requests_on_game_thread()
    {
        if (g_inside_lua_callback
            || !g_bridge_operational.load(std::memory_order_acquire))
        {
            return;
        }
        if (g_ready_notify_requested.load(std::memory_order_acquire)
            && g_ready_notify_requested.exchange(
                false, std::memory_order_acq_rel))
        {
            // Deferred Lua bootstrap can outlast the loading screen. A failed
            // attempt waits for the next 250 ms request; do not permanently
            // abandon this live owner or retry at every native hook entry.
            notify_lua_ready();
        }
        if (g_gate_pull_requested.load(std::memory_order_acquire)
            && g_gate_pull_requested.exchange(false, std::memory_order_acq_rel))
        {
            pull_action_gate_context();
        }
    }

    // Pure cached-integer decision. No Lua, no reflection, no reads outside
    // the atomics - safe at any hook point.
    bool action_gate_blocks_class(void* action_class)
    {
        if (action_class == nullptr)
        {
            return false;
        }
        const auto cls = reinterpret_cast<std::uintptr_t>(action_class);
        const auto melee_bare =
            g_action_gate_melee_bare.load(std::memory_order_acquire);
        const auto melee_gun =
            g_action_gate_melee_gun.load(std::memory_order_acquire);
        if (g_action_gate_mounted.load(std::memory_order_acquire))
        {
            const auto step_left =
                g_action_gate_step_left.load(std::memory_order_acquire);
            const auto step_right =
                g_action_gate_step_right.load(std::memory_order_acquire);
            if ((step_left != 0 && cls == step_left)
                || (step_right != 0 && cls == step_right)
                || (melee_bare != 0 && cls == melee_bare)
                || (melee_gun != 0 && cls == melee_gun))
            {
                return true;
            }
        }
        if (g_action_gate_launcher.load(std::memory_order_acquire))
        {
            if ((melee_bare != 0 && cls == melee_bare)
                || (melee_gun != 0 && cls == melee_gun))
            {
                return true;
            }
        }
        return false;
    }

    // SEH-guarded body for the queue edit. Every field access sits inside the
    // structured handler so a torn/reallocating action component (observed as a
    // crash in the live gate) degrades to "removed nothing" instead of an
    // access violation. No C++ objects live here, so SEH and unwinding do not
    // mix. Returns 1 on removal, 0 on no-op, -1 on a caught fault.
    //
    // Unlike the dodge promotion, this runs while Zoe usually has a live
    // current action (combat), so the running action is never a precondition
    // and never touched: only the pending queue is searched for the exact
    // object PlayAction just appended, within a small bounded count. The
    // 2026-08-19 checkpoint identified the old current==nullptr requirement
    // as the reason the gate never removed anything in real combat - and the
    // queued backlog it left behind kept replaying melee after combat ended.
    int seh_remove_queued_action(
        unsigned char* component_bytes,
        void* queued_action)
    {
        __try
        {
            void** queue_data{};
            std::int32_t queue_count{};
            std::memcpy(
                &queue_data,
                component_bytes + kActionQueueDataOffset,
                sizeof(queue_data));
            std::memcpy(
                &queue_count,
                component_bytes + kActionQueueCountOffset,
                sizeof(queue_count));
            if (queue_data == nullptr
                || queue_count < 1
                || queue_count > kActionQueueMaxScan
                || !is_readable_region(
                    queue_data,
                    static_cast<std::size_t>(queue_count) * sizeof(void*)))
            {
                return 0;
            }
            // PlayAction appends, so the target is almost always the tail.
            std::int32_t found = -1;
            for (std::int32_t index = queue_count - 1; index >= 0; --index)
            {
                if (queue_data[index] == queued_action)
                {
                    found = index;
                    break;
                }
            }
            if (found < 0)
            {
                return 0;
            }
            for (std::int32_t index = found; index + 1 < queue_count; ++index)
            {
                queue_data[index] = queue_data[index + 1];
            }
            queue_data[queue_count - 1] = nullptr;
            const std::int32_t shrunk = queue_count - 1;
            std::memcpy(
                component_bytes + kActionQueueCountOffset,
                &shrunk,
                sizeof(shrunk));
            return 1;
        }
        __except (EXCEPTION_EXECUTE_HANDLER)
        {
            return -1;
        }
    }

    // Remove the exact action PlayAction just queued, without touching the
    // running current action. Reuses the same validated layout as the dodge
    // promotion: current==null, queue holds exactly this one object. A mismatch
    // (unexpected layout or path) removes nothing, so the action simply runs -
    // never a crash.
    bool try_remove_queued_action(void* component, void* queued_action)
    {
        if (g_inside_action_promotion
            || component == nullptr
            || queued_action == nullptr
            || !is_valid_game_object(component)
            || !is_valid_game_object(queued_action))
        {
            return false;
        }
        const int outcome = seh_remove_queued_action(
            static_cast<unsigned char*>(component),
            queued_action);
        if (outcome == 1)
        {
            g_action_gate_removals.fetch_add(1, std::memory_order_relaxed);
            return true;
        }
        if (outcome == -1)
        {
            // A structured fault was caught rather than crashing. Retire the
            // gate for the rest of the session so a repeating fault cannot
            // keep paying that cost; the mod reverts to stock action flow.
            g_action_gate_faulted.store(true, std::memory_order_release);
            g_action_gate_active.store(false, std::memory_order_release);
            log_event("ACTION_GATE_FAULTED");
        }
        return false;
    }

    // SEH-guarded purge of every blocked-class entry in the pending queue,
    // run at the queue-promotion boundary. run12 (2026-08-19) proved the
    // PlayAction hooks never fire for combat-AI pushes (live gate, visible
    // melee, zero removals), so enforcement moved to the one choke point
    // every queued action must pass to start. Bounded scan, class pointers
    // read defensively; kept entries keep their relative order. Returns the
    // removed count, or -1 on a caught fault.
    int seh_purge_blocked_queue(unsigned char* component_bytes)
    {
        __try
        {
            void** queue_data{};
            std::int32_t queue_count{};
            std::memcpy(
                &queue_data,
                component_bytes + kActionQueueDataOffset,
                sizeof(queue_data));
            std::memcpy(
                &queue_count,
                component_bytes + kActionQueueCountOffset,
                sizeof(queue_count));
            if (queue_data == nullptr
                || queue_count < 1
                || queue_count > kActionQueueMaxScan
                || !is_readable_region(
                    queue_data,
                    static_cast<std::size_t>(queue_count) * sizeof(void*)))
            {
                return 0;
            }
            std::int32_t kept = 0;
            std::int32_t removed = 0;
            for (std::int32_t index = 0; index < queue_count; ++index)
            {
                void* action = queue_data[index];
                void* action_class = nullptr;
                if (action != nullptr
                    && is_readable_region(
                        action,
                        kObjectClassPrivateOffset + sizeof(void*)))
                {
                    std::memcpy(
                        &action_class,
                        static_cast<unsigned char*>(action)
                            + kObjectClassPrivateOffset,
                        sizeof(action_class));
                }
                if (action_gate_blocks_class(action_class))
                {
                    ++removed;
                    continue;
                }
                queue_data[kept] = action;
                ++kept;
            }
            if (removed == 0)
            {
                return 0;
            }
            for (std::int32_t index = kept; index < queue_count; ++index)
            {
                queue_data[index] = nullptr;
            }
            std::memcpy(
                component_bytes + kActionQueueCountOffset,
                &kept,
                sizeof(kept));
            return removed;
        }
        __except (EXCEPTION_EXECUTE_HANDLER)
        {
            return -1;
        }
    }

    bool component_is_gated(void* component)
    {
        if (g_action_gate_faulted.load(std::memory_order_acquire)
            || !g_action_gate_active.load(std::memory_order_acquire))
        {
            return false;
        }
        const auto cached =
            g_action_gate_component.load(std::memory_order_acquire);
        return cached != 0
            && reinterpret_cast<std::uintptr_t>(component) == cached;
    }

    // SEH-guarded ClassPrivate read. is_valid_game_object only guarantees the
    // first 0x10 bytes; ClassPrivate sits at [0x10, 0x18), so the read is
    // wrapped rather than trusted.
    void* seh_read_object_class(unsigned char* action_bytes)
    {
        __try
        {
            void* cls{};
            std::memcpy(
                &cls,
                action_bytes + kObjectClassPrivateOffset,
                sizeof(cls));
            return cls;
        }
        __except (EXCEPTION_EXECUTE_HANDLER)
        {
            return nullptr;
        }
    }

    void* action_object_class(void* action)
    {
        if (!is_valid_game_object(
                action, kObjectClassPrivateOffset + sizeof(void*)))
        {
            return nullptr;
        }
        return seh_read_object_class(static_cast<unsigned char*>(action));
    }

    void* __fastcall play_action_hook(
        void* component,
        void* play_request,
        void* action_class,
        void* r9_passthrough)
    {
        service_lua_requests_on_game_thread();
        void* action = g_play_action_original(
            component,
            play_request,
            action_class,
            r9_passthrough);
        if (!g_bridge_operational.load(std::memory_order_acquire))
        {
            return action;
        }
        if (component_is_gated(component))
        {
            g_action_gate_component_hits.fetch_add(
                1, std::memory_order_relaxed);
            // 클래스 판정은 생성된 액션 객체에서 직접 읽는다. 이전
            // 구현은 RDX 슬롯 인자를 클래스로 오인해 단 한 번도
            // 매치되지 않았다(실제 클래스는 R8 에 실려 온다 - 덤프
            // 실증). 반환 액션의 클래스 읽기는 ABI 가정과 무관하다.
            if (action_gate_blocks_class(action_object_class(action)))
            {
                g_action_gate_class_matches.fetch_add(
                    1, std::memory_order_relaxed);
                try_remove_queued_action(component, action);
                return action;
            }
        }
        try_promote_queued_dodge(component, action);
        return action;
    }

    void* __fastcall play_action_by_type_hook(
        void* component,
        void* action_target,
        void* action_type_r8,
        void* r9_passthrough)
    {
        service_lua_requests_on_game_thread();
        void* action = g_play_action_by_type_original(
            component,
            action_target,
            action_type_r8,
            r9_passthrough);
        if (!g_bridge_operational.load(std::memory_order_acquire))
        {
            return action;
        }
        if (component_is_gated(component))
        {
            g_action_gate_component_hits.fetch_add(
                1, std::memory_order_relaxed);
            if (action_gate_blocks_class(action_object_class(action)))
            {
                g_action_gate_class_matches.fetch_add(
                    1, std::memory_order_relaxed);
                try_remove_queued_action(component, action);
                return action;
            }
        }
        try_promote_queued_dodge(component, action);
        return action;
    }

    // Queue-promotion boundary. Whatever native route queued an action, it
    // can only become the running action through this routine, so the gate's
    // enforcement lives here; the PlayAction hooks stay as telemetry and as
    // the earliest removal point for the routes they do see. The dodge
    // promotion path calls the trampoline directly and never re-enters.
    void __fastcall advance_action_queue_hook(
        void* component,
        float delta_time,
        void* r8_passthrough,
        void* r9_passthrough)
    {
        if (g_bridge_operational.load(std::memory_order_acquire)
            && component_is_gated(component)
            && is_valid_game_object(component))
        {
            const int purged = seh_purge_blocked_queue(
                static_cast<unsigned char*>(component));
            if (purged > 0)
            {
                g_action_gate_promotion_purges.fetch_add(
                    static_cast<std::uint64_t>(purged),
                    std::memory_order_relaxed);
            }
            else if (purged == -1)
            {
                g_action_gate_faulted.store(true, std::memory_order_release);
                g_action_gate_active.store(false, std::memory_order_release);
                log_event("ACTION_GATE_FAULTED");
            }
        }
        g_advance_action_queue(
            component,
            delta_time,
            r8_passthrough,
            r9_passthrough);
    }

    void dispatch_mounted_damage(
        void* reaction_component,
        void* damage_info,
        void* entry_r8,
        void* entry_r9,
        std::int32_t native_damage,
        std::int32_t base_power,
        DamageRoute route = DamageRoute::MountedZoe)
    {
        const auto route_value = static_cast<std::int64_t>(route);
        const bool suppress_reaction = route_value < 2000;
        const auto percent = route == DamageRoute::MountedZoe
            ? kMountedDamagePercent : static_cast<std::int32_t>(route_value % 1000);
        auto* bytes = static_cast<unsigned char*>(damage_info);
        const std::int32_t scaled_native_damage =
            scale_mounted_damage(native_damage, percent);
        const std::int32_t scaled_base_power =
            scale_mounted_damage(base_power, percent);
        std::memcpy(
            bytes + kNativeDamageOffset,
            &scaled_native_damage,
            sizeof(scaled_native_damage));
        std::memcpy(
            bytes + kBasePowerOffset,
            &scaled_base_power,
            sizeof(scaled_base_power));
        HelicopterDamageReactionSnapshot snapshot{};
        if (suppress_reaction) snapshot = suppress_helicopter_damage_reaction(damage_info);
        g_damage_original(reaction_component, damage_info, entry_r8, entry_r9);
        if (suppress_reaction) restore_helicopter_damage_reaction(damage_info, snapshot);
        std::memcpy(
            bytes + kNativeDamageOffset,
            &native_damage,
            sizeof(native_damage));
        std::memcpy(
            bytes + kBasePowerOffset,
            &base_power,
            sizeof(base_power));
    }

    std::uint64_t __fastcall damage_popup_hook(
        void* popup_manager,
        void* damage_info,
        void* defender,
        void* r9_passthrough)
    {
        service_lua_requests_on_game_thread();
        if (!g_bridge_operational.load(std::memory_order_acquire)
            || !g_popup_hook_operational.load(std::memory_order_acquire)
            || popup_manager == nullptr
            || damage_info == nullptr
            || defender == nullptr
            || !is_valid_game_object(popup_manager)
            || !is_valid_game_object(defender))
        {
            return g_damage_popup_original(
                popup_manager, damage_info, defender, r9_passthrough);
        }

        const auto route = lua_damage_route(defender);
        if (route == DamageRoute::Foreign)
        {
            return g_damage_popup_original(
                popup_manager, damage_info, defender, r9_passthrough);
        }

        const auto hit = make_damage_hit_key(defender, damage_info);
        if (!is_direct_attack(hit.attack_type)
            || hit.attacker == nullptr
            || hit.attacker == defender
            || !is_valid_game_object(hit.attacker))
        {
            return g_damage_popup_original(
                popup_manager, damage_info, defender, r9_passthrough);
        }

#if ZSF_NATIVE_DIAGNOSTICS
        g_popup_detected.fetch_add(1, std::memory_order_relaxed);
#endif
        notify_popup_event(PopupEvent::Detected);

        std::uint64_t expired{};
        DamageDecision cached_decision{DamageDecision::Pass};
        if (consume_damage_token(hit, cached_decision, expired))
        {
            notify_popup_event(PopupEvent::Expired, expired);
            notify_popup_event(PopupEvent::Consumed);
            if (cached_decision == DamageDecision::Reject)
            {
#if ZSF_NATIVE_DIAGNOSTICS
                g_popup_suppressed.fetch_add(1, std::memory_order_relaxed);
#endif
                notify_popup_event(PopupEvent::Suppressed);
                return kNoDamagePopupId;
            }
            return g_damage_popup_original(
                popup_manager, damage_info, defender, r9_passthrough);
        }
        notify_popup_event(PopupEvent::Expired, expired);

        if (is_mounted_route(route))
        {
            const auto replaced = store_damage_token(
                hit,
                DamageDecision::Mounted);
            notify_popup_event(PopupEvent::Expired, replaced);
            return g_damage_popup_original(
                popup_manager, damage_info, defender, r9_passthrough);
        }

        if (lua_should_reject_v2(
                defender,
                hit.attacker,
                hit.attack_type,
                hit.weapon_type,
                hit.is_explosion,
                damage_info,
                true))
        {
            const auto replaced = store_damage_token(
                hit,
                DamageDecision::Reject);
            notify_popup_event(PopupEvent::Expired, replaced);
#if ZSF_NATIVE_DIAGNOSTICS
            g_popup_suppressed.fetch_add(1, std::memory_order_relaxed);
#endif
            notify_popup_event(PopupEvent::Suppressed);
            return kNoDamagePopupId;
        }

        const auto replaced = store_damage_token(hit, DamageDecision::Pass);
        notify_popup_event(PopupEvent::Expired, replaced);
        return g_damage_popup_original(
            popup_manager, damage_info, defender, r9_passthrough);
    }

    void __fastcall damage_entry_hook(
        void* reaction_component,
        void* damage_info,
        void* entry_r8,
        void* entry_r9)
    {
        service_lua_requests_on_game_thread();
        if (!g_bridge_operational.load(std::memory_order_acquire)
            || reaction_component == nullptr
            || damage_info == nullptr
            || !is_valid_game_object(reaction_component))
        {
            g_damage_original(
                reaction_component, damage_info, entry_r8, entry_r9);
            return;
        }

        auto* bytes = static_cast<unsigned char*>(damage_info);
        const std::uint8_t attack_type = bytes[kAttackTypeOffset];
#if ZSF_NATIVE_DIAGNOSTICS
        const auto entry_sequence = g_entry_calls.fetch_add(1, std::memory_order_relaxed) + 1;
        if constexpr (kVerboseDiagnostics)
        {
            if (entry_sequence <= 24)
            {
                log_event(
                    "DAMAGE_ENTRY_OBSERVED",
                    nullptr,
                    nullptr,
                    attack_type,
                    damage_info,
                    reaction_component);
            }
        }
#endif
        void* defender = g_resolve_owner(reaction_component);
        const auto route = defender != nullptr
            ? lua_damage_route(defender)
            : DamageRoute::Foreign;
        if (route == DamageRoute::Foreign)
        {
            g_damage_original(
                reaction_component, damage_info, entry_r8, entry_r9);
            return;
        }
        void* attacker{};
        std::memcpy(
            &attacker,
            bytes + kAttackerOffset,
            sizeof(attacker));
        if (is_mounted_route(route))
        {
            std::int32_t native_damage{};
            std::int32_t base_power{};
            std::memcpy(
                &native_damage,
                bytes + kNativeDamageOffset,
                sizeof(native_damage));
            std::memcpy(
                &base_power,
                bytes + kBasePowerOffset,
                sizeof(base_power));
            if (is_direct_attack(attack_type)
                && attacker != nullptr
                && attacker != defender
                && is_valid_game_object(attacker)
                && g_popup_hook_operational.load(std::memory_order_acquire))
            {
                const auto hit = make_damage_hit_key(defender, damage_info);
                const auto replaced = store_damage_token(
                    hit,
                    DamageDecision::Mounted);
                notify_popup_event(PopupEvent::Expired, replaced);
            }
            dispatch_mounted_damage(
                reaction_component,
                damage_info,
                entry_r8,
                entry_r9,
                native_damage,
                base_power, route);
            return;
        }

        if (!is_direct_attack(attack_type))
        {
            g_damage_original(
                reaction_component, damage_info, entry_r8, entry_r9);
            return;
        }
        if (attacker == nullptr
            || defender == attacker
            || !is_valid_game_object(attacker)
            || !is_valid_game_object(defender))
        {
            g_damage_original(
                reaction_component, damage_info, entry_r8, entry_r9);
            return;
        }

        const auto hit = make_damage_hit_key(defender, damage_info);
        if (g_popup_hook_operational.load(std::memory_order_acquire))
        {
            std::uint64_t expired{};
            DamageDecision cached_decision{DamageDecision::Pass};
            if (consume_damage_token(hit, cached_decision, expired))
            {
                notify_popup_event(PopupEvent::Expired, expired);
                notify_popup_event(PopupEvent::Consumed);
                if (cached_decision == DamageDecision::Reject)
                {
#if ZSF_NATIVE_DIAGNOSTICS
                    g_rejected_hits.fetch_add(1, std::memory_order_relaxed);
#endif
                    return;
                }
                // A popup token must not reapply mounted scaling after the
                // current route has already returned to ordinary Zoe.
                g_damage_original(
                    reaction_component, damage_info, entry_r8, entry_r9);
                return;
            }
            notify_popup_event(PopupEvent::Expired, expired);
        }

#if ZSF_NATIVE_DIAGNOSTICS
        const auto direct_sequence = g_direct_hits.fetch_add(1, std::memory_order_relaxed) + 1;
        if constexpr (kVerboseDiagnostics)
        {
            if (direct_sequence <= 24)
            {
                log_event(
                    "DIRECT_HIT_OBSERVED",
                    defender,
                    attacker,
                    attack_type,
                    damage_info,
                    reaction_component);
            }
        }
#endif
        const std::uint8_t weapon_type = bytes[kWeaponTypeOffset];
        const bool is_explosion = bytes[kExplosionOffset] != 0;
        if (lua_should_reject_v2(
                defender,
                attacker,
                attack_type,
                weapon_type,
                is_explosion,
                damage_info,
                false))
        {
#if ZSF_NATIVE_DIAGNOSTICS
            g_rejected_hits.fetch_add(1, std::memory_order_relaxed);
#endif
            if (g_popup_hook_operational.load(std::memory_order_acquire))
            {
                const auto replaced = store_damage_token(
                    hit,
                    DamageDecision::Reject);
                notify_popup_event(PopupEvent::Expired, replaced);
            }
            return;
        }

        if (g_popup_hook_operational.load(std::memory_order_acquire))
        {
            const auto replaced = store_damage_token(
                hit,
                DamageDecision::Pass);
            notify_popup_event(PopupEvent::Expired, replaced);
        }
        g_damage_original(
                reaction_component, damage_info, entry_r8, entry_r9);
    }

    bool write_absolute_jump(
        unsigned char* destination,
        const void* target,
        std::size_t length)
    {
        if (length < 12)
        {
            return false;
        }
        destination[0] = 0x48;
        destination[1] = 0xB8;
        const auto target_address = reinterpret_cast<std::uintptr_t>(target);
        std::memcpy(destination + 2, &target_address, sizeof(target_address));
        destination[10] = 0xFF;
        destination[11] = 0xE0;
        for (std::size_t index = 12; index < length; ++index)
        {
            destination[index] = 0x90;
        }
        return true;
    }

    void write_register_preserving_jump(
        unsigned char* destination,
        const void* target)
    {
        // jmp qword ptr [rip+0]; dq target
        // The implementation prologue deliberately keeps its entry RSP in
        // RAX, so the trampoline return path must not use RAX as scratch.
        destination[0] = 0xFF;
        destination[1] = 0x25;
        std::memset(destination + 2, 0, 4);
        const auto target_address = reinterpret_cast<std::uintptr_t>(target);
        std::memcpy(destination + 6, &target_address, sizeof(target_address));
    }

    // Installed detours and their trampolines have process lifetime. UE4SS
    // does not provide a game-thread quiescence barrier for native uninstall;
    // rewriting live entry bytes or freeing a trampoline there races callers.
    // Retiring the bridge therefore disables its work, not the original-call
    // path. Pin this DLL before publishing any jump, including partial setup.
    bool pin_hook_module()
    {
        return g_pinned_hook_module != nullptr
            || GetModuleHandleExW(
                GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                reinterpret_cast<LPCWSTR>(&g_bridge_operational),
                &g_pinned_hook_module) != 0;
    }

    template <typename Function>
    bool install_inline_hook(
        InlineHook& hook,
        std::uintptr_t target_rva,
        const unsigned char* signature,
        std::size_t signature_size,
        const void* detour,
        Function& original)
    {
        if (hook.target != nullptr || signature_size < 12
            || signature_size > sizeof(hook.original)
            || target_rva > g_game_size
            || signature_size > g_game_size - target_rva)
        {
            return false;
        }
        hook.target = g_game_base + target_rva;
        hook.length = signature_size;
        if (std::memcmp(
                hook.target,
                signature,
                signature_size) != 0)
        {
            // A signature mismatch is an unsupported optional boundary, not
            // a partially-installed hook. Clear the target so cleanup cannot
            // copy an uninitialized original-byte buffer over game code.
            hook = {};
            return false;
        }
        std::memcpy(hook.original, hook.target, hook.length);
        hook.trampoline = static_cast<unsigned char*>(VirtualAlloc(
            nullptr,
            hook.length + 14,
            MEM_COMMIT | MEM_RESERVE,
            PAGE_EXECUTE_READWRITE));
        if (hook.trampoline == nullptr)
        {
            hook = {};
            return false;
        }
        std::memcpy(hook.trampoline, hook.original, hook.length);
        write_register_preserving_jump(
            hook.trampoline + hook.length,
            hook.target + hook.length);

        DWORD old_protect{};
        if (!FlushInstructionCache(GetCurrentProcess(), hook.trampoline, hook.length + 14)
            || !VirtualProtect(hook.trampoline, hook.length + 14,
                PAGE_EXECUTE_READ, &old_protect)
            || !pin_hook_module()
            || !VirtualProtect(
                hook.target,
                hook.length,
                PAGE_EXECUTE_READWRITE,
                &old_protect))
        {
            VirtualFree(hook.trampoline, 0, MEM_RELEASE);
            hook = {};
            return false;
        }
        // Publish the original-call destination BEFORE the entry can jump to
        // its detour. Do not clear or repoint it after publishing the hook.
        original = reinterpret_cast<Function>(hook.trampoline);
        write_absolute_jump(
            hook.target,
            detour,
            hook.length);
        const bool flushed = FlushInstructionCache(
            GetCurrentProcess(), hook.target, hook.length) != 0;
        DWORD ignored{};
        const bool protected_again = VirtualProtect(
            hook.target, hook.length, old_protect, &ignored) != 0;
        // A failure after publication must leave this original-call path
        // intact. The caller keeps the bridge (or optional popup) inactive.
        return flushed && protected_again;
    }

    // Kept separate from combat routing: no Lua, actor search, timer, asset
    // request or selection mutation is allowed in this completion guard.
#include "glider_guard_runtime.inl"

    bool install_hooks()
    {
        if (!install_inline_hook(
                g_play_action_hook,
                kPlayActionRva,
                kPlayActionSignature,
                sizeof(kPlayActionSignature),
                reinterpret_cast<const void*>(&play_action_hook),
                g_play_action_original))
        {
            return false;
        }
        if (!install_inline_hook(
                g_play_action_by_type_hook,
                kPlayActionByTypeRva,
                kPlayActionByTypeSignature,
                sizeof(kPlayActionByTypeSignature),
                reinterpret_cast<const void*>(&play_action_by_type_hook),
                g_play_action_by_type_original))
        {
            return false;
        }

        // Promotion-boundary hook. The internal caller pointer is repointed
        // to the trampoline so the dodge promotion path (and the hook body
        // itself) reach the original routine without re-entering the gate.
        if (!install_inline_hook(
                g_advance_action_queue_hook,
                kAdvanceActionQueueRva,
                kAdvanceActionQueueSignature,
                sizeof(kAdvanceActionQueueSignature),
                reinterpret_cast<const void*>(&advance_action_queue_hook),
                g_advance_action_queue))
        {
            return false;
        }

        if (!install_inline_hook(
                g_damage_hook,
                kDamageEntryRva,
                kDamageEntrySignature,
                sizeof(kDamageEntrySignature),
                reinterpret_cast<const void*>(&damage_entry_hook),
                g_damage_original))
        {
            return false;
        }

        // UI suppression is optional. A game update that changes only this
        // signature must leave the proven damage rejection path operational.
        if (install_inline_hook(
                g_damage_popup_hook,
                kDamagePopupRva,
                kDamagePopupSignature,
                sizeof(kDamagePopupSignature),
                reinterpret_cast<const void*>(&damage_popup_hook),
                g_damage_popup_original))
        {
            g_popup_hook_operational.store(true, std::memory_order_release);
        }
        else
        {
            g_popup_hook_operational.store(false, std::memory_order_release);
            clear_damage_tokens();
            log_event("DAMAGE_POPUP_HOOK_DISABLED");
        }
        if (g_lua.register_function != nullptr && g_lua.get_mod_ref != nullptr
            && g_lua.is_in_game_thread_raw != nullptr
            && install_inline_hook(
                g_set_sp_hook, kSetSPRva, kSetSPSignature,
                sizeof(kSetSPSignature), reinterpret_cast<const void*>(&set_sp_hook),
                g_set_sp_original))
        {
            g_sp_hook_operational.store(true, std::memory_order_release);
        }
        return true;
    }

    void retire_hooks()
    {
        // Keep all published original-call pointers, entry bytes, executable
        // trampolines and module code alive until the process exits. This is
        // bounded (seven hooks once per process), not a per-reload allocation.
        retire_glider_guard();
        clear_mounted_sp_context();
        g_sp_hook_operational.store(false, std::memory_order_release);
        g_popup_hook_operational.store(false, std::memory_order_release);
        clear_damage_tokens();
    }

#if ZSF_NATIVE_DIAGNOSTICS
    std::wstring log_path()
    {
        wchar_t module_path[MAX_PATH]{};
        GetModuleFileNameW(
            g_dll_module,
            module_path,
            static_cast<DWORD>(std::size(module_path)));
        std::wstring path(module_path);
        const auto separator = path.find_last_of(L"\\/");
        if (separator != std::wstring::npos)
        {
            path.resize(separator + 1);
        }
        path += L"zoe-native-dodge.log";
        return path;
    }
#endif

    bool initialize_bridge()
    {
        // No native hot reinstallation over our own live entry bytes. Lua
        // restarts still use on_lua_start/on_lua_stop without reinstalling.
        if (g_bridge_retired.load(std::memory_order_acquire)
            || g_bridge_initialized.exchange(true, std::memory_order_acq_rel))
        {
            return false;
        }
        reset_lua_attach_window();
        g_game_base = reinterpret_cast<unsigned char*>(GetModuleHandleW(nullptr));
        if (g_game_base == nullptr)
        {
            return false;
        }
        const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(g_game_base);
        const auto* nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(
            g_game_base + dos->e_lfanew);
        g_game_size = nt->OptionalHeader.SizeOfImage;

#if ZSF_NATIVE_DIAGNOSTICS
        const std::wstring path = log_path();
        g_log_file = CreateFileW(
            path.c_str(),
            GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            nullptr,
            CREATE_ALWAYS,
            FILE_ATTRIBUTE_NORMAL,
            nullptr);
#endif

        const bool build_ok = g_game_size == kExpectedImageSize
            && nt->FileHeader.TimeDateStamp == kExpectedTimestamp;
        const bool owner_ok = build_ok
            && std::memcmp(
                g_game_base + kResolveOwnerRva,
                kResolveOwnerSignature,
                sizeof(kResolveOwnerSignature)) == 0;
        const bool action_transition_ok = build_ok
            && std::memcmp(
                g_game_base + kAdvanceActionQueueRva,
                kAdvanceActionQueueSignature,
                sizeof(kAdvanceActionQueueSignature)) == 0;
        const bool lua_ok = resolve_lua_api();
        g_resolve_owner = reinterpret_cast<ResolveOwnerFunction>(
            g_game_base + kResolveOwnerRva);
        g_advance_action_queue = reinterpret_cast<AdvanceActionQueueFunction>(
            g_game_base + kAdvanceActionQueueRva);
        const bool hook_ok = build_ok
            && owner_ok
            && action_transition_ok
            && lua_ok
            && install_hooks();
        g_bridge_operational.store(hook_ok, std::memory_order_release);
        if (hook_ok) initialize_glider_guard();

#if ZSF_NATIVE_DIAGNOSTICS
        char line[896]{};
        std::snprintf(
            line,
            sizeof(line),
            "event=BRIDGE_START base=%p image_size=0x%llX timestamp=0x%08X build=%s owner=%s action_transition=%s lua_api=%s hooks=%s popup_hook=%s damage_rva=0x%llX popup_rva=0x%llX owner_rva=0x%llX play_action_rva=0x%llX play_action_type_rva=0x%llX action_transition_rva=0x%llX\n",
            g_game_base,
            static_cast<unsigned long long>(g_game_size),
            nt->FileHeader.TimeDateStamp,
            build_ok ? "PASS" : "FAIL",
            owner_ok ? "PASS" : "FAIL",
            action_transition_ok ? "PASS" : "FAIL",
            lua_ok ? "PASS" : "FAIL",
            hook_ok ? "PASS" : "FAIL",
            g_popup_hook_operational.load(std::memory_order_acquire)
                ? "PASS" : "DISABLED",
            static_cast<unsigned long long>(kDamageEntryRva),
            static_cast<unsigned long long>(kDamagePopupRva),
            static_cast<unsigned long long>(kResolveOwnerRva),
            static_cast<unsigned long long>(kPlayActionRva),
            static_cast<unsigned long long>(kPlayActionByTypeRva),
            static_cast<unsigned long long>(kAdvanceActionQueueRva));
        write_text(line);
#endif
        return hook_ok;
    }

    void shutdown_bridge()
    {
        g_bridge_retired.store(true, std::memory_order_release);
        g_bridge_operational.store(false, std::memory_order_release);
        std::lock_guard lua_guard(g_lua_lifetime_mutex);
        g_lua_instance.store(nullptr, std::memory_order_release);
        g_ready_notify_requested.store(false, std::memory_order_release);
        g_gate_pull_requested.store(false, std::memory_order_release);
        close_action_gate();
        g_ready_notified.store(false, std::memory_order_release);
        retire_hooks();
        log_event("BRIDGE_STOP");
#if ZSF_NATIVE_DIAGNOSTICS
        if (g_log_file != INVALID_HANDLE_VALUE)
        {
            FlushFileBuffers(g_log_file);
            CloseHandle(g_log_file);
            g_log_file = INVALID_HANDLE_VALUE;
        }
#endif
    }

    class ZoeNativeDodgeBridgeMod : public UE4SSLifecycle
    {
      public:
        ~ZoeNativeDodgeBridgeMod() override = default;
        void on_update() override
        {
            if (!g_bridge_operational.load(std::memory_order_acquire))
            {
                return;
            }
            // 2026-08-20 crash-class fix: this callback runs on UE4SS's
            // update thread, so it must never execute Lua itself. It only
            // raises request flags on the pull cadence; the game-thread hook
            // entries perform the actual Lua work via
            // service_lua_requests_on_game_thread().
            if (g_ready_notified.load(std::memory_order_acquire)
                && g_lua_instance.load(std::memory_order_acquire) != nullptr)
            {
                const auto tick = GetTickCount64();
                if (tick >= g_action_gate_next_pull_ms.load(
                        std::memory_order_acquire))
                {
                    g_action_gate_next_pull_ms.store(
                        tick + kActionGatePullIntervalMs,
                        std::memory_order_release);
                    g_gate_pull_requested.store(
                        true, std::memory_order_release);
                }
            }
            if (g_ready_notified.load(std::memory_order_acquire))
            {
                return;
            }
            const auto now = GetTickCount64();
            if (now < g_next_attach_attempt_ms.load(
                    std::memory_order_acquire))
            {
                return;
            }
            g_next_attach_attempt_ms.store(
                now + kLuaAttachRetryMs,
                std::memory_order_release);
            if (g_lua_instance.load(std::memory_order_acquire) == nullptr)
            {
                // A stopping mod can remain in the registry until cleanup
                // completes. Never reconstruct a Lua proxy from that registry;
                // only an explicit same-name start may publish a fresh owner.
                return;
            }
            g_ready_notify_requested.store(true, std::memory_order_release);
        }
        using UE4SSLifecycle::on_lua_start;
        using UE4SSLifecycle::on_lua_stop;
        void on_lua_start(
            RC::LuaMadeSimple::Lua& lua,
            RC::LuaMadeSimple::Lua&,
            RC::LuaMadeSimple::Lua&,
            RC::LuaMadeSimple::Lua*) override
        {
            std::lock_guard lua_guard(g_lua_lifetime_mutex);
            if (g_bridge_retired.load(std::memory_order_acquire))
            {
                return;
            }
            reset_lua_attach_window();
            clear_mounted_sp_context();
            g_lua_instance.store(&lua, std::memory_order_release);
            // The host has initialized this Lua state and its ModRef before
            // firing on_lua_start. Publish the SP adapters now so a first
            // mount does not wait for an unrelated native action/damage hook.
            // Registration does not assume this callback is on the game thread.
            try { register_mounted_sp_api(&lua); }
            catch (...) { g_lua_failures.fetch_add(1, std::memory_order_relaxed); }
            log_event("LUA_STATE_ATTACHED");
            // Thread unknown for this callback; defer the notify to a
            // game-thread hook entry. Until it lands, the Lua side keeps its
            // designed reflected fallback for the damage contract.
            g_ready_notify_requested.store(true, std::memory_order_release);
        }
        void on_lua_stop(
            RC::LuaMadeSimple::Lua&,
            RC::LuaMadeSimple::Lua&,
            RC::LuaMadeSimple::Lua&,
            RC::LuaMadeSimple::Lua*) override
        {
            std::lock_guard lua_guard(g_lua_lifetime_mutex);
            clear_mounted_sp_context();
            g_lua_instance.store(nullptr, std::memory_order_release);
            reset_lua_attach_window();
            g_ready_notify_requested.store(false, std::memory_order_release);
            g_gate_pull_requested.store(false, std::memory_order_release);
            clear_damage_tokens();
            // A detached Lua runtime can no longer refresh the gate context.
            // Close the gate so the hooks fall straight through to stock
            // behaviour.
            close_action_gate();
            log_event("LUA_STATE_DETACHED");
        }
    };
}

extern "C" __declspec(dllexport) void* start_mod()
{
    initialize_bridge();
    return new (std::nothrow) ZoeNativeDodgeBridgeMod();
}

extern "C" __declspec(dllexport) std::uint32_t ZSF_NativeLifecycleV1()
{
    return 1;
}

extern "C" __declspec(dllexport) std::uint32_t ZSF_NativeHookLifetimeV1()
{
    return 1;
}

extern "C" __declspec(dllexport) std::uint32_t ZSF_NativeMountedSPGuardV1()
{
    return 1;
}

extern "C" __declspec(dllexport) const char* ZSF_NativeGameProfileV1()
{
    // Packaging checks this alongside the UE4SS ABI contract so an old DLL
    // cannot silently ship after only the game-specific source was updated.
    return "Palworld_1.1.1_PE_6B20E3DB_09C95000";
}

extern "C" __declspec(dllexport) void uninstall_mod(void* mod)
{
    shutdown_bridge();
    delete static_cast<ZoeNativeDodgeBridgeMod*>(mod);
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID)
{
    if (reason == DLL_PROCESS_ATTACH)
    {
#if ZSF_NATIVE_DIAGNOSTICS
        g_dll_module = instance;
#endif
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}
