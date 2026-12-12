local Runtime = require("windy.internal.Runtime")

local DEFAULT_PRIORITY = 128
local DEFAULT_MAX_INSTANCES = 4
local DEFAULT_COOLDOWN = 0.03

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

---Sounds the pack ships as files: every `Audio/<name>.ogg` or `.wav` (at most 1 MB per pack) is loaded when the
---game starts and released when it stops; `Music/<name>.ogg` (8 MB) is streamed. Four buses (sfx, ui, music,
---voice) each have a volume the player keeps. Capability `has("audio")`; buses, music and ducking `has("audio.bus")`.
---@class windy.Audio
local Audio = {}

---Plays the sound named like its file without the extension (`Audio/place.wav` is `"place"`). A name with no file
---logs one warning and plays nothing; `minigame check` rejects a literal name with no file.
---@param name string
---@param options windy.AudioPlayOptions?
---@return windy.AudioVoice voice
function Audio.play(name, options)
    local bus = "sfx"
    local volume = 1
    local pitch = 1
    local loop = false
    local priority = DEFAULT_PRIORITY
    local maxInstances = DEFAULT_MAX_INSTANCES
    local cooldown = DEFAULT_COOLDOWN
    if options ~= nil then
        if options.bus ~= nil then
            bus = options.bus
        end
        if options.volume ~= nil then
            volume = options.volume
        end
        if options.pitch ~= nil then
            pitch = options.pitch
        end
        if options.loop ~= nil then
            loop = options.loop == true
        end
        if options.priority ~= nil then
            priority = math.tointeger(options.priority) or DEFAULT_PRIORITY
        end
        if options.maxInstances ~= nil then
            maxInstances = math.tointeger(options.maxInstances) or DEFAULT_MAX_INSTANCES
        end
        if options.cooldown ~= nil then
            cooldown = options.cooldown
        end
    end
    return Runtime.host().audioPlay(name, bus, volume, pitch, loop, priority, maxInstances, cooldown) or 0
end

---Changes a playing voice.
---@param voice windy.AudioVoice
---@param volume number
---@param pitch number
function Audio.set(voice, volume, pitch)
    local set = Runtime.host().audioSet
    if set ~= nil then
        set(voice, volume, pitch)
    end
end

---Stops a voice, fading out over fadeSeconds (default 0).
---@param voice windy.AudioVoice
---@param fadeSeconds number?
function Audio.stop(voice, fadeSeconds)
    local stop = Runtime.host().audioStop
    if stop ~= nil then
        stop(voice, fadeSeconds or 0)
    end
end

---Streams `Music/<name>.ogg` on the music bus, crossfading from the current track; nil fades the music out. The same
---name while it plays only changes the volume. Capability `has("audio.bus")`.
---@param name string?
---@param options windy.AudioMusicOptions?
function Audio.music(name, options)
    local music = Runtime.host().audioMusic
    if music == nil then
        return
    end
    local fade = 0
    local volume = 1
    local loop = true
    if options ~= nil then
        if options.fade ~= nil then
            fade = options.fade
        end
        if options.volume ~= nil then
            volume = options.volume
        end
        if options.loop ~= nil then
            loop = options.loop == true
        end
    end
    music(name or "", fade, volume, loop)
end

---Sets a bus volume (0..1); kept per player between runs. Capability `has("audio.bus")`.
---@param bus windy.AudioBus
---@param volume number
function Audio.setBus(bus, volume)
    local setBus = Runtime.host().audioSetBus
    if setBus ~= nil then
        setBus(bus, volume)
    end
end

---@param bus windy.AudioBus
---@return number volume 1 when buses are not supported
function Audio.getBus(bus)
    local getBus = Runtime.host().audioGetBus
    if getBus == nil then
        return 1
    end
    return getBus(bus)
end

---Lowers a bus to volume for seconds (music under a dialog line, say), then lets it come back; 0 seconds ends it.
---Capability `has("audio.bus")`.
---@param bus windy.AudioBus
---@param volume number
---@param seconds number
function Audio.duck(bus, volume, seconds)
    local duck = Runtime.host().audioDuck
    if duck ~= nil then
        duck(bus, volume, seconds)
    end
end

return Audio
