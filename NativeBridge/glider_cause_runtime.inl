// Temporary diagnostic build only. Included in the bridge private namespace.
using GliderRequestFunction = void (*)(void*, void*, void*, void*);
using GliderCopyFunction = void* (*)(void*, void*, void*, void*);
GliderRequestFunction g_glider_request_original{};
GliderCopyFunction g_glider_copy_original{};
InlineHook g_glider_request_hook{}, g_glider_copy_hook{};
std::atomic<bool> g_glider_trace_enabled{};
std::atomic<unsigned> g_glider_trace_records{};
zsf_glider_trace::Ledger g_glider_trace_ledger;
SRWLOCK g_glider_trace_ledger_lock = SRWLOCK_INIT;
SRWLOCK g_glider_trace_log_lock = SRWLOCK_INIT;
HANDLE g_glider_trace_log{INVALID_HANDLE_VALUE};
thread_local unsigned g_glider_request_scope{};

void glider_cause_record(const char* event, unsigned request_id = 0,
    const zsf_glider::Snapshot* snapshot = nullptr, const void* capture = nullptr,
    const void* copied_capture = nullptr, const zsf_glider_trace::Match* match = nullptr,
    bool stack = false, const char* outcome = "none")
{
    // A fixed cap covers BEGIN/COPY/END/COMPLETE for the first 128 requests.
    // Keep safety guard diagnostics independent of this temporary budget.
    const auto ordinal = g_glider_trace_records.fetch_add(1);
    if (ordinal >= 1024) { g_glider_trace_enabled.store(false); return; }
    if (ordinal == 1023) { event = "RECORD_CAP_REACHED"; g_glider_trace_enabled.store(false); }
    char path[1537]{};
    if (snapshot)
        WideCharToMultiByte(CP_UTF8, 0, snapshot->requested,
            static_cast<int>(wcsnlen_s(snapshot->requested, zsf_glider::kMaxPath)),
            path, sizeof(path) - 1, nullptr, nullptr);
    void* frames[24]{};
    const auto depth = stack ? CaptureStackBackTrace(1, 24, frames, nullptr) : 0;
    char stack_text[768]{};
    std::size_t used{};
    for (USHORT i = 0; i < depth && used + 26 < sizeof(stack_text); ++i)
    {
        const auto address = reinterpret_cast<std::uintptr_t>(frames[i]);
        const auto base = reinterpret_cast<std::uintptr_t>(g_game_base);
        const bool game = address >= base && address - base < g_game_size;
        const auto length = std::snprintf(stack_text + used, sizeof(stack_text) - used,
            "%s%s%llX", i ? "," : "", game ? "game+" : "pc+",
            static_cast<unsigned long long>(game ? address - base : address));
        if (length <= 0) break;
        used += static_cast<std::size_t>(length);
    }
    LARGE_INTEGER qpc{}; QueryPerformanceCounter(&qpc);
    SYSTEMTIME now{}; GetLocalTime(&now);
    char line[4096]{};
    const auto length = std::snprintf(line, sizeof(line),
        "%04u-%02u-%02u %02u:%02u:%02u.%03u pid=%lu tid=%lu qpc=%lld ordinal=%u "
        "event=%s request_id=%u scope=%u component=%p weak=%d:%d capture=%p copy=%p "
        "outcome=%s candidate_request_id=%u candidates=%u incomplete=%d path=\"%s\" stack=%s\r\n",
        now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond, now.wMilliseconds,
        GetCurrentProcessId(), GetCurrentThreadId(), qpc.QuadPart, ordinal + 1,
        event, request_id, g_glider_request_scope, snapshot ? snapshot->component : nullptr,
        snapshot ? snapshot->index : 0, snapshot ? snapshot->serial : 0, capture, copied_capture,
        outcome, match ? match->candidate : 0, match ? match->count : 0,
        match && match->incomplete ? 1 : 0, path, stack_text);
    if (length <= 0 || static_cast<std::size_t>(length) >= sizeof(line)) return;
    AcquireSRWLockExclusive(&g_glider_trace_log_lock);
    if (g_glider_trace_log != INVALID_HANDLE_VALUE)
    {
        DWORD written{};
        WriteFile(g_glider_trace_log, line, static_cast<DWORD>(length), &written, nullptr);
    }
    ReleaseSRWLockExclusive(&g_glider_trace_log_lock);
}

bool glider_cause_active()
{
    return g_glider_trace_enabled.load(std::memory_order_acquire)
        && g_bridge_operational.load(std::memory_order_acquire)
        && !g_bridge_retired.load(std::memory_order_acquire);
}

void glider_request_hook(void* component, void* rdx, void* r8, void* r9)
{
    unsigned id{};
    const auto parent = g_glider_request_scope;
    if (glider_cause_active())
    {
        AcquireSRWLockExclusive(&g_glider_trace_ledger_lock);
        id = g_glider_trace_ledger.begin(reinterpret_cast<std::uintptr_t>(component));
        ReleaseSRWLockExclusive(&g_glider_trace_ledger_lock);
        if (!id)
        {
            g_glider_trace_enabled.store(false, std::memory_order_release);
            glider_cause_record("REQUEST_CAP_REACHED");
        }
        else
        {
            g_glider_request_scope = id;
            zsf_glider::Snapshot snapshot{}; snapshot.component = component;
            glider_cause_record("REQUEST_BEGIN", id, &snapshot, nullptr, nullptr, nullptr, true);
        }
    }
    if (g_glider_request_original) g_glider_request_original(component, rdx, r8, r9);
    if (id)
    {
        AcquireSRWLockExclusive(&g_glider_trace_ledger_lock);
        g_glider_trace_ledger.end(id);
        ReleaseSRWLockExclusive(&g_glider_trace_ledger_lock);
        glider_cause_record("REQUEST_END", id);
    }
    g_glider_request_scope = parent;
}

void* glider_copy_hook(void* source, void* target, void* r8, void* r9)
{
    zsf_glider::Snapshot snapshot{};
    zsf_glider::Capture capture{};
    const bool tracing = glider_cause_active();
    bool valid{};
    if (tracing && source && reinterpret_cast<std::uintptr_t>(source) <= UINTPTR_MAX - 8)
    {
        valid = zsf_glider::safe_copy(&capture, static_cast<unsigned char*>(source) + 8,
            sizeof(capture), is_readable_region)
            && zsf_glider::copy_path(capture.requested, snapshot.requested, is_readable_region);
        snapshot.index = capture.index; snapshot.serial = capture.serial;
    }
    // Observe only bytes already captured by the game. No new weak-handle
    // creation, formatter invocation, UObject traversal or Lua call is added.
    bool bound{};
    if (tracing && valid)
    {
        AcquireSRWLockExclusive(&g_glider_trace_ledger_lock);
        bound = g_glider_trace_ledger.bind(g_glider_request_scope, snapshot);
        if (bound) snapshot.component = reinterpret_cast<void*>(
            g_glider_trace_ledger.requests[g_glider_request_scope - 1].component);
        ReleaseSRWLockExclusive(&g_glider_trace_ledger_lock);
    }
    auto* result = g_glider_copy_original ? g_glider_copy_original(source, target, r8, r9) : nullptr;
    if (tracing)
        glider_cause_record("CAPTURE_COPY", g_glider_request_scope, valid ? &snapshot : nullptr,
            source ? static_cast<unsigned char*>(source) + 8 : nullptr, result, nullptr, true,
            bound ? "request_scope_association" : "unassociated");
    return result;
}

void glider_cause_complete(void* capture, const zsf_glider::Snapshot& snapshot,
    zsf_glider::Decision decision)
{
    if (!glider_cause_active()) return;
    AcquireSRWLockExclusive(&g_glider_trace_ledger_lock);
    // A synchronous result can occur before the functor copy hook returns.
    if (g_glider_request_scope && snapshot.component
        && g_glider_trace_ledger.requests[g_glider_request_scope - 1].component
            == reinterpret_cast<std::uintptr_t>(snapshot.component))
        g_glider_trace_ledger.bind(g_glider_request_scope, snapshot);
    const auto match = g_glider_trace_ledger.match(snapshot);
    ReleaseSRWLockExclusive(&g_glider_trace_ledger_lock);
    const char* outcome = decision == zsf_glider::Decision::Stale ? "blocked_stale"
        : decision == zsf_glider::Decision::Current ? "allowed_current"
        : decision == zsf_glider::Decision::Expired ? "expired" : "unverified";
    glider_cause_record("COMPLETE", 0, &snapshot, capture, nullptr, &match, true, outcome);
}

bool glider_cause_resolve_copy(std::size_t& copy_rva)
{
    __try
    {
        zsf_glider::Image image;
        return image.open(g_game_base, g_game_size)
            && zsf_glider_trace::resolve_copy(image, g_glider_binding, copy_rva);
    }
    __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}
void initialize_glider_cause_trace()
{
    wchar_t file[MAX_PATH]{};
    const auto size = GetModuleFileNameW(g_pinned_hook_module, file, MAX_PATH);
    auto* separator = std::wcsrchr(file, L'\\');
    if (!size || size >= MAX_PATH || !separator || MAX_PATH - (separator + 1 - file) < 24) return;
    wcscpy_s(separator + 1, MAX_PATH - (separator + 1 - file), L"glider-cause-trace.log");
    g_glider_trace_log = CreateFileW(file, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
        nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    std::size_t copy_rva{};
    if (!g_glider_guard_enabled.load() || !glider_cause_resolve_copy(copy_rva)
        || !install_inline_hook(g_glider_copy_hook, copy_rva, zsf_glider_trace::kCopyPrologue,
            sizeof(zsf_glider_trace::kCopyPrologue), reinterpret_cast<const void*>(&glider_copy_hook), g_glider_copy_original)
        || !install_inline_hook(g_glider_request_hook, g_glider_binding.request_rva, zsf_glider_trace::kRequestPrologue,
            sizeof(zsf_glider_trace::kRequestPrologue), reinterpret_cast<const void*>(&glider_request_hook), g_glider_request_original))
    { glider_cause_record("TRACE_DISABLED_INSTALL"); return; }
    g_glider_trace_enabled.store(true, std::memory_order_release);
    glider_cause_record("TRACE_START");
    zsf_glider::Snapshot module{};
    module.component = g_game_base; glider_cause_record("MODULE_GAME", 0, &module);
    module.component = GetModuleHandleW(L"UE4SS.dll"); glider_cause_record("MODULE_UE4SS", 0, &module);
    module.component = g_pinned_hook_module; glider_cause_record("MODULE_BRIDGE", 0, &module);
}
void retire_glider_cause_trace()
{
    g_glider_trace_enabled.store(false, std::memory_order_release);
    glider_cause_record("TRACE_STOP");
    AcquireSRWLockExclusive(&g_glider_trace_log_lock);
    if (g_glider_trace_log != INVALID_HANDLE_VALUE)
    { CloseHandle(g_glider_trace_log); g_glider_trace_log = INVALID_HANDLE_VALUE; }
    ReleaseSRWLockExclusive(&g_glider_trace_log_lock);
    // Same process-lifetime trampoline contract as the production guard.
}
