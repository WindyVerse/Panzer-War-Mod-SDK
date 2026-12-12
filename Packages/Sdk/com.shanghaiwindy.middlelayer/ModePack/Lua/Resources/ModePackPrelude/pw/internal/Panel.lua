-- The rules' side of the modal panel (prelude only). The bootstrap hands every UI event of LuaModeRules here: clicks
-- and pointer events go to the windy element bindings, Back and Closed to the handlers the rules set through pw.ui.
local Dispatcher = require("windy.internal.Dispatcher")
local Callback = require("windy.internal.Callback")
local Runtime = require("windy.internal.Runtime")
local Element = require("windy.Element")
local Log = require("windy.log")

-- ModeEventKind values of the UI events (LuaModeRules).
local EVENT_UI_CLICK = 20
local EVENT_UI_POINTER = 21
local EVENT_UI_BACK = 22
local EVENT_UI_CLOSED = 23

-- The windy EventKind values the element bindings listen for.
local WINDY_CLICK = 10
local WINDY_POINTER = 11

---@class pw.internal.Panel
local Panel = {}

---@type windy.Callback?
local backHandler = nil
---@type windy.Callback?
local closedHandler = nil

---@param kind integer
---@return boolean
function Panel.isUiEvent(kind)
    return kind >= EVENT_UI_CLICK and kind <= EVENT_UI_CLOSED
end

---@param owner any
---@param method function?
function Panel.setBack(owner, method)
    if method == nil then
        backHandler = nil
        return
    end
    backHandler = Callback.new(owner, method)
end

---@param owner any
---@param method function?
function Panel.setClosed(owner, method)
    if method == nil then
        closedHandler = nil
        return
    end
    closedHandler = Callback.new(owner, method)
end

---Closes the open panel from the rules: the wrappers and bindings go first, then the host closes it.
function Panel.close()
    Element.resetAll()
    Runtime.host().uiClose()
end

---@param callback windy.Callback?
---@return boolean called
local function invoke(callback)
    if callback == nil then
        return false
    end
    if not callback:invoke() then
        Log.warn("panel handler dropped: its owner was collected")
        return false
    end
    return true
end

---@param kind integer
---@param handle integer
---@param args table?
function Panel.dispatch(kind, handle, args)
    if kind == EVENT_UI_CLICK then
        Dispatcher.dispatch(WINDY_CLICK, handle, nil)
    elseif kind == EVENT_UI_POINTER then
        Dispatcher.dispatch(WINDY_POINTER, handle, args)
    elseif kind == EVENT_UI_BACK then
        -- Esc, the gamepad's back or Android back while the panel is on top: the rules decide, closing by default.
        if not invoke(backHandler) then
            Panel.close()
        end
    elseif kind == EVENT_UI_CLOSED then
        -- The host closed the panel (the battle ended, the view left play): its elements are gone.
        Element.resetAll()
        invoke(closedHandler)
    end
end

return Panel
