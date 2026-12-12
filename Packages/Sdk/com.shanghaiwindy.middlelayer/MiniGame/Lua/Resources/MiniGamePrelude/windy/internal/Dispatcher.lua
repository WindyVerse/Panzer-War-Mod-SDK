local Runtime = require("windy.internal.Runtime")
local EventKind = require("windy.internal.EventKind")
local Log = require("windy.log")

local MAX_EARLY_EVENTS = 64
local LISTEN_CLICK = 10
local LISTEN_POINTER = 11
local LISTEN_TEXT = 13
local LISTEN_RESIZE = 14

---An object that owns a host handle (timer, request, room) and receives its events.
---@class windy.HostEventTarget
---@field onHostEvent fun(self: windy.HostEventTarget, kind: integer, args: table?)

---@class windy.EarlyEvent
---@field kind integer
---@field args table?

---@class windy.AppClass
---@field new fun(): windy.App

---The single entry the host calls (host.setDispatcher). Routes events to the objects that own the handles.
---Owners of handles are registered here; callbacks hold their owner weakly. Everything is released on Stop.
---@class windy.Dispatcher
local Dispatcher = {}

---@type windy.AppClass?
local appClass = nil
---@type windy.App?
local app = nil

---@type table<integer, windy.Callback>
local clickCallbacks = {}
---@type table<integer, windy.Callback>
local pointerCallbacks = {}
---@type table<integer, windy.Callback>
local cellCallbacks = {}
---@type table<integer, windy.Callback>
local textCallbacks = {}
---@type table<integer, windy.Callback>
local resizeCallbacks = {}
---@type (fun())?
local taskStepper = nil
---@type (fun())[]
local releaseHooks = {}
---@type table<integer, windy.HostEventTarget>
local timers = {}
---@type table<integer, windy.HostEventTarget>
local requests = {}
---@type table<integer, windy.HostEventTarget>
local inputs = {}
---@type table<integer, windy.HostEventTarget>
local rooms = {}
---@type table<integer, windy.EarlyEvent[]>
local earlyRoomEvents = {}
---@type table<integer, windy.EarlyEvent[]>
local earlyRequestEvents = {}
---@type (fun())[]
local afterDispatch = {}

---@param kind integer
---@return boolean
local function isRoomEvent(kind)
    return kind >= EventKind.RoomStatus and kind <= EventKind.RoomError
end

---@param store table<integer, windy.EarlyEvent[]>
---@param handle integer
---@param kind integer
---@param args table?
local function queueEarly(store, handle, kind, args)
    local list = store[handle]
    if list == nil then
        list = {}
        store[handle] = list
    end
    if #list < MAX_EARLY_EVENTS then
        list[#list + 1] = { kind = kind, args = args }
    end
end

---@param callback windy.Callback?
---@param ... any
local function invokeCallback(callback, ...)
    if callback == nil then
        return
    end
    if not callback:invoke(...) then
        Log.warn("handler dropped: its owner was collected")
    end
end

---@param target windy.HostEventTarget?
---@param kind integer
---@param args table?
local function deliver(target, kind, args)
    if target ~= nil then
        target:onHostEvent(kind, args)
    end
end

local function startApp(args)
    if appClass == nil then
        Log.error("Start received but no App class was registered (windy.run)")
        Runtime.host().exit()
        return
    end
    app = appClass.new()
    app:onStart(args)
end

---@param kind integer
---@param handle integer
---@param args table?
local function route(kind, handle, args)
    if kind == EventKind.Click then
        invokeCallback(clickCallbacks[handle])
    elseif kind == EventKind.Pointer then
        invokeCallback(pointerCallbacks[handle], args)
    elseif kind == EventKind.Text then
        local text = args ~= nil and args.text or nil
        if type(text) == "string" then
            invokeCallback(textCallbacks[handle], text)
        end
    elseif kind == EventKind.Resize then
        if args ~= nil then
            invokeCallback(resizeCallbacks[handle], args.w, args.h)
        end
    elseif kind == EventKind.TaskStep then
        if taskStepper ~= nil then
            taskStepper()
        else
            Runtime.host().taskSchedule(false)
        end
    elseif kind == EventKind.CellPressed then
        local index = args ~= nil and args.index or nil
        if index ~= nil then
            invokeCallback(cellCallbacks[handle], index)
        end
    elseif kind == EventKind.Timer then
        deliver(timers[handle], kind, args)
    elseif kind == EventKind.HttpDone then
        local target = requests[handle]
        if target == nil then
            queueEarly(earlyRequestEvents, handle, kind, args)
        else
            target:onHostEvent(kind, args)
        end
    elseif kind == EventKind.InputSample then
        deliver(inputs[handle], kind, args)
    elseif isRoomEvent(kind) then
        local target = rooms[handle]
        if target == nil then
            queueEarly(earlyRoomEvents, handle, kind, args)
        else
            target:onHostEvent(kind, args)
        end
    elseif kind == EventKind.Start then
        startApp(args)
    elseif kind == EventKind.Stop then
        local current = app
        if current ~= nil then
            current:onStop()
        end
        Dispatcher.releaseAll()
    elseif kind == EventKind.Pause then
        if app ~= nil then
            app:onPause()
        end
    elseif kind == EventKind.Resume then
        if app ~= nil then
            app:onResume()
        end
    elseif kind == EventKind.Update then
        if app ~= nil and args ~= nil then
            app:onUpdate(args.dt)
        end
    elseif kind == EventKind.Back then
        if app ~= nil then
            app:onBack()
        else
            Runtime.host().exit()
        end
    end
end

---The function registered with host.setDispatcher.
---@param kind integer
---@param handle integer
---@param args table?
function Dispatcher.dispatch(kind, handle, args)
    local ok, err = xpcall(route, Runtime.traceback, kind, handle, args)
    if not ok then
        Log.error("event " .. tostring(kind) .. " failed: " .. tostring(err))
    end
    for i = 1, #afterDispatch do
        local flushed, flushErr = xpcall(afterDispatch[i], Runtime.traceback)
        if not flushed then
            Log.error("after event " .. tostring(kind) .. ": " .. tostring(flushErr))
        end
    end
end

---Runs `fn` at the end of every dispatched event, even a failed one (windy.Stage flushes its retained nodes).
---@param fn fun()
function Dispatcher.addAfterDispatch(fn)
    afterDispatch[#afterDispatch + 1] = fn
end

---Runs `fn()` first in releaseAll (the game stops), while the handles are still known.
---@param fn fun()
function Dispatcher.addReleaseHook(fn)
    releaseHooks[#releaseHooks + 1] = fn
end

---The function TaskStep events call (windy.task).
---@param fn fun()
function Dispatcher.setTaskStepper(fn)
    taskStepper = fn
end

function Dispatcher.install()
    Runtime.host().setDispatcher(Dispatcher.dispatch)
end

---@param cls windy.AppClass
function Dispatcher.setAppClass(cls)
    appClass = cls
end

---@return boolean
function Dispatcher.hasAppClass()
    return appClass ~= nil
end

-- UI element and board bindings ---------------------------------------------------------------------------------

---@param handle integer
---@param callback windy.Callback
function Dispatcher.bindClick(handle, callback)
    if clickCallbacks[handle] == nil then
        Runtime.host().uiListen(handle, LISTEN_CLICK)
    end
    clickCallbacks[handle] = callback
end

---@param handle integer
---@param callback windy.Callback
function Dispatcher.bindPointer(handle, callback)
    if pointerCallbacks[handle] == nil then
        Runtime.host().uiListen(handle, LISTEN_POINTER)
    end
    pointerCallbacks[handle] = callback
end

---@param handle integer
---@param callback windy.Callback
function Dispatcher.bindText(handle, callback)
    if textCallbacks[handle] == nil then
        Runtime.host().uiListen(handle, LISTEN_TEXT)
    end
    textCallbacks[handle] = callback
end

---@param handle integer
---@param callback windy.Callback
function Dispatcher.bindResize(handle, callback)
    if resizeCallbacks[handle] == nil then
        Runtime.host().uiListen(handle, LISTEN_RESIZE)
    end
    resizeCallbacks[handle] = callback
end

---@param handle integer
---@param callback windy.Callback
function Dispatcher.bindCell(handle, callback)
    cellCallbacks[handle] = callback
end

---Drops the bindings of one element or board handle (its handle may be reused by the host afterwards).
---@param handle integer
function Dispatcher.forgetHandle(handle)
    clickCallbacks[handle] = nil
    pointerCallbacks[handle] = nil
    cellCallbacks[handle] = nil
    textCallbacks[handle] = nil
    resizeCallbacks[handle] = nil
end

---Drops all element and board bindings (the screen was replaced).
function Dispatcher.forgetUi()
    clickCallbacks = {}
    pointerCallbacks = {}
    cellCallbacks = {}
    textCallbacks = {}
    resizeCallbacks = {}
end

-- Timers, requests, inputs, rooms -------------------------------------------------------------------------------------------

---@param handle integer
---@param target windy.HostEventTarget
function Dispatcher.registerTimer(handle, target)
    timers[handle] = target
end

---@param handle integer
function Dispatcher.releaseTimer(handle)
    timers[handle] = nil
end

---@param handle integer
---@param target windy.HostEventTarget
---@return windy.EarlyEvent[]
function Dispatcher.registerRequest(handle, target)
    requests[handle] = target
    local early = earlyRequestEvents[handle] or {}
    earlyRequestEvents[handle] = nil
    return early
end

---@param handle integer
function Dispatcher.releaseRequest(handle)
    requests[handle] = nil
end

---@param handle integer
---@param target windy.HostEventTarget
function Dispatcher.registerInput(handle, target)
    inputs[handle] = target
end

---@param handle integer
function Dispatcher.releaseInput(handle)
    inputs[handle] = nil
end

---Registers a room and returns the events that arrived before the registration.
---@param handle integer
---@param target windy.HostEventTarget
---@return windy.EarlyEvent[]
function Dispatcher.registerRoom(handle, target)
    rooms[handle] = target
    local early = earlyRoomEvents[handle] or {}
    earlyRoomEvents[handle] = nil
    return early
end

---@param handle integer
function Dispatcher.releaseRoom(handle)
    rooms[handle] = nil
end

---Stops everything the game still holds: timers, rooms, bindings.
function Dispatcher.releaseAll()
    for i = 1, #releaseHooks do
        local ok, err = xpcall(releaseHooks[i], Runtime.traceback)
        if not ok then
            Log.error("release failed: " .. tostring(err))
        end
    end
    local host = Runtime.host()
    for handle in pairs(timers) do
        host.timerStop(handle)
    end
    for handle in pairs(rooms) do
        host.roomClose(handle)
    end
    for handle in pairs(inputs) do
        host.inputStop(handle)
    end
    timers = {}
    requests = {}
    inputs = {}
    rooms = {}
    earlyRoomEvents = {}
    earlyRequestEvents = {}
    Dispatcher.forgetUi()
    host.setUpdate(0)
    app = nil
end

return Dispatcher
