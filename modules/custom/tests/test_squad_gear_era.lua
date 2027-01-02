-- squad.lua: with "Squad gets all gear" on, only era gear (2026-12-01, the owner: "very much gear that is not era").
-- The real helpers (squadGearEraTable, squadContentOn, squadGearEraFits, squadAllGearAllows, squadPoolSlotFits) are cut
-- out of squad.lua and run with the real generated squad_gear_era.lua on stand-ins. Also: the gear list, auto-equip,
-- !squad equip / lockstyle and the WS gear set use them.
--   luajit test_squad_gear_era.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_gear_era.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end
local source = readAll(SERVER .. '/modules/custom/lua/squad.lua')
local function cut(from, to)
    local a = assert(source:find(from, 1, true), from)
    local b = assert(source:find(to, a + 1, true), to)
    assert(loadstring(source:sub(a, b - 1), from))()
end
package.path = SERVER .. '/?.lua;' .. package.path

xi = { settings = { main = { RESTRICT_CONTENT = 1, ENABLE_COP = 1, ENABLE_TOAU = 1, ENABLE_WOTG = 0, ENABLE_ABYSSEA = 0 } } }
function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end
SQUAD_SHELVED_GEAR = { [25723] = true }
ALL_GEAR, HAS = true, {}
function squadAllGear() return ALL_GEAR end
POOL = nil
function squadGearPool() return POOL end
cut('-- (2026-12-01, the owner: "very much gear that is not era")', '-- (2026-11-28, Dream: Garrison Hose')

local ASKAR, NOCTURNUS, FOURTH, AURUM, HECATOMB, MAAT, OPTICAL = 16106, 11501, 16147, 16155, 13927, 15194, 13915
local LYFT_CLAYMORE_TAG = nil

-- the table
local era = squadGearEraTable()
check(type(era) == 'table', 'squad_gear_era.lua loads')
local n = 0; for _ in pairs(era) do n = n + 1 end
check(n > 5000, 'it names thousands of pieces (' .. n .. ')')
check(era[AURUM] == 'toau' and era[MAAT] ~= nil and era[OPTICAL] ~= nil, 'Aurum Armet (ToAU NMs), Maat\'s Cap and Optical Hat have a source')
check(era[ASKAR] == nil and era[NOCTURNUS] == nil and era[FOURTH] == nil, 'Askar, Nocturnus and Fourth Haube have none here')
-- (2027-01-02, Discord: artifact +1, relic +1 and the Brutal Earring were not in the gear list) what Sagheera gives
local FIGHTERS_MASK_1, WARRIORS_MASK_1, BRUTAL, LOQUACIOUS, CORSAIRS_TRICORNE_1 = 15225, 15245, 14813, 14812, 11467
check(era[FIGHTERS_MASK_1] == 'cop' and era[WARRIORS_MASK_1] == 'cop' and era[BRUTAL] == 'cop' and era[LOQUACIOUS] == 'cop', 'Sagheera: artifact +1, relic +1 and her shop, with CoP')
check(era[CORSAIRS_TRICORNE_1] == 'toau', 'the artifact +1 of a ToAU job: with ToAU')
check(not era[14546] and not era[14562] and not era[18973] and not era[18993], 'Salvage gear and both level 75 Yagrush versions stay excluded')
check(not era[15214] and not era[15215] and not era[15217] and not era[10383], 'worn checks and enchantment effects are not gear sources')
for id, tag in pairs(era) do if tag == 'wotg' then LYFT_CLAYMORE_TAG = id; break end end
check(LYFT_CLAYMORE_TAG ~= nil, 'some pieces come only from WotG')

-- the server's own content rule
check(squadContentOn('none') and squadContentOn('rotz') and squadContentOn('cop') and squadContentOn('toau'), 'base, RotZ, CoP, ToAU are on')
check(not squadContentOn('wotg') and not squadContentOn('abyssea') and not squadContentOn('soa'), 'WotG, Abyssea, SoA are off')
check(squadGearEraFits(AURUM) and squadGearEraFits(HECATOMB), 'era pieces fit')
check(squadGearEraFits(FIGHTERS_MASK_1) and squadGearEraFits(WARRIORS_MASK_1) and squadGearEraFits(BRUTAL), 'what Sagheera gives fits')
xi.settings.main.ENABLE_COP = 0
check(not squadGearEraFits(FIGHTERS_MASK_1) and not squadGearEraFits(BRUTAL), 'without CoP she gives nothing')
xi.settings.main.ENABLE_COP = 1
check(not squadGearEraFits(ASKAR) and not squadGearEraFits(LYFT_CLAYMORE_TAG), 'no source / WotG only: out')
xi.settings.main.ENABLE_WOTG = 1
check(squadGearEraFits(LYFT_CLAYMORE_TAG), 'a server with WotG on gets WotG gear')
xi.settings.main.ENABLE_WOTG = 0
xi.settings.main.RESTRICT_CONTENT = 0
check(squadGearEraFits(LYFT_CLAYMORE_TAG) and not squadGearEraFits(ASKAR), 'RESTRICT_CONTENT off: every source counts, no source still out')
xi.settings.main.RESTRICT_CONTENT = true
check(not squadGearEraFits(LYFT_CLAYMORE_TAG), 'RESTRICT_CONTENT as true works too')
SQUAD_GEAR_ERA = false
check(squadGearEraFits(ASKAR), 'no table (an older server folder): as before')
SQUAD_GEAR_ERA = nil

-- !squad equip / lockstyle
local player = { hasItem = function(_, id) return HAS[id] == true end }
check(squadAllGearAllows(player, AURUM) and not squadAllGearAllows(player, ASKAR), 'all gear: an era piece yes, Askar no')
HAS[ASKAR] = true
check(squadAllGearAllows(player, ASKAR), 'a piece the player carries or keeps: yes')
ALL_GEAR = false
check(not squadAllGearAllows(player, AURUM), 'all gear off: only given gear (as before)')
check(squadNotGivenWhy({ name = 'aurum_armet' }, 'aurum_armet'):find('has not been given', 1, true), 'the old message with all gear off')
ALL_GEAR = true
check(squadNotGivenWhy({ name = 'askar_zucchetto' }, 'askar'):find('not from this era', 1, true), 'all gear on: says why')

-- the gear list from the pool
local HEAD = 2 ^ 4
POOL = {
    [ASKAR] = { valid = true, name = 'askar_zucchetto', level = 75, slot = HEAD },
    [AURUM] = { valid = true, name = 'aurum_armet', level = 72, slot = HEAD },
    [HECATOMB] = { valid = true, name = 'hecatomb_cap', level = 73, slot = HEAD },
    [OPTICAL] = { valid = true, name = 'optical_hat', level = 70, slot = HEAD },
    [MAAT] = { valid = true, name = 'maats_cap', level = 70, slot = HEAD },
    [25723] = { valid = true, name = 'foxi_polo', level = 1, slot = HEAD },
    [12345] = { valid = true, name = 'some_body', level = 10, slot = 2 ^ 5 },
}
era = squadGearEraTable(); era[25723] = 'none'; era[12345] = 'none'
local rows = squadPoolSlotFits(1, 4, 75, { [MAAT] = true })
local ids = {}; for k, r in ipairs(rows) do ids[k] = r.id end
check(#rows == 3 and ids[1] == HECATOMB and ids[2] == AURUM and ids[3] == OPTICAL, 'head, era only, best level first, given ones skipped, shelved left out: ' .. table.concat(ids, ','))
check(#squadPoolSlotFits(1, 4, 71, nil) == 2, 'the mate\'s level counts')
POOL = nil
check(squadPoolSlotFits(1, 4, 75) == nil, 'no pool: nil (the gear list falls back to GetSquadGearChoices)')

-- where it is used
check(source:find('squadAutoPoolFits(info, race, job) and squadGearEraFits(itemId)', 1, true), 'auto-equip: era only')
check(source:find('squadPoolSlotFits(mate.mjob, eq, mainLevel, listed)', 1, true), 'the gear list: from the pool, era only')
local _, uses = source:gsub('not squadAllGearAllows%(player, itemId%)', '')
check(uses == 2, '!squad equip and lockstyle ask squadAllGearAllows')
local ws = readAll(SERVER .. '/modules/custom/lua/squad_wsset.lua')
check(ws:find('squadGearEraFits(c.id)', 1, true), 'the WS gear set list: era only')

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
