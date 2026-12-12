-- windy: the game-facing API of the mini-game runtime (layer 2). Lua 5.3, runs inside the sandbox.
--
-- How the prelude receives `host`
-- ------------------------------
-- The privileged bootstrap loads this file with the prelude environment and calls the chunk exactly once:
--
--     local windy = loadedPreludeChunk(host)      -- host = the table of wrapped primitives (contract, layer 3)
--
-- `host` arrives as the chunk's first argument. This file hands it to windy.internal.Runtime and registers the event
-- dispatcher with host.setDispatcher. No windy module exposes `host`; the bootstrap's `require` must not serve
-- names under "windy.internal." to pack chunks (the pack gets "windy", "windy.<Module>" and its own modules only),
-- and must have removed the real globals listed in the contract before the pack entry runs.
--
-- After the pack entry chunk returned its App class, the bootstrap calls `windy.run(AppClass)` (a pack may also call
-- it itself). The Start event then creates `AppClass.new()` and calls onStart(args).
--
-- The shared core (windy/core.lua: classes, signals, timers, text, storage, sound, UI) is copied in first; the mini-game
-- namespaces (rooms, stage, boards, HTTP, input streams) are added on top.

---@type windy.Host
local host = ...

local Runtime = require("windy.internal.Runtime")
Runtime.attach(host)

local Dispatcher = require("windy.internal.Dispatcher")

---@class windy : windy.Core
---@field App windy.App
---@field BoardView windy.BoardView
---@field Room windy.Room
---@field Stage windy.Stage
---@field Stage3D windy.Stage3D
---@field InputStream windy.InputStream
---@field Http windy.Http
---@field Session windy.Session
---@field player windy.Player
---@field clipboard windy.Clipboard
---@field task windy.TaskModule
---@field input windy.Input
local windy = {}
for name, value in pairs(require("windy.core")) do
    windy[name] = value
end
windy.App = require("windy.App")
windy.BoardView = require("windy.BoardView")
windy.Room = require("windy.Room")
windy.Stage = require("windy.Stage")
windy.Stage3D = require("windy.Stage3D")
windy.InputStream = require("windy.InputStream")
windy.Http = require("windy.Http")
windy.Session = require("windy.Session")
windy.player = require("windy.player")
windy.clipboard = require("windy.clipboard")
windy.task = require("windy.task")
windy.input = require("windy.input")

---Registers the App class the Start event instantiates.
---@param appClass windy.AppClass
function windy.run(appClass)
    if type(appClass) ~= "table" or type(appClass.new) ~= "function" then
        error("windy.run: an App class is required", 2)
    end
    Dispatcher.setAppClass(appClass)
end

Dispatcher.install()

return windy
