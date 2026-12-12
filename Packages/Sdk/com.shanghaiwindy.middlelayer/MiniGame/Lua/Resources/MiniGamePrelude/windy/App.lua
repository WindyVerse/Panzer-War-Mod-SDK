local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")

---Base class of a pack's entry. The host creates one instance per run (`Class.new()` with no arguments) and calls
---the lifecycle methods. Override what you need.
---@class windy.App : windy.Object
---@field new fun(): windy.App
local App = class("windy.App", Object)

---The game starts. `args.game` is the id of the game picked in the list (a `games[].id` of game.json).
---@param args windy.StartArgs
function App:onStart(args)
    local _ = args
end

---The game ends. Screens, timers and rooms are released after this returns.
function App:onStop()
end

---The client went to the background.
function App:onPause()
end

---The client is back.
function App:onResume()
end

---Called every `interval` seconds after `setUpdate(interval)`.
---@param dt number seconds since the last call
function App:onUpdate(dt)
    local _ = dt
end

---Back button / Esc. The default leaves the game.
function App:onBack()
    self:exit()
end

---Leaves the game (the host calls onStop).
function App:exit()
    Runtime.host().exit()
end

---Starts (or with 0 stops) the periodic onUpdate.
---@param intervalSeconds number
function App:setUpdate(intervalSeconds)
    Runtime.host().setUpdate(intervalSeconds)
end

return App
