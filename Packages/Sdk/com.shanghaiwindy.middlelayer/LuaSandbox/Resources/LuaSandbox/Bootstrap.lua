-- Privileged bootstrap of a Lua sandbox (a mini-game, a mode pack's rules; Docs/dev/LuaSandbox.md). Runs once in a fresh
-- LuaEnv with the full globals, right after the sandbox's host table chunk (MiniGameHost/HostTable,
-- ModePackHost/HostTable) set SANDBOX_HOST. It builds the wrapped primitives once, removes every way back to C# and the
-- file system, then loads the sandbox's root module and the pack entry as text. Nothing below hands a C# object to
-- pack or prelude code.
--
-- SANDBOX_HOST fields:
--   name        text for messages ("mini-game", "mode pack")
--   primitives  the C# primitive class (budget, modules, entry, log)
--   roots       { { prefix = "windy", init = "windy/init" }, ... }: prelude module roots; the first is the sandbox's own,
--               its init chunk receives the host table and returns the namespace whose run(class) takes the entry
--   build       function() -> the host table (closures over the primitives)

local config = SANDBOX_HOST
SANDBOX_HOST = nil

local P = config.primitives
local HOOK_INSTRUCTIONS = P.HookInstructions
local MAX_STRING_REP_BYTES = P.MaxStringRepBytes

local G = _G
local textLoad = load
local setHook = debug.sethook
local debugTraceback = debug.traceback
local coroutineCreate = coroutine.create
local coroutineResume = coroutine.resume
local coroutineYield = coroutine.yield
local coroutineStatus = coroutine.status
local coroutineRunning = coroutine.running
local coroutineIsYieldable = coroutine.isyieldable
local realPcall = pcall
local realXpcall = xpcall
local realError = error
local realSelect = select
local realType = type
local realTostring = tostring
local realSetmetatable = setmetatable
local realCollectgarbage = collectgarbage
local stringRep = string.rep
local stringGsub = string.gsub
local stringSub = string.sub
local tableConcat = table.concat
local tablePack = table.pack
local tableUnpack = table.unpack or unpack

-- The error value of an aborted call. Wrapped pcall / xpcall / resume pass it on, so game code cannot swallow it.
local abortMessage = config.name .. " call aborted: time or memory budget exceeded"
local ABORT = realSetmetatable({}, {
    __tostring = function()
        return abortMessage
    end
})

local function budgetHook()
    if P.IsOverBudget(realCollectgarbage("count")) then
        realError(ABORT, 0)
    end
end

local function passAbort(ok, ...)
    if not ok and realSelect(1, ...) == ABORT then
        realError(ABORT, 0)
    end
    return ok, ...
end

local function safePcall(fn, ...)
    return passAbort(realPcall(fn, ...))
end

local function safeXpcall(fn, handler, ...)
    local function guardedHandler(err)
        if err == ABORT then
            return ABORT
        end
        return handler(err)
    end
    return passAbort(realXpcall(fn, guardedHandler, ...))
end

local function safeCreate(fn)
    local thread = coroutineCreate(fn)
    setHook(thread, budgetHook, "", HOOK_INSTRUCTIONS)
    return thread
end

local function safeResume(thread, ...)
    return passAbort(coroutineResume(thread, ...))
end

local function safeWrap(fn)
    local thread = safeCreate(fn)
    return function(...)
        local results = tablePack(coroutineResume(thread, ...))
        if not results[1] then
            realError(results[2], 0)
        end
        return tableUnpack(results, 2, results.n)
    end
end

local function safeRep(text, count, separator)
    local length = #realTostring(text) * count
    if separator ~= nil then
        length = length + #realTostring(separator) * count
    end
    if length > MAX_STRING_REP_BYTES then
        realError("string.rep: result too large", 2)
    end
    return stringRep(text, count, separator)
end

local function safeCollectgarbage(option)
    if option == "count" then
        return realCollectgarbage("count")
    end
    return 0
end

-- The error with its Lua stack; an aborted call's value passes unchanged.
local function traceback(err, level)
    if err == ABORT then
        return ABORT
    end
    if level == nil then
        level = 1
    end
    return debugTraceback(realTostring(err), level + 1)
end

local function copyTable(source)
    local copy = {}
    for key, value in pairs(source) do
        copy[key] = value
    end
    return copy
end

-- The host primitive table (contract). Only these closures reach the prelude.
local host = config.build()
local preludeDispatch = nil
host.setDispatcher = function(dispatcher) preludeDispatch = dispatcher end
host.traceback = traceback

local SAFE_GLOBALS = {
    "assert", "error", "getmetatable", "ipairs", "next", "pairs", "rawequal", "rawget", "rawlen", "rawset",
    "select", "setmetatable", "tonumber", "tostring", "type", "_VERSION"
}

local safeString = copyTable(string)
safeString.dump = nil
safeString.rep = safeRep
local safeTable = copyTable(table)
local safeMath = copyTable(math)
local safeUtf8 = copyTable(utf8)
local safeCoroutine = {
    create = safeCreate,
    resume = safeResume,
    wrap = safeWrap,
    yield = coroutineYield,
    status = coroutineStatus,
    running = coroutineRunning,
    isyieldable = coroutineIsYieldable
}

local function printToLog(...)
    local count = realSelect("#", ...)
    local parts = {}
    for index = 1, count do
        parts[index] = realTostring((realSelect(index, ...)))
    end
    P.Log(0, tableConcat(parts, "\t"))
end

local function newEnvironment(requireFunction)
    local env = {}
    for _, name in ipairs(SAFE_GLOBALS) do
        env[name] = G[name]
    end
    env.string = safeString
    env.table = safeTable
    env.math = safeMath
    env.utf8 = safeUtf8
    env.coroutine = safeCoroutine
    env.pcall = safePcall
    env.xpcall = safeXpcall
    env.collectgarbage = safeCollectgarbage
    env.print = printToLog
    env.require = requireFunction
    env._G = env
    return env
end

-- Modules: a name under one of the roots comes from the prelude (the C# side decides which modules of a root the
-- sandbox may load), everything else from the pack's Lua/ folder. "<root>.internal.*" is served to prelude code only.
local roots = config.roots
local loaded = {}
local loading = {}
local preludeEnvironment = nil
local packEnvironment = nil

local function rootOf(name)
    for _, root in ipairs(roots) do
        local prefix = root.prefix
        if name == prefix or stringSub(name, 1, #prefix + 1) == prefix .. "." then
            return root
        end
    end
    return nil
end

local function isInternalName(name)
    local root = rootOf(name)
    if root == nil then
        return false
    end
    local internal = root.prefix .. ".internal."
    return stringSub(name, 1, #internal) == internal
end

local function loadModule(name, source, chunkName, environment)
    if source == nil then
        realError("module '" .. name .. "' not found", 3)
    end
    local chunk, compileError = textLoad(source, chunkName, "t", environment)
    if chunk == nil then
        realError(compileError, 3)
    end
    return chunk
end

local function preludeChunk(name)
    local root = rootOf(name)
    local path
    if name == root.prefix then
        path = root.init
    else
        path = stringGsub(name, "%.", "/")
    end
    return loadModule(name, P.PreludeSource(name), "@" .. path .. ".lua", preludeEnvironment)
end

local function requireModule(name, fromPrelude)
    if realType(name) ~= "string" then
        realError("require: module name must be a string", 3)
    end
    if not fromPrelude and isInternalName(name) then
        realError("module '" .. name .. "' not found", 3)
    end
    local cached = loaded[name]
    if cached ~= nil then
        return cached
    end
    if loading[name] then
        realError("require: loop while loading '" .. name .. "'", 3)
    end
    loading[name] = true
    local chunk
    if rootOf(name) ~= nil then
        chunk = preludeChunk(name)
    else
        chunk = loadModule(name, P.PackModuleSource(name), "@Lua/" .. stringGsub(name, "%.", "/") .. ".lua",
            packEnvironment)
    end
    local result = chunk(name)
    if result == nil then
        result = true
    end
    loaded[name] = result
    loading[name] = nil
    return result
end

local function requireFromPrelude(name)
    return requireModule(name, true)
end

local function requireFromPack(name)
    return requireModule(name, false)
end

preludeEnvironment = newEnvironment(requireFromPrelude)
packEnvironment = newEnvironment(requireFromPack)

-- Every C# to Lua call enters here; the root module registers its dispatcher through host.setDispatcher. An error goes
-- back to the host with its traceback (the real `debug.traceback` kept below serves xLua's message handler).
local function dispatch(kind, handle, args)
    local target = preludeDispatch
    if target ~= nil then
        target(kind, handle, args)
    end
end

P.SetDispatcher(dispatch)

-- The main thread is hooked from here on; coroutines are hooked when created.
setHook(budgetHook, "", HOOK_INSTRUCTIONS)

-- Strings keep their methods but no longer hand out the real string table.
local stringMetatable = getmetatable("")
stringMetatable.__index = safeString
stringMetatable.__metatable = "string"

-- No way back: the real globals lose everything that reaches C#, the file system or untyped loading. xLua's message
-- handler for every C# to Lua call reads the global debug.traceback; without it each error reads "error in error
-- handling", so a debug table with only traceback stays. Sandbox code never sees the real globals.
string.dump = nil
G.CS = nil
G.typeof = nil
G.xlua = nil
G.os = nil
G.io = nil
G.debug = { traceback = debugTraceback }
G.package = nil
G.dofile = nil
G.loadfile = nil
G.load = nil
G.require = nil
G.setfenv = nil
G.getfenv = nil
G.loadstring = nil
G.uint64 = nil

-- The root chunk receives the host table as its argument and returns the sandbox namespace.
local root = roots[1]
local rootChunk = preludeChunk(root.prefix)
loading[root.prefix] = true
local namespace = rootChunk(host)
loading[root.prefix] = nil
loaded[root.prefix] = namespace

-- The pack entry returns its class (windy.App, pw.Mode); run registers it for the host's first event.
local entryName = P.EntryName()
local entryChunk = loadModule(entryName, P.EntrySource(), "@" .. entryName, packEnvironment)
local entryClass = entryChunk()
if realType(entryClass) == "table" and realType(entryClass.new) == "function" then
    namespace.run(entryClass)
end
