-- Source text of the helicopter service and all of its parts, for tests that
-- check the code itself. Every method is listed as HelicopterService:name, so a
-- check does not depend on which file the method lives in.
local Source = {}

local function read(path)
    local handle = assert(io.open(path, "rb"))
    local content = handle:read("*a")
    handle:close()
    -- a fresh checkout on Windows has CRLF line endings
    return (content:gsub("\r\n", "\n"))
end

local texts, seen = {}, {}
local function collect(part)
    if seen[part] then
        return
    end
    seen[part] = true
    local text = read("zsf/helicopter/" .. part .. ".lua")
    for name in text:gmatch('require%("zsf%.helicopter%.([%w_]+)"%)') do
        collect(name)
    end
    texts[#texts + 1] = text:gsub(
        "\nfunction %u%w*([:.])",
        "\nfunction HelicopterService%1"
    )
end
collect("service")

Source.text = table.concat(texts, "\n")

-- The source of one method, from its first line to its closing end.
function Source.method(name)
    local first = assert(Source.text:find(
        "\nfunction HelicopterService:" .. name .. "(", 1, true
    ), "helicopter method not found: " .. name)
    local _, last = assert(Source.text:find("\nend\n", first, true))
    return Source.text:sub(first + 1, last)
end

return Source
