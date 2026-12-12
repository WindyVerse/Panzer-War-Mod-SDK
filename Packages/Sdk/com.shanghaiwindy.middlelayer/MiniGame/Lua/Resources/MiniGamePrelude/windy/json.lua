local Yield = require("windy.internal.Yield")
local MAX_DEPTH = 100
local MAX_SAFE_INTEGER = 2 ^ 53

-- Runtimes without integer subtypes (before Lua 5.3) treat a whole number in the safe range as an integer.
local function isIntegerValue(value)
    if math.type ~= nil then
        return math.type(value) == "integer"
    end
    return value == math.floor(value) and value > -MAX_SAFE_INTEGER and value < MAX_SAFE_INTEGER
end

-- Lua 5.1 patterns cannot hold "\0"; "%z" matches it there.
local STRING_STOP_PATTERN = '["\\\0-\31]'
local ESCAPE_PATTERN = '[\0-\31"\\]'
if not pcall(string.find, "", STRING_STOP_PATTERN) then
    STRING_STOP_PATTERN = '["\\%z\1-\31]'
    ESCAPE_PATTERN = '[%z\1-\31"\\]'
end

---@class windy.JsonArrayMark

---@type metatable
local ARRAY_MARK = { __name = "windy.json.array" }

---@type table
local NULL = setmetatable({}, {
    __name = "windy.json.null",
    __tostring = function()
        return "null"
    end,
})

local ESCAPES = {
    ['"'] = '\\"',
    ["\\"] = "\\\\",
    ["\b"] = "\\b",
    ["\f"] = "\\f",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
}

local UNESCAPES = {
    ['"'] = '"',
    ["\\"] = "\\",
    ["/"] = "/",
    ["b"] = "\b",
    ["f"] = "\f",
    ["n"] = "\n",
    ["r"] = "\r",
    ["t"] = "\t",
}

---Strict JSON (RFC 8259) in pure Lua. decode: null becomes nil inside objects (the key is absent) and
---`json.null` inside arrays (positions stay); integers without fraction or exponent decode to Lua integers.
---encode: arrays are tables with keys 1..n (or marked with `json.array`), objects have string keys, keys are sorted.
---@class windy.Json
---@field null table
local Json = {
    null = NULL,
}

---Marks a table as an array, so an empty one encodes as [] instead of {}.
---@generic T: table
---@param value T
---@return T
function Json.array(value)
    return setmetatable(value, ARRAY_MARK)
end

---@param code integer
---@return string
local function utf8Encode(code)
    local floor = math.floor
    if code < 0x80 then
        return string.char(code)
    elseif code < 0x800 then
        return string.char(0xC0 + floor(code / 0x40), 0x80 + code % 0x40)
    elseif code < 0x10000 then
        return string.char(0xE0 + floor(code / 0x1000), 0x80 + floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
    end
    return string.char(
        0xF0 + floor(code / 0x40000),
        0x80 + floor(code / 0x1000) % 0x40,
        0x80 + floor(code / 0x40) % 0x40,
        0x80 + code % 0x40
    )
end

---@param text string
---@return boolean
local function isValidUtf8(text)
    if type(utf8) == "table" and utf8.len ~= nil then
        return utf8.len(text) ~= nil
    end
    return true
end

-- Encoding --------------------------------------------------------------------------------------------------------

---@param text string
---@return string
local function encodeString(text)
    if not isValidUtf8(text) then
        error("json: string is not valid UTF-8", 0)
    end
    local escaped = text:gsub(ESCAPE_PATTERN, function(ch)
        local known = ESCAPES[ch]
        if known ~= nil then
            return known
        end
        return string.format("\\u%04x", ch:byte())
    end)
    return '"' .. escaped .. '"'
end

---@param value table
---@return boolean isArray
---@return integer count
local function classify(value)
    local count = 0
    local maxIndex = 0
    local onlyIndices = true
    for key in pairs(value) do
        count = count + 1
        if type(key) == "number" and isIntegerValue(key) and key >= 1 then
            if key > maxIndex then
                maxIndex = key
            end
        else
            onlyIndices = false
        end
    end
    if getmetatable(value) == ARRAY_MARK then
        if not onlyIndices or maxIndex ~= count then
            error("json: a marked array has keys that are not 1..n", 0)
        end
        return true, count
    end
    if count == 0 then
        return false, 0
    end
    if onlyIndices then
        if maxIndex ~= count then
            error("json: array with holes", 0)
        end
        return true, count
    end
    return false, count
end

-- Set while an encode{yield = true} runs inside a task: called every YIELD_NODES values.
local YIELD_NODES = 256
---@type (fun())?
local yieldHook = nil
local yieldCount = 0

---@param value any
---@param out string[]
---@param depth integer
local function encodeValue(value, out, depth)
    if depth > MAX_DEPTH then
        error("json: nesting too deep (cycle?)", 0)
    end
    if yieldHook ~= nil then
        yieldCount = yieldCount + 1
        if yieldCount >= YIELD_NODES then
            yieldCount = 0
            yieldHook()
        end
    end
    local kind = type(value)
    if value == NULL then
        out[#out + 1] = "null"
    elseif kind == "string" then
        out[#out + 1] = encodeString(value)
    elseif kind == "number" then
        if isIntegerValue(value) then
            out[#out + 1] = string.format("%d", value)
        else
            if value ~= value or value == math.huge or value == -math.huge then
                error("json: NaN and infinity cannot be encoded", 0)
            end
            out[#out + 1] = string.format("%.14g", value)
        end
    elseif kind == "boolean" then
        out[#out + 1] = value and "true" or "false"
    elseif kind == "table" then
        local isArray, count = classify(value)
        if isArray then
            out[#out + 1] = "["
            for i = 1, count do
                if i > 1 then
                    out[#out + 1] = ","
                end
                encodeValue(value[i], out, depth + 1)
            end
            out[#out + 1] = "]"
        else
            local keys = {}
            for key in pairs(value) do
                if type(key) ~= "string" then
                    error("json: object keys must be strings", 0)
                end
                keys[#keys + 1] = key
            end
            table.sort(keys)
            out[#out + 1] = "{"
            for i = 1, #keys do
                if i > 1 then
                    out[#out + 1] = ","
                end
                out[#out + 1] = encodeString(keys[i])
                out[#out + 1] = ":"
                encodeValue(value[keys[i]], out, depth + 1)
            end
            out[#out + 1] = "}"
        end
    else
        error("json: cannot encode a " .. kind, 0)
    end
end

---@class windy.JsonEncodeOptions
---@field yield boolean? inside windy.task: give the frame back between chunks while the resume is busy.

---@param value any
---@param options windy.JsonEncodeOptions?
---@return string? text
---@return string? err
function Json.encode(value, options)
    local out = {}
    local outerHook = yieldHook
    local outerCount = yieldCount
    if options ~= nil and options.yield == true then
        yieldHook = Yield.hook
        yieldCount = 0
    else
        yieldHook = nil
    end
    local ok, err = pcall(encodeValue, value, out, 1)
    yieldHook = outerHook
    yieldCount = outerCount
    if not ok then
        return nil, tostring(err)
    end
    return table.concat(out)
end

-- Decoding --------------------------------------------------------------------------------------------------------

---@param text string
---@param pos integer
---@return integer
local function skipSpace(text, pos)
    local _, last = text:find("^[ \t\r\n]*", pos)
    return (last or pos - 1) + 1
end

---@param pos integer
---@param message string
---@return string
local function describe(pos, message)
    return string.format("json: %s at position %d", message, pos)
end

local decodeValue

---@param text string
---@param pos integer position of the opening quote
---@return string value
---@return integer nextPos
local function decodeString(text, pos)
    local parts = {}
    local cursor = pos + 1
    while true do
        local stop = text:find(STRING_STOP_PATTERN, cursor)
        if stop == nil then
            error(describe(pos, "unterminated string"), 0)
        end
        if stop > cursor then
            parts[#parts + 1] = text:sub(cursor, stop - 1)
        end
        local ch = text:sub(stop, stop)
        if ch == '"' then
            local result = table.concat(parts)
            if not isValidUtf8(result) then
                error(describe(pos, "string is not valid UTF-8"), 0)
            end
            return result, stop + 1
        elseif ch == "\\" then
            local esc = text:sub(stop + 1, stop + 1)
            local plain = UNESCAPES[esc]
            if plain ~= nil then
                parts[#parts + 1] = plain
                cursor = stop + 2
            elseif esc == "u" then
                local hex = text:match("^%x%x%x%x", stop + 2)
                if hex == nil then
                    error(describe(stop, "bad \\u escape"), 0)
                end
                local code = tonumber(hex, 16)
                cursor = stop + 6
                if code >= 0xD800 and code <= 0xDBFF then
                    local low = text:match("^\\u(%x%x%x%x)", cursor)
                    local lowCode = low and tonumber(low, 16)
                    if lowCode == nil or lowCode < 0xDC00 or lowCode > 0xDFFF then
                        error(describe(stop, "lone high surrogate"), 0)
                    end
                    code = 0x10000 + (code - 0xD800) * 0x400 + (lowCode - 0xDC00)
                    cursor = cursor + 6
                elseif code >= 0xDC00 and code <= 0xDFFF then
                    error(describe(stop, "lone low surrogate"), 0)
                end
                parts[#parts + 1] = utf8Encode(code)
            else
                error(describe(stop, "bad escape"), 0)
            end
        else
            error(describe(stop, "control character in string"), 0)
        end
    end
end

---@param text string
---@param pos integer
---@return number value
---@return integer nextPos
local function decodeNumber(text, pos)
    local cursor = pos
    if text:sub(cursor, cursor) == "-" then
        cursor = cursor + 1
    end
    local first = text:sub(cursor, cursor)
    if first == "0" then
        cursor = cursor + 1
    elseif first:match("^[1-9]$") ~= nil then
        local _, last = text:find("^%d+", cursor)
        cursor = last + 1
    else
        error(describe(pos, "bad number"), 0)
    end
    local isInteger = true
    if text:sub(cursor, cursor) == "." then
        local _, last = text:find("^%d+", cursor + 1)
        if last == nil then
            error(describe(pos, "bad number"), 0)
        end
        cursor = last + 1
        isInteger = false
    end
    local mark = text:sub(cursor, cursor)
    if mark == "e" or mark == "E" then
        local _, last = text:find("^[+-]?%d+", cursor + 1)
        if last == nil then
            error(describe(pos, "bad number"), 0)
        end
        cursor = last + 1
        isInteger = false
    end
    local literal = text:sub(pos, cursor - 1)
    local number = tonumber(literal)
    if number == nil then
        error(describe(pos, "bad number"), 0)
    end
    if isInteger and math.type ~= nil and math.type(number) ~= "integer" then
        number = number + 0.0
    end
    return number, cursor
end

---@param text string
---@param pos integer position after "["
---@param depth integer
---@return table
---@return integer
local function decodeArray(text, pos, depth)
    local result = {}
    local count = 0
    local cursor = skipSpace(text, pos)
    if text:sub(cursor, cursor) == "]" then
        return Json.array(result), cursor + 1
    end
    while true do
        local value
        value, cursor = decodeValue(text, cursor, depth + 1)
        count = count + 1
        if value == nil then
            value = NULL
        end
        result[count] = value
        cursor = skipSpace(text, cursor)
        local ch = text:sub(cursor, cursor)
        if ch == "," then
            cursor = skipSpace(text, cursor + 1)
        elseif ch == "]" then
            return Json.array(result), cursor + 1
        else
            error(describe(cursor, "expected ',' or ']'"), 0)
        end
    end
end

---@param text string
---@param pos integer position after "{"
---@param depth integer
---@return table
---@return integer
local function decodeObject(text, pos, depth)
    local result = {}
    local seen = {}
    local cursor = skipSpace(text, pos)
    if text:sub(cursor, cursor) == "}" then
        return result, cursor + 1
    end
    while true do
        if text:sub(cursor, cursor) ~= '"' then
            error(describe(cursor, "expected a string key"), 0)
        end
        local key
        key, cursor = decodeString(text, cursor)
        if seen[key] then
            error(describe(cursor, "duplicate key '" .. key .. "'"), 0)
        end
        seen[key] = true
        cursor = skipSpace(text, cursor)
        if text:sub(cursor, cursor) ~= ":" then
            error(describe(cursor, "expected ':'"), 0)
        end
        local value
        value, cursor = decodeValue(text, skipSpace(text, cursor + 1), depth + 1)
        result[key] = value
        cursor = skipSpace(text, cursor)
        local ch = text:sub(cursor, cursor)
        if ch == "," then
            cursor = skipSpace(text, cursor + 1)
        elseif ch == "}" then
            return result, cursor + 1
        else
            error(describe(cursor, "expected ',' or '}'"), 0)
        end
    end
end

---@param text string
---@param pos integer
---@param depth integer
---@return any
---@return integer
decodeValue = function(text, pos, depth)
    if depth > MAX_DEPTH then
        error(describe(pos, "nesting too deep"), 0)
    end
    local ch = text:sub(pos, pos)
    if ch == "{" then
        return decodeObject(text, pos + 1, depth)
    elseif ch == "[" then
        return decodeArray(text, pos + 1, depth)
    elseif ch == '"' then
        return decodeString(text, pos)
    elseif ch == "-" or ch:match("^%d$") ~= nil then
        return decodeNumber(text, pos)
    elseif text:sub(pos, pos + 3) == "true" then
        return true, pos + 4
    elseif text:sub(pos, pos + 4) == "false" then
        return false, pos + 5
    elseif text:sub(pos, pos + 3) == "null" then
        return nil, pos + 4
    end
    error(describe(pos, "unexpected character"), 0)
    return nil, pos
end

---@param text string
---@return any value nil for a JSON null or on error
---@return string? err
function Json.decode(text)
    if type(text) ~= "string" then
        return nil, "json: text must be a string"
    end
    local ok, valueOrErr, nextPos = pcall(function()
        local value, cursor = decodeValue(text, skipSpace(text, 1), 1)
        cursor = skipSpace(text, cursor)
        if cursor <= #text then
            error(describe(cursor, "trailing characters"), 0)
        end
        return value, cursor
    end)
    if not ok then
        return nil, tostring(valueOrErr)
    end
    local _ = nextPos
    return valueOrErr, nil
end

return Json
