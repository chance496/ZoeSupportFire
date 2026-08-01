local Result = require("zsf.result")

local Runtime = {}

Runtime.ROOT_NAME = "ZoeSupportFireRuntimeV1"
Runtime.ABI_VERSION = 1

local function registry_count(registry)
    if type(registry) == "table" and type(registry.count) == "function" then
        return registry:count()
    end
    return 0
end

local function new_root(generation, logger)
    local root = {
        abi_version = Runtime.ABI_VERSION,
        runtime_generation = generation,
        actor_generation = 0,
        next_action_sequence = 0,
        active = true,
        teardown_complete = false,
        logger = logger,
        capabilities = {},
        zoe = {
            state = "WAITING_FOR_WORLD",
            handles = {},
            handle_count = 0,
            primary_handle = nil,
            actor_address = nil,
            deployment_active = nil,
            deployment_baseline_committed = false,
            deployment_baseline_reset_reason = "runtime_created",
            deployment_route = nil,
        },
    }

    function root:next_action_id()
        self.next_action_sequence = self.next_action_sequence + 1
        return self.next_action_sequence
    end

    function root:advance_actor_generation()
        self.actor_generation = self.actor_generation + 1
        return self.actor_generation
    end

    function root:make_token(action_id)
        return {
            runtime_generation = self.runtime_generation,
            actor_generation = self.actor_generation,
            action_id = action_id,
        }
    end

    function root:validate_token(token)
        if self.active ~= true then
            return Result.err("runtime_inactive", "runtime is not active", "validate_token")
        end
        if type(token) ~= "table" then
            return Result.err("token_missing", "callback token is missing", "validate_token")
        end
        if token.runtime_generation ~= self.runtime_generation then
            return Result.err("stale_runtime_generation", "runtime generation differs", "validate_token")
        end
        if token.actor_generation ~= self.actor_generation then
            return Result.err("stale_actor_generation", "actor generation differs", "validate_token")
        end
        if type(token.action_id) ~= "number" then
            return Result.err("action_id_missing", "action id is missing", "validate_token")
        end
        return Result.ok(true, "token_current", "validate_token")
    end

    function root:bind(actions, hooks, observer)
        self.actions = actions
        self.hooks = hooks
        self.observer = observer
    end

    function root:status()
        local deployment_active = nil
        if self.zoe ~= nil then
            deployment_active = self.zoe.deployment_active
        end
        return {
            abi_version = self.abi_version,
            action_count = registry_count(self.actions),
            actor_generation = self.actor_generation,
            active = self.active,
            hook_count = self.hooks and self.hooks:count("hook") or 0,
            registration_count = registry_count(self.hooks),
            runtime_generation = self.runtime_generation,
            zoe_deployment_active = deployment_active,
            zoe_deployment_baseline_committed = self.zoe
                and self.zoe.deployment_baseline_committed == true,
            zoe_deployment_baseline_reset_reason = self.zoe
                and self.zoe.deployment_baseline_reset_reason or nil,
            zoe_deployment_route = self.zoe
                and self.zoe.deployment_route or nil,
            zoe_handle_count = self.zoe and self.zoe.handle_count or 0,
            zoe_state = self.zoe and self.zoe.state or "UNAVAILABLE",
        }
    end

    function root:teardown(reason)
        if self.teardown_complete == true then
            return Result.ok(false, "already_torn_down", "runtime_teardown")
        end

        self.active = false
        self:advance_actor_generation()
        local results = {}
        if self.actions then
            results[#results + 1] = self.actions:clear(reason or "teardown")
        end
        if self.observer then
            results[#results + 1] = self.observer:clear(reason or "teardown")
        end
        if self.hooks then
            results[#results + 1] = self.hooks:clear(reason or "teardown")
        end
        self.teardown_complete = true

        local combined = Result.combine("runtime_teardown", results)
        self.logger:result(
            combined.ok and "INFO" or "ERROR",
            "runtime_torn_down",
            combined,
            {
                action_count = registry_count(self.actions),
                reason = reason or "unspecified",
                registration_count = registry_count(self.hooks),
            }
        )
        return combined
    end

    return root
end

function Runtime.acquire(environment, logger)
    local target = environment or _G
    local existing = target[Runtime.ROOT_NAME]
    local generation = 1
    local previous_result = Result.ok(false, "no_previous_runtime", "previous_teardown")

    if type(existing) == "table" then
        if type(existing.runtime_generation) == "number" then
            generation = existing.runtime_generation + 1
        end
        if type(existing.teardown) == "function" then
            previous_result = Result.call(
                "previous_teardown",
                function()
                    return existing:teardown("reload")
                end,
                function(value)
                    return type(value) == "table" and value.ok == true,
                        "previous teardown did not complete"
                end
            )
        else
            previous_result = Result.err(
                "incompatible_previous_root",
                "previous runtime has no teardown function",
                "previous_teardown"
            )
        end
    end

    local root = new_root(generation, logger)
    target[Runtime.ROOT_NAME] = root
    return root, previous_result
end

return Runtime
