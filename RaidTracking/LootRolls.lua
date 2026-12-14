-- ScubaSounds: who rolled Need or Greed on what, from the roll lines in loot chat. Every group member sees every roll
-- line, then "Name won: [item]" and "Name receives loot: [item]", so the dungeon and raid recorders look up the
-- winner's roll here when they write the loot.
-- The client's loot strings vary: older ones print "Need Roll - 54 for [item] by Name", newer ones (Forever) put a
-- "|HlootHistory:..|h[Loot]|h: " link in front, may number their placeholders ("%2$s"), link the player's name, and can
-- print only the compact won line ("Name won: [item] (Need - 54)"). Each line counts: choosing ("Name has selected
-- Need for: [item]"), the roll and the compact won line
ScubaSounds = ScubaSounds or {}
local LootRolls = {}
ScubaSounds.LootRolls = LootRolls

local NameKey = ScubaSounds.RaidEntries.NameKey
local issecretvalue = issecretvalue or function()
    return false
end

local WINDOW = 60 -- seconds a roll line is remembered: they come out together, just before the won line

-- {global string name, roll type, whether it's about the player (no name in it)}
local LINES = {{"LOOT_ROLL_YOU_WON_NO_SPAM_NEED", "need", true}, {"LOOT_ROLL_YOU_WON_NO_SPAM_GREED", "greed", true},
               {"LOOT_ROLL_WON_NO_SPAM_NEED", "need"}, {"LOOT_ROLL_WON_NO_SPAM_GREED", "greed"},
               {"LOOT_ROLL_NEED_SELF", "need", true}, {"LOOT_ROLL_GREED_SELF", "greed", true},
               {"LOOT_ROLL_NEED", "need"}, {"LOOT_ROLL_GREED", "greed"}, {"LOOT_ROLL_ROLLED_NEED_ROLE_BONUS", "need"},
               {"LOOT_ROLL_ROLLED_NEED", "need"}, {"LOOT_ROLL_ROLLED_GREED", "greed"}}

local LOOT_HISTORY_LINK = "|HlootHistory:[^|]*|h.-|h:?%s*"

local function Escape(text)
    return (text:gsub("[%(%)%.%+%-%*%?%[%]%^%$%%]", "%%%0"))
end

-- A loot string as a pattern capturing every placeholder ("%s", "%d", "%2$s"), without the loot history link. The
-- captures are told apart by what they hold (see LootRolls.Captures), so numbered placeholders' order doesn't matter
function LootRolls.Pattern(format)
    if type(format) ~= "string" then
        return nil
    end
    format = format:gsub(LOOT_HISTORY_LINK, "")
    local parts, i = {"^"}, 1
    while true do
        local s, e, kind = format:find("%%%d*%$?([sd])", i)
        if not s then
            break
        end
        table.insert(parts, Escape(format:sub(i, s - 1)))
        table.insert(parts, kind == "d" and "(%d+)" or "(.-)")
        i = e + 1
    end
    table.insert(parts, Escape(format:sub(i)))
    table.insert(parts, "$")
    return table.concat(parts)
end

local patterns -- {pattern, roll type, self}

-- Built from the client's strings; again in tests after they change them
function LootRolls.BuildPatterns()
    patterns = {}
    for _, line in ipairs(LINES) do
        local pattern = LootRolls.Pattern(_G[line[1]])
        if pattern then
            table.insert(patterns, {pattern, line[2], line[3]})
        end
    end
end
LootRolls.BuildPatterns()

-- A loot line without its loot history link
function LootRolls.Strip(text)
    return (text:gsub(LOOT_HISTORY_LINK, ""))
end

-- A player link or colored name as plain text
local function PlainName(text)
    return (text:gsub("|Hplayer:[^|]*|h%[?([^%]|]*)%]?|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", "")
        :gsub("|r", ""))
end

-- The item link and the player's name among a line's captures (the rest are numbers)
function LootRolls.Captures(...)
    local link, name
    for i = 1, select("#", ...) do
        local value = select(i, ...)
        if value:find("|Hitem:", 1, true) then
            link = link or value
        elseif not value:match("^%d+$") and value ~= "" then
            name = name or PlainName(value)
        end
    end
    return link, name
end

local rolls = {} -- name key .. ":" .. item ID -> {type, time}

-- The player's name when a roll line says "You" instead
local function RollerKey(name)
    if not name or name == YOU then
        return NameKey(ScubaSounds:FullName("player"))
    end
    return NameKey(name)
end

local function Remember(key, itemId, rollType)
    local slot = key .. ":" .. itemId
    local now = GetTime()
    local old = rolls[slot]
    -- Two copies of an item rolled on at once: Need beats Greed, so a Need on either is how it was won
    if not (old and old.type == "need" and rollType == "greed" and now - old.time <= WINDOW) then
        rolls[slot] = {
            type = rollType,
            time = now
        }
    end
end

-- A loot chat line: remembered if it's a Need or Greed choice, roll or win
function LootRolls.Note(text)
    if issecretvalue(text) or type(text) ~= "string" then
        return
    end
    text = LootRolls.Strip(text)
    for _, line in ipairs(patterns) do
        local captures = {text:match(line[1])}
        if #captures > 0 then
            local link, name = LootRolls.Captures(unpack(captures))
            local itemId = link and tonumber(link:match("item:(%d+)"))
            if itemId then
                local key = RollerKey(not line[3] and name or nil)
                if key then
                    Remember(key, itemId, line[2])
                end
                return
            end
        end
    end
end

-- "need" or "greed" when name rolled on the item in the last minute, else nil
function LootRolls.Of(name, itemId)
    local key = name and RollerKey(name)
    local roll = key and itemId and rolls[key .. ":" .. itemId]
    if roll and GetTime() - roll.time <= WINDOW then
        return roll.type
    end
    return nil
end
