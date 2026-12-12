local class = require("windy.class")
local Object = require("windy.Object")

---The base class of a mode pack's rules. The pack's entry module returns a subclass; the host creates one instance per
---battle on the Load event and calls the hooks below. Every hook is optional. Players and vehicles are battle player
---uids (integers), teams are pw.Team values. Battle events are queued and delivered one at a time from the logic
---update, never inside another hook; an error in a hook is logged, and ten in a row stop the mode.
---@class pw.Mode : windy.Object
---@field new fun(): pw.Mode
local Mode = class("pw.Mode", Object)

function Mode:init()
end

---Once, when the mode starts and before the setup screen. pw.rule works here; pw.option answers nil because the
---player has not chosen yet. An error here stops the mode.
function Mode:onLoad()
end

---The battle scene and the HUD are ready; spawn and start the clock. Options are final and the map point lists are
---readable. The local player exists without a vehicle (pw.battle.spawnLocal).
function Mode:onStart()
end

---At the mode's tick rate (mode.json tickSeconds, 0.25 s by default, at least 0.1 s) after the queued events; none
---after pw.score.finish.
---@param dt number scaled seconds since the previous tick
function Mode:onTick(dt)
end

---A vehicle of a player the mode spawned (or the local player's) finished loading; again after each respawn.
---@param uid integer
function Mode:onVehicleReady(uid)
end

---A vehicle of a player the mode tracks was destroyed, the local player's too (not one the rules removed).
---@param uid integer the victim
---@param team integer the victim's team
---@param killer integer the enemy player credited with it, 0 = unknown (a teammate or no player)
function Mode:onKill(uid, team, killer)
end

---The local player's vehicle took damage.
---@param uid integer the local player
---@param damage integer the damage of the hit
---@param attacker integer the tracked unit that fired, 0 = unknown
function Mode:onDamage(uid, damage, attacker)
end

---A live tracked vehicle entered or left a trigger area, checked each logic update; a vehicle destroyed or removed
---inside it counts as leaving.
---@param trigger integer the id from pw.trigger.circle or rect
---@param uid integer
---@param entered boolean
function Mode:onTrigger(trigger, uid, entered)
end

---A countdown started with pw.score.countdown reached zero.
---@param countdown integer
function Mode:onCountdownDone(countdown)
end

---The mode is leaving: the player left after the result, quit mid-battle (reported as a quit) or left the setup
---screen. pw.score.finish has no effect any more.
function Mode:onEnd()
end

return Mode
