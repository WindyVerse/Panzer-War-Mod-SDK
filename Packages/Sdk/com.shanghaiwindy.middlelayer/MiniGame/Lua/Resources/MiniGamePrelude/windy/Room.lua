local class = require("windy.class")
local Object = require("windy.Object")
local Callback = require("windy.internal.Callback")
local Http = require("windy.Http")
local Log = require("windy.log")
local Time = require("windy.time")

---@alias windy.RoomStatus "connecting"|"joined"|"reconnecting"|"lost"|"closed"
---@alias windy.RoomDifficulty "easy"|"normal"|"hard"
---@alias windy.RoomKind "online"|"watch"|"replay"|"hotseat"
---@alias windy.RoomFeature "act"|"chat"|"emote"|"rematch"|"watchLink"|"leave"
---@alias windy.RoomDeadlineKind "turn"|"preparation"|"round"

---@class windy.RoomOptions
---@field server string server name from game.json
---@field gameType string
---@field isPublic boolean? create: list the room publicly (default false)
---@field difficulty windy.RoomDifficulty? practice: strength of the AI
---@field table string? create: the server's room `mode` of the game (Chess server: "solo", "coop", ...)
---@field gameVersion integer? the game compatibility version announced to the server (default 1; Thunder Fighter 10)
---@field setup table<string, string>? quick match / create: more request members the game reads

---@class windy.RoomJoined
---@field roomId string
---@field role string
---@field gameType string

---@class windy.RoomError
---@field code string
---@field message string

---@class windy.RoomChat
---@field role string the sender's seat, or "watcher"
---@field name string
---@field text string
---@field watcher boolean

---@class windy.RoomEmote
---@field role string
---@field name string
---@field id string

---@class windy.RoomRematch
---@field state "open"|"started"|"cancelled"
---@field required string[]
---@field accepted string[]
---@field seconds integer?
---@field next table?

---@class windy.RoomDeadline
---@field kind windy.RoomDeadlineKind
---@field at number windy.time.now() seconds
---@field role string?

---@class windy.RoomFrame
---@field event string
---@field data any

---A room: an online table, a watched one, a replay of a match record or a hotseat game on this device. Every kind has
---every method; `can(feature)` says what it takes. Created by the constructors below, never with new.
---@class windy.Room : windy.Object
---@field protected kind windy.RoomKind
---@field protected status windy.RoomStatus
---@field protected open boolean
---@field protected role string?
---@field protected deadline windy.RoomDeadline?
---@field private callbacks table<string, windy.Callback>
---@field private feeds {stage: any, event: string, member: string?, name: string}[]?
local Room = class("windy.Room", Object)

local CHAT_LIMIT = 200
local WATCHER = "watcher"

---@param kind windy.RoomKind
function Room:init(kind)
    self.kind = kind
    self.status = "connecting"
    self.open = true
    self.callbacks = {}
end

-- Constructors -------------------------------------------------------------------------------------------------------

---Joins a table the server picks for the player.
---@param options windy.RoomOptions
---@return windy.Room
function Room.quickMatch(options)
    return require("windy.OnlineRoom").new("quick", nil, options)
end

---Creates a room; the joined event carries its 6-character code.
---@param options windy.RoomOptions
---@return windy.Room
function Room.create(options)
    return require("windy.OnlineRoom").new("create", nil, options)
end

---Joins a room by its 6-character code.
---@param roomCode string
---@param options windy.RoomOptions
---@return windy.Room
function Room.join(roomCode, options)
    return require("windy.OnlineRoom").new("join", roomCode, options)
end

---Creates a room for one human against AI.
---@param options windy.RoomOptions
---@return windy.Room
function Room.practice(options)
    return require("windy.OnlineRoom").new("practice", nil, options)
end

---Splits a watch link: "<roomId>.<token>", a URL with `watch=<roomId>.<token>`, or {roomId, token}.
---@param link string|{roomId: string, token: string}
---@return string? roomId
---@return string? token
function Room.parseWatchLink(link)
    if type(link) == "table" then
        return link.roomId, link.token
    end
    if type(link) ~= "string" then
        return nil, nil
    end
    local value = link:match("[?&]watch=([%w%.%%]+)") or link
    value = value:gsub("%%2[Ee]", ".")
    local roomId, token = value:match("^(%w+)%.(%x+)$")
    return roomId, token
end

---Watches a table through a player's watch link (role "watcher": no actions; chat and leave).
---@param link string|{roomId: string, token: string}
---@param options windy.RoomOptions
---@return windy.Room
function Room.watch(link, options)
    local roomId, token = Room.parseWatchLink(link)
    if roomId == nil or token == nil then
        error("windy.Room.watch: not a watch link: " .. tostring(link), 2)
    end
    return require("windy.OnlineRoom").new("watch", roomId, options, token)
end

---Replays a match record (`match/1`, from Room.loadRecord) through the pack's adapter.
---@param record table
---@param adapter windy.ReplayAdapter
---@param options {role: string?, speed: number?}?
---@return windy.ReplayRoom
function Room.replay(record, adapter, options)
    return require("windy.ReplayRoom").new(record, adapter, options or {})
end

---A game for several people on this device; the pack's engine plays the server's part.
---@param engine windy.HotseatEngine
---@param options {seats: string[], gameType: string}
---@return windy.HotseatRoom
function Room.hotseat(engine, options)
    return require("windy.HotseatRoom").new(engine, options)
end

---Loads one match record (GET /api/matches/:matchId on a server of game.json, with the player's session or guest
---id). `method(owner, record, err)`: the record, or nil and an error ("not_found", "http_<status>", "network").
---@generic T
---@param server string
---@param matchId string
---@param owner T
---@param method fun(owner: T, record: table?, err: string?)
function Room.loadRecord(server, matchId, owner, method)
    if type(matchId) ~= "string" or not matchId:match("^[%w%-_]+$") then
        error("windy.Room.loadRecord: bad matchId", 2)
    end
    local loader = { callback = Callback.new(owner, method) }
    function loader.done(self, response)
        if response.status == 0 then
            self.callback:invoke(nil, "network")
        elseif response.status == 404 then
            self.callback:invoke(nil, "not_found")
        elseif not response.ok or type(response.json) ~= "table" then
            self.callback:invoke(nil, "http_" .. tostring(response.status))
        else
            self.callback:invoke(response.json, nil)
        end
    end
    Http.request({ method = "GET", server = server, path = "/api/matches/" .. matchId, useAccount = true },
        loader, loader.done)
    return loader
end

-- Callbacks ----------------------------------------------------------------------------------------------------------

---@private
function Room:setCallback(name, owner, method)
    self.callbacks[name] = Callback.new(owner, method)
end

---@protected
---@param name string
function Room:fire(name, ...)
    local callback = self.callbacks[name]
    if callback ~= nil then
        callback:invoke(...)
    end
end

---@generic T
---@param owner T
---@param method fun(owner: T, status: windy.RoomStatus)
function Room:onStatus(owner, method)
    self:setCallback("status", owner, method)
end

---@generic T
---@param owner T
---@param method fun(owner: T, joined: windy.RoomJoined)
function Room:onJoined(owner, method)
    self:setCallback("joined", owner, method)
end

---Every event (after the typed callbacks below). `data` is the decoded payload.
---@generic T
---@param owner T
---@param method fun(owner: T, event: string, data: any)
function Room:onMessage(owner, method)
    self:setCallback("message", owner, method)
end

---@generic T
---@param owner T
---@param method fun(owner: T, err: windy.RoomError)
function Room:onError(owner, method)
    self:setCallback("error", owner, method)
end

---@generic T
---@param owner T
---@param method fun(owner: T, chat: windy.RoomChat)
function Room:onChat(owner, method)
    self:setCallback("chat", owner, method)
end

---@generic T
---@param owner T
---@param method fun(owner: T, emote: windy.RoomEmote)
function Room:onEmote(owner, method)
    self:setCallback("emote", owner, method)
end

---@generic T
---@param owner T
---@param method fun(owner: T, rematch: windy.RoomRematch)
function Room:onRematch(owner, method)
    self:setCallback("rematch", owner, method)
end

---A turn, preparation or round deadline was set (nil: none any more).
---@generic T
---@param owner T
---@param method fun(owner: T, deadline: windy.RoomDeadline?)
function Room:onDeadline(owner, method)
    self:setCallback("deadline", owner, method)
end

-- Queries ------------------------------------------------------------------------------------------------------------

---@return windy.RoomKind
function Room:getKind()
    return self.kind
end

---@return windy.RoomStatus
function Room:getStatus()
    return self.status
end

---@return boolean
function Room:isOpen()
    return self.open
end

---The seat ("p1", ...), "watcher", or nil before joined.
---@return string?
function Room:getRole()
    return self.role
end

---@return windy.RoomDeadline?
function Room:getDeadline()
    return self.deadline
end

---Whether the room takes a feature now.
---@param feature windy.RoomFeature
---@return boolean
function Room:can(feature)
    local _ = feature
    return false
end

---The server's clock in epoch seconds (online and watch: measured; replay and hotseat: windy.time.now()).
---@return number
function Room:serverNow()
    return Time.now() + self:serverOffsetMs() / 1000
end

---@protected
---@return number
function Room:serverOffsetMs()
    return 0
end

-- Sends (refused unless the kind takes them) -------------------------------------------------------------------------

---@param event string
---@param data table?
---@return boolean accepted
function Room:act(event, data)
    local _, _ = event, data
    return false
end

---@param event string
---@param data table?
---@return boolean accepted
function Room:send(event, data)
    local _, _ = event, data
    return false
end

---@param event string
---@param data table
---@return integer sequence
function Room:sendInput(event, data)
    local _, _ = event, data
    return 0
end

---Room chat (at most 200 characters; longer text is cut).
---@param text string
---@return boolean accepted
function Room:chat(text)
    if not self:can("chat") or type(text) ~= "string" or text == "" then
        return false
    end
    if utf8 ~= nil and utf8.len(text) ~= nil and utf8.len(text) > CHAT_LIMIT then
        text = text:sub(1, utf8.offset(text, CHAT_LIMIT + 1) - 1)
    end
    return self:send("chat_message", { message = text })
end

---@param id string the pack's emote name ([a-z0-9_], up to 32)
---@return boolean accepted
function Room:emote(id)
    if not self:can("emote") or type(id) ~= "string" or not id:match("^[a-z0-9_]+$") or #id > 32 then
        return false
    end
    return self:send("emote", { id = id })
end

---Votes for a rematch at the same table.
---@return boolean accepted
function Room:rematch()
    if not self:can("rematch") then
        return false
    end
    return self:send("rematch_request", {})
end

---Asks for this player's watch link; `method(owner, link, url)` gets "<roomId>.<token>" and the share URL, or nil.
---@generic T
---@param owner T
---@param method fun(owner: T, link: string?, url: string?)
---@return boolean asked
function Room:requestWatchLink(owner, method)
    local _, _ = owner, method
    return false
end

---Leaves the seat (the server frees it; player_exit) and closes the room.
function Room:leave()
    self:close()
end

---Closes the room; no further events arrive. An online seat is kept for a rejoin until the server's grace ends.
function Room:close()
    if not self.open then
        return
    end
    self.open = false
    self.status = "closed"
end

-- Stage feeds of the Lua rooms (replay, hotseat); host rooms feed stages in C# and do not define attachStage ------

---Feeds a stage from this room: every frame with the feed's event goes to stage:push(feedName, data), where the feed
---name is "<event>" or "<event>.<member>" (the member of the payload). Lua rooms only (Stage:feed calls it).
---@protected
---@param stage any windy.Stage or windy.Stage3D
---@param feedName string
---@return boolean
function Room:attachFeed(stage, feedName)
    if type(feedName) ~= "string" or stage == nil then
        return false
    end
    local event, member = feedName:match("^([%w_]+)%.([%w_]+)$")
    if event == nil then
        event = feedName:match("^[%w_]+$")
    end
    if event == nil then
        return false
    end
    self:detachFeed(stage)
    if self.feeds == nil then
        self.feeds = {}
    end
    self.feeds[#self.feeds + 1] = { stage = stage, event = event, member = member, name = feedName }
    return true
end

---@protected
---@param stage any
function Room:detachFeed(stage)
    if self.feeds == nil then
        return
    end
    for i = #self.feeds, 1, -1 do
        if self.feeds[i].stage == stage then
            table.remove(self.feeds, i)
        end
    end
end

---A seek: every fed stage resets its timeline.
---@protected
function Room:resetFeeds()
    if self.feeds == nil then
        return
    end
    for _, feed in ipairs(self.feeds) do
        feed.stage:push(nil)
    end
end

---@private
---@param event string
---@param data any
function Room:pushFeeds(event, data)
    for _, feed in ipairs(self.feeds) do
        if feed.event == event then
            local value = data
            if feed.member ~= nil then
                value = nil
                if type(data) == "table" then
                    value = data[feed.member]
                end
            end
            if value ~= nil then
                feed.stage:push(feed.name, value)
            end
        end
    end
end

-- Delivery (subclasses) ----------------------------------------------------------------------------------------------

---@protected
---@param status windy.RoomStatus
function Room:setStatus(status)
    self.status = status
    self:fire("status", status)
    if status == "closed" then
        self.open = false
    end
end

---@protected
---@param joined windy.RoomJoined
function Room:deliverJoined(joined)
    self.role = joined.role
    self:fire("joined", joined)
end

---@protected
---@param code string
---@param message string
function Room:deliverError(code, message)
    self:fire("error", { code = code, message = message or "" })
end

---@protected
---@param deadline windy.RoomDeadline?
function Room:setDeadline(deadline)
    self.deadline = deadline
    self:fire("deadline", deadline)
end

---Server epoch milliseconds → windy.time.now() seconds.
---@protected
---@param serverMs number
---@return number
function Room:localTime(serverMs)
    return (serverMs - self:serverOffsetMs()) / 1000
end

---@protected
---@param data table
function Room:readDeadlines(data)
    if type(data) ~= "table" then
        return
    end
    local board = data.board
    local round = data.roundEndsAt
    if round == nil and type(board) == "table" then
        round = board.roundEndsAt
    end
    if type(data.preparationDeadline) == "number" then
        self:setDeadline({ kind = "preparation", at = self:localTime(data.preparationDeadline), role = self.role })
    elseif type(round) == "number" then
        self:setDeadline({ kind = "round", at = self:localTime(round) })
    end
end

---Fed stages first, then typed callbacks, then onMessage with every event.
---@protected
---@param event string
---@param data any
function Room:deliverEvent(event, data)
    if self.feeds ~= nil then
        self:pushFeeds(event, data)
    end
    if type(data) == "table" then
        if event == "chat_message" then
            local role = data.senderRole or ""
            self:fire("chat", { role = role, name = data.sender or "", text = data.message or "", watcher = role == WATCHER })
        elseif event == "emote" then
            self:fire("emote", { role = data.role or "", name = data.name or "", id = data.id or "" })
        elseif event == "rematch_status" then
            self:fire("rematch", {
                state = data.state,
                required = data.required or {},
                accepted = data.accepted or {},
                seconds = data.seconds,
                next = data.next,
            })
        elseif event == "turn_timer" then
            if type(data.seconds) == "number" and data.seconds > 0 then
                self:setDeadline({ kind = "turn", at = Time.now() + data.seconds, role = data.role })
            else
                self:setDeadline(nil)
            end
        elseif event == "state_sync" or event == "board_state" or event == "joined" then
            self:readDeadlines(data)
        end
    end
    self:fire("message", event, data)
end

---@protected
---@param frames windy.RoomFrame[]?
function Room:deliverFrames(frames)
    if type(frames) ~= "table" then
        return
    end
    for _, frame in ipairs(frames) do
        if not self.open then
            return
        end
        if type(frame) == "table" and type(frame.event) == "string" then
            self:deliverEvent(frame.event, frame.data or {})
        else
            Log.warn("room: a frame without event")
        end
    end
end

return Room
