local unlocker, vanguard, bot = ...

local type, ipairs = type, ipairs
local player = vanguard.player

-- core: top-level wiring. Owns UI bootstrap and the per-frame main loop
-- that dispatches into the action modules (Shuffle, Repair, Queue). Every
-- other file in the addon attaches its own state to the `bot` table that
-- core builds here.

local ui, config = vanguard.UI:New("shufflez", {
    title = "shufflebot",
    show = false,
})
bot.ui, bot.config = ui, config

if type(config.mode) ~= "string" then
    config.mode = "Shuffle"
end
if config.enabled and not vanguard.enabled then
    vanguard.enabled = true
end

local statusFrame = ui:StatusFrame({
    colors = {
        background = { 0, 0, 0, 0 },
        enabled    = { 200, 200, 255, 1 },
    },
    maxWidth = 450,
})

local NEXT_MODE = {
    Shuffle  = "Skirmish",
    Skirmish = "Arena",
    Arena    = "Shuffle",
}

local MODE_SPELL_ICONS = {
    Shuffle  = 363905,
    Skirmish = 186401,
    Arena    = 272950,
}

-- Status-frame buttons are table-driven so adding a toggle is one entry
-- instead of another `statusFrame:Button` block. The framework auto-toggles
-- `config[spec.var]` on click; an explicit `onClick` adds custom behavior
-- on top, and `disableValueToggle` opts out of the automatic flip.
local buttonSpecs = {
    {
        spellId = 272950,
        var     = "enabled",
        onClick = function()
            if config.enabled then vanguard.enabled = true end
        end,
    },
    {
        spellId            = function() return MODE_SPELL_ICONS[config.mode] or 17 end,
        var                = "mode",
        disableValueToggle = true,
        onClick            = function()
            config.mode = NEXT_MODE[config.mode] or "Shuffle"
        end,
    },
    { spellId = 381279, var = "autoReply" },
    { spellId = 148999, var = "mongoMode" },
}

for _, spec in ipairs(buttonSpecs) do
    spec.size = 24
    statusFrame:Button(spec)
end

bot.delays = {
    short   = vanguard.delay(0.1, 0.5),
    medium  = vanguard.delay(0.5, 1.5),
    long    = vanguard.delay(1.5, 3.5),
    trinket = vanguard.delay(0.25, 0.55),
}

-- ── Main loop ─────────────────────────────────────────────────────────────
-- Per-frame dispatch: in arena -> Shuffle; out of arena -> Repair; then
-- Queue picks up the matchmaking state in either case.

local lastMapJoined = 0
local lastMap

function bot:TimeOnCurrentMap()
    return GetTime() - lastMapJoined
end

vanguard.onUpdate(function()
    if lastMap ~= vanguard.mapID then
        lastMap = vanguard.mapID
        lastMapJoined = GetTime()
    end

    if not config.enabled then return end

    if not player.dead then
        if vanguard.arena then
            bot.Shuffle:Run()
        elseif bot.Repair:Run() then
            return
        end
    end

    if config.mode == "Skirmish" then
        bot:Queue("Skirmish")
    elseif config.mode == "Shuffle" then
        bot:Queue("SoloShuffle")
    elseif config.mode == "Arena" then
        bot:Queue("RatedArena")
    end
end)

local spellCache = {}
function bot:GetSpellObjectByID(id)
    local cached = spellCache[id]
    if cached then return cached end

    cached = vanguard.Spell(id)
    spellCache[id] = cached
    return cached
end

vanguard.AntiAFK(true)

if vanguard.DevMode then
    _G.sb = bot
end

vanguard.ShuffleBot = bot
