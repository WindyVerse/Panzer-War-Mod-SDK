-- pw: the API a mode pack's rules see (Docs/dev/ModePack/README.md). Lua 5.3 subset, runs inside the rules sandbox.
--
-- The bootstrap loads this chunk with the prelude environment and calls it once with the host table (plain values
-- only). Nothing here exposes `host`. The shared core (windy/core.lua: classes, signals, timers, text, storage, sound,
-- JSON, UI) is copied in first; the battle namespaces (battle, bot, zone, map, score, hud, trigger, sound) are added on
-- top.

---@type table
local host = ...

local Runtime = require("windy.internal.Runtime")
Runtime.attach(host)

local Dispatcher = require("windy.internal.Dispatcher")
local Panel = require("pw.internal.Panel")
local Api = require("pw.internal.Api")
local Mode = require("pw.Mode")

local EVENT_LOAD = 1
local EVENT_START = 2
local EVENT_TICK = 3
local EVENT_VEHICLE_READY = 4
local EVENT_KILL = 5
local EVENT_DAMAGE = 6
local EVENT_TRIGGER = 7
local EVENT_TIMER = 8
local EVENT_COUNTDOWN_DONE = 9
local EVENT_END = 10
local EVENT_ACTION = 11
local EVENT_RADIAL = 12
local EVENT_UI_FIRST = 20
local EVENT_UI_LAST = 23

-- The windy EventKind of a timer: core timer objects (pw.time.after) are routed through the core dispatcher.
local CORE_TIMER_EVENT = 20

local ANY_TEAM = -1

---@class pw : windy.Core
---@field Mode pw.Mode
---@field battle pw.Battle
---@field score pw.Score
---@field hud pw.Hud
---@field trigger pw.Trigger
---@field map pw.Map
---@field bot pw.Bot
---@field zone pw.Zone
---@field sound pw.Sound
---@field input pw.Input
---@field fx pw.Fx
local pw = {}
for name, value in pairs(require("windy.core")) do
    pw[name] = value
end

pw.Mode = Mode

---@enum pw.Team
pw.Team = { Red = 0, Blue = 1, Any = ANY_TEAM }
---@enum pw.Outcome
pw.Outcome = { Victory = 1, Defeat = 2, Draw = 3 }
---@enum pw.BotFlag
pw.BotFlag = { None = 0, ChaseLocalPlayer = 1 }
---@enum pw.BotOrder
pw.BotOrder = { Patrol = 0, Move = 1, Hold = 2, Attack = 3, Follow = 4 }
---@enum pw.UnitClass
pw.UnitClass = {
    Other = 0,
    Light = 1,
    Medium = 2,
    Heavy = 3,
    TankDestroyer = 4,
    Artillery = 5,
    MainBattle = 6,
    Wheeled = 7,
    Aircraft = 8,
    Infantry = 9,
}
---@enum pw.ActionPhase
pw.ActionPhase = { Pressed = 1, Released = 2 }
---@enum pw.Difficulty
pw.Difficulty = { Default = -1, Easy = 0, Normal = 1, Hard = 2 }
---@enum pw.PointKind
pw.PointKind = { Patrol = 0, RedSpawn = 1, BlueSpawn = 2 }
---@enum pw.Buff
pw.Buff = {
    DamageTaken = 1,
    EnginePower = 2,
    MaxSpeed = 3,
    ReloadTime = 4,
    Damage = 5,
    Penetration = 6,
    TurretTraverse = 7,
}

pw.battle = Api.battle
pw.score = Api.score
pw.hud = Api.hud
pw.trigger = Api.trigger
pw.map = Api.map
pw.bot = Api.bot
pw.zone = Api.zone
pw.sound = Api.sound
pw.input = Api.input
pw.fx = Api.fx

-- ---------- options and rules ----------

---The setup option as text (segment index, "true" / "false", or the number); nil when mode.json has no such option.
---@param id string
---@return string|nil
function pw.option(id)
    return host.option(id)
end

---The setup option as a number, else default.
---@param id string
---@param default number
---@return number
function pw.optionNumber(id, default)
    local value = tonumber(host.option(id))
    if value == nil then
        return default
    end
    return value
end

---@param id string
---@return boolean
function pw.optionBool(id)
    return host.option(id) == "true"
end

---mode.json "rules" value as text; nil when absent.
---@param key string
---@return string|nil
function pw.rule(key)
    return host.rule(key)
end

---mode.json "rules" value as a number, else default.
---@param key string
---@param default number
---@return number
function pw.ruleNumber(key, default)
    local value = tonumber(host.rule(key))
    if value == nil then
        return default
    end
    return value
end

-- ---------- map and bot orders ----------

---A point of a list (1-based; pw.PointKind, default Patrol), snapped to the ground; nil when there is none.
---@param index integer
---@param kind integer?
---@return number? x
---@return number? y
---@return number? z
function pw.map.point(index, kind)
    if kind == nil then
        kind = 0
    end
    local ok, x, y, z = host.mapPoint(kind, index - 1)
    if not ok then
        return nil
    end
    return x, y, z
end

---Drive to the point and hold there.
---@param uid integer
---@param x number
---@param y number
---@param z number
---@return boolean
function pw.bot.move(uid, x, y, z)
    return host.botOrder(uid, pw.BotOrder.Move, x, y, z, 0)
end

---Stop and hold where it is.
---@param uid integer
---@return boolean
function pw.bot.hold(uid)
    return host.botOrder(uid, pw.BotOrder.Hold, 0, 0, 0, 0)
end

---Hunt a live enemy unit's vehicle; false, with the order unchanged, when the target is dead, unknown or no enemy.
---@param uid integer
---@param target integer
---@return boolean
function pw.bot.attack(uid, target)
    -- The host reads target 0 as "attack the point".
    if target == nil or target == 0 then
        return false
    end
    return host.botOrder(uid, pw.BotOrder.Attack, 0, 0, 0, target)
end

---Drive at a point, fighting what it meets.
---@param uid integer
---@param x number
---@param y number
---@param z number
---@return boolean
function pw.bot.attackAt(uid, x, y, z)
    return host.botOrder(uid, pw.BotOrder.Attack, x, y, z, 0)
end

---Back to its own tasks (patrol, attack what it meets).
---@param uid integer
---@return boolean
function pw.bot.patrol(uid)
    return host.botOrder(uid, pw.BotOrder.Patrol, 0, 0, 0, 0)
end

---Follow the leader's vehicle in a slot right / back metres from it (both nil = the native random slot).
---@param uid integer
---@param leader integer
---@param right number?
---@param back number?
---@return boolean
function pw.bot.follow(uid, leader, right, back)
    return host.botOrder(uid, pw.BotOrder.Follow, right or 0, 0, back or 0, leader)
end

-- ---------- queries (one reused result table per function) ----------

local aimResult = {}

---The local player's crosshair ray; nil when it hits nothing. Reused table: valid until the next call.
---@param maxDistance number?
---@return pw.Aim|nil
function pw.battle.aim(maxDistance)
    local ok, x, y, z, nx, ny, nz, uid, distance = host.aim(maxDistance or 1000)
    if not ok then
        return nil
    end
    aimResult.x, aimResult.y, aimResult.z = x, y, z
    aimResult.nx, aimResult.ny, aimResult.nz = nx, ny, nz
    aimResult.uid = uid
    aimResult.distance = distance
    return aimResult
end

local unitResult = {}

---A tracked unit's state; nil for an unknown uid. Reused table: valid until the next call.
---@param uid integer
---@return pw.Unit|nil
function pw.battle.unit(uid)
    local ok, team, alive, health, maxHealth, rank, unitClass, x, y, z, yaw = host.unitState(uid)
    if not ok then
        return nil
    end
    unitResult.uid = uid
    unitResult.team = team
    unitResult.alive = alive
    unitResult.health = health
    unitResult.maxHealth = maxHealth
    unitResult.rank = rank
    unitResult.class = unitClass
    unitResult.name = host.unitName(uid)
    unitResult.guid = host.unitGuid(uid)
    unitResult.x, unitResult.y, unitResult.z = x, y, z
    unitResult.yaw = yaw
    return unitResult
end

local nearResult = {}

---Uids of live tracked units within radius (2D), nearest first, at most 32. Reused array: valid until the next call.
---@param x number
---@param y number
---@param z number
---@param radius number
---@param team integer?
---@return integer[]
function pw.battle.near(x, y, z, radius, team)
    local count = host.near(x, y, z, radius, team or ANY_TEAM)
    for i = 1, count do
        nearResult[i] = host.nearAt(i - 1)
    end
    for i = #nearResult, count + 1, -1 do
        nearResult[i] = nil
    end
    return nearResult
end

-- ---------- effects ----------

---An HE blast fired from the attacker's main weapon. Id, 0 refused.
---@param attacker integer
---@param x number
---@param y number
---@param z number
---@param opts pw.ExplosionOptions?
---@return integer
function pw.battle.explosion(attacker, x, y, z, opts)
    opts = opts or {}
    return host.explosion(attacker, x, y, z, opts.radius or 8, opts.damage or 400, opts.penetration or 40,
        opts.delay or 0, opts.size or "medium")
end

---A smoke area. Id, 0 refused.
---@param x number
---@param y number
---@param z number
---@param opts pw.SmokeOptions?
---@return integer
function pw.fx.smoke(x, y, z, opts)
    opts = opts or {}
    return host.smoke(x, y, z, opts.radius or 20, opts.seconds or 20)
end

-- ---------- the objective line ----------

---The battle HUD's line under the score bar; nil hides it.
---@param text string|nil
---@param opts pw.ObjectiveOptions?
function pw.hud.objective(text, opts)
    opts = opts or {}
    host.objective(text, opts.detail, opts.progress or -1, opts.urgent == true)
end

-- ---------- markers and the radial ----------

local function markerLabel(opts)
    if opts.label == nil then
        return nil
    end
    return pw.text(opts.label, opts.args)
end

---A marker on a unit (uid) or a point ({x, y, z}). Handle, 0 at the cap.
---@param target integer|pw.Point
---@param opts pw.MarkerOptions?
---@return integer
function pw.hud.marker(target, opts)
    opts = opts or {}
    local uid, x, y, z = 0, 0, 0, 0
    if type(target) == "table" then
        x, y, z = target.x or 0, target.y or 0, target.z or 0
    else
        uid = target
    end
    local world = opts.world ~= false
    local minimap = opts.minimap ~= false
    return host.markerAdd(uid, x, y, z, opts.shape or "pin", opts.icon or "none", opts.color or "neutral",
        markerLabel(opts), world, minimap, opts.seconds or 0)
end

---Changes a marker's icon, color, label or point.
---@param handle integer
---@param opts pw.MarkerOptions
function pw.hud.updateMarker(handle, opts)
    local point = opts.point
    local hasPoint = point ~= nil
    local x, y, z = 0, 0, 0
    if hasPoint then
        x, y, z = point.x or 0, point.y or 0, point.z or 0
    end
    host.markerUpdate(handle, hasPoint, x, y, z, opts.icon, opts.color, markerLabel(opts))
end

local radialSerial = 0
local radialOwner = nil
local radialMethod = nil

local function closeRadialHandler(serial, id)
    if serial ~= radialSerial or radialMethod == nil then
        return
    end
    local owner, method = radialOwner, radialMethod
    radialOwner, radialMethod = nil, nil
    method(owner, id)
end

---Opens the game's radial menu; method(owner, id) gets the picked id or nil. False when refused.
---@param items pw.RadialItem[]
---@param owner any
---@param method fun(owner: any, id: string|nil)
---@param opts pw.RadialOptions?
---@return boolean
function pw.hud.radial(items, owner, method, opts)
    opts = opts or {}
    local list = {}
    for i, item in ipairs(items) do
        list[i] = {
            id = item.id,
            label = pw.text(item.label or item.id, item.args),
            icon = item.icon or "none",
            enabled = item.enabled ~= false,
            cooldown = item.cooldown or 0,
        }
    end
    local previousOwner, previousMethod = radialOwner, radialMethod
    radialOwner, radialMethod = nil, nil
    local serial = host.radialOpen(pw.json.encode(list), opts.action)
    if serial == 0 then
        radialOwner, radialMethod = previousOwner, previousMethod
        return false
    end
    if previousMethod ~= nil then
        previousMethod(previousOwner, nil)
    end
    radialSerial = serial
    radialOwner, radialMethod = owner, method
    return true
end

-- ---------- actions ----------

local actionHandlers = {}
local actionEvent = {}
local actionAim = {}

---The handler of a mode.json action, one per id; nil method removes it.
---@param id string
---@param owner any
---@param method (fun(owner: any, e: pw.ActionEvent))|nil
function pw.input.onAction(id, owner, method)
    if method == nil then
        actionHandlers[id] = nil
        return
    end
    actionHandlers[id] = { owner = owner, method = method }
end

---How the game's own HUD shows a mode.json action; each call sets the whole state.
---@param id string
---@param opts pw.ActionState?
function pw.input.setAction(id, opts)
    opts = opts or {}
    local label = nil
    if opts.label ~= nil then
        label = pw.text(opts.label, opts.args)
    end
    host.actionState(id, label, opts.visible ~= false, opts.enabled ~= false, opts.cooldown or 0)
end

local function dispatchAction(args)
    local handler = actionHandlers[args.id]
    if handler == nil then
        return
    end
    actionEvent.id = args.id
    actionEvent.phase = args.phase
    actionEvent.uid = args.uid
    if args.hasAim then
        actionAim.x, actionAim.y, actionAim.z = args.x, args.y, args.z
        actionAim.nx, actionAim.ny, actionAim.nz = args.nx, args.ny, args.nz
        actionAim.uid = args.target
        actionAim.distance = args.distance
        actionEvent.aim = actionAim
    else
        actionEvent.aim = nil
    end
    handler.method(handler.owner, actionEvent)
end

-- ---------- dispatch ----------

local modeClass = nil
local instance = nil

---Registers the rules class the Load event instantiates. The bootstrap calls it with the class the entry returned.
---@param cls table a pw.Mode subclass
function pw.run(cls)
    if type(cls) ~= "table" or type(cls.new) ~= "function" then
        error("pw.run: a pw.Mode class is required", 2)
    end
    modeClass = cls
end

-- Errors of a rules hook reach the host (it counts them; ten in a row stop the mode). Panel events and core timer
-- objects go through the core dispatcher, which logs a failing handler with its traceback.
local function dispatch(kind, handle, args)
    if kind >= EVENT_UI_FIRST and kind <= EVENT_UI_LAST then
        Panel.dispatch(kind, handle, args)
        return
    end
    if kind == EVENT_LOAD then
        if modeClass == nil then
            error("the rules entry returned no pw.Mode class")
        end
        instance = modeClass.new()
        instance:onLoad()
        return
    end
    if kind == EVENT_TIMER then
        Dispatcher.dispatch(CORE_TIMER_EVENT, handle, nil)
        return
    end
    if instance == nil then
        return
    end
    if kind == EVENT_ACTION then
        dispatchAction(args)
    elseif kind == EVENT_RADIAL then
        closeRadialHandler(handle, args.id)
    elseif kind == EVENT_TICK then
        instance:onTick(args.dt)
    elseif kind == EVENT_KILL then
        instance:onKill(handle, args.team, args.killer)
    elseif kind == EVENT_DAMAGE then
        instance:onDamage(handle, args.damage, args.attacker)
    elseif kind == EVENT_VEHICLE_READY then
        instance:onVehicleReady(handle)
    elseif kind == EVENT_TRIGGER then
        instance:onTrigger(handle, args.uid, args.entered)
    elseif kind == EVENT_COUNTDOWN_DONE then
        instance:onCountdownDone(handle)
    elseif kind == EVENT_START then
        instance:onStart()
    elseif kind == EVENT_END then
        instance:onEnd()
    end
end

host.setDispatcher(dispatch)

return pw
