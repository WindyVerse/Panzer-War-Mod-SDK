local Runtime = require("windy.internal.Runtime")

local LEVEL_INFO = 0
local LEVEL_WARN = 1
local LEVEL_ERROR = 2

---@param ... any
---@return string
local function join(...)
    local count = select("#", ...)
    local parts = {}
    for i = 1, count do
        parts[i] = tostring((select(i, ...)))
    end
    return table.concat(parts, " ")
end

---Writes to the host log. Arguments are converted with tostring and joined by spaces.
---@class windy.Log
local Log = {}

---@param ... any
function Log.info(...)
    Runtime.host().log(LEVEL_INFO, join(...))
end

---@param ... any
function Log.warn(...)
    Runtime.host().log(LEVEL_WARN, join(...))
end

---@param ... any
function Log.error(...)
    Runtime.host().log(LEVEL_ERROR, join(...))
end

return Log
