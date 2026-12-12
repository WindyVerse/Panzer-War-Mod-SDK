local Runtime = require("windy.internal.Runtime")
local I18n = require("windy.i18n")
local format = require("windy.format")

---The text of `key` in the player's language, filled like `format`. A mode pack looks the key up in its I18n, then in
---the game's own strings; a mini-game in its I18n with English as the fallback. A missing key returns the key itself.
---@param key string
---@param ... any a table for `{name}` placeholders, or `string.format` arguments
---@return string
local function text(key, ...)
    local lookup = Runtime.host().text
    local template
    if lookup ~= nil then
        template = lookup(key)
    else
        template = I18n.lookup(key)
    end
    return format(template, ...)
end

return text
