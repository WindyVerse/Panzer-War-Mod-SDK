local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Dispatcher = require("windy.internal.Dispatcher")
local EventKind = require("windy.internal.EventKind")
local Callback = require("windy.internal.Callback")
local Json = require("windy.json")

---@alias windy.InputMode "drag"|"point"

---@class windy.InputStreamOptions
---@field mode windy.InputMode "drag" moves the target by the pointer's movement, "point" puts it under the pointer
---@field hz integer samples per second while the target or `special` changed
---@field bounds number[] {x0, y0, x1, y1} the target stays inside (world units)
---@field start number[] {x, y} first target
---@field shiftScale number? keyboard speed multiplier with Shift held, 0..1 (default 1)
---@field keySpeed number? units per second of the arrow keys / WASD / left stick (default 400)

---@class windy.InputSample
---@field x number target in world units
---@field y number target in world units
---@field special integer presses of Space / gamepad South / a second tap within 300 ms, counted since the start
---@field active boolean the pointer or a key holds the target

---Pointer, keys and stick turned into a target point for a stage, sampled at a fixed rate. Idle targets send nothing.
---Capability `windy.has("input.stream")`.
---@class windy.InputStream : windy.Object, windy.HostEventTarget
---@field private handle integer
---@field private active boolean
---@field private sampleCallback windy.Callback?
---@field new fun(stage: windy.Stage, options: windy.InputStreamOptions): windy.InputStream
local InputStream = class("windy.InputStream", Object)

---@param stage windy.Stage
---@param options windy.InputStreamOptions
function InputStream:init(stage, options)
    local text, err = Json.encode(options)
    if text == nil then
        error("windy.InputStream: bad options: " .. tostring(err), 3)
    end
    self.handle = Runtime.host().inputStream(stage:getHandle(), text)
    self.active = self.handle ~= 0
    if self.active then
        Dispatcher.registerInput(self.handle, self)
    end
end

---Calls `method(owner, sample)` for every sample.
---@generic T
---@param owner T
---@param method fun(owner: T, sample: windy.InputSample)
function InputStream:onSample(owner, method)
    self.sampleCallback = Callback.new(owner, method)
end

---Moves the target (a respawn).
---@param x number
---@param y number
function InputStream:set(x, y)
    if self.active then
        Runtime.host().inputSet(self.handle, x, y)
    end
end

---@return boolean
function InputStream:isActive()
    return self.active
end

---Stops sampling; safe to call more than once.
function InputStream:stop()
    if not self.active then
        return
    end
    self.active = false
    Dispatcher.releaseInput(self.handle)
    Runtime.host().inputStop(self.handle)
end

---@return integer
function InputStream:getHandle()
    return self.handle
end

---@param kind integer
---@param args table?
function InputStream:onHostEvent(kind, args)
    if kind ~= EventKind.InputSample or args == nil or not self.active then
        return
    end
    if self.sampleCallback ~= nil then
        self.sampleCallback:invoke(args)
    end
end

return InputStream
