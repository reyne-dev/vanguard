local unlocker, vanguard, bot = ...

local player, target = vanguard.player, vanguard.target
local Atlas = bot.Atlas
local Shuffle = bot.Shuffle
local delays = bot.delays

-- shuffle_movement: prep-phase behavior, mounting, idle fidgeting, and
-- target-following. Attaches `IsWaiting` and `MoveToTarget` to `bot.Shuffle`.

local RANGED_REACH = 37   -- mirrors COMBAT_RANGE.ranged in shuffle_scoring

local MOUNT_CAST_DEBOUNCE   = 0.5    -- avoid spamming SummonByID while a mount cast is still resolving
local MOUNT_WINDOW_PADDING  = 5      -- arm mounting this many seconds inside the prep window (plus jitter)
local MIN_PREP_FOR_IDLE     = 5      -- prep remaining must exceed this before running idle paths
local MIN_TIME_ON_MAP_IDLE  = 8.5    -- ignore the first few seconds in case data is still settling
local IDLE_PATH_TIME_BUFFER = 4      -- only pick an idle path that ends with this much prep time to spare
local IDLE_PATH_GAP_MIN     = 10
local IDLE_PATH_GAP_MAX     = 30
local IDLE_PATH_DURATION_OVERHEAD = 0.125   -- 1/8 — small post-path settle time

-- Mount-id lookup is expensive, so the result is memoized once the
-- collection has loaded. Returns nil until then, which keeps the call site
-- gracefully no-op'd.
local cachedMountId
local function getMountId()
    if cachedMountId then return cachedMountId end

    C_MountJournal.SetCollectedFilterSetting(1, true)
    C_MountJournal.SetCollectedFilterSetting(2, false)
    C_MountJournal.SetCollectedFilterSetting(3, false)

    local numMounts = math.min(C_MountJournal.GetNumDisplayedMounts(), 10)
    for i = 1, numMounts do
        local _name, _spellId, _, _, _isUsable, _, _, _faction, _, _hidden, _collected, id, isDragonriding =
            C_MountJournal.GetDisplayedMountInfo(i)
        if not isDragonriding then
            cachedMountId = id
            return id
        end
    end
end

-- Pre-match prep-window behavior. Returns true while the player should not
-- be running combat logic -- the bot mounts up, then plays a canned idle
-- path until the gates open.
local mountTime = 0
local lastPathCheck = 0
local lastPathIndex

function Shuffle:IsWaiting()
    if not vanguard.prep then return false end

    -- Mount up about 5 seconds + some jitter inside the prep window, but
    -- not while stealthed or already mid-cast.
    local mountWindowStart = MOUNT_WINDOW_PADDING + delays.long.now * 3
    if not player.mounted
        and vanguard.prepRemains > 0
        and vanguard.prepRemains < mountWindowStart
        and not player.stealthed then

        if player.casting then
            mountTime = vanguard.time
        elseif vanguard.time - mountTime >= MOUNT_CAST_DEBOUNCE then
            local mountId = getMountId()
            if mountId then C_MountJournal.SummonByID(mountId) end
        end
    end

    -- After mounting, play an idle path so the character doesn't stand
    -- conspicuously still in the staging area.
    local now = GetTime()
    if vanguard.prepRemains > MIN_PREP_FOR_IDLE
        and now - lastPathCheck > delays.long.now
        and bot:TimeOnCurrentMap() > MIN_TIME_ON_MAP_IDLE
        and GetNumGroupMembers() > 1
        and not player.casting then

        lastPathCheck = now

        local path, _, idx = bot.Pather:GetRandomIdlePath()
        if path then
            local duration = path:GetDuration()
            if duration < vanguard.prepRemains - IDLE_PATH_TIME_BUFFER and lastPathIndex ~= idx then
                path:Follow()
                lastPathCheck = now + duration + duration * IDLE_PATH_DURATION_OVERHEAD
                    + math.random(IDLE_PATH_GAP_MIN, IDLE_PATH_GAP_MAX)
                lastPathIndex = idx
            end
        end
    end

    return true
end

-- Drive the player toward a valid target. The `kind` argument switches
-- between melee and ranged approach behavior; healer flow uses the same
-- ranged movement profile.
function Shuffle:MoveToTarget(kind)
    if not target.exists then return end

    if kind == "melee" then
        if target.enemy then
            if target.meleeRange and player.mounted then
                Dismount()
            end
            Atlas:MeleeMovement()
        end
        return
    end

    -- "ranged" or "healer"
    if target.enemy or player.role == "healer" then
        if target.dist > RANGED_REACH then
            bot.Nav:GoTo(target)
        elseif player.mounted then
            Dismount()
        end
    end
end
