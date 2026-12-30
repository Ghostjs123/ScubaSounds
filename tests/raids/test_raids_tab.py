"""The Raids tab (UI/RaidsTab.lua, UI/PopupMenu.lua) on the fake game's real raid stack, with stand-in UI frames that
record their text, scripts and points. Drives it like a person: open lockouts and bosses, filter, hover an item, and
use the officer menus, checking the entries those write and what the tab shows after."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wow_fake import lua_to_python  # noqa: E402
from testkit import test, check, run  # noqa: E402
from tab_env import Tab, a_night, strip_colors  # noqa: E402
import scenes as rec  # noqa: E402


@test
def no_raids_yet_says_so():
    tab = Tab()
    shown = tab.shown()
    check(shown.startswith("E No raids recorded yet"), shown)


@test
def a_lockout_opens_to_attendance_roles_bosses_and_outcomes():
    tab = Tab()
    a_night(tab)
    shown = tab.shown()
    # Live: we're still inside (our own presence span is open)
    check(shown.startswith("H Molten Core · ") and "| Live · 2 bosses · 9 present · 1 inside now | Sync" in shown, shown)
    tab.click_header()
    shown = tab.shown()
    lines = shown.split("\n")
    check(lines[1].startswith("L Present: Bear Mon, Dee Chanter, Kay Mon"), lines[1])
    check("Pug Person" not in lines[1], "a pug counted as present")
    check(lines[2] == "L Disenchanters: Dee Chanter", lines[2])
    check("B Magmadar" in shown, "no boss line:\n" + shown)
    check("I Item %d | Bear Mon" % rec.SULF in shown, shown)
    check("I Item %d | Pug Person (pug)" % rec.TALIS in shown, shown)
    print("    " + shown.replace("\n", "\n    "))


@test
def bosses_collapse_and_show_their_count():
    tab = Tab()
    a_night(tab)
    tab.refresh()
    tab.click_header()
    tab.refresh()
    tab.c.run("local b = ScubaSounds.UI.Raids.bosses.used[1]; b.scripts.OnClick(b)")
    shown = tab.shown()
    check("B Magmadar (2)" in shown and "I Item" not in shown, shown)


@test
def the_filters():
    tab = Tab()
    a_night(tab)
    old = tab.c.eval("NOW") - 150 * 86400
    tab.c.run('ScubaSounds.Ledger:Write("kill", {r = "Onyxia\'s Lair", l = 999, e = 1084, b = "Onyxia"}, %d)' % old)
    tab.c.step(1)
    check("Onyxia" not in tab.shown(), "an old raid shows with Last 4 months only")
    tab.c.run("RECENT_BOX.onToggle(false)")
    check("Onyxia's Lair" in tab.shown(), "the old raid didn't show")
    tab.c.run("ScubaSounds.UI.Raids.filter.scripts.OnClick(ScubaSounds.UI.Raids.filter)")
    tab.choose("Onyxia's Lair")
    shown = tab.shown()
    check("Molten Core" not in shown and "Onyxia's Lair" in shown, shown)
    check(tab.c.eval("ScubaSounds.UI.Raids.filter.text") == "Onyxia's Lair", "filter button text")


@test
def hovering_an_item_shows_where_it_dropped_and_went():
    tab = Tab()
    a_night(tab)
    tab.refresh()
    tab.click_header()
    tab.refresh()
    tab.c.run("local r = ScubaSounds.UI.Raids.items.used[1]; r.scripts.OnEnter(r)")
    lines = list(lua_to_python(tab.c.eval("TOOLTIP_LINES")))
    check(lines[2] == "Dropped by Magmadar" and lines[3] == "|cffc79c6eBear Mon|r", lines)
    check(lines[4].startswith("Seen drop by 9 guild members"), lines)
    check(lines[-1] == "Right-click for officer actions", lines)


@test
def a_roll_win_shows_need_or_greed_after_the_item_and_in_its_tooltip():
    tab = Tab()
    c = tab.c
    rec.kill_boss(c)
    c.run('QUALITY[%d] = 4' % rec.SULF)
    c.run('ScubaSounds.Ledger:Write("drop", {r = "%s", l = %d, x = "r1:%d", i = %d, m = {"Bear Mon"}})' % (
        rec.MC, rec.LOCKOUT, rec.SULF, rec.SULF))
    c.run('ScubaSounds.Ledger:Write("recv", {r = "%s", l = %d, i = %d, v = "roll", p = "Bear Mon", n = "greed"})' % (
        rec.MC, rec.LOCKOUT, rec.SULF))
    c.step(1)
    tab.refresh()
    tab.click_header()
    shown = tab.shown()
    check("I Item %d  Greed | Bear Mon" % rec.SULF in shown.split("\n"), shown)
    tab.c.run("local r = ScubaSounds.UI.Raids.items.used[1]; r.scripts.OnEnter(r)")
    lines = list(lua_to_python(tab.c.eval("TOOLTIP_LINES")))
    check(lines[3] == "|cffc79c6eBear Mon|r" and lines[4] == "Won on a Greed roll", lines)


@test
def officers_set_a_winner_mark_disenchanted_and_delete():
    tab = Tab()
    a_night(tab)
    tab.refresh()
    tab.click_header()
    tab.refresh()
    right_click = "local r = ScubaSounds.UI.Raids.items.used[%d]; r.scripts.OnClick(r, 'RightButton')"
    tab.c.run(right_click % 1)
    tab.choose("Set winner...")
    tab.choose("Scuba Fish")
    tab.c.step(1)
    check("I Item %d | Scuba Fish" % rec.SULF in tab.shown(), tab.shown())
    tab.c.run(right_click % 2)
    tab.choose("Disenchanted (")  # the one designated disenchanter: one click
    tab.c.step(1)
    check("I Item %d | Disenchanted (Dee Chanter)" % rec.TALIS in tab.shown(), tab.shown())
    tab.c.run(right_click % 1)
    tab.choose("Delete drop")
    popup = tab.c.eval("POPUPS[1]")
    check(popup.which == "SCUBASOUNDS_DELETE_DROP", "no confirmation")
    tab.c.eval('function(p) StaticPopupDialogs[p.which].OnAccept(nil, p.data) end')(popup)
    tab.c.step(1)
    check("Item %d" % rec.SULF not in tab.shown(), tab.shown())
    fixes = [e[2] for e in tab.c.entries("fix")]
    check([f["s"] for f in fixes] == ["won", "de"] and fixes[0]["p"] == "Scuba Fish", "fixes %r" % fixes)
    check(len(tab.c.entries("del")) == 1, "no delete entry")


@test
def officers_change_attendance():
    tab = Tab()
    a_night(tab)
    tab.refresh()
    tab.click_header()
    tab.refresh()
    tab.c.run("local l = ScubaSounds.UI.Raids.lines.used[1]; l.scripts.OnClick(l)")
    tab.choose("Remove someone...")
    tab.choose("Raider Ten")
    tab.c.step(1)
    check("Raider Ten" not in tab.shown().split("\n")[1], tab.shown())
    check("8 present" in tab.shown(), tab.shown())


@test
def officers_add_a_drop():
    tab = Tab()
    a_night(tab)
    tab.refresh()
    tab.click_header()
    tab.refresh()
    tab.c.run("local b = ScubaSounds.UI.Raids.addButtons.used[1]; b.scripts.OnClick(b)")
    tab.refresh()
    form = "ScubaSounds.UI.Raids.addForm"
    check(tab.c.eval(form + ".shown"), "the form didn't open")
    tab.c.run("ScubaSounds.UI.Raids.addBox.text = Link(19019)")
    tab.c.run(form + ".Boss.scripts.OnClick(%s.Boss)" % form)
    tab.choose("Trash")
    tab.c.run("for _, f in ipairs(UI_FRAMES) do if f.parent == %s and f.text == 'Add' then f.scripts.OnClick(f) end end" % form)
    tab.c.step(1)
    drops = [e[2] for e in tab.c.entries("drop") if e[2].get("a")]
    check(len(drops) == 1 and drops[0]["i"] == 19019 and drops[0]["g"] == "Trash", "added %r" % drops)
    shown = tab.shown()
    check("B Trash" in shown and "I Item 19019 | Not recorded" in shown, shown)


@test
def non_officers_get_no_officer_actions():
    tab = Tab(rank=3)
    a_night(tab)
    tab.refresh()
    tab.click_header()
    tab.refresh()
    tab.c.run("local r = ScubaSounds.UI.Raids.items.used[1]; r.scripts.OnClick(r, 'RightButton')")
    check(tab.menu() == "", "a menu opened")
    check(tab.c.eval("#ScubaSounds.UI.Raids.addButtons.used") == 0, "an Add drop button")
    tab.c.run("local r = ScubaSounds.UI.Raids.items.used[1]; r.scripts.OnEnter(r)")
    lines = list(lua_to_python(tab.c.eval("TOOLTIP_LINES")))
    check("Right-click for officer actions" not in lines, lines)


@test
def the_lockout_sync_button_asks_the_guild():
    tab = Tab()
    a_night(tab)
    tab.refresh()
    tab.c.run("SENT = {}")
    tab.c.run("local h = ScubaSounds.UI.Raids.headers.used[1]; h.Sync.scripts.OnClick(h.Sync)")
    check("| Asked" in tab.shown(), tab.shown())
    tab.c.step(2)
    check(tab.c.eval("#SENT") > 0, "nothing sent")
    tab.c.step(16)
    check("| Sync" in tab.shown(), tab.shown())


@test
def a_raid_goes_quiet_once_everyone_leaves_and_15_minutes_pass():
    tab = Tab()
    a_night(tab)
    check("Live" in tab.shown().split("\n")[0], "not live while inside")
    tab.c.run('INSTANCE = {name = "Orgrimmar", type = "none"}')
    tab.c.fire("ZONE_CHANGED_NEW_AREA")
    tab.c.step(1)
    header = tab.shown().split("\n")[0]
    check("Live" in header and "inside now" not in header, "just left: still Live, nobody inside: " + header)
    tab.c.step(16 * 60)
    check("Live" not in tab.shown().split("\n")[0], "still Live after going quiet")


@test
def inside_a_live_raid_is_whoever_the_tab_counts_inside_now():
    tab = Tab()
    a_night(tab)

    def inside(name):
        return tab.c.eval('ScubaSounds.Raids:IsInsideLiveRaid("%s")' % name)

    # Only our own client wrote presence here, so only we're inside
    check(inside("Kay Mon") and inside("Kay-Mon"), "not inside while the tab says 1 inside now")
    check(not inside("Bear Mon"), "present tonight, but no open span, counted as inside")
    # The sample never stands in for the guild's raids
    tab.c.run("ScubaSounds.Raids:SetSample(true)")
    check(inside("Kay Mon") and not inside("Raider Seven"), "the sample changed who's inside")
    tab.c.run("ScubaSounds.Raids:SetSample(false)")
    tab.c.run('INSTANCE = {name = "Orgrimmar", type = "none"}')
    tab.c.fire("ZONE_CHANGED_NEW_AREA")
    tab.c.step(1)
    check(not inside("Kay Mon"), "still inside after leaving")


@test
def a_drop_arriving_while_the_tab_is_open_lights_up_for_a_few_seconds():
    tab = Tab()
    a_night(tab)
    tab.c.run("OFFICER_PAGE = nil; PAGE.shown = true")
    tab.click_header()
    tab.refresh()
    glowing = "(function() local n = 0 for _, r in ipairs(ScubaSounds.UI.Raids.items.used) do if r.Glow.shown then n = n + 1 end end return n end)()"
    check(tab.c.eval(glowing) == 0, "something lit up on opening")
    tab.c.run('ScubaSounds.Ledger:Write("drop", {r = "Molten Core", l = 424242, x = "r99:19019", i = 19019})')
    tab.c.step(1)
    tab.refresh()
    check(tab.c.eval(glowing) == 1, "the new drop didn't light up")
    tab.c.step(9)
    tab.refresh()
    check(tab.c.eval(glowing) == 0, "still lit after 8 seconds")
    # Opening the tab again doesn't light up what came in while it was closed
    tab.c.run('PAGE.shown = false; ScubaSounds.Ledger:Write("drop", {r = "Molten Core", l = 424242, x = "r98:19020", i = 19020})')
    tab.c.step(1)
    tab.c.run("PAGE.shown = true; PAGE.scripts.OnShow(PAGE)")
    check(tab.c.eval(glowing) == 0, "lit up what arrived while closed")


@test
def officers_delete_a_whole_raid_from_its_header():
    tab = Tab()
    a_night(tab)
    tab.refresh()
    tab.c.run("local h = ScubaSounds.UI.Raids.headers.used[1]; h.scripts.OnClick(h, 'RightButton')")
    tab.choose("Delete raid")
    popup = tab.c.eval("POPUPS[1]")
    check(popup.which == "SCUBASOUNDS_DELETE_RAID", "no confirmation")
    tab.c.eval('function(p) StaticPopupDialogs[p.which].OnAccept(nil, p.data) end')(popup)
    tab.c.step(1)
    check(tab.shown().startswith("E No raids recorded yet"), tab.shown())
    check(len(tab.c.entries("delraid")) == 1, "no delraid entry")


@test
def a_raid_shows_once_started_and_takes_officer_changes_once_it_has_its_lockout():
    tab = Tab(saved=False)
    tab.c.step(5)
    shown = tab.shown()
    print("    " + shown.replace("\n", "\n    "))
    check(shown.startswith("H Molten Core · ") and "| Live · 0 bosses · 9 present · 1 inside now | Sync" in shown, shown)
    tab.c.run("local h = ScubaSounds.UI.Raids.headers.used[1]; h.scripts.OnClick(h, 'RightButton')")
    check(tab.menu() == "", "officer changes on a raid without its lockout")
    tab.click_header()
    shown = tab.shown()
    check("L Present: Bear Mon" in shown, shown)
    check(tab.c.eval("#ScubaSounds.UI.Raids.addButtons.used") == 0, "an Add drop button before the lockout")
    rec.kill_boss(tab.c)
    shown = tab.shown()
    check("| Live · 1 boss ·" in shown and "L Present: Bear Mon" in shown, "it closed or didn't move:\n" + shown)
    check(tab.c.eval("#ScubaSounds.UI.Raids.addButtons.used") == 1, "no Add drop button once the lockout is known")
    tab.c.run("local h = ScubaSounds.UI.Raids.headers.used[1]; h.scripts.OnClick(h, 'RightButton')")
    check("Delete raid" in strip_colors(tab.menu()), "no raid menu once the lockout is known")


@test
def non_officers_get_no_raid_menu():
    tab = Tab(rank=3)
    a_night(tab)
    tab.refresh()
    tab.c.run("local h = ScubaSounds.UI.Raids.headers.used[1]; h.scripts.OnClick(h, 'RightButton')")
    check(tab.menu() == "", "a menu opened for a non-officer")
    check("Molten Core" in tab.shown(), "the right-click toggled or removed it")


def other_raid(tab, lockout, guild, pugs, raid="Onyxia's Lair"):
    """A kill in another lockout with this many guild members (from the fake roster) and pugs present."""
    members = ["Bear Mon", "Scuba Fish", "Kay Mon", "Loot Bank", "Dee Chanter", "Raider Seven", "Raider Eight",
               "Raider Nine", "Raider Ten"][:guild]
    roster = members + ["Pug Number %d" % i for i in range(pugs)]
    names = ", ".join('"%s"' % n for n in roster)
    tab.c.run('ScubaSounds.Ledger:Write("kill", {r = "%s", l = %d, e = 1084, b = "Onyxia", m = {%s}})' % (
        raid, lockout, names))
    tab.c.step(1)


@test
def a_raid_mostly_of_pugs_isnt_the_guilds():
    tab = Tab()
    a_night(tab)
    other_raid(tab, 991, guild=2, pugs=6)
    shown = tab.shown()
    check("Onyxia" not in shown and "Molten Core" in shown, shown)
    tab.c.run("ScubaSounds.UI.Raids.filter.scripts.OnClick(ScubaSounds.UI.Raids.filter)")
    check("Onyxia" not in strip_colors(tab.menu()), "the pug raid is in the raid filter")


@test
def exactly_half_guild_still_counts():
    tab = Tab()
    other_raid(tab, 992, guild=4, pugs=4)
    check("H Onyxia's Lair" in tab.shown(), tab.shown())
    other_raid(tab, 993, guild=3, pugs=4, raid="Zul'Gurub")  # 43%
    check("Zul'Gurub" not in tab.shown(), tab.shown())


if __name__ == "__main__":
    run()
