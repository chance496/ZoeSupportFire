#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <array>
#include <cstdio>
#include <cstring>
#include <stdexcept>

// Invalidate private test memory immediately AFTER VirtualQuery succeeds.
// This exercises the actual check/read gap without a timing-sensitive race.
static const void* poison_query_address;
static void* poison_page;
static bool poison_armed;
static unsigned poisoned_queries;
static SIZE_T audited_query(LPCVOID p, PMEMORY_BASIC_INFORMATION m, SIZE_T n) {
    const auto result = ::VirtualQuery(p, m, n);
    if (result && poison_armed && p == poison_query_address) {
        poison_armed = false;
        DWORD old{};
        if (::VirtualProtect(poison_page, 4096, PAGE_NOACCESS, &old)) ++poisoned_queries;
    }
    return result;
}
#define VirtualQuery audited_query
#include "../zoe_damage_bridge.cpp"
#undef VirtualQuery

static unsigned failures, cases, promotion_calls, access_violations;
static bool nested_rejected, arguments_preserved;
static void* callback_action;
static void* callback_page;
enum class Callback { Promote, InvalidateComponent, RetireComponent, Throw };
static Callback callback;

static void check(bool ok, const char* name) {
    ++cases;
    if (!ok) ++failures;
    std::printf("NATIVE_PROMOTION_CASE %s %s\n", ok ? "PASS" : "FAIL", name);
}
struct FakeObject { void* vtable; unsigned flags, index; void* cls; };
static void* fake_vtable[]{reinterpret_cast<void*>(&check)};
static FakeObject action{fake_vtable, 0, 12, nullptr};
static FakeObject other{fake_vtable, 0, 13, nullptr};
static void object_header(void* p) {
    const FakeObject header{fake_vtable, 0, 11, nullptr};
    std::memcpy(p, &header, 0x10);
}
static void write_queue(void* p, void* current, void** entries, std::int32_t count) {
    auto* bytes = static_cast<unsigned char*>(p);
    std::memcpy(bytes + kCurrentActionOffset, &current, sizeof(current));
    std::memcpy(bytes + kActionQueueDataOffset, &entries, sizeof(entries));
    std::memcpy(bytes + kActionQueueCountOffset, &count, sizeof(count));
}
static void __fastcall advance(void* component, float delta_time, void* r8, void* r9) {
    ++promotion_calls;
    arguments_preserved = delta_time == 0.0F && r8 == nullptr && r9 == nullptr;
    nested_rejected = !try_promote_queued_dodge(component, callback_action);
    if (callback == Callback::Throw) throw std::runtime_error("private callback failure");
    if (callback == Callback::InvalidateComponent) {
        DWORD old{};
        ::VirtualProtect(callback_page, 4096, PAGE_NOACCESS, &old);
        return;
    }
    auto* bytes = static_cast<unsigned char*>(component);
    void** entries{};
    std::memcpy(&entries, bytes + kActionQueueDataOffset, sizeof(entries));
    if (entries) entries[0] = nullptr;
    write_queue(component, callback_action, entries, 0);
    if (callback == Callback::RetireComponent) {
        const unsigned flags = 0x60000000U;
        std::memcpy(bytes + 8, &flags, sizeof(flags));
    }
}
// The test catches AVs only around this private-memory counterexample. The
// production engine call must continue propagating its own failures normally.
static bool invoke(void* component, void* queued, bool& promoted) {
    __try { promoted = try_promote_queued_dodge(component, queued); return true; }
    __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION
        ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) { ++access_violations; return false; }
}
static bool inspect(void* object, bool& valid) {
    __try { valid = is_valid_game_object(object); return true; }
    __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION
        ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) { ++access_violations; return false; }
}
struct Pages {
    unsigned char* data = static_cast<unsigned char*>(::VirtualAlloc(
        nullptr, 8192, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
    Pages() {
        if (!data) std::exit(2);
        DWORD old{};
        if (!::VirtualProtect(data + 4096, 4096, PAGE_NOACCESS, &old)) std::exit(2);
    }
    ~Pages() { ::VirtualFree(data, 0, MEM_RELEASE); }
};
static void reset() {
    g_inside_lua_callback = true;
    g_inside_action_promotion = false;
    g_advance_action_queue = advance;
    promotion_calls = 0;
    nested_rejected = arguments_preserved = false;
    callback = Callback::Promote;
    callback_action = &action;
    callback_page = nullptr;
    poison_armed = false;
    poison_query_address = poison_page = nullptr;
    poisoned_queries = 0;
    action.flags = other.flags = 0;
}
int main() {
    // No game process, host DLL, Lua VM, installed file or real UObject.
    // These fixtures call the production functions compiled into this test.
    {
        reset(); Pages pages;
        auto* component = pages.data + 4096 - 0x10;
        object_header(component);
        bool promoted{};
        const bool safe = invoke(component, &action, promoted);
        check(safe && !promoted && promotion_calls == 0, "component_tail_unreadable");
    }
    {
        reset(); Pages pages;
        object_header(pages.data);
        write_queue(pages.data, nullptr, reinterpret_cast<void**>(pages.data + 4096), 1);
        bool promoted{};
        const bool safe = invoke(pages.data, &action, promoted);
        check(safe && !promoted && promotion_calls == 0, "queue_unreadable");
    }
    {
        reset(); Pages pages;
        object_header(pages.data);
        poison_query_address = poison_page = pages.data;
        poison_armed = true;
        bool valid{};
        const bool safe = inspect(pages.data, valid);
        check(safe && !valid && poisoned_queries == 1, "header_invalidated_after_query");
    }
    {
        reset(); Pages pages; void* queue[]{&action};
        object_header(pages.data);
        write_queue(pages.data, nullptr, queue, 1);
        callback = Callback::InvalidateComponent; callback_page = pages.data;
        bool promoted{};
        const bool safe = invoke(pages.data, &action, promoted);
        check(safe && !promoted && promotion_calls == 1 && !g_inside_action_promotion,
            "component_invalidated_in_callback");
    }
    {
        reset(); Pages pages; void* queue[]{&action};
        object_header(pages.data);
        write_queue(pages.data, nullptr, queue, 1);
        callback = Callback::RetireComponent;
        bool promoted{};
        const bool safe = invoke(pages.data, &action, promoted);
        check(safe && !promoted && promotion_calls == 1, "component_retired_in_callback");
    }
    {
        reset(); Pages pages; void* queue[]{&action};
        object_header(pages.data);
        write_queue(pages.data, nullptr, queue, 1);
        callback = Callback::Throw;
        bool propagated{};
        try { try_promote_queued_dodge(pages.data, &action); }
        catch (const std::runtime_error&) { propagated = true; }
        check(propagated && promotion_calls == 1 && !g_inside_action_promotion,
            "callback_exception_propagates_and_resets_reentry");
    }
    {
        reset(); Pages pages; void* queue[]{&action};
        object_header(pages.data);
        write_queue(pages.data, nullptr, queue, 1);
        bool promoted{};
        const bool safe = invoke(pages.data, &action, promoted);
        check(safe && promoted && promotion_calls == 1 && queue[0] == nullptr
            && arguments_preserved && nested_rejected && !g_inside_action_promotion,
            "exact_single_dodge_promotes_once");
    }
    for (const int scenario : {0, 1, 2, 3, 4}) {
        reset(); Pages pages; void* queue[]{&action, &other};
        object_header(pages.data);
        write_queue(pages.data, scenario == 0 ? &other : nullptr, queue,
            scenario == 1 ? 2 : scenario == 2 ? 0 : 1);
        if (scenario == 3) g_inside_lua_callback = false;
        const auto before_component = [&] {
            std::array<unsigned char, 512> bytes{};
            std::memcpy(bytes.data(), pages.data, bytes.size()); return bytes;
        }();
        const std::array<void*, 2> before_queue{queue[0], queue[1]};
        bool promoted{};
        const bool safe = invoke(pages.data, scenario == 4 ? &other : &action, promoted);
        check(safe && !promoted && promotion_calls == 0
            && std::memcmp(pages.data, before_component.data(), before_component.size()) == 0
            && queue[0] == before_queue[0] && queue[1] == before_queue[1],
            scenario == 0 ? "running_action_unchanged" : scenario == 1 ? "multi_queue_order_unchanged"
            : scenario == 2 ? "empty_queue_unchanged" : scenario == 3 ? "ordinary_call_unchanged"
            : "foreign_queued_action_unchanged");
    }
    std::printf("NATIVE_PROMOTION_CONTRACT %s cases=%u failures=%u escaped_access_violations=%u private_memory_only=true\n",
        failures ? "FAIL" : "PASS", cases, failures, access_violations);
    return failures ? 1 : 0;
}
