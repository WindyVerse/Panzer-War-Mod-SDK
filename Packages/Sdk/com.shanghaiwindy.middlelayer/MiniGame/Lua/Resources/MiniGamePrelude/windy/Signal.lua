local class = require("windy.class")
local Object = require("windy.Object")
local Subscription = require("windy.Subscription")
local Callback = require("windy.internal.Callback")

---@class windy.SignalHandler
---@field callback windy.Callback
---@field subscription windy.Subscription

---An event inside a pack: handlers are (owner, method) pairs, called in the order they connected. The owner is held
---weakly; a handler whose owner was collected is dropped. An error in one handler is logged with its traceback and
---the others still run.
---@class windy.Signal : windy.Object
---@field private handlers windy.SignalHandler[]
---@field new fun(): windy.Signal
local Signal = class("windy.Signal", Object)

function Signal:init()
    self.handlers = {}
end

---Calls `method(owner, ...)` on every `emit(...)` until the returned subscription is cancelled.
---@generic T
---@param owner T
---@param method fun(owner: T, ...)
---@return windy.Subscription
function Signal:connect(owner, method)
    local handler = { callback = Callback.new(owner, method) }
    local signal = self
    handler.subscription = Subscription.new(function()
        signal:removeHandler(handler)
    end)
    self.handlers[#self.handlers + 1] = handler
    return handler.subscription
end

---Calls every connected handler with the arguments.
---@param ... any
function Signal:emit(...)
    local snapshot = {}
    for index, handler in ipairs(self.handlers) do
        snapshot[index] = handler
    end
    for _, handler in ipairs(snapshot) do
        if handler.subscription:isActive() then
            if not handler.callback:invoke(...) then
                handler.subscription:cancel()
            end
        end
    end
end

---Number of connected handlers.
---@return integer
function Signal:count()
    return #self.handlers
end

---Disconnects every handler.
function Signal:clear()
    local handlers = self.handlers
    self.handlers = {}
    for _, handler in ipairs(handlers) do
        handler.subscription:cancel()
    end
end

---@private
---@param handler windy.SignalHandler
function Signal:removeHandler(handler)
    for index, candidate in ipairs(self.handlers) do
        if candidate == handler then
            table.remove(self.handlers, index)
            return
        end
    end
end

return Signal
