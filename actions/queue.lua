local unlocker, vanguard, bot = ...

-- Queue automation. Each PvP queue type ("Rated Arena", "Solo Shuffle",
-- "Skirmish", etc.) is described by a small spec table -- a join function,
-- a list of deserter debuffs that block joining, and an optional Enter /
-- Leave behavior. The shared handler skeleton (`Queued` / `deserter.Up`
-- guards followed by a deferred call) lives in `QueueHandler:New` so the
-- per-queue tables stay small and uniform.

local delays = bot.delays

-- Protected actions: these must be unlocked once at module load.
local AcceptProposal = vanguard.unlock("AcceptProposal")
local JoinShuffle    = vanguard.unlock("JoinRatedSoloShuffle")
local JoinArena      = vanguard.unlock("JoinArena")
local JoinSkirmish   = vanguard.unlock("JoinSkirmish")
local JoinBG         = vanguard.unlock("JoinBattlefield")

-- Only one deferred queue action may be in flight at a time. After firing,
-- the slot is held closed for an additional second to prevent double-clicks.
local DEFER_COOLDOWN = 1

local function acceptBattlefieldPort(expectedQueueType)
    local _, _, _, _, _, queueType = GetBattlefieldStatus(1)
    if expectedQueueType and queueType ~= expectedQueueType then return end
    vanguard.call("AcceptBattlefieldPort", 1, true)
end

local function leaveBattlefield()
    if not (PVPMatchResults and PVPMatchResults:IsShown()) then return end
    local leaveButton = PVPMatchResults.buttonContainer.leaveButton
    if leaveButton then leaveButton:Click() end
end

-- Auto-accept role checks fired by group finder / rated queues.
local function acceptRoleCheck(button)
    if not bot.enabled then return end
    button:Click()
end

LFGInvitePopupAcceptButton:HookScript("OnShow", acceptRoleCheck)
LFGListInviteDialog.AcceptButton:HookScript("OnShow", acceptRoleCheck)
LFDRoleCheckPopupAcceptButton:HookScript("OnShow", acceptRoleCheck)
LFGListApplicationDialog.SignUpButton:HookScript("OnShow", acceptRoleCheck)

-- One outstanding deferred action at a time.
local pendingTimer
local function defer(action, delay, ...)
    if pendingTimer then return end

    local args = { ... }
    pendingTimer = C_Timer.NewTimer(delay or delays.long.now, function()
        action(unpack(args))
        C_Timer.After(DEFER_COOLDOWN, function() pendingTimer = nil end)
    end)
end

local function alreadyInQueue(self)
    if GetBattlefieldStatus(1) ~= "none" then return true end
    if QueueStatusButton:IsShown() then
        vanguard.alert("[Vanguard Bot]: Leave current queue first to queue for " .. self.name .. ".")
        return true
    end
    return false
end

-- The deserter check is intentionally a stub today; the original codebase
-- never wired up the specific debuff IDs per instance type, so we leave
-- the slot in place but always allow queueing.
local function deserterUp(_self) return false end

-- Default to a DPS-only role profile if no roles are currently selected.
local function setRoles()
    local tankRole, healRole, dpsRole = GetPVPRoles()
    if not (tankRole or healRole or dpsRole) then
        SetPVPRoles(false, false, true)
    end
end

local QueueHandler = {}
QueueHandler.__index = QueueHandler

function QueueHandler:New(spec)
    local handler = setmetatable({
        name     = spec.name,
        deserter = { Up = deserterUp },
        Queued   = alreadyInQueue,
        SetRoles = setRoles,
        Join     = spec.Join,
        Enter    = spec.Enter,
        Leave    = spec.Leave,
    }, QueueHandler)

    return setmetatable(handler, { __index = QueueHandler, __call = QueueHandler.__call })
end

-- Standard guarded-join: bail if already queued or under deserter.
function QueueHandler:_canJoin()
    if self:Queued() then return false end
    if self.deserter:Up() then return false end
    return true
end

-- Dispatches to Leave / Enter / Join based on current PvP state.
function QueueHandler:__call()
    if vanguard.instanceType2 ~= "none" then
        if self.Leave then return self:Leave() end
        return
    end

    if GetBattlefieldStatus(1) == "confirm" then
        if self.Enter then return self:Enter() end
    end

    self:SetRoles()
    if self.Join then return self:Join() end
end

local Handlers = {
    RandomBG = QueueHandler:New({
        name = "Random BGs",
        Join = function(self)
            if not self:_canJoin() then return end
            defer(JoinBG, delays.short.now, 32)
        end,
    }),
    CompStomp = QueueHandler:New({
        name = "Comp Stomp",
        Join = function(self)
            if not self:_canJoin() then return end
            defer(C_PvP.JoinBrawl, delays.short.now)
        end,
    }),
    RatedArena = QueueHandler:New({
        name = "Rated Arena",
        Join = function(self)
            if not self:_canJoin() then return end
            defer(JoinArena, 1, delays.short.now)
        end,
        Enter = function(self)
            if not self:_canJoin() then return end
            defer(acceptBattlefieldPort, delays.short.now)
        end,
        Leave = function()
            defer(leaveBattlefield, delays.medium.now)
        end,
    }),
    SoloShuffle = QueueHandler:New({
        name = "Solo Shuffle",
        Join = function(self)
            if not self:_canJoin() then return end
            defer(JoinShuffle, delays.short.now)
        end,
        Enter = function()
            defer(acceptBattlefieldPort, delays.long.now, "RATEDSHUFFLE")
        end,
        Leave = function()
            defer(leaveBattlefield, delays.short.now)
        end,
    }),
    Skirmish = QueueHandler:New({
        -- Craven (158263) is the only deserter relevant to skirmishes.
        name = "Skirmish",
        Join = function(self)
            if not self:_canJoin() then return end
            defer(JoinSkirmish, delays.short.now, 4)
        end,
        Enter = function()
            defer(acceptBattlefieldPort, delays.long.now, "ARENASKIRMISH")
        end,
        Leave = function()
            defer(leaveBattlefield, delays.medium.now)
        end,
    }),
}

function bot:Queue(instanceType)
    assert(instanceType and Handlers[instanceType], "Invalid instance type in bot:Queue")
    Handlers[instanceType]()
end
