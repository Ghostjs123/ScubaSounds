"""Each sound tab's search box: filters the grid as you type (sound names, or the text of triggers already
discovered, never a secret's), lays the matches out from the top, says when nothing matches, and gives way to a
linked sound it hides."""
import os, sys, lupa
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from addon_files import addon_lua_files, addon_path, options_files
addon = addon_path()
lua = lupa.LuaRuntime(unpack_returned_tuples=True)
lua.execute(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "extract_addon_data.py")).read().split("lua.execute(r'''")[1].split("''')")[0])
lua.execute("SECRET = {}; issecretvalue = function(v) return v == SECRET end")
for name in addon_lua_files(addon):
    lua.execute(open(os.path.join(addon, name), encoding="utf-8").read())
lua.execute(r'''
local function widget()
  local w = {points = {}, vscroll = 0, alpha = 1}
  setmetatable(w, {__index = function(t, k)
    if k == "shown" or k == "playing" or k == "ScrollBar" or k == "Glow" or k == "PulsesLeft" or k == "Pulse" or k == "RowSpots" or k == "Grid" or k == "Scroll" or k == "Category" or k == "Triggers" or k == "Sound" or k == "Checkboxes" or k == "EditBoxes" or k == "Labels" or k == "Names" or k == "CategoryCheckbox" then return nil end
    if k == "SetPoint" then return function(self, ...) self.points = {...} end end
    if k == "ClearAllPoints" then return function(self) self.points = {} end end
    if k == "GetStringWidth" then return function() return 60 end end
    if k == "GetHeight" then return function(self) return self.h or 300 end end
    if k == "SetHeight" then return function(self, v) self.h = v end end
    if k == "GetFrameLevel" then return function() return 3 end end
    if k == "GetVerticalScroll" then return function(self) return self.vscroll end end
    if k == "SetVerticalScroll" then return function(self, v) self.vscroll = v end end
    if k == "GetVerticalScrollRange" then return function(self) return 400 end end
    if k == "Show" then return function(self) self.shown = true end end
    if k == "Hide" then return function(self) self.shown = false end end
    if k == "SetShown" then return function(self, v) self.shown = v end end
    if k == "Play" then return function(self) self.playing = true end end
    if k == "Stop" then return function(self) self.playing = false end end
    if k == "SetLooping" then return function(self, v) self.looping = v end end
    if k == "looping" or k == "hookOnHide" then return nil end
    if k == "SetScript" then return function(self, n, f) self[n] = f end end
    if k == "HookScript" then return function(self, n, f) self["hook" .. n] = f end end
    if k == "GetName" then return function() return "W" end end
    if k:match("^Create") then return function() return widget() end end
    return function() end
  end})
  return w
end
CreateFrame = function() return widget() end
''')
for _f in options_files(addon):
    lua.execute(open(_f, encoding="utf-8").read())
print(lua.execute(r"""
local S = ScubaSounds
S:InitOptions()
local out, timers = {}, {}
C_Timer = {After = function(_, f) table.insert(timers, f) end}
local function flush() local t = timers; timers = {}; for _, f in ipairs(t) do f() end end
ScubaSoundsOptionsFrame = CreateFrame()
local function categoryById(id)
  for _, c in ipairs(S.Data.Categories) do if c.id == id then return c end end
end
local function shown(page, label)
  local names = {}
  for _, item in ipairs(page.Items) do
    if item.cell.Matches then
      table.insert(names, table.concat(item.sounds, "+") .. "@" .. math.floor((item.cell.X - 24) / 228) .. ":" .. string.format("%d", -1 - item.cell.Y))
    end
  end
  table.insert(out, string.format("%s: %d of %d shown, grid height %d, no matches %s, scroll %d\n  %s", label, #names,
    #page.Items, page.Grid.h, tostring(page.NoMatches.shown), page.Scroll.vscroll, table.concat(names, ", ")))
end
local function search(page, text)
  page.Search.text = text
  page.Search.OnTextChanged(page.Search, true)
  flush()
end
page = S:CreateCategoryPage(CreateFrame(), categoryById("Loot"))
page.Search.GetText = function(self) return self.text end
page.Scroll.h = 300
shown(page, "Loot, no search")
page.Scroll.vscroll = 50
search(page, "DOWN")
shown(page, "by name, any case")
search(page, "disappointing")
shown(page, "by a secret trigger's text")
ScubaSounds_Options.TriggersHeard["Me"] = {WompLoot = true}
search(page, "disappointing")
shown(page, "by a discovered trigger's text")
search(page, "  zzz  ")
shown(page, "nothing")
search(page, "")
shown(page, "emptied")

local levels = S:CreateCategoryPage(CreateFrame(), categoryById("LevelUps"))
levels.Search.GetText = function(self) return self.text end
levels.Scroll.h = 300
search(levels, "zug")
shown(levels, "Level Ups, one group's rows")
S:HighlightSound(levels, "AddonComplete")
flush()
shown(levels, "linking a sound the search hides empties it")
table.insert(out, "glow at y " .. levels.Grid.Glow.points[5] .. " = the row's " .. levels.RowSpots.AddonComplete.y)
return table.concat(out, "\n")
"""))
