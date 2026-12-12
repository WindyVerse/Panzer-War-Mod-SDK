local Runtime = require("windy.internal.Runtime")
local Json = require("windy.json")

---Persistent key-value storage of the pack, kept between runs and per signed-in account (strings; quota game.json
---storageQuotaBytes). Keys starting with "windy." are reserved for the host.
---@class windy.Storage
local Storage = {}

---@param key string
---@return string?
function Storage.get(key)
    return Runtime.host().storageGet(key)
end

---Stores a string; other values are stored as tostring(value).
---@param key string
---@param value any
---@return boolean ok false when the quota is exceeded or the key is invalid
function Storage.set(key, value)
    if type(value) ~= "string" then
        value = tostring(value)
    end
    return Runtime.host().storageSet(key, value) == true
end

---@param key string
function Storage.remove(key)
    Runtime.host().storageRemove(key)
end

---Reads a JSON value stored with setJson.
---@param key string
---@param default any? returned when the key is missing or not valid JSON
---@return any value
function Storage.getJson(key, default)
    local text = Runtime.host().storageGet(key)
    if text == nil then
        return default
    end
    local value = Json.decode(text)
    if value == nil then
        return default
    end
    return value
end

---@param key string
---@param value any
---@return boolean ok
function Storage.setJson(key, value)
    local text = Json.encode(value)
    if text == nil then
        return false
    end
    return Runtime.host().storageSet(key, text) == true
end

return Storage
