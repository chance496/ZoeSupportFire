#define ZSF_GLIDER_CAUSE_TRACE 1
#define wmain guard_contract_main
#include "glider_contract.cpp"
#undef wmain

static zsf_glider::Snapshot snap(const wchar_t* path, int serial = 100)
{
    zsf_glider::Snapshot value{}; value.component = component.data(); value.index = 1; value.serial = serial;
    wcscpy_s(value.requested, path); return value;
}
static void ledger_test()
{
    zsf_glider_trace::Ledger ledger;
    auto a = snap(L"/Game/Good"), b = snap(L"/Game/Eagle");
    auto first = ledger.begin(111), second = ledger.begin(111);
    check(ledger.bind(first, a) && ledger.bind(second, b), "request capture binding");
    auto match = ledger.match(b);
    check(match.candidate == second && match.count == 1 && !match.incomplete, "reverse completion unique pending key");
    match = ledger.match(a); check(match.candidate == first, "earlier request completes later");
    match = ledger.match(a); check(match.candidate == 0, "duplicate completion is not reassigned");
    auto third = ledger.begin(111), fourth = ledger.begin(111);
    ledger.bind(third, a); ledger.bind(fourth, a);
    match = ledger.match(a); check(match.count == 2 && match.candidate == 0, "identical outstanding requests remain ambiguous");
    auto reused = snap(L"/Game/Good", 101);
    match = ledger.match(reused); check(match.count == 0, "serial prevents recycled-object match");
    ledger.begin(222); ledger.end(5);
    match = ledger.match(b); check(match.incomplete && match.candidate == 0, "missing capture invalidates unique attribution");
    check(!ledger.bind(first, b) && ledger.requests[0].conflicting, "conflicting capture never silently replaces origin");
    while (ledger.count < zsf_glider_trace::kLimit) ledger.begin(111);
    check(ledger.begin(111) == 0 && ledger.incomplete, "bounded ledger cannot silently evict old requests");
    std::puts("GLIDER_TRACE_LEDGER PASS reorder=true ambiguity=explicit serial_reuse=safe missing=explicit capped=true");
}
struct Owned { void* vtable; zsf_glider::Capture capture; };
static const wchar_t* mock_request_path;
static unsigned inside_request_id;
static void* copy_stub(void* source, void* target, void* r8, void* r9)
{
    check(r8 == reinterpret_cast<void*>(88) && r9 == reinterpret_cast<void*>(99), "clone preserves R8/R9");
    *static_cast<Owned*>(target) = *static_cast<Owned*>(source);
    return &static_cast<Owned*>(target)->capture;
}
static void request_stub(void* owner, void* rdx, void* r8, void* r9)
{
    check(owner == component.data() && rdx == reinterpret_cast<void*>(77)
        && r8 == reinterpret_cast<void*>(88) && r9 == reinterpret_cast<void*>(99), "request preserves all four registers");
    check(g_glider_request_scope != 0, "request has scoped observer id");
    inside_request_id = g_glider_request_scope;
    Owned source{nullptr, capture(mock_request_path)}, target{};
    check(glider_copy_hook(&source, &target, r8, r9) == &target.capture, "clone result preserved");
}
static void observer_test()
{
    g_glider_request_original = request_stub; g_glider_copy_original = copy_stub;
    g_bridge_operational.store(true); g_glider_guard_enabled.store(true); g_glider_trace_enabled.store(true);
    mock_request_path = L"/Game/Good";
    glider_request_hook(component.data(), reinterpret_cast<void*>(77), reinterpret_cast<void*>(88), reinterpret_cast<void*>(99));
    check(g_glider_request_scope == 0 && inside_request_id == 1, "TLS scope restored after request");
    mock_request_path = L"/Game/Eagle";
    glider_request_hook(component.data(), reinterpret_cast<void*>(77), reinterpret_cast<void*>(88), reinterpret_cast<void*>(99));
    auto a = snap(L"/Game/Good"), b = snap(L"/Game/Eagle");
    glider_cause_complete(nullptr, b, zsf_glider::Decision::Current);
    glider_cause_complete(nullptr, a, zsf_glider::Decision::Stale);
    check(g_glider_trace_ledger.requests[0].completed && g_glider_trace_ledger.requests[1].completed,
        "production request/copy/completion observer joins unique pending keys");
    const auto records = g_glider_trace_records.load();
    g_glider_trace_enabled.store(false);
    glider_cause_complete(nullptr, a, zsf_glider::Decision::Stale);
    check(g_glider_trace_records.load() == records, "disabled trace has no logging work");
    g_bridge_operational.store(false);
    std::puts("GLIDER_TRACE_OBSERVER PASS captures=existing_bytes_only no_new_engine_calls=true registers=4 clone_return=preserved disabled=no_work");
}
static void trace_trampoline_test()
{
    auto* code = static_cast<unsigned char*>(VirtualAlloc(nullptr, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE));
    check(code != nullptr, "trace executable fixture");
    const unsigned char store_args[]{0x48,0x89,0x11,0x4C,0x89,0x41,0x08,0x4C,0x89,0x49,0x10};
    std::memcpy(code, zsf_glider_trace::kRequestPrologue, sizeof(zsf_glider_trace::kRequestPrologue));
    auto cursor = sizeof(zsf_glider_trace::kRequestPrologue);
    std::memcpy(code + cursor, store_args, sizeof(store_args)); cursor += sizeof(store_args);
    const unsigned char request_return[]{0x41,0x5F,0x41,0x5E,0x5F,0x5E,0x5D,0xC3};
    std::memcpy(code + cursor, request_return, sizeof(request_return));
    std::memcpy(code + 128, zsf_glider_trace::kCopyPrologue, sizeof(zsf_glider_trace::kCopyPrologue));
    cursor = 128 + sizeof(zsf_glider_trace::kCopyPrologue);
    std::memcpy(code + cursor, store_args, sizeof(store_args)); cursor += sizeof(store_args);
    const unsigned char copy_return[]{0x48,0x8D,0x41,0x08,0x41,0x5E,0x5F,0x5E,0xC3};
    std::memcpy(code + cursor, copy_return, sizeof(copy_return));
    g_game_base = code; g_game_size = 4096;
    check(install_inline_hook(g_glider_request_hook, 0, zsf_glider_trace::kRequestPrologue,
        sizeof(zsf_glider_trace::kRequestPrologue), reinterpret_cast<void*>(&glider_request_hook), g_glider_request_original), "request prologue install");
    check(install_inline_hook(g_glider_copy_hook, 128, zsf_glider_trace::kCopyPrologue,
        sizeof(zsf_glider_trace::kCopyPrologue), reinterpret_cast<void*>(&glider_copy_hook), g_glider_copy_original), "clone prologue install");
    auto request_entry = reinterpret_cast<GliderRequestFunction>(code);
    auto copy_entry = reinterpret_cast<GliderCopyFunction>(code + 128);
    void* values[4]{};
    g_bridge_operational.store(true); g_glider_trace_enabled.store(true);
    request_entry(values, reinterpret_cast<void*>(11), reinterpret_cast<void*>(22), reinterpret_cast<void*>(33));
    check(values[0] == reinterpret_cast<void*>(11) && values[2] == reinterpret_cast<void*>(33), "active request trampoline preserves arguments");
    Owned owned{nullptr, capture(L"/Game/Eagle")};
    auto* result = copy_entry(&owned, reinterpret_cast<void*>(44), reinterpret_cast<void*>(55), reinterpret_cast<void*>(66));
    check(result == reinterpret_cast<unsigned char*>(&owned) + 8, "active clone trampoline preserves result");
    std::memcpy(values, &owned, sizeof(values));
    check(values[0] == reinterpret_cast<void*>(44) && values[2] == reinterpret_cast<void*>(66), "active clone trampoline preserves registers after capture reads");
    shutdown_bridge();
    request_entry(values, reinterpret_cast<void*>(77), reinterpret_cast<void*>(88), reinterpret_cast<void*>(99));
    check(values[0] == reinterpret_cast<void*>(77) && values[2] == reinterpret_cast<void*>(99), "retired request trampoline retained");
    std::puts("GLIDER_TRACE_TRAMPOLINE PASS request17=true clone14=true active_arguments=true return_preserved=true lifetime=process");
}
int wmain(int argc, wchar_t** argv)
{
    check(argc == 2, "shipping image argument");
    policy_tests(); discovery_tests(argv[1]); ledger_test(); observer_test(); trace_trampoline_test();
    std::puts("GLIDER_TRACE_CONTRACT PASS");
}
