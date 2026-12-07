-- ScubaSounds: Guild and group messaging: addon messages, guild chat, the stats sync, discoveries and relays. See ScubaSounds.toc for the load order
local _G = _G
local CreateFrame = _G.CreateFrame
local GameTooltip = _G.GameTooltip
local GetItemInfo = _G.C_Item.GetItemInfo
local SendChatMessage = _G.C_ChatInfo.SendChatMessage
-- Values can be "secret" in combat/instances. Comparing, boolean testing, indexing or doing math on them throws.
local issecretvalue = _G.issecretvalue

-- =================================================================
-- Addon Messages and Guild Chat
-- =================================================================

function ScubaSounds:HandleAddonMessage(prefix, message)
    if issecretvalue(prefix) or issecretvalue(message) or prefix ~= ScubaSounds_ADDON_PREFIX then
        return
    end

    local command, playerName, itemLink = string.match(message, "(%w+):([^:]+):?(.*)")
    command = command or message -- for messages that send just a command

    if command == ScubaSounds_LegendaryReceivedCommand then
        -- A guildmate's big item that we unticked on the Notable Loot tab: no sound or chat line here
        local itemId = itemLink and itemLink:match("item:(%d+)")
        if itemId and not ScubaSounds:IsNotableLootOn(itemId) then
            return
        end
        ScubaSounds.State.RecentHelloTheresCount = ScubaSounds.State.RecentHelloTheresCount + 1
        local isTriple = ScubaSounds.State.RecentHelloTheresCount == 3 -- in the last minute
        if isTriple then
            ScubaSounds.State.RecentHelloTheresCount = 0
        else
            C_Timer.After(60, function() -- minute
                ScubaSounds.State.RecentHelloTheresCount = ScubaSounds.State.RecentHelloTheresCount - 1
            end)
        end
        ScubaSounds:Fire("GuildBigLoot", {
            isTriple = isTriple,
            sourceName = playerName
        })
        ScubaSounds:SendMessage(playerName .. " received item: " .. itemLink)
    elseif command == ScubaSounds_RelayCommand then
        ScubaSounds:HandleRelay(playerName, itemLink)
    elseif command == ScubaSounds_GzNigelCommand then
        ScubaSounds:SendChat("gz nigel", "WHISPER", playerName)
    elseif command == ScubaSounds_MaxLevelCommand then
        if not ScubaSounds:EqualsIgnoreCase(playerName, ScubaSounds:FullName("player")) then -- already played locally
            ScubaSounds:Fire("ReachedMaxLevel", {
                sourceName = playerName
            })
        end
    elseif ScubaSounds.GuildEvents[command] then
        ScubaSounds.GuildEvents[command](ScubaSounds, playerName, ScubaSounds:ParseFields(itemLink))
    end
end

-- Chat other players can read. Skipped when the player turned off "Send messages in guild", and dropped during chat
-- lockdown. Guild chat while not in a guild shows only in our own chat instead
-- Returns whether it was sent (or shown)
function ScubaSounds:SendChat(text, chatType, target)
    if chatType == "GUILD" and not IsInGuild() then
        ScubaSounds:ShowChatLocally(text, ScubaSounds.Data.NoGuildSuffix)
        return true
    end
    if not ScubaSounds_Options[ScubaSounds_SendGuildMessages] then
        return false
    end
    if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
        return false
    end
    SendChatMessage(text, chatType, nil, target)
    return true
end

-- A guild chat line shown only in our own chat, then suffix. Shorter than the guild version: "SS - ", no name of ours
-- and "discovered:", so it fits on one line
function ScubaSounds:ShowChatLocally(text, suffix)
    local data = ScubaSounds.Data
    local linked = ScubaSounds:LinkSoundAtEnd(text, data.DiscoveryLinkPattern) or text
    linked = ScubaSounds:DropOwnDiscoveryName(ScubaSounds:LinkBracketedSounds(linked), data.OwnNoGuildDiscoveryWords)
    linked = linked:gsub(data.DiscoveryWords, data.NoGuildDiscoveryWords)
    DEFAULT_CHAT_FRAME:AddMessage(string.format(ScubaSounds_PrintFormat, data.NoGuildPrefix .. linked) .. suffix)
end

-- Retries through throttling and boss encounter lockdown (for maxRetries seconds, default MaxRelayRetries), then calls
-- onDone (sent or gave up)
function ScubaSounds:SendGuildMessage(message, onDone, prio, maxRetries)
    ScubaSounds:SendAddonMessage(message, "GUILD", nil, onDone, maxRetries, prio)
end

-- Every addon message goes through ChatThrottleLib, which paces our traffic together with every other addon that
-- embeds it. prio: "ALERT" (live sounds), "NORMAL" (sync replies, the default) or "BULK" (login push, FIRSTS).
-- ChatThrottleLib retries its own throttling but drops channel throttle and lockdown (boss encounters); we resend those
-- once a second for up to maxRetries seconds (default MaxRelayRetries), then call onDone (sent or gave up).
-- prefix: the addon message prefix, ScubaSounds_ADDON_PREFIX unless given (the raid tracking sync has its own)
function ScubaSounds:SendAddonMessage(message, channel, target, onDone, maxRetries, prio, prefix)
    local retries = 0
    maxRetries = maxRetries or ScubaSounds.Data.MaxRelayRetries
    prefix = prefix or ScubaSounds_ADDON_PREFIX
    -- One queue per destination, so a long report to one player doesn't hold up messages to anyone else
    local queueName = prefix .. channel .. (target or "")
    local whisperKey = channel == "WHISPER" and target and target:lower()
    local function trySend()
        if whisperKey then
            local state = ScubaSounds.State
            local offlineAt = state.OfflineWhisperTargets[whisperKey]
            if offlineAt and GetTime() - offlineAt < ScubaSounds.Data.OfflineWhisperPause then
                if onDone then
                    onDone()
                end
                return
            end
            state.AddonWhisperTargets[whisperKey] = GetTime()
        end
        ScubaSounds.DebugLog:AddonSend("queued", prefix, message, channel, target)
        ScubaSounds.StatsAudit:Send("queued", prefix, message, channel, target)
        ChatThrottleLib:SendAddonMessage(prio or "NORMAL", prefix, message, channel, target, queueName,
            function(_, didSend, result)
                ScubaSounds.DebugLog:AddonSend("answered", prefix, message, channel, target, didSend, result)
                ScubaSounds.StatsAudit:Send("answered", prefix, message, channel, target, didSend, result)
                if whisperKey then -- a long queue can hold a whisper well past when it was queued
                    ScubaSounds.State.AddonWhisperTargets[whisperKey] = GetTime()
                end
                if not didSend and ScubaSounds.Data.RetryableSendResults[result] and retries < maxRetries then
                    retries = retries + 1
                    C_Timer.After(1, trySend)
                elseif onDone then
                    onDone()
                end
            end)
    end
    trySend()
end

-- /ss debug comms (see SlashCommands.lua). Test messages start with COMMSTEST, which every client ignores
function ScubaSounds:TestComms()
    local data, state = ScubaSounds.Data, ScubaSounds.State
    local name, surname = UnitName("player")
    if issecretvalue(name) or not name then
        ScubaSounds:SendMessage("Comms test: can't read your name")
        return
    end
    local sends = {{"GUILD", nil}, {"WHISPER", name}}
    if not issecretvalue(surname) and surname and surname ~= "" then
        table.insert(sends, {"WHISPER", name .. " " .. surname})
        table.insert(sends, {"WHISPER", name .. "-" .. surname})
    end
    if IsInGroup() then
        table.insert(sends, {IsInRaid() and "RAID" or "PARTY", nil})
    end
    -- Longer and longer whispers to ourselves, padded with x, to find the longest that still arrives
    local whisperTarget = sends[3] and sends[3][2] or name
    for _, length in ipairs(data.CommsTestLengths) do
        table.insert(sends, {"WHISPER", whisperTarget, length})
    end
    state.CommsTestRun = (state.CommsTestRun or 0) + 1
    local run, arrived = state.CommsTestRun, 0
    local frame = state.CommsTestFrame or CreateFrame("Frame")
    state.CommsTestFrame = frame
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:SetScript("OnEvent", function(_, _, prefix, message, channel, sender)
        if issecretvalue(prefix) or issecretvalue(message) then
            ScubaSounds:SendMessage("Comms test: an addon message arrived, but secret")
        elseif prefix == ScubaSounds_ADDON_PREFIX and message:find("^COMMSTEST") then
            arrived = arrived + 1
            ScubaSounds:SendMessage("Comms test: arrived " .. message:match("^[^x]*") .. " (" .. #message ..
                                        " characters) on " .. tostring(channel) .. " from " ..
                                        (issecretvalue(sender) and "<secret>" or tostring(sender)))
        end
    end)
    ScubaSounds:SendMessage("Comms test: in a guild " .. tostring(IsInGuild()) .. ", prefix registered " ..
                                tostring(C_ChatInfo.IsAddonMessagePrefixRegistered(ScubaSounds_ADDON_PREFIX)))
    -- A second apart, so the game's throttle can't be what drops one
    for i, send in ipairs(sends) do
        C_Timer.After(i - 1, function()
            local channel, target, length = send[1], send[2], send[3]
            local message = "COMMSTEST" .. i .. ":" .. channel .. (target and (":" .. target) or "") ..
                                (length and (":len" .. length .. ":") or "")
            if length then
                message = message .. string.rep("x", length - #message)
            end
            local ok, result = pcall(C_ChatInfo.SendAddonMessage, ScubaSounds_ADDON_PREFIX, message, channel, target)
            ScubaSounds:SendMessage("Comms test: sent " .. message:match("^[^x]*") .. " (" .. #message ..
                                        " characters), game answered " ..
                                        (ok and tostring(result) or ("error " .. tostring(result))))
        end)
    end
    C_Timer.After(#sends + data.CommsTestWait, function()
        if run ~= state.CommsTestRun then
            return
        end
        frame:UnregisterAllEvents()
        ScubaSounds:SendMessage(string.format("Comms test done: %d of %d came back", arrived, #sends))
    end)
end

-- /ss debug comms <name>: a stats request whispered to that guildmate, then one to the whole guild a few seconds later,
-- printing every stats reply that arrives (and from whom, on which channel) for CommsReplyWait seconds. A reply to
-- the whisper but none to the guild request means our guild messages don't reach anyone
function ScubaSounds:TestStatsReplies(target)
    local data, state = ScubaSounds.Data, ScubaSounds.State
    local character = ScubaSounds:FullName("player")
    if not character then
        ScubaSounds:SendMessage("Comms test: can't read your name")
        return
    end
    state.CommsTestRun = (state.CommsTestRun or 0) + 1
    local run, replies = state.CommsTestRun, {}
    local startedAt = GetTime()
    local frame = state.CommsTestFrame or CreateFrame("Frame")
    state.CommsTestFrame = frame
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:SetScript("OnEvent", function(_, _, prefix, message, channel, sender)
        if issecretvalue(prefix) or issecretvalue(message) or prefix ~= ScubaSounds_ADDON_PREFIX then
            return
        end
        local command = message:match("^(%w+):")
        if command ~= ScubaSounds_StatsCommand then
            return
        end
        local from = issecretvalue(sender) and "<secret>" or tostring(sender)
        local key = from .. " on " .. tostring(channel)
        replies[key] = (replies[key] or 0) + 1
        if replies[key] == 1 then
            ScubaSounds:SendMessage(string.format("Comms test: stats reply from %s, %.0fs in", key,
                GetTime() - startedAt))
        end
    end)
    local request = ScubaSounds_StatsRequestCommand .. ":" .. character .. ":v=" ..
                        tostring(C_AddOns.GetAddOnMetadata("ScubaSounds", "Version"))
    local function send(channel, whisperTo)
        local ok, result = pcall(C_ChatInfo.SendAddonMessage, ScubaSounds_ADDON_PREFIX, request, channel, whisperTo)
        ScubaSounds:SendMessage("Comms test: stats request " .. (whisperTo and ("whispered to " .. whisperTo) or
                                    ("sent on " .. channel)) .. ", game answered " ..
                                    (ok and tostring(result) or ("error " .. tostring(result))))
    end
    send("WHISPER", target)
    C_Timer.After(data.CommsGuildRequestDelay, function()
        if run == state.CommsTestRun then
            send("GUILD")
        end
    end)
    C_Timer.After(data.CommsReplyWait, function()
        if run ~= state.CommsTestRun then
            return
        end
        frame:UnregisterAllEvents()
        local count = 0
        for _ in pairs(replies) do
            count = count + 1
        end
        ScubaSounds:SendMessage(string.format("Comms test done: replies from %d sender/channel pairs", count))
    end)
end

-- Whether a far-away guildmate's death plays: any of them with the guild deaths option on, or with the live raid
-- deaths option, only those inside one of the guild's raids right now. A battleground death (itype=pvp) plays only for
-- those in the battleground with them, which puts them in our group
local function PlaysFarDeath(playerName, instanceType)
    local options = ScubaSounds_Options
    if instanceType == "pvp" and not ScubaSounds:IsPlayerInGroup(playerName) then
        return false
    end
    return options[ScubaSounds_GuildDeaths] or
               (options[ScubaSounds_LiveRaidDeaths] and ScubaSounds.Raids ~= nil and
                   ScubaSounds.Raids:IsInsideLiveRaid(playerName))
end

-- Someone spammed sit on our body: plays only while we're still dead
-- A guildmate died somewhere we can't see (another zone, out of range): their Player Deaths sound, if PlaysFarDeath
-- says so. Waits a moment so a death seen here first (UNIT_DIED, which also covers the group) isn't played twice. Only
-- what's known from the message: no class, one-shot or bear form, so the Other Deaths sounds stay for deaths seen here
-- What killed them (env=lava/fall) is noted straight away, for the Other Deaths sounds of a death seen here (waiting
-- LocalDeathWait)
ScubaSounds.GuildEvents[ScubaSounds_DiedCommand] = function(self, playerName, fields)
    local data = ScubaSounds.Data
    if ScubaSounds:IsOwnName(playerName) or
        (tonumber(fields.t) and GetServerTime() - tonumber(fields.t) > data.GuildDeathMaxAge) then
        return
    end
    local environment = fields.env and tostring(fields.env)
    if environment == "lava" or environment == "fall" then
        ScubaSounds:NoteEnvironmentalDeath(playerName, environment)
    end
    local instanceType = fields.itype and tostring(fields.itype)
    if not PlaysFarDeath(playerName, instanceType) then
        return
    end
    local heardAt = GetTime()
    local key = strlower(playerName)
    local lastHeard = ScubaSounds.State.GuildDeathsHeard[key]
    ScubaSounds.State.GuildDeathsHeard[key] = heardAt
    if lastHeard and heardAt - lastHeard <= data.DeathRepeatWindow then
        return
    end
    C_Timer.After(data.GuildDeathWait, function()
        local seenAt = ScubaSounds.State.LocalDeaths[strlower(playerName)]
        if seenAt and math.abs(seenAt - heardAt) <= data.GuildDeathDuplicateWindow then
            return
        end
        ScubaSounds:TakeEnvironmentalDeath(playerName) -- not used for deaths far away
        if not PlaysFarDeath(playerName, instanceType) then
            return
        end
        ScubaSounds:FireDeath({
            name = playerName,
            trueName = ScubaSounds:GetTruePlayerName(playerName),
            sourceName = playerName, -- their client announces a first discovery, not ours
            isFeigning = false, -- PLAYER_DEAD, which sends it, doesn't fire for Feign Death
            isDruidTank = false,
            isOneShot = false,
            fromGuild = true
        })
    end)
end

-- Every sound we play goes to the guild, for anyone with "Play every sound" on
function ScubaSounds:BroadcastPlayed(sound, categoryId)
    ScubaSounds:BroadcastToGuild(ScubaSounds_PlayedCommand, {
        s = sound,
        c = categoryId
    })
end

-- A guildmate's play: "See all sounds in chat" says who played it in our chat, "Play every sound" plays it here too
-- (skipping cooldowns). A sound or tab we've turned off is left out of both. The same sound isn't stacked on itself (a
-- guild-wide sound arrives from every client that played it), though each still gets its chat line
ScubaSounds.GuildEvents[ScubaSounds_PlayedCommand] = function(self, playerName, fields)
    local options = ScubaSounds_Options
    local sound, categoryId = fields.s and tostring(fields.s), fields.c -- tostring: ParseFields makes "67" a number
    local info = sound and ScubaSounds.Audio.SoundInfo[sound]
    local category = type(categoryId) == "string" and options.Categories[categoryId]
    local playIt, showIt = options[ScubaSounds_PlayEverySound], options[ScubaSounds_SeeAllSounds]
    if not (playIt or showIt) or not info or not category or ScubaSounds:IsOwnName(playerName) or
        (tonumber(fields.t) and GetServerTime() - tonumber(fields.t) > ScubaSounds.Data.PlayedMaxAge) then
        return
    end
    if not category.enabled or not ScubaSounds:IsSoundOn(categoryId, sound) then
        return
    end
    if showIt then
        ScubaSounds:SendMessage(playerName .. " played " ..
                                    ScubaSounds:DiscoveryLink(sound, ScubaSounds:CategoryName(categoryId)))
    end
    local playing = ScubaSounds.State.EverySoundPlaying
    if not playIt or options[ScubaSounds_DisableSounds] or (playing[sound] and GetTime() < playing[sound]) then
        return
    end
    playing[sound] = GetTime() + (info.duration or 1)
    ScubaSounds:PreviewSound(sound)
end

ScubaSounds.GuildEvents[ScubaSounds_SitSpamCommand] = function(self, playerName)
    local isDead = UnitIsDeadOrGhost("player")
    if not issecretvalue(isDead) and isDead then
        ScubaSounds:Fire("SitSpam", {
            sourceName = playerName
        })
    end
end

-- Like SendChat, but waits out a chat lockdown (boss encounters) instead of dropping the message
function ScubaSounds:SendChatWhenAllowed(text, chatType, target)
    local waited = 0
    local function try()
        if ScubaSounds:SendChat(text, chatType, target) or not ScubaSounds_Options[ScubaSounds_SendGuildMessages] then
            return
        end
        waited = waited + ScubaSounds.Data.BlockedChatRetry
        if waited < ScubaSounds.Data.BlockedChatGiveUp then
            C_Timer.After(ScubaSounds.Data.BlockedChatRetry, try)
        end
    end
    try()
end

-- key=value;key=value. Booleans become 1/0, separators are stripped from values
function ScubaSounds:EncodeFields(fields)
    local parts = {}
    for key, value in pairs(fields) do
        if type(value) == "boolean" then
            value = value and 1 or 0
        end
        parts[#parts + 1] = key .. "=" .. tostring(value):gsub("[:;=]", "")
    end
    return table.concat(parts, ";")
end

function ScubaSounds:ParseFields(payload)
    local fields = {}
    for key, value in payload:gmatch("([^;=]+)=([^;]*)") do
        fields[key] = tonumber(value) or value
    end
    return fields
end

-- Guild-wide info, not tied to sounds. fields is a flat table of strings/numbers/booleans
function ScubaSounds:BroadcastToGuild(command, fields, prio, maxRetries)
    if not IsInGuild() then
        return
    end
    fields.t = GetServerTime() -- messages can be delayed by lockdown
    fields.v = C_AddOns.GetAddOnMetadata("ScubaSounds", "Version")
    local message = command .. ":" .. ScubaSounds:FullName("player") .. ":" .. ScubaSounds:EncodeFields(fields)
    ScubaSounds:SendGuildMessage(message:sub(1, 255), nil, prio, maxRetries)
end

-- environment: "lava", "fall" or nil
function ScubaSounds:BroadcastDeath(lastDamage, environment)
    local _, instanceType, difficultyId, _, _, _, _, instanceId = GetInstanceInfo()
    local fields = {
        zone = GetRealZoneText(),
        map = C_Map.GetBestMapForUnit("player"),
        inst = instanceId,
        itype = instanceType,
        diff = difficultyId,
        enc = ScubaSounds.State.CurrentEncounterId,
        lvl = UnitLevel("player"),
        class = select(2, UnitClass("player")),
        grp = GetNumGroupMembers(),
        raid = IsInRaid()
    }
    if lastDamage then
        fields.school = lastDamage.schoolMask
        fields.amt = lastDamage.amount
        fields.crit = lastDamage.isCrit
        fields.combat = lastDamage.inCombat
        fields.ago = math.floor((GetTime() - lastDamage.time) * 10) / 10
    end
    fields.env = environment
    ScubaSounds:BroadcastToGuild(ScubaSounds_DiedCommand, fields, "ALERT")
end

-- =================================================================
-- Sound Stats Sync
-- =================================================================

-- Called only when a sound actually played here
function ScubaSounds:RecordSoundHeard(sound, triggerId)
    local character = ScubaSounds:FullName("player")
    if not character then
        return
    end
    local now = GetServerTime()
    local heard = ScubaSounds_Options.SoundsHeard
    heard[character] = heard[character] or {}
    local triggersHeard = ScubaSounds_Options.TriggersHeard
    triggersHeard[character] = triggersHeard[character] or {}
    local newSound, newTrigger = {}, {}
    local entry = heard[character][sound]
    if not entry then
        entry = {
            first = now,
            count = 0
        }
        heard[character][sound] = entry
        newSound[sound] = entry
        ScubaSounds:NoteEarliest("sounds", sound, character, now)
    end
    -- Heard here, so the login or guild join summary that's waiting on the sync mustn't list it as found elsewhere
    local snapshot = ScubaSounds.State.DiscoverySnapshot
    if snapshot then
        snapshot.triggers[triggerId] = true
        snapshot.sounds[sound] = true
    end
    if not triggersHeard[character][triggerId] then
        triggersHeard[character][triggerId] = now
        newTrigger[triggerId] = now
        ScubaSounds:NoteEarliest("triggers", triggerId, character, now)
    end
    entry.count = entry.count + 1
    if (next(newSound) or next(newTrigger)) and IsInGuild() then
        -- Waits out lockdown as long as the discovery chat line does, so guildmates see it found when they see the line
        -- Tagged live, so guildmates can play a sound new to them as it's found
        ScubaSounds:SendStatsReport(character, newSound, newTrigger, "GUILD", nil, ScubaSounds.Data.BlockedChatGiveUp,
            "ALERT", ";live=1")
    end
    ScubaSounds:RefreshStatsPage()
    ScubaSounds:RefreshShownCategoryPage()
end

function ScubaSounds:RequestStats()
    ScubaSounds:BroadcastToGuild(ScubaSounds_StatsRequestCommand, {})
end

-- First-heard times only, split into as many messages as needed; each one stands alone
-- entries: sound -> {first, ...}; triggers: trigger ID -> first heard (sent as "@<trigger ID>")
function ScubaSounds:SendStatsReport(character, entries, triggers, channel, target, maxRetries, prio, headerFields)
    local parts = {}
    for sound, entry in pairs(entries) do
        table.insert(parts, ";" .. sound .. "=" .. entry.first)
    end
    for triggerId, first in pairs(triggers) do
        table.insert(parts, ";@" .. triggerId:gsub("[;=]", "") .. "=" .. first)
    end
    ScubaSounds:SendChunked(ScubaSounds_StatsCommand .. ":" .. character, parts, channel, target, maxRetries, prio,
        headerFields)
end

-- The earliest discoverer we know of for every sound and trigger
function ScubaSounds:SendFirstsReport(channel, target)
    local character = ScubaSounds:FullName("player")
    if not character then
        return
    end
    local parts = {}
    local function add(prefix, key, earliest)
        table.insert(parts, ";" .. prefix .. key:gsub("[;=]", "") .. "=" .. earliest.first .. "," ..
                         earliest.name:gsub("[;=,]", ""))
    end
    for sound, earliest in pairs(ScubaSounds_Options.GuildEarliest.sounds) do
        add("", sound, earliest)
    end
    for triggerId, earliest in pairs(ScubaSounds_Options.GuildEarliest.triggers) do
        add("@", triggerId, earliest)
    end
    if #parts > 0 then
        ScubaSounds:SendChunked(ScubaSounds_FirstsCommand .. ":" .. character, parts, channel, target, nil, "BULK")
    end
end

-- <command>:<player>:v=<version>;part;part... split into as many messages as needed, each standing alone
-- headerFields: ";key=value..." repeated in every message, for fields each one needs
function ScubaSounds:SendChunked(prefix, parts, channel, target, maxRetries, prio, headerFields)
    local version = tostring(C_AddOns.GetAddOnMetadata("ScubaSounds", "Version")):gsub("[:;=]", "")
    local header = prefix .. ":v=" .. version .. (headerFields or "")
    table.sort(parts)
    local message = header
    for _, part in ipairs(parts) do
        if #message + #part > ScubaSounds.Data.MaxAddonMessageLength and message ~= header then
            ScubaSounds:SendAddonMessage(message, channel, target, nil, maxRetries, prio)
            message = header
        end
        message = message .. part
    end
    ScubaSounds:SendAddonMessage(message, channel, target, nil, maxRetries, prio)
end

-- Every character on this account reports, so alts played on before show up too
ScubaSounds.GuildEvents[ScubaSounds_StatsRequestCommand] = function(self, playerName)
    local character = ScubaSounds:FullName("player")
    if not character or ScubaSounds:EqualsIgnoreCase(playerName, character) then
        ScubaSounds.StatsAudit:Handled(playerName, "STATSREQ ignored: our own")
        return
    end
    ScubaSounds.StatsAudit:Handled(playerName, "STATSREQ: whispering our stats back")
    C_Timer.After(math.random() * ScubaSounds.Data.StatsReplyDelay, function()
        local heard = ScubaSounds_Options.SoundsHeard
        for heardBy, entries in pairs(heard) do
            ScubaSounds:SendStatsReport(heardBy, entries, ScubaSounds_Options.TriggersHeard[heardBy] or {}, "WHISPER",
                playerName)
        end
        if not heard[character] then -- nothing heard yet, but it still shows they have the addon
            ScubaSounds:SendStatsReport(character, {}, {}, "WHISPER", playerName)
        end
        local _, online = GetNumGuildMembers()
        local others = math.max(1, (not issecretvalue(online) and online or 1) - 1)
        if math.random() < ScubaSounds.Data.FirstsRepliesWanted / others then
            ScubaSounds:SendFirstsReport("WHISPER", playerName)
        end
    end)
end

-- Someone's earliest discoverers: keep whichever is earlier, theirs or ours
ScubaSounds.GuildEvents[ScubaSounds_FirstsCommand] = function(self, playerName, fields)
    for key, value in pairs(fields) do
        local first, name = tostring(value):match("^(%d+),(.+)$")
        if first then
            local triggerId = key:match("^@(.+)$")
            if triggerId and ScubaSounds.Data.TriggersById[triggerId] then
                ScubaSounds:NoteEarliest("triggers", triggerId, name, tonumber(first))
            elseif not triggerId and ScubaSounds.Audio.SoundInfo[key] then
                ScubaSounds:NoteEarliest("sounds", key, name, tonumber(first))
            end
        end
    end
    ScubaSounds:RefreshStatsPage()
    ScubaSounds:RefreshShownCategoryPage()
end

function ScubaSounds:NoteEarliest(kind, key, name, first)
    local earliest = ScubaSounds_Options.GuildEarliest[kind]
    if not earliest[key] or first < earliest[key].first then
        earliest[key] = {
            name = name,
            first = first
        }
    end
end

-- From what's already saved, so data from before FIRSTS existed counts
function ScubaSounds:SeedEarliest()
    local options = ScubaSounds_Options
    for character, entries in pairs(options.SoundsHeard) do
        for sound, entry in pairs(entries) do
            ScubaSounds:NoteEarliest("sounds", sound, character, entry.first)
        end
    end
    for character, triggers in pairs(options.TriggersHeard) do
        for triggerId, first in pairs(triggers) do
            ScubaSounds:NoteEarliest("triggers", triggerId, character, first)
        end
    end
    for sound, characters in pairs(options.GuildHeard) do
        for character, first in pairs(characters) do
            ScubaSounds:NoteEarliest("sounds", sound, character, first)
        end
    end
    for triggerId, characters in pairs(options.GuildTriggersHeard) do
        for character, first in pairs(characters) do
            ScubaSounds:NoteEarliest("triggers", triggerId, character, first)
        end
    end
end

-- Going from no guild to a guild after logging in (joining or creating one): the login sync, then the summaries
function ScubaSounds:CheckGuildJoined()
    local state = ScubaSounds.State
    if not state.LoginBaselineDone then
        return
    end
    local inGuild = IsInGuild()
    if inGuild and state.InGuild == false then
        local data = ScubaSounds.Data
        -- Leaving and rejoining before the last join's sync finished: only the latest one reports
        state.GuildJoinCount = (state.GuildJoinCount or 0) + 1
        local joinCount = state.GuildJoinCount
        ScubaSounds:SnapshotDiscoveries()
        C_Timer.After(data.StatsRequestDelay, function()
            if joinCount == state.GuildJoinCount and IsInGuild() then
                ScubaSounds:RequestStats()
                ScubaSounds:PushOwnStats()
            end
        end)
        C_Timer.After(data.NewDiscoveriesDelay, function()
            if joinCount ~= state.GuildJoinCount or not IsInGuild() then
                return
            end
            local guildName = GetGuildInfo("player")
            local rejoined = guildName ~= nil and not issecretvalue(guildName) and
                                 guildName == ScubaSounds_Options.LastGuildName
            ScubaSounds:ReportNewDiscoveries(not rejoined and data.GuildJoinedHeading or nil)
            ScubaSounds:RememberGuildName()
        end)
    end
    state.InGuild = inGuild
end

function ScubaSounds:RememberGuildName()
    local guildName = IsInGuild() and GetGuildInfo("player")
    if guildName and not issecretvalue(guildName) then
        ScubaSounds_Options.LastGuildName = guildName
    end
end

-- Login push: our own plays go to everyone online right away, not only to those who ask
-- isLogin: tagged with who logged in, so guildmates already online can list what's new to them (see
-- ReportSyncedDiscoveries). A guild join isn't tagged
function ScubaSounds:PushOwnStats(isLogin)
    if not IsInGuild() then
        return
    end
    local character = ScubaSounds:FullName("player")
    local tagged = isLogin and character
    local headerFields = tagged and ";login=" .. character:gsub("[:;=]", "") or nil
    for heardBy, entries in pairs(ScubaSounds_Options.SoundsHeard) do
        ScubaSounds:SendStatsReport(heardBy, entries, ScubaSounds_Options.TriggersHeard[heardBy] or {}, "GUILD", nil, nil,
            "BULK", headerFields)
    end
end

ScubaSounds.GuildEvents[ScubaSounds_StatsCommand] = function(self, playerName, fields)
    -- This account's own characters are read straight from SoundsHeard
    if ScubaSounds_Options.SoundsHeard[playerName] then
        ScubaSounds.StatsAudit:Handled(playerName, "STATS ignored: one of this account's characters")
        return
    end
    local function remember(heardBy, key, first)
        heardBy[key] = heardBy[key] or {}
        local known = heardBy[key][playerName]
        heardBy[key][playerName] = known and math.min(known, first) or first
    end
    -- A guildmate's live discovery of a sound new to us plays it here too, if the option is on
    local liveSound
    if fields.live == 1 and ScubaSounds_Options[ScubaSounds_PlayDiscoveries] then
        for key, first in pairs(fields) do
            if type(first) == "number" and ScubaSounds.Audio.SoundInfo[key] and not ScubaSounds:IsSoundHeard(key) then
                liveSound = key
            end
        end
    end
    -- A guildmate's login push: what's new to us is listed once their whole push is in. Not while our own login or
    -- guild join summary is still waiting, since that lists it
    local synced
    local sender = type(fields.login) == "string" and fields.login
    if sender and not ScubaSounds.State.DiscoverySnapshot and not ScubaSounds:IsOwnName(sender) then
        synced = ScubaSounds:PendingSyncedDiscoveries(sender)
        for key, first in pairs(fields) do
            if type(first) == "number" then
                local triggerId = key:match("^@(.+)$")
                local trigger = triggerId and ScubaSounds.Data.TriggersById[triggerId]
                if trigger and not ScubaSounds:IsTriggerFound(trigger) then
                    synced.triggers[triggerId] = true
                elseif not triggerId and ScubaSounds.Audio.SoundInfo[key] and not ScubaSounds:IsSoundHeard(key) then
                    synced.sounds[key] = true
                end
            end
        end
    end
    local stored = {
        sounds = 0,
        triggers = 0,
        unknown = 0
    }
    for key, first in pairs(fields) do
        if type(first) == "number" then
            local triggerId = key:match("^@(.+)$")
            if triggerId then
                if ScubaSounds.Data.TriggersById[triggerId] then
                    remember(ScubaSounds_Options.GuildTriggersHeard, triggerId, first)
                    ScubaSounds:NoteEarliest("triggers", triggerId, playerName, first)
                    stored.triggers = stored.triggers + 1
                else
                    stored.unknown = stored.unknown + 1
                end
            elseif ScubaSounds.Audio.SoundInfo[key] then
                remember(ScubaSounds_Options.GuildHeard, key, first)
                ScubaSounds:NoteEarliest("sounds", key, playerName, first)
                stored.sounds = stored.sounds + 1
            elseif key ~= "t" and key ~= "v" then
                stored.unknown = stored.unknown + 1
            end
        end
    end
    ScubaSounds.StatsAudit:Handled(playerName, "STATS stored", stored)
    ScubaSounds_Options.GuildReporters[playerName] = GetServerTime()
    ScubaSounds:RefreshStatsPage()
    ScubaSounds:RefreshShownCategoryPage()
    if liveSound and not ScubaSounds_Options[ScubaSounds_DisableSounds] then
        ScubaSounds:PreviewSound(liveSound) -- as a preview, so it doesn't count as us hearing it
    end
    if synced then
        ScubaSounds:ScheduleSyncedDiscoveries(sender)
    end
end

-- Discoveries new to us from one guildmate's login push: {triggers = {ID = true}, sounds = {sound = true}}
function ScubaSounds:PendingSyncedDiscoveries(sender)
    local pending = ScubaSounds.State.SyncedDiscoveries
    pending[sender] = pending[sender] or {
        triggers = {},
        sounds = {}
    }
    return pending[sender]
end

-- A push comes in several messages (one per character, split by length), so the summary waits until they stop
function ScubaSounds:ScheduleSyncedDiscoveries(sender)
    local pending = ScubaSounds.State.SyncedDiscoveries[sender]
    pending.waits = (pending.waits or 0) + 1
    local wait = pending.waits
    C_Timer.After(ScubaSounds.Data.SyncedDiscoveriesQuiet, function()
        if pending.waits == wait then
            ScubaSounds:ReportSyncedDiscoveries(sender)
        end
    end)
end

-- "<player> logged in with N new sound discoveries:", like the login summary: a newly found trigger lists its heard
-- sounds, a trigger found before lists only its newly heard ones. Nothing if they brought nothing new
function ScubaSounds:ReportSyncedDiscoveries(sender)
    local pending = ScubaSounds.State.SyncedDiscoveries[sender]
    ScubaSounds.State.SyncedDiscoveries[sender] = nil
    if not pending then
        return
    end
    local links, seen = {}, {}
    for _, trigger in ipairs(ScubaSounds.Data.Triggers) do
        if ScubaSounds:IsTriggerFound(trigger) then
            local newTrigger = pending.triggers[trigger.id]
            local tabName = ScubaSounds:CategoryName(trigger.category)
            for _, sound in ipairs(trigger.sounds) do
                local key = sound .. ":" .. tabName
                if ScubaSounds:IsSoundHeard(sound) and (newTrigger or pending.sounds[sound]) and not seen[key] then
                    seen[key] = true
                    table.insert(links, ScubaSounds:DiscoveryLink(sound, tabName))
                end
            end
        end
    end
    if #links == 0 then
        return
    end
    local heading = ScubaSounds.Data.SyncedDiscoveriesHeading
    ScubaSounds:PrintAwayDiscoveries(links, {heading[1]:format(sender), heading[2]:format(sender)})
end

-- =================================================================
-- First Discoveries
-- =================================================================

-- Whether we set off this event: not a relay, and the death or the action (when it names one) is ours
function ScubaSounds:IsOwnContext(ctx)
    ctx = ctx or {}
    if ctx.relayedBy then
        return false
    end
    if ctx.guid then
        return ctx.guid == UnitGUID("player")
    end
    if ctx.sourceName then
        return ScubaSounds:IsOwnName(ctx.sourceName)
    end
    return true
end

-- One client posts each first discovery: whoever set it off, or for group-wide ones the group leader. Without a guild
-- it only shows in our own chat, so then everyone in the group sees the group-wide one. With "Send messages in guild"
-- off it's shown in our own chat and sent as a DISCOVERED message, for guildmates with the addon to show in theirs
function ScubaSounds:AnnounceDiscovery(trigger, sound, ctx)
    local character = ScubaSounds:FullName("player")
    if not character then
        return
    end
    local data = ScubaSounds.Data
    -- The tab of the trigger that played, since a sound can be in more than one
    local tabName = ScubaSounds:CategoryName(trigger.category)
    local function post(text, group)
        if IsInGuild() and not ScubaSounds_Options[ScubaSounds_SendGuildMessages] then
            ScubaSounds:ShowChatLocally(text, data.QuietDiscoverySuffix)
            -- Waits out lockdown as long as the chat line would have
            ScubaSounds:BroadcastToGuild(ScubaSounds_QuietDiscoveryCommand, {
                s = sound,
                tab = tabName,
                grp = group
            }, "ALERT", data.BlockedChatGiveUp)
        else
            ScubaSounds:SendChatWhenAllowed(text, "GUILD")
        end
    end
    if trigger.groupDiscovery and IsInGroup() then
        if UnitIsGroupLeader("player") or not IsInGuild() then
            local group = IsInRaid() and "raid" or "group"
            post(data.GroupDiscoveryMessage:format(group, sound, tabName), group)
        end
    elseif ScubaSounds:IsOwnContext(ctx) then
        post(data.DiscoveryMessage:format(character, sound, tabName))
    end
end

-- A guildmate's discovery that wasn't posted in guild chat, shown as the line it would have been (without the
-- suffix: our colour already sets it apart). Our own was shown when we sent it
ScubaSounds.GuildEvents[ScubaSounds_QuietDiscoveryCommand] = function(self, playerName, fields)
    local sound, tabName, group = fields.s, fields.tab, fields.grp
    if ScubaSounds:IsOwnName(playerName) or type(sound) ~= "string" or not ScubaSounds.Audio.SoundInfo[sound] or
        type(tabName) ~= "string" or ScubaSounds:IsOldDiscovery(sound, tabName) then
        return
    end
    local data = ScubaSounds.Data
    local text = (group == "raid" or group == "group") and data.GroupDiscoveryMessage:format(group, sound, tabName) or
                     data.DiscoveryMessage:format(playerName, sound, tabName)
    ScubaSounds:ShowChatLocally(text, "")
end

-- (play icon)[Sound (Tab tab)]: click previews the sound, shift-click opens that tab. The icon is part of the link
function ScubaSounds:DiscoveryLink(sound, tabName)
    local data = ScubaSounds.Data
    return "|c" .. data.DiscoveryLinkColor .. "|H" .. data.DiscoveryLinkType .. ":" .. sound .. ":" .. tabName .. "|h" ..
               data.DiscoveryLinkIcon .. "[" .. sound .. " (" .. tabName .. " tab)]|h|r"
end

-- The sound and tab name of one of our links ("addon:ScubaSounds:<sound>:<tab>"), or nil for any other link
function ScubaSounds:ParseDiscoveryLink(link)
    if issecretvalue(link) or type(link) ~= "string" then
        return nil
    end
    local prefix = ScubaSounds.Data.DiscoveryLinkType .. ":"
    if link:sub(1, #prefix) ~= prefix then
        return nil
    end
    return link:sub(#prefix + 1):match("^(%w+):(.+)$")
end

-- Shift-click on a sound: "[Sound (Tab tab)]" into the chat box being typed in, or a new one, like an item link
function ScubaSounds:LinkSoundInChat(sound, tabName)
    local text = ScubaSounds.Data.ChatSoundFormat:format(sound, tabName)
    local insertLink = ChatEdit_InsertLink or (ChatFrameUtil and ChatFrameUtil.InsertLink)
    if not (insertLink and insertLink(text)) then
        ChatFrame_OpenChat(text)
    end
end

-- What counts as discovered right before the login sync: found triggers and heard sounds
function ScubaSounds:SnapshotDiscoveries()
    local snapshot = {
        triggers = {},
        sounds = {}
    }
    for _, trigger in ipairs(ScubaSounds.Data.Triggers) do
        snapshot.triggers[trigger.id] = ScubaSounds:IsTriggerFound(trigger)
    end
    for sound in pairs(ScubaSounds.Audio.SoundInfo) do
        snapshot.sounds[sound] = ScubaSounds:IsSoundHeard(sound)
    end
    ScubaSounds.State.DiscoverySnapshot = snapshot
end

-- Everything discovered since the snapshot, as links in our own chat window. Nothing printed if there's nothing new
-- heading: one of the *Heading pairs (default: discovered while you were away)
function ScubaSounds:ReportNewDiscoveries(heading)
    local snapshot = ScubaSounds.State.DiscoverySnapshot
    if not snapshot then
        return
    end
    ScubaSounds.State.DiscoverySnapshot = nil
    local links, seen = {}, {}
    -- A newly found trigger lists its heard sounds; a trigger found before lists only sounds heard since
    for _, trigger in ipairs(ScubaSounds.Data.Triggers) do
        if ScubaSounds:IsTriggerFound(trigger) then
            local newTrigger = not snapshot.triggers[trigger.id]
            local tabName = ScubaSounds:CategoryName(trigger.category)
            for _, sound in ipairs(trigger.sounds) do
                local key = sound .. ":" .. tabName
                if ScubaSounds:IsSoundHeard(sound) and (newTrigger or not snapshot.sounds[sound]) and not seen[key] then
                    seen[key] = true
                    table.insert(links, ScubaSounds:DiscoveryLink(sound, tabName))
                end
            end
        end
    end
    if #links == 0 then
        return
    end
    ScubaSounds:PrintAwayDiscoveries(links, heading)
end

-- The login summary's lines, from a list of DiscoveryLinks
function ScubaSounds:PrintAwayDiscoveries(links, heading)
    local data = ScubaSounds.Data
    heading = heading or data.AwayDiscoveriesHeading
    local text = #links == 1 and heading[1] or heading[2]:format(#links)
    if #links > data.MaxListedDiscoveries then
        ScubaSounds:SendMessage(text:gsub(":$", ".") .. " " .. data.TooManyDiscoveriesNote)
        return
    end
    ScubaSounds:SendMessage(text)
    local perLine = data.NewDiscoveriesPerLine
    for i = 1, #links, perLine do
        DEFAULT_CHAT_FRAME:AddMessage("   " .. table.concat(links, ", ", i, math.min(i + perLine - 1, #links)))
    end
end

-- A message matching pattern (captures: before, sound, tab) as the part before followed by the sound's link, so
-- anything else the pattern matches after the sound is dropped; nil if it doesn't match
function ScubaSounds:LinkSoundAtEnd(message, pattern)
    local before, sound, tabName = message:match(pattern)
    if not sound or not ScubaSounds.Audio.SoundInfo[sound] then
        return nil
    end
    return before .. ScubaSounds:DiscoveryLink(sound, tabName)
end

-- Whether a "discovered a sound" line names something this client already knew had been found, well before now: a
-- guildmate whose sync hadn't finished (new to the guild, say) announcing an old find. The line only names the sound
-- and its tab, and a new trigger for a known sound posts it too, so the sound and every trigger in that tab playing it
-- must all be known. A real discovery's own record arrives with it, too recent to count
function ScubaSounds:IsOldDiscovery(sound, tabName)
    local earliest = ScubaSounds_Options.GuildEarliest
    local cutoff = GetServerTime() - ScubaSounds.Data.OldDiscoveryAge
    local function old(record)
        return type(record) == "table" and type(record.first) == "number" and record.first < cutoff
    end
    if not earliest or not old(earliest.sounds[sound]) then
        return false
    end
    local any = false
    for _, trigger in ipairs(ScubaSounds.Data.Triggers) do
        if ScubaSounds:CategoryName(trigger.category) == tabName and ScubaSounds:HasValue(trigger.sounds, sound) then
            any = true
            if not old(earliest.triggers[trigger.id]) then
                return false
            end
        end
    end
    return any
end

-- "<our name> discovered a sound: ..." as "<replacement>...": it's redundant in our own chat
function ScubaSounds:DropOwnDiscoveryName(text, replacement)
    local name = ScubaSounds:FullName("player")
    local prefix = name and name .. ScubaSounds.Data.DiscoveryWords
    if prefix and text:sub(1, #prefix) == prefix then
        return replacement .. text:sub(#prefix + 1)
    end
    return text
end

-- Every "[Sound (Tab tab)]" in a message as a link, skipping the brackets inside links already made
function ScubaSounds:LinkBracketedSounds(message)
    if not message:find("[", 1, true) then
        return message
    end
    return (message:gsub(ScubaSounds.Data.ChatSoundPattern, function(position, sound, tabName)
        local preceding = message:sub(position - 2, position - 1)
        if ScubaSounds.Audio.SoundInfo[sound] and preceding ~= "|t" and preceding ~= "|h" then
            return ScubaSounds:DiscoveryLink(sound, tabName)
        end
    end))
end

-- The game's "No player named '%s' is currently playing." about someone we whispered an addon message to recently. Each
-- whisper still queued to them would print it again, so they're paused too
function ScubaSounds:IsAddonWhisperError(message)
    if issecretvalue(message) or type(message) ~= "string" or not ERR_CHAT_PLAYER_NOT_FOUND_S then
        return false
    end
    local pattern = "^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", "(.+)") ..
                        "$"
    local name = message:match(pattern)
    if not name then
        return false
    end
    local key, state = name:lower(), ScubaSounds.State
    local whisperedAt = state.AddonWhisperTargets[key]
    if not whisperedAt or GetTime() - whisperedAt > ScubaSounds.Data.AddonWhisperErrorWindow then
        return false
    end
    state.OfflineWhisperTargets[key] = GetTime()
    return true
end

function ScubaSounds:SetUpDiscoveryLinks()
    local data = ScubaSounds.Data
    local function linkFilter(pattern)
        return function(_, _, message, ...)
            if issecretvalue(message) or type(message) ~= "string" then
                return false
            end
            if pattern == data.DiscoveryLinkPattern then
                local _, sound, tabName = message:match(pattern)
                if sound and ScubaSounds:IsOldDiscovery(sound, tabName) then
                    return true -- hidden
                end
            end
            local linked = ScubaSounds:LinkSoundAtEnd(message, pattern)
            if not linked then
                return false
            end
            return false, ScubaSounds:DropOwnDiscoveryName(linked, data.OwnDiscoveryWords), ...
        end
    end
    ChatFrame_AddMessageEventFilter("CHAT_MSG_GUILD", linkFilter(data.DiscoveryLinkPattern))
    -- Whispers received, and our own sent ones
    ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER", linkFilter(data.WhisperLinkPattern))
    ChatFrame_AddMessageEventFilter("CHAT_MSG_WHISPER_INFORM", linkFilter(data.WhisperLinkPattern))
    -- "[Sound (Tab tab)]" anywhere in a message, skipping the brackets inside links made above
    local function bracketFilter(_, _, message, ...)
        if issecretvalue(message) or type(message) ~= "string" then
            return false
        end
        return false, ScubaSounds:LinkBracketedSounds(message), ...
    end
    for _, event in ipairs(data.ChatSoundEvents) do
        ChatFrame_AddMessageEventFilter(event, bracketFilter)
    end
    ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, message)
        return ScubaSounds:IsAddonWhisperError(message)
    end)
    if EventRegistry then
        EventRegistry:RegisterCallback("SetItemRef", function(_, link)
            local sound, tabName = ScubaSounds:ParseDiscoveryLink(link)
            if not sound then
                return
            end
            -- Shift opens the tab, ctrl opens it and plays, a plain click plays
            if IsShiftKeyDown() or IsControlKeyDown() then
                ScubaSounds:ShowOptionsTab(tabName, sound)
            end
            if not IsShiftKeyDown() and ScubaSounds.Audio.SoundInfo[sound] then
                ScubaSounds:PreviewSound(sound)
            end
        end, ScubaSounds)
    end
    -- Hovering one says what clicking does, since chat links get no other hover feedback
    local function onEnter(self, link)
        local sound, tabName = ScubaSounds:ParseDiscoveryLink(link)
        if not sound then
            return
        end
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
        -- The same as the sound's tooltip in the options window, then what clicking does
        local category
        for _, c in ipairs(data.Categories) do
            if c.name == tabName then
                category = c
            end
        end
        if category and ScubaSounds.Audio.SoundInfo[sound] then
            ScubaSounds:AddSoundTooltipLines(sound, category)
        else
            GameTooltip:AddLine(sound, 1, 1, 1)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click to play", 0.5, 0.85, 1)
        GameTooltip:AddLine("Shift-click to open the " .. tabName .. " tab", 0.5, 0.85, 1)
        GameTooltip:AddLine("Ctrl-click to open the tab and play", 0.5, 0.85, 1)
        GameTooltip:Show()
        self.ScubaSoundsLinkTooltip = true
    end
    local function onLeave(self)
        if self.ScubaSoundsLinkTooltip then
            self.ScubaSoundsLinkTooltip = nil
            GameTooltip:Hide()
        end
    end
    for i = 1, NUM_CHAT_WINDOWS do
        local chatFrame = _G["ChatFrame" .. i]
        if chatFrame then
            chatFrame:HookScript("OnHyperlinkEnter", onEnter)
            chatFrame:HookScript("OnHyperlinkLeave", onLeave)
        end
    end
end

-- =================================================================
-- Group Relays
-- =================================================================

-- Other clients can't see this player's casts, auras or death, so triggers marked relay/together send their
-- addon event to the group: RELAY:<sender>:e=<event>;spellId=... Receivers fire it with the sender as the source.
function ScubaSounds:EncodeRelay(event, ctx)
    local fields = {
        e = event
    }
    for key in pairs(ScubaSounds.Data.RelayedFields) do
        fields[key] = ctx[key]
    end
    return ScubaSounds_RelayCommand .. ":" .. ScubaSounds:FullName("player") .. ":" .. ScubaSounds:EncodeFields(fields)
end

function ScubaSounds:RelayToGroup(event, ctx)
    if not IsInGuild() or not IsInGroup() then
        return
    end
    -- Not retried through chat lockdown (boss encounters); the sender still hears it locally
    ScubaSounds:SendAddonMessage(ScubaSounds:EncodeRelay(event, ctx), "GUILD", nil, nil, 0, "ALERT")
end

-- For sounds the group should hear at the same moment: the sender plays only once the message goes out.
-- Messages are blocked during boss encounters, so keep retrying until the lockdown lifts.
function ScubaSounds:RelayToGroupTogether(event, ctx, play)
    if not IsInGuild() or not IsInGroup() then
        play()
        return
    end
    ScubaSounds:SendGuildMessage(ScubaSounds:EncodeRelay(event, ctx), play, "ALERT")
end

function ScubaSounds:HandleRelay(playerName, payload)
    -- Sender already played it locally; only group members should hear it, like the combat log range
    local sourceUnit = ScubaSounds:GroupUnitForName(playerName)
    if ScubaSounds:EqualsIgnoreCase(playerName, ScubaSounds:FullName("player")) or not sourceUnit then
        return
    end
    local ctx = ScubaSounds:ParseFields(payload)
    local event = ctx.e
    if not ScubaSounds.Data.RelayedEvents[event] then
        return
    end
    ctx.e = nil
    ctx.sourceName = playerName
    ctx.sourceUnit = sourceUnit
    ctx.relayedBy = playerName
    ScubaSounds:Fire(event, ctx)
end
