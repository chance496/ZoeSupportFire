local Guard = {}

local TARGET_PATTERN = "^[0-9A-F][0-9A-F][0-9A-F][0-9A-F]"
    .. "[0-9A-F][0-9A-F][0-9A-F][0-9A-F]"
    .. "[0-9A-F][0-9A-F][0-9A-F][0-9A-F]"
    .. "[0-9A-F][0-9A-F][0-9A-F][0-9A-F]"
    .. "[0-9A-F][0-9A-F][0-9A-F][0-9A-F]"
    .. "[0-9A-F][0-9A-F][0-9A-F][0-9A-F]"
    .. "[0-9A-F][0-9A-F][0-9A-F][0-9A-F]"
    .. "[0-9A-F][0-9A-F][0-9A-F][0-9A-F]$"

local function unwrap(value)
    for _ = 1, 4 do
        if value == nil then
            return nil
        end
        local getter_ok, getter = pcall(function()
            return value.get
        end)
        if not getter_ok or getter == nil then
            return value
        end
        local value_ok, unwrapped = pcall(getter, value)
        if not value_ok or unwrapped == nil or unwrapped == value then
            return value
        end
        value = unwrapped
    end
    return value
end

local function is_valid(value)
    value = unwrap(value)
    if value == nil then
        return false
    end
    local method_ok, method = pcall(function()
        return value.IsValid
    end)
    if not method_ok or method == nil then
        return false
    end
    local call_ok, valid = pcall(method, value)
    return call_ok and valid == true
end

local function call(object, method_name, ...)
    object = unwrap(object)
    if not is_valid(object) then
        return false, nil
    end
    local arguments = table.pack(...)
    local invoked = table.pack(pcall(function()
        local method = object[method_name]
        if method == nil then
            error("method unavailable: " .. tostring(method_name))
        end
        return method(object, table.unpack(arguments, 1, arguments.n))
    end))
    if invoked[1] ~= true then
        return false, nil
    end
    return true, unwrap(invoked[2])
end

local function text_value(value)
    value = unwrap(value)
    if value == nil then
        return nil
    end
    if type(value) == "string" then
        return value
    end
    local method_ok, method = pcall(function()
        return value.ToString
    end)
    if method_ok and method ~= nil then
        local ok, text = pcall(method, value)
        if ok and text ~= nil then
            return tostring(text)
        end
    end
    local ok, text = pcall(tostring, value)
    return ok and text or nil
end

local function normalize_save_directory(value)
    local text = text_value(value)
    if text == nil then
        return nil
    end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    text = text:gsub('^"', ""):gsub('"$', "")
    return text:upper()
end

function Guard.install(environment, options)
    local env = environment or _G
    local settings = options or {}
    local target = normalize_save_directory(settings.target_save_directory)
    if target == nil or target:match(TARGET_PATTERN) == nil then
        error("target_save_directory must be exactly 32 hexadecimal characters")
    end

    local retry_interval_ms = settings.retry_interval_ms or 1000
    local guard_interval_ms = settings.guard_interval_ms or 5000
    if retry_interval_ms < 100 or guard_interval_ms < 1000 then
        error("autosave guard intervals are below the safe minimum")
    end
    if type(env.FindFirstOf) ~= "function"
        or type(env.ExecuteInGameThreadWithDelay) ~= "function"
        or type(env.RegisterLoadMapPreHook) ~= "function"
        or type(env.RegisterLoadMapPostHook) ~= "function"
    then
        error("required UE4SS lifecycle functions are unavailable")
    end

    local state = {
        generation = 0,
        probe_sequence = 0,
        target_active = false,
        manager = nil,
        original = nil,
        owns_change = false,
        log_state = nil,
    }

    local function log(message)
        if type(env.print) == "function" then
            env.print("[ZSFNoZoeAutosaveGuard] " .. tostring(message) .. "\n")
        end
    end

    local function find_first(class_name)
        local ok, value = pcall(env.FindFirstOf, class_name)
        value = unwrap(value)
        if ok and is_valid(value) then
            return value
        end
        return nil
    end

    local function get_save_directory()
        local game_state = find_first("PalGameStateInGame")
        if game_state == nil then
            return nil
        end
        local ok, save_directory = call(
            game_state,
            "GetWorldSaveDirectoryName"
        )
        if not ok then
            return nil
        end
        return normalize_save_directory(save_directory)
    end

    local function read_flag(manager)
        if not is_valid(manager) then
            return nil
        end
        local ok, value = pcall(function()
            return manager.bIsForceDisableAutoSave
        end)
        value = unwrap(value)
        if ok and type(value) == "boolean" then
            return value
        end
        return nil
    end

    local function write_flag(manager, value)
        if not is_valid(manager) or type(value) ~= "boolean" then
            return false
        end
        local ok = pcall(function()
            manager.bIsForceDisableAutoSave = value
        end)
        return ok and read_flag(manager) == value
    end

    local function disable_autosave()
        local manager = find_first("PalSaveGameManager")
        if manager == nil then
            return false
        end
        local current = read_flag(manager)
        if current == nil then
            return false
        end

        state.manager = manager
        if state.original == nil then
            state.original = current
            state.owns_change = current == false
        end
        if current ~= true and not write_flag(manager, true) then
            if state.log_state ~= "disable_failed" then
                state.log_state = "disable_failed"
                log("AUTOSAVE_DISABLE_FAILED")
            end
            return false
        end
        if state.log_state ~= "disabled" then
            state.log_state = "disabled"
            log("AUTOSAVE_DISABLED save=" .. target)
        end
        return true
    end

    local function clear_ownership()
        state.target_active = false
        state.manager = nil
        state.original = nil
        state.owns_change = false
        state.log_state = nil
    end

    local function restore_autosave(reason)
        if state.original == nil then
            state.target_active = false
            return true
        end
        if state.owns_change then
            local manager = find_first("PalSaveGameManager") or state.manager
            if not is_valid(manager)
                or not write_flag(manager, state.original)
            then
                if state.log_state ~= "restore_failed" then
                    state.log_state = "restore_failed"
                    log("AUTOSAVE_RESTORE_FAILED")
                end
                return false
            end
            log("AUTOSAVE_RESTORED reason=" .. tostring(reason))
        end
        clear_ownership()
        return true
    end

    local schedule_probe
    local function probe(expected_generation, expected_sequence)
        if expected_generation ~= state.generation
            or expected_sequence ~= state.probe_sequence
        then
            return
        end

        local save_directory = get_save_directory()
        if save_directory == nil then
            -- Keep the flag through target-world teardown so the exit save is
            -- refused. A later map-post probe restores it after another save
            -- is positively identified.
            schedule_probe(retry_interval_ms)
            return
        end
        if save_directory ~= target then
            if not restore_autosave("different save") then
                schedule_probe(retry_interval_ms)
            end
            return
        end

        state.target_active = true
        if disable_autosave() then
            schedule_probe(guard_interval_ms)
        else
            schedule_probe(retry_interval_ms)
        end
    end

    schedule_probe = function(delay_ms)
        state.probe_sequence = state.probe_sequence + 1
        local expected_generation = state.generation
        local expected_sequence = state.probe_sequence
        env.ExecuteInGameThreadWithDelay(delay_ms, function()
            probe(expected_generation, expected_sequence)
        end)
    end

    local function on_load_map_pre()
        state.generation = state.generation + 1
        state.probe_sequence = state.probe_sequence + 1
        state.target_active = false
        -- Deliberately retain ownership here. Palworld performs the target
        -- world's exit save during teardown, before another save is known.
    end

    local function on_load_map_post()
        schedule_probe(500)
    end

    env.RegisterLoadMapPreHook(on_load_map_pre)
    env.RegisterLoadMapPostHook(on_load_map_post)
    schedule_probe(2000)
    log("LOADED target_save=" .. target)

    return {
        status = function()
            return {
                generation = state.generation,
                target_active = state.target_active,
                autosave_original = state.original,
                owns_change = state.owns_change,
                autosave_disabled = read_flag(state.manager) == true,
            }
        end,
    }
end

return Guard
