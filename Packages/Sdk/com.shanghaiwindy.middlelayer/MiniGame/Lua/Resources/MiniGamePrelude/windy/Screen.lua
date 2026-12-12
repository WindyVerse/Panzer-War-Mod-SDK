local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Element = require("windy.Element")
local I18n = require("windy.i18n")

---A shown screen: UI/<path>.uxml with UI/<path>.uss. Showing a screen replaces the previous one; the Elements
---and bindings of the previous screen are released. In a mode pack the screen is the modal panel over the battle.
---@class windy.Screen : windy.Object
---@field path string
---@field root windy.Element
---@field new fun(path: string, root: windy.Element): windy.Screen
local Screen = class("windy.Screen", Object)

---@type windy.Screen?
local current = nil

---@param path string
---@param root windy.Element
function Screen:init(path, root)
    self.path = path
    self.root = root
end

---@param path string e.g. "Gomoku/Main"
---@return windy.Screen
function Screen.show(path)
    Element.resetAll()
    local handle = Runtime.host().uiShow(path)
    local root = Element.wrap(handle, nil)
    if root == nil then
        error("windy: cannot show screen '" .. path .. "'", 2)
    end
    local screen = Screen.new(path, root)
    current = screen
    return screen
end

---True while this screen is the one shown (no later Screen.show or close replaced it).
---@return boolean
function Screen:isShown()
    return current == self
end

---@param name string
---@return windy.Element?
function Screen:query(name)
    return self.root:query(name)
end

---@param name string
---@return windy.Element
function Screen:get(name)
    return self.root:get(name)
end

---Binds `method(owner)` to the click of the named element.
---@generic T
---@param name string
---@param owner T
---@param method fun(owner: T)
function Screen:onClick(name, owner, method)
    self.root:get(name):onClick(owner, method)
end

---Sets the text of named elements from i18n keys: `{ TitleLabel = "gomokuTitle" }`.
---@param keys table<string, string>
function Screen:setTexts(keys)
    for name, key in pairs(keys) do
        self.root:get(name):setText(I18n.t(key))
    end
end

---Closes the screen: its elements and bindings are released (a mode pack: the modal panel closes).
function Screen:close()
    if current == self then
        current = nil
    end
    Element.resetAll()
    Runtime.host().uiRemove(self.root:getHandle())
end

return Screen
