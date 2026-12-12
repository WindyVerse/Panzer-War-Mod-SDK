local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Dispatcher = require("windy.internal.Dispatcher")
local EventKind = require("windy.internal.EventKind")
local Callback = require("windy.internal.Callback")

---A running timer. Fires `method(owner, timer)`; cancel it with `cancel()`.
---@class windy.Timer : windy.Object, windy.HostEventTarget
---@field private handle integer
---@field private callback windy.Callback
---@field private repeating boolean
---@field private active boolean
---@field new fun(delaySeconds: number, repeatSeconds: number, owner: any, method: fun(owner: any, timer: windy.Timer), unscaled: boolean?): windy.Timer
local Timer = class("windy.Timer", Object)

---@param delaySeconds number
---@param repeatSeconds number 0 = fire once
---@param owner any
---@param method function
---@param unscaled boolean? true = real time, else the sandbox clock (windy.time)
function Timer:init(delaySeconds, repeatSeconds, owner, method, unscaled)
    self.callback = Callback.new(owner, method)
    self.repeating = repeatSeconds > 0
    local host = Runtime.host()
    if unscaled == true then
        self.handle = host.timerStartUnscaled(delaySeconds, repeatSeconds)
    else
        self.handle = host.timerStart(delaySeconds, repeatSeconds)
    end
    -- 0: the host refused (timer limit); the timer never fires.
    self.active = self.handle ~= 0
    if self.active then
        Dispatcher.registerTimer(self.handle, self)
    end
end

---@return boolean
function Timer:isActive()
    return self.active
end

---Stops the timer; safe to call more than once.
function Timer:cancel()
    if not self.active then
        return
    end
    self.active = false
    Dispatcher.releaseTimer(self.handle)
    Runtime.host().timerStop(self.handle)
end

---@param kind integer
---@param args table?
function Timer:onHostEvent(kind, args)
    local _ = args
    if kind ~= EventKind.Timer or not self.active then
        return
    end
    if not self.repeating then
        self.active = false
        Dispatcher.releaseTimer(self.handle)
    end
    if not self.callback:invoke(self) then
        self:cancel()
    end
end

return Timer
