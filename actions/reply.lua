local unlocker, vanguard, bot = ...

local player = vanguard.player
local config = bot.config

-- Auto-reply system. When the player receives a whisper, the bot queues a
-- canned response and dispatches it after a random delay (and only when the
-- player is not in combat or freshly leaving combat). Repeats from the same
-- sender within RECENT_REPLY_COOLDOWN are dropped.

local RECENT_REPLY_COOLDOWN = 1800   -- 30 minutes
local REPLY_DELAY_MIN       = 7
local REPLY_DELAY_MAX       = 13

local REPLIES = {
    "\228\184\141\228\188\154\232\175\180\232\139\177\230\150\135\239\188\140\229\175\185\228\184\141\232\181\183",
    "\230\136\145\228\184\141\228\188\154\232\174\178\232\139\177\232\175\173\239\188\140\230\138\177\230\173\137",
    "\228\184\141\230\135\130\232\139\177\232\175\173\239\188\140\229\175\185\228\184\141\232\181\183",
    "\230\136\145\228\184\141\228\188\154\232\175\180\232\139\177\232\175\173\239\188\140\229\190\136\230\138\177\230\173\137",
    "\232\139\177\232\175\173\228\184\141\230\152\175\230\136\145\231\154\132\229\188\186\233\161\185\239\188\140\229\175\185\228\184\141\232\181\183",
    "\230\136\145\229\175\185\232\139\177\232\175\173\228\184\141\231\134\159\239\188\140\229\190\136\230\138\177\230\173\137",
    "\230\136\145\228\184\141\228\188\154\232\174\178\232\139\177\232\175\173\239\188\140\230\138\177\230\173\137\228\184\186\228\185\139",
    "\232\139\177\232\175\173\228\184\141\229\164\170\230\135\130\239\188\140\229\175\185\228\184\141\232\181\183",
    "\230\136\145\228\184\141\231\178\190\233\128\154\232\139\177\232\175\173\239\188\140\229\190\136\230\138\177\230\173\137",
    "\228\184\141\229\164\170\228\188\154\232\175\180\232\139\177\232\175\173\239\188\140\229\175\185\228\184\141\232\181\183",
}

local Reply = {}

local recentReplies = {}
local queuedMessages = {}
local combatEndTime = 0

local function pickReply()
    return REPLIES[math.random(1, #REPLIES)]
end

-- Flush any queued whispers whose dwell time exceeds a random delay window.
-- We also gate on combatEndTime to avoid replying while the player is still
-- fighting -- looks suspiciously bot-like otherwise.
function Reply:ClearQueue()
    if player.combat then return end

    local delay = math.random(REPLY_DELAY_MIN, REPLY_DELAY_MAX)
    local now = vanguard.time

    for sender, queuedAt in pairs(queuedMessages) do
        if (now - queuedAt > delay) and (now - combatEndTime > delay) then
            SendChatMessage(pickReply(), "WHISPER", nil, sender)
            queuedMessages[sender] = nil
        end
    end
end

function Reply:AddToQueue(playerName, time)
    if not queuedMessages[playerName] then
        queuedMessages[playerName] = time
    end
end

local function onWhisper(_event, _text, playerName)
    if not config.autoReply then return end

    local now = vanguard.time
    local lastReplied = recentReplies[playerName]
    if lastReplied and now - lastReplied <= RECENT_REPLY_COOLDOWN then return end

    Reply:AddToQueue(playerName, now)
    recentReplies[playerName] = now
end

local frame = CreateFrame("FRAME", "ReplyFrame")
frame:RegisterEvent("CHAT_MSG_WHISPER")
frame:SetScript("OnEvent", function(_self, event, ...)
    if event == "CHAT_MSG_WHISPER" then
        onWhisper(event, ...)
    end
end)

bot.Reply = Reply

vanguard.onUpdate(function()
    if player.combat then combatEndTime = vanguard.time end
    Reply:ClearQueue()
end)
