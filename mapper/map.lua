local unlocker, vanguard, bot = ...

-- Map: the per-zone navigation graph. Owns a list of OneWays and Obstacles
-- describing how the bot may traverse the arena. Maps are loaded from
-- `_maps/<id>.lua` via :Hydrate(); the live Map for the current zone is
-- exposed as `bot.currentMap`.

bot.Maps = {}

local map_to_mapid = {}

local Map = {}

Map.__index = function(self, key)
    if key == "mapId" or key == "map" then
        return map_to_mapid[self]
    end
    return rawget(Map, key)
end

-- Reattach metatables to a freshly-loaded table so its components behave
-- like live OneWay / Obstacle / Vertex objects again.
function Map:Hydrate(mapId, dehydrated)
    setmetatable(dehydrated, Map)
    for _, oneWay in ipairs(dehydrated.oneWays) do
        bot.OneWay:Hydrate(oneWay, dehydrated)
    end
    for _, obstacle in ipairs(dehydrated.obstacles) do
        bot.Obstacle:Hydrate(obstacle, dehydrated)
    end
    map_to_mapid[dehydrated] = mapId
    return dehydrated
end

-- When the player crosses into a new zone that has a registered map, swap
-- the live `bot.currentMap` reference so other modules query the right graph.
vanguard.onUpdate(function()
    local mapId = vanguard.mapID
    if not mapId then return end

    local map = bot.Maps[mapId]
    if map and bot.currentMap ~= map then
        bot.currentMap = map
    end
end)

bot.Map = Map
