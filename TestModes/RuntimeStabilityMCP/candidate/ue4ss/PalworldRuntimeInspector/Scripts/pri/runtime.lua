local Inspector = require("pri.inspector")
local Protocol = require("pri.protocol")
local UE = require("pri.ue")

local Runtime = {}
Runtime.__index = Runtime

local HOOKS = {
    action_start = "/Script/Pal.PalShooterComponent:OnStartOwnerAction",
    action_finish = "/Script/AIModule.PawnAction:Finish",
    reload_requested = "/Script/Pal.PalShooterComponent:ReloadWeapon",
    reload_animation_end = "/Script/Pal.PalShooterComponent:OnEndReloadAnimation",
}

local function scalar(value)
    local kind = type(value)
    return kind == "string" or kind == "number" or kind == "boolean"
end

local function set_if_scalar(fields, key, value)
    if scalar(value) then
        fields[key] = value
    end
end

local function addresses_equal(left, right)
    return left ~= nil and right ~= nil and tostring(left) == tostring(right)
end

function Runtime.new(config)
    math.randomseed(os.time())
    local session_id = tostring(os.time()) .. "-"
        .. tostring(math.random(100000, 999999))
    local self = setmetatable({
        config = config,
        session_id = session_id,
        request_busy = false,
        response_directory = config.ipc_root .. "/responses",
        events_directory = config.ipc_root .. "/events",
        request_path = config.ipc_root .. "/request.rtm",
        heartbeat_path = config.ipc_root .. "/heartbeat.rtm",
        event_sequence = 0,
        sample_sequence = 0,
        last_sample = nil,
        hook_handles = {},
        hook_errors = {},
        last_event_sequence_by_signature = {},
        processed_calls = {},
        processed_call_order = {},
    }, Runtime)
    Protocol.ensure_directory(config.ipc_root)
    Protocol.ensure_directory(self.response_directory)
    Protocol.ensure_directory(self.events_directory)
    return self
end

function Runtime:write_heartbeat()
    local hook_count = 0
    for _ in pairs(self.hook_handles) do
        hook_count = hook_count + 1
    end
    local fields = {
        protocol_version = self.config.protocol_version,
        adapter_version = self.config.adapter_version,
        session_id = self.session_id,
        status = "online",
        timestamp_unix = os.time(),
        request_busy = self.request_busy,
        ["capabilities.game_thread_dispatch"] =
            type(ExecuteInGameThreadWithDelay) == "function",
        ["capabilities.hooks"] = type(RegisterHook) == "function",
        ["capabilities.object_lookup"] = type(FindFirstOf) == "function"
            and type(StaticFindObject) == "function",
        ["hooks.installed_count"] = hook_count,
        ["hooks.expected_count"] =
            self.config.enable_action_finish_hook == false and 3 or 4,
        ["sampling.sequence"] = self.sample_sequence,
    }
    if self.last_sample ~= nil then
        fields["sampling.character_present"] =
            self.last_sample.actor_address ~= nil
        set_if_scalar(
            fields,
            "sampling.character_address",
            self.last_sample.actor_address
        )
        set_if_scalar(fields, "sampling.shooter_address", self.last_sample.shooter_address)
        set_if_scalar(fields, "sampling.current_action.address", self.last_sample.current_action_address)
        set_if_scalar(fields, "sampling.current_action.full_name", self.last_sample.current_action_full_name)
        set_if_scalar(fields, "sampling.current_action.class", self.last_sample.current_action_class)
        set_if_scalar(fields, "sampling.top_action.address", self.last_sample.top_action_address)
        set_if_scalar(fields, "sampling.top_action.full_name", self.last_sample.top_action_full_name)
        set_if_scalar(fields, "sampling.top_action.class", self.last_sample.top_action_class)
        set_if_scalar(fields, "sampling.weapon.address", self.last_sample.weapon_address)
        set_if_scalar(fields, "sampling.weapon.full_name", self.last_sample.weapon_full_name)
        set_if_scalar(fields, "sampling.weapon.class", self.last_sample.weapon_class)
        set_if_scalar(fields, "sampling.remaining_bullets.available", self.last_sample.ammo_available)
        set_if_scalar(fields, "sampling.remaining_bullets.value", self.last_sample.remaining_bullets)
        set_if_scalar(fields, "sampling.is_shooting.available", self.last_sample.shooting_available)
        set_if_scalar(fields, "sampling.is_shooting.value", self.last_sample.shooting)
        set_if_scalar(fields, "sampling.is_reloading.available", self.last_sample.reloading_available)
        set_if_scalar(fields, "sampling.is_reloading.value", self.last_sample.reloading)
        set_if_scalar(fields, "sampling.trigger.request_pull", self.last_sample.request_pull_trigger)
        set_if_scalar(fields, "sampling.trigger.hold", self.last_sample.hold_trigger)
        set_if_scalar(fields, "sampling.trigger.shooting_hold", self.last_sample.shooting_hold_trigger)
    end
    Protocol.write_atomic(
        self.heartbeat_path,
        fields,
        self.session_id .. "-heartbeat"
    )
end

function Runtime:take_request()
    if self.request_busy then
        return nil
    end
    local request, read_error = Protocol.read_file(self.request_path)
    if request == nil then
        if read_error ~= "file unavailable" then
            print("[PalworldRuntimeInspector] request parse failed: "
                .. tostring(read_error))
            os.remove(self.request_path)
        end
        return nil
    end
    os.remove(self.request_path)
    self.request_busy = true
    return request
end

function Runtime:finish_request()
    self.request_busy = false
end

function Runtime:write_response(request, fields)
    local request_id = Protocol.sanitize_filename(request.request_id)
    if request_id == nil then
        print("[PalworldRuntimeInspector] refusing unsafe request id")
        return false
    end
    fields.request_id = request_id
    fields.protocol_version = self.config.protocol_version
    fields.adapter_session_id = self.session_id
    fields.timestamp_unix = os.time()
    local path = self.response_directory .. "/" .. request_id .. ".rtm"
    local wrote, write_error = Protocol.write_atomic(path, fields, request_id)
    if not wrote then
        print("[PalworldRuntimeInspector] response write failed: "
            .. tostring(write_error))
    end
    return wrote
end

function Runtime:fail_schedule(request, message)
    self:write_response(request, {
        success = false,
        operation = tostring(request.operation or "unknown"),
        request_accepted = true,
        game_thread_dispatch = false,
        ["error.code"] = "game_thread_schedule_failed",
        ["error.message"] = tostring(message),
    })
    self:finish_request()
end

function Runtime:remember_call(idempotency_key, response)
    if self.processed_calls[idempotency_key] == nil then
        self.processed_call_order[#self.processed_call_order + 1] =
            idempotency_key
    end
    self.processed_calls[idempotency_key] = Protocol.copy(response)
    while #self.processed_call_order > 256 do
        local expired = table.remove(self.processed_call_order, 1)
        self.processed_calls[expired] = nil
    end
end

function Runtime:process_request(request)
    local response = nil
    local ok, processing_error = pcall(function()
        if request.protocol_version ~= self.config.protocol_version then
            response = {
                success = false,
                operation = tostring(request.operation or "unknown"),
                ["error.code"] = "protocol_version_mismatch",
                ["error.message"] = "Runtime protocol version does not match",
            }
            return
        end
        if Protocol.sanitize_filename(request.request_id) == nil then
            response = {
                success = false,
                operation = tostring(request.operation or "unknown"),
                ["error.code"] = "invalid_request_id",
                ["error.message"] = "request_id is not filename-safe",
            }
            return
        end

        local operation = request.operation
        local character_id = request.character_id or self.config.character_id
        if operation == "get_world_state" then
            response = Inspector.inspect_world()
        elseif operation == "inspect_glider" then
            response = Inspector.inspect_glider()
        elseif operation == "inspect_owned_roster" then
            response = Inspector.inspect_owned_roster(request.roster_offset, request.roster_limit)
        elseif operation == "inspect_actor" then
            response = Inspector.inspect_actor(
                tostring(request.actor_class or ""),
                tostring(request.property_names or "")
            )
        elseif operation == "inspect_character" then
            response = Inspector.inspect(character_id)
        elseif operation == "call_method" then
            local idempotency_key = request.idempotency_key
            if type(idempotency_key) ~= "string"
                or string.match(idempotency_key, "^[A-Za-z0-9_.:-]+$") == nil
                or #idempotency_key > 128
            then
                response = {
                    success = false,
                    operation = operation,
                    character_id = character_id,
                    ["error.code"] = "invalid_idempotency_key",
                    ["error.message"] = "A safe idempotency key is required",
                }
                return
            end

            local cached = self.processed_calls[idempotency_key]
            if cached ~= nil then
                response = Protocol.copy(cached)
                response["call.deduplicated"] = true
                response["call.invocation_performed_this_request"] = false
                response["call.original_request_id"] = cached.request_id
                return
            end

            response = Inspector.call_method(
                character_id,
                tostring(request.method or ""),
                tostring(request.target_selector or "current_action_target")
            )
            response["call.deduplicated"] = false
            response["call.invocation_performed_this_request"] =
                response["call.invocation_attempted"] == true
            response.idempotency_key = idempotency_key
            if response["call.invocation_attempted"] == true then
                response.request_id = request.request_id
                self:remember_call(idempotency_key, response)
            end
        else
            response = {
                success = false,
                operation = tostring(operation or "unknown"),
                ["error.code"] = "unsupported_runtime_operation",
                ["error.message"] = "UE4SS adapter supports get_world_state, inspect_actor, inspect_character, and call_method",
            }
        end
    end)

    if not ok then
        response = {
            success = false,
            operation = tostring(request.operation or "unknown"),
            ["error.code"] = "runtime_adapter_exception",
            ["error.message"] = tostring(processing_error),
        }
    end
    response.request_accepted = true
    response.game_thread_dispatch = true
    self:write_response(request, response)
    self:finish_request()
end

function Runtime:emit_event(event_type, source, extra)
    self.event_sequence = self.event_sequence + 1
    local fields = {
        protocol_version = self.config.protocol_version,
        adapter_version = self.config.adapter_version,
        session_id = self.session_id,
        event_id = self.session_id .. ":" .. tostring(self.event_sequence),
        event_type = event_type,
        source = source,
        character_id = self.config.character_id,
        sequence = self.event_sequence,
        sample_sequence = self.sample_sequence,
        timestamp_unix = os.time(),
    }
    for key, value in pairs(extra or {}) do
        if scalar(value) then
            fields[key] = value
        end
    end
    local name = self.session_id .. "_"
        .. string.format("%012d", self.event_sequence) .. ".rtm"
    local wrote, write_error = Protocol.write_atomic(
        self.events_directory .. "/" .. name,
        fields,
        tostring(self.event_sequence)
    )
    if not wrote then
        print("[PalworldRuntimeInspector] event write failed: "
            .. tostring(write_error))
    end
end

function Runtime:emit_deduplicated(event_type, source, signature_value, extra)
    local signature = event_type .. ":" .. tostring(signature_value or "none")
    local previous = self.last_event_sequence_by_signature[signature]
    if previous ~= nil and self.sample_sequence - previous <= 2 then
        return
    end
    self.last_event_sequence_by_signature[signature] = self.sample_sequence
    self:emit_event(event_type, source, extra)
end

function Runtime:sample()
    self.sample_sequence = self.sample_sequence + 1
    local fields = Inspector.inspect(self.config.character_id)
    if fields.success ~= true then
        self.last_sample = nil
        return
    end

    local sample = {
        actor_address = fields["character.actor.address"],
        shooter_address = fields["shooter.component.address"],
        current_action_address = fields["ai.current_action.address"],
        current_action_full_name = fields["ai.current_action.full_name"],
        current_action_class = fields["ai.current_action.class"],
        top_action_address = fields["ai.top_parent_action.address"],
        top_action_full_name = fields["ai.top_parent_action.full_name"],
        top_action_class = fields["ai.top_parent_action.class"],
        weapon_address = fields["shooter.weapon.address"],
        weapon_full_name = fields["shooter.weapon.full_name"],
        weapon_class = fields["shooter.weapon.class"],
        ammo_available = fields["shooter.remaining_bullets.available"] == true,
        remaining_bullets = fields["shooter.remaining_bullets.value"],
        shooting_available = fields["shooter.is_shooting.available"] == true,
        shooting = fields["shooter.is_shooting.value"],
        reloading_available = fields["shooter.is_reloading.available"] == true,
        reloading = fields["shooter.is_reloading.value"],
        request_pull_trigger = fields["shooter.trigger.request_pull.value"],
        hold_trigger = fields["shooter.trigger.hold.value"],
        shooting_hold_trigger = fields["shooter.trigger.shooting_hold.value"],
    }
    local previous = self.last_sample
    self.last_sample = sample
    if previous == nil or not addresses_equal(
        previous.actor_address,
        sample.actor_address
    ) then
        return
    end

    local function action_transition(
        scope,
        previous_address,
        current_address,
        previous_full_name,
        current_full_name,
        previous_class,
        current_class
    )
        if previous_address == current_address then
            return
        end
        if previous_address ~= nil then
            local ended = {
                action_scope = scope,
                action_address = previous_address,
                next_action_address = current_address or "none",
            }
            set_if_scalar(ended, "action_full_name", previous_full_name)
            set_if_scalar(ended, "action_class", previous_class)
            self:emit_deduplicated(
                "action_ended",
                "state_transition_sampler",
                previous_address,
                ended
            )
        end
        if current_address ~= nil then
            local started = {
                action_scope = scope,
                action_address = current_address,
                previous_action_address = previous_address or "none",
            }
            set_if_scalar(started, "action_full_name", current_full_name)
            set_if_scalar(started, "action_class", current_class)
            self:emit_deduplicated(
                "action_started",
                "state_transition_sampler",
                current_address,
                started
            )
        end
    end

    action_transition(
        "current",
        previous.current_action_address,
        sample.current_action_address,
        previous.current_action_full_name,
        sample.current_action_full_name,
        previous.current_action_class,
        sample.current_action_class
    )
    action_transition(
        "top_parent",
        previous.top_action_address,
        sample.top_action_address,
        previous.top_action_full_name,
        sample.top_action_full_name,
        previous.top_action_class,
        sample.top_action_class
    )

    if previous.reloading_available and sample.reloading_available
        and previous.reloading ~= sample.reloading
    then
        if sample.reloading == true then
            self:emit_deduplicated(
                "reload_started",
                "IsReloading_transition",
                sample.shooter_address,
                { shooter_address = sample.shooter_address }
            )
        elseif previous.reloading == true and sample.reloading == false then
            self:emit_deduplicated(
                "reload_completed",
                "IsReloading_transition",
                sample.shooter_address,
                { shooter_address = sample.shooter_address }
            )
        end
    end
end

function Runtime:is_selected_shooter(parameter)
    local object = UE.unwrap(parameter)
    if object == nil or self.last_sample == nil then
        return nil
    end
    local address = UE.address(object)
    if not addresses_equal(address, self.last_sample.shooter_address) then
        return nil
    end
    return object
end

function Runtime:install_hook(key, path, before, after)
    if self.hook_handles[key] ~= nil then
        return true
    end
    if type(RegisterHook) ~= "function" then
        self.hook_errors[key] = "RegisterHook is unavailable"
        return false
    end

    local pre_callback = before or function() return nil end
    local ok, before_id, after_id = pcall(
        RegisterHook,
        path,
        pre_callback,
        after
    )
    if not ok or (before_id == nil and after_id == nil) then
        self.hook_errors[key] = tostring(before_id or "hook returned no handles")
        return false
    end
    self.hook_handles[key] = {
        before_id = before_id,
        after_id = after_id,
        path = path,
    }
    self.hook_errors[key] = nil
    print("[PalworldRuntimeInspector] hook installed: " .. key)
    return true
end

function Runtime:ensure_hooks()
    self:install_hook(
        "action_start",
        HOOKS.action_start,
        function(shooter_parameter, action_parameter)
            local shooter = self:is_selected_shooter(shooter_parameter)
            if shooter == nil then return nil end
            local action = UE.unwrap(action_parameter)
            local action_address = UE.address(action)
            local action_description = UE.describe(action)
            local extra = {
                action_scope = "owner_action",
                action_address = action_address or "unavailable",
                shooter_address = UE.address(shooter) or "unavailable",
            }
            set_if_scalar(extra, "action_full_name", action_description.full_name)
            set_if_scalar(extra, "action_class", action_description.class)
            self:emit_deduplicated(
                "action_started",
                "OnStartOwnerAction_hook",
                action_address,
                extra
            )
            return nil
        end,
        nil
    )
    if self.config.enable_action_finish_hook ~= false then
        self:install_hook(
            "action_finish",
            HOOKS.action_finish,
            function(action_parameter)
                local action = UE.unwrap(action_parameter)
                local action_address = UE.address(action)
                if action_address == nil or self.last_sample == nil then
                    return nil
                end
                local scope = nil
                if addresses_equal(
                    action_address,
                    self.last_sample.current_action_address
                ) then
                    scope = "current"
                elseif addresses_equal(
                    action_address,
                    self.last_sample.top_action_address
                ) then
                    scope = "top_parent"
                end
                if scope ~= nil then
                    local action_description = UE.describe(action)
                    local extra = {
                        action_scope = scope,
                        action_address = action_address,
                    }
                    set_if_scalar(
                        extra,
                        "action_full_name",
                        action_description.full_name
                    )
                    set_if_scalar(
                        extra,
                        "action_class",
                        action_description.class
                    )
                    self:emit_deduplicated(
                        "action_ended",
                        "PawnAction.Finish_hook",
                        action_address,
                        extra
                    )
                end
                return nil
            end,
            nil
        )
    end
    self:install_hook(
        "reload_requested",
        HOOKS.reload_requested,
        function(shooter_parameter)
            local shooter = self:is_selected_shooter(shooter_parameter)
            if shooter == nil then return nil end
            local address = UE.address(shooter)
            self:emit_deduplicated(
                "reload_requested",
                "ReloadWeapon_hook",
                address,
                { shooter_address = address or "unavailable" }
            )
            return nil
        end,
        nil
    )
    self:install_hook(
        "reload_animation_end",
        HOOKS.reload_animation_end,
        function(shooter_parameter)
            local shooter = self:is_selected_shooter(shooter_parameter)
            if shooter == nil then return nil end
            local address = UE.address(shooter)
            self:emit_deduplicated(
                "reload_animation_ended",
                "OnEndReloadAnimation_hook",
                address,
                { shooter_address = address or "unavailable" }
            )
            return nil
        end,
        nil
    )
end

return Runtime
