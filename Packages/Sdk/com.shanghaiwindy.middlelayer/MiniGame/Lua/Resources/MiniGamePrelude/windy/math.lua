---Small numeric helpers games keep rewriting. Angles are radians.
---@class windy.Math
local MathKit = {}

local PI = math.pi
local TWO_PI = 2 * math.pi

---@param value number
---@param low number
---@param high number
---@return number
function MathKit.clamp(value, low, high)
    if value < low then
        return low
    end
    if value > high then
        return high
    end
    return value
end

---a + (b - a) * t, t not clamped.
---@param a number
---@param b number
---@param t number
---@return number
function MathKit.lerp(a, b, t)
    return a + (b - a) * t
end

---Where value lies between a and b (0 at a, 1 at b); 0 when a == b.
---@param a number
---@param b number
---@param value number
---@return number
function MathKit.invLerp(a, b, value)
    if a == b then
        return 0
    end
    return (value - a) / (b - a)
end

---Moves a toward b by a frame-rate independent amount: rate is the fraction closed per second in the exponent
---(a + (b - a) * (1 - e^(-rate * dt))).
---@param a number
---@param b number
---@param rate number
---@param dt number
---@return number
function MathKit.damp(a, b, rate, dt)
    return a + (b - a) * (1 - math.exp(-rate * dt))
end

---@param ax number
---@param ay number
---@param bx number
---@param by number
---@return number
function MathKit.dist(ax, ay, bx, by)
    local dx = bx - ax
    local dy = by - ay
    return math.sqrt(dx * dx + dy * dy)
end

---Squared distance (no square root).
---@param ax number
---@param ay number
---@param bx number
---@param by number
---@return number
function MathKit.dist2(ax, ay, bx, by)
    local dx = bx - ax
    local dy = by - ay
    return dx * dx + dy * dy
end

---Direction from (ax, ay) to (bx, by): 0 along +x, PI / 2 along +y.
---@param ax number
---@param ay number
---@param bx number
---@param by number
---@return number
function MathKit.angle(ax, ay, bx, by)
    return math.atan(by - ay, bx - ax)
end

---The same angle in (-PI, PI].
---@param angle number
---@return number
function MathKit.wrapAngle(angle)
    local wrapped = (angle + PI) % TWO_PI - PI
    if wrapped == -PI then
        return PI
    end
    return wrapped
end

---Rounds half away from zero; with step, to the nearest multiple of step.
---@param value number
---@param step number?
---@return number
function MathKit.round(value, step)
    if step ~= nil and step ~= 0 then
        return MathKit.round(value / step) * step
    end
    if value >= 0 then
        return math.floor(value + 0.5)
    end
    return -math.floor(-value + 0.5)
end

---1, -1 or 0.
---@param value number
---@return integer
function MathKit.sign(value)
    if value > 0 then
        return 1
    end
    if value < 0 then
        return -1
    end
    return 0
end

---The point of segment a-b closest to p, and where it lies on the segment (t 0 at a, 1 at b).
---@param px number
---@param py number
---@param ax number
---@param ay number
---@param bx number
---@param by number
---@return number x
---@return number y
---@return number t
function MathKit.project(px, py, ax, ay, bx, by)
    local dx = bx - ax
    local dy = by - ay
    local length2 = dx * dx + dy * dy
    local t = 0
    if length2 > 0 then
        t = MathKit.clamp(((px - ax) * dx + (py - ay) * dy) / length2, 0, 1)
    end
    return ax + dx * t, ay + dy * t, t
end

return MathKit
