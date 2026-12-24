-- Doubles shared by the helicopter tests: the service with a small runtime, timers, hooks and
-- engine wrapper, and the kinds of game objects it handles.
local HelicopterService = require("zsf.helicopter.service")
local Result = require("zsf.result")

local function assert_equal(actual, expected, message)
    if actual ~= expected then
        error((message or "values differ") .. ": expected="
            .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assert_true(value, message)
    if value ~= true then
        error(message or "expected true")
    end
end

local function object(address)
    return {
        address = address,
        valid = true,
        GetAddress = function(self)
            return self.address
        end,
        IsValid = function(self)
            return self.valid
        end,
    }
end

-- What the game answers where it has no object to give: one at address 0, not nil.
local function nothing()
    local value = object(0)
    value.valid = false
    return value
end

local function weapon_object(address, weapon_type, generated_class_name)
    local value = object(address)
    local class = object(address .. "_class")
    class.GetFullName = function()
        return "BlueprintGeneratedClass /Game/Test."
            .. (generated_class_name or (address .. "_C"))
    end
    value.WeaponType = weapon_type
    value.GetClass = function()
        return class
    end
    value.GetFullName = function()
        return "PalWeaponBase /Game/Test." .. address
    end
    -- 실물 PalWeaponBase 는 항상 이 멤버를 가진다(값 nil = 미초기화가
    -- 0.8.20 크래시 게이트의 봉쇄 신호). 정착 완료 무기를 기본형으로.
    value.ownWeaponDynamicData = { RemainingBullets = 0 }
    return value
end

local function located_object(address, location)
    local value = object(address)
    value.location = location
    value.K2_GetActorLocation = function(self)
        return {
            X = self.location.X,
            Y = self.location.Y,
            Z = self.location.Z,
        }
    end
    return value
end

local function parameter(address, hp)
    local value = object(address)
    value.hp = hp
    value.IsImmortality = false
    value.AdditionalEnemyReceiveDamageRate = 1.0
    value.sp = 5000
    value.max_sp = 5000
    value.bIsInfinitySP = false
    value.IsSPOverheat = false
    value.IsOverrideTarget = false
    value.OverrideTargetLocation = { X = 0, Y = 0, Z = 0 }
    value.override_target_clear_calls = 0
    value.GetHP = function(self)
        return { Value = self.hp }
    end
    value.SetHP = function(self, fixed)
        self.hp = math.max(0, fixed.Value)
    end
    value.AddHP = function(self, fixed)
        self.hp = math.max(0, self.hp + fixed.Value)
    end
    value.GetSP = function(self)
        return { Value = self.sp }
    end
    value.GetMaxSP = function(self)
        return { Value = self.max_sp }
    end
    value.SetSP = function(self, fixed)
        self.sp = fixed.Value
    end
    value.ResetSP = function(self)
        self.sp = self.max_sp
    end
    value.SetIsOverrideTarget = function(self, enabled)
        self.IsOverrideTarget = enabled
        if enabled == false then
            self.override_target_clear_calls =
                self.override_target_clear_calls + 1
        end
    end
    value.GetOverrideTargetLocation_ConsiderRide = function(self)
        return {
            X = self.OverrideTargetLocation.X,
            Y = self.OverrideTargetLocation.Y,
            Z = self.OverrideTargetLocation.Z,
        }
    end
    value.SetOverrideTargetLocation = function(self, target_location)
        self.OverrideTargetLocation = {
            X = target_location.X,
            Y = target_location.Y,
            Z = target_location.Z,
        }
        self.override_target_location_set_calls =
            (self.override_target_location_set_calls or 0) + 1
    end
    return value
end

local function new_fixture()
    local root = {
        active = true,
        actor_generation = 1,
        deployment_serial = 1,
        performance_metrics_enabled = true,
        runtime_generation = 1,
        next_action_sequence = 0,
        zoe = { deployment_active = true },
    }
    function root:next_action_id()
        self.next_action_sequence = self.next_action_sequence + 1
        return self.next_action_sequence
    end
    function root:make_actor_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            actor_generation = self.actor_generation,
            deployment_serial = self.deployment_serial,
            action_id = action_id,
        }
    end
    function root:make_runtime_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            action_id = action_id,
        }
    end
    function root:validate_token()
        return Result.ok(true, "token_current", "test")
    end

    local actions = { entries = {}, loop_registrations = 0 }
    function actions:schedule(key, delay_ms, token, callback)
        self.entries[key] = {
            callback = callback,
            delay_ms = delay_ms,
            token = token,
        }
        return Result.ok(true, "scheduled", key)
    end
    function actions:schedule_unique(key, delay_ms, token, callback)
        if self.entries[key] ~= nil then
            return Result.ok(false, "already_scheduled", key)
        end
        return self:schedule(key, delay_ms, token, callback)
    end
    function actions:schedule_loop(key, delay_ms, token, callback)
        if self.entries[key] ~= nil then
            return Result.ok(false, "already_scheduled", key)
        end
        self.loop_registrations = self.loop_registrations + 1
        self.entries[key] = {
            callback = callback,
            delay_ms = delay_ms,
            looping = true,
            token = token,
        }
        return Result.ok(true, "loop_scheduled", key)
    end
    function actions:cancel(key)
        local present = self.entries[key] ~= nil
        self.entries[key] = nil
        return Result.ok(present, "cancelled", key)
    end

    local ue = {
        api = {},
        input_subsystem = object("input_subsystem"),
    }
    function ue:is_valid(value)
        if value ~= nil and value.valid ~= false then
            return Result.ok(true, "valid", "test")
        end
        return Result.err("invalid", "invalid", "test")
    end
    function ue:address(value)
        if value == nil then
            return Result.err("missing", "missing", "test")
        end
        return Result.ok(value.address, "address", "test")
    end
    function ue:fname(value)
        return Result.ok(value, "fname", "test")
    end
    function ue:find_first(class_name)
        return Result.ok(self.input_subsystem, class_name, "test")
    end
    function ue:find_all(class_name)
        return Result.ok({}, class_name, "test")
    end
    function ue:static_find(path)
        return Result.err("missing", path, "test")
    end
    function ue:load_asset(path)
        return Result.ok(true, path, "test")
    end
    function ue:load_packaged_object(path, asset_name)
        return Result.err("missing", path .. "." .. asset_name, "test")
    end
    function ue:method(value, method_name, validator, ...)
        local method = value and value[method_name]
        if type(method) ~= "function" then
            return Result.err("missing", method_name, "test")
        end
        local ok, returned = pcall(method, value, ...)
        if not ok then
            return Result.err("call_failed", returned, "test")
        end
        if validator ~= nil and validator(returned) ~= true then
            return Result.err("verification_failed", method_name, "test")
        end
        return Result.ok(returned, method_name, "test")
    end
    function ue:method_object(value, method_name, ...)
        local called = self:method(value, method_name, nil, ...)
        if not called.ok or not self:is_valid(called.value).ok then
            return Result.err("nil", method_name, "test")
        end
        return called
    end
    function ue:member(value, member_name)
        if value == nil or value[member_name] == nil then
            return Result.err("missing", member_name, "test")
        end
        return Result.ok(value[member_name], member_name, "test")
    end
    function ue:text(value)
        return Result.ok(tostring(value), "text", "test")
    end
    function ue:describe_object(value)
        return {
            address = value and tostring(value.address) or "unavailable",
            class = value and (value.class or "unavailable") or "unavailable",
            full_name = value
                and (value.full_name or tostring(value.address)) or "unavailable",
        }
    end

    local logger = {
        emit = function() end,
        result = function() end,
    }
    local hooks = { entries = {} }
    function hooks:register_hook(key, path, before, after)
        if self.entries[key] ~= nil then
            return Result.err("duplicate_registration", key, "test_hook")
        end
        self.entries[key] = {
            path = path,
            before = before,
            after = after,
        }
        return Result.ok(
            { before_id = before and key .. "_before" or nil,
                after_id = after and key .. "_after" or nil },
            "registered",
            "test_hook"
        )
    end
    function hooks:unregister(key)
        local present = self.entries[key] ~= nil
        self.entries[key] = nil
        return Result.ok(present, present and "removed" or "not_registered",
            "test_hook")
    end
    local service = HelicopterService.new(root, ue, logger, hooks, actions)
    -- Most service tests exercise Ride ownership independently of runtime
    -- stock-class loading. Dedicated tests below call the class method
    -- directly and prove the transient rapid-fire component end to end.
    service.ensure_mounted_machinegun_component = function()
        return true, "machinegun_component_test_ready"
    end
    return service, root, actions, ue, hooks
end

-- The helicopter actor of the running session. It keeps a list of what was done to it, and
-- nothing may touch it any more once it has been destroyed.
local function proxy_object(service, address)
    local actor = object(address)
    actor.calls = {}
    actor.SessionToken = address .. "_session"
    for name, method in pairs({
        hidden = "SetActorHiddenInGame",
        collision = "SetActorEnableCollision",
        tick = "SetActorTickEnabled",
        detach = "K2_DetachFromActor",
        destroy = "K2_DestroyActor",
    }) do
        actor[method] = function(self)
            assert(self.valid, method .. " on a helicopter that is already destroyed")
            self.calls[#self.calls + 1] = name
            self.valid = name ~= "destroy"
        end
    end
    service.controller_actor = actor
    service.helicopter_actor = actor
    service.session_token = actor.SessionToken
    return actor
end

return {
    assert_equal = assert_equal,
    assert_true = assert_true,
    located_object = located_object,
    new_fixture = new_fixture,
    nothing = nothing,
    object = object,
    parameter = parameter,
    proxy_object = proxy_object,
    weapon_object = weapon_object,
}
