-- Set by windy.task while it runs: lets core modules (json) give up the frame inside a task without requiring the
-- mini-game-only task module. hook() yields when the running resume is over its slice; nil outside tasks.

---@class windy.internal.Yield
---@field hook (fun(): boolean)?
local Yield = {}

return Yield
