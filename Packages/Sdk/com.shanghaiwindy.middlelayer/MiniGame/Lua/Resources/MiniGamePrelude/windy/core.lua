-- The core both sandboxes share (Docs/dev/LuaSandbox.md): classes, signals, timers, log, text, storage with JSON, sound,
-- JSON, UI (Element / Screen / View) and capabilities. The mini-game `windy` and the mode pack `pw` copy these fields
-- and add their own host namespaces; `require("windy")` in a mode pack returns this table.

---@class windy.Core
---@field class fun(name: string, base: table?): table
---@field isInstance fun(value: any, cls: table): boolean
---@field has fun(name: string): boolean
---@field format fun(template: string, ...): string
---@field text fun(key: string, ...): string
---@field Object windy.Object
---@field Signal windy.Signal
---@field Subscription windy.Subscription
---@field Timer windy.Timer
---@field Element windy.Element
---@field Screen windy.Screen
---@field View windy.View
---@field json windy.Json
---@field storage windy.Storage
---@field i18n windy.I18n
---@field time windy.Time
---@field audio windy.Audio
---@field log windy.Log
---@field Random windy.Random
---@field math windy.Math
---@field Pool windy.Pool
local core = {
    class = require("windy.class"),
    isInstance = require("windy.isInstance"),
    has = require("windy.has"),
    format = require("windy.format"),
    text = require("windy.text"),
    Object = require("windy.Object"),
    Signal = require("windy.Signal"),
    Subscription = require("windy.Subscription"),
    Timer = require("windy.Timer"),
    Element = require("windy.Element"),
    Screen = require("windy.Screen"),
    View = require("windy.View"),
    json = require("windy.json"),
    storage = require("windy.storage"),
    i18n = require("windy.i18n"),
    time = require("windy.time"),
    audio = require("windy.audio"),
    log = require("windy.log"),
    Random = require("windy.Random"),
    math = require("windy.math"),
    Pool = require("windy.Pool"),
}

return core
