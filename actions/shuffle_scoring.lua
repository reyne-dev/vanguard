local unlocker, vanguard, bot = ...

local player, target = vanguard.player, vanguard.target
local config = bot.config
local Shuffle = bot.Shuffle

-- shuffle_scoring: target evaluation and selection.
--
-- For each enemy we compute a weighted score from threat / vulnerability
-- inputs (attackers on them, their HP, whether they're CC'd, etc.) and
-- pick the highest. Switching off the current target requires a positive
-- score delta to prevent rapid target-flipping every frame.

local bin = vanguard.bin

local RANGE_BY_ROLE  = { melee = 6, ranged = 37 }
local SWAP_THRESHOLD = 20    -- how much the new best must beat current by
local SWAP_COOLDOWN  = 2     -- min seconds between voluntary swaps
local FORCE_INTERVAL = 5     -- re-assert target every N seconds even if unchanged

-- Per-condition weights used to build an enemy's score. Tuning these
-- changes how aggressively the bot kill-swaps onto vulnerable targets.
local WEIGHTS = {
    BASE                  = 1,
    STUNNED               = 5,
    ATTACKER              = 17.5,
    ATTACKER_WITH_CDS     = 27.5,
    HP_PENALTY_PER_PCT    = 0.5,   -- score = ... + (100 - hp) * 0.5
    IN_RANGE_AND_LOS      = 5,
    FISTWEAVER_DIST_FALL  = 0.5,   -- score = ... + (30 - distance) * 0.5
    FISTWEAVER_IN_RANGE   = 40,
    LOS_OF_ENEMY_HEALER   = 4,
    LOWEST_MAX_HP         = 1,
    HEAVY_BCC_PENALTY     = 15,
}

local FISTWEAVER_RANGE_TUNING = { max = 30, threshold = 8 }
local LOS_BUFFER_FACTOR = 2     -- multiplier on vanguard.buffer for LoS prediction lookahead

-- Spec lists used to skip enemies that are immune to our damage type.
local MAGIC_DPS = {
    "Shadow", "Balance", "Elemental", "Demonology", "Destruction", "Affliction",
    "Frost", "Arcane", "Fire", "Devastation",
}
local PHYSICAL_DPS = {
    "Arms", "Fury", "Outlaw", "Subtlety", "Assassination", "Retribution",
    "Windwalker", "Mistweaver", "Feral", "Beast Mastery", "Marksmanship",
    "Survival", "Unholy", "Frost", "Havoc", "Enhancement",
}

-- Per-frame scoreboard. Reused (`wipe`) rather than reallocated to avoid
-- churning the GC during combat.
local playerScores = {}

function Shuffle:InvalidEnemy(enemy)
    return (enemy.immunePhysicalDamage and tContains(PHYSICAL_DPS, player.spec))
        or (enemy.immuneMagicDamage and tContains(MAGIC_DPS, player.spec))
        or enemy.dead
end

function Shuffle:DropTarget(enemy)
    return self:InvalidEnemy(enemy) and vanguard.call("ClearTarget")
end

local function scoreEnemy(enemy, role, isFistweaver)
    local maxRange = RANGE_BY_ROLE[role]
    local enemyHealer = vanguard.enemyHealer
    local count, _, _, cds = enemy.v2attackers()
    local unitIsTarget = enemy.isUnit(target)

    -- Don't count the player themselves twice when scoring.
    count = count - bin(unitIsTarget)
    cds = cds - bin(unitIsTarget and player.cds)

    local score = WEIGHTS.BASE
        + bin(enemy.stunned) * WEIGHTS.STUNNED
        + count * WEIGHTS.ATTACKER
        + cds * WEIGHTS.ATTACKER_WITH_CDS
        + (100 - enemy.hp) * WEIGHTS.HP_PENALTY_PER_PCT
        + bin(enemy.distance < maxRange and enemy.predictLoS(vanguard.buffer)) * WEIGHTS.IN_RANGE_AND_LOS

    if isFistweaver then
        score = score + (FISTWEAVER_RANGE_TUNING.max - enemy.distance) * WEIGHTS.FISTWEAVER_DIST_FALL
        score = score + bin(enemy.distance < FISTWEAVER_RANGE_TUNING.threshold) * WEIGHTS.FISTWEAVER_IN_RANGE
    end

    score = score + bin(not enemy.predictLoS(LOS_BUFFER_FACTOR, enemyHealer)) * WEIGHTS.LOS_OF_ENEMY_HEALER
    score = score - bin(enemy.bcc and enemy.bccr > 2.5) * WEIGHTS.HEAVY_BCC_PENALTY

    return score
end

local targetSwapTimer = 0

function Shuffle:SelectBestEnemy(role)
    wipe(playerScores)

    local now = vanguard.time
    local isHealer = player.role == "healer"
    local isFistweaver = isHealer and role == "melee"
    local enemyHealer = vanguard.enemyHealer

    local highestScore = 0
    local bestEnemy = nil
    local lowestMaxHP = math.huge

    vanguard.enemies.loop(function(enemy)
        if self:InvalidEnemy(enemy) then return end
        if enemy.isUnit(enemyHealer) and config.mongoMode then return end

        local score = scoreEnemy(enemy, role, isFistweaver)
        score = score + bin(enemy.healthMax <= lowestMaxHP) * WEIGHTS.LOWEST_MAX_HP

        if enemy.healthMax < lowestMaxHP then
            lowestMaxHP = enemy.healthMax
        end

        if score > highestScore then
            highestScore = score
            bestEnemy = enemy
        end

        playerScores[enemy.pointer] = { score = score }
    end)

    -- Decide whether to actually swap to `bestEnemy` or stay on the current
    -- target. Swap rules:
    --   * Always swap if we have no target.
    --   * Swap if the new score beats the current by SWAP_THRESHOLD and
    --     we haven't just swapped (debounce: SWAP_COOLDOWN).
    --   * Re-issue the swap every FORCE_INTERVAL while target exists, to
    --     correct for the framework occasionally losing the target.
    if bestEnemy then
        local currentScore = 0
        if target.enemy and playerScores[target.pointer] then
            currentScore = playerScores[target.pointer].score
        end

        local timeSinceSwap = now - targetSwapTimer
        if highestScore - currentScore > SWAP_THRESHOLD and timeSinceSwap > SWAP_COOLDOWN then
            bestEnemy.setTarget()
            targetSwapTimer = now
        elseif target.exists and timeSinceSwap > FORCE_INTERVAL then
            bestEnemy.setTarget()
            targetSwapTimer = now
        elseif not target.exists then
            bestEnemy.setTarget()
        end
        return
    end

    -- No viable enemy: piggyback on whichever friend has an enemy targeted.
    if not target.exists then
        vanguard.group.loop(function(friend)
            if friend.target.exists and friend.target.enemy then
                friend.target.setTarget()
            end
        end)
    end
end
