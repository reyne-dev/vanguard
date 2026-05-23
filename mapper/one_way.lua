local unlocker, vanguard, bot = ...

-- OneWay: a directional traversal between two edges in a Map. Travelers
-- enter through `entry` and emerge from `exit` -- the reverse direction
-- requires a separately defined OneWay.
local ENTRY_OFFSET = 0.5

local oneway_to_map = {}

local OneWay = {}
OneWay.__index = function(self, key)
    if key == "map" then
        return oneway_to_map[self]
    end
    return rawget(OneWay, key)
end

function OneWay:New(entry, exit, map)
    local oneway = setmetatable({ entry = entry, exit = exit }, OneWay)
    if map then
        oneway_to_map[oneway] = map
    end
    return oneway
end

function OneWay:Hydrate(oneway, map)
    setmetatable(oneway, OneWay)
    oneway_to_map[oneway] = map
    bot.Edge:Hydrate(oneway.entry, map)
    bot.Edge:Hydrate(oneway.exit, map)
    return oneway
end

---@return Vertex entryPoint
---@return Vertex exitPoint
function OneWay:GetPassage(x1, y1, z1, x2, y2, z2, useClosestToUs)
    local p1 = bot.Vertex:New(x1, y1, z1)
    local p2 = bot.Vertex:New(x2, y2, z2)

    local entryPoint = self.entry:GetNearestPointOnEdge(useClosestToUs and p1 or p2, ENTRY_OFFSET)
    local exitPoint = self.exit:GetNearestPointOnEdge(p2)
    return entryPoint, exitPoint
end

bot.OneWay = OneWay
