local Runtime = require("windy.internal.Runtime")

---True when the host offers the capability (feature switches announced after the first runtime).
---@param name string
---@return boolean
local function has(name)
    return Runtime.host().has(name) == true
end

return has
