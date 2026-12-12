local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Dispatcher = require("windy.internal.Dispatcher")
local EventKind = require("windy.internal.EventKind")
local Callback = require("windy.internal.Callback")
local Json = require("windy.json")

---@class windy.HttpResponse
---@field status integer HTTP status; 0 = no response (network failure, host not allowed)
---@field body string
---@field ok boolean status 200..299
---@field json any decoded body (nil when the body is empty or not JSON)

---@class windy.HttpOptions
---@field method string "GET", "POST", ...
---@field server string server name from game.json
---@field path string starting with "/"
---@field body any? encoded as JSON
---@field useAccount boolean? send the signed-in WindyVerse session

---One request in flight. Created by Http.request.
---@class windy.Http : windy.Object, windy.HostEventTarget
---@field private handle integer
---@field private callback windy.Callback
---@field private pendingEarly windy.EarlyEvent[]
---@field new fun(options: windy.HttpOptions, owner: any, method: function): windy.Http
local Http = class("windy.Http", Object)

---@param options windy.HttpOptions
---@param owner any
---@param method function
function Http:init(options, owner, method)
    self.callback = Callback.new(owner, method)
    local bodyJson = nil
    if options.body ~= nil then
        local text, err = Json.encode(options.body)
        if text == nil then
            error("windy.Http: cannot encode the body: " .. tostring(err), 3)
        end
        bodyJson = text
    end
    self.handle = Runtime.host().httpRequest(
        options.method,
        options.server,
        options.path,
        bodyJson,
        options.useAccount == true
    )
    local early = Dispatcher.registerRequest(self.handle, self)
    for _, event in ipairs(early) do
        self:onHostEvent(event.kind, event.args)
    end
end

---Sends a request; `method(owner, response)` is called once when it finishes.
---@generic T
---@param options windy.HttpOptions
---@param owner T
---@param method fun(owner: T, response: windy.HttpResponse)
---@return windy.Http
function Http.request(options, owner, method)
    return Http.new(options, owner, method)
end

---@generic T
---@param server string
---@param path string
---@param owner T
---@param method fun(owner: T, response: windy.HttpResponse)
---@return windy.Http
function Http.get(server, path, owner, method)
    return Http.new({ method = "GET", server = server, path = path }, owner, method)
end

---@generic T
---@param server string
---@param path string
---@param body any
---@param owner T
---@param method fun(owner: T, response: windy.HttpResponse)
---@return windy.Http
function Http.post(server, path, body, owner, method)
    return Http.new({ method = "POST", server = server, path = path, body = body }, owner, method)
end

---@param kind integer
---@param args table?
function Http:onHostEvent(kind, args)
    if kind ~= EventKind.HttpDone or args == nil then
        return
    end
    Dispatcher.releaseRequest(self.handle)
    local status = tonumber(args.status)
    if status == nil or status ~= math.floor(status) then
        status = 0
    end
    local body = args.body
    if type(body) ~= "string" then
        body = ""
    end
    local decoded = nil
    if body ~= "" then
        decoded = Json.decode(body)
    end
    ---@type windy.HttpResponse
    local response = {
        status = status,
        body = body,
        ok = status >= 200 and status < 300,
        json = decoded,
    }
    self.callback:invoke(response)
end

return Http
