-- CP0 계측 전용 모듈.
--
-- 목적은 최적화가 아니라 "어디에 얼마나 드는가"를 근거로 만드는 것이다.
-- 이 모듈은 다른 zsf 모듈을 require 하지 않는다. result.lua 와 ue.lua 가
-- 이 모듈을 require 하므로 순환 의존을 피하려면 의존이 없어야 한다.
--
-- 사용 원칙
-- 1. Profiler.enabled 가 false 이면 계측 지점의 비용은 테이블 인덱스 1회와
--    분기 1회다. 호출부는 반드시 `if Profiler.enabled then ... end` 로 감싼다.
-- 2. 스코프 키는 호출 시점이 아니라 등록 시점에 미리 만든다. 핫패스에서
--    문자열을 새로 만들면 계측이 측정 대상을 오염시킨다.
-- 3. 보고는 계측 지점 안에서 시간이 되었을 때 스스로 출력한다. 별도 루프나
--    콘솔 명령을 등록하지 않으므로 런타임 수명주기를 건드리지 않는다.

local Profiler = {
    enabled = false,
    gc_probe = false,
}

local DEFAULT_REPORT_SECONDS = 15

local clock_supported = false
local clock = nil
do
    local ok, value = pcall(function()
        return os.clock()
    end)
    if ok and type(value) == "number" then
        clock_supported = true
        clock = os.clock
    end
end

local function now()
    if not clock_supported then
        return 0
    end
    local ok, value = pcall(clock)
    if not ok then
        return 0
    end
    return value or 0
end

local function heap_kb()
    local ok, value = pcall(collectgarbage, "count")
    if not ok then
        return nil
    end
    return tonumber(value)
end

local state = {
    scopes = {},
    scope_order = {},
    tallies = {},
    tally_order = {},
    window_started_at = 0,
    window_heap_kb = nil,
    next_report_at = 0,
    report_seconds = DEFAULT_REPORT_SECONDS,
    report_serial = 0,
    sink = nil,
}

local function default_sink(line)
    print(line)
end

local function emit(line)
    local sink = state.sink
    if type(sink) ~= "function" then
        sink = default_sink
    end
    pcall(sink, line)
end

local function scope_for(key)
    local scope = state.scopes[key]
    if scope == nil then
        scope = {
            key = key,
            count = 0,
            total_seconds = 0.0,
            max_seconds = 0.0,
            alloc_kb = 0.0,
        }
        state.scopes[key] = scope
        state.scope_order[#state.scope_order + 1] = key
    end
    return scope
end

function Profiler.configure(options)
    local settings = options or {}
    Profiler.enabled = settings.enabled == true
    Profiler.gc_probe = settings.gc_probe == true
    state.scopes = {}
    state.scope_order = {}
    state.tallies = {}
    state.tally_order = {}
    state.report_serial = 0
    state.report_seconds = tonumber(settings.report_seconds)
        or DEFAULT_REPORT_SECONDS
    state.sink = settings.sink
    state.window_started_at = now()
    state.window_heap_kb = heap_kb()
    state.next_report_at = state.window_started_at + state.report_seconds
    if Profiler.enabled then
        emit(
            "ZSFPERF|event=profiler_armed"
                .. "|report_seconds=" .. tostring(state.report_seconds)
                .. "|clock=" .. tostring(clock_supported)
                .. "|gc_probe=" .. tostring(Profiler.gc_probe)
        )
    end
    return Profiler.enabled
end

-- 스코프 키를 미리 만들어 두기 위한 헬퍼. 등록 시점에 한 번만 호출한다.
function Profiler.key(...)
    return table.concat({ ... }, ":")
end

function Profiler.begin()
    if not Profiler.enabled then
        return nil
    end
    if Profiler.gc_probe then
        return { started_at = now(), heap_kb = heap_kb() }
    end
    return now()
end

function Profiler.finish(key, started)
    if not Profiler.enabled or started == nil then
        return
    end
    local started_at = started
    local before_kb = nil
    if type(started) == "table" then
        started_at = started.started_at
        before_kb = started.heap_kb
    end
    local elapsed = now() - (started_at or 0)
    if elapsed < 0 then
        elapsed = 0
    end
    local scope = scope_for(key)
    scope.count = scope.count + 1
    scope.total_seconds = scope.total_seconds + elapsed
    if elapsed > scope.max_seconds then
        scope.max_seconds = elapsed
    end
    if before_kb ~= nil then
        local after_kb = heap_kb()
        if after_kb ~= nil then
            local delta = after_kb - before_kb
            if delta > 0 then
                scope.alloc_kb = scope.alloc_kb + delta
            end
        end
    end
    Profiler.maybe_report()
end

-- 시간 측정 없이 호출 횟수만 세는 경로. Result.call 이나 UE 인터롭처럼
-- 호출 자체가 잦아 시간 측정 비용이 결과를 왜곡하는 지점에 쓴다.
function Profiler.tally(name, amount)
    if not Profiler.enabled then
        return
    end
    local current = state.tallies[name]
    if current == nil then
        current = 0
        state.tally_order[#state.tally_order + 1] = name
    end
    state.tallies[name] = current + (amount or 1)
end

function Profiler.count(key)
    if not Profiler.enabled then
        return
    end
    local scope = scope_for(key)
    scope.count = scope.count + 1
end

function Profiler.maybe_report()
    if not Profiler.enabled then
        return false
    end
    local current = now()
    if current < state.next_report_at then
        return false
    end
    Profiler.report("interval", current)
    return true
end

local function format_number(value, decimals)
    local ok, formatted = pcall(
        string.format,
        "%." .. tostring(decimals or 2) .. "f",
        value or 0
    )
    if not ok then
        return tostring(value)
    end
    return formatted
end

function Profiler.report(reason, current)
    if not Profiler.enabled then
        return false
    end
    local stamp = current or now()
    local window = stamp - state.window_started_at
    if window <= 0 then
        window = 0.0001
    end
    state.report_serial = state.report_serial + 1
    local heap = heap_kb()
    local heap_delta = nil
    if heap ~= nil and state.window_heap_kb ~= nil then
        heap_delta = heap - state.window_heap_kb
    end

    emit(
        "ZSFPERF|event=window_begin"
            .. "|serial=" .. tostring(state.report_serial)
            .. "|reason=" .. tostring(reason or "unspecified")
            .. "|window_s=" .. format_number(window, 2)
            .. "|heap_kb=" .. (heap and format_number(heap, 0) or "unavailable")
            .. "|heap_delta_kb="
            .. (heap_delta and format_number(heap_delta, 0) or "unavailable")
    )

    -- 총 시간이 큰 스코프부터 본다. 상시 부하는 1회 비용이 아니라
    -- 호출 빈도에서 나오는 경우가 많으므로 per_second 를 함께 낸다.
    local ordered = {}
    for index = 1, #state.scope_order do
        ordered[index] = state.scopes[state.scope_order[index]]
    end
    table.sort(ordered, function(left, right)
        if left.total_seconds == right.total_seconds then
            return left.count > right.count
        end
        return left.total_seconds > right.total_seconds
    end)

    for index = 1, #ordered do
        local scope = ordered[index]
        local average_us = 0
        if scope.count > 0 then
            average_us = (scope.total_seconds / scope.count) * 1000000
        end
        emit(
            "ZSFPERF|event=scope"
                .. "|serial=" .. tostring(state.report_serial)
                .. "|key=" .. tostring(scope.key)
                .. "|count=" .. tostring(scope.count)
                .. "|per_second=" .. format_number(scope.count / window, 1)
                .. "|total_ms=" .. format_number(scope.total_seconds * 1000, 2)
                .. "|ms_per_second="
                .. format_number((scope.total_seconds * 1000) / window, 3)
                .. "|avg_us=" .. format_number(average_us, 1)
                .. "|max_ms=" .. format_number(scope.max_seconds * 1000, 2)
                .. "|alloc_kb=" .. format_number(scope.alloc_kb, 1)
        )
    end

    for index = 1, #state.tally_order do
        local name = state.tally_order[index]
        local value = state.tallies[name] or 0
        emit(
            "ZSFPERF|event=tally"
                .. "|serial=" .. tostring(state.report_serial)
                .. "|name=" .. tostring(name)
                .. "|count=" .. tostring(value)
                .. "|per_second=" .. format_number(value / window, 1)
        )
    end

    emit(
        "ZSFPERF|event=window_end"
            .. "|serial=" .. tostring(state.report_serial)
            .. "|scopes=" .. tostring(#ordered)
            .. "|tallies=" .. tostring(#state.tally_order)
    )

    state.scopes = {}
    state.scope_order = {}
    state.tallies = {}
    state.tally_order = {}
    state.window_started_at = stamp
    state.window_heap_kb = heap
    state.next_report_at = stamp + state.report_seconds
    return true
end

function Profiler.snapshot()
    local scopes = {}
    for index = 1, #state.scope_order do
        local key = state.scope_order[index]
        local scope = state.scopes[key]
        scopes[key] = {
            count = scope.count,
            total_seconds = scope.total_seconds,
            max_seconds = scope.max_seconds,
            alloc_kb = scope.alloc_kb,
        }
    end
    local tallies = {}
    for index = 1, #state.tally_order do
        local name = state.tally_order[index]
        tallies[name] = state.tallies[name]
    end
    return {
        enabled = Profiler.enabled,
        gc_probe = Profiler.gc_probe,
        clock_supported = clock_supported,
        report_seconds = state.report_seconds,
        report_serial = state.report_serial,
        scopes = scopes,
        tallies = tallies,
    }
end

return Profiler
