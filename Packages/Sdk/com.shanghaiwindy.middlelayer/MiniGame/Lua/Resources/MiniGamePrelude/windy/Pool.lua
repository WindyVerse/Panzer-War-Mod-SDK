local class = require("windy.class")
local Object = require("windy.Object")

---Reuses objects instead of creating new ones every frame: take() returns a free one (or create()s one), give() resets
---it and keeps it for the next take.
---@class windy.Pool : windy.Object
---@field private create fun(): any
---@field private reset (fun(item: any))?
---@field private free any[]
---@field private active any[]
---@field private indexOf table<any, integer>
---@field new fun(create: (fun(): any), reset: (fun(item: any))?): windy.Pool
local Pool = class("windy.Pool", Object)

---@param create fun(): any
---@param reset (fun(item: any))?
function Pool:init(create, reset)
    if type(create) ~= "function" then
        error("Pool.new: a create function is required", 3)
    end
    self.create = create
    self.reset = reset
    self.free = {}
    self.active = {}
    self.indexOf = {}
end

---A free object, or a new one from create().
---@return any
function Pool:take()
    local item
    local freeCount = #self.free
    if freeCount > 0 then
        item = self.free[freeCount]
        self.free[freeCount] = nil
    else
        item = self.create()
    end
    local index = #self.active + 1
    self.active[index] = item
    self.indexOf[item] = index
    return item
end

---Returns a taken object (reset() runs on it). Giving one that is not taken does nothing.
---@param item any
function Pool:give(item)
    local index = self.indexOf[item]
    if index == nil then
        return
    end
    local last = #self.active
    local moved = self.active[last]
    self.active[index] = moved
    self.indexOf[moved] = index
    self.active[last] = nil
    self.indexOf[item] = nil
    if self.reset ~= nil then
        self.reset(item)
    end
    self.free[#self.free + 1] = item
end

---Calls fn(item) for every taken object, newest first; fn may give the item back.
---@param fn fun(item: any)
function Pool:each(fn)
    for i = #self.active, 1, -1 do
        local item = self.active[i]
        if item ~= nil then
            fn(item)
        end
    end
end

---Gives back every taken object.
function Pool:giveAll()
    for i = #self.active, 1, -1 do
        self:give(self.active[i])
    end
end

---Taken objects, and free ones kept for reuse.
---@return integer taken
---@return integer free
function Pool:size()
    return #self.active, #self.free
end

return Pool
