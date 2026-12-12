local class = require("windy.class")
local Object = require("windy.Object")
local Log = require("windy.log")

---@alias windy.SessionCloseReason "left"|"room_deleted"|"room_full"|"version"|"lost"|"closed"

---@class windy.SessionScore
---@field points integer won in the match (negative when lost)
---@field gamePoints integer? the game's score now
---@field rank integer? on the game's leaderboard
---@field matchId string

---What a Session calls; every member is optional.
---@class windy.SessionListener
---@field onConnection fun(self: any, status: windy.RoomStatus)?
---@field onJoined fun(self: any, joined: windy.RoomJoined)?
---@field onRoomUpdate fun(self: any, update: table)?
---@field onState fun(self: any, event: string, data: table)? state_sync, board_state, command, command_sync
---@field onChat fun(self: any, chat: windy.RoomChat)?
---@field onEmote fun(self: any, emote: windy.RoomEmote)?
---@field onRematch fun(self: any, rematch: windy.RoomRematch)?
---@field onScore fun(self: any, score: windy.SessionScore)?
---@field onDeadline fun(self: any, deadline: windy.RoomDeadline?)?
---@field onRejected fun(self: any, code: string)? an action or message the server refused
---@field onClosed fun(self: any, reason: windy.SessionCloseReason)? once
---@field onEvent fun(self: any, event: string, data: any)? every other event

local STATE_EVENTS = { state_sync = true, board_state = true, command = true, command_sync = true }
-- Events a typed member handles; the rest go to onEvent.
local ROUTED = {
    room_update = true, chat_message = true, emote = true, rematch_status = true, score_update = true,
    error = true, move_error = true, chat_error = true, turn_timer = true,
    state_sync = true, board_state = true, command = true, command_sync = true,
}
local CLOSING_CODES = { room_deleted = "room_deleted", room_full = "room_full", version_mismatch = "version",
    game_update_required = "version", version_rejected = "version" }
local IGNORED_CODES = { game_already_started = true }

---One room's events turned into listener calls, for every room kind (online, watch, replay, hotseat). Replaces the
---per-game session classes: the game keeps its own sends on getRoom().
---@class windy.Session : windy.Object
---@field private room windy.Room
---@field private listener windy.SessionListener?
---@field private closed boolean
---@field private joined windy.RoomJoined?
---@field new fun(room: windy.Room): windy.Session
local Session = class("windy.Session", Object)

---@param room windy.Room
function Session:init(room)
    self.room = room
    self.closed = false
    room:onStatus(self, self.handleStatus)
    room:onJoined(self, self.handleJoined)
    room:onMessage(self, self.handleMessage)
    room:onError(self, self.handleError)
    room:onChat(self, self.handleChat)
    room:onEmote(self, self.handleEmote)
    room:onRematch(self, self.handleRematch)
    room:onDeadline(self, self.handleDeadline)
end

---@param listener windy.SessionListener?
function Session:setListener(listener)
    self.listener = listener
end

---@return windy.Room
function Session:getRoom()
    return self.room
end

---@return string?
function Session:getRole()
    return self.room:getRole()
end

---@return windy.RoomJoined?
function Session:getJoined()
    return self.joined
end

---Leaves the seat (player_exit) and closes; onClosed("left").
function Session:leave()
    self.room:leave()
    self:finish("left")
end

---Closes the connection without leaving: the seat is held for a rejoin. No further calls.
function Session:drop()
    self.closed = true
    self.listener = nil
    self.room:close()
end

---@private
---@param name string
function Session:call(name, ...)
    local listener = self.listener
    if listener == nil then
        return
    end
    local method = listener[name]
    if method ~= nil then
        method(listener, ...)
    end
end

---@private
---@param reason windy.SessionCloseReason
function Session:finish(reason)
    if self.closed then
        return
    end
    self.closed = true
    self:call("onClosed", reason)
end

---@private
---@param status windy.RoomStatus
function Session:handleStatus(status)
    self:call("onConnection", status)
    if status == "lost" then
        self:finish("lost")
    elseif status == "closed" then
        self:finish("closed")
    end
end

---@private
---@param joined windy.RoomJoined
function Session:handleJoined(joined)
    self.joined = joined
    self:call("onJoined", joined)
end

---@private
---@param code string
function Session:handleCode(code)
    if IGNORED_CODES[code] then
        return
    end
    local reason = CLOSING_CODES[code]
    if reason ~= nil then
        self:finish(reason)
        return
    end
    self:call("onRejected", code)
end

---@private
---@param err windy.RoomError
function Session:handleError(err)
    Log.warn("room error", err.code, err.message)
    if err.code == "transport_closed" or err.code == "join_timeout" then
        return
    end
    self:handleCode(err.code)
end

---@private
function Session:handleChat(chat)
    self:call("onChat", chat)
end

---@private
function Session:handleEmote(emote)
    self:call("onEmote", emote)
end

---@private
function Session:handleRematch(rematch)
    self:call("onRematch", rematch)
end

---@private
function Session:handleDeadline(deadline)
    self:call("onDeadline", deadline)
end

---@private
---@param event string
---@param data any
function Session:handleMessage(event, data)
    if not ROUTED[event] then
        self:call("onEvent", event, data)
        return
    end
    if type(data) ~= "table" then
        return
    end
    if STATE_EVENTS[event] then
        self:call("onState", event, data)
    elseif event == "room_update" then
        self:call("onRoomUpdate", data)
    elseif event == "score_update" then
        if type(data.points) == "number" then
            self:call("onScore", { points = math.floor(data.points), gamePoints = data.gamePoints, rank = data.rank,
                matchId = data.matchId })
        end
    elseif event == "error" or event == "move_error" or event == "chat_error" then
        if type(data.code) == "string" then
            self:handleCode(data.code)
        end
    end
end

return Session
