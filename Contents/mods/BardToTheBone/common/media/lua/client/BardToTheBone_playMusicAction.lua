require "TimedActions/ISBaseTimedAction"

local Bard = require "BardToTheBone_main"
local netWorkHandler = require "BardToTheBone_networkHandler"

---@class BardToTheBonePlayMusic : ISBaseTimedAction
BardToTheBonePlayMusic = ISBaseTimedAction:derive("BardToTheBonePlayMusic")

function BardToTheBonePlayMusic:isValid()
    if Bard.isDriving(self.character) then return false end
    local held = self.heldItem and Bard.isInstrumentReady(self.character, self.item)
    local square = (not self.heldItem) and self.item:getSquare()
    local near = square and (square:DistToProper(self.character) <= 1.5)
    return (held or near)
end


function BardToTheBonePlayMusic:start()
    --self:setOverrideHandModels(self.item, nil)
    local id = self.character:getUsername()

    local instrumentData = Bard.getInstrumentData(self.item)
    if not instrumentData then
        Bard.players[id] = nil
        self.pausedBard = nil
        ISTimedActionQueue.getTimedActionQueue(self.character):resetQueue()
        return
    end

    local resumed = self.pausedBard
    if resumed then
        self.pausedBard = nil
        resumed.action = self
        resumed.playingNotes = {}
        resumed.delayedNotes = {}
        resumed.networkBatch = nil
        resumed.networkPerformance = nil
        resumed.lastUpdateTime = getTimestampMs()
        resumed.nextAmpCheck = nil
        if resumed.bandStart then Bard.skipTo(resumed, Bard.serverNow() - resumed.bandStart) end
        Bard.players[id] = resumed
    else
        self:startPlayback(id, instrumentData)
    end

    Bard.players[id].levelBonus = Bard.getAccessoryBonus(self.character, instrumentData)
    Bard.players[id].hasAccessory = Bard.hasAccessory(self.character, instrumentData)
    self.calmsPanic = instrumentData.calmsPanic
    self:setOverrideHandModels(Bard.getHandModels(self.character, instrumentData, self.item))

    if instrumentData.anim then
        self:setActionAnim("BttB_"..instrumentData.anim)
        local defaultVoiceId = (self.voiceOrder and self.voiceOrder[1]) or Bard.next(Bard.players[id].music)
        local bpm = Bard.players[id].music[defaultVoiceId].bpm or 180
        self.playSpeed = (bpm / 180) * (instrumentData.animSpeed or 1)
        self.currentSpeed = self.playSpeed
        self.character:setVariable("BttB_playSpeed", self.playSpeed)
    end

    self.character:clearVariable("BttB_Special")
    if instrumentData.specialAnim then
        Bard.instrumentSpecialAnim[instrumentData.specialAnim](self.character)
    end
end


function BardToTheBonePlayMusic:startPlayback(id, instrumentData)
    Bard.players[id] = {}
    Bard.players[id].action = self
    Bard.players[id].music = self.music
    Bard.players[id].volume = self.volume
    Bard.players[id].duration = self.maxTime
    Bard.players[id].instrumentID = instrumentData.soundDir
    Bard.players[id].startTime = getTimestampMs()
    Bard.players[id].decay = instrumentData.decay
    Bard.players[id].maxNotes = instrumentData.maxNotes
    Bard.players[id].isPercussion = instrumentData.isPercussion
    Bard.players[id].percussionOctaveShift = instrumentData.percussionOctaveShift
    Bard.players[id].percussionPieces = instrumentData.percussionPieces
    Bard.players[id].percussionFallback = instrumentData.percussionFallback
    Bard.players[id].selectedVoice = self.voice
    Bard.players[id].songKey = self.songKey
    Bard.players[id].song = self.song
    Bard.players[id].family = instrumentData.family
    Bard.players[id].needsAmp = instrumentData.needsAmp
    Bard.players[id].ampStyles = instrumentData.ampStyles
    Bard.players[id].styles = instrumentData.styles
    Bard.players[id].autoStyle = instrumentData.autoStyle
    Bard.players[id].accessoryStyles = instrumentData.accessoryStyles
    Bard.players[id].styleHits = instrumentData.styleHits

    if isClient() and Bard.clock.offset then
        local bandStart = Bard.findBand(self.songKey, self.songDuration, self.character)
        Bard.players[id].bandStart = bandStart or Bard.serverNow()
        Bard.players[id].joinedBand = bandStart ~= nil
        Bard.skipTo(Bard.players[id], Bard.serverNow() - Bard.players[id].bandStart)
    end
    Bard.requestClock(self.character)

    if instrumentData.styles then
        local style = self.style or instrumentData.styles[1]
        Bard.players[id].style = style
    end
end


function BardToTheBonePlayMusic:endPlayback()
    local paused = self.action and (self.character:getTimedActionToRetrigger() == self.action)
    self.pausedBard = paused and Bard.players[self.character:getUsername()] or nil
    Bard.completeAction(self.character, true, nil, paused)
end

function BardToTheBonePlayMusic:perform()
    Bard.completeAction(self.character, true)
    ISBaseTimedAction.perform(self)
end

function BardToTheBonePlayMusic:forceStop()
    self:endPlayback()
    ISBaseTimedAction.forceStop(self)
end
function BardToTheBonePlayMusic:stop()
    self:endPlayback()
    ISBaseTimedAction.stop(self)
end

function BardToTheBonePlayMusic:update()
    local bard = Bard.players[self.character:getUsername()]
    if bard and bard.elapsedTime and self.songDuration > 0 then
        local progress = self.maxTime * ((bard.elapsedTime - (bard.timeShift or 0)) / self.songDuration)
        self:setCurrentTime(math.max(0, math.min(self.maxTime - 1, progress)))
    end

    if bard and self.playSpeed then
        local speed = Bard.isResting(bard) and 0 or self.playSpeed
        if speed ~= self.currentSpeed then
            self.currentSpeed = speed
            self.character:setVariable("BttB_playSpeed", speed)
        end
    end

    self.ticks = self.ticks+1
    if self.ticks > 10 then
        self.ticks = 0
        local now = getGameTime():getWorldAgeHours()
        local hours = self.moodHours and math.max(0, now - self.moodHours) or 0
        self.moodHours = now
        netWorkHandler.sendUpdate(self.character, self.calmsPanic, hours)
    end
end


---@param character IsoGameCharacter
function BardToTheBonePlayMusic:new(character, instrument, abcNotation, style, volume, voice) --time, recipe, container, containers)
    if not instrument or not character or not abcNotation then return end
    local o = ISBaseTimedAction.new(self, character)
    o.character = character
    o.item = instrument
    o.stopOnWalk = false
    o.stopOnRun = true

    o.ticks = 0

    o.heldItem = instanceof(instrument, "InventoryItem")
    o.style = style
    o.volume = volume
    o.voice = voice

    o.caloriesModifier = 2.5

    local instrumentData = Bard.getInstrumentData(instrument)
    local music, duration, voiceOrder, durationMs = Bard.startPlayback(character, abcNotation, voice, instrumentData and instrumentData.isPercussion, instrumentData and instrumentData.percussionPieces, instrumentData and instrumentData.percussionFallback, instrumentData and instrumentData.percussionOctaveShift)
    o.music = music
    o.voiceOrder = voiceOrder
    o.songKey = Bard.getSongKey(abcNotation)
    o.songDuration = durationMs or 0
    o.maxTime = duration or 1

    return o
end
