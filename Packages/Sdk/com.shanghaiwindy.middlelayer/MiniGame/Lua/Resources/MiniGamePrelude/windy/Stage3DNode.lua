local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")

---One node of a windy.Stage3D: a pack prefab or a built-in shape.
---@class windy.Stage3DNode : windy.Object
---@field private stage integer
---@field private handle integer
---@field new fun(stage: integer, handle: integer): windy.Stage3DNode
local Stage3DNode = class("windy.Stage3DNode", Object)

---@param stage integer
---@param handle integer
function Stage3DNode:init(stage, handle)
    self.stage = stage
    self.handle = handle
end

---@return integer
function Stage3DNode:getHandle()
    return self.handle
end

---Position (stage coordinates) and rotation about +Y in radians. A bound node is placed by its binding instead.
---@param x number
---@param y number
---@param z number
---@param yaw number
function Stage3DNode:set(x, y, z, yaw)
    Runtime.host().stage3dSet(self.stage, self.handle, x, y, z, yaw)
end

---@param x number
---@param y number
---@param z number
function Stage3DNode:scale(x, y, z)
    Runtime.host().stage3dScale(self.stage, self.handle, x, y, z)
end

---Colour "#rrggbb[aa]" of the materials named `material` (nil = every material of the node).
---@param color string
---@param material string?
function Stage3DNode:color(color, material)
    Runtime.host().stage3dColor(self.stage, self.handle, color, material)
end

---Shows or hides the node (child nil) or every descendant whose name starts with `child`.
---@param child string?
---@param visible boolean
function Stage3DNode:visible(child, visible)
    Runtime.host().stage3dVisible(self.stage, self.handle, child, visible == true)
end

---Names a clip of the node's rig for this frame: the clip blends towards `weight` at `time` seconds; clips not named
---this frame blend towards zero. Weights are normalized. blend = seconds of the exponential blend (negative keeps).
---@param clip string
---@param time number
---@param weight number
---@param blend number
function Stage3DNode:pose(clip, time, weight, blend)
    Runtime.host().stage3dPose(self.stage, self.handle, clip, time, weight, blend)
end

---Length of a clip in seconds, 0 when the rig has no such clip.
---@param clip string
---@return number
function Stage3DNode:clipLength(clip)
    return Runtime.host().stage3dClip(self.stage, self.handle, clip)
end

---Redraws an "@arc" node as a dashed ballistic path (origin, velocity, gravity) over `seconds`.
---@param ox number
---@param oy number
---@param oz number
---@param vx number
---@param vy number
---@param vz number
---@param gravity number
---@param seconds number
function Stage3DNode:arc(ox, oy, oz, vx, vy, vz, gravity, seconds)
    Runtime.host().stage3dArc(self.stage, self.handle, ox, oy, oz, vx, vy, vz, gravity, seconds)
end

function Stage3DNode:remove()
    Runtime.host().stage3dRemove(self.stage, self.handle)
end

return Stage3DNode
