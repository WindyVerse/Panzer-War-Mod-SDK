-- The Lua half of LuaWatch (Docs/dev/LuaSandbox.md, "Watchdog"). Runs once in a LuaEnv before any other script of it
-- (shared mod Lua, a mini-game, a mode pack's rules). The hook function registered here stays switched off until the
-- watchdog thread arms it. While a call is being stopped the hook raises on every instruction, so no pcall keeps a
-- script running.
--
-- Arguments: id of the watch, its C# entries, and a count no script reaches.
local id, check, returned, enter, leave, muted, never = ...

-- What check answers.
local GO_ON = 0
local STOP_AND_MUTE = 2

local ABORT = "Lua call stopped: it ran too long or used too much memory"

local setHook = debug.sethook
local getInfo = debug.getinfo
local registry = debug.getregistry()
local realCreate = coroutine.create
local realResume = coroutine.resume
local realXpcall = xpcall
local realError = error
local realType = type

local function nothing()
end

-- C# calls a Lua function through the registry. The one at the bottom of this stack is replaced there, so the event
-- or timer that holds it never runs it again.
local function mute()
    local level = 3
    while getInfo(level + 1, "l") ~= nil do
        level = level + 1
    end
    local info = getInfo(level, "fS")
    for key, value in next, registry do
        if value == info.func then
            registry[key] = nothing
        end
    end
    muted(id, info.source)
end

local function hook(event)
    if event == "return" then
        if getInfo(3, "l") == nil then
            returned(id)
        end
        return
    end
    local verdict = check(id)
    if verdict == GO_ON then
        return
    end
    if verdict == STOP_AND_MUTE then
        mute()
    end
    realError(ABORT, 0)
end

local function afterResume(...)
    leave(id)
    return ...
end

local function rethrow(ok, ...)
    if not ok then
        realError((...), 0)
    end
    return ...
end

-- A hook belongs to one Lua thread: C# has to know which coroutine runs.
local function create(fn)
    local thread = realCreate(fn)
    setHook(thread, hook, "", never)
    return thread
end

local function resume(thread, ...)
    if realType(thread) ~= "thread" then
        return realResume(thread, ...)
    end
    enter(id, thread)
    return afterResume(realResume(thread, ...))
end

coroutine.create = create
coroutine.resume = resume
coroutine.wrap = function(fn)
    local thread = create(fn)
    return function(...)
        return rethrow(resume(thread, ...))
    end
end

-- A message handler runs inside the hook, where no instruction is counted: a stopped call must not reach it.
xpcall = function(fn, handler, ...)
    return realXpcall(fn, function(err)
        if err == ABORT then
            return ABORT
        end
        return handler(err)
    end, ...)
end

setHook(hook, "", never)
