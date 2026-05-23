local unlocker, vanguard, bot = ...

local player = vanguard.player
local distance = vanguard.Distance
local tinsert, sort = table.insert, table.sort

local Atlas = bot.Atlas

-- Nav: high-level navigation. Wraps the framework pathfinder, layering in
-- obstacle avoidance, one-way routing, and special-case handlers for arena
-- starting rooms. Path candidates are ranked by completeness first, total
-- cost second.

-- Pathfinder result flags returned by `vanguard.path` alongside the path.
local PATH_INCOMPLETE = 0x04   -- result reached `to` but only approximately
local PATH_INVALID    = 0x08   -- no usable path was generated

-- Obstacle-avoidance: how far past an obstacle vertex to aim when routing around it.
local OBSTACLE_DETOUR_OFFSET = 1

-- Tiger's Peak top-platform jump trigger.
local TIGERS_PEAK_MAP_ID = 1134
local TIGERS_PEAK_JUMP_DISTANCE = 1.35

-- When merging an entry path into the final path, skip leading points that
-- we have effectively already passed.
local PATH_SKIP_NEAR_THRESHOLD = 2

local Nav = {}

-- Per-map prep-phase handlers that move the player out of the starting room
-- toward the gate just before the doors open.
Nav.StartingRoomHandlers = {
    -- Enigma Crucible
    [2547] = function(self, pz)
        if pz >= 95 and vanguard.prepRemains <= 2 then
            MoveTo(266.103, 266.553, 90.303)
            return true
        end
    end,
    -- Empyrean Domain
    [2373] = function(self, pz)
        if pz >= 7255 and vanguard.prepRemains <= 2 then
            MoveTo(-1249.402, 730.473, 7249.021)
            return true
        end
    end,
    -- Dalaran Rat Sewers: the player can spawn in one of two upstairs rooms.
    [617] = function(self, pz)
        if pz < 13 or vanguard.prepRemains > 1.5 then return end

        local startingRooms = {
            { room = { 1258.004, 762.6077, 17.304 }, stairs = { 1313.844, 765.6495, 6.7455 } },
            { room = { 1314.423, 817.8317, 17.304 }, stairs = { 1314.423, 817.8317, 6.1832 } },
        }
        local px, py, pz2 = player.position()
        for _, room in ipairs(startingRooms) do
            local rx, ry, rz = unpack(room.room)
            local sx, sy, sz = unpack(room.stairs)
            if distance(px, py, pz2, rx, ry, rz) < 45 then
                MoveTo(sx, sy, sz)
                return true
            end
        end
    end,
}

local function normalizeDestination(x, y, z)
    if type(x) == "table" then
        if x.exists then
            return x.position()
        end
        return nil
    end
    return x, y, z
end

local function shouldHoldForCast()
    if not player.casting then return false end
    if not player.castTarget.exists then return true end
    return player.castTarget.predictLoS and player.castTarget.predictLoS(player.castRemains)
end

function Nav:DistanceBetweenPoints(p1, p2)
    return distance(p1.x, p1.y, p1.z, p2.x, p2.y, p2.z)
end

-- Compute and cache the total length of `path` so repeated comparisons
-- during ranking don't re-walk the whole path.
function Nav:PathCost(path)
    if path._cost then return path._cost end
    local cost, lastPoint = 0, nil
    path.loop(function(point)
        if lastPoint then
            cost = cost + self:DistanceBetweenPoints(lastPoint, point)
        end
        lastPoint = point
    end)
    path._cost = cost
    return cost
end

function Nav:InsideObstacle(x, y, z)
    local map = bot.currentMap
    if not map then return false end
    for _, obstacle in ipairs(map.obstacles) do
        if obstacle:ContainsPoint(x, y, z) then
            return obstacle
        end
    end
    return false
end

-- When the player is on the opposite side of an obstacle from the destination,
-- generate candidate paths that route past each endpoint of the obstacle edge
-- and pick the one that ends closest to the destination.
function Nav:_routeAroundObstacle(obstacle, px, py, pz, x, y, z)
    local edge = obstacle.edge
    local paths = {}

    for i = 1, 2 do
        local vert = edge:GetPointBeyondVertexBetweenPointAndVertex(i, OBSTACLE_DETOUR_OFFSET, px, py, pz)
        local path = vanguard.path(px, py, pz, vert.x, vert.y, vert.z)
        tinsert(paths, {
            path = path,
            cost = self:PathCost(path),
            dist = distance(vert.x, vert.y, vert.z, x, y, z),
        })
    end

    sort(paths, function(a, b) return a.dist < b.dist end)
    return paths[1].path
end

-- Score a one-way path candidate. The entry-to-exit path may be composed of
-- two framework paths joined together; this glues them, trims leading points
-- the player has already passed, and returns nil if either leg failed.
function Nav:_buildOneWayCandidate(oneWay, px, py, pz, x, y, z, mapId, targetPoint)
    local entryPoint, exitPoint = oneWay:GetPassage(px, py, pz, x, y, z, true)
    if not (entryPoint and exitPoint) then return nil end

    local entryPath, entryType = vanguard.path(px, py, pz, entryPoint.x, entryPoint.y, entryPoint.z)
    local exitPath,  exitType  = vanguard.path(exitPoint.x, exitPoint.y, exitPoint.z, x, y, z)

    local hasUsableLegs = #entryPath > 1 and #exitPath > 1
        and entryType ~= PATH_INCOMPLETE and entryType ~= PATH_INVALID
        and exitType ~= PATH_INCOMPLETE  and exitType ~= PATH_INVALID
    if not hasUsableLegs then return nil end

    -- Tiger's Peak: jumping at the moment we cross the one-way's entry point
    -- vaults onto a ledge the pathfinder otherwise can't reach.
    if vanguard.mapID == TIGERS_PEAK_MAP_ID then
        if distance(px, py, pz, entryPoint.x, entryPoint.y, entryPoint.z) < TIGERS_PEAK_JUMP_DISTANCE
            and player.moving then
            vanguard.call("JumpOrAscendStart")
        end
    end

    local fullPath = {}
    for _, pt in ipairs(entryPath) do
        if distance(px, py, pz, pt.x, pt.y, pt.z) >= PATH_SKIP_NEAR_THRESHOLD then
            tinsert(fullPath, pt)
        end
    end
    for _, pt in ipairs(exitPath) do
        tinsert(fullPath, pt)
    end
    vanguard.immerseOL(fullPath)

    return {
        path = fullPath,
        cost = self:PathCost(fullPath),
        isCompletePath = 1,
        mapId = mapId,
        targetPoint = targetPoint,
        timeGenerated = GetTime(),
    }
end

function Nav:_collectCandidates(px, py, pz, x, y, z, mapId, targetPoint)
    local candidates = {}

    local directPath, directType = vanguard.path(px, py, pz, x, y, z)
    if directType ~= PATH_INVALID then
        tinsert(candidates, {
            path = directPath,
            cost = self:PathCost(directPath),
            isCompletePath = directType ~= PATH_INCOMPLETE and 1 or 0,
            mapId = mapId,
            targetPoint = targetPoint,
            timeGenerated = GetTime(),
        })
    end

    local map = bot.currentMap
    if map then
        for _, oneWay in ipairs(map.oneWays) do
            local candidate = self:_buildOneWayCandidate(oneWay, px, py, pz, x, y, z, mapId, targetPoint)
            if candidate then tinsert(candidates, candidate) end
        end
    end

    sort(candidates, function(a, b)
        if a.isCompletePath ~= b.isCompletePath then
            return a.isCompletePath > b.isCompletePath
        end
        return a.cost < b.cost
    end)

    return candidates
end

function Nav:GoTo(x, y, z)
    if player.falling then return end

    x, y, z = normalizeDestination(x, y, z)
    if x == nil then return false end

    if shouldHoldForCast() then return end

    local mapId = vanguard.mapID
    local px, py, pz = player.position()
    local targetPoint = bot.Vertex:New(x, y, z)

    local startingRoomHandler = self.StartingRoomHandlers[mapId]
    if startingRoomHandler and startingRoomHandler(self, pz) then
        return true
    end

    local insideObstacle = self:InsideObstacle(px, py, pz)
    if insideObstacle and insideObstacle:OnOppositeSides(px, py, pz, x, y, z) then
        local path = self:_routeAroundObstacle(insideObstacle, px, py, pz, x, y, z)
        if path then
            path.draw()
            Atlas:PvPTravel(path)
            return true
        end
    end

    local candidates = self:_collectCandidates(px, py, pz, x, y, z, mapId, targetPoint)
    local bestPath = candidates[1]
    if not bestPath then return false end

    bestPath.path.draw()
    Atlas:PvPTravel(bestPath.path)
    Nav.prevPath = bestPath
    return true
end

bot.Nav = Nav
