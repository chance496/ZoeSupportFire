local Api = {}

local API_NAMES = {
    "CancelDelayedAction",
    "ExecuteInGameThreadWithDelay",
    "FindFirstOf",
    "LoadAsset",
    "RegisterConsoleCommandHandler",
    "RegisterHook",
    "StaticFindObject",
    "UnregisterConsoleCommandHandler",
    "UnregisterHook",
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
