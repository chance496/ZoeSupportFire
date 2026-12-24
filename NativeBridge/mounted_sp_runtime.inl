// Included inside the bridge's namespace after its Lua stack helpers.
// Foreign parameters pay scalar checks only. A decrease for the leased Zoe
// parameter is approved against the current Lua mount, never a timed cache.
constexpr char kMountedSPAcquire[] = "ZSF_NativeMountedSPAcquireV1";
constexpr char kMountedSPRelease[] = "ZSF_NativeMountedSPReleaseV1";
constexpr char kMountedSPValidate[] = "ZSF_NativeMountedSPValidateV1";
InlineHook g_set_sp_hook{};
SetSPFunction g_set_sp_original{};
std::atomic<bool> g_sp_hook_operational{};
std::atomic<DWORD> g_sp_game_thread_id{};
zsf_sp::Lease g_mounted_sp_lease;
const void* g_sp_registered_lua{};
void* g_sp_registered_mod{};

void clear_mounted_sp_context()
{
    g_mounted_sp_lease.clear();
    g_sp_registered_lua = nullptr;
    g_sp_registered_mod = nullptr;
    g_sp_game_thread_id.store(0, std::memory_order_release);
}

bool is_mounted_sp_lua_owner(const void* lua)
{
    // UE4SS runs delayed game-thread work in a separate Lua coroutine. The
    // host's ModRef identifies its owning mod across those wrapper objects.
    if (lua == nullptr || g_sp_registered_mod == nullptr
        || g_sp_registered_lua != g_lua_instance.load(std::memory_order_acquire)
        || g_lua.get_mod_ref == nullptr) return false;
    const auto baseline = g_lua.get_stack_size(lua);
    bool same{};
    try { same = g_lua.get_mod_ref(lua) == g_sp_registered_mod; }
    catch (...) { same = false; }
    restore_lua_stack(lua, baseline);
    return same;
}

int acquire_mounted_sp_lua(const void* lua)
{
    std::lock_guard lua_guard(g_lua_lifetime_mutex);
    std::uint64_t token{};
    try
    {
        const auto thread_id = GetCurrentThreadId();
        const auto verified_thread = g_sp_game_thread_id.load(std::memory_order_acquire);
        if (g_bridge_operational.load(std::memory_order_acquire)
            && g_sp_hook_operational.load(std::memory_order_acquire)
            && g_lua.is_in_game_thread_raw != nullptr
            && g_lua.is_in_game_thread_raw()
            && (verified_thread == 0 || verified_thread == thread_id)
            && is_mounted_sp_lua_owner(lua)
            && g_lua.get_stack_size(lua) == 1 && g_lua.is_integer(lua, 1))
        {
            const auto address = g_lua.get_integer(lua, 1);
            // No dereference: only a real SetSP receiver may later match it.
            if (address > 0)
            {
                token = g_mounted_sp_lease.acquire(static_cast<std::uintptr_t>(address));
                if (token != 0)
                    g_sp_game_thread_id.store(thread_id, std::memory_order_release);
            }
        }
    }
    catch (...) { token = 0; }
    g_lua.set_integer(lua, static_cast<std::int64_t>(token));
    return 1;
}

int release_mounted_sp_lua(const void* lua)
{
    std::lock_guard lua_guard(g_lua_lifetime_mutex);
    bool released{};
    try
    {
        if (is_mounted_sp_lua_owner(lua)
            && g_lua.get_stack_size(lua) == 1 && g_lua.is_integer(lua, 1))
        {
            const auto token = g_lua.get_integer(lua, 1);
            if (token > 0) released = g_mounted_sp_lease.release(static_cast<std::uint64_t>(token));
        }
    }
    catch (...) { released = false; }
    g_lua.set_bool(lua, released);
    return 1;
}

void register_mounted_sp_api(const void* lua)
{
    if (lua == nullptr || lua != g_lua_instance.load(std::memory_order_acquire)
        || g_sp_registered_lua == lua || g_lua.register_function == nullptr
        || g_lua.get_mod_ref == nullptr
        || g_lua.is_in_game_thread_raw == nullptr
        || !g_sp_hook_operational.load(std::memory_order_acquire)) return;
    const auto baseline = g_lua.get_stack_size(lua);
    try
    {
        void* mod = g_lua.get_mod_ref(lua);
        restore_lua_stack(lua, baseline);
        if (mod == nullptr) return;
        const LuaNativeFunction acquire = &acquire_mounted_sp_lua;
        const LuaNativeFunction release = &release_mounted_sp_lua;
        g_lua.register_function(lua, std::string(kMountedSPAcquire), acquire);
        g_lua.register_function(lua, std::string(kMountedSPRelease), release);
        g_sp_registered_lua = lua;
        g_sp_registered_mod = mod;
    }
    catch (...)
    {
        restore_lua_stack(lua, baseline);
        throw;
    }
}

bool read_current_sp(void* parameter, std::int64_t& value)
{
    __try
    {
        std::memcpy(&value, static_cast<unsigned char*>(parameter) + kCurrentSPOffset, sizeof(value));
        return true;
    }
    __except (EXCEPTION_EXECUTE_HANDLER) { return false; }
}

bool should_block_sp_cost(void* parameter, std::int64_t next)
{
    const auto address = reinterpret_cast<std::uintptr_t>(parameter);
    if (address == 0 || g_mounted_sp_lease.parameter() != address
        || !g_sp_hook_operational.load(std::memory_order_acquire)
        || !g_bridge_operational.load(std::memory_order_acquire)
        || GetCurrentThreadId() != g_sp_game_thread_id.load(std::memory_order_acquire)
        || g_inside_lua_callback) return false;
    std::unique_lock lua_guard(g_lua_lifetime_mutex, std::try_to_lock);
    if (!lua_guard.owns_lock()) return false;
    const auto token = g_mounted_sp_lease.id();
    if (!g_mounted_sp_lease.matches(address, token)) return false;
    std::int64_t current{};
    if (!read_current_sp(parameter, current) || next >= current) return false;
    const void* lua = g_lua_instance.load(std::memory_order_acquire);
    if (lua == nullptr || lua != g_sp_registered_lua
        || !g_lua.is_global_function(lua, kMountedSPValidate)) return false;
    const std::int32_t baseline = g_lua.get_stack_size(lua);
    bool block{};
    g_inside_lua_callback = true;
    try
    {
        g_lua.prepare_function_call(lua, kMountedSPValidate);
        g_lua.set_integer(lua, static_cast<std::int64_t>(address));
        g_lua.set_integer(lua, static_cast<std::int64_t>(token));
        g_lua.call_function(lua, 2, 1);
        block = g_lua.is_bool(lua, -1) && g_lua.get_bool(lua, -1);
        restore_lua_stack(lua, baseline);
    }
    catch (...)
    {
        restore_lua_stack(lua, baseline);
        g_lua_failures.fetch_add(1, std::memory_order_relaxed);
        block = false;
    }
    g_inside_lua_callback = false;
    std::int64_t after{};
    return block && g_bridge_operational.load(std::memory_order_acquire)
        && lua == g_lua_instance.load(std::memory_order_acquire)
        && g_mounted_sp_lease.matches(address, token)
        && read_current_sp(parameter, after) && next < after;
}

void __fastcall set_sp_hook(void* parameter, std::int64_t next, void* arg3, void* arg4)
{
    // Preserve every incoming ABI register on pass-through. Reject before the
    // stock body writes SP, raises overheat or broadcasts its delegate.
    if (should_block_sp_cost(parameter, next)) return;
    if (g_set_sp_original != nullptr) g_set_sp_original(parameter, next, arg3, arg4);
}
