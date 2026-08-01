local MockUE4SS = {}

local function object(fields)
    local value = fields or {}
    value.valid = true
    function value:IsValid()
        return self.valid == true
    end
    return value
end

local function typed_object(full_name, class_name, fields)
    local value = object(fields)
    local class = object()
    function class:GetFullName()
        return class_name
    end
    function value:GetFullName()
        return full_name
    end
    function value:GetClass()
        return class
    end
    return value
end

local function ufunction_proxy(callback)
    local proxy = object()
    function proxy:type()
        return "UFunction"
    end
    return setmetatable(proxy, {
        __call = function(_, ...)
            return callback(...)
        end,
    })
end

function MockUE4SS.new(options)
    local settings = options or {}
    local state = {
        commands = {},
        delayed = {},
        hooks = {},
        next_handle = 100,
        active_flag = settings.active_flag,
        active_flag_calls = 0,
        actor_available = settings.actor_available ~= false,
        world_ready = settings.world_ready ~= false,
    }
    if state.active_flag == nil then
        state.active_flag = settings.deployed ~= false
    end

    local holder_class = object({ address = 7001 })
    function holder_class:GetAddress()
        return self.address
    end

    local character_id = object()
    function character_id:ToString()
        return settings.character_id or "GrassBoss"
    end

    local active_flag_member = settings.active_flag_member or "function"
    local function make_actor(address)
        local actor = typed_object(
            "BP_NPC_GrassBoss_C /Mock/Zoe_" .. tostring(address),
            "BlueprintGeneratedClass /Mock/BP_NPC_GrassBoss_C",
            { address = address }
        )
        function actor:GetAddress()
            return self.address
        end

        local function read_active_flag()
            state.active_flag_calls = state.active_flag_calls + 1
            if active_flag_member == "throws" then
                error("mock GetActiveActorFlag dispatch failure")
            elseif active_flag_member == "nil_return" then
                return nil
            elseif active_flag_member == "nonboolean" then
                return "active"
            end
            return state.active_flag
        end

        if active_flag_member == "function"
            or active_flag_member == "throws"
            or active_flag_member == "nil_return"
            or active_flag_member == "nonboolean"
        then
            function actor:GetActiveActorFlag()
                return read_active_flag()
            end
        elseif active_flag_member == "callable_table" then
            actor.GetActiveActorFlag = ufunction_proxy(function()
                return read_active_flag()
            end)
        elseif active_flag_member == "noncallable" then
            actor.GetActiveActorFlag = {}
        elseif active_flag_member ~= "missing" then
            error("unsupported mock active_flag_member: " .. active_flag_member)
        end
        return actor
    end
    local actor = make_actor(settings.actor_address or 9001)

    local parameter = object()
    function parameter:GetCharacterID()
        return character_id
    end

    local handle = object({ address = 8001 })
    function handle:GetAddress()
        return self.address
    end
    function handle:TryGetIndividualParameter()
        return parameter
    end
    function handle:TryGetIndividualActor()
        if state.actor_available == false then
            return nil
        end
        return state.objects.actor
    end

    local holder = object()
    function holder:GetOtomoIndividualHandle(slot_index)
        if slot_index == 0 and settings.party_zoe ~= false then
            return handle
        end
        return nil
    end

    local controller = typed_object(
        "PalPlayerController /Mock/PlayerController",
        "Class /Script/Pal.PalPlayerController",
        { address = 6001 }
    )
    function controller:GetAddress()
        return self.address
    end
    function controller:GetComponentByClass(class_value)
        if class_value == holder_class then
            return holder
        end
        return nil
    end

    local invalid_controller = typed_object(
        "PalPlayerController /Mock/InvalidController",
        "Class /Script/Pal.PalPlayerController",
        { address = 6002 }
    )
    invalid_controller.valid = false

    local trainer = typed_object(
        "PalPlayerCharacter /Mock/PlayerCharacter",
        "Class /Script/Pal.PalPlayerCharacter",
        { address = 5001 }
    )
    function trainer:GetAddress()
        return self.address
    end

    local controller_member = settings.controller_member or "function"
    local controller_return = controller
    if controller_member == "nil_return" then
        controller_return = nil
    elseif controller_member == "invalid_return" then
        controller_return = invalid_controller
    end
    state.controller_return = controller_return
    if controller_member == "function"
        or controller_member == "nil_return"
        or controller_member == "invalid_return"
    then
        function trainer:GetController()
            return state.controller_return
        end
    elseif controller_member == "callable_table" then
        trainer.GetController = ufunction_proxy(function()
            return state.controller_return
        end)
    elseif controller_member == "noncallable" then
        trainer.GetController = {}
    elseif controller_member ~= "missing" then
        error("unsupported mock controller_member: " .. controller_member)
    end

    state.objects = {
        actor = actor,
        controller = controller,
        handle = handle,
        holder = holder,
        invalid_controller = invalid_controller,
        trainer = trainer,
    }

    function state:set_active_flag(value)
        self.active_flag = value
    end

    function state:set_actor_available(value)
        self.actor_available = value == true
    end

    function state:set_controller_valid(value)
        if value == true then
            self.controller_return = self.objects.controller
        else
            self.controller_return = self.objects.invalid_controller
        end
    end

    function state:replace_actor(address)
        local replacement = make_actor(address)
        self.objects.actor = replacement
        return replacement
    end

    local api = {}
    function api.ExecuteInGameThreadWithDelay(delay_ms, callback)
        state.next_handle = state.next_handle + 1
        local action_handle = state.next_handle
        state.delayed[action_handle] = {
            callback = callback,
            delay_ms = delay_ms,
        }
        return action_handle
    end
    function api.CancelDelayedAction(action_handle)
        state.delayed[action_handle] = nil
        return true
    end
    function api.FindFirstOf(class_name)
        if state.world_ready and class_name == "PalPlayerCharacter" then
            return trainer
        end
        return nil
    end
    function api.StaticFindObject(path)
        if path:find("BP_OtomoPalHolderComponent", 1, true) then
            return holder_class
        end
        return nil
    end
    function api.RegisterHook(path, before, after)
        state.next_handle = state.next_handle + 1
        local before_id = state.next_handle
        state.next_handle = state.next_handle + 1
        local after_id = state.next_handle
        state.hooks[path] = {
            after = after,
            after_id = after_id,
            before = before,
            before_id = before_id,
        }
        return before_id, after_id
    end
    function api.UnregisterHook(path)
        state.hooks[path] = nil
        return true
    end
    function api.RegisterConsoleCommandHandler(name, handler)
        if state.commands[name] ~= nil then
            return false
        end
        state.commands[name] = handler
        return true
    end
    function api.UnregisterConsoleCommandHandler(name)
        state.commands[name] = nil
        return true
    end

    function state:count(table_value)
        local total = 0
        for _ in pairs(table_value) do
            total = total + 1
        end
        return total
    end

    function state:current_action()
        for action_handle, action in pairs(self.delayed) do
            return action_handle, action
        end
        return nil, nil
    end

    function state:invoke(action_handle)
        local action = self.delayed[action_handle]
        assert(action ~= nil, "mock action is not registered")
        self.delayed[action_handle] = nil
        return action.callback()
    end

    return api, state
end

return MockUE4SS
