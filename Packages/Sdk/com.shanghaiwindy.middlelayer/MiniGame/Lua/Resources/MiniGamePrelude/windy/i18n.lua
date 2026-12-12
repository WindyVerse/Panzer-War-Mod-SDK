local Runtime = require("windy.internal.Runtime")
local Json = require("windy.json")
local Log = require("windy.log")
local format = require("windy.format")

local FALLBACK_LANG = "en"

---@alias windy.I18nTable table<string, string>

---Texts from I18n/<lang>.json (flat key -> string, "{name}" placeholders), falling back to English.
---@class windy.I18n
local I18n = {}

---@type table<string, windy.I18nTable>
local loaded = {}

---@type table<string, boolean>
local reported = {}

---@param lang string
---@return windy.I18nTable
local function load(lang)
    local cached = loaded[lang]
    if cached ~= nil then
        return cached
    end
    local result = {}
    local text = Runtime.host().readText("I18n/" .. lang .. ".json")
    if text == nil then
        Log.warn("i18n: I18n/" .. lang .. ".json not found")
    else
        local value, err = Json.decode(text)
        if type(value) ~= "table" then
            Log.error("i18n: I18n/" .. lang .. ".json is not a JSON object: " .. tostring(err))
        else
            for key, entry in pairs(value) do
                if type(key) == "string" and type(entry) == "string" then
                    result[key] = entry
                end
            end
        end
    end
    loaded[lang] = result
    return result
end

---@param key string
local function reportMissing(key)
    if not reported[key] then
        reported[key] = true
        Log.warn("i18n: missing key '" .. key .. "'")
    end
end

---Current UI language.
---@return string
function I18n.lang()
    return Runtime.host().lang()
end

---The text of `key` from I18n/<lang>.json, else English, else nil (not reported as missing).
---@param key string
---@return string?
function I18n.find(key)
    local text = load(Runtime.host().lang())[key]
    if text == nil then
        text = load(FALLBACK_LANG)[key]
    end
    return text
end

---The text of `key` from I18n/<lang>.json, else English; a missing key returns the key itself (reported once).
---@param key string
---@return string
function I18n.lookup(key)
    local text = I18n.find(key)
    if text == nil then
        reportMissing(key)
        return key
    end
    return text
end

---Translates `key` and fills it like `windy.format`: a table fills `{name}` placeholders, other arguments go through
---string.format. A missing key returns the key itself.
---@param key string
---@param ... any
---@return string
function I18n.t(key, ...)
    return format(I18n.lookup(key), ...)
end

---Forgets the loaded tables.
function I18n.reset()
    loaded = {}
    reported = {}
end

return I18n
