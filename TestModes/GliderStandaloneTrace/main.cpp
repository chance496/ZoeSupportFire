// Diagnostic-only host. Production combat/Lua/partner/asset code is not included.
// Build-NativeGliderStandaloneTrace.ps1 supplies exact, audited hook utility
// fragments from the current bridge and compiles the existing guard unchanged.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define ZSF_GLIDER_CAUSE_TRACE 1
#include <windows.h>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <new>
#include "ue4ss_lifecycle.hpp"
#include "glider_load_guard.hpp"
#include "glider_cause_trace.hpp"

namespace
{
    unsigned char* g_game_base{};
    std::size_t g_game_size{};
    HMODULE g_pinned_hook_module{};
    std::atomic<bool> g_bridge_operational{}, g_bridge_retired{}, g_started{};

    // Generated only in Build/, with per-fragment hashes and source provenance.
#include "standalone_hook_utilities.inl"
#include "glider_guard_runtime.inl"

    bool initialize_standalone()
    {
        g_game_base = reinterpret_cast<unsigned char*>(GetModuleHandleW(nullptr));
        if (!is_readable_region(g_game_base, sizeof(IMAGE_DOS_HEADER))) return false;
        const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(g_game_base);
        if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < 0
            || dos->e_lfanew > 4096) return false;
        const auto* nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(g_game_base + dos->e_lfanew);
        if (!is_readable_region(nt, sizeof(*nt)) || nt->Signature != IMAGE_NT_SIGNATURE
            || nt->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64
            || nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC
            || nt->OptionalHeader.SizeOfImage != 0x09FAD000
            || nt->FileHeader.TimeDateStamp != 0x6A734822) return false;
        g_game_size = nt->OptionalHeader.SizeOfImage;
        if (!pin_hook_module()) return false;
        g_bridge_operational.store(true, std::memory_order_release);
        initialize_glider_guard();
        const bool ready = g_glider_guard_enabled.load() && g_glider_trace_enabled.load();
        glider_log(ready ? "STANDALONE_READY" : "STANDALONE_INCOMPLETE");
        if (ready) glider_cause_record("STANDALONE_ONLY");
        return ready;
    }

    void shutdown_bridge()
    {
        g_bridge_retired.store(true, std::memory_order_release);
        g_bridge_operational.store(false, std::memory_order_release);
        retire_glider_guard();
    }

    // All inherited callbacks, including update and Lua callbacks, are empty.
    class GliderStandaloneMod final : public UE4SSLifecycle {};
}

extern "C" __declspec(dllexport) void* start_mod()
{
    if (g_started.exchange(true) || g_bridge_retired.load()) return nullptr;
    auto* mod = new (std::nothrow) GliderStandaloneMod();
    if (mod) initialize_standalone();
    return mod;
}

extern "C" __declspec(dllexport) std::uint32_t ZSF_GliderStandaloneV1() { return 1; }

extern "C" __declspec(dllexport) void uninstall_mod(void* mod)
{
    shutdown_bridge();
    delete static_cast<GliderStandaloneMod*>(mod);
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID)
{
    if (reason == DLL_PROCESS_ATTACH) DisableThreadLibraryCalls(instance);
    return TRUE;
}
