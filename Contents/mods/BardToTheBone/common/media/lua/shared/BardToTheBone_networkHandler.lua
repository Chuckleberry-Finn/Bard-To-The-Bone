local bardNetworkHandler = {}

bardNetworkHandler.relayRange = 60
bardNetworkHandler.maxXpPerSecond = 2
bardNetworkHandler.maxXpWindowMs = 10000
bardNetworkHandler.xpTimes = {}
bardNetworkHandler.familyPerks = { Strings = "BardStrings", Keys = "BardKeys", Winds = "BardWinds", Percussion = "BardPercussion" }

bardNetworkHandler.moodRange = 30
bardNetworkHandler.moodPerHour = { boredom = 25, unhappiness = 10, panic = 30 }
bardNetworkHandler.maxMoodHours = 0.1
bardNetworkHandler.listenerSource = {}

function bardNetworkHandler.getMoodMultiplier()
    local vars = SandboxVars.BardToTheBone
    return (vars and vars.MoodMultiplier) or 1
end

---@param player IsoPlayer|IsoGameCharacter
function bardNetworkHandler.sendUpdate(player, calming, hours)
    if not player then return end

    local sq = player:getSquare()
    if not sq then return end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()

    local dataToSend = { x, y, z, hours or 0, calming and true or nil }

    if isClient() then
        sendClientCommand(player, "BardToTheBone", "update", dataToSend)
    else
        bardNetworkHandler.receiveUpdate(dataToSend, player)
    end
end


function bardNetworkHandler.lowerStat(stats, stat, amount)
    if amount <= 0 then return end
    stats:set(stat, math.max(0, stats:get(stat) - amount))
end


---@param listener IsoPlayer|IsoGameCharacter
function bardNetworkHandler.applyToListener(listener, performer, x, y, z, calming, hours)
    if not listener then return end

    local lx, ly, lz = listener:getX(), listener:getY(), listener:getZ()
    local dist = IsoUtils.DistanceTo(x, y, z, lx, ly, lz)
    if dist > bardNetworkHandler.moodRange then return end

    local key = listener:getUsername()
    local now = getGameTime():getWorldAgeHours()
    local source = bardNetworkHandler.listenerSource[key]
    if source and source.from ~= performer and (now - source.at) < bardNetworkHandler.maxMoodHours then return end
    bardNetworkHandler.listenerSource[key] = { from = performer, at = now }

    local scale = math.min(hours or 0, bardNetworkHandler.maxMoodHours) * bardNetworkHandler.getMoodMultiplier()
    if scale <= 0 then return end

    --listener:getStats():setAnger(listener:getStats():getAnger()+0.1)
    local rates = bardNetworkHandler.moodPerHour
    local stats = listener:getStats()
    bardNetworkHandler.lowerStat(stats, CharacterStat.BOREDOM, rates.boredom * scale)
    bardNetworkHandler.lowerStat(stats, CharacterStat.UNHAPPINESS, rates.unhappiness * scale)
    if calming then
        bardNetworkHandler.lowerStat(stats, CharacterStat.PANIC, rates.panic * scale)
    end
end


function bardNetworkHandler.receiveUpdate(data, performer)--x, y, z, hours, calming

    local x, y, z, hours, calming = data[1], data[2], data[3], data[4], data[5]
    local name = performer and performer:getUsername() or ""

    if isServer() then
        local players = getOnlinePlayers()
        for i=0, players:size()-1 do
            bardNetworkHandler.applyToListener(players:get(i), name, x, y, z, calming, hours)
        end
        return
    end

    for i=0, getNumActivePlayers()-1 do
        bardNetworkHandler.applyToListener(getSpecificPlayer(i), name, x, y, z, calming, hours)
    end
end

---@param player IsoPlayer|IsoGameCharacter
function bardNetworkHandler.sendNotes(player, data)
    if not player or not isClient() or player:isInvisible() then return end
    sendClientCommand(player, "BardToTheBone", "notes", data)
end


---@param player IsoPlayer|IsoGameCharacter
function bardNetworkHandler.sendStop(player)
    if not player or not isClient() then return end
    sendClientCommand(player, "BardToTheBone", "stop", {})
end


function bardNetworkHandler.skillsEnabled()
    local options = SandboxVars.BardToTheBone
    return (not options) or (options.EnableSkills ~= false)
end


function bardNetworkHandler.getFamilyPerk(family)
    local id = family and bardNetworkHandler.familyPerks[family]
    return id and Perks[id]
end


function bardNetworkHandler.getXpMultiplier()
    local options = SandboxVars.BardToTheBone
    return options and options.XpMultiplier or 1
end


---@param player IsoPlayer|IsoGameCharacter
function bardNetworkHandler.sendXp(player, amount, family)
    local perk = bardNetworkHandler.getFamilyPerk(family)
    if not player or not amount or amount <= 0 or not perk or not bardNetworkHandler.skillsEnabled() then return end
    if isClient() then
        sendClientCommand(player, "BardToTheBone", "xp", { a = amount, f = family })
    else
        addXp(player, perk, amount * bardNetworkHandler.getXpMultiplier())
    end
end


---@param player IsoPlayer|IsoGameCharacter
function bardNetworkHandler.receiveXp(player, data)
    local amount = data and tonumber(data.a)
    local perk = data and bardNetworkHandler.getFamilyPerk(data.f)
    if not player or not amount or amount <= 0 or not perk or not bardNetworkHandler.skillsEnabled() then return end

    local id = player:getOnlineID()
    local now = getTimestampMs()
    local last = bardNetworkHandler.xpTimes[id] or (now - bardNetworkHandler.maxXpWindowMs)
    local window = math.min(now - last, bardNetworkHandler.maxXpWindowMs)
    bardNetworkHandler.xpTimes[id] = now

    local allowed = window / 1000 * bardNetworkHandler.maxXpPerSecond
    if allowed > 0 then addXp(player, perk, math.min(amount, allowed) * bardNetworkHandler.getXpMultiplier()) end
end


---@param player IsoPlayer|IsoGameCharacter
function bardNetworkHandler.sendClockRequest(player, localTime)
    if not player or not isClient() then return end
    sendClientCommand(player, "BardToTheBone", "clock", { t = localTime })
end


---@param player IsoPlayer|IsoGameCharacter
function bardNetworkHandler.replyClock(player, data)
    if not player or not data or not tonumber(data.t) then return end
    sendServerCommand(player, "BardToTheBone", "clock", { t = tonumber(data.t), s = getTimestampMs() })
end


---@param sender IsoPlayer|IsoGameCharacter
function bardNetworkHandler.relayToNearby(sender, command, data, ignoreRange)
    if not sender or not data then return end
    data.id = sender:getOnlineID()

    local sx, sy, sz = sender:getX(), sender:getY(), sender:getZ()
    local players = getOnlinePlayers()
    for i=0, players:size()-1 do
        local listener = players:get(i)
        if listener ~= sender then
            local inRange = ignoreRange or (IsoUtils.DistanceTo(sx, sy, sz, listener:getX(), listener:getY(), listener:getZ()) <= bardNetworkHandler.relayRange)
            if inRange then sendServerCommand(listener, "BardToTheBone", command, data) end
        end
    end
end

return bardNetworkHandler