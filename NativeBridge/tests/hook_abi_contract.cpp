// Palworld 1.1 gave two hooked functions observable register contracts that a
// four-pointer/void detour would silently break:
//   * AddDamagePopUp takes a deferred flag in R9B and RETURNS the popup id the
//     damage route later resolves with the applied damage.
//   * the action queue body is TickComponent, with DeltaTime in XMM1.
// Production detours run here against private memory only: no game process,
// host DLL, Lua VM or installed file.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <array>
#include <cstdio>
#include <cstring>
#include <string>

namespace RC::LuaMadeSimple { class Lua {}; }
#include "../zoe_damage_bridge.cpp"

static unsigned failures, cases;
static void check(bool value, const char* name)
{
    ++cases;
    if (!value) ++failures;
    std::printf("NATIVE_HOOK_ABI_CASE %s %s\n", value ? "PASS" : "FAIL", name);
}
struct FakeObject { void* vtable; unsigned flags, index; void* cls; };
static void* fake_vtable[]{reinterpret_cast<void*>(&check)};
static FakeObject zoe{fake_vtable, 0, 1, nullptr}, enemy{fake_vtable, 0, 2, nullptr};
static FakeObject manager{fake_vtable, 0, 3, nullptr}, reaction{fake_vtable, 0, 4, nullptr};

// Lua double: one route answer and one dodge answer, with call counts.
static std::string called;
static std::int64_t route;
static bool reject;
static unsigned route_calls, decision_calls;
static int stack_size;
static bool __fastcall has_global(const void*, std::string_view name)
{ return name == kLuaRouteCallback || name == kLuaDecisionCallback; }
static void __fastcall prepare(const void*, std::string_view name) { called = name; ++stack_size; }
static void __fastcall push_integer(const void*, std::int64_t) { ++stack_size; }
static void __fastcall push_bool(const void*, bool) { ++stack_size; }
static void __fastcall push_object(const void*, void*) { ++stack_size; }
static std::int32_t __fastcall count(const void*) { return stack_size; }
static void __fastcall discard(const void*, std::int32_t) { --stack_size; }
static void __fastcall call_lua(const void*, std::int32_t argc, std::int32_t returns)
{
    stack_size += returns - argc - 1;
    if (called == kLuaRouteCallback) ++route_calls; else ++decision_calls;
}
static bool __fastcall yes(const void*, std::int32_t) { return true; }
static std::int64_t __fastcall get_integer(const void*, std::int32_t) { return route; }
static bool __fastcall get_bool(const void*, std::int32_t) { return reject; }

// Stock doubles record exactly what reaches the game after each detour.
static unsigned popup_calls, damage_calls, tick_calls;
static void* popup_r9;
static void* damage_r8;
static float tick_delta;
static void* tick_r8;
static void* tick_r9;
static std::int32_t tick_queue_count;
static std::uint64_t next_popup_id;
static std::uint64_t __fastcall stock_popup(void*, void*, void*, void* r9)
{ ++popup_calls; popup_r9 = r9; return ++next_popup_id; }
static void __fastcall stock_damage(void*, void*, void* r8, void*)
{ ++damage_calls; damage_r8 = r8; if (r8) *static_cast<unsigned char*>(r8) = 1; }
static void __fastcall stock_tick(void* component, float delta, void* r8, void* r9)
{
    ++tick_calls; tick_delta = delta; tick_r8 = r8; tick_r9 = r9;
    std::memcpy(&tick_queue_count, static_cast<unsigned char*>(component) + kActionQueueCountOffset, 4);
}
static void* __fastcall owner(void*) { return &zoe; }

using DamageInfo = std::array<unsigned char, 0x138>;
static DamageInfo direct_hit()
{
    DamageInfo info{};
    void* attacker = &enemy;
    const std::int32_t damage = 120, power = 80;
    std::memcpy(info.data() + kNativeDamageOffset, &damage, sizeof(damage));
    std::memcpy(info.data() + kBasePowerOffset, &power, sizeof(power));
    std::memcpy(info.data() + kAttackerOffset, &attacker, sizeof(attacker));
    info[kAttackTypeOffset] = static_cast<unsigned char>(AttackType::Weapon);
    return info;
}
struct AppliedDamage { unsigned char resolved{}; std::int32_t damage{-1}, a{}, b{-1}; };
struct HitResult { std::uint64_t id; AppliedDamage applied; };
// The 1.1 damage route: popup from a private copy with the deferred flag, then
// damage from the original with a result, then resolve by the returned id.
static HitResult stock_hit(bool deferred)
{
    DamageInfo info = direct_hit(), popup_copy = info;
    const float rate = 1.25F;
    std::memcpy(popup_copy.data() + 0x12C, &rate, sizeof(rate));
    HitResult result{};
    result.id = damage_popup_hook(&manager, popup_copy.data(), &zoe, reinterpret_cast<void*>(std::uintptr_t{deferred}));
    damage_entry_hook(&reaction, info.data(), deferred ? &result.applied : nullptr, nullptr);
    return result;
}
static void reset(DamageRoute new_route, bool new_reject)
{
    clear_damage_tokens();
    route = static_cast<std::int64_t>(new_route); reject = new_reject;
    route_calls = decision_calls = popup_calls = damage_calls = tick_calls = 0;
    popup_r9 = damage_r8 = nullptr;
}
int main()
{
    g_lua.is_global_function = has_global; g_lua.prepare_function_call = prepare;
    g_lua.call_function = call_lua; g_lua.get_stack_size = count; g_lua.discard_value = discard;
    g_lua.set_integer = push_integer; g_lua.set_bool = push_bool; g_lua.auto_construct_object = push_object;
    g_lua.is_bool = yes; g_lua.get_bool = get_bool; g_lua.is_integer = yes; g_lua.get_integer = get_integer;
    static int fake_lua; g_lua_instance.store(&fake_lua);
    g_damage_popup_original = stock_popup; g_damage_original = stock_damage;
    g_resolve_owner = owner; g_advance_action_queue = stock_tick;
    g_popup_hook_operational.store(true);

    for (const bool operational : {false, true})
    {
        g_bridge_operational.store(operational);
        reset(DamageRoute::Foreign, false);
        const auto hit = stock_hit(true);
        check(popup_calls == 1 && hit.id == next_popup_id && popup_r9 == reinterpret_cast<void*>(1),
            operational ? "foreign popup keeps id and deferred flag" : "inactive bridge keeps id and deferred flag");
        check(damage_calls == 1 && hit.applied.resolved == 1, "foreign damage still fills its result");
    }
    reset(DamageRoute::Zoe, false);
    {
        const auto hit = stock_hit(true);
        check(hit.id == next_popup_id && popup_r9 == reinterpret_cast<void*>(1) && damage_calls == 1
            && hit.applied.resolved == 1, "undodged Zoe hit returns the stock id");
        check(decision_calls == 1, "one hit asks for one dodge decision");
    }
    reset(DamageRoute::Zoe, true);
    {
        const auto hit = stock_hit(true);
        check(hit.id == kNoDamagePopupId && popup_calls == 0, "dodged hit returns the no-popup id");
        check(damage_calls == 0 && hit.applied.resolved == 0 && hit.applied.damage == -1, "dodged hit applies nothing");
        check(decision_calls == 1, "dodge is decided once per hit");
    }
    reset(DamageRoute::Zoe, true);
    {
        // Damage may be processed before its popup (remote attacker).
        DamageInfo info = direct_hit(), popup_copy = info;
        damage_entry_hook(&reaction, info.data(), nullptr, nullptr);
        const auto id = damage_popup_hook(&manager, popup_copy.data(), &zoe, nullptr);
        check(id == kNoDamagePopupId && popup_calls == 0 && damage_calls == 0 && decision_calls == 1,
            "damage-first dodge suppresses the later popup");
    }
    reset(static_cast<DamageRoute>(1050), false);
    {
        const auto hit = stock_hit(true);
        check(hit.id == next_popup_id && damage_calls == 1 && damage_r8 != nullptr && hit.applied.resolved == 1
            && decision_calls == 0, "mounted hit keeps id and result pointer");
    }

    // TickComponent: DeltaTime and both pointer slots survive an open gate and
    // the queue purge, which run other code before forwarding.
    alignas(16) static std::array<unsigned char, 0x260> component{};
    const FakeObject header{fake_vtable, 0, 5, nullptr};
    static int blocked_class, kept_class;
    static FakeObject blocked{fake_vtable, 0, 6, &blocked_class}, kept{fake_vtable, 0, 7, &kept_class};
    for (const int scenario : {0, 1, 2})
    {
        reset(DamageRoute::Foreign, false);
        void* queue[]{&blocked, &kept};
        void** data = queue; const std::int32_t pending = 2;
        std::memcpy(component.data(), &header, 0x10);
        std::memcpy(component.data() + kActionQueueDataOffset, &data, sizeof(data));
        std::memcpy(component.data() + kActionQueueCountOffset, &pending, sizeof(pending));
        g_bridge_operational.store(scenario != 0);
        g_action_gate_active.store(scenario == 2);
        g_action_gate_mounted.store(scenario == 2);
        g_action_gate_component.store(reinterpret_cast<std::uintptr_t>(component.data()));
        g_action_gate_step_left.store(reinterpret_cast<std::uintptr_t>(&blocked_class));
        advance_action_queue_hook(component.data(), 0.0166F, reinterpret_cast<void*>(2), &enemy);
        check(tick_calls == 1 && tick_delta == 0.0166F && tick_r8 == reinterpret_cast<void*>(2) && tick_r9 == &enemy,
            scenario == 0 ? "inactive tick forwards DeltaTime" : scenario == 1 ? "ordinary tick forwards DeltaTime"
            : "gated tick forwards DeltaTime");
        check(tick_queue_count == (scenario == 2 ? 1 : 2) && (scenario != 2 || queue[0] == &kept),
            scenario == 2 ? "gate purges only the blocked action" : "queue unchanged without the gate");
    }
    check(stack_size == 0 && !g_inside_lua_callback, "Lua stack balanced");
    std::printf("NATIVE_HOOK_ABI_CONTRACT %s cases=%u failures=%u private_memory_only=true\n",
        failures ? "FAIL" : "PASS", cases, failures);
    return failures ? 1 : 0;
}
