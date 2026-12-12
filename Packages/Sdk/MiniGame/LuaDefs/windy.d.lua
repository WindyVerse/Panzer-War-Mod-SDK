---@meta windy

-- Game-facing definitions of the WindyVerse mini-game runtime (Lua 5.3 subset; runtime version below).
-- Games are type-checked against this file with lua-language-server; the implementation is the `windy` prelude
-- (windy/init.lua). Copy: Panzer-War-Mods Packages/Sdk/MiniGame/LuaDefs/windy.d.lua.
--
-- Conventions
--   * Classes: `---@class Pack.Name : windy.Object`, `local Name = windy.class("Pack.Name", windy.Object)`;
--     `Name.new(...)` creates an instance and calls `init(...)`; methods are called with `:`.
--     A subclass calls `Base.init(self, ...)` first. Declare the constructor with `---@field new fun(...): Pack.Name`.
--   * Callbacks are (owner, method) pairs: `element:onClick(self, self.onClicked)`. The owner is held weakly.
--   * Indices (board cells, arrays) are integers; board cells count row-major from 0.
--   * Only `require` brings code in: `require("windy")`, and pack modules by dotted name ("Gomoku.GomokuBoard"
--     is Lua/Gomoku/GomokuBoard.lua). There is no io, os, debug, package, load or dofile.

-- Globals of the sandbox ---------------------------------------------------------------------------------------------

---Loads a module: "windy", a windy module, or a pack module by dotted name ("Gomoku.GomokuBoard" is
---Lua/Gomoku/GomokuBoard.lua). The result is cached; a module is run once.
---@param moduleName string
---@return any
function require(moduleName) end

-- Event argument tables ---------------------------------------------------------------------------------------------

---@class windy.StartArgs
---@field game string id of the game picked in the list (`games[].id` of game.json)
---@field lang string "zh", "en" or "ja"
---@field launch windy.LaunchArgs? what to open first (a deep link, a share, the debug route)

---@class windy.LaunchArgs
---@field invite {roomId: string}? join this room (`?room=`)
---@field watch {roomId: string, token: string}? watch through this link (`?watch=<roomId>.<token>`): Room.watch(watch)
---@field replay {matchId: string, server: string?}? replay this match (`?replay=`): Room.loadRecord; server nil = the
---game's own
---@field source "deeplink"|"share"|"debug"|nil

---@class windy.PointerArgs
---@field phase integer windy.Element.PointerPhase: 0 down, 1 move, 2 up, 3 cancel (capture lost), 4 wheel
---@field x number element-local
---@field y number element-local
---@field id integer? pointer id (0 mouse, touches from 1)
---@field button integer? 0 left / touch, 1 right, 2 middle, -1 none (moves)
---@field wheel number? scroll delta on phase 4, positive = down
---@field pressed integer? bit set of held mouse buttons
---@field primary boolean? false for the second and later touches

-- Base ----------------------------------------------------------------------------------------------------------------

---Root of every windy class.
---@class windy.Object
---@field new fun(): windy.Object Creates an instance and calls `init` with the arguments.
local Object = {}

---Called by `new` with the constructor arguments.
function Object:init() end

---The class name given to `windy.class`, such as "windy.Object" or the pack's "Gomoku.Board".
---@return string
function Object:getClassName() end

-- App -----------------------------------------------------------------------------------------------------------------

---Base class of a pack's entry (Lua/main.lua returns the subclass). The host creates one instance per run with
---`new()` and calls the lifecycle methods.
---@class windy.App : windy.Object
---@field new fun(): windy.App Creates the entry instance; the host does it once per run, with no arguments.
local App = {}

---Called once when the game starts, before any other callback. Build the first screen here; `args` says which game
---was picked and how it was opened.
---@param args windy.StartArgs
function App:onStart(args) end

---The game ends; screens, timers and rooms are released after this returns.
function App:onStop() end

---The client went to the background.
function App:onPause() end

---The client is back.
function App:onResume() end

---Called every interval after `setUpdate(interval)`.
---@param dt number seconds since the last call
function App:onUpdate(dt) end

---Back button / Esc. The default leaves the game.
function App:onBack() end

---Leaves the game.
function App:exit() end

---Starts (or with 0 stops) the periodic onUpdate.
---@param intervalSeconds number
function App:setUpdate(intervalSeconds) end

-- UI ------------------------------------------------------------------------------------------------------------------

---@class windy.PointerPhase
---@field Down integer
---@field Move integer
---@field Up integer
---@field Cancel integer the element lost the pointer (no Up follows)
---@field Wheel integer

---A UI element of the current screen. One click handler and one pointer handler per element.
---@class windy.Element : windy.Object
---@field PointerPhase windy.PointerPhase
local Element = {}

---First descendant with this UXML name, or nil.
---@param name string
---@return windy.Element?
function Element:query(name) end

---Like query, but a missing element is an error.
---@param name string
---@return windy.Element
function Element:get(name) end

---Sets the text of a text element (Label, Button). Other elements ignore the call.
---@param text string
function Element:setText(text) end

---Adds or removes a USS class.
---@param className string
---@param enabled boolean
function Element:setClass(className, enabled) end

---Shows the element or hides it (display none: a hidden element takes no layout space).
---@param visible boolean
function Element:setVisible(visible) end

---Enables or disables the element: a disabled element takes no pointer or click input.
---@param enabled boolean
function Element:setEnabled(enabled) end

---Sets the background image from a sprite of the pack atlas; a name with no sprite clears the image.
---@param spriteName string
function Element:setSprite(spriteName) end

---Calls `method(owner)` when the element is clicked or tapped.
---@generic T
---@param owner T
---@param method fun(owner: T)
function Element:onClick(owner, method) end

---Calls `method(owner, args)` for pointer events (element-local coordinates).
---@generic T
---@param owner T
---@param method fun(owner: T, args: windy.PointerArgs)
function Element:onPointer(owner, method) end

---The element's layout rectangle in game-area pixels (x, y from the game area's top left); nil before the first layout.
---Capability `has("ui.rect")`.
---@return number? x
---@return number? y
---@return number? w
---@return number? h
function Element:getRect() end

---Calls `method(owner, w, h)` after the first layout and whenever the element's size changes, at most once per frame.
---Capability `has("ui.rect")`.
---@generic T
---@param owner T
---@param method fun(owner: T, w: number, h: number)
function Element:onResize(owner, method) end

---Calls `method(owner, text)` with text typed on a physical keyboard while the element is shown: printable characters,
---"\b" for Backspace and "\n" for Enter. The newest shown element that listens gets the text.
---@generic T
---@param owner T
---@param method fun(owner: T, text: string)
function Element:onText(owner, method) end

---Instantiates a UXML template (like "Common/ResultDialog") under this element.
---@param templatePath string
---@return windy.Element
function Element:clone(templatePath) end

---Sets the value of a ProgressBar element (between its low-value and high-value, 0 to 100 by default).
---@param value number
function Element:setProgress(value) end

---Sets a color of the element: property "color", "background-color" or "border-color"; color "#rrggbb" or
---"#rrggbbaa", an empty string returns to the stylesheet's. Capability `has("ui.color")`.
---@param property string
---@param color string
function Element:setColor(property, color) end

---Instantiates the template of a `<ui:Instance>` element kept hidden in the screen's UXML (a list row) under this
---element; `template` is that instance (name it lowercase-hyphen, such as "tpl-row", so it gets no view field).
---@param template windy.Element
---@return windy.Element
function Element:cloneInstance(template) end

---Removes the element; it must not be used afterwards. Removing a screen's root closes the screen.
function Element:remove() end

---Removes all children.
function Element:clear() end

---A shown screen: UI/<path>.uxml with UI/<path>.uss. Showing a screen replaces the previous one and releases its
---elements and bindings.
---@class windy.Screen : windy.Object
---@field path string
---@field root windy.Element
local Screen = {}

---Loads UI/<path>.uxml with its USS, replaces the shown screen and returns it. An error when the screen does not
---exist.
---@param path string e.g. "Gomoku/Main"
---@return windy.Screen
function Screen.show(path) end

---True while this screen is the one shown (no later Screen.show or close replaced it).
---@return boolean
function Screen:isShown() end

---First element of this screen with that UXML name, or nil.
---@param name string
---@return windy.Element?
function Screen:query(name) end

---Like query, but a missing element is an error.
---@param name string
---@return windy.Element
function Screen:get(name) end

---Binds `method(owner)` to the click of the named element.
---@generic T
---@param name string
---@param owner T
---@param method fun(owner: T)
function Screen:onClick(name, owner, method) end

---Sets the text of named elements from i18n keys: `{ TitleLabel = "gomokuTitle" }`.
---@param keys table<string, string>
function Screen:setTexts(keys) end

---Closes the screen and releases its elements and bindings.
function Screen:close() end

-- Generated views -----------------------------------------------------------------------------------------------------

---Base of the typed views generated from UXML. Name the elements Lua uses `gen_<Field>` (unique in the file); the
---generator (Mods `Tools/ci.py minigame views <Pack>`; MiniGameDev / ModePackDev on every start and reload) writes
---`Lua/Generated/<path>View.lua` for `UI/<path>.uxml`: class `Generated.<path>View` with one `windy.Element` field per
---`gen_` element, looked up once, and
---  `View.show()`        shows the UXML as the screen (a mode pack: the modal panel),
---  `View.clone(parent)` instantiates it as a template under an element,
---  `View.new(root)`     binds an element already on screen.
---`require("Generated.Gomoku.MainView")` loads one; `minigame check` fails while a generated file is stale.
---@class windy.View : windy.Object
---@field root windy.Element
local View = {}

---Stores the root element. A generated view calls it first, then looks up its `gen_` elements.
---@param root windy.Element
function View:init(root) end

---Shows UI/<path>.uxml as the screen and returns its root (used by the generated show()).
---@param path string
---@return windy.Element
function View.showRoot(path) end

---Removes the view's elements; for a shown screen this closes the screen (a mode pack: the modal panel).
function View:close() end

---@alias windy.BoardGrid "go"|"xiangqi"|"chess"

---A board drawn by the host inside a container element. Cells are integer indices, row-major from 0.
---@class windy.BoardView : windy.Object
---@field columns integer
---@field rows integer
---@field STONE_BLACK string "@stone.black"
---@field STONE_WHITE string "@stone.white"
---@field new fun(container: windy.Element, columns: integer, rows: integer, grid: windy.BoardGrid): windy.BoardView Creates a board inside `container`: "go" draws lines with stones on the intersections, "xiangqi" and "chess" draw cells. A bad size or grid (more than 1024 cells) is logged and the board ignores every call.
local BoardView = {}

---Calls `method(owner, index)` when a cell is pressed.
---@generic T
---@param owner T
---@param method fun(owner: T, index: integer)
function BoardView:onCellPressed(owner, method) end

---Puts a piece frame on a cell ("@stone.black", "@stone.white" are drawn by the host); nil clears the cell.
---@param index integer
---@param frame string?
function BoardView:setPiece(index, frame) end

---Slides the piece on `from` to `to` over `milliseconds` (0 = at once); a piece already on `to` is removed. Does
---nothing when `from` has no piece or an index is off the board.
---@param from integer
---@param to integer
---@param milliseconds integer
function BoardView:movePiece(from, to, milliseconds) end

---Adds a USS class mark on a cell.
---@param index integer
---@param className string
function BoardView:mark(index, className) end

---Clears all marks of one cell.
---@param index integer
function BoardView:clearCellMarks(index) end

---Clears the marks with this class from every cell.
---@param className string
function BoardView:clearMarks(className) end

---Draws the board turned by 180 degrees, for the player seated on the other side. Cell indices do not change.
---@param flipped boolean
function BoardView:setFlipped(flipped) end

---With false the board ignores presses and gets the USS class `mg-board--locked`.
---@param interactive boolean
function BoardView:setInteractive(interactive) end

-- Rooms (online, watch, replay, hotseat) ------------------------------------------------------------------

---@alias windy.RoomStatus "connecting"|"joined"|"reconnecting"|"lost"|"closed"
---@alias windy.RoomDifficulty "easy"|"normal"|"hard"
---@alias windy.RoomKind "online"|"watch"|"replay"|"hotseat"
---@alias windy.RoomFeature "act"|"chat"|"emote"|"rematch"|"watchLink"|"leave"
---@alias windy.RoomDeadlineKind "turn"|"preparation"|"round"

---@class windy.RoomOptions
---@field server string server name from game.json
---@field gameType string
---@field isPublic boolean? create: list the room publicly (default false)
---@field difficulty windy.RoomDifficulty? practice: strength of the AI
---@field table string? create: the server's room `mode` of the game (Chess server: "solo", "coop", ...)
---@field gameVersion integer? the game compatibility version announced to the server (default 1; Thunder Fighter 10)
---@field setup table<string, string>? quick match / create: more request members the game reads (Tower Defense
---levelId, challenge)

---@class windy.RoomJoined
---@field roomId string
---@field role string the seat ("p1", ...) or "watcher"
---@field gameType string

---@class windy.RoomError
---@field code string
---@field message string

---@class windy.RoomChat
---@field role string the sender's seat, or "watcher"
---@field name string
---@field text string
---@field watcher boolean

---@class windy.RoomEmote
---@field role string
---@field name string
---@field id string

---@class windy.RoomRematch
---@field state "open"|"started"|"cancelled"
---@field required string[]
---@field accepted string[]
---@field seconds integer?
---@field next table? Tower Defense: {levelId, challenge, by}

---@class windy.RoomDeadline
---@field kind windy.RoomDeadlineKind
---@field at number on the windy.time.now() clock
---@field role string?

---One event a Lua room delivers, as a server would send it.
---@class windy.RoomFrame
---@field event string
---@field data any

---Turns a match record into room events (the Chess app's ReplayGameService): `seek` rebuilds the view at a step
---(usually one state_sync), `advance` moves from step - 1 to step. Pack code.
---@class windy.ReplayAdapter
---@field length fun(self: windy.ReplayAdapter): integer the number of steps
---@field seek fun(self: windy.ReplayAdapter, step: integer): windy.RoomFrame[] The frames that rebuild the view at `step` (0 = the start).
---@field advance fun(self: windy.ReplayAdapter, step: integer): windy.RoomFrame[] The frames of moving from `step` - 1 to `step`.

---The rules of a hotseat game (the Chess app's LocalGameService). Both return the events the server would send;
---`handle` returns nil and an error code to refuse an action (delivered as move_error {code}). Pack code.
---@class windy.HotseatEngine
---@field start fun(self: windy.HotseatEngine, seats: string[]): windy.RoomFrame[] The frames that set the game up for these seats; called once, before the room reports joined.
---@field handle fun(self: windy.HotseatEngine, role: string, event: string, data: table): windy.RoomFrame[]?, string? Applies an action of seat `role`. Returns the frames the server would send, or nil and an error code to refuse it.

---A room: an online table, a watched one (role "watcher"), a replay of a match record or a hotseat game on this
---device. Every kind has every method; `can(feature)` says what it takes: online all (emote once the server has
---protocol 3), watch chat and leave, replay nothing, hotseat act. The host owns an online connection: it joins, keeps
---the heartbeat, resends and reconnects.
---@class windy.Room : windy.Object
local Room = {}

---Joins a table the server picks.
---@param options windy.RoomOptions
---@return windy.Room
function Room.quickMatch(options) end

---Creates a room; the joined event carries its 6-character code.
---@param options windy.RoomOptions
---@return windy.Room
function Room.create(options) end

---Joins an existing room by its 6-character code.
---@param roomCode string
---@param options windy.RoomOptions
---@return windy.Room
function Room.join(roomCode, options) end

---Creates a room for one human against AI.
---@param options windy.RoomOptions
---@return windy.Room
function Room.practice(options) end

---Watches a table through a player's watch link: "<roomId>.<token>", a URL with `?watch=<roomId>.<token>`, or
---{roomId, token} (StartArgs.launch.watch). Role "watcher": no actions; chat and leave. A `watching` event names the
---seat seen (`role`) and the watcher's chat `name`.
---@param link string|{roomId: string, token: string}
---@param options windy.RoomOptions
---@return windy.Room
function Room.watch(link, options) end

---Splits a watch link into room id and token; nil, nil when it is not one.
---@param link string|{roomId: string, token: string}
---@return string? roomId
---@return string? token
function Room.parseWatchLink(link) end

---Replays a match record (`match/1`) through the pack's adapter; joins on the next frame as `options.role` (default
---the record's first seat).
---@param record table
---@param adapter windy.ReplayAdapter
---@param options {role: string?, speed: number?}?
---@return windy.ReplayRoom
function Room.replay(record, adapter, options) end

---A game for several people on this device; the engine plays the server's part.
---@param engine windy.HotseatEngine
---@param options {seats: string[], gameType: string}
---@return windy.HotseatRoom
function Room.hotseat(engine, options) end

---Loads one match record (GET /api/matches/:matchId on a server of game.json, with the player's session or guest id).
---`method(owner, record, err)`: the record, or nil and "not_found", "http_<status>" or "network".
---@generic T
---@param server string
---@param matchId string
---@param owner T
---@param method fun(owner: T, record: table?, err: string?)
function Room.loadRecord(server, matchId, owner, method) end

---Calls `method(owner, status)` whenever the connection status changes.
---@generic T
---@param owner T
---@param method fun(owner: T, status: windy.RoomStatus)
function Room:onStatus(owner, method) end

---Calls `method(owner, joined)` when the table accepted the player. `joined.role` is the seat; for a created room
---`joined.roomId` is the code to share.
---@generic T
---@param owner T
---@param method fun(owner: T, joined: windy.RoomJoined)
function Room:onJoined(owner, method) end

---Every event, after the typed callbacks below. `data` is the decoded payload (a table; a string for game_phase).
---@generic T
---@param owner T
---@param method fun(owner: T, event: string, data: any)
function Room:onMessage(owner, method) end

---Calls `method(owner, err)` for a room error: the server's code (a refused message, a full room, a version
---mismatch) or a transport code such as transport_closed or join_timeout.
---@generic T
---@param owner T
---@param method fun(owner: T, err: windy.RoomError)
function Room:onError(owner, method) end

---chat_message, typed.
---@generic T
---@param owner T
---@param method fun(owner: T, chat: windy.RoomChat)
function Room:onChat(owner, method) end

---emote, typed.
---@generic T
---@param owner T
---@param method fun(owner: T, emote: windy.RoomEmote)
function Room:onEmote(owner, method) end

---rematch_status, typed.
---@generic T
---@param owner T
---@param method fun(owner: T, rematch: windy.RoomRematch)
function Room:onRematch(owner, method) end

---A turn (turn_timer), preparation (joined.preparationDeadline) or round (roundEndsAt) deadline; nil when cleared.
---@generic T
---@param owner T
---@param method fun(owner: T, deadline: windy.RoomDeadline?)
function Room:onDeadline(owner, method) end

---Which kind of room this is.
---@return windy.RoomKind
function Room:getKind() end

---The connection status; a new room is "connecting".
---@return windy.RoomStatus
function Room:getStatus() end

---False after `close` or `leave`, or once the status is "closed".
---@return boolean
function Room:isOpen() end

---"p1", ..., "watcher", or nil before joined.
---@return string?
function Room:getRole() end

---The newest deadline the server set (a turn, preparation or round); nil when there is none.
---@return windy.RoomDeadline?
function Room:getDeadline() end

---True when this room takes the feature now; a closed room takes nothing.
---@param feature windy.RoomFeature
---@return boolean
function Room:can(feature) end

---The server's clock in epoch seconds: measured from stamped frames and the ping (this device's clock until then);
---replay and hotseat return windy.time.now().
---@return number
function Room:serverNow() end

---Sends a player action. False while an earlier action waits for the server's answer, and when `can("act")` is false.
---@param event string
---@param data table?
---@return boolean accepted
function Room:act(event, data) end

---Sends a message that is not a turn action (start_game, td_next_stage, ...).
---@param event string
---@param data table?
---@return boolean accepted
function Room:send(event, data) end

---Sends a real-time input packet on the room's input channel (one channel per event name). The host numbers the
---packets (`seq` is added to the object), keeps at most four unacknowledged and resends; the server's
---`realtime_input_ack` events do not reach Lua. Capability `windy.has("input.stream")`.
---@param event string
---@param data table payload without `seq`
---@return integer sequence the number the packet carries (or will carry), 0 when nothing was sent
function Room:sendInput(event, data) end

---Room chat; text over 200 characters is cut.
---@param text string
---@return boolean accepted
function Room:chat(text) end

---Sends an emote of the pack. False when the room or its server takes no emotes, or `id` is not [a-z0-9_] of at most
---32 characters.
---@param id string the pack's emote name ([a-z0-9_], up to 32 characters)
---@return boolean accepted
function Room:emote(id) end

---Votes for a rematch at the same table (rematch_request).
---@return boolean accepted
function Room:rematch() end

---Asks for this player's watch link; `method(owner, link, url)` gets "<roomId>.<token>" and the share URL (nil, nil
---when the room closed first). False when the room cannot give one.
---@generic T
---@param owner T
---@param method fun(owner: T, link: string?, url: string?)
---@return boolean asked
function Room:requestWatchLink(owner, method) end

---Leaves the seat (player_exit; the server frees it) and closes.
function Room:leave() end

---Closes the connection; no further events arrive. An online seat is held for a rejoin until the server's grace ends.
function Room:close() end

---A replay of a match record: it joins at once as the record's seat, then plays the adapter's frames step by step.
---It sends nothing and `can` is false for every feature.
---@class windy.ReplayRoom : windy.Room
local ReplayRoom = {}

---The `match/1` record being replayed.
---@return table record
function ReplayRoom:getRecord() end

---The current step; 0 at the start.
---@return integer
function ReplayRoom:getStep() end

---The number of steps (the adapter's `length`).
---@return integer
function ReplayRoom:getLength() end

---True while the room steps on its own.
---@return boolean
function ReplayRoom:isPlaying() end

---Steps on its own, one step a second at speed 1; from the end it starts again.
function ReplayRoom:play() end

---Stops stepping on its own.
function ReplayRoom:pause() end

---One step forward; pauses.
function ReplayRoom:step() end

---Moves by `delta` steps (default 1); pauses.
---@param delta integer?
function ReplayRoom:stepBy(delta) end

---Jumps to a step (0 = the start); fed stages reset their timelines.
---@param step integer
function ReplayRoom:seek(step) end

---Sets the play speed (1 = one step a second); values are clamped to the range.
---@param speed number 0.25 .. 8
function ReplayRoom:setSpeed(speed) end

---The play speed.
---@return number
function ReplayRoom:getSpeed() end

---Stage:feed calls it: the room pushes the feed's frames to the stage.
---@param stage windy.Stage|windy.Stage3D
---@param eventName string "<event>" or "<event>.<member>"
---@return boolean
function ReplayRoom:attachStage(stage, eventName) end

---Stops feeding the stage.
---@param stage windy.Stage|windy.Stage3D
function ReplayRoom:detachStage(stage) end

---A game for several people on one device. The engine answers every action; the game switches the acting seat with
---`setRole`. Only `act` is taken.
---@class windy.HotseatRoom : windy.Room
local HotseatRoom = {}

---The seat whose actions act() sends from now on.
---@param role string
function HotseatRoom:setRole(role) end

---The seat names the room was created with.
---@return string[]
function HotseatRoom:getSeats() end

---Stage:feed calls it: the room pushes the frames of that event to the stage.
---@param stage windy.Stage|windy.Stage3D
---@param eventName string
---@return boolean
function HotseatRoom:attachStage(stage, eventName) end

---Stops feeding the stage.
---@param stage windy.Stage|windy.Stage3D
function HotseatRoom:detachStage(stage) end

-- Session -------------------------------------------------------------------------------------------------------------

---@alias windy.SessionCloseReason "left"|"room_deleted"|"room_full"|"version"|"lost"|"closed"

---@class windy.SessionScore
---@field points integer won in the match (negative when lost)
---@field gamePoints integer? the game's score now
---@field rank integer? on the game's leaderboard
---@field matchId string

---What a Session calls; every member is optional.
---@class windy.SessionListener
---@field onConnection fun(self: any, status: windy.RoomStatus)? The connection status changed.
---@field onJoined fun(self: any, joined: windy.RoomJoined)? The table accepted the player.
---@field onRoomUpdate fun(self: any, update: table)? A room_update event; `update` is the server's payload.
---@field onState fun(self: any, event: string, data: table)? state_sync, board_state, command, command_sync
---@field onChat fun(self: any, chat: windy.RoomChat)? A chat message.
---@field onEmote fun(self: any, emote: windy.RoomEmote)? An emote.
---@field onRematch fun(self: any, rematch: windy.RoomRematch)? The rematch vote changed.
---@field onScore fun(self: any, score: windy.SessionScore)? The match ended with a score (score_update).
---@field onDeadline fun(self: any, deadline: windy.RoomDeadline?)? A deadline was set or cleared (nil).
---@field onRejected fun(self: any, code: string)? a refused action or message (error / move_error / chat_error)
---@field onClosed fun(self: any, reason: windy.SessionCloseReason)? once; game_already_started is ignored
---@field onEvent fun(self: any, event: string, data: any)? every event no member above takes

---One room's events turned into listener calls, for every room kind. It takes over the room's callbacks; the game
---keeps its sends on getRoom().
---@class windy.Session : windy.Object
---@field new fun(room: windy.Room): windy.Session Takes over the callbacks of `room`; set a listener to receive its events.
local Session = {}

---Sets the listener whose members the session calls; nil removes it.
---@param listener windy.SessionListener?
function Session:setListener(listener) end

---The room the session listens to; the game sends its actions through it.
---@return windy.Room
function Session:getRoom() end

---The seat of the player ("p1", ..., "watcher"), or nil before joined.
---@return string?
function Session:getRole() end

---What the room reported when it was joined; nil before that.
---@return windy.RoomJoined?
function Session:getJoined() end

---Leaves the seat (player_exit) and closes; onClosed("left").
function Session:leave() end

---Closes the connection without leaving (the seat is held for a rejoin); no further calls.
function Session:drop() end

-- Stage (real-time games) ---------------------------------------------------------------------------------------------

---@class windy.StageFxConfig
---@field frames string[] frame names of the stage atlas
---@field fps number
---@field layer integer 0..15
---@field scale number? default 1 (times the `size` of each effect)
---@field glow number? 0..1 alpha of an additive copy `glowScale` times the size, drawn under the sprite

---@class windy.StageConfig
---@field world number[] {width, height} in world units, origin top left, y down
---@field atlas string folder `Art/Stage/<atlas>/` of the pack
---@field background string? "#rrggbb" of the letterbox and the field
---@field pixelsPerUnit number? sprites are drawn at their pixel size divided by this (default 1)
---@field fx table<string, windy.StageFxConfig>? effects by kind name
---@field atlases string[]? up to 4 more atlas folders whose frames the stage also draws (a baked map)
---@field sortY integer[]? layers drawn in order of y plus each object's depth (stageStyle)
---@field frameHeights table<string, number>? frame name -> canvas height in world units it is drawn at by default
---(a pre-packed atlas frame's logical canvas; without it a frame is `displayHeight` tall, or its pixel size)
---@field glowScale number? size of glow copies relative to the sprite, default 1.45
---@field frameAliases table<string, string>? name -> atlas frame drawn for it ("pilot_p1" -> "player_blue_idle"), so
---a `{field}` template can use the server's values; frameHeights apply to the atlas frame's name
---@field frameSets table<string, windy.StageFrameSet>? filled frame name -> several atlas frames, looked up before
---frameAliases ("enemy_scout_false" -> variants, "exhaust_p1" -> an animation)

---A name drawn as one of several frames (aliases apply to each, one level; frameHeights to each atlas frame).
---@class windy.StageFrameSet
---@field frames string[]
---@field fps number? 0 / nil: frames[id mod n] by entity id (variants); > 0: animated on the clock

---@class windy.StageTime
---@field field string path of the snapshot time
---@field seconds number? seconds per time unit, default 1

---@class windy.StageList
---@field effectAt string? start-time field in time.field units, plays the first frame placeholder's fx kind once
---@field effectSize string? effect canvas height field, in world units
---@field name string
---@field path string path of the array in the snapshot (dot separated; a numeric segment indexes an array)
---@field id string id field of an entity (number or string)
---@field x string? field names; a list named in `extensions.barrage.planLists` takes its position from the plan
---@field y string?
---@field vx string? units per second
---@field vy string?
---@field rotation string? an entity field (radians) or "velocity"
---@field frame string sprite name with up to two `{field}` placeholders (true / false / null fill "true" / "false" / "null")
---@field fallbackFrame string?
---@field layer integer? 0..15, higher on top, default 0
---@field scale number? default 1
---@field height number? canvas height in world units (the frame's logical canvas scaled to it); overrides frameHeights
---@field opacity number? 0..1, default 1
---@field glow number? 0..1 alpha of an additive copy `glowScale` times the size, drawn under the sprite
---@field max integer buffer size; entities beyond it are dropped
---@field interpolate boolean? default true
---@field offset number[]? {dx, dy} world units added to the drawn position (not rotated)
---@field when string? a `values` name: the list draws only while that value is true or a non-zero number

---@class windy.StageSway
---@field amplitude number
---@field period number seconds
---@field phaseStep number? radians per slot
---@field sweep number? units per second
---@field clock "age"|"time"? "age" (default): seconds since bornAt; "time": the presentation clock itself
---@field phase "slot"|"id"? "slot" (default): slot * phaseStep; "id": the entry id in radians
---@field amplitudes table<string, number>? amplitude by speedKey value (enemy kind), `amplitude` for the rest

---@class windy.StageBossStage
---@field amplitudeScale number? default 1
---@field periodScale number? default 1
---@field yOffset number?
---@field chargeDepth number?
---@field chargePeriodMs number?

---@class windy.StageBossKind
---@field amplitude number
---@field period number time units per radian of the swing
---@field stages windy.StageBossStage[] by stage index

---Plan entries whose `key` names a kind fly in to `y`, then swing per stage. Stages `{index, at, x, y}` are read
---from `stages` (same path in the live list row and the plan entry; the live row wins once it has any).
---@class windy.StageBoss
---@field key string
---@field stages string
---@field x number swing centre
---@field y number hold line
---@field blendMs number? ease from the stage start point to the new swing
---@field kinds table<string, windy.StageBossKind>

---@class windy.StagePlan
---@field path string path of the plan array in the snapshot
---@field id string
---@field x string
---@field y string
---@field bornAt string
---@field fields table<string, string>? plan fields exposed to the list `frame` placeholders (name -> plan field)
---@field speedKey string?
---@field speedScale string?
---@field speeds table<string, number>? by speedKey value, "*" = default
---@field swayKey string?
---@field slot string?
---@field sways table<string, windy.StageSway>? by swayKey value, "*" = default
---@field stopKey string? the entity stops at `stopY` when this field is not null
---@field stopY number?
---@field clampX number[]? {min, max}
---@field boss windy.StageBoss?

---@class windy.StageBarrageLine
---@field from number x of slot 0
---@field to number x of the last slot
---@field wave number? x += sin(burst * waveRate) * wave
---@field waveRate number?
---@field angle number? radians, default pi/2 (down)
---@field y number? origin y instead of the attack's

---Shot `index` of an attack: burst = index // count, slot = index % count. Angle: aimed = attack angle +
---(slot / (count - 1) - 0.5) * arc, otherwise ringStart + slot * 2pi / count; plus burst * rotation. Modifiers apply
---in the order listed. Speed = (speed + burst * speedStep + petal) * attack speedScale; acceleration and curve are
---units/s^2 along / across the heading (curve flips on odd slots).
---@class windy.StageBarragePattern
---@field count integer shots per burst
---@field bursts integer?
---@field burstMs number? delay between bursts
---@field speed number units per second
---@field speedStep number?
---@field arc number? radians spread of an aimed burst
---@field rotation number? radians per burst
---@field curve number?
---@field acceleration number?
---@field aim boolean? aimed at the attack angle (else a ring)
---@field ringStart number? default pi/2
---@field spin "same"|"alternate"? "alternate": odd slots turn the other way each burst
---@field line windy.StageBarrageLine? origins on a horizontal line
---@field offset number? even slots x - offset, odd slots x + offset
---@field pair {x: number[], angle: number[], fan: number?}? two fixed emitters by slot parity
---@field centered boolean? bursts centre on the aim
---@field sway {amplitude: number, rate: number}? x += sin(burst * rate) * amplitude
---@field orbit {x: number, y: number, turn: number}? origin on an ellipse around the attack, then turned
---@field wobble {amplitude: number, lobes: number}? angle += sin(slot * 2pi * lobes / count) * amplitude
---@field petal number? speed += cos(slot * 2pi * petal / count) * speedStep
---@field gap {width: integer, step: integer}? slots (count//2 + burst*step) .. + width - 1 (mod count) never fire
---@field frame string sprite of a shot
---@field warningFrame string? sprite at the origin before the attack fires; shrinks from (1 + warningGrow) to 1
---@field needle boolean? turn the sprite along the flight direction

---Scripted bullet patterns replayed from announced attacks `{id, at, set, x, y, angle, speedScale, retired}`; shot ids
---are attack id + index, `retired` lists shots that are gone. Shots are drawn, never picked.
---@class windy.StageBarrage
---@field path string path of the attack array
---@field fields table<string, string>? member names when they differ: id, at, set, x, y, angle, speedScale, retired
---@field lifetimeMs number a shot is drawn this long after it fires
---@field warningMs number?
---@field warningGrow number? default 2.3
---@field bounds {minX: number, minY: number, maxX: number, maxY: number}? shots outside are not drawn
---@field layer integer? 0..15
---@field warningLayer integer? default `layer`
---@field scale number?
---@field glow number? 0..1 alpha of each shot's additive copy
---@field maxAttacks integer? default 12, at most 64
---@field maxRetired integer? retired ids kept per snapshot, default 2048
---@field maxShots integer? shots drawn per frame, default 1024
---@field patterns table<string, windy.StageBarragePattern> by `set` value

---The barrage genre block: enemy flight plans and scripted bullet patterns (Thunder Fighter). Capability
---`windy.has("stage.ext.barrage")`.
---@class windy.StageBarrageExtension
---@field plans table<string, windy.StagePlan>?
---@field planLists table<string, string>? list name -> plan name; that list takes its position from the plan
---@field barrage windy.StageBarrage?

---Genre blocks of the bindings, each behind capability `stage.ext.<name>`; an unknown name fails the bind.
---@class windy.StageExtensions
---@field barrage windy.StageBarrageExtension?

---@class windy.StageBindings
---@field time windy.StageTime
---@field values table<string, string>? name -> path of a scalar of the newest snapshot
---@field lists windy.StageList[]
---@field extensions windy.StageExtensions? genre blocks; an unknown name fails the bind

---@alias windy.StageEase "linear"|"in"|"out"|"inOut"

---@class windy.StageTextStyle
---@field font "body"|"title"|"mono"? default "body" ("mono" uses the body face until a monospace one ships)
---@field size number? world units, default 16
---@field align "left"|"center"|"right"? which side of the text sits on x (default "center"); y is its middle
---@field color string? "#rrggbb[aa]", default white
---@field layer integer? 0..15 among labels (all labels draw above every sprite)
---@field outline number? world units (0 = none, at most `size`)
---@field outlineColor string? "#rrggbb[aa]", default "#000000cc"

---@class windy.StageNodeStyle
---@field frame string? atlas frame name
---@field scaleX number? relative to the frame's size; negative mirrors
---@field scaleY number?
---@field color integer|string? tint 0xRRGGBBAA or "#rrggbb[aa]"
---@field depth number? added to y in a `sortY` layer
---@field visible boolean? false draws it with alpha 0

---A retained sprite of a windy.Stage (`Stage:node`). `set` and `style` only write Lua fields; the stage sends every
---changed node in one `stageUpdate` at the end of the event being handled (or at `Stage:flush`).
---@class windy.StageNode : windy.Object
local StageNode = {}

---The sprite id (the "#<id>" of `Stage:pick`, the follow target of `Stage:camera`).
---@return integer
function StageNode:getId() end

---Moves the node; stops a running tween.
---@param x number
---@param y number
---@param rotation number? radians, clockwise; nil keeps it
function StageNode:set(x, y, rotation) end

---Changes the given fields only; a running tween keeps going.
---@param style windy.StageNodeStyle
function StageNode:style(style) end

---Moves the node along points from where it is drawn; pending changes of the stage are sent first.
---@param points number[][] `{{x, y}, ...}`
---@param milliseconds integer
---@param ease windy.StageEase? default "linear"
function StageNode:tween(points, milliseconds, ease) end

---Removes the sprite; later calls on the node do nothing.
function StageNode:remove() end

---True after `remove`.
---@return boolean
function StageNode:isRemoved() end

---@alias windy.InputMode "drag"|"point"

---@class windy.InputStreamOptions
---@field mode windy.InputMode "drag" moves the target by the pointer's movement, "point" puts it under the pointer
---@field hz integer samples per second while the target or `special` changed
---@field bounds number[] {x0, y0, x1, y1} the target stays inside (world units)
---@field start number[] {x, y} first target
---@field shiftScale number? keyboard speed multiplier with Shift held, 0..1 (default 1)
---@field keySpeed number? units per second of the arrow keys / WASD / left stick (default 400)

---@class windy.InputSample
---@field x number target in world units
---@field y number target in world units
---@field special integer presses of Space / gamepad South / a second tap within 300 ms, counted since the start
---@field active boolean the pointer or a key holds the target

---A C#-drawn 2D field inside a UI element for real-time games. Bind once which snapshot lists become which sprites,
---feed a room's snapshot event to it, and the host interpolates and draws every frame without calling Lua.
---Textures under `Art/Stage/<atlas>/` of the pack form the stage atlas. Coordinates are world units, origin top left,
---y down; rotation is radians, clockwise, 0 = the sprite's own up. Capability `windy.has("stage")`.
---@class windy.Stage : windy.Object
local Stage = {}

---Creates a stage inside the container; nil container = the whole game area. A large config or bindings table can
---take longer to encode than one call's 50 ms budget: encode it once while the pack loads (`windy.json.encode` at the
---top of a module) and pass the text.
---@param container windy.Element?
---@param config windy.StageConfig|string the config or its JSON text
---@return windy.Stage? stage nil when the host could not create it (capability missing or limit reached)
function Stage.create(container, config) end

---Replaces the bindings and clears the timeline.
---@param bindings windy.StageBindings|string the bindings or their JSON text
---@return boolean ok false when the host rejected the bindings (see the log)
function Stage:bind(bindings) end

---Sends that event of the room to the stage's timeline instead of Lua. A stage takes up to two events of one room
---(a third replaces the oldest; another room replaces all). "<event>.<member>" feeds the object under that top-level
---member of the event's data, e.g. "state_sync.boardState"; the whole event then no longer reaches Lua. A room run in
---Lua (replay, hotseat) pushes its frames to the stage through `push` instead.
---@param room windy.Room
---@param eventName string
---@return boolean ok
function Stage:feed(room, eventName) end

---The room's events reach Lua again.
---@param room windy.Room
function Stage:stopFeed(room) end

---Feeds one snapshot to the timeline, for rooms run in Lua (replay, hotseat). `eventName` is a feed name
---("board_state", "state_sync.boardState") picking the snapshot out of `data`; nil resets the timeline (a seek).
---Capability `windy.has("stage.push")`.
---@param eventName string?
---@param data table|string|nil the event data or its JSON text
---@return boolean accepted
function Stage:push(eventName, data) end

---A retained sprite: change it with `set` / `style`; the stage sends all changes in one call at the end of the
---event being handled. `update` stays the batch path for packs that build their own rows.
---@param frame string
---@param layer integer 0..15
---@return windy.StageNode? node nil when the stage is full (1024 objects)
function Stage:node(frame, layer) end

---Sends the changed nodes now (one stageUpdate); also runs by itself at the end of every event.
function Stage:flush() end

---A text label above every sprite at world x, y, moved and scaled with the camera (up to 256 per stage). The same id
---updates it; nil text removes it. A style table is encoded once and remembered: pass another table (or a JSON
---string) to change the style. Capability `windy.has("stage.text")`.
---@param id string|integer
---@param text string|number|nil
---@param x number
---@param y number
---@param style windy.StageTextStyle|string|nil
function Stage:text(id, text, x, y, style) end

---A `values` entry of the newest snapshot.
---@param name string
---@return number|string|boolean|nil
function Stage:value(name) end

---A Lua-owned sprite.
---@param frame string
---@param x number
---@param y number
---@param layer integer
---@return integer id
function Stage:spawn(frame, x, y, layer) end

---Moves an object made by `spawn` and sets its rotation; with a frame name it also changes the frame.
---@param id integer
---@param x number
---@param y number
---@param rotation number radians, clockwise
---@param frame string? nil keeps the frame
function Stage:set(id, x, y, rotation, frame) end

---Moves many objects with one call.
---@param values number[] flat `{id, x, y, rotation, id, x, y, rotation, ...}`
function Stage:setMany(values) end

---The id of a frame name for `update` (0 for an empty name); cached per stage.
---@param frame string
---@return integer
function Stage:frame(frame) end

---Size relative to the frame's default (negative scaleX mirrors), tint 0xRRGGBBAA multiplied into the sprite (alpha
---is the opacity; 0 hides it) and depth added to y in a `sortY` layer.
---@param id integer
---@param scaleX number
---@param scaleY number
---@param color integer
---@param depth number
function Stage:style(id, scaleX, scaleY, color, depth) end

---Moves, re-frames and styles many objects with one call.
---@param values number[] flat `{id, x, y, rotation, frameId (0 keeps), scaleX, scaleY, color, depth, ...}`
function Stage:update(values) end

---Removes an object made by `spawn`.
---@param id integer
function Stage:remove(id) end

---Moves an object along a path of points.
---@param id integer
---@param points number[][] `{{x, y}, ...}`
---@param milliseconds integer
---@param ease windy.StageEase? default "linear"
function Stage:tween(id, points, milliseconds, ease) end

---Plays an effect of the stage config (pooled).
---@param kind string
---@param x number
---@param y number
---@param size number 1 = the frame's own size
function Stage:fx(kind, x, y, size) end

---@param follow string|integer|nil keep this centred (clamped to the world): an object id, "#<id>" or "<list>:<id>"
---(the forms of `pick`); nil or 0 = free
---@param shake number amplitude in units, decays over 300 ms
---@param zoom number 1 = fit
function Stage:camera(follow, shake, zoom) end

---Scrolling scene behind everything: Art/Stage/<atlas>/scenes/<id>.json (the Chess client's scene.json format:
---backgrounds, scrollSpeed, tint, overlay, layers, weather), cross-faded over 0.8 s. Same id and variant: no change.
---@param id string? nil clears it
---@param variant integer? background of the scene's list (0-based, wrapped); default 0
function Stage:backdrop(id, variant) end

---What is under an element-local pixel.
---@param x number
---@param y number
---@return string? hit "<list>:<id>" of a bound entity, "#<id>" of a Lua-owned object, nil for nothing
function Stage:pick(x, y) end

---Makes a bound entity follow an input stream's target locally at `speed` units per second (it snaps to the snapshot
---when more than 220 units away). A nil input switches that off. (`local` is a Lua keyword, hence the name.)
---@param list string
---@param id string|number
---@param input windy.InputStream?
---@param speed number units per second
function Stage:setLocal(list, id, input, speed) end

---Removes the stage and everything on it.
function Stage:destroy() end

---Pointer, keys and stick turned into a target point for a stage, sampled at a fixed rate. Idle targets send
---nothing. Capability `windy.has("input.stream")`.
---@class windy.InputStream : windy.Object
local InputStream = {}

---Starts sampling the pointer, keys and stick for a stage. `isActive` is false when the host refused it (at most 4
---streams per pack).
---@param stage windy.Stage
---@param options windy.InputStreamOptions
---@return windy.InputStream
function InputStream.new(stage, options) end

---Calls `method(owner, sample)` for every sample.
---@generic T
---@param owner T
---@param method fun(owner: T, sample: windy.InputSample)
function InputStream:onSample(owner, method) end

---Moves the target (a respawn).
---@param x number
---@param y number
function InputStream:set(x, y) end

---True until `stop`, and false from the start when the host refused the stream.
---@return boolean
function InputStream:isActive() end

---Stops sampling; safe to call more than once.
function InputStream:stop() end

-- 3D stage ----------------------------------------------------------------------------------------------------------

---One node of a windy.Stage3D: a pack prefab or a built-in shape.
---@class windy.Stage3DNode : windy.Object
local Stage3DNode = {}

---The host handle of the node.
---@return integer
function Stage3DNode:getHandle() end

---Position (stage coordinates) and rotation about +Y in radians. A bound node is placed by its binding instead.
---@param x number
---@param y number
---@param z number
---@param yaw number
function Stage3DNode:set(x, y, z, yaw) end

---Sets the local scale of the node.
---@param x number
---@param y number
---@param z number
function Stage3DNode:scale(x, y, z) end

---Colour "#rrggbb[aa]" of the materials named `material` (nil = every material of the node).
---@param color string
---@param material string?
function Stage3DNode:color(color, material) end

---Shows or hides the node (child nil) or every descendant whose name starts with `child`.
---@param child string?
---@param visible boolean
function Stage3DNode:visible(child, visible) end

---Names a clip of the node's rig for this frame: the clip blends towards `weight` at `time` seconds; clips not named
---this frame blend towards zero. Weights are normalized. blend = seconds of the exponential blend (negative keeps).
---@param clip string
---@param time number
---@param weight number
---@param blend number
function Stage3DNode:pose(clip, time, weight, blend) end

---Length of a clip in seconds, 0 when the rig has no such clip.
---@param clip string
---@return number
function Stage3DNode:clipLength(clip) end

---Redraws an "@arc" node as a dashed ballistic path (origin, velocity, gravity) over `seconds`.
---@param ox number
---@param oy number
---@param oz number
---@param vx number
---@param vy number
---@param vz number
---@param gravity number
---@param seconds number
function Stage3DNode:arc(ox, oy, oz, vx, vy, vz, gravity, seconds) end

---Removes the node from the stage.
function Stage3DNode:remove() end

---A light of the stage shader.
---@class windy.Stage3DLight
---@field direction number[] {x, y, z} towards the light
---@field color string? "#rrggbb"
---@field intensity number?
---@class windy.Stage3DFog
---@field color string "#rrggbb"
---@field near number metres
---@field far number metres
---@class windy.Stage3DCameraConfig
---@field fov number? vertical degrees
---@field near number?
---@field far number?
---@field position number[]? {x, y, z}
---@field target number[]? {x, y, z}
---Rig settings of one pack prefab.
---@class windy.Stage3DPrefabConfig
---@field height number? the rest pose is scaled to this height (metres) with its lowest point on y = 0
---@field motionBone string? the bone whose horizontal travel the host cancels (root motion stays in place)
---The stage3dCreate config. Coordinates are glTF's: metres, right-handed, +Y up.
---@class windy.Stage3DConfig
---@field scene string? a pack prefab (Scene3D/<name>.prefab) spawned at the origin as node `scene`
---@field background string? "#rrggbb"
---@field fog windy.Stage3DFog?
---@field sun windy.Stage3DLight?
---@field fill windy.Stage3DLight?
---@field sky string? ambient from above
---@field ground string? ambient from below
---@field ambient number? ambient intensity (default 0.55)
---@field camera windy.Stage3DCameraConfig?
---@field renderScale number? 0.25..1 of the element's pixels
---@field maxHeight integer? render target height cap in pixels (default 1080)
---@field msaa integer? 1, 2 or 4
---@field prefabs table<string, windy.Stage3DPrefabConfig>?
---@class windy.Stage3DForecast
---@field frames string path of the frame array in the board
---@field time string path of a frame's time (seconds)
---@field origin string path of the board's wall-clock origin (server epoch, clockUnits)
---@field serverNow string? path of the board's send time (server epoch, clockUnits)
---@field clockUnits number? seconds per origin unit (default 0.001)
---@field timeUnits number? seconds per frame time unit (default 1)
---@field max integer? frames kept (default 160, at most 256)
---A node whose transform follows forecast channels; x / y / z / yaw are channel names or constants.
---@class windy.Stage3DNodeBinding
---@field node string the node name given to spawn
---@field x string|number?
---@field y string|number?
---@field z string|number?
---@field yaw string|number? radians about +Y
---@field smooth number? seconds of the correction decay after a new forecast (0 = jump)
---@field smoothFor number? correction lifetime (default 0.25 s)
---@field smoothMax number? larger corrections jump (default 3 m)
---@class windy.Stage3DBindings
---@field forecast windy.Stage3DForecast
---@field values table<string, string>? name -> board path (newest board)
---@field channels table<string, string>? name -> path inside a frame (numbers interpolated at the playhead)
---@field nodes windy.Stage3DNodeBinding[]?
---A C#-drawn 3D scene behind the pack's UI. Pack prefabs (built from GLB models) and built-in shapes ("@sphere",
---"@ring", "@disc", "@shadow", "@arc") become nodes; a room's forecast boards feed a timeline whose channels place bound
---nodes every frame without Lua. Lua reads channels, poses rigged nodes and moves the camera.
---Capability `windy.has("stage3d")`.
---@class windy.Stage3D : windy.Object
local Stage3D = {}

---Creates a 3D stage inside the container (nil = the whole game area), drawn under the container's children.
---@param container windy.Element?
---@param config windy.Stage3DConfig|string the config or its JSON text
---@return windy.Stage3D? stage nil when the host could not create it
function Stage3D.create(container, config) end

---Replaces the bindings and clears the forecast.
---@param bindings windy.Stage3DBindings|string
---@return boolean ok
function Stage3D:bind(bindings) end

---Sends that event of the room to the forecast instead of Lua ("board_state", "state_sync.boardState"). A room run in
---Lua (replay, hotseat) pushes its frames through `push` instead.
---@param room windy.Room
---@param eventName string
---@return boolean ok
function Stage3D:feed(room, eventName) end

---Stops every feed: the room's events reach Lua again.
function Stage3D:stopFeed() end

---Feeds one board to the forecast, for rooms run in Lua (replay, hotseat). `eventName` is a feed name picking the
---board out of `data`; nil resets the forecast (a seek). Capability `windy.has("stage.push")`.
---@param eventName string?
---@param data table|string|nil the event data or its JSON text
---@return boolean accepted
function Stage3D:push(eventName, data) end

---A channel at the playhead or a board value as a number (booleans 1 / 0, missing 0). Pseudo names: "$feeds",
---"$playhead", "$end", "$offset", "$frames".
---@param name string
---@return number
function Stage3D:number(name) end

---A channel at the playhead or a board value when it is a string.
---@param name string
---@return string?
function Stage3D:text(name) end

---0 null or missing, 1 number, 2 string, 3 boolean.
---@param name string
---@return integer
function Stage3D:kind(name) end

---True when the value is a boolean true or a non-zero number.
---@param name string
---@return boolean
function Stage3D:flag(name) end

---Spawns a pack prefab (Scene3D/<prefab>.prefab) or a built-in shape; a name lets bindings place it.
---@param prefab string
---@param name string?
---@return windy.Stage3DNode? node
function Stage3D:spawn(prefab, name) end

---Places the camera (stage coordinates) looking at the target; fov 0 keeps the field of view.
---@param px number
---@param py number
---@param pz number
---@param tx number
---@param ty number
---@param tz number
---@param fov number
function Stage3D:camera(px, py, pz, tx, ty, tz, fov) end

---Removes the stage and every node on it.
function Stage3D:destroy() end

-- HTTP ----------------------------------------------------------------------------------------------------------------

---@class windy.HttpResponse
---@field status integer HTTP status; 0 = no answer came back (network failure, timeout)
---@field body string the answer's text; "" when empty or over 1 MB
---@field ok boolean status 200..299
---@field json any decoded body (nil when empty or not JSON)

---@class windy.HttpOptions
---@field method string "GET", "POST", ...
---@field server string server name from game.json
---@field path string starting with "/"
---@field body any? encoded as JSON
---@field useAccount boolean? send the signed-in WindyVerse session

---One request in flight, made by `Http.request`, `Http.get` or `Http.post`. A request the host refuses (method, path
---or server not allowed, body over 1 MB, 8 already in flight) is logged and its callback is never called.
---@class windy.Http : windy.Object
local Http = {}

---Sends a request; `method(owner, response)` is called once when it finishes. A request the host refuses (method,
---path or server not allowed, body over 1 MB, 8 already in flight) is logged and the callback is never called.
---@generic T
---@param options windy.HttpOptions
---@param owner T
---@param method fun(owner: T, response: windy.HttpResponse)
---@return windy.Http
function Http.request(options, owner, method) end

---GET `path` of a server listed in game.json; `method(owner, response)` is called once when it finishes.
---@generic T
---@param server string
---@param path string
---@param owner T
---@param method fun(owner: T, response: windy.HttpResponse)
---@return windy.Http
function Http.get(server, path, owner, method) end

---POST `body` (encoded as JSON) to `path` of a server listed in game.json; `method(owner, response)` is called once
---when it finishes.
---@generic T
---@param server string
---@param path string
---@param body any
---@param owner T
---@param method fun(owner: T, response: windy.HttpResponse)
---@return windy.Http
function Http.post(server, path, body, owner, method) end

-- Helpers -------------------------------------------------------------------------------------------------------------

---A running timer.
---@class windy.Timer : windy.Object
local Timer = {}

---True until a one-shot timer has fired or the timer was cancelled; false from the start when the host refused it
---(256 timers per pack).
---@return boolean
function Timer:isActive() end

---Stops the timer; safe to call more than once.
function Timer:cancel() end

---Clock and timers.
---@class windy.Time
local Time = {}

---Seconds on the sandbox clock. In a mini-game it is real time since the client started; in a mode pack it is battle
---time (scaled, stops while the battle is paused; 0 outside a battle).
---@return number
function Time.now() end

---Real seconds since the client started; keeps running while a mode pack's battle is paused. Capability
---`has("time.unscaled")`.
---@return number
function Time.unscaledNow() end

---Calls `method(owner, timer)` once after `seconds`.
---@generic T
---@param seconds number
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.after(seconds, owner, method) end

---Calls `method(owner, timer)` every `seconds`.
---@generic T
---@param seconds number greater than 0
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.every(seconds, owner, method) end

---`after` on real time, also while a mode pack's battle is paused. Capability `has("time.unscaled")`.
---@generic T
---@param seconds number
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.afterUnscaled(seconds, owner, method) end

---`every` on real time. Capability `has("time.unscaled")`.
---@generic T
---@param seconds number greater than 0
---@param owner T
---@param method fun(owner: T, timer: windy.Timer)
---@return windy.Timer
function Time.everyUnscaled(seconds, owner, method) end

---Strict JSON in pure Lua. decode: null is nil inside objects (key absent) and `json.null` inside arrays;
---integers without fraction or exponent are Lua integers. encode: arrays have keys 1..n (or are marked with
---`json.array`), objects have string keys, keys are sorted.
---@class windy.Json
---@field null table
local Json = {}

---Marks a table as an array so an empty one encodes as [].
---@generic T: table
---@param value T
---@return T
function Json.array(value) end

---@class windy.JsonEncodeOptions
---@field yield boolean? inside windy.task: give the frame back between chunks while the resume is busy.

---Encodes a value as JSON text. Returns nil and a message for a value that has no JSON form (function, NaN,
---infinity, non-string key, nesting over 100 levels).
---@param value any
---@param options windy.JsonEncodeOptions?
---@return string? text
---@return string? err
function Json.encode(value, options) end

---Parses JSON text. Returns nil and a message with the position for text that is not strict JSON.
---@param text string
---@return any value nil for null or on error
---@return string? err
function Json.decode(text) end

---Persistent key-value storage of the pack, per signed-in account (strings; quota from game.json). Keys starting with
---"windy." are reserved for the host.
---@class windy.Storage
local Storage = {}

---The string stored under `key`, or nil.
---@param key string
---@return string?
function Storage.get(key) end

---Stores a string under `key`; other values are stored with tostring. A key is at most 128 characters.
---@param key string
---@param value string
---@return boolean ok false when the quota is exceeded
function Storage.set(key, value) end

---Deletes `key`.
---@param key string
function Storage.remove(key) end

---Reads a value written with `setJson`; `default` when the key is missing or its text is not JSON.
---@param key string
---@param default any? returned when the key is missing or not valid JSON
---@return any value
function Storage.getJson(key, default) end

---Stores a value as JSON text. False when it cannot be encoded or the quota is exceeded.
---@param key string
---@param value any
---@return boolean ok
function Storage.setJson(key, value) end

---Texts from I18n/<lang>.json (flat key -> string with "{name}" placeholders), falling back to English.
---@class windy.I18n
local I18n = {}

---The UI language of the client: "zh", "en" or "ja".
---@return string
function I18n.lang() end

---Translates `key` and fills it like `windy.format`: a table fills `{name}` placeholders, other arguments go to
---`string.format`. A missing key returns the key itself and is reported once.
---@param key string
---@param ... any
---@return string
function I18n.t(key, ...) end

---The text of `key` in the current language or English; nil when neither has it (not reported).
---@param key string
---@return string?
function I18n.find(key) end

---Sounds the pack ships as files: every `Audio/<name>.ogg` or `.wav` (at most 1 MB per pack) is loaded when the
---game starts and released when it stops. Capability `windy.has("audio")`.
---@class windy.Audio
local Audio = {}

---A playing sound that can be changed or stopped; 0 = none (unknown sound, cooling down, or stolen).
---@alias windy.AudioVoice integer

---@alias windy.AudioBus "sfx"|"ui"|"music"|"voice"

---@class windy.AudioPlayOptions
---@field bus windy.AudioBus? default "sfx"
---@field volume number? 1 = full
---@field pitch number? 1 = original
---@field loop boolean? plays until stopped
---@field priority integer? 0..255, default 128; when all 32 voices play, the lowest priority (then the oldest) is stolen
---@field maxInstances integer? voices of this sound at once, default 4 (the oldest is stolen); 0 = no limit
---@field cooldown number? seconds between two starts of this sound, default 0.03

---@class windy.AudioMusicOptions
---@field fade number? crossfade seconds, default 0
---@field volume number? default 1
---@field loop boolean? default true

---Plays the sound named like its file without the extension (`Audio/place.wav` is `"place"`). A name with no file
---logs one warning and plays nothing; `minigame check` rejects a literal name with no file. Returns the voice, 0 when
---nothing played.
---@param name string
---@param options windy.AudioPlayOptions?
---@return windy.AudioVoice voice
function Audio.play(name, options) end

---Changes a playing voice. Capability `has("audio.voice")`.
---@param voice windy.AudioVoice
---@param volume number
---@param pitch number
function Audio.set(voice, volume, pitch) end

---Stops a voice, fading out over fadeSeconds (default 0).
---@param voice windy.AudioVoice
---@param fadeSeconds number?
function Audio.stop(voice, fadeSeconds) end

---Streams `Music/<name>.ogg` (at most 8 MB and 32 files per pack) on the music bus, crossfading from the current
---track; nil fades the music out. The same name while it plays only changes the volume. Capability `has("audio.bus")`.
---@param name string?
---@param options windy.AudioMusicOptions?
function Audio.music(name, options) end

---Sets a bus volume (0..1); kept per player between runs. Capability `has("audio.bus")`.
---@param bus windy.AudioBus
---@param volume number
function Audio.setBus(bus, volume) end

---The volume of a bus, 0..1.
---@param bus windy.AudioBus
---@return number volume 1 when buses are not supported
function Audio.getBus(bus) end

---Lowers a bus to volume for seconds (music under a dialog line), then lets it come back; 0 seconds ends it.
---Capability `has("audio.bus")`.
---@param bus windy.AudioBus
---@param volume number
---@param seconds number
function Audio.duck(bus, volume, seconds) end

---The player the pack runs for.
---@class windy.Player
local Player = {}

---Display name of the player (guest name when not signed in).
---@return string
function Player.nickname() end

---The UI language of the client: "zh", "en" or "ja".
---@return string lang "zh", "en" or "ja"
function Player.lang() end

---True when the player is signed in to an account (storage and server calls are per account).
---@return boolean
function Player.isSignedIn() end

---The system clipboard. Capability `has("clipboard")`.
---@class windy.Clipboard
local Clipboard = {}

---Puts text on the system clipboard (at most 512 characters are kept).
---@param text string
function Clipboard.set(text) end

---Held keys of the keyboard and gamepad. Capability `has("input.keys")`.
---@class windy.Input
---@field Key windy.InputKey
local Input = {}

---@class windy.InputKey
---@field Left integer arrows / A / stick left
---@field Right integer
---@field Up integer
---@field Down integer
---@field Action integer Space / Enter / gamepad South
---@field A integer physical key
---@field D integer physical key
---@field W integer physical key
---@field S integer physical key
---@field LeftArrow integer physical key
---@field RightArrow integer physical key
---@field UpArrow integer physical key
---@field DownArrow integer physical key

---Bit set of the held keys (windy.input.Key values added together); 0 when none or unsupported.
---@return integer
function Input.keys() end

---True when every key of `key` (a Key value or a sum) is held.
---@param key integer
---@return boolean
function Input.isDown(key) end

---A coroutine the runtime resumes once per frame, for long work and scripted sequences. Each resume gets the full
---50 ms call budget; the runtime stops resuming tasks for the frame once they used 8 ms. Capability
---`has("task")`.
---@class windy.Task : windy.Object
local Task = {}

---Stops the task; it is not resumed again. onDone handlers get (false, "cancelled").
function Task:cancel() end

---True once the task returned, failed or was cancelled.
---@return boolean
function Task:isDone() end

---Calls `method(owner, ok, errOrResult)` when the task ends (at once when it has ended).
---@generic T
---@param owner T
---@param method fun(owner: T, ok: boolean, result: any)
function Task:onDone(owner, method) end

---Creates and controls tasks (`windy.task`); see windy.Task.
---@class windy.TaskModule
local TaskModule = {}

---Starts fn(...) as a task on the next frame. Capability `has("task")`.
---@param fn function
---@param ... any
---@return windy.Task
function TaskModule.spawn(fn, ...) end

---True inside a task body. Capability `has("task")`.
---@return boolean
function TaskModule.inTask() end

---Inside a task: resumes after seconds of game time. Capability `has("task")`.
---@param seconds number
function TaskModule.wait(seconds) end

---Inside a task: resumes on the next frame. Capability `has("task")`.
function TaskModule.nextFrame() end

---Inside a task: gives the frame back when this resume has run sliceMs (default 4) or longer; outside a task it does
---nothing.
---@param sliceMs number?
function TaskModule.yieldIfBusy(sliceMs) end

---A seeded random sequence (xoshiro256**) that gives the same numbers on every client and on the server.
---@class windy.Random : windy.Object
---@field new fun(seed: integer|string): windy.Random Creates a sequence from an integer seed, or a string hashed with FNV-1a 64. The same seed gives the same numbers on every client and in C#.
local Random = {}

---The next 64-bit value (any integer).
---@return integer
function Random:next() end

---A float in [0, 1).
---@return number
function Random:float() end

---An integer in [min, max], both included, without modulo bias.
---@param min integer
---@param max integer
---@return integer
function Random:int(min, max) end

---A random element of a non-empty list; an error when the list is empty.
---@generic T
---@param list T[]
---@return T
function Random:pick(list) end

---Shuffles a list in place and returns it.
---@generic T
---@param list T[]
---@return T[]
function Random:shuffle(list) end

---The state as 64 hex digits, for saving.
---@return string
function Random:getState() end

---An independent sequence that continues from the same state.
---@return windy.Random
function Random:clone() end

---A sequence that continues from a `getState` text; an error unless it is 64 hex digits.
---@param state string from getState
---@return windy.Random
function Random.fromState(state) end

---Small numeric helpers; angles are radians.
---@class windy.Math
local MathKit = {}

---`value` limited to the range low..high.
---@param value number
---@param low number
---@param high number
---@return number
function MathKit.clamp(value, low, high) end

---a + (b - a) * t; t is not clamped.
---@param a number
---@param b number
---@param t number
---@return number
function MathKit.lerp(a, b, t) end

---Where value lies between a and b (0 at a, 1 at b); 0 when a == b.
---@param a number
---@param b number
---@param value number
---@return number
function MathKit.invLerp(a, b, value) end

---Moves a toward b frame-rate independently: a + (b - a) * (1 - e^(-rate * dt)).
---@param a number
---@param b number
---@param rate number
---@param dt number
---@return number
function MathKit.damp(a, b, rate, dt) end

---Distance between (ax, ay) and (bx, by).
---@return number
function MathKit.dist(ax, ay, bx, by) end

---Squared distance.
---@return number
function MathKit.dist2(ax, ay, bx, by) end

---Direction from a to b: 0 along +x, PI / 2 along +y.
---@return number
function MathKit.angle(ax, ay, bx, by) end

---The same angle in (-PI, PI].
---@param angle number
---@return number
function MathKit.wrapAngle(angle) end

---Rounds half away from zero; with step, to the nearest multiple of step.
---@param value number
---@param step number?
---@return number
function MathKit.round(value, step) end

---1, -1 or 0.
---@param value number
---@return integer
function MathKit.sign(value) end

---The point of segment a-b closest to p, and t (0 at a, 1 at b).
---@return number x
---@return number y
---@return number t
function MathKit.project(px, py, ax, ay, bx, by) end

---Reuses objects: take() returns a free one (or a new one from create), give() resets it for the next take.
---@class windy.Pool : windy.Object
---@field new fun(create: (fun(): any), reset: (fun(item: any))?): windy.Pool Creates a pool; `create` makes a new object, `reset` (optional) runs when one is given back.
local Pool = {}

---A free object, or a new one from the create function.
---@return any
function Pool:take() end

---Returns a taken object: the reset function runs on it and it waits for the next take. Giving back an object that
---is not taken does nothing.
---@param item any
function Pool:give(item) end

---Calls fn(item) for every taken object, newest first; fn may give the item back.
---@param fn fun(item: any)
function Pool:each(fn) end

---Gives back every taken object.
function Pool:giveAll() end

---How many objects are taken and how many are free.
---@return integer taken
---@return integer free
function Pool:size() end

---Host log; arguments are joined by spaces.
---@class windy.Log
local Log = {}

---Writes to the host log at info level; arguments are converted with tostring and joined by spaces. Text is cut at
---2000 characters.
---@param ... any
function Log.info(...) end

---Writes to the host log as a warning (same joining and limit as `info`).
---@param ... any
function Log.warn(...) end

---Writes to the host log as an error (same joining and limit as `info`).
---@param ... any
function Log.error(...) end

-- Core (shared with mode packs) --------------------------------------------------------------------------------------

---A callback list: `signal:connect(owner, method)` returns a subscription; `signal:emit(...)` calls
---`method(owner, ...)` for every live connection in connect order.
---@class windy.Signal : windy.Object
---@field new fun(): windy.Signal Creates a signal without handlers.
local Signal = {}

---Calls `method(owner, ...)` on every `emit` until the returned subscription is cancelled. The owner is held weakly.
---@generic T
---@param owner T
---@param method fun(owner: T, ...)
---@return windy.Subscription
function Signal:connect(owner, method) end

---Calls every connected handler with the arguments, in connect order. A handler that fails is logged and the others
---still run.
---@param ... any
function Signal:emit(...) end

---The number of connected handlers.
---@return integer
function Signal:count() end

---Disconnects every handler.
function Signal:clear() end

---A handler connected to a windy.Signal; `cancel` disconnects it.
---@class windy.Subscription : windy.Object
local Subscription = {}

---True until `cancel` (or the signal's `clear`).
---@return boolean
function Subscription:isActive() end

---Disconnects the handler; safe to call more than once.
function Subscription:cancel() end

---What `require("windy")` returns in a mode pack and what windy and pw both copy (Docs/dev/LuaSandbox.md).
---@class windy.Core
---@field Random windy.Random
---@field math windy.Math
---@field Pool windy.Pool
---@field Object windy.Object
---@field Signal windy.Signal
---@field Subscription windy.Subscription
---@field Timer windy.Timer
---@field Element windy.Element
---@field Screen windy.Screen
---@field View windy.View
---@field json windy.Json
---@field storage windy.Storage
---@field i18n windy.I18n
---@field time windy.Time
---@field audio windy.Audio
---@field log windy.Log
local Core = {}

---Creates a class; see the conventions at the top of this file.
---@param name string
---@param base table? e.g. windy.Object or windy.App
---@return table
function Core.class(name, base) end

---True when `value` is an instance of `cls` or of a subclass.
---@param value any
---@param cls table
---@return boolean
function Core.isInstance(value, cls) end

---True when the host offers the capability (features added after runtime version 1).
---@param name windy.Capability|pw.Capability|string
---@return boolean
function Core.has(name) end

---`format("{name} won", { name = "A" })` fills `{name}` from one table; other arguments go to `string.format`.
---@param template string
---@param ... any
---@return string
function Core.format(template, ...) end

---The host's text for a key when it has one (mode packs), else the pack's i18n text; then `format` with the
---arguments.
---@param key string
---@param ... any
---@return string
function Core.text(key, ...) end

-- <generated:capabilities> Tools/LuaSandbox/gen_sandbox_api.py
-- Runtime version 5. Capabilities: windy.has(name) is true for these on this client.
---@alias windy.Capability "board"|"board.move"|"rooms"|"http"|"storage"|"account"|"gamepad"|"audio"|"stage"|"input.stream"|"audio.voice"|"ui.color"|"clipboard"|"task"|"input.keys"|"ui.rect"|"audio.bus"|"time.unscaled"|"stage3d"|"stage.ext.barrage"|"stage.text"|"stage.push"|"mouse"
-- </generated:capabilities>

-- Module --------------------------------------------------------------------------------------------------------------

---What `require("windy")` returns in a mini-game: the shared core plus the app lifecycle, rooms, stages, boards,
---HTTP and input streams.
---@class windy : windy.Core
---@field Object windy.Object
---@field App windy.App
---@field Element windy.Element
---@field Screen windy.Screen
---@field View windy.View
---@field BoardView windy.BoardView
---@field Room windy.Room
---@field Stage windy.Stage
---@field Stage3D windy.Stage3D
---@field InputStream windy.InputStream
---@field Http windy.Http
---@field Session windy.Session
---@field Timer windy.Timer
---@field json windy.Json
---@field storage windy.Storage
---@field i18n windy.I18n
---@field time windy.Time
---@field audio windy.Audio
---@field player windy.Player
---@field clipboard windy.Clipboard
---@field task windy.TaskModule
---@field input windy.Input
---@field log windy.Log
local windy = {}

---Creates a class; see the conventions at the top of this file.
---@param name string
---@param base table? e.g. windy.Object or windy.App
---@return table
function windy.class(name, base) end

---True when `value` is an instance of `cls` or of a subclass.
---@param value any
---@param cls table
---@return boolean
function windy.isInstance(value, cls) end

---True when the host offers the capability (features added after runtime version 1).
---@param name windy.Capability|string
---@return boolean
function windy.has(name) end

---Registers the App class the Start event instantiates. The bootstrap calls it with the value the entry chunk
---returned; a pack does not need to.
---@param appClass { new: fun(): windy.App }
function windy.run(appClass) end

return windy
