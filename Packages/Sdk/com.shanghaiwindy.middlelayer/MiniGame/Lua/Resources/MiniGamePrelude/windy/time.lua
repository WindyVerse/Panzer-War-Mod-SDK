local Runtime = require("windy.internal.Runtime")
local Timer = require("windy.Timer")

---Clock and timers. The sandbox clock is a mini-game's unscaled time and a mode pack's battle time (scaled: it stops
---while the battle is paused); the `Unscaled` variants always run on real time.
---@class windy.Time
local Time = {}

---Seconds on the sandbox clock: a mini-game's since the host started (unscaled), a mode pack's since the battle
---started (scaled).
---@return number
function Time.now()
    return Runtime.host().now()
end

---Unscaled seconds since the client started; runs while the battle is paused.
---@return number
function Time.unscaledNow()
    return Runtime.host().unscaledNow()
end

---Calls `method(owner, timer)` once after `seconds` on the sandbox clock.
---@generic T
---@param seconds number
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.after(seconds, owner, method)
    return Timer.new(seconds, 0, owner, method, false)
end

---Calls `method(owner, timer)` every `seconds` on the sandbox clock (the first call after `seconds`).
---@generic T
---@param seconds number greater than 0
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.every(seconds, owner, method)
    if seconds <= 0 then
        error("time.every: the interval must be greater than 0", 2)
    end
    return Timer.new(seconds, seconds, owner, method, false)
end

---Like `after`, on real time: it also fires while the battle is paused (a mode pack panel's animation).
---@generic T
---@param seconds number
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.afterUnscaled(seconds, owner, method)
    return Timer.new(seconds, 0, owner, method, true)
end

---Like `every`, on real time.
---@generic T
---@param seconds number greater than 0
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.everyUnscaled(seconds, owner, method)
    if seconds <= 0 then
        error("time.everyUnscaled: the interval must be greater than 0", 2)
    end
    return Timer.new(seconds, seconds, owner, method, true)
end

return Time
