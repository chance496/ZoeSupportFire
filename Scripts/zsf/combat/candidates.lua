local Result = require("zsf.result")

local Candidates = {}
Candidates.__index = Candidates

local ZOE_CHARACTER_ID = "GrassBoss"

Candidates.ROUTE_STATUSES = {
    VALID_TARGET = "VALID_TARGET",
    NO_TARGET = "NO_TARGET",
    UNSTABLE_REFERENCE = "UNSTABLE_REFERENCE",
    DISPATCH_ERROR = "DISPATCH_ERROR",
}

Candidates.SOURCE_PRIORITY = {
    "trainer",
    "active_party_pal",
    "zoe_native_action",
}

Candidates.ROUTE_PRIORITY = {
    "otomo_default.FindTrainerBattleEnemy",
    "otomo_controller.AttackForEnemy",
    "npc_otomo.FindTrainerKillEnemy",
    "current_action.TargetActor",
    "current_action.CombatModule.GetTargetActor",
    "current_action.FindTrainerKillEnemy",
    "top_action.TargetActor",
    "top_action.CombatModule.GetTargetActor",
    "top_action.FindTrainerKillEnemy",
    "controller.R1AttackTarget",
}

local SOURCE_RANK = {}
for index, source in ipairs(Candidates.SOURCE_PRIORITY) do
    SOURCE_RANK[source] = index
end

local ROUTE_RANK = {}
for index, route in ipairs(Candidates.ROUTE_PRIORITY) do
    ROUTE_RANK[route] = index
end

local function non_nil(value)
    return value ~= nil, "expected a value"
end

local function exact_boolean(value)
    return type(value) == "boolean", "expected an exact boolean"
end

local function qualified(source, route)
    return tostring(source) .. "/" .. tostring(route)
end

local function channel_key(source, route)
    return tostring(source) .. "|" .. tostring(route)
end

local function priority_key(source, route)
    return (SOURCE_RANK[source] or 999) * 1000
        + (ROUTE_RANK[route] or 999)
end

local function stable_address(value)
    if value == nil then
        return nil
    end
    local text = tostring(value)
    local lowered = text:lower()
    if text == "" or lowered == "0" or lowered == "none"
        or lowered == "nil" or lowered == "unknown"
        or lowered == "unavailable"
    then
        return nil
    end
    return text
end

local function route_record(source, route, status, fields)
    local details = fields or {}
    return {
        channel = channel_key(source, route),
        error_code = details.error_code or "none",
        route = route,
        source = source,
        status = status,
        target = details.target,
        target_address = details.target_address,
        target_class = details.target_class or "unavailable",
        value_lua_type = details.value_lua_type or "nil",
    }
end

function Candidates.new(ue, describe_targets)
    return setmetatable({
        describe_targets = describe_targets ~= false,
        ue = ue,
    }, Candidates)
end

function Candidates:object_from_result(result)
    if type(result) ~= "table" or result.ok ~= true
        or result.value == nil
    then
        return nil
    end
    local candidate = result.value
    for _ = 0, 3 do
        local valid = self.ue:is_valid(candidate)
        if valid.ok then
            return candidate
        end
        local unwrapped = self.ue:unwrap_once(candidate)
        if not unwrapped.ok or unwrapped.value == candidate then
            return nil
        end
        candidate = unwrapped.value
    end
    return nil
end

function Candidates:resolve_target(value)
    local function validate(candidate)
        if candidate == nil then
            return nil, nil, "object_missing"
        end
        local valid = self.ue:is_valid(candidate)
        if not valid.ok then
            return nil, nil, valid.code or "object_invalid"
        end
        local first = self.ue:address(candidate)
        if not first.ok then
            return nil, nil, first.code or "address_unavailable"
        end
        local first_address = stable_address(first.value)
        if first_address == nil then
            return nil, nil, "address_invalid"
        end
        local second = self.ue:address(candidate)
        if not second.ok then
            return nil, nil, second.code or "address_unavailable"
        end
        local second_address = stable_address(second.value)
        if second_address == nil or second_address ~= first_address then
            return nil, nil, "address_changed"
        end
        return candidate, first_address, nil
    end

    local candidate = value
    local error_code = "unstable_reference"
    for _ = 0, 3 do
        local target, address, current_error = validate(candidate)
        if target ~= nil then
            return target, address, nil
        end
        error_code = current_error or error_code
        local unwrapped = self.ue:unwrap_once(candidate)
        if not unwrapped.ok or unwrapped.value == candidate then
            break
        end
        candidate = unwrapped.value
    end
    return nil, nil, error_code or "unstable_reference"
end

function Candidates:observe_route(source, route, dispatched)
    if type(dispatched) ~= "table" or dispatched.ok ~= true then
        return route_record(
            source,
            route,
            Candidates.ROUTE_STATUSES.DISPATCH_ERROR,
            {
                error_code = dispatched and dispatched.code
                    or "missing_result",
                value_lua_type = dispatched and type(dispatched.value)
                    or "nil",
            }
        )
    end
    if dispatched.value == nil then
        return route_record(
            source,
            route,
            Candidates.ROUTE_STATUSES.NO_TARGET,
            { value_lua_type = "nil" }
        )
    end

    local target, address, error_code = self:resolve_target(dispatched.value)
    if target == nil then
        return route_record(
            source,
            route,
            Candidates.ROUTE_STATUSES.UNSTABLE_REFERENCE,
            {
                error_code = error_code,
                value_lua_type = type(dispatched.value),
            }
        )
    end
    local target_class = "unavailable"
    if self.describe_targets == true then
        target_class = self.ue:describe_object(target).class
    end
    return route_record(
        source,
        route,
        Candidates.ROUTE_STATUSES.VALID_TARGET,
        {
            error_code = "none",
            target = target,
            target_address = address,
            target_class = target_class,
            value_lua_type = type(dispatched.value),
        }
    )
end

function Candidates:add_observation(route_observations, candidates_by_address, record)
    route_observations[#route_observations + 1] = record
    if record.status ~= Candidates.ROUTE_STATUSES.VALID_TARGET then
        return
    end

    local address = record.target_address
    local observed_source = qualified(record.source, record.route)
    local candidate = candidates_by_address[address]
    if candidate == nil then
        candidate = {
            all_sources = {},
            canonical_route = record.route,
            canonical_source = record.source,
            route = record.route,
            source = record.source,
            target = record.target,
            target_address = address,
            target_class = record.target_class,
        }
        candidates_by_address[address] = candidate
    end
    candidate.all_sources[#candidate.all_sources + 1] = observed_source
end

function Candidates:add_action_statuses(
    route_observations,
    candidates_by_address,
    source,
    action_route,
    status,
    error_code
)
    for _, suffix in ipairs({
        "TargetActor",
        "CombatModule.GetTargetActor",
        "FindTrainerKillEnemy",
    }) do
        self:add_observation(
            route_observations,
            candidates_by_address,
            route_record(source, action_route .. "." .. suffix, status, {
                error_code = error_code,
            })
        )
    end
end

function Candidates:read_action_routes(
    route_observations,
    candidates_by_address,
    action_component,
    source,
    action_route,
    method_name
)
    local action_result = self.ue:method(action_component, method_name, nil)
    if not action_result.ok then
        self:add_action_statuses(
            route_observations,
            candidates_by_address,
            source,
            action_route,
            Candidates.ROUTE_STATUSES.DISPATCH_ERROR,
            action_result.code
        )
        return
    end
    if action_result.value == nil then
        self:add_action_statuses(
            route_observations,
            candidates_by_address,
            source,
            action_route,
            Candidates.ROUTE_STATUSES.NO_TARGET,
            "action_missing"
        )
        return
    end
    local action = self:object_from_result(action_result)
    if action == nil then
        self:add_action_statuses(
            route_observations,
            candidates_by_address,
            source,
            action_route,
            Candidates.ROUTE_STATUSES.UNSTABLE_REFERENCE,
            "action_unstable"
        )
        return
    end

    self:read_action_object_routes(
        route_observations,
        candidates_by_address,
        action,
        source,
        action_route
    )
end

function Candidates:read_action_object_routes(
    route_observations,
    candidates_by_address,
    action,
    source,
    action_route
)

    self:add_observation(
        route_observations,
        candidates_by_address,
        self:observe_route(
            source,
            action_route .. ".TargetActor",
            self.ue:member(action, "TargetActor", nil)
        )
    )

    local combat_member = self.ue:member(action, "CombatModule", nil)
    if not combat_member.ok then
        self:add_observation(
            route_observations,
            candidates_by_address,
            route_record(
                source,
                action_route .. ".CombatModule.GetTargetActor",
                Candidates.ROUTE_STATUSES.DISPATCH_ERROR,
                { error_code = combat_member.code }
            )
        )
    elseif combat_member.value == nil then
        self:add_observation(
            route_observations,
            candidates_by_address,
            route_record(
                source,
                action_route .. ".CombatModule.GetTargetActor",
                Candidates.ROUTE_STATUSES.NO_TARGET,
                { error_code = "combat_module_missing" }
            )
        )
    else
        local combat_module = self:object_from_result(combat_member)
        if combat_module == nil then
            self:add_observation(
                route_observations,
                candidates_by_address,
                route_record(
                    source,
                    action_route .. ".CombatModule.GetTargetActor",
                    Candidates.ROUTE_STATUSES.UNSTABLE_REFERENCE,
                    { error_code = "combat_module_unstable" }
                )
            )
        else
            self:add_observation(
                route_observations,
                candidates_by_address,
                self:observe_route(
                    source,
                    action_route .. ".CombatModule.GetTargetActor",
                    self.ue:method(combat_module, "GetTargetActor", nil)
                )
            )
        end
    end

    self:add_observation(
        route_observations,
        candidates_by_address,
        self:observe_route(
            source,
            action_route .. ".FindTrainerKillEnemy",
            self.ue:method(action, "FindTrainerKillEnemy", nil)
        )
    )
end

function Candidates:observe_selected_action(action)
    local action_result = Result.ok(
        action,
        "selected_action_context",
        "observe_selected_action"
    )
    local stable_action = self:object_from_result(action_result)
    if stable_action == nil then
        return Result.err(
            "selected_action_unstable",
            "selected native action is not a stable UObject",
            "observe_selected_action"
        )
    end

    local candidates_by_address = {}
    local route_observations = {}
    self:read_action_object_routes(
        route_observations,
        candidates_by_address,
        stable_action,
        "zoe_native_action",
        "current_action"
    )

    local collected = {}
    for _, candidate in pairs(candidates_by_address) do
        table.sort(candidate.all_sources, function(left, right)
            local left_source, left_route = left:match("^([^/]+)/(.+)$")
            local right_source, right_route = right:match("^([^/]+)/(.+)$")
            local left_key = priority_key(left_source, left_route)
            local right_key = priority_key(right_source, right_route)
            if left_key == right_key then
                return left < right
            end
            return left_key < right_key
        end)
        local canonical = candidate.all_sources[1]
        candidate.canonical_source, candidate.canonical_route =
            canonical:match("^([^/]+)/(.+)$")
        candidate.source = candidate.canonical_source
        candidate.route = candidate.canonical_route
        collected[#collected + 1] = candidate
    end
    table.sort(collected, function(left, right)
        local left_key = priority_key(
            left.canonical_source,
            left.canonical_route
        )
        local right_key = priority_key(
            right.canonical_source,
            right.canonical_route
        )
        if left_key == right_key then
            return tostring(left.target_address)
                < tostring(right.target_address)
        end
        return left_key < right_key
    end)

    return Result.ok({
        candidates = collected,
        route_observations = route_observations,
    }, "selected_action_observed", "observe_selected_action")
end

function Candidates:add_owner_statuses(
    route_observations,
    candidates_by_address,
    source,
    status,
    error_code
)
    for _, route in ipairs(Candidates.ROUTE_PRIORITY) do
        self:add_observation(
            route_observations,
            candidates_by_address,
            route_record(source, route, status, { error_code = error_code })
        )
    end
end

function Candidates:read_owner_routes(
    route_observations,
    candidates_by_address,
    owner
)
    local source = owner.source
    local controller = owner.controller
    if controller == nil then
        local controller_result = self.ue:method(
            owner.actor,
            "GetController",
            nil
        )
        if not controller_result.ok then
            self:add_owner_statuses(
                route_observations,
                candidates_by_address,
                source,
                Candidates.ROUTE_STATUSES.DISPATCH_ERROR,
                controller_result.code
            )
            return
        end
        if controller_result.value == nil then
            self:add_owner_statuses(
                route_observations,
                candidates_by_address,
                source,
                Candidates.ROUTE_STATUSES.NO_TARGET,
                "controller_missing"
            )
            return
        end
        controller = self:object_from_result(controller_result)
    else
        controller = self:object_from_result(Result.ok(
            controller,
            "controller_context",
            "candidate_controller"
        ))
    end
    if controller == nil then
        self:add_owner_statuses(
            route_observations,
            candidates_by_address,
            source,
            Candidates.ROUTE_STATUSES.UNSTABLE_REFERENCE,
            "controller_unstable"
        )
        return
    end

    local component_result = self.ue:method(
        controller,
        "GetAIActionComponent",
        nil
    )
    if not component_result.ok then
        for _, action_route in ipairs({ "current_action", "top_action" }) do
            self:add_action_statuses(
                route_observations,
                candidates_by_address,
                source,
                action_route,
                Candidates.ROUTE_STATUSES.DISPATCH_ERROR,
                component_result.code
            )
        end
    elseif component_result.value == nil then
        for _, action_route in ipairs({ "current_action", "top_action" }) do
            self:add_action_statuses(
                route_observations,
                candidates_by_address,
                source,
                action_route,
                Candidates.ROUTE_STATUSES.NO_TARGET,
                "action_component_missing"
            )
        end
    else
        local action_component = self:object_from_result(component_result)
        if action_component == nil then
            for _, action_route in ipairs({ "current_action", "top_action" }) do
                self:add_action_statuses(
                    route_observations,
                    candidates_by_address,
                    source,
                    action_route,
                    Candidates.ROUTE_STATUSES.UNSTABLE_REFERENCE,
                    "action_component_unstable"
                )
            end
        else
            self:read_action_routes(
                route_observations,
                candidates_by_address,
                action_component,
                source,
                "current_action",
                "GetCurrentAction_BP"
            )
            self:read_action_routes(
                route_observations,
                candidates_by_address,
                action_component,
                source,
                "top_action",
                "GetCurrentTopParentAction_BP"
            )
        end
    end

    self:add_observation(
        route_observations,
        candidates_by_address,
        self:observe_route(
            source,
            "controller.R1AttackTarget",
            self.ue:member(controller, "R1AttackTarget", nil)
        )
    )
end

function Candidates:read_party_owners(holder, fallback_zoe)
    local active_party_pal = nil
    local party_scan_complete = true
    local zoe_actor = fallback_zoe
    for slot_index = 0, 4 do
        local handle_result = self.ue:method(
            holder,
            "GetOtomoIndividualHandle",
            nil,
            slot_index
        )
        if not handle_result.ok then
            party_scan_complete = false
        end
        local handle = self:object_from_result(handle_result)
        if handle_result.ok and handle_result.value ~= nil and handle == nil then
            party_scan_complete = false
        end
        if handle ~= nil then
            local parameter_result = self.ue:method(
                handle,
                "TryGetIndividualParameter",
                non_nil
            )
            local parameter = self:object_from_result(parameter_result)
            local character_id = nil
            if parameter == nil then
                party_scan_complete = false
            else
                local id_result = self.ue:method(
                    parameter,
                    "GetCharacterID",
                    non_nil
                )
                if not id_result.ok then
                    party_scan_complete = false
                else
                    local text_result = self.ue:text(id_result.value)
                    if text_result.ok then
                        character_id = text_result.value
                    else
                        party_scan_complete = false
                    end
                end
            end

            local actor_result = self.ue:method(
                handle,
                "TryGetIndividualActor",
                nil
            )
            local actor = self:object_from_result(actor_result)
            if not actor_result.ok
                or (actor_result.value ~= nil and actor == nil)
            then
                party_scan_complete = false
            end
            if actor ~= nil and character_id == ZOE_CHARACTER_ID then
                zoe_actor = actor
            elseif actor ~= nil then
                local active_result = self.ue:method(
                    actor,
                    "GetActiveActorFlag",
                    exact_boolean
                )
                if active_result.ok and active_result.value == true then
                    if active_party_pal == nil then
                        active_party_pal = actor
                    elseif active_party_pal ~= actor then
                        party_scan_complete = false
                    end
                elseif not active_result.ok then
                    party_scan_complete = false
                end
            end
        end
    end
    return active_party_pal, zoe_actor, party_scan_complete
end

function Candidates:collect(context)
    if type(context) ~= "table" then
        return Result.err(
            "observation_context_missing",
            "candidate observation context is missing",
            "collect_candidates"
        )
    end
    local trainer_valid = self.ue:is_valid(context.trainer)
    local holder_valid = self.ue:is_valid(context.holder)
    local zoe_valid = self.ue:is_valid(context.zoe_actor)
    if not trainer_valid.ok or not holder_valid.ok or not zoe_valid.ok then
        return Result.err(
            "owner_context_invalid",
            "trainer, holder, and deployed Zoe must all be valid",
            "collect_candidates",
            {
                holder = holder_valid,
                trainer = trainer_valid,
                zoe = zoe_valid,
            }
        )
    end

    local active_party_pal, zoe_actor, party_scan_complete =
        self:read_party_owners(context.holder, context.zoe_actor)
    local owners = {
        trainer = {
            actor = context.trainer,
            controller = context.controller,
            source = "trainer",
        },
        active_party_pal = active_party_pal and {
            actor = active_party_pal,
            source = "active_party_pal",
        } or nil,
        zoe_native_action = {
            actor = zoe_actor,
            source = "zoe_native_action",
        },
    }

    local candidates_by_address = {}
    local route_observations = {}
    for _, source in ipairs(Candidates.SOURCE_PRIORITY) do
        local owner = owners[source]
        if owner ~= nil then
            self:read_owner_routes(
                route_observations,
                candidates_by_address,
                owner
            )
        end
    end

    local collected = {}
    for _, candidate in pairs(candidates_by_address) do
        table.sort(candidate.all_sources, function(left, right)
            local left_source, left_route = left:match("^([^/]+)/(.+)$")
            local right_source, right_route = right:match("^([^/]+)/(.+)$")
            local left_key = priority_key(left_source, left_route)
            local right_key = priority_key(right_source, right_route)
            if left_key == right_key then
                return left < right
            end
            return left_key < right_key
        end)
        local canonical = candidate.all_sources[1]
        candidate.canonical_source, candidate.canonical_route =
            canonical:match("^([^/]+)/(.+)$")
        candidate.source = candidate.canonical_source
        candidate.route = candidate.canonical_route
        collected[#collected + 1] = candidate
    end
    table.sort(collected, function(left, right)
        local left_key = priority_key(
            left.canonical_source,
            left.canonical_route
        )
        local right_key = priority_key(
            right.canonical_source,
            right.canonical_route
        )
        if left_key == right_key then
            return tostring(left.target_address)
                < tostring(right.target_address)
        end
        return left_key < right_key
    end)

    local active_party_address = nil
    if active_party_pal ~= nil then
        local address = self.ue:address(active_party_pal)
        if address.ok then
            active_party_address = stable_address(address.value)
        else
            party_scan_complete = false
        end
    end
    local trainer_address = self.ue:address(context.trainer)
    local zoe_address = self.ue:address(zoe_actor)

    local matrix = {}
    for _, record in ipairs(route_observations) do
        matrix[#matrix + 1] = table.concat({
            record.channel,
            record.status,
            tostring(record.target_address or "none"),
            tostring(record.error_code or "none"),
            tostring(record.value_lua_type or "nil"),
        }, ":")
    end

    return Result.ok({
        active_party_pal_address = active_party_address,
        candidates = collected,
        party_scan_complete = party_scan_complete,
        route_matrix = table.concat(matrix, ","),
        route_observations = route_observations,
        trainer = context.trainer,
        trainer_address = trainer_address.ok
            and stable_address(trainer_address.value) or nil,
        zoe_address = zoe_address.ok
            and stable_address(zoe_address.value) or nil,
    }, "candidate_observation_complete", "collect_candidates")
end

return Candidates
