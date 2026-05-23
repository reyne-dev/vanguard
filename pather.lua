local unlocker, vanguard, bot = ...
local player = vanguard.player
local pi2 = math.pi * 2

-- Pather: replays a pre-recorded sequence of movement-function inputs and
-- rotations so the bot can perform canned "idle" routines (strafing,
-- turning, etc.) between matches and look like a human player. The replays
-- abort cleanly the moment the player provides their own input.

local _env = getfenv(1)

local FACE_REASON = "pather"
local DEFER_FRAME_FACTOR = 0.5  -- only defer to a timer if next step is more than 0.5 frame-times away

local Pather = {}
Pather.__index = Pather

-- `following[path] = true` while a replay is in flight; the hook listeners
-- set it to `false` to request an abort.
local following = {}

function Pather:New(source)
    local path = source or {}
    setmetatable(path, Pather)
    return path
end

local MovementFunctions = {
    "MoveForwardStart",
    "MoveForwardStop",
    "MoveBackwardStart",
    "MoveBackwardStop",
    "TurnLeftStart",
    "TurnLeftStop",
    "TurnRightStart",
    "TurnRightStop",
    "JumpOrAscendStart",
    "StrafeLeftStart",
    "StrafeRightStart",
    "StrafeLeftStop",
    "StrafeRightStop",
}

local function abortActiveReplays()
    local wasFollowing = false
    for path, state in pairs(following) do
        if state == true then
            wasFollowing = true
            following[path] = false
        end
    end
    return wasFollowing
end

local function stopAllMovementExcept(triggeredFunc)
    -- Stop every movement direction other than the one the player just
    -- pressed, so manual input cleanly takes over.
    local startSuffixStripped = triggeredFunc and triggeredFunc:gsub("Start", "")
    for _, stopFunc in ipairs(MovementFunctions) do
        if stopFunc:match("Stop") and (not startSuffixStripped or not stopFunc:match(startSuffixStripped)) then
            _env[stopFunc]()
        end
    end
end

-- Replays a recorded path step-by-step. Each step is either a movement
-- function call (MoveForwardStart / StrafeLeftStop / etc.) or a rotation
-- value the player should face. Rotations are offset by rotationOffset so
-- the path replays relative to the player's current facing instead of the
-- facing captured when the path was recorded.
local function sequentialStep(path, step, rotationOffset)
    if rotationOffset == nil then
        local firstRotationStep
        for _, v in ipairs(path) do
            if v.rotation then
                firstRotationStep = v
                break
            end
        end

        if firstRotationStep then
            rotationOffset = vanguard.angleDist(player.rotation, firstRotationStep.rotation)
        else
            rotationOffset = false
        end
    end

    if following[path] == false then
        following[path] = nil
        return
    end
    following[path] = true

    step = step or 1
    local current = path[step]
    local func, rotation, ct = current.func, current.rotation, current.time

    if not func and not rotation then
        following[path] = nil
        return
    end

    if func then
        _env[func]()
    elseif rotation and rotationOffset then
        player.face((rotation + rotationOffset) % pi2, FACE_REASON)
    end

    if step + 1 > #path then
        vanguard.StopMoving()
        following[path] = nil
        return
    end

    local diff = path[step + 1].time - ct
    if diff > DEFER_FRAME_FACTOR / GetFramerate() then
        C_Timer.After(diff, function()
            sequentialStep(path, step + 1, rotationOffset)
        end)
    else
        sequentialStep(path, step + 1, rotationOffset)
    end
end

function Pather:Follow()
    if #self == 0 then return end
    if following[self] then return end
    sequentialStep(self)
end

function Pather:GetDuration()
    return self[#self].time - self[1].time
end

-- Hook every movement function so a player keypress halts any in-flight
-- replay. The `arg == nil` check distinguishes a real player input from
-- our own replay's `_env[func]()` calls (which pass a sentinel arg).
for _, hookedFunc in ipairs(MovementFunctions) do
    hooksecurefunc(hookedFunc, function(arg)
        if arg then return end
        if abortActiveReplays() then
            stopAllMovementExcept(hookedFunc)
        end
    end)
end

-- A right-click or active spell cast also cancels in-flight replays so the
-- player's own intent always takes priority.
vanguard.onUpdate(function()
    if not (IsMouseButtonDown("RightButton") or player.casting) then return end
    if abortActiveReplays() then
        stopAllMovementExcept(nil)
    end
end)

-- Returns a random idle path appropriate to the player's mounted state.
-- `Pather.idles` is populated by _data/idle_paths.lua at load time.
function Pather:GetRandomIdlePath()
    local key = player.mounted and "mounted" or "unmounted"
    local category = Pather.idles and Pather.idles[key]
    if not category or #category == 0 then return end

    local idx = math.random(1, #category)
    return category[idx], key, idx
end

bot.Pather = Pather
