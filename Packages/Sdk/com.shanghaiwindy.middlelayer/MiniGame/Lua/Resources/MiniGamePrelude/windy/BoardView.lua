local class = require("windy.class")
local Object = require("windy.Object")
local Runtime = require("windy.internal.Runtime")
local Dispatcher = require("windy.internal.Dispatcher")
local Callback = require("windy.internal.Callback")

---@alias windy.BoardGrid "go"|"xiangqi"|"chess"

---A board drawn by the host inside a container element. Cells are integer indices, row-major (row * columns + col,
---counted from 0).
---@class windy.BoardView : windy.Object
---@field private handle integer
---@field columns integer
---@field rows integer
---@field new fun(container: windy.Element, columns: integer, rows: integer, grid: windy.BoardGrid): windy.BoardView
local BoardView = class("windy.BoardView", Object)

---"@stone.black" and "@stone.white" are drawn by the host.
BoardView.STONE_BLACK = "@stone.black"
BoardView.STONE_WHITE = "@stone.white"

---@param container windy.Element
---@param columns integer
---@param rows integer
---@param grid windy.BoardGrid "go" = lines with stones on the intersections; "xiangqi" / "chess" = cells
function BoardView:init(container, columns, rows, grid)
    self.columns = columns
    self.rows = rows
    self.handle = Runtime.host().boardCreate(container:getHandle(), columns, rows, grid)
end

---Calls `method(owner, index)` when a cell is pressed.
---@generic T
---@param owner T
---@param method fun(owner: T, index: integer)
function BoardView:onCellPressed(owner, method)
    Dispatcher.bindCell(self.handle, Callback.new(owner, method))
end

---Puts a piece frame on a cell; nil clears it.
---@param index integer
---@param frame string?
function BoardView:setPiece(index, frame)
    Runtime.host().boardSetPiece(self.handle, index, frame)
end

---Slides a piece from one cell to another.
---@param from integer
---@param to integer
---@param milliseconds integer
function BoardView:movePiece(from, to, milliseconds)
    Runtime.host().boardMovePiece(self.handle, from, to, milliseconds)
end

---Adds a USS class mark on a cell.
---@param index integer
---@param className string
function BoardView:mark(index, className)
    Runtime.host().boardMark(self.handle, index, className)
end

---Clears all marks of one cell.
---@param index integer
function BoardView:clearCellMarks(index)
    Runtime.host().boardMark(self.handle, index, nil)
end

---Clears the marks with this class from every cell.
---@param className string
function BoardView:clearMarks(className)
    Runtime.host().boardClearMarks(self.handle, className)
end

---@param flipped boolean
function BoardView:setFlipped(flipped)
    Runtime.host().boardSetFlipped(self.handle, flipped)
end

---@param interactive boolean
function BoardView:setInteractive(interactive)
    Runtime.host().boardSetInteractive(self.handle, interactive)
end

return BoardView
