local Runtime = require("windy.internal.Runtime")

---The system clipboard. Capability `has("clipboard")`.
---@class windy.Clipboard
local Clipboard = {}

---Puts text on the system clipboard (at most 512 characters are kept).
---@param text string
function Clipboard.set(text)
    if type(text) ~= "string" then
        text = tostring(text)
    end
    Runtime.host().clipboardSet(text)
end

return Clipboard