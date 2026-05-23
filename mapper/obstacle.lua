local unlocker, vanguard, bot = ...
local distance = vanguard.Distance

-- Obstacle: a blocking edge in a Map's navigation graph. Two points are
-- considered to be on opposite sides of the obstacle if they don't share
-- a half-plane relative to the edge.
local VERTEX_PROXIMITY_EPSILON = 0.2

local obstacle_to_map = {}

local Obstacle = {}
Obstacle.__index = function(self, key)
    if key == "map" then
        return obstacle_to_map[self]
    end
    return rawget(Obstacle, key)
end

function Obstacle:New(edge, map)
    local obstacle = setmetatable({ edge = edge }, Obstacle)
    if map then
        obstacle_to_map[obstacle] = map
    end
    return obstacle
end

function Obstacle:OnOppositeSides(x1, y1, z1, x2, y2, z2)
    local p1 = bot.Vertex:New(x1, y1, z1)
    local p2 = bot.Vertex:New(x2, y2, z2)
    return not self.edge:OnSameSide(p1, p2)
end

-- Approximate containment: the point is inside the obstacle's region if it
-- lies within (edge length / 2) of the edge's midpoint and is not sitting
-- on top of an endpoint.
function Obstacle:ContainsPoint(x, y, z)
    local edge = self.edge
    local v1, v2 = edge.v1, edge.v2

    if distance(x, y, z, v1.x, v1.y, v1.z) < VERTEX_PROXIMITY_EPSILON
        or distance(x, y, z, v2.x, v2.y, v2.z) < VERTEX_PROXIMITY_EPSILON then
        return false
    end

    local center = edge:Center()
    return distance(center.x, center.y, center.z, x, y, z) < edge.length / 2
end

function Obstacle:Hydrate(obstacle, map)
    setmetatable(obstacle, Obstacle)
    obstacle_to_map[obstacle] = map
    bot.Edge:Hydrate(obstacle.edge, map)
    return obstacle
end

bot.Obstacle = Obstacle
