---@class windy.Class
---@field className string
---@field super windy.Class?

---Creates a class. Instances get a metatable chain to the class; `Class.new(...)` calls `init(...)`.
---A subclass reaches its base through `Base.init(self, ...)`.
---@param name string
---@param base table?
---@return table
local function class(name, base)
    if type(name) ~= "string" or name == "" then
        error("windy.class: a class name is required", 2)
    end
    if base ~= nil and type(base) ~= "table" then
        error("windy.class: the base of '" .. name .. "' is not a class", 2)
    end

    local cls = {
        className = name,
        super = base,
    }
    cls.__index = cls
    if base ~= nil then
        setmetatable(cls, { __index = base })
    end

    cls.__tostring = function()
        return "<" .. name .. ">"
    end

    cls.new = function(...)
        local instance = setmetatable({}, cls)
        instance:init(...)
        return instance
    end

    return cls
end

return class
