-- Palworld Voice Framework producer SDK v1.
-- Copy this single file into a UE4SS mod's Scripts directory.

local Client = {
    api_version = 1,
    prefix = "VoiceFramework.V1.",
    sequence = {},
}

local function shared_get(key)
    if ModRef == nil then return nil end
    local ok, value = pcall(function() return ModRef:GetSharedVariable(key) end)
    if not ok then return nil end
    return value
end

local function shared_set(key, value)
    if ModRef == nil then return false end
    return pcall(function() ModRef:SetSharedVariable(key, value) end)
end

local function utf8_char(codepoint)
    if codepoint <= 0x7F then return string.char(codepoint) end
    if codepoint <= 0x7FF then
        return string.char(0xC0 + math.floor(codepoint / 0x40), 0x80 + codepoint % 0x40)
    end
    if codepoint <= 0xFFFF then
        return string.char(0xE0 + math.floor(codepoint / 0x1000),
            0x80 + math.floor(codepoint / 0x40) % 0x40, 0x80 + codepoint % 0x40)
    end
    return string.char(0xF0 + math.floor(codepoint / 0x40000),
        0x80 + math.floor(codepoint / 0x1000) % 0x40,
        0x80 + math.floor(codepoint / 0x40) % 0x40, 0x80 + codepoint % 0x40)
end

local function decode_string(text, index)
    local out, start = {}, index + 1
    index = start
    while index <= #text do
        local byte = text:byte(index)
        if byte == 34 then out[#out + 1] = text:sub(start, index - 1); return table.concat(out), index + 1 end
        if byte == 92 then
            out[#out + 1] = text:sub(start, index - 1)
            local escape = text:sub(index + 1, index + 1)
            local simple = { ['"']='"', ['\\']='\\', ['/']='/', b='\b', f='\f', n='\n', r='\r', t='\t' }
            if simple[escape] then out[#out + 1] = simple[escape]; index = index + 2
            elseif escape == "u" then
                local code = tonumber(text:sub(index + 2, index + 5), 16)
                if not code then error("invalid JSON Unicode escape") end
                index = index + 6
                if code >= 0xD800 and code <= 0xDBFF then
                    local low = tonumber(text:sub(index + 2, index + 5), 16)
                    if text:sub(index, index + 1) ~= "\\u" or not low then error("invalid JSON surrogate") end
                    code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
                    index = index + 6
                end
                out[#out + 1] = utf8_char(code)
            else error("invalid JSON escape") end
            start = index
        else index = index + 1 end
    end
    error("unterminated JSON string")
end

local parse_value
local function space(text, index) while text:sub(index, index):match("%s") do index = index + 1 end; return index end
local function parse_number(text, index)
    local value = text:match("^-?%d+%.?%d*[eE]?[+-]?%d*", index)
    if not value or value == "" then error("invalid JSON number") end
    return tonumber(value), index + #value
end
local function parse_array(text, index)
    local result = {}; index = space(text, index + 1)
    if text:sub(index,index) == "]" then return result,index+1 end
    while true do
        local value; value,index = parse_value(text,index); result[#result+1]=value; index=space(text,index)
        if text:sub(index,index) == "]" then return result,index+1 end
        if text:sub(index,index) ~= "," then error("invalid JSON array") end
        index=space(text,index+1)
    end
end
local function parse_object(text,index)
    local result={}; index=space(text,index+1)
    if text:sub(index,index)=="}" then return result,index+1 end
    while true do
        local key; key,index=decode_string(text,index); index=space(text,index)
        if text:sub(index,index)~=":" then error("invalid JSON object") end
        index=space(text,index+1); local value; value,index=parse_value(text,index); result[key]=value; index=space(text,index)
        if text:sub(index,index)=="}" then return result,index+1 end
        if text:sub(index,index)~="," then error("invalid JSON object") end
        index=space(text,index+1)
    end
end
parse_value=function(text,index)
    index=space(text,index); local token=text:sub(index,index)
    if token=='"' then return decode_string(text,index) end
    if token=='{' then return parse_object(text,index) end
    if token=='[' then return parse_array(text,index) end
    if token=='-' or token:match('%d') then return parse_number(text,index) end
    if text:sub(index,index+3)=='true' then return true,index+4 end
    if text:sub(index,index+4)=='false' then return false,index+5 end
    if text:sub(index,index+3)=='null' then return nil,index+4 end
    error('invalid JSON token')
end
local function decode(text)
    if type(text)~='string' then return nil end
    local ok,value=pcall(function() return (parse_value(text,1)) end)
    if not ok then return nil end
    return value
end

local function encode_string(value)
    return '"' .. value:gsub('[%z\1-\31\\"]', function(char)
        local map={['"']='\\"',['\\']='\\\\',['\n']='\\n',['\r']='\\r',['\t']='\\t',['\b']='\\b',['\f']='\\f'}
        return map[char] or string.format('\\u%04x',char:byte())
    end) .. '"'
end
local function encode(value)
    local kind=type(value)
    if kind=='nil' then return 'null' end
    if kind=='boolean' then return value and 'true' or 'false' end
    if kind=='number' then return string.format('%.17g',value) end
    if kind=='string' then return encode_string(value) end
    if kind~='table' then error('unsupported JSON value') end
    local count,max,array=0,0,true
    for key in pairs(value) do count=count+1; if type(key)~='number' or key<1 or key%1~=0 then array=false else max=math.max(max,key) end end
    array=array and count==max
    local out={}
    if array then for index=1,max do out[#out+1]=encode(value[index]) end; return '['..table.concat(out,',')..']' end
    local keys={}; for key in pairs(value) do keys[#keys+1]=key end; table.sort(keys)
    for _,key in ipairs(keys) do out[#out+1]=encode_string(key)..':'..encode(value[key]) end
    return '{'..table.concat(out,',')..'}'
end

local function valid_id(value)
    return type(value)=="string" and #value>=1 and #value<=64 and value:match("^[A-Za-z0-9_.%-]+$")~=nil
end

function Client.status(adapter_id)
    local status=decode(shared_get(Client.prefix.."Status"))
    if type(status)~="table" or status.api_version~=Client.api_version then return nil end
    if adapter_id and status.adapter_id~=adapter_id then return status end
    return status
end

function Client.is_active(adapter_id)
    local status=Client.status(adapter_id)
    return type(status)=="table" and status.running=="client" and status.enabled==true
        and status.active_pack_id~=nil and status.active_pack_id~="none"
        and status.adapter_id==adapter_id
end

function Client.emit(adapter_id,event_id,producer_id,sequence,dedupe_key)
    if not valid_id(adapter_id) or not valid_id(event_id) or not valid_id(producer_id) then
        return false,"invalid adapter, event, or producer id"
    end
    if not Client.is_active(adapter_id) then return false,"framework adapter is not active" end
    local current=Client.sequence[producer_id] or 0
    sequence=tonumber(sequence) or (current+1)
    if sequence<=current then return false,"sequence must increase" end
    Client.sequence[producer_id]=sequence
    local key=Client.prefix.."Queue."..producer_id
    local queue=decode(shared_get(key)); if type(queue)~="table" then queue={} end
    while #queue>=16 do table.remove(queue,1) end
    queue[#queue+1]={api_version=1,adapter_id=adapter_id,event_id=event_id,producer_id=producer_id,
        sequence=sequence,dedupe_key=tostring(dedupe_key or (event_id..":"..sequence)),
        created_at=os.clock()}
    if not shared_set(key,encode(queue)) then return false,"could not publish voice event" end
    local registry=shared_get(Client.prefix.."Producers"); registry=type(registry)=="string" and registry or ""
    local found=false; for id in registry:gmatch("[^\r\n]+") do if id==producer_id then found=true end end
    if not found then shared_set(Client.prefix.."Producers",registry..(registry=="" and "" or "\n")..producer_id) end
    return true
end

return Client
