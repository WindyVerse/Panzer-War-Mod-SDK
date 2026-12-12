local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Dispatcher = require("windy.internal.Dispatcher")
local Callback = require("windy.internal.Callback")

---@class windy.PointerPhase
---@field Down integer
---@field Move integer
---@field Up integer
---@field Cancel integer
---@field Wheel integer

---A UI element of the current screen (wraps a host handle). Obtain elements from a Screen or by query/clone;
---one element has at most one click handler and one pointer handler.
---@class windy.Element : windy.Object
---@field private handle integer
---@field private parent windy.Element?
---@field private children windy.Element[]
---@field PointerPhase windy.PointerPhase
---@field new fun(handle: integer, parent: windy.Element?): windy.Element
local Element = class("windy.Element", Object)

Element.PointerPhase = { Down = 0, Move = 1, Up = 2, Cancel = 3, Wheel = 4 }

---@type table<integer, windy.Element>
local wrappers = {}

---@param handle integer
---@param parent windy.Element?
function Element:init(handle, parent)
    self.handle = handle
    self.parent = parent
    self.children = {}
    wrappers[handle] = self
    if parent ~= nil then
        parent.children[#parent.children + 1] = self
    end
end

---Wraps a handle; the same handle gives the same Element. 0 gives nil.
---@param handle integer
---@param parent windy.Element?
---@return windy.Element?
function Element.wrap(handle, parent)
    if handle == 0 then
        return nil
    end
    local existing = wrappers[handle]
    if existing ~= nil then
        return existing
    end
    return Element.new(handle, parent)
end

---Forgets every wrapper and binding (the host replaced the screen).
function Element.resetAll()
    wrappers = {}
    Dispatcher.forgetUi()
end

---@private
function Element:forget()
    for _, child in ipairs(self.children) do
        child:forget()
    end
    self.children = {}
    Dispatcher.forgetHandle(self.handle)
    wrappers[self.handle] = nil
end

---First descendant with this name (UXML name), or nil.
---@param name string
---@return windy.Element?
function Element:query(name)
    return Element.wrap(Runtime.host().uiQuery(self.handle, name), self)
end

---Like query, but a missing element is an error.
---@param name string
---@return windy.Element
function Element:get(name)
    local found = self:query(name)
    if found == nil then
        error("windy: element '" .. name .. "' not found", 2)
    end
    return found
end

---@param text string
function Element:setText(text)
    Runtime.host().uiSetText(self.handle, text)
end

---@param className string
---@param enabled boolean
function Element:setClass(className, enabled)
    Runtime.host().uiSetClass(self.handle, className, enabled)
end

---@param visible boolean
function Element:setVisible(visible)
    Runtime.host().uiSetVisible(self.handle, visible)
end

---@param enabled boolean
function Element:setEnabled(enabled)
    Runtime.host().uiSetEnabled(self.handle, enabled)
end

---Sets the background image from a sprite of the pack atlas.
---@param spriteName string
function Element:setSprite(spriteName)
    Runtime.host().uiSetSprite(self.handle, spriteName)
end

---Sets a color of the element: property "color", "background-color" or "border-color"; color "#rrggbb" or
---"#rrggbbaa", an empty string returns to the stylesheet's. Capability `has("ui.color")`.
---@param property string
---@param color string
function Element:setColor(property, color)
    local setColor = Runtime.host().uiSetColor
    if setColor ~= nil then
        setColor(self.handle, property, color)
    end
end

---Sets the value of a ProgressBar element (between its low-value and high-value, 0 to 100 by default).
---@param value number
function Element:setProgress(value)
    Runtime.host().uiSetProgress(self.handle, value)
end

---Calls `method(owner)` when the element is clicked or tapped.
---@generic T
---@param owner T
---@param method fun(owner: T)
function Element:onClick(owner, method)
    Dispatcher.bindClick(self.handle, Callback.new(owner, method))
end

---Calls `method(owner, args)` for pointer events; `args.phase` is a PointerPhase value, x and y are element-local.
---@generic T
---@param owner T
---@param method fun(owner: T, args: windy.PointerArgs)
function Element:onPointer(owner, method)
    Dispatcher.bindPointer(self.handle, Callback.new(owner, method))
end

---The element's layout rectangle in game-area pixels (x, y from the game area's top left). nil before the first
---layout. Capability `has("ui.rect")`.
---@return number? x
---@return number? y
---@return number? w
---@return number? h
function Element:getRect()
    local getRect = Runtime.host().uiGetRect
    if getRect == nil then
        return nil
    end
    local ok, x, y, w, h = getRect(self.handle)
    if not ok then
        return nil
    end
    return x, y, w, h
end

---Calls `method(owner, w, h)` after the first layout and whenever the element's size changes, at most once per
---frame. Capability `has("ui.rect")`.
---@generic T
---@param owner T
---@param method fun(owner: T, w: number, h: number)
function Element:onResize(owner, method)
    Dispatcher.bindResize(self.handle, Callback.new(owner, method))
end

---Calls `method(owner, text)` with text typed on a physical keyboard while the element is shown: printable characters,
---"\b" for Backspace and "\n" for Enter. The newest shown element that listens gets the text.
---@generic T
---@param owner T
---@param method fun(owner: T, text: string)
function Element:onText(owner, method)
    Dispatcher.bindText(self.handle, Callback.new(owner, method))
end

---Instantiates a UXML template (path like "Common/ResultDialog") under this element.
---@param templatePath string
---@return windy.Element
function Element:clone(templatePath)
    local handle = Runtime.host().uiClone(templatePath, self.handle)
    local created = Element.wrap(handle, self)
    if created == nil then
        error("windy: cannot clone '" .. templatePath .. "'", 2)
    end
    return created
end

---Instantiates the template of a `<ui:Instance>` element (a list row kept hidden in the screen's UXML) under this
---element. `template` is that instance, found by its name (lowercase-hyphen, such as "tpl-row").
---@param template windy.Element
---@return windy.Element
function Element:cloneInstance(template)
    local handle = Runtime.host().uiCloneInstance(template.handle, self.handle)
    local created = Element.wrap(handle, self)
    if created == nil then
        error("windy: the element is not a template instance", 2)
    end
    return created
end

---Removes the element from the screen. It must not be used afterwards.
function Element:remove()
    self:forget()
    local parent = self.parent
    if parent ~= nil then
        for i, child in ipairs(parent.children) do
            if child == self then
                table.remove(parent.children, i)
                break
            end
        end
    end
    Runtime.host().uiRemove(self.handle)
end

---Removes all children of the element.
function Element:clear()
    for _, child in ipairs(self.children) do
        child:forget()
    end
    self.children = {}
    Runtime.host().uiClear(self.handle)
end

---@return integer
function Element:getHandle()
    return self.handle
end

return Element
