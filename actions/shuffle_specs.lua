local unlocker, vanguard, bot = ...

local player, target = vanguard.player, vanguard.target
local Shuffle = bot.Shuffle
local delays = bot.delays

-- shuffle_specs: class-specific behaviors. `Shuffle:Run` (in shuffle_combat)
-- dispatches into the method named after `player.class2` -- so adding a
-- new class entry here is the only step required to extend coverage.

local MAGE_NOVA_SPELL    = 122
local MAGE_SHIMMER_SPELL = 212653
local MAGE_PARRY_BUFF    = 342246
local MAGE_HP_PANIC_THRESHOLD = 40
local MAGE_MELEE_DETECT_RANGE = 6.5

local PRIEST_FORT_BUFF = 21562
local PRIEST_FORT_BUFFER = 2     -- seconds between rebuff attempts (on top of delays.long.now)

local MONK_ROLL_SPELL = 109132
local MONK_ROLL_FACING_ANGLE = 35
local MONK_ROLL_FACING_DURATION = 0.3

function Shuffle:MAGE()
    -- Defensive blink/nova when a melee plant themselves on the mage. Nova
    -- has higher priority since it costs less; shimmer is reserved for the
    -- escape if nova fails or doesn't apply.
    local meleeOnMe = vanguard.enemies
        .within(MAGE_MELEE_DETECT_RANGE)
        .filter(function(e) return e.melee and e.target.isUnit(player) end)

    vanguard.alert("Currently " .. #meleeOnMe .. " melee on me")

    if #meleeOnMe == 0 then return end

    local nova    = bot:GetSpellObjectByID(MAGE_NOVA_SPELL)
    local shimmer = bot:GetSpellObjectByID(MAGE_SHIMMER_SPELL)

    meleeOnMe.loop(function(enemy)
        if enemy.immuneSlows or enemy.immuneMagicEffects or enemy.cc or enemy.rooted then return end
        if nova:Cast() then
            vanguard.alert("Nova (Melee on me)", nova.id)
        end
    end)

    if nova.queued then return end

    if shimmer.known and not shimmer.queued then
        local panic = shimmer.charges >= 2
            or player.buff(MAGE_PARRY_BUFF)
            or player.hp < MAGE_HP_PANIC_THRESHOLD
        if panic and shimmer:Cast() then
            vanguard.alert("Shimmer (Kite Melee)", shimmer.id)
        end
    end
end

-- Priest: keep Power Word: Fortitude up. Debounced so multiple Run() ticks
-- in the same prep window don't all try to recast.
local lastFortAttempt = 0
function Shuffle:PRIEST()
    local fort = bot:GetSpellObjectByID(PRIEST_FORT_BUFF)
    if player.buff(fort.id) then return end

    local now = GetTime()
    if now - lastFortAttempt <= PRIEST_FORT_BUFFER + delays.long.now then return end

    if fort:CastAlert() then
        lastFortAttempt = now
    end
end

function Shuffle:MONK()
    if not (target.enemy and target.los) then return end
    if not player.movingToward(target, { angle = MONK_ROLL_FACING_ANGLE, duration = MONK_ROLL_FACING_DURATION }) then
        return
    end

    local roll = bot:GetSpellObjectByID(MONK_ROLL_SPELL)
    if roll:Cast() then
        vanguard.alert("Roll (Gapclose)", roll.id)
    end
end
