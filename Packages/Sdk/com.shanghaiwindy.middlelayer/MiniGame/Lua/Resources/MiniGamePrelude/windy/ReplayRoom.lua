local class = require("windy.class")
local Room = require("windy.Room")
local Time = require("windy.time")

---Turns a match record into room events, the pack's half of a replay (the Chess app's ReplayGameService): `seek`
---rebuilds the view at a step (usually one state_sync), `advance` moves from step - 1 to step.
---@class windy.ReplayAdapter
---@field length fun(self: windy.ReplayAdapter): integer the number of steps (record actions)
---@field seek fun(self: windy.ReplayAdapter, step: integer): windy.RoomFrame[]
---@field advance fun(self: windy.ReplayAdapter, step: integer): windy.RoomFrame[]

local DEFAULT_STEP_SECONDS = 1
local MIN_SPEED = 0.25
local MAX_SPEED = 8

---A replay of a match record (kind "replay"): joins at once as the record's seat, then plays the adapter's frames
---step by step. Nothing is sent; `can` is false for everything.
---@class windy.ReplayRoom : windy.Room
---@field private record table
---@field private adapter windy.ReplayAdapter
---@field private cursor integer
---@field private length integer
---@field private speed number
---@field private timer windy.Timer?
---@field private playing boolean
---@field new fun(record: table, adapter: windy.ReplayAdapter, options: {role: string?, speed: number?}): windy.ReplayRoom
local ReplayRoom = class("windy.ReplayRoom", Room)

---@param record table
---@param adapter windy.ReplayAdapter
---@param options {role: string?, speed: number?}
function ReplayRoom:init(record, adapter, options)
    Room.init(self, "replay")
    if type(record) ~= "table" or type(adapter) ~= "table" then
        error("windy.Room.replay: a record and an adapter are required", 4)
    end
    self.record = record
    self.adapter = adapter
    self.cursor = 0
    self.length = adapter:length()
    self.speed = 1
    self.playing = false
    if type(options.speed) == "number" then
        self:setSpeed(options.speed)
    end
    local role = options.role
    if role == nil and type(record.seats) == "table" and type(record.seats[1]) == "table" then
        role = record.seats[1].role
    end
    self.role = role or "p1"
    Time.after(0, self, self.begin)
end

---@private
---@param timer windy.Timer
function ReplayRoom:begin(timer)
    local _ = timer
    if not self.open then
        return
    end
    self:setStatus("joined")
    self:deliverJoined({ roomId = tostring(self.record.roomId or "replay"), role = self.role,
        gameType = tostring(self.record.gameType or "") })
    self:deliverFrames(self.adapter:seek(0))
end

---@return table record the match/1 record being replayed
function ReplayRoom:getRecord()
    return self.record
end

---@return integer
function ReplayRoom:getStep()
    return self.cursor
end

---@return integer
function ReplayRoom:getLength()
    return self.length
end

---@return boolean
function ReplayRoom:isPlaying()
    return self.playing
end

---Steps on its own, one step per second at speed 1.
function ReplayRoom:play()
    if not self.open or self.playing then
        return
    end
    if self.cursor >= self.length then
        self:seek(0)
    end
    self.playing = true
    self:schedule()
end

function ReplayRoom:pause()
    self.playing = false
    self:cancelTimer()
end

---One step forward (or back with -1); pauses.
---@param delta integer?
function ReplayRoom:stepBy(delta)
    self:pause()
    local by = delta or 1
    if by == 1 then
        self:advanceOne()
    else
        self:seek(self.cursor + by)
    end
end

---One step forward; pauses.
function ReplayRoom:step()
    self:stepBy(1)
end

---Jumps to a step (0 = the start): the adapter rebuilds the view there.
---@param step integer
function ReplayRoom:seek(step)
    if not self.open then
        return
    end
    local target = math.max(0, math.min(self.length, math.floor(step)))
    self.cursor = target
    self:resetFeeds()
    self:deliverFrames(self.adapter:seek(target))
end

---@param speed number 0.25 .. 8
function ReplayRoom:setSpeed(speed)
    self.speed = math.max(MIN_SPEED, math.min(MAX_SPEED, speed))
    if self.playing then
        self:cancelTimer()
        self:schedule()
    end
end

---@return number
function ReplayRoom:getSpeed()
    return self.speed
end

function ReplayRoom:close()
    if not self.open then
        return
    end
    self:pause()
    Room.close(self)
    self:fire("status", "closed")
end

function ReplayRoom:leave()
    self:close()
end

---Stage:feed with this room: the room pushes the feed's frames to the stage.
---@param stage any windy.Stage or windy.Stage3D
---@param eventName string "<event>" or "<event>.<member>"
---@return boolean
function ReplayRoom:attachStage(stage, eventName)
    return self:attachFeed(stage, eventName)
end

---@param stage any
function ReplayRoom:detachStage(stage)
    self:detachFeed(stage)
end

---@private
function ReplayRoom:advanceOne()
    if not self.open or self.cursor >= self.length then
        return false
    end
    self.cursor = self.cursor + 1
    self:deliverFrames(self.adapter:advance(self.cursor))
    return true
end

---@private
function ReplayRoom:schedule()
    self.timer = Time.after(DEFAULT_STEP_SECONDS / self.speed, self, self.onTick)
end

---@private
function ReplayRoom:cancelTimer()
    if self.timer ~= nil then
        self.timer:cancel()
        self.timer = nil
    end
end

---@private
---@param timer windy.Timer
function ReplayRoom:onTick(timer)
    local _ = timer
    self.timer = nil
    if not self.playing then
        return
    end
    if not self:advanceOne() or self.cursor >= self.length then
        self.playing = false
        return
    end
    self:schedule()
end

return ReplayRoom
