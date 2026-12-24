#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdlib>
#include "ue4ss_lifecycle.hpp"

static void check(bool value, const char* label)
{
    if (!value) { std::fprintf(stderr, "STANDALONE_HOST FAIL %s\n", label); std::exit(1); }
}

int wmain(int argc, wchar_t** argv)
{
    check(argc == 2, "DLL argument");
    const auto module = LoadLibraryW(argv[1]);
    check(module != nullptr, "actual standalone DLL loads");
    const auto version = reinterpret_cast<unsigned (*)()>(GetProcAddress(module, "ZSF_GliderStandaloneV1"));
    const auto start = reinterpret_cast<void* (*)()>(GetProcAddress(module, "start_mod"));
    const auto stop = reinterpret_cast<void (*)(void*)>(GetProcAddress(module, "uninstall_mod"));
    check(version && start && stop && version() == 1, "actual host exports");
    // This test executable is an unsupported image, so no game hook may install.
    auto* instance = static_cast<UE4SSLifecycle*>(start());
    check(instance != nullptr && instance->GUITabs.empty(), "host object layout");
    check(instance->ModName.empty() && instance->ModVersion.empty()
        && instance->ModDescription.empty() && instance->ModAuthors.empty()
        && instance->ModIntendedSDKVersion.empty(), "host metadata layout");
    instance->on_update(); instance->on_unreal_init(); instance->on_ui_init();
    instance->on_program_start(); instance->on_dll_load(L"test.dll");
    instance->render_tab(); instance->on_cpp_mods_loaded();
    check(start() == nullptr, "duplicate start refused");
    stop(instance);
    check(start() == nullptr, "retired start refused");
    check(FreeLibrary(module) != 0, "unhooked unsupported-image DLL unloads");
    std::puts("STANDALONE_HOST PASS actual_dll=true metadata_layout=true callback_dispatch=true unsupported_image=true duplicate_start=false retired_start=false");
    return 0;
}
