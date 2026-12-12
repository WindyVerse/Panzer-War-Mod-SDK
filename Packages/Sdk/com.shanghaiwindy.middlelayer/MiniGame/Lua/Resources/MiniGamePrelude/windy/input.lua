local Runtime = require("windy.internal.Runtime")

---Held keys of the keyboard and gamepad, for games that read them every frame. Capability
---`has("input.keys")`.
---@class windy.Input
---@field Key windy.InputKey
local Input = {}

---@class windy.InputKey
---@field Left integer arrows / A / stick left
---@field Right integer
---@field Up integer
---@field Down integer
---@field Action integer Space / Enter / gamepad South
---@field A integer physical key
---@field D integer physical key
---@field W integer physical key
---@field S integer physical key
---@field LeftArrow integer physical key
---@field RightArrow integer physical key
---@field UpArrow integer physical key
---@field DownArrow integer physical key
Input.Key = { Left = 1, Right = 2, Up = 4, Down = 8, Action = 16,
    A = 32, D = 64, W = 128, S = 256, LeftArrow = 512, RightArrow = 1024, UpArrow = 2048, DownArrow = 4096 }

---Bit set of the held keys (windy.input.Key values added together); 0 when none or unsupported.
---@return integer
function Input.keys()
    local keys = Runtime.host().inputKeys
    if keys == nil then
        return 0
    end
    return keys()
end

---True when every key of `key` (a Key value or a sum) is held.
---@param key integer
---@return boolean
function Input.isDown(key)
    return Input.keys() & key == key
end

return Input