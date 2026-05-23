local unlocker, vanguard, bot = ...

local player, target = vanguard.player, vanguard.target

-- Atlas: low-level movement controller. Owns the immediate inputs that
-- physically drive the character (turn, strafe, MoveForward) and the
-- per-frame smoothing used by combat and path following.

local PI = math.pi
local TAU = PI * 2
local cos, sin, sqrt, atan2, abs, deg, floor, huge, random = math.cos, math.sin, math.sqrt, math.atan2, math.abs, math.deg, math.floor, math.huge, math.random

-- Collision-trace bitmask used by strafe-feasibility and LoS-ring traces.
local STRAFE_FLAGS = bit.bor(0x1, 0x2, 0x10, 0x20, 0x100, 0x100000)

-- Turning tunables.
local SMOOTH_TURN_BASE_SPEED   = 120     -- baseline lerp speed at 120 fps
local SMOOTH_TURN_ANGLE_FACTOR = 0.620   -- additional speed proportional to angle gap
local SMOOTH_SNAP_TOLERANCE    = 0.5     -- below this remaining gap, snap-lerp toward target
local FAST_TURN_LERP_AMOUNT    = 0.25

-- Movement / facing tolerances.
local PATH_REACHED_DISTANCE     = 0.25
local PATH_STEP_SPEED_DIVISOR   = 7
local PATH_FACING_TOLERANCE     = 8
local MELEE_RANGE               = 1
local MELEE_FACING_TOLERANCE    = 12
local LOS_FACING_TOLERANCE      = 5
local LOS_MAX_DIST              = 30
local LOS_RECENT_THRESHOLD      = 0.5
local LOS_POINT_SPACING         = 6
local STRAFE_HOLD_SECONDS       = 0.3
local WALKABLE_SLOPE_MAX_DEG    = 45
local WALKABLE_HEIGHT_DELTA     = 0.5

-- Maps where Atlas should remain still rather than strafe/maintain LoS.
local STATIONARY_MAP_ID = 1672

-- Timers
local PVP_TRAVEL_CANCEL_DELAY = 0.1
local MELEE_CANCEL_DELAY      = 0.15

local FACE_REASON = "atlas"

local Atlas = {}

function Atlas:CancelCombatMove()
    StrafeLeftStop()
    StrafeRightStop()
    TurnLeftStop()
    TurnRightStop()
    MoveBackwardStop()
    MoveForwardStop()
end

function Atlas:CancelStrafe()
    StrafeLeftStop()
    StrafeRightStop()
    TurnLeftStop()
    TurnRightStop()
    MoveBackwardStop()
end

local function normalizeAngle(angle)
    return angle % TAU
end

function Atlas:Lerp(current, goal, amount)
    local angle = (goal - current + PI) % TAU - PI
    return normalizeAngle(current + angle * amount)
end

-- Smoothly slew the player's facing from `inputAngle` toward `targetAngle`,
-- speed-corrected for the current framerate.
function Atlas:SmoothTurn(targetAngle, inputAngle)
    local angleDiff = vanguard.angleDist(targetAngle, inputAngle, true)
    local deltaTime = 1 / GetFramerate()
    local mod = 1 + angleDiff * SMOOTH_TURN_ANGLE_FACTOR
    local lerpAmount = SMOOTH_TURN_BASE_SPEED * deltaTime * vanguard.tickRate * mod

    local finalAngle = self:Lerp(inputAngle, targetAngle, lerpAmount)
    local remaining = vanguard.angleDist(inputAngle, finalAngle, true)
    if remaining < SMOOTH_SNAP_TOLERANCE then
        finalAngle = self:Lerp(inputAngle, targetAngle, 0.1)
    end

    player.face(finalAngle, FACE_REASON)
end

function Atlas:FastTurn(targetAngle, inputAngle)
    player.face(self:Lerp(inputAngle, targetAngle, FAST_TURN_LERP_AMOUNT), FACE_REASON)
end

local pvpTravelCanceler
function Atlas:PvPTravel(path)
    if #path <= 0 then return end

    if pvpTravelCanceler then pvpTravelCanceler:Cancel() end
    pvpTravelCanceler = C_Timer.NewTimer(PVP_TRAVEL_CANCEL_DELAY, function()
        Atlas:CancelCombatMove()
    end)

    path.loop(function(point, i)
        local x, y, z = point.x, point.y, point.z
        local px, py, pz = player.position()

        if i == #path and player.distanceToLiteral(x, y, z) <= PATH_REACHED_DISTANCE then
            vanguard.StopMoving()
            Atlas:CancelCombatMove()
        end

        local stepDistance = player.speed2 / PATH_STEP_SPEED_DIVISOR
        if x and y and z and player.distanceToLiteral(x, y, z) > stepDistance then
            local angle = vanguard.AnglesBetween(px, py, pz, x, y, z)
            if not vanguard.UnitIsFacingPosition(player, x, y, z, PATH_FACING_TOLERANCE, true) and not IsFalling() then
                Atlas:FastTurn(angle, player.rotation)
            end
            if not player.moving then
                MoveForwardStart()
            end
            return true
        end
    end)
end

local isStrafing
function Atlas:Strafe()
    if isStrafing and vanguard.time - isStrafing <= STRAFE_HOLD_SECONDS then return end

    if random(1, 2) == 1 then
        StrafeLeftStop()
        StrafeRightStart()
    else
        StrafeRightStop()
        StrafeLeftStart()
    end
    isStrafing = vanguard.time
end

local meleeCancelTimer
function Atlas:MeleeMovement()
    if meleeCancelTimer then meleeCancelTimer:Cancel() end
    meleeCancelTimer = C_Timer.NewTimer(MELEE_CANCEL_DELAY, function()
        Atlas:CancelCombatMove()
    end)

    if not target.exists then return end

    if target.distance < MELEE_RANGE then
        local px, py, pz = player.position()
        local x, y, z = target.position()
        local angle = vanguard.AnglesBetween(px, py, pz, x, y, z)
        if not player.facing(target, MELEE_FACING_TOLERANCE) then
            Atlas:FastTurn(angle, player.rotation)
        end
        if vanguard.mapID ~= STATIONARY_MAP_ID then
            Atlas:Strafe()
        end
    else
        Atlas:CancelStrafe()
        local x, y, z = target.position()
        bot.Nav:GoTo(x, y, z)
    end
end

-- Returns a point `dist` yards offset from the player along the given relative
-- angle (positive = left of facing, negative = right).
local function offsetFromPlayer(dist, relativeAngle)
    local px, py, pz = player.position()
    local angle = player.rotation + relativeAngle
    return px + dist * cos(angle), py + dist * sin(angle), pz
end

local function rightPosition(dist) return offsetFromPlayer(dist, -PI / 2) end
local function leftPosition(dist)  return offsetFromPlayer(dist,  PI / 2) end

-- A trace step is "walkable" when the slope between the two points stays
-- under WALKABLE_SLOPE_MAX_DEG.
local function isWalkable(x1, y1, z1, x2, y2, z2)
    local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
    local flatDist = sqrt(dx * dx + dy * dy)
    local slopeDeg = deg(atan2(dz, flatDist))
    return abs(slopeDeg) <= WALKABLE_SLOPE_MAX_DEG
end

-- Step a trace from the player to (lx, ly) at `pz`, returning false the
-- moment we hit an unwalkable slope or a cliff/edge.
local function laneIsTraversable(lx, ly, px, py, pz)
    local checkPoints = 5
    local dx, dy = (lx - px) / checkPoints, (ly - py) / checkPoints
    local prev_x, prev_y, prev_z = px, py, pz

    for i = 1, checkPoints do
        local mx, my = px + dx * i, py + dy * i
        local _, _, mgz = vanguard.GroundZ(mx, my, pz)
        local unwalkable = not isWalkable(prev_x, prev_y, prev_z, mx, my, mgz)
        local heightChange = (prev_z - mgz > 0) or abs(mgz - prev_z) > WALKABLE_HEIGHT_DELTA
        if unwalkable and heightChange then return false end
        prev_x, prev_y, prev_z = mx, my, mgz
    end
    return true
end

-- Bitfield: 0 = neither side, 1 = left only, 2 = right only, 3 = both sides
-- are safe to strafe into for `dist` yards.
function Atlas:CheckStrafe(dist)
    local px, py, pz = player.position()
    local lx, ly, lz = leftPosition(dist)
    local rx, ry, rz = rightPosition(dist)

    local left = vanguard.TraceLine(px, py, pz + 1, lx, ly, lz + 1, STRAFE_FLAGS) == 0
        and laneIsTraversable(lx, ly, px, py, pz)
    local right = vanguard.TraceLine(px, py, pz + 1, rx, ry, rz + 1, STRAFE_FLAGS) == 0
        and laneIsTraversable(rx, ry, px, py, pz)

    if left and right then return 3 end
    if right then return 2 end
    if left then return 1 end
    return 0
end

-- Generate evenly-spaced candidate points on a ring around the target that
-- still have clear line-of-sight to it.
local function getLoSPoints()
    local x, y, z = target.position()
    local radius = player.distanceToLiteral(target)
    local numPoints = floor(TAU * radius / LOS_POINT_SPACING)
    local points = {}

    for i = 1, numPoints do
        local angle = (i - 1) * (TAU / numPoints)
        local nx = x + radius * cos(angle)
        local ny = y + radius * sin(angle)

        local _, _, gz = vanguard.GroundZ(nx, ny, z)
        if vanguard.TraceLine(nx, ny, gz + 1, x, y, z + 1, STRAFE_FLAGS) == 0 then
            table.insert(points, { nx, ny, z })
        end
    end
    return points
end

local function getClosestLoSPoint()
    local points = getLoSPoints()
    if not points or #points == 0 then return nil end

    local best, bestDist = nil, huge
    for i = 1, #points do
        local p = points[i]
        local d = player.distanceToLiteral(p[1], p[2], p[3])
        if d < bestDist then
            bestDist = d
            best = p
        end
    end
    if not best then return nil end
    return best[1], best[2], best[3]
end

-- Keep target in line-of-sight by strafing perpendicular to the player's
-- facing toward the closest visible ring point; fall back to navigating
-- directly if no clear strafe lane exists.
function Atlas:MaintainLoS()
    if vanguard.mapID == STATIONARY_MAP_ID then return end

    if target.dist > LOS_MAX_DIST or target.timeInLos > LOS_RECENT_THRESHOLD then
        StrafeLeftStop()
        StrafeRightStop()
        return
    end

    if not target.exists then return end

    local x, y, z = target.position()
    local px, py, pz = player.position()
    local angle = vanguard.AnglesBetween(px, py, pz, x, y, z)
    if not player.facing(target, LOS_FACING_TOLERANCE) then
        Atlas:FastTurn(angle, player.rotation)
    end

    local tx, ty, tz = getClosestLoSPoint()
    if not (tx and ty and tz) then
        bot.Nav:GoTo(target)
        return
    end

    -- Cross product between player's facing and the target ring point gives
    -- a signed turn direction: > 0 means strafe left, < 0 means strafe right.
    local facingX, facingY = cos(player.rotation), sin(player.rotation)
    local toTargetX, toTargetY = tx - px, ty - py
    local cross = facingX * toTargetY - facingY * toTargetX

    if cross > 0 then
        if self:CheckStrafe(3) ~= 1 and self:CheckStrafe(2) ~= 3 then
            StrafeLeftStop()
            StrafeRightStop()
            bot.Nav:GoTo(target)
            return
        end
        StrafeRightStop()
        StrafeLeftStart()
    else
        if self:CheckStrafe(3) ~= 2 and self:CheckStrafe(2) ~= 3 then
            StrafeLeftStop()
            StrafeRightStop()
            bot.Nav:GoTo(target)
            return
        end
        StrafeLeftStop()
        StrafeRightStart()
    end
end

bot.Atlas = Atlas
