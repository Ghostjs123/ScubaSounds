-- ScubaSounds: raid tracking's replay (docs\RAID_TRACKING_DESIGN.md, "Replay rules"). Rebuilds what the Raids and Officer
-- tabs show from the event log: lockouts, their kills and attendance, and every drop with where it went. Every client
-- replays the same entries in the same order (event time, then ID), so they all reach the same state.
-- Passes:
--   1. Collect: each entry goes to its lockout (an entry written before the first kill finds it through its author's
--      bind entry, else through the raid's start: the start's lockout once anyone in it binds, until then a stand-in
--      named after the start). Copies of the same kill or drop merge: a drop's by its key, or by item and time from different
--      clients or ways of recording it (a roll, the master looter's window).
--   2. Per lockout: loot role timelines, presence spans, and matching receipts to drops (by drop key first, then the
--      recipients' own receipts, then observers'). A receipt left with no drop is a drop of its own.
--   3. Outcomes: each drop's first recipient, then every later step and correction in time order.
--   4. Attendance and who saw each drop.
-- No WoW calls, so this runs the same in tests
ScubaSounds = ScubaSounds or {}
local Replay = {}
ScubaSounds.RaidReplay = Replay

local Entries = ScubaSounds.RaidEntries
local NameKey = Entries.NameKey

local BIND_WINDOW = 12 * 3600 -- a bind claims its author's entries without a lockout from up to this long before it
local START_LEAD = 2 * 3600 -- an entry this long before a raid's start (zoning in before 10 are inside) is part of it
local MAX_OPEN_SPAN = 8 * 3600 -- a presence span never closed (a crash) ends this long after it opened, at most
local SAME_RECEIPT = 120 -- seconds: receipts of one item by one person this close together are the same receipt
local DROP_SLACK = 60 -- seconds a receipt may be stamped before the drop it's for
-- Seconds apart that copies of an item's drop from different clients are one drop: each client numbers group loot rolls
-- its own way, and a master looter's window can show an item still up for roll when the loot method changes
local SAME_DROP = 120
local TRADE_MATCH = 120 -- seconds between a trade and the receiver's own record of it
-- A trade of a copy already counted as the giver's own (or as disenchanted) counts this long after it was looted: the
-- raid's trade window is still open that night, whatever the giver's client said
local TRADE_ON = 6 * 3600
-- Kills this far apart are on different raid nights. A night that runs past midnight is still one night
local NIGHT_GAP = 6 * 3600
local NIGHT_LEAD = 2 * 3600 -- a drop this long before a night's first kill (trash on the way in) is that night's
local TRASH = "Trash"

Replay.TRASH = TRASH

-- Which statuses each later step needs the item to be in, held by the step's author
local STEP_NEEDS = {
    trade = {
        with = true,
        await = true
    },
    sell = {
        with = true,
        await = true
    },
    equip = {
        with = true,
        await = true
    },
    window = {
        with = true,
        await = true
    },
    de = {
        await = true
    },
    buyback = {
        sold = true
    }
}

local function SetOf(list)
    local set = {}
    for _, value in ipairs(list or {}) do
        set[value] = true
    end
    return set
end

local function Union(into, set)
    for key in pairs(set) do
        into[key] = true
    end
end

local function ById(a, b)
    if a.t ~= b.t then
        return a.t < b.t
    end
    return a.id < b.id
end

local function DropOrder(a, b)
    if a.t ~= b.t then
        return a.t < b.t
    end
    return a.uid < b.uid
end

-- =================================================================
-- Building
-- =================================================================
-- entries: the log in replay order (LedgerStore:Entries()). opts.sources: item ID -> list of boss names (the drop
-- source table). Returns the state the tabs show
function Replay.Build(entries, opts)
    opts = opts or {}
    local state = {
        lockouts = {}, -- lockout ID (or a stand-in for a raid without one yet) -> lockout
        list = {}, -- lockouts with a kill or a start, newest first
        names = {}, -- name key -> how it's shown
        classes = {}, -- name key -> class, for pugs (their class rides in the entries that name them)
        dropsByItem = {} -- item ID -> every drop of it, oldest first
    }

    local function Note(name)
        local key = NameKey(name)
        if key and not state.names[key] then
            state.names[key] = Entries.DisplayName(name)
        end
        return key
    end

    local function Lockout(id, raid)
        local lockout = state.lockouts[id]
        if not lockout then
            lockout = {
                id = id,
                raid = raid,
                kills = {},
                killByEncounter = {},
                drops = {},
                dropByKey = {},
                presence = {}, -- name key -> its pin / pout entries
                roleEntries = {
                    col = {},
                    de = {}
                },
                receipts = {},
                attendanceFixes = {}, -- name key -> "in" or "out"
                deleted = {} -- drop key -> true
            }
            state.lockouts[id] = lockout
        end
        lockout.raid = lockout.raid or raid
        return lockout
    end

    -- Only raid entries with well-formed data take part
    local raidEntries = {}
    for _, entry in ipairs(entries) do
        if Entries.RAID_KINDS[entry.k] and Entries.IsValid(entry.k, entry.d) then
            table.insert(raidEntries, entry)
        end
    end

    -- Binds, per author and raid, oldest first
    local binds = {}
    for _, entry in ipairs(raidEntries) do
        if entry.k == "bind" then
            local key = (NameKey(entry.a) or "") .. "\0" .. entry.d.r
            binds[key] = binds[key] or {}
            table.insert(binds[key], entry)
        end
    end

    -- The lockout an entry names: its own, or its author's next bind in that raid
    local function BoundLockout(entry)
        local d = entry.d
        if d.l then
            return d.l
        end
        if not d.r then
            return nil
        end
        for _, bind in ipairs(binds[(NameKey(entry.a) or "") .. "\0" .. d.r] or {}) do
            if bind.t >= entry.t and bind.t <= entry.t + BIND_WINDOW then
                return bind.d.l
            end
        end
        return nil
    end

    -- Raid starts, one per raid: a start in the same raid whose author is in an earlier one's group (or the other way
    -- round) is another copy of it. Its lockout is the first any copy's author binds to
    local starts = {} -- {raid, t, last, authors, members = name key set, lockout, id}
    for _, entry in ipairs(raidEntries) do
        if entry.k == "open" then
            local d, author = entry.d, NameKey(entry.a)
            local members = {
                [author] = true
            }
            for _, name in ipairs(d.m or {}) do
                members[NameKey(name)] = true
            end
            local start
            for _, other in ipairs(starts) do
                if other.raid == d.r and entry.t - other.last <= BIND_WINDOW then
                    local same = other.members[author]
                    for otherAuthor in pairs(other.authors) do
                        same = same or members[otherAuthor]
                    end
                    if same then
                        start = other
                    end
                end
            end
            if start then
                Union(start.members, members)
                start.last = entry.t
            else
                start = {
                    raid = d.r,
                    t = entry.t,
                    last = entry.t,
                    authors = {},
                    members = members,
                    id = "start:" .. entry.id
                }
                table.insert(starts, start)
            end
            start.authors[author] = true
            start.lockout = start.lockout or BoundLockout(entry)
        end
    end
    -- A start none of whose authors bound (they left before the first kill) takes the lockout someone in it bound to,
    -- or killed a boss in, soonest after it
    for _, start in ipairs(starts) do
        local soonest
        for _, entry in ipairs(start.lockout and {} or raidEntries) do
            local d = entry.d
            if (entry.k == "bind" or entry.k == "kill") and d.r == start.raid and entry.t >= start.t - START_LEAD and
                entry.t <= start.last + BIND_WINDOW and (not soonest or entry.t < soonest.t) then
                local inIt = start.members[NameKey(entry.a)]
                for _, name in ipairs(entry.k == "kill" and d.m or {}) do
                    inIt = inIt or start.members[NameKey(name)]
                end
                if inIt then
                    soonest = entry
                end
            end
        end
        start.lockout = start.lockout or (soonest and soonest.d.l)
    end

    -- The lockout an entry is for: the one it names, else its raid's start's (the one the author was in, or the only
    -- one going then)
    local function LockoutOf(entry)
        local id = BoundLockout(entry)
        local d = entry.d
        if id or not d.r then
            return id
        end
        local author = NameKey(entry.a)
        local mine, only, count
        count = 0
        for _, start in ipairs(starts) do
            if start.raid == d.r and entry.t >= start.t - START_LEAD and entry.t <= start.last + BIND_WINDOW then
                count = count + 1
                only = start
                if start.members[author] then
                    mine = start
                end
            end
        end
        local start = mine or (count == 1 and only) or nil
        return start and (start.lockout or start.id)
    end

    -- Every presence entry of each author, in any lockout, for capping spans that were never closed
    local presenceByAuthor = {}
    local steps, fixes, tradeReceipts = {}, {}, {}
    local deletedLockouts = {}

    -- =================================================================
    -- 1. Collect
    -- =================================================================
    for _, entry in ipairs(raidEntries) do
        local d, kind = entry.d, entry.k
        local author = Note(entry.a)
        if kind == "kill" then
            local lockout = Lockout(d.l, d.r)
            local roster = {}
            for _, name in ipairs(d.m or {}) do
                roster[Note(name)] = true
            end
            if d.n then
                lockout.bossTotal = math.max(lockout.bossTotal or 0, d.n)
            end
            lockout.test = lockout.test or d.z == true
            local kill = lockout.killByEncounter[d.e]
            if kill then
                Union(kill.roster, roster)
            else
                kill = {
                    encounter = d.e,
                    boss = d.b,
                    t = entry.t,
                    roster = roster
                }
                lockout.killByEncounter[d.e] = kill
                table.insert(lockout.kills, kill)
            end
        elseif kind == "open" then
            local id = LockoutOf(entry)
            local lockout = Lockout(id, d.r)
            -- Which start it is, the same before and after the lockout is known (the tabs keep what's open by it)
            for _, start in ipairs(starts) do
                if (start.lockout or start.id) == id then
                    lockout.startId = lockout.startId or start.id
                end
            end
            lockout.startedAt = math.min(lockout.startedAt or entry.t, entry.t)
            lockout.startRoster = lockout.startRoster or {}
            lockout.startRoster[author] = true
            for _, name in ipairs(d.m or {}) do
                lockout.startRoster[Note(name)] = true
            end
        elseif kind == "pin" or kind == "pout" then
            local id = LockoutOf(entry)
            if id then
                local lockout = Lockout(id, d.r)
                lockout.presence[author] = lockout.presence[author] or {}
                local event = {
                    t = entry.t,
                    opens = kind == "pin",
                    lockout = id
                }
                table.insert(lockout.presence[author], event)
                presenceByAuthor[author] = presenceByAuthor[author] or {}
                table.insert(presenceByAuthor[author], event)
            end
        elseif kind == "drop" then
            local id = LockoutOf(entry)
            if id then
                local lockout = Lockout(id, d.r)
                local roster = {}
                for _, name in ipairs(d.m or {}) do
                    roster[Note(name)] = true
                end
                -- Who recorded it how: one client's two roll drops (or two window drops) of an item are two copies
                local source = author .. ":" .. d.x:sub(1, 1)
                local drop = lockout.dropByKey[d.x]
                if not drop and not d.a then
                    for _, other in ipairs(lockout.drops) do
                        if other.item == d.i and not other.added and not other.sources[source] and
                            math.abs(other.t - entry.t) <= SAME_DROP then
                            drop = other
                            lockout.dropByKey[d.x] = drop
                            break
                        end
                    end
                end
                if drop then
                    -- A later copy only fills in what the first one lacked
                    drop.storedGuess = drop.storedGuess or d.g
                    Union(drop.roster, roster)
                    drop.sources[source] = true
                else
                    drop = {
                        uid = id .. ":" .. d.x,
                        key = d.x,
                        sources = {
                            [source] = true
                        },
                        lockout = lockout,
                        item = d.i,
                        t = entry.t,
                        storedGuess = d.g,
                        roster = roster,
                        added = d.a == true
                    }
                    lockout.dropByKey[d.x] = drop
                    table.insert(lockout.drops, drop)
                end
            end
        elseif kind == "recv" then
            local person = d.p and Note(d.p) or author
            if d.c and d.p then
                state.classes[person] = state.classes[person] or d.c
            end
            if d.v == "trade" then
                table.insert(tradeReceipts, {
                    t = entry.t,
                    id = entry.id,
                    to = person,
                    from = d.f and Note(d.f),
                    item = d.i,
                    unusable = d.u == true
                })
            else
                local id = LockoutOf(entry)
                if id then
                    table.insert(Lockout(id, d.r).receipts, {
                        t = entry.t,
                        id = entry.id,
                        item = d.i,
                        key = d.x,
                        person = person,
                        firstPerson = person == author,
                        via = d.v,
                        roll = d.n,
                        -- Only the recipient's own client can tell whether they can use it
                        unusable = person == author and d.u == true
                    })
                end
            end
        elseif kind == "step" then
            local to = d.p and Note(d.p)
            if to and d.c then
                state.classes[to] = state.classes[to] or d.c
            end
            table.insert(steps, {
                t = entry.t,
                id = entry.id,
                author = author,
                step = d.s,
                item = d.i,
                to = to
            })
        elseif kind == "role" then
            local id = LockoutOf(entry)
            if id then
                local names = {}
                for _, name in ipairs(d.n) do
                    table.insert(names, Note(name))
                end
                table.insert(Lockout(id, d.r).roleEntries[d.s], {
                    t = entry.t,
                    id = entry.id,
                    names = names,
                    replaces = d.q or "",
                    override = d.o == true,
                    author = author
                })
            end
        elseif kind == "fix" then
            local person = Note(d.p)
            if d.c then
                state.classes[person] = state.classes[person] or d.c
            end
            table.insert(fixes, {
                t = entry.t,
                id = entry.id,
                lockout = d.l,
                fix = d.s,
                key = d.x,
                person = person
            })
        elseif kind == "del" then
            Lockout(d.l).deleted[d.x] = true
        elseif kind == "delraid" then
            deletedLockouts[d.l] = true
        end
    end
    -- A deleted lockout is gone for good, with everything in it (entries for it arriving later change nothing). Later
    -- steps and corrections naming its drops find nothing to apply to
    for id in pairs(deletedLockouts) do
        state.lockouts[id] = nil
    end

    -- =================================================================
    -- 2. Per lockout
    -- =================================================================
    for _, lockout in pairs(state.lockouts) do
        lockout.firstKill = lockout.kills[1] and lockout.kills[1].t
        -- A raid with no lockout ID yet stands in under its start's name until someone in it binds
        lockout.temp = type(lockout.id) ~= "number"
        lockout.started = math.min(lockout.firstKill or math.huge, lockout.startedAt or math.huge)
        if lockout.started == math.huge then
            lockout.started = nil
        end
        -- The raid nights it took: each starts at its first kill
        lockout.nights = {}
        local lastKill
        for _, kill in ipairs(lockout.kills) do
            if not lastKill or kill.t - lastKill > NIGHT_GAP then
                table.insert(lockout.nights, kill.t)
            end
            lastKill = kill.t
        end

        -- Loot roles: a prompt answer counts only if it replaces the current value (so of two answers at once, the
        -- first in replay order wins); an officer override always counts
        lockout.roles = {}
        for role, roleEntries in pairs(lockout.roleEntries) do
            local timeline, currentId = {}, ""
            for _, roleEntry in ipairs(roleEntries) do
                if roleEntry.override or roleEntry.replaces == currentId then
                    currentId = roleEntry.id
                    table.insert(timeline, {
                        t = roleEntry.t,
                        id = roleEntry.id,
                        names = roleEntry.names,
                        set = SetOf(roleEntry.names),
                        by = roleEntry.author,
                        override = roleEntry.override
                    })
                end
            end
            lockout.roles[role] = timeline
        end

        -- Presence spans: a pin opens one, a pout closes it. One never closed ends at its author's next presence
        -- entry in another lockout, or MAX_OPEN_SPAN after it opened
        lockout.spans = {}
        for person, events in pairs(lockout.presence) do
            local spans, openedAt = {}, nil
            for _, event in ipairs(events) do
                if event.opens then
                    if openedAt and event.t - openedAt > MAX_OPEN_SPAN then
                        table.insert(spans, {openedAt, openedAt + MAX_OPEN_SPAN})
                        openedAt = nil
                    end
                    openedAt = openedAt or event.t
                elseif openedAt then
                    table.insert(spans, {openedAt, event.t})
                    openedAt = nil
                end
            end
            if openedAt then
                local ends = openedAt + MAX_OPEN_SPAN
                for _, event in ipairs(presenceByAuthor[person]) do
                    if event.lockout ~= lockout.id and event.t > openedAt then
                        ends = math.min(ends, event.t)
                        break
                    end
                end
                -- Still open: they may be inside right now (see InsideAt)
                table.insert(spans, {openedAt, ends, open = true})
            end
            lockout.spans[person] = spans
        end

        -- Deleted drops are gone (a merged drop by its first copy's key, the one shown)
        local live, recordedDrops = {}, lockout.drops
        for _, drop in ipairs(lockout.drops) do
            if lockout.deleted[drop.key] then
                drop.deleted = true
            else
                table.insert(live, drop)
            end
        end
        table.sort(live, DropOrder)
        lockout.drops = live

        -- Each drop's boss guess: what its entry stored, else the last boss killed before it, else Trash
        local function Place(drop)
            local guess = drop.storedGuess
            if not guess then
                guess = TRASH
                for _, kill in ipairs(lockout.kills) do
                    if kill.t <= drop.t then
                        guess = kill.boss
                    end
                end
            end
            drop.guess = guess
            drop.boss = Replay.BossFor(drop.item, guess, opts.sources)
            -- The night it dropped on: the last to start by a little after it, so trash before a night's first kill
            -- is that night's
            drop.night = lockout.nights[1]
            for _, night in ipairs(lockout.nights) do
                if night <= drop.t + NIGHT_LEAD then
                    drop.night = night
                end
            end
            state.dropsByItem[drop.item] = state.dropsByItem[drop.item] or {}
            table.insert(state.dropsByItem[drop.item], drop)
        end
        for _, drop in ipairs(live) do
            Place(drop)
        end

        -- Receipts to drops. Drop key first (master loot assignments), then each recipient's own receipt, then
        -- observers'. A receipt close to one already matched to the same person for that item is the same receipt
        local byItem = {}
        for _, drop in ipairs(live) do
            byItem[drop.item] = byItem[drop.item] or {}
            table.insert(byItem[drop.item], drop)
        end
        local function Match(drop, receipt)
            receipt.matched = true
            if drop.receipt then
                drop.receipt.t = math.min(drop.receipt.t, receipt.t)
                drop.receipt.unusable = drop.receipt.unusable or receipt.unusable
                drop.receipt.roll = drop.receipt.roll or receipt.roll
            else
                drop.receipt = {
                    t = receipt.t,
                    id = receipt.id,
                    person = receipt.person,
                    via = receipt.via,
                    roll = receipt.roll,
                    unusable = receipt.unusable
                }
            end
        end
        table.sort(lockout.receipts, ById)
        local unkeyed = {}
        for _, receipt in ipairs(lockout.receipts) do
            local drop = receipt.key and lockout.dropByKey[receipt.key]
            if drop and not drop.deleted and drop.item == receipt.item then
                -- A slot handed out again means the earlier assignment didn't go through (a full bag, say): the item
                -- leaves the loot window once given
                if drop.receipt and drop.receipt.person ~= receipt.person then
                    drop.receipt = nil
                end
                Match(drop, receipt)
            else
                table.insert(unkeyed, receipt)
            end
        end
        for _, firstPerson in ipairs({true, false}) do
            for _, receipt in ipairs(unkeyed) do
                if receipt.firstPerson == firstPerson then
                    local same, oldestFree
                    for _, drop in ipairs(byItem[receipt.item] or {}) do
                        if drop.receipt then
                            if not same and drop.receipt.person == receipt.person and
                                math.abs(drop.receipt.t - receipt.t) <= SAME_RECEIPT then
                                same = drop
                            end
                        elseif not oldestFree and drop.t <= receipt.t + DROP_SLACK then
                            oldestFree = drop
                        end
                    end
                    if same or oldestFree then
                        Match(same or oldestFree, receipt)
                    end
                end
            end
        end

        -- A receipt with no drop to match (the master looter without the addon, or loot that was neither rolled on
        -- nor master looted) is a drop of its own, unless a recorded drop of the item is close by (deleted ones too):
        -- then it's a duplicate or a misreading of that one
        local implied = {}
        for _, firstPerson in ipairs({true, false}) do
            for _, receipt in ipairs(unkeyed) do
                if receipt.firstPerson == firstPerson and not receipt.matched then
                    local same, recordedNear
                    for _, drop in ipairs(implied) do
                        if not same and drop.item == receipt.item and drop.receipt.person == receipt.person and
                            math.abs(drop.receipt.t - receipt.t) <= SAME_RECEIPT then
                            same = drop
                        end
                    end
                    for _, drop in ipairs(recordedDrops) do
                        if drop.item == receipt.item and math.abs(drop.t - receipt.t) <= SAME_DROP then
                            recordedNear = true
                        end
                    end
                    if same then
                        Match(same, receipt) -- a deleted one's copies stay deleted with it
                    elseif not recordedNear then
                        local key = "v:" .. receipt.id:gsub("|", ":")
                        local drop = {
                            uid = lockout.id .. ":" .. key,
                            key = key,
                            sources = {},
                            lockout = lockout,
                            item = receipt.item,
                            t = receipt.t,
                            roster = {},
                            implied = true,
                            deleted = lockout.deleted[key]
                        }
                        lockout.dropByKey[key] = drop
                        Match(drop, receipt)
                        table.insert(implied, drop)
                    end
                end
            end
        end
        for _, drop in ipairs(implied) do
            if not drop.deleted then
                Place(drop)
                table.insert(lockout.drops, drop)
            end
        end
        table.sort(lockout.drops, DropOrder)

        -- A drop an officer added, with a recorded drop of the same item in the same lockout, may be the same one
        -- twice: both are flagged
        local added, recorded = {}, {}
        for _, drop in ipairs(lockout.drops) do
            local list = drop.added and added or recorded
            list[drop.item] = (list[drop.item] or 0) + 1
        end
        for _, drop in ipairs(lockout.drops) do
            drop.possibleDuplicate = (added[drop.item] or 0) > 0 and (recorded[drop.item] or 0) > 0
        end
    end
    for _, drops in pairs(state.dropsByItem) do
        table.sort(drops, DropOrder)
    end

    -- =================================================================
    -- 3. Outcomes, in time order across every lockout (an item held from any of them can be traded or sold later)
    -- =================================================================
    local events = {}
    for _, lockout in pairs(state.lockouts) do
        for _, drop in ipairs(lockout.drops) do
            if drop.receipt then
                table.insert(events, {
                    t = drop.receipt.t,
                    id = drop.receipt.id,
                    drop = drop
                })
            end
        end
    end
    -- A trade the receiver recorded (they got a raid drop from someone) with no trade step from the giver is still a
    -- trade: the giver's client may have missed it
    for _, receipt in ipairs(tradeReceipts) do
        local recorded = false
        for _, step in ipairs(steps) do
            if step.step == "trade" and step.author == receipt.from and step.to == receipt.to and
                step.item == receipt.item and math.abs(step.t - receipt.t) <= TRADE_MATCH then
                recorded = true
                break
            end
        end
        if receipt.from and not recorded then
            table.insert(events, {
                t = receipt.t,
                id = receipt.id,
                author = receipt.from,
                step = "trade",
                item = receipt.item,
                to = receipt.to
            })
        end
    end
    for _, step in ipairs(steps) do
        table.insert(events, step)
    end
    for _, fix in ipairs(fixes) do
        table.insert(events, fix)
    end
    table.sort(events, ById)

    -- guessed: a disenchant assumed from a designated disenchanter being handed something they can't use
    local function SetStatus(drop, kind, person, t, guessed)
        drop.status = {
            kind = kind,
            person = person,
            since = t,
            before = drop.status,
            guessed = guessed
        }
    end

    local function UnusableTrade(to, from, item, t)
        for _, receipt in ipairs(tradeReceipts) do
            if receipt.to == to and receipt.from == from and receipt.item == item and
                math.abs(receipt.t - t) <= TRADE_MATCH and receipt.unusable then
                return true
            end
        end
        return false
    end

    -- A designated disenchanter gets it: disenchanted right away if they can't use it, else awaiting
    local function Receive(drop, person, via, unusable, t)
        local lockout = drop.lockout
        if via == "ml" and Replay.HasRole(lockout, "col", person, t) then
            SetStatus(drop, "with", person, t)
        elseif Replay.HasRole(lockout, "de", person, t) then
            SetStatus(drop, unusable and "de" or "await", person, t, unusable)
        else
            SetStatus(drop, "won", person, t)
        end
    end

    -- How surely the author holds a copy for a step: 1 as the step needs, else for a trade within TRADE_ON of its loot 2
    -- when it's theirs (an item traded on wasn't really kept: a trade window can end too early on a client) and 3 when
    -- its disenchant was only assumed. nil: they don't hold it that way
    local function HoldRank(step, drop)
        local status = drop.status
        if STEP_NEEDS[step.step][status.kind] then
            return 1
        end
        local looted = drop.receipt and drop.receipt.t
        if step.step ~= "trade" or not looted or step.t - looted > TRADE_ON then
            return nil
        elseif status.kind == "won" then
            return 2
        elseif status.kind == "de" and status.guessed then
            return 3
        end
        return nil
    end

    -- The copy a later step is about: the oldest the author holds most surely (for a buyback, the latest sold)
    local function Held(step)
        local found, foundRank
        for _, drop in ipairs(state.dropsByItem[step.item] or {}) do
            local status = drop.status
            local rank = status and status.person == step.author and status.since <= step.t and HoldRank(step, drop)
            if rank then
                if step.step == "buyback" then
                    if not found or status.since >= found.status.since then
                        found = drop
                    end
                elseif not found or rank < foundRank or (rank == foundRank and DropOrder(drop, found)) then
                    found, foundRank = drop, rank
                end
            end
        end
        return found
    end

    for _, event in ipairs(events) do
        if event.drop then
            local receipt = event.drop.receipt
            Receive(event.drop, receipt.person, receipt.via, receipt.unusable, event.t)
        elseif event.step then
            local drop = Held(event)
            if drop then
                local step = event.step
                if step == "trade" then
                    Receive(drop, event.to, "trade", UnusableTrade(event.to, event.author, event.item, event.t), event.t)
                elseif step == "de" then
                    SetStatus(drop, "de", event.author, event.t)
                elseif step == "sell" then
                    SetStatus(drop, "sold", event.author, event.t)
                elseif step == "buyback" then
                    -- Back to what it was before the sale
                    local before = drop.status.before
                    drop.status = {
                        kind = before.kind,
                        person = before.person,
                        since = event.t,
                        before = before.before
                    }
                else -- equip, window
                    SetStatus(drop, "won", event.author, event.t)
                end
            end
        else
            -- A correction always applies
            local lockout = state.lockouts[event.lockout]
            if lockout then
                if event.fix == "in" or event.fix == "out" then
                    lockout.attendanceFixes[event.person] = event.fix
                else
                    local drop = lockout.dropByKey[event.key]
                    if drop and not drop.deleted then
                        SetStatus(drop, event.fix == "won" and "won" or "de", event.person, event.t)
                        drop.corrected = true
                    end
                end
            end
        end
    end

    -- =================================================================
    -- 4. Attendance (inside the instance for at least one kill) and who saw each drop
    -- =================================================================
    for _, lockout in pairs(state.lockouts) do
        local attended = {}
        for _, kill in ipairs(lockout.kills) do
            kill.present = Replay.PresentAt(lockout, kill.t, kill.roster)
            Union(attended, kill.present)
        end
        -- Before the first kill: whoever was inside when it started, or has been since
        if #lockout.kills == 0 then
            Union(attended, lockout.startRoster or {})
            for person in pairs(lockout.spans) do
                attended[person] = true
            end
        end
        for person, fix in pairs(lockout.attendanceFixes) do
            attended[person] = fix == "in" or nil
        end
        lockout.attended = attended
        -- Who was inside around a time, for a drop with no record of it (one made from receipts, or added by an
        -- officer): the roster of that night's nearest kill, else of the raid's start
        local function NearestRoster(t)
            local nearest
            for _, kill in ipairs(lockout.kills) do
                local apart = math.abs(kill.t - t)
                if apart <= NIGHT_GAP and (not nearest or apart < math.abs(nearest.t - t)) then
                    nearest = kill
                end
            end
            if nearest then
                return nearest.roster
            end
            if lockout.startedAt and math.abs(lockout.startedAt - t) <= NIGHT_GAP then
                return lockout.startRoster
            end
            return nil
        end
        for _, drop in ipairs(lockout.drops) do
            local roster = next(drop.roster) ~= nil and drop.roster or NearestRoster(drop.t)
            local seen = Replay.PresentAt(lockout, drop.t, roster)
            for person, fix in pairs(lockout.attendanceFixes) do
                if fix == "out" then
                    seen[person] = nil
                end
            end
            drop.seen = seen
        end
        if lockout.started then
            table.insert(state.list, lockout)
        end
    end
    table.sort(state.list, function(a, b)
        if a.started ~= b.started then
            return a.started > b.started
        end
        return tostring(a.id) > tostring(b.id)
    end)
    return state
end

-- =================================================================
-- Queries
-- =================================================================
-- The people with a loot role at a time, as a set of name keys (nil before it's set)
function Replay.RoleAt(lockout, role, t)
    local current
    for _, change in ipairs(lockout.roles and lockout.roles[role] or {}) do
        if change.t <= t then
            current = change
        end
    end
    return current
end

function Replay.HasRole(lockout, role, person, t)
    local current = Replay.RoleAt(lockout, role, t)
    return current ~= nil and current.set[person] == true
end

-- Name keys inside the instance at a time: a presence span covering it, or an observer's roster from then
function Replay.PresentAt(lockout, t, roster)
    local present = {}
    Union(present, roster or {})
    for person, spans in pairs(lockout.spans) do
        for _, span in ipairs(spans) do
            if span[1] <= t and t <= span[2] then
                present[person] = true
                break
            end
        end
    end
    return present
end

-- Name keys still inside the instance at a time: a presence span opened and not closed by then
function Replay.InsideAt(lockout, t)
    local inside = {}
    for person, spans in pairs(lockout.spans or {}) do
        for _, span in ipairs(spans) do
            if span.open and span[1] <= t and t <= span[2] then
                inside[person] = true
                break
            end
        end
    end
    return inside
end

-- When anything last happened in a lockout (a kill, drop, receipt or someone entering or leaving), for the Raids
-- tab's Live tag
function Replay.LastActivity(lockout)
    local last = lockout.started or 0
    for _, kill in ipairs(lockout.kills) do
        last = math.max(last, kill.t)
    end
    for _, drop in ipairs(lockout.drops) do
        last = math.max(last, drop.t, drop.receipt and drop.receipt.t or 0)
    end
    for _, events in pairs(lockout.presence or {}) do
        for _, event in ipairs(events) do
            last = math.max(last, event.t)
        end
    end
    return last
end

-- Which boss a drop shows under (docs\RAID_TRACKING_DESIGN.md, "Drop sources"): the table's one source; or with
-- several, the guess if it's one of them, else the first; or the guess for an item not in the table
function Replay.BossFor(item, guess, sources)
    local list = sources and sources[item]
    if type(list) ~= "table" or #list == 0 then
        return guess
    end
    for _, boss in ipairs(list) do
        if boss == guess then
            return boss
        end
    end
    return list[1]
end

-- The loot roles set for a raid that has no lockout yet (before its first kill): role entries naming only the raid,
-- from since on, by the same rule as a lockout's (an answer counts if it replaces the current one; overrides always).
-- Returns role -> {id, names = name keys, by = who set it, override}, or nothing for a role not set
function Replay.UnboundRoles(entries, raid, since)
    local roles, currentIds = {}, {
        col = "",
        de = ""
    }
    for _, entry in ipairs(entries) do
        local d = entry.d
        if entry.k == "role" and entry.t >= since and Entries.IsValid("role", d) and d.r == raid and not d.l then
            if d.o or (d.q or "") == currentIds[d.s] then
                currentIds[d.s] = entry.id
                local names = {}
                for _, name in ipairs(d.n) do
                    table.insert(names, NameKey(name))
                end
                roles[d.s] = {
                    id = entry.id,
                    names = names,
                    by = NameKey(entry.a),
                    override = d.o == true
                }
            end
        end
    end
    return roles
end

-- The drops a person holds that their client should follow (as collector or a designated disenchanter)
function Replay.Pending(state, person)
    local pending = {}
    for _, drops in pairs(state.dropsByItem) do
        for _, drop in ipairs(drops) do
            local status = drop.status
            if status and status.person == person and (status.kind == "with" or status.kind == "await") then
                table.insert(pending, drop)
            end
        end
    end
    table.sort(pending, DropOrder)
    return pending
end
