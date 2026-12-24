#include <atomic>
#include <chrono>
#include <future>
#include <thread>
#include <vector>
#include <string_view>
namespace RC::LuaMadeSimple { class Lua {}; }
#include "../zoe_damage_bridge.cpp"

// Independent host-side declaration: do not inherit the bridge's declaration.
// Mirrors CppUserModBase.hpp 2281fa31; cross-DLL callers see these overloads.
struct Host {
    using Lua = RC::LuaMadeSimple::Lua;
    virtual ~Host() = default;
    virtual void on_update() {}
    virtual void on_unreal_init() {}
    virtual void on_ui_init() {}
    virtual void on_program_start() {}
    virtual void on_lua_start(std::wstring_view, Lua&, Lua&, Lua&, std::vector<Lua*>&) {}
    virtual void on_lua_start(Lua&, Lua&, Lua&, std::vector<Lua*>&) {}
    virtual void on_lua_stop(std::wstring_view, Lua&, Lua&, Lua&, std::vector<Lua*>&) {}
    virtual void on_lua_stop(Lua&, Lua&, Lua&, std::vector<Lua*>&) {}
    virtual void on_dll_load(std::wstring_view) {}
    virtual void render_tab() {}
    virtual void on_lua_start(std::wstring_view, Lua&, Lua&, Lua&, Lua*) {}
    virtual void on_lua_start(Lua&, Lua&, Lua&, Lua*) {}
    virtual void on_lua_stop(std::wstring_view, Lua&, Lua&, Lua&, Lua*) {}
    virtual void on_lua_stop(Lua&, Lua&, Lua&, Lua*) {}
    virtual void on_cpp_mods_loaded() {}
};
__declspec(noinline) void start_self(Host* h, Host::Lua& l) {
    h->on_lua_start(l, l, l, static_cast<Host::Lua*>(nullptr));
    std::vector<Host::Lua*> old;
    h->on_lua_start(l, l, l, old);
}
__declspec(noinline) void stop_self(Host* h, Host::Lua& l) {
    h->on_lua_stop(l, l, l, static_cast<Host::Lua*>(nullptr));
    std::vector<Host::Lua*> old;
    h->on_lua_stop(l, l, l, old);
}
__declspec(noinline) void unrelated(Host* h, Host::Lua& l) {
    std::vector<Host::Lua*> old;
    h->on_lua_start(L"Other", l, l, l, static_cast<Host::Lua*>(nullptr));
    h->on_lua_start(L"Other", l, l, l, old);
    h->on_lua_stop(L"Other", l, l, l, static_cast<Host::Lua*>(nullptr));
    h->on_lua_stop(L"Other", l, l, l, old);
    h->on_dll_load(L"unrelated.dll");
    h->render_tab();
    h->on_unreal_init(); h->on_ui_init(); h->on_program_start();
    h->on_cpp_mods_loaded();
}
int main() {
    // No game, hooks, host DLL load, or Lua VM operations.
    ZoeNativeDodgeBridgeMod bridge;
    auto* host = reinterpret_cast<Host*>(&bridge);
    Host::Lua first, second, other;
    auto require = [](bool ok, const char* message) {
        if (!ok) { std::fprintf(stderr, "LIFECYCLE FAIL %s\n", message); std::exit(1); }
    };
    start_self(host, first);
    require(g_lua_instance.load() == &first, "start dispatch");
    unrelated(host, other);
    require(g_lua_instance.load() == &first, "unrelated callbacks changed owner");
    g_action_gate_active.store(true);
    g_ready_notify_requested.store(true); g_gate_pull_requested.store(true);
    stop_self(host, first);
    require(g_lua_instance.load() == nullptr && !g_action_gate_active.load(), "stop owner/gate");
    require(!g_ready_notify_requested.load() && !g_gate_pull_requested.load(), "stop pending work");
    g_bridge_operational.store(true);
    bridge.on_update();
    require(g_lua_instance.load() == nullptr, "stopped owner reattached");
    g_bridge_operational.store(false);
    start_self(host, second);
    require(g_lua_instance.load() == &second, "fresh restart");

    std::promise<void> stopping, stopped;
    auto entered = stopping.get_future();
    auto complete = stopped.get_future();
    std::unique_lock held(g_lua_lifetime_mutex);
    std::thread stopper([&] {
        stopping.set_value(); stop_self(host, second); stopped.set_value();
    });
    entered.wait();
    require(complete.wait_for(std::chrono::milliseconds(20)) == std::future_status::timeout,
        "stop did not wait for in-flight Lua transaction");
    held.unlock(); stopper.join();
    require(g_lua_instance.load() == nullptr, "concurrent stop retained owner");

    // The game thread must not block or enter Lua when stop owns the guard.
    std::promise<void> locked, release;
    auto is_locked = locked.get_future(); auto can_release = release.get_future();
    std::thread owner([&] {
        std::lock_guard guard(g_lua_lifetime_mutex);
        locked.set_value(); can_release.wait();
    });
    is_locked.wait();
    require(lua_damage_route(nullptr) == DamageRoute::Foreign, "contended damage route");
    require(!lua_should_reject_v2(nullptr, nullptr, 0, 0, false, nullptr, false),
        "contended damage decision");
    require(!notify_lua_ready(), "contended ready notification");
    pull_action_gate_context();
    release.set_value(); owner.join();
    std::puts("NATIVE_LIFECYCLE_CONTRACT PASS starts_stops=true unrelated_safe=true fresh_restart=true stopped_no_reattach=true lifetime_guard=true");
}
