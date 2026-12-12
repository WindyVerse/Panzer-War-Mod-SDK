---@meta

-- Type of the primitive table the bootstrap hands to windy/init.lua (contract: "Layer 3 host primitives").
-- Only nil, boolean, integer, number, string and tables of those cross the boundary. Handles are integers, 0 = none.

---@class windy.PointerArgs
---@field phase integer 0 = down, 1 = move, 2 = up
---@field x number element-local
---@field y number element-local

---@class windy.StartArgs
---@field game string
---@field lang string

---@class windy.UpdateArgs
---@field dt number

---@class windy.CellArgs
---@field index integer

---@class windy.HttpDoneArgs
---@field status integer
---@field body string

---@class windy.RoomStatusArgs
---@field status string

---@class windy.RoomJoinedArgs
---@field roomId string
---@field role string
---@field gameType string

---@class windy.InputSampleArgs
---@field x number target in world units
---@field y number target in world units
---@field special integer count of special presses since the stream started
---@field active boolean the pointer or a key holds the target

---@class windy.RoomMessageArgs
---@field event string
---@field json string

---@class windy.RoomErrorArgs
---@field code string
---@field message string

---@class windy.Host
---@field log fun(level: integer, text: string)
---@field now fun(): number
---@field setUpdate fun(intervalSeconds: number)
---@field exit fun()
---@field readText fun(path: string): string?
---@field lang fun(): string
---@field nickname fun(): string
---@field has fun(capability: string): boolean
---@field setDispatcher fun(dispatcher: fun(kind: integer, handle: integer, args: table?))
---@field timerStart fun(delaySeconds: number, repeatSeconds: number): integer
---@field timerStop fun(handle: integer)
---@field uiShow fun(screenPath: string): integer
---@field uiQuery fun(parent: integer, name: string): integer
---@field uiClone fun(templatePath: string, parent: integer): integer
---@field uiRemove fun(handle: integer)
---@field uiClear fun(handle: integer)
---@field uiSetText fun(handle: integer, text: string)
---@field uiSetClass fun(handle: integer, className: string, enabled: boolean)
---@field uiSetVisible fun(handle: integer, visible: boolean)
---@field uiSetEnabled fun(handle: integer, enabled: boolean)
---@field uiSetSprite fun(handle: integer, spriteName: string)
---@field uiListen fun(handle: integer, kind: integer)
---@field uiSetProgress fun(handle: integer, value: number)
---@field uiCloneInstance fun(template: integer, parent: integer): integer
---@field boardCreate fun(container: integer, columns: integer, rows: integer, grid: string): integer
---@field boardSetPiece fun(board: integer, index: integer, frame: string?)
---@field boardMovePiece fun(board: integer, from: integer, to: integer, milliseconds: integer)
---@field boardMark fun(board: integer, index: integer, className: string?)
---@field boardClearMarks fun(board: integer, className: string?)
---@field boardSetFlipped fun(board: integer, flipped: boolean)
---@field boardSetInteractive fun(board: integer, interactive: boolean)
---@field storageGet fun(key: string): string?
---@field storageSet fun(key: string, value: string): boolean
---@field storageRemove fun(key: string)
---@field httpRequest fun(method: string, server: string, path: string, bodyJson: string?, useAccount: boolean): integer
---@field roomOpen fun(optionsJson: string): integer
---@field roomSend fun(room: integer, event: string, dataJson: string, isAction: boolean): boolean
---@field roomClose fun(room: integer)
---@field audioPlay fun(name: string, bus: string, volume: number, pitch: number, loop: boolean, priority: integer, maxInstances: integer, cooldown: number): integer
---@field stageCreate fun(container: integer, kind: string, configJson: string): integer
---@field stageBind fun(stage: integer, bindingsJson: string): boolean
---@field stageFeed fun(stage: integer, room: integer, event: string?): boolean
---@field stageValue fun(stage: integer, name: string): number|string|boolean|nil
---@field stageSpawn fun(stage: integer, frame: string, x: number, y: number, layer: integer): integer
---@field stageSet fun(stage: integer, id: integer, x: number, y: number, rotation: number, frame: string?)
---@field stageSetMany fun(stage: integer, values: number[])
---@field stageRemove fun(stage: integer, id: integer)
---@field stageTween fun(stage: integer, id: integer, pathJson: string, milliseconds: integer, ease: string)
---@field stageFx fun(stage: integer, kind: string, x: number, y: number, size: number)
---@field stageCamera fun(stage: integer, followId: integer, shake: number, zoom: number)
---@field stagePick fun(stage: integer, x: number, y: number): string?
---@field stageLocal fun(stage: integer, list: string, id: string|number, input: integer, speed: number)
---@field stageDestroy fun(stage: integer)
---@field inputStream fun(stage: integer, optionsJson: string): integer
---@field inputSet fun(input: integer, x: number, y: number)
---@field inputStop fun(input: integer)
---@field roomSendInput fun(room: integer, event: string, dataJson: string): integer
---@field audioSet fun(voice: integer, volume: number, pitch: number)
---@field audioStop fun(voice: integer, fadeSeconds: number)
---@field audioMusic fun(name: string, fadeSeconds: number, volume: number, loop: boolean)?
---@field audioSetBus fun(bus: string, volume: number)?
---@field audioGetBus fun(bus: string): number
---@field audioDuck fun(bus: string, volume: number, seconds: number)?
---@field isSignedIn fun(): boolean
---@field taskSchedule fun(hasTasks: boolean)
---@field taskBudgetReset fun(): boolean
---@field budgetElapsed fun(): number
---@field inputKeys fun(): integer
---@field uiGetRect fun(handle: integer): boolean, number, number, number, number
---@field uiSetColor fun(handle: integer, property: string, color: string)
---@field clipboardSet fun(text: string)

