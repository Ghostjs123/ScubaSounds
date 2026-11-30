"""Our aura checks on UNIT_AURA: at most once every AuraCheckInterval (a burst runs once straight away and once more
when the interval is up), sharing one read of our buffs and one of our debuffs, and still seeing what the burst
changed (a buff gained, Blind landing)."""
import os, sys, lupa
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from addon_files import addon_lua_files, addon_path
addon = addon_path()
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "extract_addon_data.py")).read().split("lua.execute(r'''")[1].split("''')")[0])
lua.execute("SECRET = {}; issecretvalue = function(v) return v == SECRET end")
for name in addon_lua_files(addon):
    lua.execute(open(os.path.join(addon, name), encoding="utf-8").read())
print(lua.execute(r'''
local S = ScubaSounds
S:InitOptions()
local out = {}
local now, timers = 1000, {}
GetTime = function() return now end
C_Timer = {After = function(seconds, f) table.insert(timers, {at = now + seconds, f = f}) end}
local function wait(seconds)
  now = now + seconds
  local due = {}
  for i = #timers, 1, -1 do
    if timers[i].at <= now then table.insert(due, table.remove(timers, i)) end
  end
  for _, t in ipairs(due) do t.f() end
end
local buffs, debuffs, reads = {}, {}, {}
C_UnitAuras = {
  GetAuraDataByIndex = function(unit, i, filter)
    if unit ~= "player" then return nil end
    if i == 1 then reads[filter] = (reads[filter] or 0) + 1 end
    return (filter == "HARMFUL" and debuffs or buffs)[i]
  end,
  GetPlayerAuraBySpellID = function() return nil end
}
UnitIsDeadOrGhost = function() return false end
UnitIsCharmed = function() return false end
UnitIsPlayer = function() return true end
IsMounted = function() return false end
local fired = {}
S.Fire = function(_, event, ctx)
  if event == "AuraGained" or event == "Blinded" then
    table.insert(fired, event .. (ctx and ctx.name and (" " .. ctx.name) or ""))
  end
end
local runs = 0
local check = S.CheckPlayerAuras
S.CheckPlayerAuras = function(self) runs = runs + 1; return check(self) end
local function result(label)
  table.insert(out, string.format("%s: %d run(s), %d buff read(s), %d debuff read(s), fired [%s]", label, runs,
    reads.HELPFUL or 0, reads.HARMFUL or 0, table.concat(fired, ", ")))
  runs, reads, fired = 0, {}, {}
end
local function aura() S.Events:UNIT_AURA("player") end

buffs = {{name = "Arcane Intellect", spellId = 1459, duration = 1800, expirationTime = now + 1800}}
aura()
result("one change")

wait(1)
aura(); aura(); aura(); aura(); aura()
result("a burst of five")
buffs[2] = {name = "Power Word: Fortitude", spellId = 1243, duration = 1800, expirationTime = now + 1800}
debuffs = {{name = "Blind", spellId = 2094, sourceUnit = "party1"}}
aura(); aura()
result("more in the same moment")
wait(S.Data.AuraCheckInterval)
result("when the interval is up")

wait(1)
aura()
S.Events:UNIT_AURA("target")
result("someone else's auras")
return table.concat(out, "\n")
'''))
