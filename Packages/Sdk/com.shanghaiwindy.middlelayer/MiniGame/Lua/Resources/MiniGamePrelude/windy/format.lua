---Fills a text template. With one table argument, `{name}` placeholders take `args.name` (a missing name keeps its
---placeholder); with other arguments the template goes through `string.format` (`%s`, `%d`). No argument returns the
---template unchanged. Shared by `text`, `windy.i18n.t` and `pw.text`.
---@param template string
---@param ... any
---@return string
local function format(template, ...)
    local count = select("#", ...)
    if count == 0 then
        return template
    end
    local first = ...
    if count == 1 and type(first) == "table" then
        local replaced = string.gsub(template, "{([%w_]+)}", function(name)
            local value = first[name]
            if value == nil then
                return nil
            end
            return tostring(value)
        end)
        return replaced
    end
    return string.format(template, ...)
end

return format
