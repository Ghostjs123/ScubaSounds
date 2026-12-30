-- ScubaSounds: player names (true names, alts, per-player sounds) and the functions that read names.
-- Loaded before ScubaSounds.lua (see ScubaSounds.toc). Once Forever characters exist, set each local to the full name
local issecretvalue = _G.issecretvalue
ScubaSounds = ScubaSounds or {}
ScubaSounds.Data = ScubaSounds.Data or {}

-- =================================================================
-- Player Name Mappings
-- =================================================================
local Arenthis = "Arenthis"
local Beaten = "Beaten"
local Bobmoney = "Bobmoney"
local Brutezy = "Brutezy"
local Chaka = "Chaka"
local Cousy = "Cousy"
local Dahhart = "Dahhart"
local Doppel = "Doppel"
local Fahb = "Fahb"
local Fishy = "Fishy"
local Germanicus = "Germanicus"
local Hellexus = "Hellexus"
local Hippie = "Hippie"
local Jackson = "Jackson"
local Junny = "Junny"
local Kaymon = "Kaymon"
local Keyteor = "Keyteor"
local Laak = "Laak"
local Leaflix = "Leaflix"
local Mangan = "Mangan"
local Nacho = "Nacho"
local Nigel = "Nigel"
local Nips = "Nips"
local Pigglywiggly = "Pigglywiggly"
local Rizka = "Rizka"
local Roz = "Roz"
local Scharf = "Scharf"
local Sevvy = "Sevvy"
local Shaq = "Shaq"
local Shib = "Shib"
local Sleeby = "Sleeby"
local Starrs = "Starrs"
local Stavis = "Stavis"
local Stud = "Stud"
local Sunal = "Sunal"
local Sweatyhaung = "Sweatyhong"
local Uncletouches = "Uncletouches"
local Vimy = "Vimy"
local Vitoli = "Vitoli"
local Zarix = "Zarix"
 
ScubaSounds.Data.PlayerNames = {
    [Arenthis] = {"Arenthis", "Arenthis Ofc"},
    [Beaten] = {"Bbofire", "Vbc", "Brotandre", "Bbqspice"},
    [Bobmoney] = {"Bobmoney", "Bobmoney Ill"},
    [Brutezy] = {"Brutezy"},
    [Chaka] = {"Chaka", "Chakaog", "An Nelf"},
    [Cousy] = {"Cousy", "Cousy Forever", "Cousy Nostalrius", "Cousy Gloomcoil"},
    [Dahhart] = {"Dahhart", "Dahhart Junior"},
    [Doppel] = {"Doppel"},
    [Fahb] = {"Fahbulous", "Resistofcofc", "Theemus", "Magev", "Resistofc", "Fahbulous Grumble", "Fahbulous Benry"},
    [Fishy] = {"Fishy", "Caprademon", "Fishy Fishy", "Scuba Fish"},
    [Germanicus] = {"Germanicus"},
    [Hellexus] = {"Hellexus"},
    [Hippie] = {"Hippie", "Jeraldine Garcia", "Beary Garcia", "Hippie Dots"},
    [Jackson] = {"Grandmasterb", "Gaymasterb", "Combyobeard", "Drfizzlewizz Armpitsniffr", "Apegambleman Armpitsniffr", "Dur Borba"},
    [Junny] = {"Junny", "Jun Lightmead"},
    [Kaymon] = {"Kaymon", "Bear Mon", "Bearmon", "Vellwynde", "Buff Check", "Kaymon Grumble", "Moist Farts"},
    [Keyteor] = {"Keytor", "Seiken", "Keyteor Densetsu", "Keyteor Junior"},
    [Laak] = {"Laak", "Laak Luster"},
    [Leaflix] = {"Leaflix"},
    [Mangan] = {"Mangan", "Mangan Junior"},
    [Nacho] = {"Nachô", "Robot Shark", "Robot Kaiju"},
    [Nigel] = {"Nigelsworth", "Nigel", "Nigel Mcdoogle"},
    [Nips] = {"Nips", "Lx", "Px", "Ni Ps"},
    [Pigglywiggly] = {"Piggly Wiggly", "Cosmic Creeper"},
    [Rizka] = {"Rizka", "Rizkuh", "Rizka Shank"},
    [Roz] = {"Roz", "Roz Bluetide"},
    [Scharf] = {"Bostwain", "Hotassrandy", "Swabiton", "Frostwain", "Monotone Scharf"},
    [Sevvy] = {"Sevvy", "Blowies", "Sev Laurence", "Sevvy Laurence"},
    [Shaq] = {"Shaquiloheal", "Cambear Tokenspls"},
    [Sleeby] = {"Sleeby"},
    [Starrs] = {"Starrs", "Downvote Stars"},
    [Stavis] = {"Stavis", "Stavis Grumble"},
    [Stud] = {"Bitcoins", "Stud Alert"},
    [Sunal] = {"Sunal", "Sunal Deusvult"},
    [Sweatyhaung] = {"Sweatyhaung"},
    [Uncletouches] = {"Cuckletonn", "Cuck Leton"},
    [Vimy] = {"Vimy", "Vimy Purplefilth"},
    [Vitoli] = {"Vitoli", "Uglyvit", "Vitoli Ravioli"},
    [Shib] = {"Shib", "Shibly Wibbly", "Shibl Wibbil", "Shib Meister"},
    [Zarix] = {"Yellowfilth", "Zarix Grumble"}
}

-- Keyed by lowercase name; see ScubaSounds:GetTruePlayerName. A true name can be a character's full Forever name
-- ("First Surname"); it maps to itself so any capitalization matches
ScubaSounds.Data.PlayerNameToTrueName = {}
for trueName, otherNames in pairs(ScubaSounds.Data.PlayerNames) do
    ScubaSounds.Data.PlayerNameToTrueName[strlower(trueName)] = trueName
    for _, otherName in pairs(otherNames) do
        ScubaSounds.Data.PlayerNameToTrueName[strlower(otherName)] = trueName
    end
end

ScubaSounds.Data.DeathSoundMap = {
    [Arenthis] = {"ImRetarded"},
    [Bobmoney] = {"DownTheWell"},
    [Brutezy] = {"RetardAlert"},
    [Chaka] = {"LegoYoda"},
    [Cousy] = {"BestWarlock", "ImNano"},
    [Dahhart] = {"Dahhart", "ThanksDahfart"},
    [Doppel] = {"Discord"},
    [Fahb] = {"Fahb", "AttackOnTitan", "Fallen"},
    [Fishy] = {"UnderTheWater"},
    [Germanicus] = {"Nein"},
    [Hellexus] = {"Money"},
    [Hippie] = {"NeverGoFullRetard"},
    [Jackson] = {"Cavern"},
    [Junny] = {"WhoAreYou"},
    [Kaymon] = {"BreakingNews"},
    [Keyteor] = {"Owow"},
    [Laak] = {"Minecraft", "FirstBeer"},
    [Leaflix] = {"ANewRecord", "Failure", "Rat"},
    [Nacho] = {"Women"},
    [Nigel] = {"Mario", "Weeaboo"},
    [Nips] = {"CopCuties"},
    [Pigglywiggly] = {"PileOfRubbish", "IsNoMore"},
    [Rizka] = {"Oof"},
    [Roz] = {"ThisIsPrime"},
    [Scharf] = {"How"},
    [Sevvy] = {"SevvyLove"},
    [Shib] = {"PettingZoo"},
    [Sleeby] = {"NorthScream"},
    [Starrs] = {"KyakPenis"},
    [Stavis] = {"Keyboard"},
    [Stud] = {"Ryan"},
    [Sunal] = {"Goofy"},
    [Sweatyhaung] = {"IgnisDeath", "AriseSoldiers", "Burn"},
    [Uncletouches] = {"BallsATug"},
    [Vimy] = {"Frenchie"},
    [Vitoli] = {"VitoliSuxDix"},
    [Zarix] = {"MyGlasses", "Pathetic"}
}
-- Players whose death sound is new in Forever: their trigger says "New in Forever" (with the credit) until it's found
ScubaSounds.Data.NewInForeverDeaths = {
    [Bobmoney] = true,
    [Nacho] = true,
    [Pigglywiggly] = true,
    [Roz] = true,
    [Shib] = true,
    [Sunal] = true
}

-- For the other files, which can't see the locals above
ScubaSounds.Data.TrueNames = {
    Arenthis = Arenthis,
    Beaten = Beaten,
    Bobmoney = Bobmoney,
    Brutezy = Brutezy,
    Chaka = Chaka,
    Cousy = Cousy,
    Dahhart = Dahhart,
    Doppel = Doppel,
    Fahb = Fahb,
    Fishy = Fishy,
    Germanicus = Germanicus,
    Hellexus = Hellexus,
    Hippie = Hippie,
    Jackson = Jackson,
    Junny = Junny,
    Kaymon = Kaymon,
    Keyteor = Keyteor,
    Laak = Laak,
    Leaflix = Leaflix,
    Mangan = Mangan,
    Nacho = Nacho,
    Nigel = Nigel,
    Nips = Nips,
    Pigglywiggly = Pigglywiggly,
    Rizka = Rizka,
    Roz = Roz,
    Scharf = Scharf,
    Sevvy = Sevvy,
    Shaq = Shaq,
    Sleeby = Sleeby,
    Starrs = Starrs,
    Stavis = Stavis,
    Stud = Stud,
    Sunal = Sunal,
    Sweatyhaung = Sweatyhaung,
    Uncletouches = Uncletouches,
    Vimy = Vimy,
    Vitoli = Vitoli,
    Shib = Shib,
    Zarix = Zarix
}

-- The "gz nigel" whisperers, by true name
ScubaSounds_GzNigelSenders = {
    [Fahb] = true,
    [Kaymon] = true,
    [Mangan] = true,
    [Stavis] = true,
    [Zarix] = true
}

-- Raid tracking officers by person (every one of their characters counts), on top of the officer guild ranks (see
-- RaidTracking\Raids.lua)
ScubaSounds.Data.RaidOfficers = {
    [Cousy] = true,
    [Hippie] = true,
    [Kaymon] = true,
    [Sevvy] = true,
    [Starrs] = true,
    [Stud] = true
}

-- Bobmoney prank target (the prank's other constants are in ScubaSounds.lua)
ScubaSounds.Data.StartAttackPrankTarget = Bobmoney

-- =================================================================
-- Name functions
-- =================================================================
-- Player names are full Forever names ("First Surname"), compared ignoring case. UnitName returns them split (the
-- surname where the realm usually is), so names are always read through FullName / FullNameFromGuid
function ScubaSounds:FullName(unit)
    local name = GetUnitName(unit, false)
    if issecretvalue(name) then
        return nil
    end
    return name
end

-- GetPlayerInfoByGUID splits the name like UnitName, its last return being the surname
function ScubaSounds:FullNameFromGuid(guid)
    local _, _, _, _, _, name, surname = GetPlayerInfoByGUID(guid)
    if issecretvalue(name) or not name then
        return nil
    end
    if not issecretvalue(surname) and surname and surname ~= "" then
        return name .. " " .. surname
    end
    return name
end

function ScubaSounds:IsGzNigelSender()
    local name = ScubaSounds:FullName("player")
    return name ~= nil and ScubaSounds:IsNameInSet(ScubaSounds:GetTruePlayerName(name), ScubaSounds_GzNigelSenders)
end

function ScubaSounds:IsNameInSet(name, set)
    for listName in pairs(set) do
        if ScubaSounds:EqualsIgnoreCase(name, listName) then
            return true
        end
    end
    return false
end

-- The group unit token ("raid5") for a full name, for APIs that need a unit
function ScubaSounds:GroupUnitForName(playerName)
    for _, unit in ipairs(ScubaSounds:GroupUnits()) do
        if ScubaSounds:EqualsIgnoreCase(ScubaSounds:FullName(unit), playerName) then
            return unit
        end
    end
    return nil
end

function ScubaSounds:IsPlayerInGroup(playerName)
    return ScubaSounds:GroupUnitForName(playerName) ~= nil
end

-- A character's full name (any alt, any case) -> its true name
function ScubaSounds:GetTruePlayerName(playerName)
    return ScubaSounds.Data.PlayerNameToTrueName[strlower(playerName)] or playerName
end
