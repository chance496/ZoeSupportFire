local Diagnostics = require("zsf.diagnostics")
local Result = require("zsf.result")

local Commands = {}

local COMMANDS = {
    {
        action = "status",
        names = { "zsf.status", "zsf_status" },
    },
    {
        action = "reset",
        names = { "zsf.reset", "zsf_reset" },
    },
    {
        action = "dumpcaps",
        names = { "zsf.dumpcaps", "zsf_dumpcaps" },
    },
}

local function guarded_handler(root, logger, name, callback)
    return function(...)
        if root.active ~= true then
            logger:emit("DEBUG", "diagnostic_command_noop", {
                command = name,
                reason = "runtime_inactive",
            })
            return true
        end
        local arguments = table.pack(...)
        local result = Result.call(
            "diagnostic_command:" .. name,
            function()
                return callback(table.unpack(arguments, 1, arguments.n))
            end,
            function(value)
                if type(value) == "table" and value.ok == false then
                    return false, value.code
                end
                return true
            end
        )
        if not result.ok then
            logger:result("ERROR", "diagnostic_command_failed", result, {
                command = name,
            })
        end
        return true
    end
end

function Commands.install(root, api, registry, logger)
    local capability = root.capabilities.console_commands
    if not capability or capability.status ~= "PASS" then
        logger:emit("INFO", "diagnostic_commands_unavailable", {
            reason = "register_and_unregister_api_required",
        })
        return Result.ok(false, "console_api_unavailable", "install_commands")
    end

    local actions = {
        status = function()
            Diagnostics.log_status(root, logger, "console")
            return true
        end,
        dumpcaps = function()
            Diagnostics.log_capabilities(root, logger, "console")
            return true
        end,
        reset = function()
            return root:reset("console")
        end,
    }

    local results = {}
    for _, command in ipairs(COMMANDS) do
        for _, name in ipairs(command.names) do
            local handler = guarded_handler(
                root,
                logger,
                name,
                actions[command.action]
            )
            results[#results + 1] = registry:register_resource(
                "command:" .. name,
                "command",
                function()
                    return api.RegisterConsoleCommandHandler(name, handler)
                end,
                function()
                    return api.UnregisterConsoleCommandHandler(name)
                end,
                nil,
                nil
            )
        end
    end
    return Result.combine("install_commands", results)
end

return Commands
