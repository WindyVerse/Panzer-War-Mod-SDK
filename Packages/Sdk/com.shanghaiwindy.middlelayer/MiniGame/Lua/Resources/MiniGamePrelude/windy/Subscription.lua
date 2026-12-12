local class = require("windy.class")
local Object = require("windy.Object")

---A handler connected to a `windy.Signal`. `cancel()` disconnects it; safe to call more than once.
---@class windy.Subscription : windy.Object
---@field private active boolean
---@field private onCancel fun(subscription: windy.Subscription)?
---@field new fun(onCancel: fun(subscription: windy.Subscription)?): windy.Subscription
local Subscription = class("windy.Subscription", Object)

---@package
---@param onCancel fun(subscription: windy.Subscription)?
function Subscription:init(onCancel)
    self.active = true
    self.onCancel = onCancel
end

---@return boolean
function Subscription:isActive()
    return self.active
end

---Disconnects the handler.
function Subscription:cancel()
    if not self.active then
        return
    end
    self.active = false
    local onCancel = self.onCancel
    self.onCancel = nil
    if onCancel ~= nil then
        onCancel(self)
    end
end

return Subscription
