local Api = {}

local API_NAMES = {
    "CancelDelayedAction",
    "ExecuteInGameThread",
    "ExecuteInGameThreadWithDelay",
    "ExecuteWithDelay",
    "FindAllOf",
    "FindOrAddFName",
    "FindFirstOf",
    "IsValidDelayedActionHandle",
    "LoadAsset",
    "LoopInGameThreadWithDelay",
    "RegisterConsoleCommandHandler",
    "RegisterHook",
    "RegisterLoadMapPostHook",
    "RegisterLoadMapPreHook",
    "StaticFindObject",
    "UnregisterConsoleCommandHandler",
    "UnregisterHook",
    "Key",
}

function Api.capture(environment)
    local source = environment or _G
    local api = {}
    for _, name in ipairs(API_NAMES) do
        api[name] = source[name]
    end
    return api
end

return Api
