#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <atomic>
#include <array>
#include <cstdio>
#include <cstring>
#include <thread>
#include <chrono>

static unsigned query_count, free_count, pin_count, protect_count;
static void* test_target;
static int fault;
static void* published_original;
static bool publication_seen;
static SIZE_T audited_query(LPCVOID p, PMEMORY_BASIC_INFORMATION m, SIZE_T n) {
    ++query_count; return ::VirtualQuery(p, m, n);
}
static LPVOID audited_alloc(LPVOID p, SIZE_T n, DWORD t, DWORD v) {
    return fault == 1 ? nullptr : ::VirtualAlloc(p, n, t, v);
}
static BOOL audited_free(LPVOID p, SIZE_T n, DWORD t) {
    ++free_count; return ::VirtualFree(p, n, t);
}
static BOOL audited_protect(LPVOID p, SIZE_T n, DWORD v, PDWORD old) {
    ++protect_count;
    if ((fault == 2 && p != test_target) || (fault == 4 && p == test_target)
        || (fault == 5 && p == test_target && v != PAGE_EXECUTE_READWRITE)) return FALSE;
    return ::VirtualProtect(p, n, v, old);
}
static BOOL audited_pin(DWORD flags, LPCWSTR address, HMODULE* module) {
    ++pin_count;
    if (fault == 3) return FALSE;
    if ((flags & (GET_MODULE_HANDLE_EX_FLAG_PIN | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS))
        != (GET_MODULE_HANDLE_EX_FLAG_PIN | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS)) return FALSE;
    return ::GetModuleHandleExW(flags, address, module);
}
static BOOL audited_flush(HANDLE process, LPCVOID p, SIZE_T n);
#define VirtualQuery audited_query
#define VirtualAlloc audited_alloc
#define VirtualFree audited_free
#define VirtualProtect audited_protect
#define GetModuleHandleExW audited_pin
#define FlushInstructionCache audited_flush
#include "../zoe_damage_bridge.cpp"
#undef VirtualQuery
#undef VirtualAlloc
#undef VirtualFree
#undef VirtualProtect
#undef GetModuleHandleExW
#undef FlushInstructionCache
static BOOL audited_flush(HANDLE process, LPCVOID p, SIZE_T n) {
    if (fault == 6 && p != test_target) return FALSE;
    if (p == test_target) {
        publication_seen = g_play_action_original != nullptr;
        published_original = reinterpret_cast<void*>(g_play_action_original);
    }
    return ::FlushInstructionCache(process, p, n);
}
static void check(bool ok, const char* message) {
    if (!ok) { std::fprintf(stderr, "NATIVE_HARDENING FAIL %s\n", message); std::exit(1); }
}
struct FakeObject { void* vtable; unsigned flags, index; void* cls; };
static std::uint64_t old_attach_deadline_ms;
static void* old_class(void* p) {
    if (!is_valid_game_object(p)
        || !is_readable_region(p, kObjectClassPrivateOffset + sizeof(void*))) return nullptr;
    return seh_read_object_class(static_cast<unsigned char*>(p));
}
__declspec(noinline) static void old_request_service() {
    if (g_inside_lua_callback || !g_bridge_operational.load(std::memory_order_acquire)) return;
    if (g_ready_notify_requested.exchange(false, std::memory_order_acq_rel)) {
        if (!notify_lua_ready() && GetTickCount64() <= old_attach_deadline_ms)
            g_ready_notify_requested.store(true, std::memory_order_release);
    }
    if (g_gate_pull_requested.exchange(false, std::memory_order_acq_rel)) pull_action_gate_context();
}
__declspec(noinline) static void new_request_service() { service_lua_requests_on_game_thread(); }
template <typename F> static double timed_ns(int count, F operation) {
    const auto begin = std::chrono::steady_clock::now();
    for (int i=0; i<count; ++i) operation();
    return std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now()-begin).count()/count;
}
static volatile std::uintptr_t observed;
static int expected_damage;
static unsigned char expected_reaction;
static void __fastcall inspect_scaled_damage(void*, void* info, void* r8, void* r9) {
    auto* bytes = static_cast<unsigned char*>(info);
    std::int32_t damage{}, power{};
    std::memcpy(&damage, bytes + kNativeDamageOffset, sizeof(damage));
    std::memcpy(&power, bytes + kBasePowerOffset, sizeof(power));
    check(damage == expected_damage && power == expected_damage, "dispatch damage scaling");
    check(bytes[kHumanStunOffset] == expected_reaction, "reaction ownership");
    check(r8 == reinterpret_cast<void*>(8) && r9 == reinterpret_cast<void*>(9), "damage arguments");
}
int main() {
    std::array<unsigned char, 512> damage_bytes{};
    damage_bytes[kHumanStunOffset] = 1;
    std::int32_t input_damage = 100;
    std::memcpy(damage_bytes.data() + kNativeDamageOffset, &input_damage, sizeof(input_damage));
    std::memcpy(damage_bytes.data() + kBasePowerOffset, &input_damage, sizeof(input_damage));
    const auto original_bytes = damage_bytes;
    g_damage_original = inspect_scaled_damage;
    for (const int route : {1000, 1020, 1100, 2000, 2070, 2100}) {
        expected_damage = route % 1000;
        expected_reaction = route >= 2000 ? 1 : 0;
        dispatch_mounted_damage(nullptr, damage_bytes.data(), reinterpret_cast<void*>(8),
            reinterpret_cast<void*>(9), 100, 100, static_cast<DamageRoute>(route));
        check(damage_bytes == original_bytes, "caller damage structure restored");
    }
    g_damage_original = nullptr;
    check(scale_mounted_damage(101, 100) == 101, "zero reduction");
    check(scale_mounted_damage(101, 50) == 51, "half damage rounding");
    check(scale_mounted_damage(100, 20) == 20, "custom reduction");
    check(scale_mounted_damage(100, 0) == 0, "full absorption");
    check(scale_mounted_damage(INT32_MAX, 100) == INT32_MAX, "scale overflow");
    check(!is_mounted_route(DamageRoute::Zoe), "ordinary route unchanged");
    check(is_mounted_route(static_cast<DamageRoute>(2000)), "player full absorption route");
    // Private process only. No game launch, actual game RVA, host DLL, Lua VM
    // or installed mod is touched. Production functions run unchanged.
    void* vtable[]{reinterpret_cast<void*>(&main)};
    FakeObject obj{vtable, 0, 0, reinterpret_cast<void*>(0x12345000)};
    for (auto flags : {0U, 0x20000000U, 0x40000000U, 0x60000000U}) {
        obj.flags = flags;
        check(action_object_class(&obj) == old_class(&obj), "object flag contract");
    }
    obj.flags=0; obj.vtable=nullptr;
    check(action_object_class(&obj) == nullptr && action_object_class(nullptr) == nullptr, "null contract");
    obj.vtable=vtable;
    auto* pages = static_cast<unsigned char*>(::VirtualAlloc(nullptr, 8192, MEM_COMMIT|MEM_RESERVE, PAGE_READWRITE));
    check(pages != nullptr, "private memory allocation");
    DWORD old{};
    check(::VirtualProtect(pages+4096, 4096, PAGE_NOACCESS, &old) != 0, "guard page");
    std::memcpy(pages+4096-0x10, &obj, 0x10);
    check(action_object_class(pages+4096-0x10) == nullptr, "cross-page object");
    ::VirtualFree(pages, 0, MEM_RELEASE);
    query_count=0; old_class(&obj); const auto old_queries=query_count;
    query_count=0; action_object_class(&obj); const auto new_queries=query_count;
    check(old_queries == 3 && new_queries == 2, "same safety with fewer memory queries");
    g_bridge_operational.store(true);
    for (auto service : {old_request_service, new_request_service}) {
        g_inside_lua_callback=true; g_gate_pull_requested.store(true);
        service(); check(g_gate_pull_requested.load(), "nested Lua request must wait");
        g_inside_lua_callback=false; g_action_gate_faulted.store(true);
        service(); check(!g_gate_pull_requested.load(), "pending request lost");
    }
    g_ready_notify_requested.store(true);old_attach_deadline_ms=GetTickCount64()+1000;
    old_request_service();check(g_ready_notify_requested.load(), "old ready retry baseline");
    old_attach_deadline_ms=0;old_request_service();
    check(!g_ready_notify_requested.load(), "old ready deadline baseline");
    g_ready_notify_requested.store(true);new_request_service();
    check(!g_ready_notify_requested.load(), "failed ready attempt must wait for the update cadence");
    // Alternating rounds reduce ordering bias. These are isolated function
    // timings, never game FPS or whole-mod performance measurements.
    double old_request=0, new_request=0, old_object=0, new_object=0;
    for (int r=0; r<6; ++r) {
        if (r%2==0) {
            old_request += timed_ns(2000000, old_request_service);
            new_request += timed_ns(2000000, new_request_service);
        } else {
            new_request += timed_ns(2000000, new_request_service);
            old_request += timed_ns(2000000, old_request_service);
        }
        old_object += timed_ns(50000, [&] { observed=reinterpret_cast<std::uintptr_t>(old_class(&obj)); });
        new_object += timed_ns(50000, [&] { observed=reinterpret_cast<std::uintptr_t>(action_object_class(&obj)); });
    }
    std::printf("NATIVE_HARDENING_COST queries=%u->%u request_empty_ns=%.2f->%.2f class_ns=%.2f->%.2f\n",
        old_queries, new_queries, old_request/6, new_request/6, old_object/6, new_object/6);
    g_bridge_operational.store(false);
    auto* code = static_cast<unsigned char*>(::VirtualAlloc(nullptr, 4096, MEM_COMMIT|MEM_RESERVE, PAGE_EXECUTE_READWRITE));
    check(code != nullptr, "private executable allocation");
    // mov rax,rcx; nine NOPs; ret -- whole instructions in the displaced span.
    const unsigned char signature[]{0x48,0x89,0xC8,0x90,0x90,0x90,0x90,0x90,0x90,0x90,0x90,0x90};
    std::memcpy(code, signature, sizeof(signature)); code[12]=0xC3;
    test_target=code; g_game_base=code; g_game_size=4096;
    for (auto fail : {1,2,6,3,4}) {
        InlineHook hook;
        fault=fail; free_count=0; g_pinned_hook_module=nullptr;
        check(!install_inline_hook(hook, 0, signature, sizeof(signature),
            reinterpret_cast<void*>(&play_action_hook), g_play_action_original), "injected failure accepted");
        check(hook.target == nullptr && hook.trampoline == nullptr && g_play_action_original == nullptr, "unpublished failure retained state");
        check(std::memcmp(code, signature, sizeof(signature)) == 0, "failure changed entry bytes");
        check(free_count == (fail == 1 ? 0U : 1U), "unpublished allocation not reclaimed");
    }
    fault=0;
    unsigned char mismatch[12]{};
    check(!install_inline_hook(g_play_action_hook, 0, mismatch, 12,
        reinterpret_cast<void*>(&play_action_hook), g_play_action_original), "signature mismatch");
    // Failure restoring page protection is AFTER publication. The original
    // path must stay callable; neither rollback nor shutdown may free it.
    check(::VirtualProtect(code, 4096, PAGE_EXECUTE_READ, &old) != 0, "entry protection");
    fault=5; free_count=0;
    check(!install_inline_hook(g_play_action_hook, 0, signature, sizeof(signature),
        reinterpret_cast<void*>(&play_action_hook), g_play_action_original), "post-publication failure hidden");
    check(publication_seen && published_original == g_play_action_hook.trampoline, "original published too late");
    check(g_pinned_hook_module != nullptr && pin_count>0 && free_count==0, "published hook lifetime not pinned");
    auto entry=reinterpret_cast<PlayActionFunction>(code);
    auto argument=reinterpret_cast<void*>(0x12345);
    check(entry(argument,nullptr,nullptr,nullptr) == argument, "partial setup did not pass through");
    fault=0;
    std::array<unsigned char,12> entry_bytes{};
    std::memcpy(entry_bytes.data(), code, entry_bytes.size());
    const auto protects_before=protect_count;
    std::atomic<bool> stop{}, entered{}, correct{true};
    std::thread caller([&] {
        entered.store(true);
        while (!stop.load()) {
            if (entry(argument,nullptr,nullptr,nullptr) != argument) correct.store(false);
        }
    });
    while (!entered.load()) std::this_thread::yield();
    shutdown_bridge(); shutdown_bridge();
    stop.store(true); caller.join();
    check(correct.load() && entry(argument,nullptr,nullptr,nullptr) == argument, "in-flight original invalidated on shutdown");
    check(free_count==0 && protect_count==protects_before, "shutdown rewrote/freed live hook");
    check(std::memcmp(code,entry_bytes.data(),entry_bytes.size())==0, "shutdown changed live instructions");
    check(!initialize_bridge(), "native hot reinstall permitted after retirement");
    check(g_bridge_retired.load() && !g_bridge_operational.load(), "bridge still active");
    std::puts("NATIVE_HARDENING_CONTRACT PASS failure_injection=true published_lifetime=true shutdown_passthrough=true no_reinstall=true hotpath_contract=true");
}
