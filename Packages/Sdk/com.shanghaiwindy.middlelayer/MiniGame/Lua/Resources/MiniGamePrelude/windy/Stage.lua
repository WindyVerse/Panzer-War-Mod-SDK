local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Json = require("windy.json")
local Dispatcher = require("windy.internal.Dispatcher")
local StageNode = require("windy.StageNode")

local KIND_2D = "2d"
local NO_CONTAINER = 0
local NAN = 0 / 0

---Stages with nodes changed since their last flush.
---@type table<windy.Stage, boolean>
local dirtyStages = {}

---@class windy.StageFxConfig
---@field frames string[] frame names of the stage atlas
---@field fps number
---@field layer integer 0..15
---@field scale number? default 1 (times the `size` of each effect)

---@class windy.StageConfig
---@field world number[] {width, height} in world units, origin top left, y down
---@field atlas string folder `Art/Stage/<atlas>/` of the pack
---@field background string? "#rrggbb" of the letterbox and the field
---@field pixelsPerUnit number? sprites are drawn at their pixel size divided by this (default 1)
---@field fx table<string, windy.StageFxConfig>? effects by kind name
---@field atlases string[]? up to 4 more atlas folders whose frames the stage also draws (a baked map)
---@field sortY integer[]? layers drawn in order of y plus each object's depth (stageStyle)

---@class windy.StageTime
---@field field string path of the snapshot time
---@field seconds number seconds per time unit

---@class windy.StageList
---@field name string
---@field path string path of the array in the snapshot
---@field id string id field of an entity (number or string)
---@field x string? field names; a list named in `extensions.barrage.planLists` takes its position from the plan
---@field y string?
---@field vx string? units per second
---@field vy string?
---@field rotation string? an entity field (radians) or "velocity"
---@field frame string sprite name with up to two `{field}` placeholders
---@field fallbackFrame string?
---@field layer integer 0..15
---@field scale number? default 1
---@field max integer buffer size
---@field interpolate boolean? default true

---@class windy.StageSway
---@field amplitude number
---@field period number seconds
---@field phaseStep number? radians per slot
---@field sweep number? units per second

---@class windy.StagePlan
---@field path string path of the plan array in the snapshot
---@field id string
---@field x string
---@field y string
---@field bornAt string
---@field fields table<string, string>? plan fields exposed to the list `frame` placeholders (name -> plan field)
---@field speedKey string?
---@field speedScale string?
---@field speeds table<string, number>? by speedKey value, "*" = default
---@field swayKey string?
---@field slot string?
---@field sways table<string, windy.StageSway>? by swayKey value, "*" = default
---@field stopKey string? the entity stops at `stopY` when this field is not null
---@field stopY number?
---@field clampX number[]? {min, max}

---Capability `windy.has("stage.ext.barrage")`.
---@class windy.StageBarrageExtension
---@field plans table<string, windy.StagePlan>?
---@field planLists table<string, string>? list name -> plan name; such a list takes its position from the plan
---@field barrage table? the scripted bullet patterns (windy.d.lua windy.StageBarrage)

---@class windy.StageExtensions
---@field barrage windy.StageBarrageExtension?

---@class windy.StageBindings
---@field time windy.StageTime
---@field values table<string, string>? name -> path of a scalar of the newest snapshot
---@field lists windy.StageList[]
---@field extensions windy.StageExtensions? genre blocks; an unknown name fails the bind.

---@alias windy.StageEase "linear"|"in"|"out"|"inOut"

---@class windy.StageTextStyle
---@field font "body"|"title"|"mono"? default "body" ("mono" uses the body face until a monospace one ships)
---@field size number? world units, default 16
---@field align "left"|"center"|"right"? which side of the text sits on x (default "center"); y is its middle
---@field color string? "#rrggbb[aa]", default white
---@field layer integer? 0..15 among labels (all labels draw above every sprite)
---@field outline number? world units (0 = none, at most `size`)
---@field outlineColor string? "#rrggbb[aa]", default "#000000cc"

---A C#-drawn 2D field inside a UI element for real-time games. Bind once which snapshot lists become which sprites,
---feed a room's snapshot event to it, and the host interpolates and draws every frame without calling Lua.
---Capability `windy.has("stage")`.
---@class windy.Stage : windy.Object
---@field private handle integer
---@field private dirtyNodes windy.StageNode[]
---@field private dirtyCount integer
---@field private flushValues number[]
---@field private flushLength integer
---@field private flushes integer stageUpdate calls made by flush (the RuntimeTest pack reads it)
---@field private frameIds table<string, integer>
---@field private textStyles table<table, string>
---@field private luaRoom table? the Lua room (replay, hotseat) feeding the stage
---@field new fun(handle: integer): windy.Stage
local Stage = class("windy.Stage", Object)

---A table is encoded here; a string is JSON text the pack encoded earlier.
---@param value table|string
---@return string? text
---@return string? err
local function encodeArgument(value)
    if type(value) == "string" then
        return value, nil
    end
    return Json.encode(value)
end

---@param handle integer
function Stage:init(handle)
    self.handle = handle
    self.dirtyNodes = {}
    self.dirtyCount = 0
    self.flushValues = {}
    self.flushLength = 0
    self.flushes = 0
    self.frameIds = {}
    self.textStyles = setmetatable({}, { __mode = "k" })
    self.luaRoom = nil
end

---Creates a stage inside the container; nil container = the whole game area.
---@param container windy.Element?
---@param config windy.StageConfig|string the config or its JSON text
---@return windy.Stage? stage nil when the host could not create it (capability missing or limit reached)
function Stage.create(container, config)
    local text, err = encodeArgument(config)
    if text == nil then
        error("windy.Stage: bad config: " .. tostring(err), 2)
    end
    local containerHandle = NO_CONTAINER
    if container ~= nil then
        containerHandle = container:getHandle()
    end
    local handle = Runtime.host().stageCreate(containerHandle, KIND_2D, text)
    if handle == 0 then
        return nil
    end
    return Stage.new(handle)
end

---Replaces the bindings and clears the timeline.
---@param bindings windy.StageBindings|string the bindings or their JSON text
---@return boolean ok false when the host rejected the bindings (see the log)
function Stage:bind(bindings)
    local text, err = encodeArgument(bindings)
    if text == nil then
        error("windy.Stage: bad bindings: " .. tostring(err), 2)
    end
    return Runtime.host().stageBind(self.handle, text) == true
end

---Sends that event of the room to the stage's timeline instead of Lua. A stage takes up to two events of one room
---(a third replaces the oldest; another room replaces all). "<event>.<member>" feeds the object under that top-level
---member of the event's data, e.g. "state_sync.boardState"; the whole event then no longer reaches Lua. Stop with `stopFeed`.
---A Lua room (replay, hotseat; it has `attachStage`) pushes its frames with `push` instead.
---@param room windy.Room
---@param eventName string
---@return boolean ok
function Stage:feed(room, eventName)
    if room.attachStage ~= nil then
        if self.luaRoom ~= nil and self.luaRoom ~= room then
            self.luaRoom:detachStage(self)
        end
        self.luaRoom = room
        return room:attachStage(self, eventName) == true
    end
    return Runtime.host().stageFeed(self.handle, room:getHandle(), eventName) == true
end

---The room's events reach Lua again.
---@param room windy.Room
function Stage:stopFeed(room)
    if room.attachStage ~= nil then
        room:detachStage(self)
        if self.luaRoom == room then
            self.luaRoom = nil
        end
        return
    end
    Runtime.host().stageFeed(self.handle, room:getHandle(), nil)
end

---Feeds one snapshot to the timeline, for rooms run in Lua (replay, hotseat). `eventName` is a feed name
---("board_state", "state_sync.boardState") picking the snapshot out of `data`; nil resets the timeline (a seek).
---Capability `windy.has("stage.push")`.
---@param eventName string?
---@param data table|string|nil the event data or its JSON text
---@return boolean accepted
function Stage:push(eventName, data)
    if eventName == nil then
        return Runtime.host().stagePush(self.handle, nil, nil) == true
    end
    local text, err = encodeArgument(data)
    if text == nil then
        error("windy.Stage: bad push data: " .. tostring(err), 2)
    end
    return Runtime.host().stagePush(self.handle, eventName, text) == true
end

---A `values` entry of the newest snapshot.
---@param name string
---@return number|string|boolean|nil
function Stage:value(name)
    return Runtime.host().stageValue(self.handle, name)
end

---A Lua-owned sprite.
---@param frame string
---@param x number
---@param y number
---@param layer integer
---@return integer id
function Stage:spawn(frame, x, y, layer)
    return Runtime.host().stageSpawn(self.handle, frame, x, y, layer)
end

---@param id integer
---@param x number
---@param y number
---@param rotation number radians, clockwise
---@param frame string? nil keeps the frame
function Stage:set(id, x, y, rotation, frame)
    Runtime.host().stageSet(self.handle, id, x, y, rotation, frame)
end

---Moves many objects with one call.
---@param values number[] flat `{id, x, y, rotation, id, x, y, rotation, ...}`
function Stage:setMany(values)
    Runtime.host().stageSetMany(self.handle, values)
end

---The id of a frame name for `update` (0 for an empty name); cached per stage.
---@param frame string
---@return integer
function Stage:frame(frame)
    local id = self.frameIds[frame]
    if id == nil then
        id = Runtime.host().stageFrame(self.handle, frame)
        self.frameIds[frame] = id
    end
    return id
end

---A retained sprite: change it with `set` / `style`; the stage sends all changes in one call at the end of the
---event being handled.
---@param frame string
---@param layer integer 0..15
---@return windy.StageNode? node nil when the stage is full (1024 objects)
function Stage:node(frame, layer)
    local id = Runtime.host().stageSpawn(self.handle, frame, 0, 0, layer)
    if id == 0 then
        return nil
    end
    return StageNode.new(self, id)
end

---Called by windy.StageNode when it changes.
---@param node windy.StageNode
function Stage:markDirty(node)
    local count = self.dirtyCount + 1
    self.dirtyCount = count
    self.dirtyNodes[count] = node
    dirtyStages[self] = true
end

---Sends the changed nodes now (one stageUpdate). Runs by itself at the end of every event.
function Stage:flush()
    local count = self.dirtyCount
    if count == 0 then
        return
    end
    local nodes = self.dirtyNodes
    local values = self.flushValues
    local n = 0
    for i = 1, count do
        local node = nodes[i]
        nodes[i] = nil
        if not node:isRemoved() then
            n = node:writeRow(values, n, NAN)
        end
    end
    for i = n + 1, self.flushLength do
        values[i] = nil
    end
    self.flushLength = n
    self.dirtyCount = 0
    dirtyStages[self] = nil
    if n > 0 then
        self.flushes = self.flushes + 1
        Runtime.host().stageUpdate(self.handle, values)
    end
end

---Flushes every stage with changed nodes (registered with the dispatcher).
local function flushAll()
    local stage = next(dirtyStages)
    while stage ~= nil do
        stage:flush()
        dirtyStages[stage] = nil
        stage = next(dirtyStages)
    end
end

---A text label above every sprite at world x, y, moved with the camera. The same id updates it; nil text removes it.
---A style table is encoded once and remembered: pass another table (or a JSON string) to change the style.
---Capability `windy.has("stage.text")`.
---@param id string|integer
---@param text string|number|nil
---@param x number
---@param y number
---@param style windy.StageTextStyle|string|nil
function Stage:text(id, text, x, y, style)
    local styleText = nil
    if type(style) == "string" then
        styleText = style
    elseif style ~= nil then
        styleText = self.textStyles[style]
        if styleText == nil then
            local err
            styleText, err = Json.encode(style)
            if styleText == nil then
                error("windy.Stage: bad text style: " .. tostring(err), 2)
            end
            self.textStyles[style] = styleText
        end
    end
    local value = nil
    if text ~= nil then
        value = tostring(text)
    end
    Runtime.host().stageText(self.handle, tostring(id), value, x or 0, y or 0, styleText)
end

---Size relative to the frame's default (negative scaleX mirrors), tint 0xRRGGBBAA multiplied into the sprite (alpha
---is the opacity; 0 hides it) and depth added to y in a `sortY` layer.
---@param id integer
---@param scaleX number
---@param scaleY number
---@param color integer
---@param depth number
function Stage:style(id, scaleX, scaleY, color, depth)
    Runtime.host().stageStyle(self.handle, id, scaleX, scaleY, color, depth)
end

---Moves, re-frames and styles many objects with one call.
---@param values number[] flat `{id, x, y, rotation, frameId (0 keeps), scaleX, scaleY, color, depth, ...}`
function Stage:update(values)
    Runtime.host().stageUpdate(self.handle, values)
end

---@param id integer
function Stage:remove(id)
    Runtime.host().stageRemove(self.handle, id)
end

---Moves an object along a path of points.
---@param id integer
---@param points number[][] `{{x, y}, ...}`
---@param milliseconds integer
---@param ease windy.StageEase? default "linear"
function Stage:tween(id, points, milliseconds, ease)
    local text, err = Json.encode(points)
    if text == nil then
        error("windy.Stage: bad tween path: " .. tostring(err), 2)
    end
    Runtime.host().stageTween(self.handle, id, text, milliseconds, ease or "linear")
end

---Plays an effect of the stage config (pooled).
---@param kind string
---@param x number
---@param y number
---@param size number 1 = the frame's own size
function Stage:fx(kind, x, y, size)
    Runtime.host().stageFx(self.handle, kind, x, y, size)
end

---@param follow string|integer|nil keep this centred (clamped to the world): an object id, "#<id>" or "<list>:<id>"
---(the forms of `pick`); nil or 0 = free
---@param shake number amplitude in units, decays over 300 ms
---@param zoom number 1 = fit
function Stage:camera(follow, shake, zoom)
    if type(follow) == "number" then
        if follow == 0 then
            follow = nil
        else
            follow = "#" .. tostring(math.floor(follow))
        end
    end
    Runtime.host().stageCamera(self.handle, follow, shake or 0, zoom or 0)
end

---Scrolling scene behind everything: Art/Stage/<atlas>/scenes/<id>.json (the Chess client's scene.json format),
---cross-faded over 0.8 s from the one shown before. The same id and variant again change nothing.
---@param id string? nil clears it
---@param variant integer? background of the scene's list (0-based, wrapped); default 0
function Stage:backdrop(id, variant)
    Runtime.host().stageBackdrop(self.handle, id, math.floor(variant or 0))
end

---What is under an element-local pixel.
---@param x number
---@param y number
---@return string? hit "<list>:<id>" of a bound entity, "#<id>" of a Lua-owned object, nil for nothing
function Stage:pick(x, y)
    return Runtime.host().stagePick(self.handle, x, y)
end

---Makes a bound entity follow an input stream's target locally at `speed` units per second (it snaps to the snapshot
---when more than 220 units away). A nil input switches that off. (`local` is a Lua keyword, hence the name.)
---@param list string
---@param id string|number
---@param input windy.InputStream?
---@param speed number units per second
function Stage:setLocal(list, id, input, speed)
    local inputHandle = 0
    if input ~= nil then
        inputHandle = input:getHandle()
    end
    Runtime.host().stageLocal(self.handle, list, id, inputHandle, speed)
end

---Removes the stage and everything on it.
function Stage:destroy()
    for i = 1, self.dirtyCount do
        self.dirtyNodes[i] = nil
    end
    self.dirtyCount = 0
    dirtyStages[self] = nil
    if self.luaRoom ~= nil then
        self.luaRoom:detachStage(self)
        self.luaRoom = nil
    end
    Runtime.host().stageDestroy(self.handle)
end

---@return integer
function Stage:getHandle()
    return self.handle
end

Dispatcher.addAfterDispatch(flushAll)

return Stage
