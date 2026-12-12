local class = require("windy.class")
local Object = require("windy.Object")

-- xoshiro256** seeded by SplitMix64, bit-exact with Simulation/src/MiniGame.Core/Random/Xoshiro.cs. Lua 5.3 integers are
-- 64-bit and wrap on overflow; >> is a logical shift.

local FNV_OFFSET = 0xcbf29ce484222325
local FNV_PRIME = 0x100000001b3
local SPLITMIX_GAMMA = 0x9e3779b97f4a7c15
local SPLITMIX_MUL1 = 0xbf58476d1ce4e5b9
local SPLITMIX_MUL2 = 0x94d049bb133111eb
local FLOAT_UNIT = 1.0 / 9007199254740992.0

---@param x integer
---@param k integer
---@return integer
local function rotl(x, k)
    return (x << k) | (x >> (64 - k))
end

---@param text string
---@return integer
local function fnv1a(text)
    local hash = FNV_OFFSET
    for i = 1, #text do
        hash = (hash ~ text:byte(i)) * FNV_PRIME
    end
    return hash
end

---Number of bits needed for x (x >= 0, unsigned).
---@param x integer
---@return integer
local function bitLength(x)
    local bits = 0
    while x ~= 0 do
        bits = bits + 1
        x = x >> 1
    end
    return bits
end

---A seeded random sequence that gives the same numbers on every client and on the C# side.
---@class windy.Random : windy.Object
---@field private s0 integer
---@field private s1 integer
---@field private s2 integer
---@field private s3 integer
---@field new fun(seed: integer|string): windy.Random
local Random = class("windy.Random", Object)

---@param seed integer|string an integer, or a string hashed with FNV-1a 64
function Random:init(seed)
    if type(seed) == "string" then
        seed = fnv1a(seed)
    elseif math.type(seed) ~= "integer" then
        error("Random.new: the seed must be an integer or a string", 3)
    end
    local x = seed
    local function splitMix()
        x = x + SPLITMIX_GAMMA
        local z = x
        z = (z ~ (z >> 30)) * SPLITMIX_MUL1
        z = (z ~ (z >> 27)) * SPLITMIX_MUL2
        return z ~ (z >> 31)
    end
    self.s0 = splitMix()
    self.s1 = splitMix()
    self.s2 = splitMix()
    self.s3 = splitMix()
end

---The next 64-bit value (any integer, negative when the top bit is set).
---@return integer
function Random:next()
    local s0, s1, s2, s3 = self.s0, self.s1, self.s2, self.s3
    local result = rotl(s1 * 5, 7) * 9
    local t = s1 << 17
    s2 = s2 ~ s0
    s3 = s3 ~ s1
    s1 = s1 ~ s2
    s0 = s0 ~ s3
    s2 = s2 ~ t
    s3 = rotl(s3, 45)
    self.s0, self.s1, self.s2, self.s3 = s0, s1, s2, s3
    return result
end

---A float in [0, 1) from the top 53 bits.
---@return number
function Random:float()
    return (self:next() >> 11) * FLOAT_UNIT
end

---An integer in [min, max], both included, without modulo bias (rejection on the top bits).
---@param min integer
---@param max integer
---@return integer
function Random:int(min, max)
    if math.type(min) ~= "integer" or math.type(max) ~= "integer" or max < min then
        error("Random:int: integers with min <= max are required", 2)
    end
    local span = max - min
    if span == 0 then
        return min
    end
    local shift = 64 - bitLength(span)
    while true do
        local value = self:next() >> shift
        if not math.ult(span, value) then
            return min + value
        end
    end
end

---A random element of a non-empty list.
---@generic T
---@param list T[]
---@return T
function Random:pick(list)
    local count = #list
    if count == 0 then
        error("Random:pick: the list is empty", 2)
    end
    return list[self:int(1, count)]
end

---Shuffles a list in place (Fisher-Yates) and returns it.
---@generic T
---@param list T[]
---@return T[]
function Random:shuffle(list)
    for i = #list, 2, -1 do
        local j = self:int(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

---The state as 64 hex digits, for saving; Random.fromState restores it.
---@return string
function Random:getState()
    return string.format("%016x%016x%016x%016x", self.s0, self.s1, self.s2, self.s3)
end

---@return windy.Random
function Random:clone()
    return Random.fromState(self:getState())
end

---@param text string
---@return integer?
local function parseHex64(text)
    if #text ~= 16 or text:find("[^0-9a-fA-F]") then
        return nil
    end
    local value = 0
    for i = 1, 16 do
        value = (value << 4) | tonumber(text:sub(i, i), 16)
    end
    return value
end

---A sequence continuing from a getState() text.
---@param state string
---@return windy.Random
function Random.fromState(state)
    if type(state) ~= "string" or #state ~= 64 then
        error("Random.fromState: 64 hex digits are required", 2)
    end
    local s0 = parseHex64(state:sub(1, 16))
    local s1 = parseHex64(state:sub(17, 32))
    local s2 = parseHex64(state:sub(33, 48))
    local s3 = parseHex64(state:sub(49, 64))
    if s0 == nil or s1 == nil or s2 == nil or s3 == nil then
        error("Random.fromState: 64 hex digits are required", 2)
    end
    local random = Random.new(0)
    random.s0, random.s1, random.s2, random.s3 = s0, s1, s2, s3
    return random
end

return Random
