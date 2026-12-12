local class = require("windy.class")
local Log = require("windy.log")
local Runtime = require("windy.internal.Runtime")

local WEAK_VALUES = { __mode = "v" }

---An (owner, method) pair. The owner is held weakly, so a registered handler never keeps a game object alive;
---a handler whose owner was collected is dropped silently.
---@class windy.Callback : windy.Object
---@field private ownerRef table
---@field private method function
---@field new fun(owner: any, method: function): windy.Callback
local Callback = class("windy.Callback")

---@param owner any
---@param method function
function Callback:init(owner, method)
    if owner == nil then
        error("windy: a handler needs an owner object", 3)
    end
    if type(method) ~= "function" then
        error("windy: a handler needs a method (function)", 3)
    end
    self.ownerRef = setmetatable({ owner }, WEAK_VALUES)
    self.method = method
end

---@return boolean alive false when the owner is gone
function Callback:isAlive()
    return self.ownerRef[1] ~= nil
end

---Calls `method(owner, ...)` in protected mode. Errors are logged with their traceback, never raised.
---@param ... any
---@return boolean called false when the owner is gone
function Callback:invoke(...)
    local owner = self.ownerRef[1]
    if owner == nil then
        return false
    end
    local ok, err = xpcall(self.method, Runtime.traceback, owner, ...)
    if not ok then
        Log.error("handler failed: " .. tostring(err))
    end
    return true
end

return Callback
