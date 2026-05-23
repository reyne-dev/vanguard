local unlocker, vanguard, bot = ...

local player = vanguard.player

-- repair: auto-repair flow that runs between matches. When any equipped
-- item drops below half durability and the player is sitting in the rated
-- PvP staging area, the bot navigates to the staging-area repair vendor,
-- selects the "browse goods" gossip option, and triggers RepairAllItems.

local REPAIR_VENDOR = {
    mapId            = 2444,                          -- rated PvP staging area
    objectId         = 193659,                        -- the in-zone repair NPC
    fallbackPos      = { 159.662, -731.936, 821.871 },-- where to walk if the NPC isn't in view
    interactDist     = 3,
    navReachDist     = 1,
    interactCooldown = 1,
    gossipOptionName = "I'd like to browse your goods.",
}

local DURABILITY_THRESHOLD_RATIO = 0.5
local EQUIPMENT_SLOT_COUNT       = 15
local NEEDS_REPAIR_ALERT_TEXTURE = 308664

local Repair = {}

local function durabilityBelowThreshold()
    for slot = 1, EQUIPMENT_SLOT_COUNT do
        local itemLocation = ItemLocation:CreateFromEquipmentSlot(slot)
        if C_Item.DoesItemExist(itemLocation) then
            local current, maximum = GetInventoryItemDurability(slot)
            if current and maximum and current < maximum * DURABILITY_THRESHOLD_RATIO then
                return true
            end
        end
    end
    return false
end

local function alertNeedsRepair()
    vanguard.alert({
        message  = "Need to repair",
        texture  = NEEDS_REPAIR_ALERT_TEXTURE,
        duration = 0.2,
        big      = true,
    })
end

local lastInteractionTime

-- Drive the player to the vendor, then click through the gossip /
-- merchant frames. Returns true while we are actively handling repair so
-- the caller can short-circuit the rest of its frame.
local function tryInteractWithVendor(vendor, currentTime)
    local vx, vy, vz = vendor.position()
    local px, py, pz = player.position()
    if not (px and vx) then return false end

    local dist = vanguard.Distance(px, py, pz, vx, vy, vz)
    if dist > REPAIR_VENDOR.navReachDist then
        bot.Nav:GoTo(vx, vy, vz)
        return true
    end

    if dist >= REPAIR_VENDOR.interactDist then return true end

    if MerchantFrame:IsShown() then
        RepairAllItems()
    end

    local cooledDown = not lastInteractionTime
        or currentTime - lastInteractionTime > REPAIR_VENDOR.interactCooldown

    if GossipFrame:IsShown() then
        local gossipOptions = C_GossipInfo.GetOptions()
        local firstOption = gossipOptions and gossipOptions[1]
        if firstOption and firstOption["name"] == REPAIR_VENDOR.gossipOptionName and cooledDown then
            GossipFrame:SelectGossipOption(1)
            lastInteractionTime = currentTime
        end
    end

    if cooledDown and not MerchantFrame:IsShown() then
        vendor:interact()
        lastInteractionTime = currentTime
    end

    return true
end

-- Top-level per-frame entry point. Returns true if Repair took action this
-- frame (so the main loop can skip dispatching other behaviors).
function Repair:Run()
    if vanguard.mapID ~= REPAIR_VENDOR.mapId then return end
    if not durabilityBelowThreshold() then return end

    alertNeedsRepair()

    local currentTime = vanguard.time
    local vendorSeen = false

    vanguard.units.loop(function(object)
        if object.id ~= REPAIR_VENDOR.objectId then return end
        vendorSeen = true
        return tryInteractWithVendor(object, currentTime)
    end)

    if vendorSeen then return true end

    -- Vendor isn't in view yet -- walk to the known spawn position.
    local fx, fy, fz = unpack(REPAIR_VENDOR.fallbackPos)
    if player.distanceToLiteral(fx, fy, fz) > REPAIR_VENDOR.navReachDist then
        bot.Nav:GoTo(fx, fy, fz)
    end
    return true
end

bot.Repair = Repair
