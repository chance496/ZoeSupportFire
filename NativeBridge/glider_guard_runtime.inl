// Included inside the bridge's private namespace after install_inline_hook.
using GliderApplyFunction = void (*)(void*, void*, void*, void*);
InlineHook g_glider_apply_hook{};
GliderApplyFunction g_glider_apply_original{};
zsf_glider::Binding g_glider_binding{};
std::atomic<bool> g_glider_guard_enabled{};
std::atomic<std::uint64_t> g_glider_current{}, g_glider_stale{}, g_glider_expired{};
HANDLE g_glider_log{INVALID_HANDLE_VALUE};
SRWLOCK g_glider_log_lock = SRWLOCK_INIT;
#if ZSF_GLIDER_CAUSE_TRACE
#include "glider_cause_runtime.inl"
#endif

void glider_log(const char* event, const zsf_glider::Snapshot* snapshot = nullptr)
{
    // Bounded records per process, never per tick. No raw engine pointer is
    // dereferenced for logging, and the copied paths cannot outlive this call.
    char requested[3 * zsf_glider::kMaxPath + 1]{}, current[sizeof(requested)]{};
    if (snapshot)
    {
        WideCharToMultiByte(CP_UTF8, 0, snapshot->requested,
            static_cast<int>(wcsnlen_s(snapshot->requested, zsf_glider::kMaxPath)),
            requested, sizeof(requested) - 1, nullptr, nullptr);
        WideCharToMultiByte(CP_UTF8, 0, snapshot->current,
            static_cast<int>(wcsnlen_s(snapshot->current, zsf_glider::kMaxPath)),
            current, sizeof(current) - 1, nullptr, nullptr);
    }
    SYSTEMTIME now{};
    GetLocalTime(&now);
    char line[4096]{};
    const auto length = std::snprintf(line, sizeof(line),
        "%04u-%02u-%02u %02u:%02u:%02u.%03u pid=%lu event=%s enabled=%d "
        "current=%llu stale=%llu expired=%llu request_rva=0x%llX apply_rva=0x%llX "
        "component=%p weak=%d:%d requested=\"%s\" selected=\"%s\"\r\n",
        now.wYear, now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond, now.wMilliseconds,
        GetCurrentProcessId(), event, g_glider_guard_enabled.load() ? 1 : 0,
        static_cast<unsigned long long>(g_glider_current.load()),
        static_cast<unsigned long long>(g_glider_stale.load()),
        static_cast<unsigned long long>(g_glider_expired.load()),
        static_cast<unsigned long long>(g_glider_binding.request_rva),
        static_cast<unsigned long long>(g_glider_binding.apply_rva),
        snapshot ? snapshot->component : nullptr, snapshot ? snapshot->index : 0,
        snapshot ? snapshot->serial : 0, requested, current);
    if (length <= 0 || static_cast<std::size_t>(length) >= sizeof(line)) return;
    AcquireSRWLockExclusive(&g_glider_log_lock);
    if (g_glider_log != INVALID_HANDLE_VALUE)
    {
        DWORD written{};
        WriteFile(g_glider_log, line, static_cast<DWORD>(length), &written, nullptr);
    }
    ReleaseSRWLockExclusive(&g_glider_log_lock);
}

void glider_apply_hook(void* capture, void* loaded_class, void* r8_argument, void* r9_argument)
{
    if (loaded_class && g_bridge_operational.load(std::memory_order_acquire)
        && g_glider_guard_enabled.load(std::memory_order_acquire)
        && !g_bridge_retired.load(std::memory_order_acquire))
    {
        zsf_glider::Snapshot snapshot{};
        const auto decision = zsf_glider::decide(g_glider_binding, capture, is_readable_region, snapshot);
#if ZSF_GLIDER_CAUSE_TRACE
        glider_cause_complete(capture, snapshot, decision);
#endif
        switch (decision)
        {
        case zsf_glider::Decision::Stale:
            if (g_glider_stale.fetch_add(1) < 64) glider_log("STALE_BLOCKED", &snapshot);
            return; // BEFORE original class/stat writes, spawning or visibility changes
        case zsf_glider::Decision::Current:
            if (g_glider_current.fetch_add(1) < 8) glider_log("CURRENT_ALLOWED", &snapshot);
            break;
        case zsf_glider::Decision::Expired:
            g_glider_expired.fetch_add(1);
            break; // leave the original weak-object rejection in charge
        case zsf_glider::Decision::Unavailable:
            if (g_glider_guard_enabled.exchange(false, std::memory_order_acq_rel))
                glider_log("DISABLED_UNVERIFIED_CAPTURE", &snapshot);
            break; // unsupported data must not prevent legitimate gliders
        }
    }
    // Preserve all four incoming registers even though only RCX/RDX are named
    // by the audited callback. This must not repeat the old R8-clobber bug.
    if (g_glider_apply_original)
        g_glider_apply_original(capture, loaded_class, r8_argument, r9_argument);
}

bool discover_glider_safely(zsf_glider::Binding& binding)
{
    __try
    {
        zsf_glider::Image image;
        return image.open(g_game_base, g_game_size) && zsf_glider::discover(image, binding);
    }
    __except (EXCEPTION_EXECUTE_HANDLER) { binding = {}; return false; }
}

void initialize_glider_guard()
{
    // Called once, after the existing supported-build gate and before gameplay.
    // Do not accept a partially matching function or guess a new game's RVA.
    if (g_pinned_hook_module)
    {
        wchar_t file[MAX_PATH]{};
        const auto size = GetModuleFileNameW(g_pinned_hook_module, file, MAX_PATH);
        if (size > 0 && size < MAX_PATH)
        {
            auto* separator = std::wcsrchr(file, L'\\');
            if (separator && MAX_PATH - (separator + 1 - file) > 24)
            {
                wcscpy_s(separator + 1, MAX_PATH - (separator + 1 - file), L"zoe-glider-guard.log");
                g_glider_log = CreateFileW(file, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
            }
        }
    }
    if (!discover_glider_safely(g_glider_binding))
    {
        glider_log("DISABLED_SIGNATURE");
        return;
    }
    const bool installed = install_inline_hook(g_glider_apply_hook,
        g_glider_binding.apply_rva + zsf_glider::kApplyPatchOffset,
        zsf_glider::kApplyPrologue, sizeof(zsf_glider::kApplyPrologue),
        reinterpret_cast<const void*>(&glider_apply_hook), g_glider_apply_original);
    g_glider_guard_enabled.store(installed, std::memory_order_release);
    glider_log(installed ? "START" : "DISABLED_INSTALL");
#if ZSF_GLIDER_CAUSE_TRACE
    if (installed) initialize_glider_cause_trace();
#endif
}

void retire_glider_guard()
{
    g_glider_guard_enabled.store(false, std::memory_order_release);
#if ZSF_GLIDER_CAUSE_TRACE
    retire_glider_cause_trace();
#endif
    glider_log("STOP");
    AcquireSRWLockExclusive(&g_glider_log_lock);
    if (g_glider_log != INVALID_HANDLE_VALUE)
    {
        CloseHandle(g_glider_log);
        g_glider_log = INVALID_HANDLE_VALUE;
    }
    ReleaseSRWLockExclusive(&g_glider_log_lock);
    // Published bindings and the trampoline stay valid until process exit.
}
