#pragma once

#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace RC::LuaMadeSimple { class Lua; }
namespace RC::GUI { class GUITab; }

// The host's CppUserModBase declaration contract (UE4SS 2281fa31):
// https://github.com/UE4SS-RE/RE-UE4SS/blob/2281fa31/UE4SS/include/Mod/CppUserModBase.hpp
// Keep the overload names, signatures AND declaration order. MSVC groups
// virtual overloads: a list of differently named dummy slots is not equivalent.
// No SDK constructor/import library is needed; this mod owns its empty UI and
// metadata fields and never registers host GUI tabs. A separately declared
// host-side caller in tests/lifecycle_contract.cpp verifies compiled dispatch.
class UE4SSLifecycle
{
public:
    std::vector<std::shared_ptr<RC::GUI::GUITab>> GUITabs{};
    std::wstring ModName{};
    std::wstring ModVersion{};
    std::wstring ModDescription{};
    std::wstring ModAuthors{};
    std::wstring ModIntendedSDKVersion{};

    virtual ~UE4SSLifecycle() = default;
    virtual void on_update() {}
    virtual void on_unreal_init() {}
    virtual void on_ui_init() {}
    virtual void on_program_start() {}
    virtual void on_lua_start(std::wstring_view, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        std::vector<RC::LuaMadeSimple::Lua*>&) {}
    virtual void on_lua_start(RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        std::vector<RC::LuaMadeSimple::Lua*>&) {}
    virtual void on_lua_stop(std::wstring_view, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        std::vector<RC::LuaMadeSimple::Lua*>&) {}
    virtual void on_lua_stop(RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        std::vector<RC::LuaMadeSimple::Lua*>&) {}
    virtual void on_dll_load(std::wstring_view) {}
    virtual void render_tab() {}
    virtual void on_lua_start(std::wstring_view, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua*) {}
    virtual void on_lua_start(RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua*) {}
    virtual void on_lua_stop(std::wstring_view, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua*) {}
    virtual void on_lua_stop(RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua&, RC::LuaMadeSimple::Lua&,
        RC::LuaMadeSimple::Lua*) {}
    virtual void on_cpp_mods_loaded() {}
};
