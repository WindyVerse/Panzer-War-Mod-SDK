---@meta pw

-- Definitions of the mode pack API (Docs/dev/ModePack/README.md), Lua 5.3 subset. The implementation is pw/init.lua.
-- Rules classes: `local pw = require("pw")`, `local Rules = pw.class("Rules", pw.Mode)`, return Rules from the entry.
-- Players are battle player uids (integers); teams are pw.Team values.
-- pw copies the shared core (windy.Core in windy.d.lua: class, Signal, time, format, text, log, json, storage, audio,
-- has); a pack's .luarc.json library lists Sdk/ModePack/LuaDefs and Sdk/MiniGame/LuaDefs.
-- Interactive modal panels: require("pw.ui") (pw.ui.d.lua) with windy screens and generated views (windy.d.lua).
-- The battle namespaces below are generated from the C# primitives (Docs/dev/LuaSandbox.md).

---Loads a module and returns its value; a module loads once and a chunk returning nothing gives true. "pw",
---"pw.ui", "windy" and the windy core modules come from the game; any other name is a file of the pack's
---Lua folder (a dot is a folder separator). Raises an error when the module is not found or loads itself in a loop.
---@param moduleName string
---@return any
function require(moduleName) end

---The mode pack API, got with require("pw"): the shared windy core (class, Signal, time, text, log, json,
---storage, audio) plus the battle namespaces below, which are generated from the C# primitives.
---@class pw : windy.Core
---@field Mode pw.Mode
---@field Team { Red: integer, Blue: integer, Any: integer } Any (-1) means every team where a team is optional
---@field Outcome { Victory: integer, Defeat: integer, Draw: integer } the ways pw.score.finish ends a battle
---@field BotFlag { None: integer, ChaseLocalPlayer: integer } spawn flags; ChaseLocalPlayer drives the bot at the local player's vehicle and keeps following it
---@field BotOrder { Patrol: integer, Move: integer, Hold: integer, Attack: integer, Follow: integer } what pw.bot.order reports
---@field UnitClass { Other: integer, Light: integer, Medium: integer, Heavy: integer, TankDestroyer: integer, Artillery: integer, MainBattle: integer, Wheeled: integer, Aircraft: integer, Infantry: integer } the kinds of pw.Unit.class
---@field ActionPhase { Pressed: integer, Released: integer } the phases of pw.ActionEvent
---@field Difficulty { Default: integer, Easy: integer, Normal: integer, Hard: integer } Default (-1) is the battle's own
---@field PointKind { Patrol: integer, RedSpawn: integer, BlueSpawn: integer } the point lists of pw.map
---@field Buff { DamageTaken: integer, EnginePower: integer, MaxSpeed: integer, ReloadTime: integer, Damage: integer, Penetration: integer, TurretTraverse: integer } the kinds of pw.battle.addBuff; the value is a multiplier coefficient (0.15 = +15 %)
---@field battle pw.Battle
---@field score pw.Score
---@field hud pw.Hud
---@field trigger pw.Trigger
---@field map pw.Map
---@field zone pw.Zone
---@field bot pw.Bot
---@field sound pw.Sound
---@field input pw.Input
---@field fx pw.Fx
local pw = {}

---@alias pw.Team integer
---@alias pw.Outcome integer
---@alias pw.BotFlag integer
---@alias pw.Difficulty integer
---@alias pw.PointKind integer
---@alias pw.Buff integer
---@alias pw.BotOrder integer
---@alias pw.UnitClass integer
---@alias pw.ActionPhase integer

---A position in world metres.
---@class pw.Point
---@field x number
---@field y number
---@field z number

---The crosshair ray's hit (pw.battle.aim, an action event). A reused table: copy the fields you keep.
---@class pw.Aim
---@field x number the hit point in world metres
---@field y number
---@field z number
---@field nx number surface normal
---@field ny number
---@field nz number
---@field uid integer the tracked unit hit (friend or foe), 0 for the ground or an untracked vehicle; a ground hit within 8 m (2D) of a unit snaps the uid to it while the point stays on the ground
---@field distance number metres from the camera

---A tracked unit (pw.battle.unit). A reused table: valid until the next pw.battle.unit call.
---@class pw.Unit
---@field uid integer
---@field team pw.Team
---@field alive boolean false once its vehicle is destroyed; health and the position read 0 then
---@field health number hit points; in the Module damage mode the share of module hit points left x 100
---@field maxHealth number hit points; 100 in the Module damage mode
---@field rank integer the rank of the vehicle it was spawned with, 0 before one was requested
---@field class pw.UnitClass known once the vehicle is ready (Other before)
---@field name string the player's nickname
---@field guid string? the load guid of its vehicle; nil before a vehicle was requested
---@field x number world metres of the vehicle
---@field y number
---@field z number
---@field yaw number degrees, the heading of the vehicle (0..360)

---A press or release of a mode.json action (pw.input.onAction). The event and its aim are reused tables: copy what you keep.
---@class pw.ActionEvent
---@field id string the mode.json action id
---@field phase pw.ActionPhase
---@field uid integer the player who pressed it (the local player's uid offline)
---@field aim pw.Aim|nil the 1000 m aim ray at the press; nil on release or when the ray hits nothing

---@class pw.ExplosionOptions
---@field radius number? metres, default 8, clamped to 1..40
---@field damage number? default 400, clamped to 0..32767
---@field penetration number? mm, default 40, clamped to 0..32767
---@field delay number? seconds before the blast, default 0; the blast is dropped when the attacker is gone by then
---@field size "small"|"medium"|"large"|nil the built-in HE effect, default medium

---@class pw.SmokeOptions
---@field radius number? metres, default 20, clamped to 5..40
---@field seconds number? default 20, clamped to 1..60

---@alias pw.Icon "none"|"binoculars"|"zoomtype"|"camera"|"crew"|"trailer"|"enginestart"|"landinggear"|"flaps"|"wingfold"|"cockpitview"|"thermal"|"aimcontrol"|"stickcontrol"|"gravitycontrol"|"calibrate"|"hover"|"burstfire"|"switchstore"|"gunnermode"|"hawkeye"|"reload"|"resupply"|"weaponlight"|"turnleft"|"turnright"|"stabilizer"|"xray"|"hatch"|"drive"|"sight"|"attackmode"
---@alias pw.Color "ally"|"enemy"|"neutral"|"objective"|"warning"|"muted"
---@alias pw.MarkerShape "pin"|"tag"|"ring"|"dot"

---@class pw.ObjectiveOptions
---@field detail string? dimmer text after the objective (resources, lives)
---@field progress number? 0..1, a thin bar under the line; nil for none
---@field urgent boolean? draws the line in the accent colour, default false

---@class pw.ActionState
---@field label string? a text key (as pw.text), default the action's mode.json label
---@field args table? {name} values for the label
---@field visible boolean? whether the action menu lists it, default true
---@field enabled boolean? default true; false dims the entry and it cannot be picked
---@field cooldown number? 0..1 left of a cooldown, drawn over the icon; above 0 the entry cannot be picked

---@class pw.MarkerOptions
---@field shape pw.MarkerShape? default pin, kept at the screen edge while off screen; a tag hides then; dot draws on the maps only
---@field icon pw.Icon? default none
---@field color pw.Color? default neutral
---@field label string? a text key (as pw.text), shown under the pin
---@field args table? {name} values for the label
---@field world boolean? on screen, default true
---@field minimap boolean? on the minimap and tactical map, default true
---@field seconds number? battle seconds until it removes itself, default never
---@field point pw.Point? updateMarker only: moves it to a point (detaches it from its unit)

---@class pw.RadialItem
---@field id string
---@field label string? a text key (default the id)
---@field args table? {name} values for the label
---@field icon pw.Icon? default none
---@field enabled boolean? default true; false dims the slice and it cannot be picked
---@field cooldown number? 0..1 left of a cooldown, drawn over the icon; above 0 the slice cannot be picked

---@class pw.RadialOptions
---@field action string? the held mode.json action that opened it: the wheel picks on its release; without it the cursor points and a click picks

---True when this client supports the named capability (see pw.Capability); false for an unknown name. Check it
---before using a feature newer than the pack's minRuntime.
---@param name pw.Capability|string
---@return boolean
function pw.has(name) end

---Registers the rules class the Load event instantiates. The game's bootstrap calls it with the class the pack's
---entry module returned, so a pack does not call it itself. Raises an error when cls is not a table with a new function.
---@param cls table a pw.Mode subclass
function pw.run(cls) end

-- <generated:capabilities> Tools/LuaSandbox/gen_sandbox_api.py
-- Runtime version 5. Capabilities: pw.has(name) is true for these on this client.
---@alias pw.Capability "storage"|"audio"|"ui.panel"|"time.unscaled"|"zone"|"bot.orders"
-- </generated:capabilities>

-- <generated:api> Tools/LuaSandbox/gen_sandbox_api.py
---The setup option as text: "true" / "false" for a toggle, the 0-based index of a segment, or the slider number. nil
---when mode.json has no such option, and in onLoad (the player has not chosen yet).
---@param id string
---@return string?
function pw.option(id) end

---The setup option as a number; default when the option is unknown, not chosen yet (onLoad) or a toggle.
---@param id string
---@param default number
---@return number
function pw.optionNumber(id, default) end

---True for a toggle that is on; false for an off toggle, an unknown id, a segment or a slider.
---@param id string
---@return boolean
function pw.optionBool(id) end

---mode.json "rules" value as text (a number or boolean in its plain form); nil when absent. Readable from onLoad.
---@param key string
---@return string?
function pw.rule(key) end

---mode.json "rules" value as a number; default when absent or not numeric.
---@param key string
---@param default number
---@return number
function pw.ruleNumber(key, default) end

---Players and units of the battle: spawning, state, repair, buffs, explosions and the crosshair ray.
---@class pw.Battle
---@field localPlayer fun(): integer The local player's uid (-1 in the offline host).
---@field playerTeam fun(): pw.Team The local player's team (mode.json teams.player, Red by default).
---@field enemyTeam fun(): pw.Team The team the local player fights (the other one).
---@field selectedRank fun(): integer The rank of the vehicle the player picked in the setup screen; 0 when none was picked (for example when mode.json lets the rules choose vehicles).
---@field spawnLocal fun(): boolean Requests the local player's picked vehicle at a team spawn point (the team's spawn centre after 10 s without a free point); onVehicleReady follows. False while it lives or a spawn is pending, with no picked vehicle, or before the start and after the end.
---@field spawnBot fun(team: pw.Team, minRank: integer, maxRank: integer, flags: pw.BotFlag?): integer Spawns a bot of the pack's vehicle types in [minRank, maxRank] (widened step by step when empty) at a team spawn point; onVehicleReady follows. Refused for a team other than Red or Blue, before the start and after the end, with no matching vehicle, and at mode.json bots.maxAlive (default 20, at most 40), which also counts dead bots not yet removed. Returns uid, 0 when refused.
---@field remove fun(uid: integer) Removes a bot and its vehicle at once; no onKill follows and its uid is forgotten. Ignored for the local player and for unknown uids.
---@field isAlive fun(uid: integer): boolean Whether the player has a live vehicle; false for an unknown or removed uid and for a player without a vehicle.
---@field teamOf fun(uid: integer): pw.Team The player's team; Any for an unknown or removed uid.
---@field rankOf fun(uid: integer): integer The rank of the vehicle the player was spawned with; 0 for an unknown uid or before a vehicle was requested.
---@field damageDealt fun(uid: integer): integer Total damage the player dealt this battle, all lives; 0 for an unknown uid.
---@field kills fun(uid: integer): integer Enemy vehicles the player destroyed this battle, all lives; 0 for an unknown uid.
---@field supply fun(uid: integer): boolean Refills ammunition and hit points of a live vehicle; false for an unknown uid, a dead player or a vehicle that cannot be supplied.
---@field aliveCount fun(team: pw.Team?): integer Live tracked players of a team, the local player included (default Any).
---@field setBotAttackRange fun(meters: number) Sets the range in metres within which bots engage targets (default 500; a negative value becomes 0).
---@field spawnCenter fun(team: pw.Team): number?, number?, number? The centre of a team's spawn points: any team other than Red answers with Blue's, and a map without spawn points gives 0, 0, 0. Offline it never returns nil.
---@field position fun(uid: integer): number?, number?, number? The world position of a player's vehicle in metres; nil for an unknown uid or a player without a live vehicle.
---@field aim fun(maxDistance: number?): pw.Aim|nil The local player's crosshair ray over terrain, buildings and vehicles (default 1000 m, clamped to 1..3000); the player's own vehicle and enemies hidden in smoke are skipped. nil when it hits nothing. The table is reused: valid until the next pw.battle.aim call.
---@field unit fun(uid: integer): pw.Unit|nil A tracked unit's state; nil for an unknown or removed uid. A dead unit answers alive = false with zero health and position. The table is reused: valid until the next pw.battle.unit call.
---@field near fun(x: number, y: number, z: number, radius: number, team: pw.Team?): integer[] Uids of live tracked units, the local player included, within radius metres of the point measured in 2D (y is ignored), nearest first, at most 32; team defaults to Any. The array is reused: valid until the next pw.battle.near call.
---@field repair fun(uid: integer, share: number): boolean Adds share (0..1, clamped) of max hit points in the hit point and hybrid damage modes, and of every module's in the module and hybrid modes. False for an unknown uid, a dead vehicle or a share of 0 or less.
---@field place fun(uid: integer, x: number, y: number, z: number, yaw: number?): boolean Rules authority: moves a live unit to the point, dropped from 0.5 m above the ground, with its velocity cleared (yaw in degrees, a negative yaw keeps the heading). False for an unknown uid, a destroyed unit or a flying aircraft. An online host may refuse it.
---@field addBuff fun(uid: integer, buffKind: pw.Buff, value: number, seconds: number?): integer A multiplier buff on a live vehicle (0.15 = +15 %, -0.25 = -25 %) for seconds of battle time (0 = until removed or the vehicle is destroyed; a respawn is a new vehicle). Returns handle, 0 refused (unknown kind, unknown or dead player, 64 live).
---@field removeBuff fun(handle: integer) Ends a buff from addBuff; unknown handles are ignored.
---@field explosion fun(attacker: integer, x: number, y: number, z: number, opts: pw.ExplosionOptions?): integer An HE blast fired delay seconds later from the main gun of a live ground vehicle, dropped if the attacker is gone by then: armour, damage modes and kill credit apply, its team and spawn-protected vehicles are spared, radius is clamped to 1..40 m. In the Module damage mode the damage sets the charge: its blast energy equals the damage. Returns an id, 0 when refused (no such attacker, 32 pending, 16 in a second, before the start or after the end).

---The score bar, countdown and notice banners, result figures and the end of the battle.
---@class pw.Score
---@field board fun(friendly: integer, enemy: integer, friendlyTotal: integer?, enemyTotal: integer?) Sets the battle score bar: the scores of the local player's team and of the enemy, and the totals that scale the two fill bars (a total of 0 or less leaves its bar empty).
---@field captions fun(friendly: string|nil, enemy: string|nil) Names what the two scores of pw.score.board count, in small text under each side of the bar; nil or an empty text hides that caption (the default).
---@field setPlayer fun(uid: integer, score: integer) Sets the local player's score, which becomes the result's score (a negative value counts as 0); other uids are ignored.
---@field countdown fun(seconds: integer, title: string?, text: string?): integer Shows the host countdown banner for seconds (negative counts as 0) with an optional title and text, plain strings and not text keys; onCountdownDone(id) follows at zero. Returns countdown id.
---@field notice fun(title: string?, text: string?) Shows a banner with a title and a text, plain strings and not text keys, and no countdown.
---@field stat fun(key: string, value: any) Records a result figure sent with the result: the value goes through tostring and is cut to 64 characters, a key over 64 characters is dropped, a new key beyond the 16th is ignored, and a repeated key overwrites.
---@field finish fun(outcome: pw.Outcome) Ends the battle with Victory, Defeat or Draw: shows the panel, sends the result and clears pending timers; no tick or event reaches the rules after it. Ignored before the start, after the first call and for any other outcome.

---HUD elements by UXML name, markers on units or points, and the radial menu.
---@class pw.Hud
---@field text fun(name: string, text: any) Sets the text of the HUD element with that UXML name (the value goes through tostring); ignored for an unknown name or an element without text. Without a pack HUD a plain label is created per name.
---@field objective fun(text: string|nil, opts: pw.ObjectiveOptions?) The battle HUD's one line under the score bar: what to do now, with a dimmer detail and a thin progress bar. Each call replaces the whole line; nil hides it. Keep it short: it is the place for the objective, instead of a panel of the pack's own.
---@field visible fun(name: string, visible: boolean) Shows or hides the HUD element with that UXML name; ignored for an unknown name.
---@field class fun(name: string, className: string, enabled: boolean) Adds or removes a USS class on the HUD element with that UXML name; ignored for an unknown name or an empty class.
---@field marker fun(target: integer|pw.Point, opts: pw.MarkerOptions?): integer A marker on a tracked unit (it follows the unit, hides while the unit is dead and goes when it is removed) or on a point, on screen and / or on the maps. Returns the handle, 0 for an unknown unit or when 32 markers exist.
---@field updateMarker fun(handle: integer, opts: pw.MarkerOptions) Changes a marker's icon, color or label (only the fields given), or moves it to opts.point, which detaches it from its unit; shape, world, minimap and seconds cannot change. Unknown handles are ignored.
---@field removeMarker fun(handle: integer) Removes a marker; unknown handles are ignored. A marker also goes when its seconds run out or its unit is removed.
---@field radial fun(items: pw.RadialItem[], owner: any, method: fun(owner: any, id: string|nil), opts: pw.RadialOptions?): boolean Opens the game's radial menu with 1 to 8 items (more are refused); method(owner, id) gets the picked id once, or nil when cancelled or replaced by another radial. False when refused: before the start, after the end, no items, too many items or an item without an id.
---@field closeRadial fun() Closes the open radial without a pick, and its method then gets nil; does nothing when none is open.

---Trigger areas that report tracked vehicles entering and leaving (Mode:onTrigger).
---@class pw.Trigger
---@field circle fun(x: number, z: number, radius: number, team: pw.Team?): integer A circular trigger area at x, z with the radius in metres (height is ignored): onTrigger(id, uid, true) when a live tracked vehicle of the team (default Any) is inside at a logic update, and (id, uid, false) when it leaves or is destroyed. At most 64 triggers. Returns trigger id, 0 at the cap.
---@field rect fun(x: number, z: number, halfX: number, halfZ: number, yawDegrees: number?, team: pw.Team?): integer A rectangular trigger area centred at x, z with half sizes in metres, turned by yawDegrees; events as for trigger.circle. At most 64 triggers. Returns trigger id, 0 at the cap.
---@field remove fun(trigger: integer) Removes a trigger without leave events for units inside it; unknown ids are ignored.

---The scene's patrol and spawn points and ground rings.
---@class pw.Map
---@field pointCount fun(kind: pw.PointKind?): integer Points of a map list (default Patrol); 0 for an unknown kind and before onStart, when the lists are read.
---@field point fun(index: integer, kind: pw.PointKind?): number?, number?, number? A point of a list (1-based, default Patrol) in world metres, snapped to the ground; nil for an index out of range and before onStart.
---@field ring fun(x: number, y: number, z: number, radius: number): integer A ground ring at the point with the radius in metres: a marker without gameplay. Returns ring id, 0 when refused (radius 0 or less, 32 rings).
---@field removeRing fun(ring: integer) Removes a ring; unknown ids are ignored.

---Bots at a point and the orders they take.
---@class pw.Bot
---@field spawnAt fun(team: pw.Team, vehicleGuid: string?, minRank: integer?, maxRank: integer?, x: number, y: number, z: number, yawDegrees: number?, flags: pw.BotFlag?): integer A bot 1 m above the ground at the point, facing yawDegrees: an exact vehicle (vehicleGuid) or, with vehicleGuid nil, one of the pack's types in [minRank, maxRank]. Refused as for pw.battle.spawnBot (same bot cap, team and start rules) and for an unknown vehicleGuid; onVehicleReady follows. Returns uid, 0 when refused.
---@field move fun(uid: integer, x: number, y: number, z: number): boolean Drive to the point (put on the ground) and hold there. True when accepted, false for an unknown uid or the local player; an order waits for a vehicle that can take it and survives a respawn.
---@field hold fun(uid: integer): boolean Stop where it is and hold. True when accepted, false as for bot.move.
---@field attack fun(uid: integer, target: integer): boolean Hunt a live enemy unit's vehicle. False as for bot.move and for a target that is dead, unknown or no enemy (the bot keeps its order); once the target dies the order turns into Patrol.
---@field attackAt fun(uid: integer, x: number, y: number, z: number): boolean Drive at the point (put on the ground), fighting what it meets. True when accepted, false as for bot.move.
---@field patrol fun(uid: integer): boolean Back to its own tasks (patrol, attack what it meets). True when accepted, false as for bot.move.
---@field difficulty fun(uid: integer, difficulty: pw.Difficulty) Difficulty for this bot (Default restores the battle's own); ignored for the local player and unknown uids. Set it before the vehicle spawns to cover aiming too.
---@field order fun(uid: integer): pw.BotOrder?, number?, number?, number?, integer? The bot's current order and its point (put on the ground) or Follow slot; a bot never ordered answers Patrol. Returns pw.BotOrder order, x, y, z, target (Follow: right, 0, back, leader); nil for an unknown uid and for the local player.
---@field follow fun(uid: integer, leader: integer, right: number?, back: number?): boolean Follow the leader's live vehicle in a slot right / back metres from it (both nil = the native random slot); a leader that dies turns the order into Hold. False for an unknown or dead leader, the bot as its own leader, or as for bot.move.

---Capture zones with a ring (plugin CaptureZone).
---@class pw.Zone
---@field add fun(x: number, y: number, z: number, radius: number, armed: boolean?): integer A capture zone sphere at the point with its ring, radius in metres; armed (default) = vehicles capture it, otherwise it only shows. Needs plugin CaptureZone in mode.json plugins. Returns zone id, 0 when refused (no plugin, radius 0 or less, 8 zones).
---@field arm fun(zone: integer, armed: boolean) Arms or disarms the capture detection of a zone: a disarmed zone still shows but nobody captures it. Unknown ids are ignored.
---@field remove fun(zone: integer) Removes a zone and its ring; unknown ids are ignored.
---@field state fun(zone: integer): pw.Team?, number?, boolean? The team holding or capturing the zone (Any when none), its progress 0..1 and whether it is held outright; nil for an unknown zone.
---@field set fun(zone: integer, team: pw.Team, progress: number) Sets holder and progress (clamped to 0..1): a team other than Red or Blue, or progress 0, makes it neutral; progress 1 = held. Unknown ids are ignored.
---@field captureRate fun(perSecond: number) Progress per second one vehicle adds, all zones (default 0.1, clamped to 0..2).

---Game sounds played at a point.
---@class pw.Sound
---@field event fun(name: string, x: number?, y: number?, z: number?) Plays a game sound by its frozen name (ModeSoundTable) at the point (0, 0, 0 when omitted): explosion.small, explosion.medium, explosion.large, impact.shell, impact.bomb, splash.small, splash.large, kill, smoke.launch, thunder. Raw FMOD GUIDs and unknown names play nothing and log a warning.

---Visual effects: smoke areas.
---@class pw.Fx
---@field smoke fun(x: number, y: number, z: number, opts: pw.SmokeOptions?): integer A smoke area on the ground at the point (radius clamped to 5..40 m, duration to 1..60 s); bots lose sight of units inside it. Returns an id, 0 when refused (before the start, after the end, 8 smokes at once).
---@field removeSmoke fun(id: integer): boolean Ends a smoke from fx.smoke now; false when it already ended or the id is unknown.

---The actions declared in mode.json.
---@class pw.Input
---@field isDown fun(actionId: string): boolean Whether a mode.json action is held now (key, pad or HUD button); false for an unknown id and while a battle modal is open.
---@field onAction fun(id: string, owner: any, method: (fun(owner: any, e: pw.ActionEvent))|nil) Sets the handler of a mode.json action, one per id (a new one replaces it; a nil method removes it); it is called with a pw.ActionEvent for each press and release of the local player until the battle ends.
---@field setAction fun(id: string, opts: pw.ActionState?) How the game's own HUD shows a mode.json action: its entry in the vehicle's action menu ("menu": true) and the native button of a slot it took. Each call sets the whole state; keys press a disabled action too, so the handler can say why. Unknown ids are ignored.
-- </generated:api>

---The base class of a mode pack's rules. The entry module returns a subclass; the game creates one instance per
---battle on the Load event and calls the hooks below, all optional. Battle events are queued and delivered one at a
---time from the logic update, never inside another hook; an error in a hook is logged, and ten in a row, or a hook
---over its time or memory budget, stop the mode.
---@class pw.Mode
---@field new fun(): pw.Mode creates an instance and calls init
---@field init fun(self: pw.Mode) the constructor, run by new when the game creates the instance, just before onLoad
---@field onLoad fun(self: pw.Mode) once, when the mode starts and before the setup screen; pw.rule works here, pw.option answers nil (the player has not chosen yet); an error here stops the mode
---@field onStart fun(self: pw.Mode) once, when the battle scene and the HUD are ready; options are final, map point lists are readable, the local player exists without a vehicle (pw.battle.spawnLocal), and spawning and the clock start here
---@field onTick fun(self: pw.Mode, dt: number) every mode.json tickSeconds (default 0.25, at least 0.1) while the battle runs, after the queued events; dt is the scaled seconds since the previous tick; none after pw.score.finish
---@field onVehicleReady fun(self: pw.Mode, uid: integer) a tracked player's vehicle finished loading: a bot from pw.battle.spawnBot or pw.bot.spawnAt, or the local player's, again after each respawn
---@field onKill fun(self: pw.Mode, uid: integer, team: integer, killer: integer) a tracked player's vehicle was destroyed, the local player's too, but not a bot removed by pw.battle.remove; uid is the victim, team its pw.Team, killer the uid of the enemy player credited with it, 0 when unknown (a teammate or no player)
---@field onDamage fun(self: pw.Mode, uid: integer, damage: integer, attacker: integer) the local player's vehicle took a hit; uid is the local player, damage the damage of the hit, attacker the uid of the tracked unit that fired, 0 when unknown
---@field onTrigger fun(self: pw.Mode, trigger: integer, uid: integer, entered: boolean) a live tracked vehicle entered (true) or left (false) a trigger area, checked each logic update; a vehicle destroyed or removed inside it counts as leaving; trigger is the id from pw.trigger.circle or rect
---@field onCountdownDone fun(self: pw.Mode, countdown: integer) a countdown from pw.score.countdown reached zero; countdown is its id
---@field onEnd fun(self: pw.Mode) once when the mode is leaving: the player left after the result, quit mid-battle (reported as a quit) or left the setup screen; pw.score.finish has no effect any more

return pw
