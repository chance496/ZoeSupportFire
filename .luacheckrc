std = "lua54"
-- Release gate: syntax, undefined reads/writes, and writes to read-only globals.
-- Style/unused-local warnings remain available with --only 0 1 2 3 4 5 6.
only = { "0", "1" }
codes = true
color = false
files["**/VoiceFrameworkClient.lua"] = {
    read_globals = { "ModRef" }, -- UE4SS injects the current mod reference.
}
files["**/PalModOptionsClient.lua"] = {
    read_globals = { "ModRef", "ExecuteInGameThreadWithDelay" },
}
