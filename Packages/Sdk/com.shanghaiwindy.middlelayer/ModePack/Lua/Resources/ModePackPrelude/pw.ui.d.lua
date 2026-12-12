---@meta pw.ui

-- The modal panel of a mode pack: `local ui = require("pw.ui")`. Copy: Panzer-War-Mods
-- Packages/Sdk/ModePack/LuaDefs/pw.ui.d.lua. Contract: Panzer-War-Client Docs/dev/ModePack/README.md
-- "Interactive panels".
--
-- A panel is a windy screen. `require("windy")` gives a mode pack the windy UI subset (class, isInstance, Object,
-- Element, Screen, View, i18n, json, log; type-check with Packages/Sdk/MiniGame/LuaDefs in the pack's .luarc.json
-- library). Show a panel with its generated view (`require("Generated.Wave.DraftView").show()`) or
-- `windy.Screen.show("Wave/Draft")`; showing another one replaces it, `view:close()` or `ui.close()` closes it.
-- While a panel is open it covers the battle and takes the pointer, the cursor is free, the gamepad moves between
-- the elements that have a click handler, and Esc / gamepad back / Android back reach `ui.onBack` first.

---The modal panel layer of a mode pack: at most one panel is open, shown over the battle.
---@class pw.Ui
local ui = {}

---True while a panel is open.
---@return boolean
function ui.isOpen() end

---Closes the open panel; its elements must not be used afterwards.
function ui.close() end

---Freezes the battle (time scale 0) while a panel is open; off by default. Rules ticks and pw.time timers stop with
---it, panel clicks still arrive.
---@param enabled boolean
function ui.pauseWhileOpen(enabled) end

---Calls `method(owner)` for Esc, the gamepad's back button or Android back while the panel is on top, instead of
---closing it. A nil method restores the default (close).
---@generic T
---@param owner T
---@param method fun(owner: T)?
function ui.onBack(owner, method) end

---Calls `method(owner)` when the host closed the panel (the battle ended or the view left play); its elements are gone.
---@generic T
---@param owner T
---@param method fun(owner: T)?
function ui.onClosed(owner, method) end

return ui
