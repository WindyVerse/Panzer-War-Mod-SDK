-- Holder of the host primitive table. Prelude modules read it through Runtime.host().
--
-- Bootstrap contract: the root module of the sandbox (windy/init.lua, pw/init.lua) is the only caller of attach(); the
-- bootstrap's `require` must not resolve names under "<root>.internal." for pack chunks, so game code reaches the
-- primitives only through the typed API.

---@class windy.Runtime
local Runtime = {}

---@type windy.Host?
local current = nil

---Stores the primitive table. Valid once.
---@param host windy.Host
function Runtime.attach(host)
    if current ~= nil then
        error("host primitives already attached", 2)
    end
    current = host
end

---@return boolean
function Runtime.isAttached()
    return current ~= nil
end

---@return windy.Host
function Runtime.host()
    if current == nil then
        error("host primitives are not attached", 2)
    end
    return current
end

---Message handler for xpcall: the error with the Lua stack (the sandbox has no debug library of its own).
---@param err any
---@return any
function Runtime.traceback(err)
    local host = current
    if host == nil or host.traceback == nil then
        return err
    end
    return host.traceback(err, 2)
end

return Runtime
