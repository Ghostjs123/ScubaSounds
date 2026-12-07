import os, sys, lupa
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from addon_files import addon_lua_files, addon_path
addon = addon_path()
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "extract_addon_data.py")).read().split("lua.execute(r'''")[1].split("''')")[0])
lua.execute("SECRET = {}; issecretvalue = function(v) return v == SECRET end")
lua.execute(r"""
LOOT_ITEM_SELF = "You receive loot: %s."
LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
LOOT_ITEM_PUSHED_SELF = "You receive item: %s."
LOOT_ITEM_PUSHED_SELF_MULTIPLE = "You receive item: %sx%d."
""")
for name in addon_lua_files(addon):
    lua.execute(open(os.path.join(addon, name), encoding="utf-8").read())
print(lua.execute(r'''
local S = ScubaSounds
S:InitOptions()
local out, now, me = {}, 1000, "Me-X"
GetTime = function() return now end
GetServerTime = function() return now end
C_Timer = {After = function() end}
IsInInstance = function() return false, "none" end
IsInGuild = function() return true end
ScubaSounds_Options[ScubaSounds_SendGuildMessages] = true
S.IsHiddenSecret = function() return false end
S.ShouldPlay = function() return true end
local heard, sent
S.PlaySound = function(_, s) table.insert(heard, s) return true end
S.RecordSoundHeard = function() end
S.AnnounceDiscovery = function() end
S.BroadcastPlayed = function() end
S.SendMessage = function() end
S.SendGuildMessage = function(_, m) table.insert(sent, m) end
S.FullName = function() return me end
S.IsOwnName = function(_, n) return n == me end
S.IsItemLinkEnchanted = function() return false end
S.State.TradeOpen, S.State.MailOpen, S.State.TradeOrMailClosedAt = false, false, -1000
C_Item.GetItemQualityByID = function() return 2 end
local BIG, WOMP = "13468", "12799" -- Black Lotus, Large Opal
local function link(id) return "|cff1eff00|Hitem:" .. id .. "::::::::60:::::|h[Item " .. id .. "]|h|r" end
local function result(what)
  table.insert(out, what .. ": heard " .. (#heard > 0 and table.concat(heard, ", ") or "nothing") ..
    ", sent " .. (#sent > 0 and "a guild message" or "nothing"))
end
local function each(state)
  now = now + 120; heard, sent = {}, {}
  S:HandleLoot("You receive loot: " .. link(BIG) .. ".")
  result("our big item (" .. state .. ")")
  now = now + 120; heard, sent = {}, {}
  S:HandleAddonMessage(ScubaSounds_ADDON_PREFIX, ScubaSounds_LegendaryReceivedCommand .. ":Mate-X:" .. link(BIG))
  result("a guildmate's big item (" .. state .. ")")
  now = now + 120; heard, sent = {}, {}
  S:HandleLoot("You receive loot: " .. link(WOMP) .. ".")
  result("our womp womp item (" .. state .. ")")
end
each("ticked")
-- Several at once: the count goes in the guild message, and guildmates print it
local printed = {}
S.SendMessage = function(_, m) table.insert(printed, (m:gsub("|", "!"))) end
for _, loot in ipairs({link(BIG) .. "x4.", link(BIG) .. ".", link(BIG) .. "x1."}) do
  now = now + 120; heard, sent = {}, {}
  S:HandleLoot("You receive loot: " .. loot)
  table.insert(out, "sent: " .. sent[1]:gsub("|", "!"))
  S:HandleAddonMessage(ScubaSounds_ADDON_PREFIX, sent[1]:gsub("^(%w+):[^:]+", "%1:Mate-X"))
  table.insert(out, "a guildmate prints: " .. printed[#printed])
end
S.SendMessage = function() end
-- The mailbox and trades: nothing taken from them counts, looted or received. Forever never fires MAIL_CLOSED; the
-- mailbox closing ends its interaction (PLAYER_INTERACTION_MANAGER_FRAME_HIDE), and the game is asked whether it's
-- still open
Enum = {PlayerInteractionType = {MailInfo = 17, TradePartner = 1, Merchant = 5}}
local atMailbox = true
C_PlayerInteractionManager = {IsInteractingWithNpcOfType = function(t) return t == 17 and atMailbox end}
local function sentFor(line)
  now = now + 120; heard, sent = {}, {}
  S:HandleLoot(line)
  return #sent > 0 and "sent" or "nothing"
end
S.Events:MAIL_SHOW()
table.insert(out, "at the mailbox, looted: " .. sentFor("You receive loot: " .. link(BIG) .. "."))
table.insert(out, "at the mailbox, received: " .. sentFor("You receive item: " .. link(BIG) .. "."))
S.Events:PLAYER_INTERACTION_MANAGER_FRAME_HIDE(5)
table.insert(out, "a vendor closed, still at the mailbox: " .. sentFor("You receive loot: " .. link(BIG) .. "."))
S.Events:PLAYER_INTERACTION_MANAGER_FRAME_HIDE(17)
table.insert(out, "mailbox closed, mined one: " .. sentFor("You receive loot: " .. link(BIG) .. "."))
S.Events:MAIL_SHOW()
atMailbox = false
table.insert(out, "mailbox closed without a close event, mined one: " .. sentFor("You receive loot: " .. link(BIG) .. "."))
S.Events:TRADE_SHOW()
table.insert(out, "trading: " .. sentFor("You receive loot: " .. link(BIG) .. "."))
now = now + 120
S.Events:TRADE_CLOSED()
now = now + 0.5; heard, sent = {}, {}
S:HandleLoot("You receive item: " .. link(BIG) .. ".")
table.insert(out, "half a second after the trade closed: " .. (#sent > 0 and "sent" or "nothing"))
table.insert(out, "received a stack (no period): " .. sentFor("You receive item: " .. link(BIG) .. "x2"))
Enum, C_PlayerInteractionManager = nil, nil
ScubaSounds_Options.NotableLootOff[BIG] = true
ScubaSounds_Options.NotableLootOff[WOMP] = true
each("unticked")
return table.concat(out, "\n")
'''))
