local unlocker, vanguard, bot = ...
local cos, sin, min, max = math.cos, math.sin, math.min, math.max

-- Edge: an immutable 3D line segment between two Vertex endpoints.
-- The owning Map is tracked off-instance so the edge table stays serializable.
local edge_to_map = {}

local Edge = {}
Edge.__index = function(self, key)
    if key == "map" then
        return edge_to_map[self]
    end
    if key == "length" then
        local cached = rawget(self, "_length")
        if cached then return cached end
        cached = self.v1:Distance(self.v2)
        rawset(self, "_length", cached)
        return cached
    end
    return rawget(Edge, key)
end

function Edge:New(v1, v2, map)
    local edge = setmetatable({ v1 = v1, v2 = v2 }, self)
    if map then edge_to_map[edge] = map end
    return edge
end

-- Returns the closest point on the segment to `point`, optionally clamped
-- to stay at least `offset` units away from either endpoint.
function Edge:GetNearestPointOnEdge(point, offset)
    offset = offset or 0
    local v1, v2 = self.v1, self.v2

    local edgeVec = v2 - v1
    local pointVec = point - v1

    local edgeLengthSq = edgeVec.lengthSquared
    local t = max(0, min(edgeLengthSq, pointVec:Dot(edgeVec))) / edgeLengthSq

    local bestPoint = v1 + edgeVec * t
    local edgeLength = edgeVec.length

    if edgeLength < offset * 2 then
        -- Edge is too short to honor offset on both ends; return the midpoint.
        bestPoint = v1 + edgeVec * 0.5
    elseif bestPoint:DistanceSquared(v1) < offset * offset then
        bestPoint = v1 + edgeVec * (offset / edgeLength)
    elseif bestPoint:DistanceSquared(v2) < offset * offset then
        bestPoint = v2 - edgeVec * (offset / edgeLength)
    end

    return bestPoint
end

function Edge:OnSameSide(p1, p2)
    local v1, v2 = self.v1, self.v2
    local dx, dy = v2.x - v1.x, v2.y - v1.y

    local d1 = dx * (p1.y - v1.y) - dy * (p1.x - v1.x)
    local d2 = dx * (p2.y - v1.y) - dy * (p2.x - v1.x)
    return d1 * d2 >= 0
end

-- Walk `length` units past vertex `i` along the ray from (x, y, z) through that vertex.
function Edge:GetPointBeyondVertexBetweenPointAndVertex(i, length, x, y, z)
    local v = self["v" .. i]
    local vx, vy, vz = v:Position()

    local angle = vanguard.anglesBetween(x, y, z, vx, vy, vz)
    return bot.Vertex:New(vx + cos(angle) * length, vy + sin(angle) * length, vz)
end

function Edge:Center()
    return (self.v1 + self.v2) / 2
end

function Edge:Hydrate(edge, map)
    setmetatable(edge, Edge)
    edge_to_map[edge] = map
    bot.Vertex:Hydrate(edge.v1, map)
    bot.Vertex:Hydrate(edge.v2, map)
    return edge
end

bot.Edge = Edge
