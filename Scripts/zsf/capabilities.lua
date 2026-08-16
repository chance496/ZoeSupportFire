local Capabilities = {}

local DEFINITIONS = {
    { key = "delayed_actions", required = true, names = {
        "ExecuteInGameThreadWithDelay", "CancelDelayedAction",
    } },
    { key = "looping_delayed_actions", required = false, names = {
        "LoopInGameThreadWithDelay",
    } },
    { key = "object_lookup", required = true, names = { "FindFirstOf" } },
    { key = "static_object_lookup", required = true, names = { "StaticFindObject" } },
    { key = "hooks", required = false, names = {
        "RegisterHook", "UnregisterHook",
    } },
    { key = "asset_loading", required = false, names = { "LoadAsset" } },
    { key = "console_commands", required = false, names = {
        "RegisterConsoleCommandHandler", "UnregisterConsoleCommandHandler",
    } },
}

function Capabilities.probe(api, logger)
    local report = {}
    local mandatory_ready = true
    for _, definition in ipairs(DEFINITIONS) do
        local missing = {}
        for _, name in ipairs(definition.names) do
            if type(api[name]) ~= "function" then
                missing[#missing + 1] = name
            end
        end

        local status = "PASS"
        if #missing > 0 then
            status = definition.required and "FAIL" or "UNKNOWN"
            if definition.required then
                mandatory_ready = false
            end
        end
        report[definition.key] = {
            required = definition.required,
            status = status,
            missing = table.concat(missing, ","),
        }
        logger:emit("INFO", "capability", {
            capability = definition.key,
            missing = #missing == 0 and "none" or table.concat(missing, ","),
            required = definition.required,
            status = status,
        })
    end
    report.mandatory_ready = mandatory_ready
    logger:emit("INFO", "capability_report", {
        mandatory_ready = mandatory_ready,
        probe_count = #DEFINITIONS,
    })
    return report
end

return Capabilities
