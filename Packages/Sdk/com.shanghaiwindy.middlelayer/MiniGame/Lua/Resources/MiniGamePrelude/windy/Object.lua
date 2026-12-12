local class = require("windy.class")

---Root of every windy class.
---@class windy.Object
---@field new fun(): windy.Object
local Object = class("windy.Object")

function Object:init()
end

---@return string
function Object:getClassName()
    return getmetatable(self).className
end

return Object
