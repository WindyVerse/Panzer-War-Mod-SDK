local class = require("windy.class")
local Room = require("windy.Room")
local Time = require("windy.time")

---The rules of a hotseat game, the pack's stand-in for the server (the Chess app's LocalGameService). Both return the
---events the server would send; `handle` returns nil and an error code to refuse an action (delivered as move_error).
---@class windy.HotseatEngine
---@field start fun(self: windy.HotseatEngine, seats: string[]): windy.RoomFrame[]
---@field handle fun(self: windy.HotseatEngine, role: string, event: string, data: table): windy.RoomFrame[]?, string?

---A game for several people on one device (kind "hotseat"): the engine answers every action; the game switches the
---acting seat with setRole. Only `act` is taken.
---@class windy.HotseatRoom : windy.Room
---@field private engine windy.HotseatEngine
---@field private seats string[]
---@field private gameType string
---@field private pending windy.RoomFrame[]
---@field private flushTimer windy.Timer?
---@field new fun(engine: windy.HotseatEngine, options: {seats: string[], gameType: string}): windy.HotseatRoom
local HotseatRoom = class("windy.HotseatRoom", Room)

---@param engine windy.HotseatEngine
---@param options {seats: string[], gameType: string}
function HotseatRoom:init(engine, options)
    Room.init(self, "hotseat")
    if type(engine) ~= "table" or type(options) ~= "table" or type(options.seats) ~= "table" or #options.seats == 0 then
        error("windy.Room.hotseat: an engine and options.seats are required", 4)
    end
    self.engine = engine
    self.seats = options.seats
    self.gameType = options.gameType or ""
    self.role = options.seats[1]
    self.pending = {}
    Time.after(0, self, self.begin)
end

---@private
---@param timer windy.Timer
function HotseatRoom:begin(timer)
    local _ = timer
    if not self.open then
        return
    end
    -- The engine starts first, so an act() from the joined callback finds the game set up.
    local frames = self.engine:start(self.seats)
    self:setStatus("joined")
    self:deliverJoined({ roomId = "hotseat", role = self.role, gameType = self.gameType })
    self:deliverFrames(frames)
end

---@param feature windy.RoomFeature
---@return boolean
function HotseatRoom:can(feature)
    return self.open and feature == "act"
end

---The seat whose actions act() sends from now on.
---@param role string
function HotseatRoom:setRole(role)
    self.role = role
end

---@return string[]
function HotseatRoom:getSeats()
    return self.seats
end

---The engine handles the action as the current seat; its frames arrive on the next frame, like a server's answer.
---@param event string
---@param data table?
---@return boolean accepted
function HotseatRoom:act(event, data)
    if not self.open or self.status ~= "joined" then
        return false
    end
    local frames, err = self.engine:handle(self.role, event, data or {})
    if frames == nil then
        self.pending[#self.pending + 1] = { event = "move_error", data = { code = err or "invalid_move" } }
    else
        for _, frame in ipairs(frames) do
            self.pending[#self.pending + 1] = frame
        end
    end
    if self.flushTimer == nil then
        self.flushTimer = Time.after(0, self, self.flush)
    end
    return true
end

---@private
---@param timer windy.Timer
function HotseatRoom:flush(timer)
    local _ = timer
    self.flushTimer = nil
    local frames = self.pending
    self.pending = {}
    self:deliverFrames(frames)
end

function HotseatRoom:close()
    if not self.open then
        return
    end
    if self.flushTimer ~= nil then
        self.flushTimer:cancel()
        self.flushTimer = nil
    end
    self.pending = {}
    Room.close(self)
    self:fire("status", "closed")
end

function HotseatRoom:leave()
    self:close()
end

---Stage:feed with this room: the room pushes the feed's frames to the stage.
---@param stage any windy.Stage or windy.Stage3D
---@param eventName string "<event>" or "<event>.<member>"
---@return boolean
function HotseatRoom:attachStage(stage, eventName)
    return self:attachFeed(stage, eventName)
end

---@param stage any
function HotseatRoom:detachStage(stage)
    self:detachFeed(stage)
end

return HotseatRoom
