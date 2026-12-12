local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Json = require("windy.json")
local Stage3DNode = require("windy.Stage3DNode")

local NO_CONTAINER = 0

---A light of the stage shader.
---@class windy.Stage3DLight
---@field direction number[] {x, y, z} towards the light
---@field color string? "#rrggbb"
---@field intensity number?

---@class windy.Stage3DFog
---@field color string "#rrggbb"
---@field near number metres
---@field far number metres

---@class windy.Stage3DCameraConfig
---@field fov number? vertical degrees
---@field near number?
---@field far number?
---@field position number[]? {x, y, z}
---@field target number[]? {x, y, z}

---Rig settings of one pack prefab.
---@class windy.Stage3DPrefabConfig
---@field height number? the rest pose is scaled to this height (metres) with its lowest point on y = 0
---@field motionBone string? the bone whose horizontal travel the host cancels (root motion stays in place)

---The stage3dCreate config. Coordinates are glTF's: metres, right-handed, +Y up.
---@class windy.Stage3DConfig
---@field scene string? a pack prefab (Scene3D/<name>.prefab) spawned at the origin as node `scene`
---@field background string? "#rrggbb"
---@field fog windy.Stage3DFog?
---@field sun windy.Stage3DLight?
---@field fill windy.Stage3DLight?
---@field sky string? ambient from above
---@field ground string? ambient from below
---@field ambient number? ambient intensity (default 0.55)
---@field camera windy.Stage3DCameraConfig?
---@field renderScale number? 0.25..1 of the element's pixels
---@field maxHeight integer? render target height cap in pixels (default 1080)
---@field msaa integer? 1, 2 or 4
---@field prefabs table<string, windy.Stage3DPrefabConfig>?

---@class windy.Stage3DForecast
---@field frames string path of the frame array in the board
---@field time string path of a frame's time (seconds)
---@field origin string path of the board's wall-clock origin (server epoch, clockUnits)
---@field serverNow string? path of the board's send time (server epoch, clockUnits)
---@field clockUnits number? seconds per origin unit (default 0.001)
---@field timeUnits number? seconds per frame time unit (default 1)
---@field max integer? frames kept (default 160, at most 256)

---A node whose transform follows forecast channels; x / y / z / yaw are channel names or constants.
---@class windy.Stage3DNodeBinding
---@field node string the node name given to spawn
---@field x string|number?
---@field y string|number?
---@field z string|number?
---@field yaw string|number? radians about +Y
---@field smooth number? seconds of the correction decay after a new forecast (0 = jump)
---@field smoothFor number? correction lifetime (default 0.25 s)
---@field smoothMax number? larger corrections jump (default 3 m)

---@class windy.Stage3DBindings
---@field forecast windy.Stage3DForecast
---@field values table<string, string>? name -> board path (newest board)
---@field channels table<string, string>? name -> path inside a frame (numbers interpolated at the playhead)
---@field nodes windy.Stage3DNodeBinding[]?

---A C#-drawn 3D scene behind the pack's UI. Pack prefabs (built from GLB models) and built-in shapes ("@sphere",
---"@ring", "@disc", "@shadow", "@arc") become nodes; a room's forecast boards feed a timeline whose channels place bound
---nodes every frame without Lua. Lua reads channels, poses rigged nodes and moves the camera.
---Capability `windy.has("stage3d")`.
---@class windy.Stage3D : windy.Object
---@field private handle integer
---@field private luaRoom table? the Lua room (replay, hotseat) feeding the stage
---@field new fun(handle: integer): windy.Stage3D
local Stage3D = class("windy.Stage3D", Object)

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
function Stage3D:init(handle)
    self.handle = handle
end

---Creates a 3D stage inside the container (nil = the whole game area), drawn under the container's children.
---@param container windy.Element?
---@param config windy.Stage3DConfig|string the config or its JSON text
---@return windy.Stage3D? stage nil when the host could not create it
function Stage3D.create(container, config)
    local text, err = encodeArgument(config)
    if text == nil then
        error("windy.Stage3D: bad config: " .. tostring(err), 2)
    end
    local containerHandle = NO_CONTAINER
    if container ~= nil then
        containerHandle = container:getHandle()
    end
    local handle = Runtime.host().stage3dCreate(containerHandle, text)
    if handle == 0 then
        return nil
    end
    return Stage3D.new(handle)
end

---Replaces the bindings and clears the forecast.
---@param bindings windy.Stage3DBindings|string
---@return boolean ok
function Stage3D:bind(bindings)
    local text, err = encodeArgument(bindings)
    if text == nil then
        error("windy.Stage3D: bad bindings: " .. tostring(err), 2)
    end
    return Runtime.host().stage3dBind(self.handle, text) == true
end

---Sends that event of the room to the forecast instead of Lua ("board_state", "state_sync.boardState"). A Lua room
---(replay, hotseat; it has `attachStage`) pushes its frames with `push` instead.
---@param room windy.Room
---@param eventName string
---@return boolean ok
function Stage3D:feed(room, eventName)
    if room.attachStage ~= nil then
        if self.luaRoom ~= nil and self.luaRoom ~= room then
            self.luaRoom:detachStage(self)
        end
        self.luaRoom = room
        return room:attachStage(self, eventName) == true
    end
    return Runtime.host().stage3dFeed(self.handle, room:getHandle(), eventName) == true
end

---Stops every feed: the room's events reach Lua again.
function Stage3D:stopFeed()
    if self.luaRoom ~= nil then
        self.luaRoom:detachStage(self)
        self.luaRoom = nil
    end
    Runtime.host().stage3dFeed(self.handle, 0, nil)
end

---Feeds one board to the forecast, for rooms run in Lua (replay, hotseat). `eventName` is a feed name picking the
---board out of `data`; nil resets the forecast (a seek). Capability `windy.has("stage.push")`.
---@param eventName string?
---@param data table|string|nil the event data or its JSON text
---@return boolean accepted
function Stage3D:push(eventName, data)
    if eventName == nil then
        return Runtime.host().stage3dPush(self.handle, nil, nil) == true
    end
    local text, err = encodeArgument(data)
    if text == nil then
        error("windy.Stage3D: bad push data: " .. tostring(err), 2)
    end
    return Runtime.host().stage3dPush(self.handle, eventName, text) == true
end

---A channel at the playhead or a board value as a number (booleans 1 / 0, missing 0). Pseudo names: "$feeds",
---"$playhead", "$end", "$offset", "$frames".
---@param name string
---@return number
function Stage3D:number(name)
    return Runtime.host().stage3dNumber(self.handle, name)
end

---A channel at the playhead or a board value when it is a string.
---@param name string
---@return string?
function Stage3D:text(name)
    return Runtime.host().stage3dText(self.handle, name)
end

---0 null or missing, 1 number, 2 string, 3 boolean.
---@param name string
---@return integer
function Stage3D:kind(name)
    return Runtime.host().stage3dKind(self.handle, name)
end

---True when the value is a boolean true or a non-zero number.
---@param name string
---@return boolean
function Stage3D:flag(name)
    return Runtime.host().stage3dNumber(self.handle, name) ~= 0
end

---Spawns a pack prefab (Scene3D/<prefab>.prefab) or a built-in shape; a name lets bindings place it.
---@param prefab string
---@param name string?
---@return windy.Stage3DNode? node
function Stage3D:spawn(prefab, name)
    local node = Runtime.host().stage3dSpawn(self.handle, prefab, name)
    if node == 0 then
        return nil
    end
    return Stage3DNode.new(self.handle, node)
end

---Places the camera (stage coordinates) looking at the target; fov 0 keeps the field of view.
---@param px number
---@param py number
---@param pz number
---@param tx number
---@param ty number
---@param tz number
---@param fov number
function Stage3D:camera(px, py, pz, tx, ty, tz, fov)
    Runtime.host().stage3dCamera(self.handle, px, py, pz, tx, ty, tz, fov)
end

function Stage3D:destroy()
    if self.luaRoom ~= nil then
        self.luaRoom:detachStage(self)
        self.luaRoom = nil
    end
    Runtime.host().stage3dDestroy(self.handle)
end

return Stage3D
