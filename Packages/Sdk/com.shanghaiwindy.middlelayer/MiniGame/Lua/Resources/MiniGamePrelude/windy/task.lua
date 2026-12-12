local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Dispatcher = require("windy.internal.Dispatcher")
local Callback = require("windy.internal.Callback")
local Yield = require("windy.internal.Yield")
local Log = require("windy.log")

-- Cooperative tasks (Docs/dev/MiniGame/README.md "Runtime 5 modules"). A ready queue and a wait heap live here; while either holds a
-- task the host sends TaskStep once per frame. Before each resume the host re-arms the full call budget
-- (taskBudgetReset); all resumes of one frame share a soft slice, after which the rest wait for the next frame.

local YIELD_FRAME = 1
local YIELD_WAIT = 2
local DEFAULT_SLICE_MS = 4
local CANCELLED = "cancelled"

local STATE_READY = 1
local STATE_WAITING = 2
local STATE_RUNNING = 3
local STATE_DONE = 4

---A function running as a coroutine across frames.
---@class windy.Task : windy.Object
---@field private thread thread
---@field private state integer
---@field private ok boolean?
---@field private err any
---@field private wakeAt number
---@field private order integer
---@field private doneCallbacks windy.Callback[]
local Task = class("windy.Task", Object)

---@type windy.Task[]
local ready = {}
---@type windy.Task[]
local nextReady = {}
---@type windy.Task[]
local waiting = {}
---@type windy.Task?
local current = nil
local nextOrder = 1
local scheduled = false

-- Wait heap: earliest wakeAt first, then spawn order.

---@param a windy.Task
---@param b windy.Task
---@return boolean
local function earlier(a, b)
    if a.wakeAt ~= b.wakeAt then
        return a.wakeAt < b.wakeAt
    end
    return a.order < b.order
end

---@param task windy.Task
local function heapPush(task)
    local i = #waiting + 1
    waiting[i] = task
    while i > 1 do
        local parent = i // 2
        if earlier(waiting[i], waiting[parent]) then
            waiting[i], waiting[parent] = waiting[parent], waiting[i]
            i = parent
        else
            break
        end
    end
end

---@return windy.Task
local function heapPop()
    local top = waiting[1]
    local last = waiting[#waiting]
    waiting[#waiting] = nil
    local count = #waiting
    if count > 0 then
        waiting[1] = last
        local i = 1
        while true do
            local left = i * 2
            local right = left + 1
            local smallest = i
            if left <= count and earlier(waiting[left], waiting[smallest]) then
                smallest = left
            end
            if right <= count and earlier(waiting[right], waiting[smallest]) then
                smallest = right
            end
            if smallest == i then
                break
            end
            waiting[i], waiting[smallest] = waiting[smallest], waiting[i]
            i = smallest
        end
    end
    return top
end

local function updateSchedule()
    local want = #ready > 0 or #nextReady > 0 or #waiting > 0
    if want ~= scheduled then
        scheduled = want
        Runtime.host().taskSchedule(want)
    end
end

---@param task windy.Task
---@param ok boolean
---@param err any
local function finish(task, ok, err)
    task.state = STATE_DONE
    task.ok = ok
    task.err = err
    task.thread = nil
    local callbacks = task.doneCallbacks
    task.doneCallbacks = {}
    for i = 1, #callbacks do
        if not callbacks[i]:invoke(ok, err) then
            Log.warn("task onDone dropped: its owner was collected")
        end
    end
end

---@param task windy.Task
---@param a any
---@param b any
---@param ... any
local function afterResume(task, resumed, a, b, ...)
    if not resumed then
        -- The body is wrapped in xpcall, so this is an error outside it (it already has its traceback).
        Log.error("task failed: " .. tostring(a))
        finish(task, false, a)
        return
    end
    if coroutine.status(task.thread) == "dead" then
        -- The body returned: a = xpcall's ok, b = its first result or the error with its traceback.
        if a then
            finish(task, true, b)
        else
            Log.error("task failed: " .. tostring(b))
            finish(task, false, b)
        end
        return
    end
    if task.state == STATE_DONE then
        return
    end
    if a == YIELD_WAIT then
        task.state = STATE_WAITING
        task.wakeAt = Runtime.host().now() + b
        heapPush(task)
    else
        task.state = STATE_READY
        nextReady[#nextReady + 1] = task
    end
end

---@param task windy.Task
local function resume(task)
    local previous = current
    current = task
    task.state = STATE_RUNNING
    afterResume(task, coroutine.resume(task.thread))
    current = previous
end

-- One TaskStep: due waits join the ready queue, then tasks resume in order until the frame's slice is used.
local function step()
    local host = Runtime.host()
    local now = host.now()
    local queue = ready
    ready = nextReady
    nextReady = {}
    for i = 1, #ready do
        queue[#queue + 1] = ready[i]
    end
    ready = {}
    while #waiting > 0 and waiting[1].wakeAt <= now do
        local task = heapPop()
        if task.state == STATE_WAITING then
            queue[#queue + 1] = task
        end
    end
    local index = 1
    while index <= #queue do
        local task = queue[index]
        if task.state ~= STATE_DONE then
            if not host.taskBudgetReset() then
                break
            end
            resume(task)
        end
        index = index + 1
    end
    for i = index, #queue do
        if queue[i].state ~= STATE_DONE then
            ready[#ready + 1] = queue[i]
        end
    end
    updateSchedule()
end

---@param fn function
---@param ... any
function Task:init(fn, ...)
    local args = table.pack(...)
    self.state = STATE_READY
    self.order = nextOrder
    nextOrder = nextOrder + 1
    self.wakeAt = 0
    self.doneCallbacks = {}
    self.thread = coroutine.create(function()
        return xpcall(fn, Runtime.traceback, table.unpack(args, 1, args.n))
    end)
end

---Stops the task; it is not resumed again. onDone handlers get (false, "cancelled").
function Task:cancel()
    if self.state == STATE_DONE then
        return
    end
    if self == current then
        -- Cancelled from inside: it ends at its next yield.
        finish(self, false, CANCELLED)
        return
    end
    finish(self, false, CANCELLED)
    updateSchedule()
end

---@return boolean
function Task:isDone()
    return self.state == STATE_DONE
end

---Calls `method(owner, ok, result)` when the task ends (at once if it has ended): result is the body's first return
---value, or the error with its traceback.
---@generic T
---@param owner T
---@param method fun(owner: T, ok: boolean, err: any)
function Task:onDone(owner, method)
    local callback = Callback.new(owner, method)
    if self.state == STATE_DONE then
        callback:invoke(self.ok, self.err)
        return
    end
    self.doneCallbacks[#self.doneCallbacks + 1] = callback
end

---Tasks: functions that run across frames and wait without blocking the game.
---@class windy.TaskModule
local TaskModule = {}

---Runs `fn(...)` as a task from the next frame on.
---@param fn function
---@param ... any
---@return windy.Task
function TaskModule.spawn(fn, ...)
    if type(fn) ~= "function" then
        error("task.spawn: a function is required", 2)
    end
    local task = Task.new(fn, ...)
    ready[#ready + 1] = task
    updateSchedule()
    return task
end

---True inside a task's function.
---@return boolean
function TaskModule.inTask()
    return current ~= nil and current.state == STATE_RUNNING
end

---@param name string
local function requireTask(name)
    if not TaskModule.inTask() then
        error("task." .. name .. ": only inside a task", 3)
    end
end

---Waits at least `seconds` (sandbox clock) and resumes in a later frame.
---@param seconds number
function TaskModule.wait(seconds)
    requireTask("wait")
    if type(seconds) ~= "number" or seconds ~= seconds or seconds < 0 then
        seconds = 0
    end
    coroutine.yield(YIELD_WAIT, seconds)
end

---Resumes in the next frame.
function TaskModule.nextFrame()
    requireTask("nextFrame")
    coroutine.yield(YIELD_FRAME)
end

---Gives up the frame when this resume has run `sliceMs` (default 4) or more; outside a task it does nothing.
---@param sliceMs number?
---@return boolean yielded
function TaskModule.yieldIfBusy(sliceMs)
    if not TaskModule.inTask() then
        return false
    end
    if sliceMs == nil then
        sliceMs = DEFAULT_SLICE_MS
    end
    if Runtime.host().budgetElapsed() < sliceMs then
        return false
    end
    coroutine.yield(YIELD_FRAME)
    return true
end

local function cancelAll()
    local all = {}
    for i = 1, #ready do
        all[#all + 1] = ready[i]
    end
    for i = 1, #nextReady do
        all[#all + 1] = nextReady[i]
    end
    for i = 1, #waiting do
        all[#all + 1] = waiting[i]
    end
    ready = {}
    nextReady = {}
    waiting = {}
    for i = 1, #all do
        if all[i].state ~= STATE_DONE then
            finish(all[i], false, CANCELLED)
        end
    end
    if scheduled then
        scheduled = false
        Runtime.host().taskSchedule(false)
    end
end

Dispatcher.setTaskStepper(step)
Dispatcher.addReleaseHook(cancelAll)
Yield.hook = function()
    return TaskModule.yieldIfBusy()
end

return TaskModule
