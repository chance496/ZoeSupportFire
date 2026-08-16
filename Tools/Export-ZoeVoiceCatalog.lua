local scripts_root = tostring(arg[1] or "Scripts"):gsub("\\", "/")
local audio_root = arg[2] and tostring(arg[2]):gsub("\\", "/") or nil
package.path = scripts_root .. "/?.lua;"
    .. scripts_root .. "/?/init.lua;" .. package.path

local Catalog = require("zsf.voice.catalog")

local ESCAPES = {
    ['"'] = '\\"',
    ['\\'] = '\\\\',
    ['\b'] = '\\b',
    ['\f'] = '\\f',
    ['\n'] = '\\n',
    ['\r'] = '\\r',
    ['\t'] = '\\t',
}

local function json_string(value)
    local text = tostring(value)
    text = text:gsub('[%z\1-\31\\"]', function(character)
        local escaped = ESCAPES[character]
        if escaped ~= nil then
            return escaped
        end
        return string.format("\\u%04x", string.byte(character))
    end)
    return '"' .. text .. '"'
end

local function field(name, value)
    return json_string(name) .. ":" .. json_string(value)
end

local function file_exists(path)
    local file = io.open(path, "rb")
    if file == nil then
        return false
    end
    file:close()
    return true
end

local lines = {}
local seen = {}
local failures = {}
for _, event_name in ipairs(Catalog.event_order or {}) do
    local event = Catalog.events[event_name]
    if type(event) ~= "table" then
        failures[#failures + 1] = "missing event: " .. tostring(event_name)
    else
        for _, line in ipairs(event.lines or {}) do
            local id = tostring(line.id or "")
            local text = tostring(line.text or "")
            if id:match("^[a-z][a-z0-9_]*_%d%d$") == nil then
                failures[#failures + 1] = "invalid line id: " .. id
            elseif seen[id] then
                failures[#failures + 1] = "duplicate line id: " .. id
            end
            if text == "" then
                failures[#failures + 1] = "missing text: " .. id
            end
            seen[id] = true

            local filename = Catalog.sound_filename(id)
            local source_path = audio_root
                and (audio_root .. "/" .. filename) or nil
            if source_path ~= nil and not file_exists(source_path) then
                failures[#failures + 1] = "missing audio: " .. filename
            end
            lines[#lines + 1] = {
                event = event_name,
                filename = filename,
                id = id,
                sound_object = Catalog.sound_object(id),
                sound_package = Catalog.sound_package(id),
                text = text,
            }
        end
    end
end

if #lines ~= Catalog.expected_line_count then
    failures[#failures + 1] = string.format(
        "line count: expected %d, found %d",
        Catalog.expected_line_count,
        #lines
    )
end
if #failures > 0 then
    io.stderr:write(table.concat(failures, "\n"), "\n")
    os.exit(1)
end

local output = {
    "{",
    json_string("line_count") .. ":" .. tostring(#lines),
    ",",
    json_string("lines") .. ":[",
}
for index, line in ipairs(lines) do
    if index > 1 then
        output[#output + 1] = ","
    end
    output[#output + 1] = "{"
    output[#output + 1] = field("id", line.id)
    output[#output + 1] = ","
    output[#output + 1] = field("event", line.event)
    output[#output + 1] = ","
    output[#output + 1] = field("text", line.text)
    output[#output + 1] = ","
    output[#output + 1] = field("filename", line.filename)
    output[#output + 1] = ","
    output[#output + 1] = field("sound_package", line.sound_package)
    output[#output + 1] = ","
    output[#output + 1] = field("sound_object", line.sound_object)
    output[#output + 1] = "}"
end
output[#output + 1] = "]}"
io.write(table.concat(output))
