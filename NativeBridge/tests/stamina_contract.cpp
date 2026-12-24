#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <array>
#include <vector>
#include <future>
#include <thread>
#include <stdexcept>
#include <cstdio>
#include <cstring>

namespace RC::LuaMadeSimple { class Lua {}; }
static ULONGLONG fixture_clock_ms;
static ULONGLONG fixture_ticks_ms() {
    return fixture_clock_ms ? fixture_clock_ms : ::GetTickCount64();
}
#define GetTickCount64 fixture_ticks_ms
#include "../zoe_damage_bridge.cpp"
#undef GetTickCount64

static unsigned failures, cases, original_calls, callback_calls;
static void* actual_parameter;
static std::int64_t actual_next;
static void* actual_arg3;
static void* actual_arg4;
static int stack_size;
static std::vector<std::int64_t> lua_arguments;
static bool lua_available, lua_result, lua_result_type;
static bool lua_input_integer, pushed_bool, owner_throws;
static std::int64_t lua_input;
static unsigned registrations, owner_queries, global_queries;
static unsigned thread_queries;
static DWORD host_game_thread_id;
static bool host_game_thread_initialized;
static LuaNativeFunction registered_acquire,registered_release;
static void* shared_mod=reinterpret_cast<void*>(0xAABB);
static const void* foreign_lua=reinterpret_cast<void*>(0xBAD123);
enum class Callback { Normal, Throw, Release, Replace, Clear, Invalidate, ChangeSP };
static Callback callback;
static std::uint64_t fixture_token;
static void* fixture_parameter;
static void* replacement_parameter;
static void* callback_page;
static std::int64_t callback_sp;
static void check(bool value, const char* name) {
    ++cases;
    if (!value) ++failures;
    std::printf("NATIVE_STAMINA_CASE %s %s\n", value ? "PASS" : "FAIL", name);
}
static void __fastcall original(void* parameter, std::int64_t next, void* arg3, void* arg4) {
    ++original_calls; actual_parameter=parameter; actual_next=next;
    actual_arg3=arg3; actual_arg4=arg4;
}
static bool __fastcall global_function(const void*, std::string_view) { ++global_queries;return lua_available; }
static bool __fastcall is_game_thread_raw() {
    ++thread_queries;
    return host_game_thread_initialized && GetCurrentThreadId()==host_game_thread_id;
}
static void __fastcall prepare(const void*, std::string_view) { ++stack_size; lua_arguments.clear(); }
static void __fastcall push_integer(const void*, std::int64_t value) { ++stack_size; lua_arguments.push_back(value); }
static std::int32_t __fastcall stack_count(const void*) { return stack_size; }
static void __fastcall discard(const void*, std::int32_t) { --stack_size; }
static bool __fastcall is_bool(const void*, std::int32_t) { return lua_result_type; }
static bool __fastcall get_bool(const void*, std::int32_t) { return lua_result; }
static bool __fastcall is_integer(const void*, std::int32_t) { return lua_input_integer; }
static std::int64_t __fastcall get_integer(const void*, std::int32_t) { return lua_input; }
static void __fastcall push_bool(const void*, bool value) { ++stack_size;pushed_bool=value; }
static void* __fastcall mod_ref(const void* lua) {
    ++owner_queries;++stack_size;
    if(owner_throws)throw std::runtime_error("private ModRef failure");
    return lua==foreign_lua?reinterpret_cast<void*>(0xCCDD):shared_mod;
}
static void __fastcall native_register(const void*,const std::string& name,const LuaNativeFunction& function) {
    ++registrations;
    if(name==kMountedSPAcquire)registered_acquire=function;
    if(name==kMountedSPRelease)registered_release=function;
}
static void __fastcall call_lua(const void*, std::int32_t argc, std::int32_t returns) {
    ++callback_calls; stack_size -= argc + 1; stack_size += returns;
    if (callback == Callback::Throw) throw std::runtime_error("private Lua validation fault");
    if (callback == Callback::Release) g_mounted_sp_lease.release(fixture_token);
    if (callback == Callback::Replace) g_mounted_sp_lease.acquire(reinterpret_cast<std::uintptr_t>(replacement_parameter));
    if (callback == Callback::Clear) g_mounted_sp_lease.clear();
    if (callback == Callback::Invalidate) {
        DWORD previous{}; ::VirtualProtect(callback_page,4096,PAGE_NOACCESS,&previous);
    }
    if (callback == Callback::ChangeSP)
        std::memcpy(static_cast<unsigned char*>(fixture_parameter)+kCurrentSPOffset,&callback_sp,sizeof(callback_sp));
}
static void* fake_vtable[]{reinterpret_cast<void*>(&original)};
static void object_header(void* address) {
    struct Header { void* vtable; unsigned flags,index; };
    const Header header{fake_vtable,0,123}; std::memcpy(address,&header,sizeof(header));
}
struct Pages {
    unsigned char* bytes = static_cast<unsigned char*>(::VirtualAlloc(nullptr,8192,MEM_RESERVE|MEM_COMMIT,PAGE_READWRITE));
    Pages() {
        if (!bytes) std::exit(2);
        DWORD previous{}; if (!::VirtualProtect(bytes+4096,4096,PAGE_NOACCESS,&previous)) std::exit(2);
        object_header(bytes);
        std::int64_t sp=5000; std::memcpy(bytes+kCurrentSPOffset,&sp,sizeof(sp));
    }
    ~Pages() { ::VirtualFree(bytes,0,MEM_RELEASE); }
};
static void reset(void* parameter) {
    fixture_clock_ms=0;
    g_mounted_sp_lease.clear();
    g_bridge_operational.store(true); g_sp_hook_operational.store(true);
    g_inside_lua_callback=false; g_lua_instance.store(reinterpret_cast<void*>(0x12345));
    g_sp_registered_lua=g_lua_instance.load(); g_sp_game_thread_id.store(GetCurrentThreadId());
    g_lua={}; g_lua.is_global_function=global_function; g_lua.prepare_function_call=prepare;
    g_lua.call_function=call_lua; g_lua.get_stack_size=stack_count; g_lua.discard_value=discard;
    g_lua.set_integer=push_integer; g_lua.is_bool=is_bool; g_lua.get_bool=get_bool;
    g_lua.is_integer=is_integer;g_lua.get_integer=get_integer;g_lua.set_bool=push_bool;
    g_lua.get_mod_ref=mod_ref;g_lua.register_function=native_register;g_sp_registered_mod=shared_mod;
    g_lua.is_in_game_thread_raw=is_game_thread_raw;
    g_set_sp_original=original;
    original_calls=callback_calls=0;
    actual_parameter=actual_arg3=actual_arg4=nullptr; actual_next=0;
    stack_size=0; lua_arguments.clear(); lua_available=lua_result=lua_result_type=true;
    callback=Callback::Normal; callback_page=nullptr; callback_sp=0;
    fixture_parameter=parameter; replacement_parameter=reinterpret_cast<void*>(0x45678);
    fixture_token=g_mounted_sp_lease.acquire(reinterpret_cast<std::uintptr_t>(parameter));
    lua_input_integer=true;lua_input=0;pushed_bool=false;owner_throws=false;
    registrations=owner_queries=global_queries=0;registered_acquire=registered_release=nullptr;
    host_game_thread_id=GetCurrentThreadId();host_game_thread_initialized=true;thread_queries=0;
}
static std::uint64_t acquire_adapter(const void* lua,std::int64_t address,int count=1) {
    stack_size=count;lua_input=address;lua_arguments.clear();
    check(acquire_mounted_sp_lua(lua)==1 && stack_size==count+1,"acquire_adapter_result_stack");
    return lua_arguments.empty()?0:static_cast<std::uint64_t>(lua_arguments.back());
}
static bool release_adapter(const void* lua,std::uint64_t token) {
    stack_size=1;lua_input=static_cast<std::int64_t>(token);pushed_bool=false;
    check(release_mounted_sp_lua(lua)==1 && stack_size==2,"release_adapter_result_stack");
    return pushed_bool;
}
static void invoke(void* parameter,std::int64_t next) {
    set_sp_hook(parameter,next,reinterpret_cast<void*>(0x12345678),reinterpret_cast<void*>(0x23456789));
}
static bool safe_invoke(void* parameter,std::int64_t next) {
    __try { invoke(parameter,next); return true; }
    __except(GetExceptionCode()==EXCEPTION_ACCESS_VIOLATION?EXCEPTION_EXECUTE_HANDLER:EXCEPTION_CONTINUE_SEARCH) { return false; }
}
static bool arguments_match(void* parameter,std::int64_t next) {
    return original_calls==1 && actual_parameter==parameter && actual_next==next
        && actual_arg3==reinterpret_cast<void*>(0x12345678) && actual_arg4==reinterpret_cast<void*>(0x23456789);
}
int main() {
    // Production hook/lease code, private mock memory and a mock Lua ABI only.
    // No game launch, real UObject, installed file or real Lua VM is involved.
    {
        zsf_sp::Lease lease;
        const auto first=lease.acquire(100), second=lease.acquire(100);
        check(first!=0 && second>first && !lease.release(first) && lease.matches(100,second),"stale_release_preserves_reused_address");
        lease.clear(); const auto third=lease.acquire(200);
        check(third>second && !lease.release(second) && lease.matches(200,third),"clear_retains_monotonic_generation");
        check(!lease.acquire(0) && lease.matches(200,third),"invalid_acquire_preserves_current_lease");
        check(lease.release(third) && !lease.matches(200,third) && !lease.release(third),"release_idempotence");
    }
    {
        Pages memory; reset(memory.bytes); invoke(memory.bytes,2500);
        check(original_calls==0 && callback_calls==1 && stack_size==0 && !g_inside_lua_callback,"mounted_cost_blocked_before_original");
        check(lua_arguments.size()>=2 && lua_arguments[0]==reinterpret_cast<std::int64_t>(memory.bytes)
            && lua_arguments[1]==static_cast<std::int64_t>(fixture_token),"validation_receives_exact_pointer_and_mount_token");
        std::int64_t sp{};std::memcpy(&sp,memory.bytes+kCurrentSPOffset,sizeof(sp));
        check(sp==5000,"blocked_cost_does_not_mutate_sp");
    }
    for (const std::int64_t next : {5000,6000}) {
        Pages memory;reset(memory.bytes);invoke(memory.bytes,next);
        check(arguments_match(memory.bytes,next) && callback_calls==0,next==5000?"equal_sp_passthrough":"recovery_passthrough");
    }
    {
        Pages memory;reset(memory.bytes);void* foreign=reinterpret_cast<void*>(1);invoke(foreign,-2500);
        check(arguments_match(foreign,-2500) && callback_calls==0,"foreign_pointer_passthrough_without_lua");
    }
    for (int mode=0;mode<6;++mode) {
        Pages memory;reset(memory.bytes);
        if(mode==0)g_mounted_sp_lease.clear();
        if(mode==1)g_bridge_operational.store(false);
        if(mode==2)g_sp_hook_operational.store(false);
        if(mode==3)g_lua_instance.store(nullptr);
        if(mode==4)g_inside_lua_callback=true;
        if(mode==5)lua_available=false;
        invoke(memory.bytes,2500);
        check(arguments_match(memory.bytes,2500) && callback_calls==0,
            mode==0?"no_lease_passthrough":mode==1?"bridge_off_passthrough":mode==2?"hook_off_passthrough":
            mode==3?"lua_absent_passthrough":mode==4?"nested_lua_passthrough":"validation_missing_passthrough");
    }
    for(int mode=0;mode<6;++mode) {
        Pages memory;reset(memory.bytes);
        if(mode==0)lua_result=false;
        if(mode==1)lua_result_type=false;
        if(mode==2)callback=Callback::Throw;
        if(mode==3)callback=Callback::Release;
        if(mode==4)callback=Callback::Replace;
        if(mode==5)callback=Callback::Clear;
        invoke(memory.bytes,2500);
        check(arguments_match(memory.bytes,2500) && callback_calls==1 && stack_size==0 && !g_inside_lua_callback,
            mode==0?"validation_false_passthrough":mode==1?"validation_wrong_type_passthrough":mode==2?"lua_exception_passthrough_and_stack_restored":
            mode==3?"lease_released_inside_validation":mode==4?"lease_replaced_inside_validation":"lease_cleared_inside_validation");
    }
    {
        Pages memory;reset(memory.bytes); callback=Callback::ChangeSP;callback_sp=1000;
        invoke(memory.bytes,2500);
        check(arguments_match(memory.bytes,2500),"callback_sp_change_does_not_block_a_recovery");
    }
    {
        Pages memory;auto* short_object=memory.bytes+4096-0x10;object_header(short_object);reset(short_object);
        check(safe_invoke(short_object,2500) && arguments_match(short_object,2500) && callback_calls==0,"unreadable_sp_tail_passthrough_without_av");
    }
    {
        Pages memory;reset(memory.bytes);DWORD previous{};::VirtualProtect(memory.bytes,4096,PAGE_NOACCESS,&previous);
        check(safe_invoke(memory.bytes,2500) && arguments_match(memory.bytes,2500) && callback_calls==0,"inaccessible_parameter_passthrough_without_av");
    }
    {
        Pages memory;reset(memory.bytes);callback=Callback::Invalidate;callback_page=memory.bytes;
        check(safe_invoke(memory.bytes,2500) && arguments_match(memory.bytes,2500),"parameter_invalidated_inside_validation");
    }
    {
        Pages memory;reset(memory.bytes);std::promise<void> locked,release;
        auto acquired=locked.get_future(),finished=release.get_future();
        std::thread other([&]{std::lock_guard guard(g_lua_lifetime_mutex);locked.set_value();finished.wait();});
        acquired.wait();invoke(memory.bytes,2500);release.set_value();other.join();
        check(arguments_match(memory.bytes,2500) && callback_calls==0,"contended_lua_lifetime_fails_open_without_blocking");
    }
    {
        Pages memory;reset(memory.bytes);
        std::thread other([&]{invoke(memory.bytes,2500);});other.join();
        check(arguments_match(memory.bytes,2500) && callback_calls==0,"other_os_thread_never_enters_lua");
    }
    {
        Pages memory;reset(memory.bytes);clear_mounted_sp_context();
        const auto main_lua=g_lua_instance.load();
        const void* hook_lua=reinterpret_cast<void*>(0x112233);
        register_mounted_sp_api(main_lua);register_mounted_sp_api(main_lua);
        check(registrations==2 && registered_acquire==acquire_mounted_sp_lua
            && registered_release==release_mounted_sp_lua && stack_size==0
            && g_sp_registered_mod==shared_mod,"register_adapter_once_and_restore_modref_stack");
        const auto first=acquire_adapter(hook_lua,reinterpret_cast<std::int64_t>(memory.bytes));
        check(first!=0 && g_mounted_sp_lease.matches(reinterpret_cast<std::uintptr_t>(memory.bytes),first),
            "same_mod_different_lua_coroutine_acquires");
        const auto foreign=acquire_adapter(foreign_lua,reinterpret_cast<std::int64_t>(memory.bytes));
        check(foreign==0 && g_mounted_sp_lease.id()==first,"different_mod_cannot_replace_lease");
        check(!release_adapter(foreign_lua,first) && g_mounted_sp_lease.id()==first,"different_mod_cannot_release_lease");
        const auto second=acquire_adapter(hook_lua,reinterpret_cast<std::int64_t>(memory.bytes));
        check(second>first && !release_adapter(hook_lua,first) && g_mounted_sp_lease.id()==second,
            "stale_adapter_release_preserves_new_mount");
        check(release_adapter(hook_lua,second) && g_mounted_sp_lease.id()==0,"same_mod_coroutine_releases");
        for(int mode=0;mode<5;++mode) {
            lua_input_integer=mode!=0;owner_throws=mode==4;
            const auto token=acquire_adapter(hook_lua,mode==1?0:mode==2?-1:12345,mode==3?2:1);
            check(token==0 && g_mounted_sp_lease.id()==0,
                mode==0?"noninteger_address_rejected":mode==1?"null_address_rejected":mode==2?"negative_address_rejected":
                mode==3?"wrong_argument_count_rejected":"owner_lookup_failure_restores_stack");
        }
        owner_throws=false;lua_input_integer=true;
        unsigned before_owner=owner_queries;std::uint64_t other_token{};
        std::thread other([&]{other_token=acquire_adapter(hook_lua,12345);});other.join();
        check(other_token==0 && owner_queries==before_owner,"foreign_os_thread_cannot_acquire_or_query_owner");
        g_lua_instance.store(reinterpret_cast<void*>(0x56789));
        check(acquire_adapter(hook_lua,12345)==0,"replaced_runtime_requires_fresh_registration");
        clear_mounted_sp_context();stack_size=0;register_mounted_sp_api(g_lua_instance.load());
        const auto next=acquire_adapter(hook_lua,12345);
        check(next>second && !release_adapter(hook_lua,second) && g_mounted_sp_lease.id()==next,
            "reload_keeps_tokens_unique_and_old_release_inert");
        clear_mounted_sp_context();
        check(acquire_adapter(hook_lua,12345)==0,"cleared_owner_cannot_acquire");
    }
    {
        // Reproduce delayed bootstrap: the one pending game-thread request
        // misses unavailable callbacks after the old attach deadline. The
        // same live owner must still attach when those callbacks arrive.
        Pages memory;reset(memory.bytes);clear_mounted_sp_context();
        ZoeNativeDodgeBridgeMod bridge;
        fixture_clock_ms=1000;reset_lua_attach_window();
        g_ready_notify_requested.store(true);g_gate_pull_requested.store(false);
        fixture_clock_ms+=120000;
        lua_available=false;
        service_lua_requests_on_game_thread();
        check(!g_ready_notified.load() && registrations==0 && callback_calls==0,
            "late_bootstrap_initial_missing_callbacks_stay_unready");
        lua_available=true;
        bridge.on_update();
        check(registrations==0 && callback_calls==0 && stack_size==0,
            "late_bootstrap_update_thread_only_requests_work");
        service_lua_requests_on_game_thread();
        check(g_ready_notified.load() && registrations==2 && callback_calls==1
            && registered_acquire==acquire_mounted_sp_lua
            && registered_release==release_mounted_sp_lua && stack_size==0,
            "late_bootstrap_attaches_same_live_owner_after_old_deadline");
        const auto queries=global_queries;
        fixture_clock_ms+=120000;bridge.on_update();
        check(g_ready_notified.load() && !g_ready_notify_requested.load()
            && registrations==2 && callback_calls==1 && global_queries==queries,
            "ready_owner_stops_attachment_retries_without_lua_on_update");
        check(g_gate_pull_requested.load(),"ready_owner_retains_existing_action_gate_requests");
    }
    {
        Pages memory;reset(memory.bytes);clear_mounted_sp_context();
        ZoeNativeDodgeBridgeMod bridge;
        fixture_clock_ms=1000;reset_lua_attach_window();
        g_ready_notify_requested.store(false);g_gate_pull_requested.store(false);
        lua_available=false;bridge.on_update();service_lua_requests_on_game_thread();
        const auto queries=global_queries;
        for(int i=0;i<100;++i)service_lua_requests_on_game_thread();
        bridge.on_update();fixture_clock_ms=1249;bridge.on_update();
        check(queries==1 && global_queries==queries && !g_ready_notify_requested.load()
            && registrations==0 && callback_calls==0,
            "missing_bootstrap_callbacks_do_not_retry_per_hook_or_before_250ms");
        fixture_clock_ms=1250;bridge.on_update();
        check(g_ready_notify_requested.load() && global_queries==queries,
            "missing_bootstrap_callbacks_rearm_at_250ms_without_lua_on_update");
        service_lua_requests_on_game_thread();
        check(global_queries==queries+1 && !g_ready_notify_requested.load()
            && !g_ready_notified.load(),"next_game_hook_consumes_one_ready_retry");
        g_lua_instance.store(nullptr);fixture_clock_ms=1500;bridge.on_update();
        check(!g_ready_notify_requested.load() && global_queries==queries+1,
            "detached_owner_cannot_request_or_execute_attachment");
        g_lua_instance.store(reinterpret_cast<void*>(0x12345));
        g_bridge_operational.store(false);fixture_clock_ms=1750;bridge.on_update();
        check(!g_ready_notify_requested.load() && global_queries==queries+1,
            "disabled_bridge_cannot_request_attachment");
    }
    {
        // No damage/action/game-service entry has run: the host start event
        // and a normal mounted Lua acquire must suffice for the first cost.
        Pages memory;reset(memory.bytes);
        ZoeNativeDodgeBridgeMod bridge;
        RC::LuaMadeSimple::Lua main_lua,hook_lua;
        g_bridge_retired.store(false);
        bridge.on_lua_start(main_lua,main_lua,main_lua,&hook_lua);
        check(registrations==2 && g_sp_registered_lua==&main_lua
            && g_sp_game_thread_id.load()==0 && !g_ready_notified.load()
            && callback_calls==0 && stack_size==0,
            "host_start_registers_sp_api_before_service_hooks_without_guessing_thread");
        const auto token=acquire_adapter(&hook_lua,reinterpret_cast<std::int64_t>(memory.bytes));
        check(token!=0 && g_sp_game_thread_id.load()==GetCurrentThreadId()
            && !g_ready_notified.load() && callback_calls==0,
            "first_mounted_acquire_verifies_thread_before_any_service_hook");
        stack_size=0;invoke(memory.bytes,2500);
        check(original_calls==0 && callback_calls==1,
            "first_mounted_cost_blocked_before_damage_bridge_ready_event");
        const auto thread_id=g_sp_game_thread_id.load();
        check(notify_lua_ready() && registrations==2 && g_sp_game_thread_id.load()==thread_id,
            "later_ready_notification_preserves_early_api_and_verified_thread");
        bridge.on_lua_stop(main_lua,main_lua,main_lua,&hook_lua);
        check(g_sp_registered_lua==nullptr && g_sp_registered_mod==nullptr
            && g_sp_game_thread_id.load()==0 && g_mounted_sp_lease.id()==0,
            "host_stop_clears_early_api_owner_thread_and_lease");
    }
    {
        Pages memory;reset(memory.bytes);
        ZoeNativeDodgeBridgeMod bridge;
        RC::LuaMadeSimple::Lua main_lua,hook_lua;
        std::thread starter([&]{bridge.on_lua_start(main_lua,main_lua,main_lua,&hook_lua);});
        starter.join();
        check(registrations==2 && g_sp_game_thread_id.load()==0 && thread_queries==0,
            "registration_on_non_game_start_thread_does_not_establish_game_thread");
        auto owners=owner_queries;
        host_game_thread_initialized=false;
        check(acquire_adapter(&hook_lua,12345)==0 && owner_queries==owners
            && g_sp_game_thread_id.load()==0 && g_mounted_sp_lease.id()==0,
            "unknown_game_thread_rejects_first_acquire_before_owner_lookup");
        host_game_thread_initialized=true;g_lua.is_in_game_thread_raw=nullptr;
        check(acquire_adapter(&hook_lua,12345)==0 && owner_queries==owners
            && g_sp_game_thread_id.load()==0,"missing_raw_export_rejects_first_acquire");
        g_lua.is_in_game_thread_raw=is_game_thread_raw;
        check(acquire_adapter(foreign_lua,12345)==0 && g_sp_game_thread_id.load()==0,
            "foreign_mod_cannot_establish_verified_game_thread");
        check(acquire_adapter(&hook_lua,0)==0 && g_sp_game_thread_id.load()==0,
            "invalid_address_cannot_establish_verified_game_thread");
        const auto token=acquire_adapter(&hook_lua,reinterpret_cast<std::int64_t>(memory.bytes));
        check(token!=0 && g_sp_game_thread_id.load()==host_game_thread_id,
            "valid_first_acquire_after_thread_initialization_establishes_owner_thread");
        const auto verified=host_game_thread_id;owners=owner_queries;
        host_game_thread_id=GetCurrentThreadId()+1;
        check(acquire_adapter(&hook_lua,9999)==0 && owner_queries==owners
            && g_sp_game_thread_id.load()==verified && g_mounted_sp_lease.id()==token,
            "raw_false_does_not_replace_live_lease_or_verified_thread");
        bridge.on_lua_stop(main_lua,main_lua,main_lua,&hook_lua);
        registrations=0;stack_size=0;g_lua.is_in_game_thread_raw=nullptr;
        bridge.on_lua_start(main_lua,main_lua,main_lua,&hook_lua);
        check(registrations==0 && g_sp_registered_lua==nullptr
            && g_sp_game_thread_id.load()==0,"missing_raw_export_does_not_register_early_api");
        g_lua.is_in_game_thread_raw=is_game_thread_raw;owner_throws=true;stack_size=0;
        bridge.on_lua_start(main_lua,main_lua,main_lua,&hook_lua);
        check(registrations==0 && g_sp_registered_lua==nullptr && stack_size==0,
            "early_registration_owner_failure_restores_stack_and_stays_unregistered");
    }
    std::printf("NATIVE_STAMINA_CONTRACT %s cases=%u failures=%u private_memory_only=true\n",failures?"FAIL":"PASS",cases,failures);
    return failures?1:0;
}
