-- Values of the EventKind integer the host passes to the dispatcher (contract: "Layer 3 host primitives").

---@enum windy.EventKind
local EventKind = {
    Start = 1,
    Stop = 2,
    Pause = 3,
    Resume = 4,
    Update = 5,
    Click = 10,
    Pointer = 11,
    CellPressed = 12,
    Text = 13,
    Resize = 14,
    Timer = 20,
    HttpDone = 30,
    RoomStatus = 40,
    RoomJoined = 41,
    RoomMessage = 42,
    RoomError = 43,
    Back = 50,
    InputSample = 60,
    TaskStep = 70,
}

return EventKind
