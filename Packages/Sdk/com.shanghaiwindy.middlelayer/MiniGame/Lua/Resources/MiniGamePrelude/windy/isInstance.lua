---True when `value` is an instance of `cls` or of a subclass.
---@param value any
---@param cls table
---@return boolean
local function isInstance(value, cls)
    if type(value) ~= "table" then
        return false
    end
    local meta = getmetatable(value)
    while type(meta) == "table" do
        if meta == cls then
            return true
        end
        meta = rawget(meta, "super")
    end
    return false
end

return isInstance
