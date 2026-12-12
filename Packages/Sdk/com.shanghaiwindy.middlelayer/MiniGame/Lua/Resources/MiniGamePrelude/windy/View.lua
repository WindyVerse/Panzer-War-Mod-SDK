local class = require("windy.class")
local Object = require("windy.Object")
local Screen = require("windy.Screen")

---Base of the typed views generated from UXML. For every `UI/<path>.uxml` with elements named `gen_<Field>` the
---generator (Tools/minigame.py views in the Mods repo; MiniGameDev and ModePackDev regenerate on change) writes
---`Lua/Generated/<path>View.lua`: a subclass with one `windy.Element` field per `gen_` element, looked up once when
---the view is created, plus `show()` (the screen / modal panel), `clone(parent)` (a template under an element) and
---`new(root)` (an element already on screen). Renaming a `gen_` element renames the field, so a stale reference fails
---the Lua type check instead of failing at run time.
---@class windy.View : windy.Object
---@field root windy.Element
---@field new fun(root: windy.Element): windy.View
local View = class("windy.View", Object)

---@param root windy.Element
function View:init(root)
    self.root = root
end

---Shows UI/<path>.uxml as the screen (a mode pack: as the modal panel) and returns its root element.
---Generated views call it from show(); games use the generated show().
---@param path string e.g. "Gomoku/Main"
---@return windy.Element
function View.showRoot(path)
    return Screen.show(path).root
end

---Removes the view's elements. For a shown screen this closes the screen (a mode pack: the modal panel).
function View:close()
    self.root:remove()
end

return View
