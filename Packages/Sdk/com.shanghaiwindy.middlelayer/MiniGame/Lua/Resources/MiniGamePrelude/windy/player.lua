local Runtime = require("windy.internal.Runtime")

---The player the pack runs for.
---@class windy.Player
local Player = {}

---Display name of the player (guest name when not signed in).
---@return string
function Player.nickname()
    return Runtime.host().nickname()
end

---UI language of the client: "zh", "en" or "ja".
---@return string
function Player.lang()
    return Runtime.host().lang()
end

---True when the player is signed in to an account (storage and server calls are per account).
---@return boolean
function Player.isSignedIn()
    local isSignedIn = Runtime.host().isSignedIn
    if isSignedIn == nil then
        return false
    end
    return isSignedIn() == true
end

return Player