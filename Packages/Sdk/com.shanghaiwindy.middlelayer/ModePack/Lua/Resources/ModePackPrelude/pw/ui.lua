local Panel = require("pw.internal.Panel")
local Runtime = require("windy.internal.Runtime")

---The modal panel of a mode pack (Docs/dev/ModePack/README.md "Interactive panels"). A panel is a windy screen:
---show it with a generated view (`MyPanelView.show()`) or `windy.Screen.show(path)`; it covers the battle, takes the
---pointer and the gamepad and frees the cursor while it is open, and showing another one replaces it.
---@class pw.Ui
local ui = {}

---True while a panel is open.
---@return boolean
function ui.isOpen()
    return Runtime.host().uiIsOpen()
end

---Closes the open panel; its elements must not be used afterwards.
function ui.close()
    Panel.close()
end

---Freezes the battle (time scale 0) while a panel is open; off by default. Rules timers and ticks stop with it.
---@param enabled boolean
function ui.pauseWhileOpen(enabled)
    Runtime.host().uiPauseWhileOpen(enabled == true)
end

---Calls `method(owner)` for Esc, the gamepad's back button or Android back while the panel is on top, instead of
---closing it. nil restores the default (close).
---@generic T
---@param owner T
---@param method fun(owner: T)?
function ui.onBack(owner, method)
    Panel.setBack(owner, method)
end

---Calls `method(owner)` when the host closed the panel (the battle ended or the view left play).
---@generic T
---@param owner T
---@param method fun(owner: T)?
function ui.onClosed(owner, method)
    Panel.setClosed(owner, method)
end

return ui
