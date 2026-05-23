local unlocker, vanguard, bot = ...

local player, target = vanguard.player, vanguard.target
local Atlas = bot.Atlas

-- shuffle_combat: the Shuffle module's top-level orchestration.
--
-- Creates `bot.Shuffle` (extended by shuffle_movement, shuffle_scoring, and
-- shuffle_specs). The per-frame entry point is `Shuffle:Run`, which dispatches
-- to a role handler (Melee / Ranged / Healer) after running shared logic
-- (trinket-on-CC, burst windows, spec-specific behavior).

local Shuffle = {}

local FACING_TOLERANCE          = 6
local LOS_BURST_TRIGGER_SECONDS = 2.5
local BURST_WINDOW_SECONDS      = 2
local HEALER_TALENT_MELEE       = 388023   -- Mistweaver Fistweaver talent (heal via melee damage)

local FOCUS_BUFFS_HEALER_RANGE = {
    PRIEST = true,
    EVOKER = true,
}

local TRINKET_CC_GRACE   = 2     -- seconds before re-arming after the prior trinket window
local TRINKET_CCR_FLOOR  = 1.75  -- only consider trinketing while remaining CC >= this many seconds

local FRIEND_HP_BIG_DAMAGE_THRESHOLD = 90
local FRIEND_HP_LOW_THRESHOLD        = 30
local FRIEND_HP_MEDIUM_THRESHOLD     = 50
local FRIEND_HP_HIGH_THRESHOLD       = 80
local SELF_HP_TRINKET_THRESHOLD      = 40
local TARGET_HP_TRINKET_THRESHOLD    = 60
local DISCIPLINE_LOS_HP_PENALTY      = 50

local delays = bot.delays

-- Auto-trinket logic deferred behind a random delay window so use timing
-- doesn't look mechanical. Each call evaluates whether we *should* trinket;
-- the actual cast fires once the delay window elapses while we're still in CC.
local wasInCC
local function deferredTrinket()
    if player.ccr <= TRINKET_CCR_FLOOR then return end

    local delay = delays.trinket.now
    local now = GetTime()

    if not wasInCC or now - wasInCC > delay + TRINKET_CC_GRACE then
        wasInCC = vanguard.time
    elseif now - wasInCC > delay then
        vanguard.SafeTrinket()
        wasInCC = nil
    end
end

-- Healer trinket policy: weighted by the lowest friend's HP and how many
-- enemies are actively bursting. Non-healers trinket on their own CDs,
-- their own low HP, or a near-execute target.
function Shuffle:UseTrinket()
    local isHealer = player.role == "healer"

    if isHealer then
        local enemyCDs = 0
        vanguard.enemies.loop(function(enemy)
            if enemy.cds and not enemy.cc then enemyCDs = enemyCDs + 1 end
        end)

        local lowestFriend, lowestHP = nil, math.huge
        vanguard.group.loop(function(friend)
            if friend.hp < lowestHP then
                lowestFriend, lowestHP = friend, friend.hp
            end
        end)

        if not lowestFriend then return end

        if lowestHP < FRIEND_HP_LOW_THRESHOLD
            or (lowestHP < FRIEND_HP_MEDIUM_THRESHOLD and enemyCDs > 0)
            or (lowestHP < FRIEND_HP_HIGH_THRESHOLD and enemyCDs > 1) then
            deferredTrinket()
        end
    else
        if player.cds then deferredTrinket() end
        if player.hp < SELF_HP_TRINKET_THRESHOLD then deferredTrinket() end
        if target.exists and target.hp < TARGET_HP_TRINKET_THRESHOLD then deferredTrinket() end
    end
end

-- Snap-turn to face the current target when standing still but not yet facing
-- within tolerance. Used by both Healer and Ranged role flows.
local function faceTargetIfStationary()
    if not (target.enemy and not player.moving and not player.facing(target, FACING_TOLERANCE)) then
        return
    end
    local px, py, pz = player.position()
    local x, y, z = target.position()
    Atlas:SmoothTurn(vanguard.anglesBetween(px, py, pz, x, y, z), player.rotation)
end

-- Healer role: prefer keeping a low-HP friend targeted, but for damage-capable
-- healer specs swap onto an enemy when the friendly team is healthy.
function Shuffle:Healer()
    if self:IsWaiting() then return end

    local bestFriend, bestFriendHP = nil, math.huge
    vanguard.group.loop(function(friend)
        if friend.hp < bestFriendHP then
            bestFriend, bestFriendHP = friend, friend.hp
        end
    end)

    local damageCapable = FOCUS_BUFFS_HEALER_RANGE[player.class2]
    local disciplineLosPenalty = vanguard.bin(player.spec == "Discipline" and (not bestFriend or bestFriend.los)) * DISCIPLINE_LOS_HP_PENALTY
    local groupHealthyThreshold = FRIEND_HP_BIG_DAMAGE_THRESHOLD - disciplineLosPenalty

    if damageCapable and bestFriendHP > groupHealthyThreshold then
        local bestEnemy, bestEnemyHP = nil, math.huge
        vanguard.enemies.loop(function(enemy)
            if enemy.los and enemy.hp < bestEnemyHP then
                bestEnemy, bestEnemyHP = enemy, enemy.hp
            end
        end)
        if bestEnemy and not bestEnemy.isUnit(target) then
            bestEnemy.setTarget()
        elseif not bestEnemy and bestFriend and not bestFriend.isUnit(target) then
            bestFriend.setTarget()
        end
    elseif bestFriend and not bestFriend.isUnit(target) then
        bestFriend.setTarget()
    end

    self:MoveToTarget("healer")
    faceTargetIfStationary()
end

function Shuffle:Melee()
    if self:IsWaiting() then return end

    self:DropTarget(target)
    self:SelectBestEnemy("melee")
    self:MoveToTarget("melee")
end

function Shuffle:Ranged()
    if self:IsWaiting() then return end

    self:DropTarget(target)
    self:SelectBestEnemy("ranged")
    Atlas:MaintainLoS()
    self:MoveToTarget("ranged")
    faceTargetIfStationary()
end

-- Per-frame entry point. Order matters: trinket evaluation happens before
-- the hasControl gate so we can still queue trinket use while CC'd.
function Shuffle:Run()
    self:UseTrinket()
    if not vanguard.hasControl then return end

    if target.exists and target.timeInLoS > LOS_BURST_TRIGGER_SECONDS then
        vanguard.burst = GetTime() + BURST_WINDOW_SECONDS
    end

    -- Spec-specific behavior (defined in shuffle_specs.lua) is applied
    -- before role dispatch so things like Mage's defensive blink can
    -- preempt the standard ranged flow if needed.
    if self[player.class2] then
        self[player.class2](self)
    end

    if player.role == "healer" then
        if player.hasTalent(HEALER_TALENT_MELEE) then
            self:Melee()
        else
            self:Healer()
        end
    elseif player.role == "melee" then
        self:Melee()
    elseif player.role == "ranged" then
        self:Ranged()
    end
end

bot.Shuffle = Shuffle
