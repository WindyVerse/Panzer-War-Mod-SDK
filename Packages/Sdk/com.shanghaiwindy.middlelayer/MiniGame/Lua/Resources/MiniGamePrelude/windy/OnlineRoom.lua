local class = require("windy.class")
local Room = require("windy.Room")
local Runtime = require("windy.internal.Runtime")
local Dispatcher = require("windy.internal.Dispatcher")
local EventKind = require("windy.internal.EventKind")
local Callback = require("windy.internal.Callback")
local Json = require("windy.json")
local Log = require("windy.log")
local Time = require("windy.time")

local WATCHER = "watcher"
local WATCH_URL = "https://chess.windyverse.net/?watch="

---A room on a server (kinds "online" and "watch"). The host owns the connection: it joins, keeps the heartbeat alive,
---resends and reconnects. Created by Room.quickMatch / create / join / practice / watch.
---@class windy.OnlineRoom : windy.Room, windy.HostEventTarget
---@field private handle integer
---@field private mode string
---@field private early windy.EarlyEvent[]
---@field private watchLinkCallbacks windy.Callback[]
---@field private watchedRole string?
---@field new fun(mode: string, roomCode: string?, options: windy.RoomOptions, watchToken: string?): windy.OnlineRoom
local OnlineRoom = class("windy.OnlineRoom", Room)

---@param mode string
---@param roomCode string?
---@param options windy.RoomOptions
---@param watchToken string?
function OnlineRoom:init(mode, roomCode, options, watchToken)
    local kind = "online"
    if mode == "watch" then
        kind = "watch"
    end
    Room.init(self, kind)
    self.mode = mode
    self.early = {}
    self.watchLinkCallbacks = {}
    ---@type table<string, any>
    local request = {
        server = options.server,
        gameType = options.gameType,
        mode = mode,
        roomCode = roomCode,
        watchToken = watchToken,
        difficulty = options.difficulty,
        isPublic = options.isPublic,
        table = options.table,
        gameVersion = options.gameVersion,
        setup = options.setup,
    }
    local text, err = Json.encode(request)
    if text == nil then
        error("windy.Room: bad options: " .. tostring(err), 4)
    end
    self.handle = Runtime.host().roomOpen(text)
    if self.handle == 0 then
        self.open = false
        self.status = "closed"
        return
    end
    self.early = Dispatcher.registerRoom(self.handle, self)
    if #self.early > 0 then
        Time.after(0, self, self.drainEarly)
    end
end

---@param feature windy.RoomFeature
---@return boolean
function OnlineRoom:can(feature)
    if not self.open then
        return false
    end
    if self.kind == "watch" then
        return feature == "chat" or feature == "leave"
    end
    if feature == "emote" then
        return self.status == "joined" and Runtime.host().roomSupports(self.handle, "emote") == true
    end
    return feature == "act" or feature == "chat" or feature == "rematch" or feature == "watchLink" or
        feature == "leave"
end

---@protected
---@return number
function OnlineRoom:serverOffsetMs()
    if self.handle == 0 then
        return 0
    end
    return Runtime.host().roomServerOffset(self.handle)
end

---Sends a player action. False while an earlier action still waits for the server's answer, and always when
---watching.
---@param event string
---@param data table?
---@return boolean accepted
function OnlineRoom:act(event, data)
    return self:transmit(event, data, true)
end

---Sends a message that is not a turn action (start_game, td_next_stage, ...). A watcher may send chat and leave only.
---@param event string
---@param data table?
---@return boolean accepted
function OnlineRoom:send(event, data)
    return self:transmit(event, data, false)
end

---@private
---@param event string
---@param data table?
---@param isAction boolean
---@return boolean
function OnlineRoom:transmit(event, data, isAction)
    if not self.open then
        return false
    end
    local payload = data
    if payload == nil then
        payload = {}
    end
    local text, err = Json.encode(payload)
    if text == nil then
        error("windy.Room: bad data: " .. tostring(err), 3)
    end
    return Runtime.host().roomSend(self.handle, event, text, isAction) == true
end

---Sends a real-time input packet on the room's input channel (one channel per event name). The host numbers the
---packets (`seq` is added), keeps at most four unacknowledged and resends. Capability "input.stream".
---@param event string
---@param data table payload without `seq`
---@return integer sequence
function OnlineRoom:sendInput(event, data)
    if not self.open or self.kind == "watch" then
        return 0
    end
    local text, err = Json.encode(data)
    if text == nil then
        error("windy.Room: bad input data: " .. tostring(err), 2)
    end
    return Runtime.host().roomSendInput(self.handle, event, text)
end

---@generic T
---@param owner T
---@param method fun(owner: T, link: string?, url: string?)
---@return boolean asked
function OnlineRoom:requestWatchLink(owner, method)
    if not self:can("watchLink") then
        return false
    end
    if not self:send("watch_link", {}) then
        return false
    end
    self.watchLinkCallbacks[#self.watchLinkCallbacks + 1] = Callback.new(owner, method)
    return true
end

---The seat a watcher sees ("p1", ...), nil when not watching.
---@return string?
function OnlineRoom:getWatchedRole()
    return self.watchedRole
end

---@return integer
function OnlineRoom:getHandle()
    return self.handle
end

function OnlineRoom:leave()
    if self.open then
        self:send("player_exit", {})
    end
    self:close()
end

function OnlineRoom:close()
    if not self.open then
        return
    end
    Room.close(self)
    self:answerWatchLinks(nil)
    Dispatcher.releaseRoom(self.handle)
    Runtime.host().roomClose(self.handle)
end

---@private
---@param link string?
function OnlineRoom:answerWatchLinks(link)
    local callbacks = self.watchLinkCallbacks
    self.watchLinkCallbacks = {}
    local url = nil
    if link ~= nil then
        url = WATCH_URL .. link
    end
    for _, callback in ipairs(callbacks) do
        callback:invoke(link, url)
    end
end

---@private
---@param timer windy.Timer
function OnlineRoom:drainEarly(timer)
    local _ = timer
    local queued = self.early
    self.early = {}
    for _, event in ipairs(queued) do
        self:onHostEvent(event.kind, event.args)
    end
end

---@param kind integer
---@param args table?
function OnlineRoom:onHostEvent(kind, args)
    if args == nil then
        return
    end
    if kind == EventKind.RoomStatus then
        local status = args.status
        local wasOpen = self.open
        self:setStatus(status)
        if status == "closed" and wasOpen then
            self:answerWatchLinks(nil)
            Dispatcher.releaseRoom(self.handle)
        end
    elseif kind == EventKind.RoomJoined then
        local joined = { roomId = args.roomId, role = args.role, gameType = args.gameType }
        self:deliverJoined(joined)
        if args.json ~= nil then
            local data = Json.decode(args.json)
            if type(data) == "table" and self.kind ~= "watch" then
                self:readDeadlines(data)
            end
        end
    elseif kind == EventKind.RoomMessage then
        local event = args.event
        local data, err = Json.decode(args.json)
        if err ~= nil then
            Log.error("room: bad payload of '" .. tostring(event) .. "': " .. err)
            return
        end
        if data == nil then
            data = {}
        end
        if event == "watch_link" and type(data) == "table" and data.roomId ~= nil and data.token ~= nil then
            self:answerWatchLinks(tostring(data.roomId) .. "." .. tostring(data.token))
        elseif event == "watching" and type(data) == "table" then
            self.watchedRole = data.role
        end
        self:deliverEvent(event, data)
    elseif kind == EventKind.RoomError then
        self:deliverError(args.code, args.message)
    end
end

OnlineRoom.WATCHER = WATCHER

return OnlineRoom
