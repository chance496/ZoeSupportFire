local Protocol = {}

Protocol.NULL = {}

local function is_safe_byte(byte)
    return (byte >= 48 and byte <= 57)
        or (byte >= 65 and byte <= 90)
        or (byte >= 97 and byte <= 122)
        or byte == 45
        or byte == 46
        or byte == 95
        or byte == 126
end

local function encode(value)
    local output = {}
    for index = 1, #value do
        local byte = string.byte(value, index)
        if is_safe_byte(byte) then
            output[#output + 1] = string.char(byte)
        else
            output[#output + 1] = string.format("%%%02X", byte)
        end
    end
    return table.concat(output)
end

local function decode(value)
    local output = {}
    local index = 1
    while index <= #value do
        local character = string.sub(value, index, index)
        if character ~= "%" then
            output[#output + 1] = character
            index = index + 1
        else
            local hex = string.sub(value, index + 1, index + 2)
            if #hex ~= 2 or string.match(hex, "^[0-9A-Fa-f][0-9A-Fa-f]$") == nil then
                return nil, "invalid percent escape"
            end
            output[#output + 1] = string.char(tonumber(hex, 16))
            index = index + 3
        end
    end
    return table.concat(output), nil
end

function Protocol.serialize(fields)
    local keys = {}
    for key in pairs(fields) do
        if type(key) ~= "string"
            or string.match(key, "^[A-Za-z0-9_.-]+$") == nil
        then
            return nil, "invalid field key: " .. tostring(key)
        end
        keys[#keys + 1] = key
    end
    table.sort(keys)

    local lines = {}
    for _, key in ipairs(keys) do
        local value = fields[key]
        local kind = type(value)
        if value == Protocol.NULL then
            lines[#lines + 1] = key .. "\tz\t"
        elseif kind == "string" then
            lines[#lines + 1] = key .. "\ts\t" .. encode(value)
        elseif kind == "boolean" then
            lines[#lines + 1] = key .. "\tb\t"
                .. (value and "true" or "false")
        elseif kind == "number" then
            if value ~= value or value == math.huge or value == -math.huge then
                return nil, "non-finite number: " .. key
            end
            lines[#lines + 1] = key .. "\tn\t" .. tostring(value)
        else
            return nil, "unsupported scalar type for " .. key .. ": " .. kind
        end
    end
    return table.concat(lines, "\n") .. "\n", nil
end

function Protocol.parse(payload)
    local fields = {}
    for line in string.gmatch(payload, "[^\r\n]+") do
        local key, kind, raw = string.match(
            line,
            "^([A-Za-z0-9_.-]+)\t([sbnz])\t(.*)$"
        )
        if key == nil then
            return nil, "malformed protocol line"
        end
        if fields[key] ~= nil then
            return nil, "duplicate protocol field: " .. key
        end

        if kind == "s" then
            local decoded, decode_error = decode(raw)
            if decoded == nil then
                return nil, decode_error
            end
            fields[key] = decoded
        elseif kind == "b" then
            if raw ~= "true" and raw ~= "false" then
                return nil, "invalid boolean: " .. key
            end
            fields[key] = raw == "true"
        elseif kind == "n" then
            local number = tonumber(raw)
            if number == nil then
                return nil, "invalid number: " .. key
            end
            fields[key] = number
        elseif kind == "z" then
            if raw ~= "" then
                return nil, "null field has a payload: " .. key
            end
            fields[key] = Protocol.NULL
        end
    end
    return fields, nil
end

function Protocol.ensure_directory(directory)
    if string.find(directory, '"', 1, true) ~= nil then
        return false, "directory contains a quote"
    end
    local command = 'if not exist "' .. directory
        .. '" mkdir "' .. directory .. '" >NUL 2>NUL'
    local ok = os.execute(command)
    return ok == true or ok == 0, ok
end

function Protocol.read_file(path)
    local file = io.open(path, "rb")
    if file == nil then
        return nil, "file unavailable"
    end
    local payload = file:read("*a")
    file:close()
    if payload == nil then
        return nil, "file read failed"
    end
    return Protocol.parse(payload)
end

function Protocol.write_atomic(path, fields, suffix)
    local payload, serialize_error = Protocol.serialize(fields)
    if payload == nil then
        return false, serialize_error
    end

    local temporary_path = path .. ".tmp." .. tostring(suffix or os.time())
    local file, open_error = io.open(temporary_path, "wb")
    if file == nil then
        return false, "temporary file open failed: " .. tostring(open_error)
    end
    local wrote, write_error = file:write(payload)
    file:flush()
    file:close()
    if wrote == nil then
        os.remove(temporary_path)
        return false, "temporary file write failed: " .. tostring(write_error)
    end

    os.remove(path)
    local renamed, rename_error = os.rename(temporary_path, path)
    if not renamed then
        os.remove(temporary_path)
        return false, "atomic rename failed: " .. tostring(rename_error)
    end
    return true, nil
end

function Protocol.copy(fields)
    local output = {}
    for key, value in pairs(fields) do
        output[key] = value
    end
    return output
end

function Protocol.copy_prefixed(target, prefix, source)
    for key, value in pairs(source) do
        target[prefix .. key] = value
    end
end

function Protocol.sanitize_filename(value)
    if type(value) ~= "string"
        or string.match(value, "^[A-Za-z0-9_.-]+$") == nil
    then
        return nil
    end
    return value
end

return Protocol
