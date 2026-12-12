local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Json = require("windy.json")

local DIRTY_NONE = 0
local DIRTY_STYLE = 1
local DIRTY_ALL = 2
local WHITE = 0xFFFFFFFF
local ROW_STRIDE = 9
local RGB_MASK = 0xFFFFFF00
local SHORT_COLOR_LENGTH = 7
local LONG_COLOR_LENGTH = 9
local OPAQUE = 0xFF
local BYTE_BITS = 8

---@class windy.StageNodeStyle
---@field frame string? atlas frame name
---@field scaleX number? relative to the frame's size; negative mirrors
---@field scaleY number?
---@field color integer|string? tint 0xRRGGBBAA or "#rrggbb[aa]"
---@field depth number? added to y in a `sortY` layer
---@field visible boolean? false draws it with alpha 0

---A retained sprite of a windy.Stage. `set` and `style` only write Lua fields; the stage sends every changed node to
---the host in one `stageUpdate` at the end of the event being handled (or at `Stage:flush`).
---@class windy.StageNode : windy.Object
---@field private stage windy.Stage
---@field private id integer
---@field private x number
---@field private y number
---@field private rotation number
---@field private frameId integer
---@field private scaleX number
---@field private scaleY number
---@field private color integer
---@field private depth number
---@field private visible boolean
---@field private dirty integer
---@field private removed boolean
---@field new fun(stage: windy.Stage, id: integer): windy.StageNode
local StageNode = class("windy.StageNode", Object)

StageNode.DIRTY_NONE = DIRTY_NONE
StageNode.DIRTY_STYLE = DIRTY_STYLE
StageNode.DIRTY_ALL = DIRTY_ALL

---"#rrggbb" or "#rrggbbaa" → 0xRRGGBBAA; an integer passes through.
---@param color integer|string
---@return integer
local function toColor(color)
    if type(color) == "number" then
        return math.floor(color)
    end
    if type(color) == "string" and color:sub(1, 1) == "#" then
        local value = tonumber(color:sub(2), 16)
        if value ~= nil and #color == SHORT_COLOR_LENGTH then
            return (value << BYTE_BITS) | OPAQUE
        end
        if value ~= nil and #color == LONG_COLOR_LENGTH then
            return value
        end
    end
    error("windy.StageNode: bad color " .. tostring(color), 3)
end

---@param stage windy.Stage
---@param id integer
function StageNode:init(stage, id)
    self.stage = stage
    self.id = id
    self.x = 0
    self.y = 0
    self.rotation = 0
    self.frameId = 0
    self.scaleX = 1
    self.scaleY = 1
    self.color = WHITE
    self.depth = 0
    self.visible = true
    self.dirty = DIRTY_NONE
    self.removed = false
end

---The sprite id (for `Stage:camera`, `Stage:pick` results "#<id>").
---@return integer
function StageNode:getId()
    return self.id
end

---Moves the node; stops a running tween.
---@param x number
---@param y number
---@param rotation number? radians, clockwise; nil keeps it
function StageNode:set(x, y, rotation)
    if self.removed then
        return
    end
    self.x = x
    self.y = y
    if rotation ~= nil then
        self.rotation = rotation
    end
    if self.dirty == DIRTY_NONE then
        self.stage:markDirty(self)
    end
    self.dirty = DIRTY_ALL
end

---Changes the given fields only; a running tween keeps going.
---@param style windy.StageNodeStyle
function StageNode:style(style)
    if self.removed then
        return
    end
    if style.frame ~= nil then
        self.frameId = self.stage:frame(style.frame)
    end
    if style.scaleX ~= nil then
        self.scaleX = style.scaleX
    end
    if style.scaleY ~= nil then
        self.scaleY = style.scaleY
    end
    if style.color ~= nil then
        self.color = toColor(style.color)
    end
    if style.depth ~= nil then
        self.depth = style.depth
    end
    if style.visible ~= nil then
        self.visible = style.visible == true
    end
    if self.dirty == DIRTY_NONE then
        self.stage:markDirty(self)
        self.dirty = DIRTY_STYLE
    end
end

---Moves the node along points from where it is drawn; pending changes are sent first.
---@param points number[][] `{{x, y}, ...}`
---@param milliseconds integer
---@param ease windy.StageEase? default "linear"
function StageNode:tween(points, milliseconds, ease)
    if self.removed then
        return
    end
    self.stage:flush()
    local text, err = Json.encode(points)
    if text == nil then
        error("windy.StageNode: bad tween path: " .. tostring(err), 2)
    end
    local last = points[#points]
    if last ~= nil then
        self.x = last[1]
        self.y = last[2]
    end
    Runtime.host().stageTween(self.stage:getHandle(), self.id, text, milliseconds, ease or "linear")
end

---Removes the sprite; later calls on the node do nothing.
function StageNode:remove()
    if self.removed then
        return
    end
    self.removed = true
    self.dirty = DIRTY_NONE
    Runtime.host().stageRemove(self.stage:getHandle(), self.id)
end

---@return boolean
function StageNode:isRemoved()
    return self.removed
end

---Appends the node's stageUpdate row (ROW_STRIDE values) to values after index n; returns the new n.
---Used by Stage:flush.
---@param values number[]
---@param n integer
---@param nan number
---@return integer
function StageNode:writeRow(values, n, nan)
    local x, y, rotation = self.x, self.y, self.rotation
    if self.dirty ~= DIRTY_ALL then
        x, y, rotation = nan, nan, nan
    end
    local color = self.color
    if not self.visible then
        color = color & RGB_MASK
    end
    values[n + 1] = self.id
    values[n + 2] = x
    values[n + 3] = y
    values[n + 4] = rotation
    values[n + 5] = self.frameId
    values[n + 6] = self.scaleX
    values[n + 7] = self.scaleY
    values[n + 8] = color & WHITE
    values[n + 9] = self.depth
    self.dirty = DIRTY_NONE
    return n + ROW_STRIDE
end

return StageNode
