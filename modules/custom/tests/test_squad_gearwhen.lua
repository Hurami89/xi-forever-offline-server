-----------------------------------
-- "When to wear" (2027-01-01): the real squad_gearwhen.lua, squad_gearwhen_ui.lua, squad_gearsets.lua,
-- squad_gearset_ui.lua and modules/custom/v2/gearswap.lua over a stand-in for the map server. No game needed.
--   luajit modules/custom/tests/test_squad_gearwhen.lua   (from the server root)
-----------------------------------
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end

local EQUIPPED, HEALING, REFRESH = 5, 33, 43
xi = {
    itemState = { EQUIPPED = EQUIPPED }, msg = { channel = { SYSTEM_3 = 121 } }, effect = { HEALING = HEALING, REFRESH = REFRESH },
    magic = { spell = { CURE = 1, CURE_IV = 4, FIRE_IV = 147, STONE = 159, HASTE = 57 }, spellFamily = { CURE = 1, FIRE = 30, STONE = 33, HASTE = 50 } },
    jobAbility = { PROVOKE = 35, CURING_WALTZ_III = 192, FIGHTERS_ROLL = 98, PREDATOR_CLAWS = 634, HASTEGA = 595, SEARING_LIGHT = 999 },
    weaponskill = { SAVAGE_BLADE = 42, COMBO = 1 },
    data = { element = { getWeatherElement = function(w) return ({ [4] = 1, [5] = 1, [6] = 6 })[w] or 0 end } },
    squad = { bagGear = false }, v2 = {},
}
package.loaded['modules/custom/lua/squad_summoner'] = { PACTS = { PREDATOR_CLAWS = { 'GARUDA', 'rage' }, HASTEGA = { 'GARUDA', 'ward' }, SEARING_LIGHT = { 'CARBUNCLE', 'astral' } } }
local SPELLS = { [376] = { 40, 7, 60 }, [1] = { 33, 7, 1 }, [4] = { 33, 7, 1 }, [147] = { 36, 1, 30 }, [159] = { 36, 4, 33 }, [57] = { 34, 3, 50 } }
function GetSpell(id)
    local s = SPELLS[id]
    return s and { getSkillType = function() return s[1] end, getElement = function() return s[2] end, getSpellFamily = function() return s[3] end } or nil
end
local HOUR, DAY = 12, 8
function VanadielHour() return HOUR end
function VanadielDayElement() return DAY end

-- the map server's functions
local DB, WHEN, READS, BROKEN = {}, {}, 0, false
local function rows(c, j) DB[c] = DB[c] or {}; DB[c][j] = DB[c][j] or {}; return DB[c][j] end
function GetSquadGearSets(c, j)
    local out = {}
    for no, s in pairs(rows(c, j)) do local it = {} for k, v in pairs(s.items) do it[k] = v end out[no] = { name = s.name, items = it } end
    return out
end
function SaveSquadGearSet(c, j, no, name, items) local it = {} for k, v in pairs(items) do it[k] = v end rows(c, j)[no] = { name = name, items = it } return true end
function DeleteSquadGearSet(c, j, no) rows(c, j)[no] = nil return true end
function GetSquadGearWhen(c, j)
    READS = READS + 1
    if BROKEN then return nil end
    local out = {}
    for i, t in ipairs(WHEN[c .. ':' .. j] or {}) do out[i] = t end
    return out
end
function SaveSquadGearWhen(c, j, list)
    if BROKEN then return false end
    local out = {}
    for i, t in ipairs(list) do assert(#t <= 120); out[i] = t end
    WHEN[c .. ':' .. j] = out
    return true
end

local W = require('modules/custom/lua/squad_gearwhen')
local G = require('modules/custom/lua/squad_gearsets')
local ME, RDM = 5, 5

print('== a row, written and read')
for _, text in ipairs({ 'mfight;0;1;', 'midle;0;2;mpb50', 'mrest;0;3;', 'ma;1;0;', 'sk33;0;2;', 'el1;0;3;wd', 'fa1;1;2;', 'sp4;0;16;', 'sp4;0;32;;31', 'ja;0;1;', 'jgwaltz;0;1;',
    'ja35;0;1;', 'ws;0;1;nm', 'ws42;0;1;tpa2000', 'ra;1;2;', 'pa;0;1;', 'pgrage;0;1;', 'pa634;0;1;', 'ma;0;1;and(night,or(mpb50,hpb25),st43)' }) do
    local row, why = W.readRow(text)
    check('read and written the same: ' .. text, row ~= nil and W.writeRow(row) == text, why or (row and W.writeRow(row)))
end
for _, text in ipairs({ '', 'x', 'ma', 'zz1;0;1;', 'sk99;0;1;', 'sk41x;0;1;', 'el9;0;1;', 'el0;0;1;', 'jgnone;0;1;', 'pgastral;0;1;', 'ma;33;0;', 'ma;0;99;', 'ma;-1;0;',
    'ws;1;2;', 'ja35;1;0;', 'mfight;1;0;', 'pa;1;0;', 'ma;0;1;foo', 'ma;0;1;mpb', 'ma;0;1;mpb0', 'ma;0;1;mpb101', 'ma;0;1;night5', 'ma;0;1;and()', 'ma;0;1;and(night',
    'ma;0;1;and(night)x', 'ma;0;1;and', 'ma;0;1;and(and(and(and(night))))', 'ws;0;1;wd', 'mfight;0;1;or(night,wd)', 'ma;0;1;' .. string.rep('x', 90),
    'ma;0;1;or(night,night,night,night,night,night,night,night,night)' }) do
    local row, why = W.readRow(text)
    check('refused, with a reason: ' .. text, row == nil and type(why) == 'string', row and W.writeRow(row))
end

local clock = 1000
local realTime = os.time
os.time = function() return clock end
local BOTS, PLAYERS, TOLD, CARD = {}, {}, {}, {}
function BotIsBot(id) return BOTS[id] == true end
function GetPlayerByID(id) return PLAYERS[id] end
function GetReadOnlyItem(id) return { getName = function() return 'item_' .. id end } end
package.loaded['modules/custom/v2/member'] = true
xi.v2 = { member = { cardOf = function(e) local c = CARD[type(e) == 'number' and e or e.id]; if c then return c[1], c[2] end return nil end } }
local S = dofile('modules/custom/v2/gearswap.lua')

local LV = {}
local function entity(id, isBot)
    local e = { id = id, worn = {}, bag = {}, cvars = {}, job = RDM, engaged = false, effects = {}, party = {}, hp = 100, mp = 100, tp = 0, level = 75, puts = 0, nm = false }
    if isBot then BOTS[id] = true end
    PLAYERS[id] = e
    function e:getID() return self.id end
    function e:getName() return 'E' .. self.id end
    function e:getMainJob() return self.job end
    function e:getCharVar(k) return self.cvars[k] or 0 end
    function e:setCharVar(k, v) self.cvars[k] = v end
    function e:setLocalVar(k, v) self['var_' .. k] = v end
    function e:removeListener() end
    function e:addListener() end
    function e:getEquipID(slot) return self.worn[slot] or 0 end
    function e:isEngaged() return self.engaged end
    function e:hasStatusEffect(x) return self.effects[x] == true end
    function e:getParty() return self.party end
    function e:getHPP() return self.hp end
    function e:getMPP() return self.mp end
    function e:getTP() return self.tp end
    function e:getWeather() return self.weather or 0 end
    function e:getTarget() return self.foe end
    function e:getItemCount(it) local n = 0 for _, i in ipairs(self.bag) do if i.id == it then n = n + 1 end end return n end
    function e:findItems(it)
        local out = {}
        for _, i in ipairs(self.bag) do if i.id == it then out[#out + 1] = { getLocationID = function() return 0 end, state = function() return i.worn and EQUIPPED or 0 end } end end
        return out
    end
    function e:getJobLevel() return 75 end
    function e:canEquipItem(it, chk) return not chk or (LV[it] or 1) <= self.level end
    function e:equipItem(it, _, slot)
        for _, i in ipairs(self.bag) do
            if i.id == it and not i.worn then self:unequipItem(slot); i.worn, self.worn[slot] = slot, it; self.puts = self.puts + 1; return end
        end
    end
    function e:unequipItem(slot) for _, i in ipairs(self.bag) do if i.worn == slot then i.worn = nil end end self.worn[slot] = nil end
    function e:add(it) self.bag[#self.bag + 1] = { id = it } end
    function e:printToPlayer(text) TOLD[#TOLD + 1] = text end
    return e
end

local me, bot = entity(ME, false), entity(16000500, true)
CARD[bot.id] = { 31, ME }
bot.party = { me, bot }
local OUTFIT = { [0] = 100, [4] = 104, [5] = 105 }
local mate = { id = 31, mjob = RDM }
xi.recruits = { mateRow = function() return mate end, kit = { wearing = function() local o = {} for k, v in pairs(OUTFIT) do o[k] = v end return o end } }
for slot, id in pairs(OUTFIT) do bot:add(id); bot:equipItem(id, 0, slot) end
local function wears(t) for slot = 0, 15 do if (bot.worn[slot] or 0) ~= (t[slot] or 0) then return false, slot .. '=' .. (bot.worn[slot] or 0) end end return true end
local BUSY = false
function SquadActionBusy() return BUSY end

-- the sets: number = place. Each piece is <set no> * 1000 + slot
local NAMES = { 'Idle', 'TP', 'Fast Cast', 'Cure', 'Nuke', 'Fire', 'Obi', 'WS', 'Refresh' }
local SLOTS = { { 5 }, { 5, 6 }, { 4, 6 }, { 4, 5 }, { 0, 4, 5 }, { 0, 10 }, { 10 }, { 0, 5 }, { 5 } }
for no, name in ipairs(NAMES) do
    local items = {}
    for _, slot in ipairs(SLOTS[no]) do items[slot] = no * 1000 + slot; bot:add(no * 1000 + slot) end
    assert(G.save(me, RDM, name, items).no == no)
end
local function setList(...)
    local out = {}
    for i, text in ipairs({ ... }) do out[i] = assert(W.readRow(text)) end
    assert(W.save(me, RDM, out))
    S.rules(bot, nil)
end
local function nos(list) return table.concat(list, ',') end
local function resolve(kind, id) local a, b = W.resolve(me, RDM, bot, kind, id) return nos(a) .. '/' .. nos(b) end

print('== the order: the widest first, whatever the order of the list')
setList('sp147;0;1;', 'fa30;0;2;', 'el1;0;3;', 'sk36;0;4;', 'ma;0;5;')
check('Fire IV: all spells, magic type, element, family, the spell', resolve('ma', 147) == '/5,4,3,2,1', resolve('ma', 147))
check('Stone: all spells and the magic type only', resolve('ma', 159) == '/5,4', resolve('ma', 159))
check('Cure: all spells only', resolve('ma', 1) == '/5')
check('not for an ability with the same number', resolve('ja', 147) == '/')
setList('ja192;0;1;', 'jgwaltz;0;2;', 'ja;0;3;', 'jgroll;0;4;', 'ws42;0;5;', 'ws;0;6;', 'pa634;0;7;', 'pgrage;0;8;', 'pa;0;9;', 'ra;3;2;')
check('Curing Waltz III: all abilities, Waltzes, the ability', resolve('ja', 192) == '/3,2,1')
check('a roll: all abilities, Phantom Rolls', resolve('ja', 98) == '/3,4')
check('Provoke: all abilities', resolve('ja', 35) == '/3')
check('a weapon skill: all, the one', resolve('ws', 42) == '/6,5' and resolve('ws', 1) == '/6')
check('a Rage pact: all pacts, Rage, the pact; no ability row', resolve('pact', 634) == '/9,8,7')
check('a Ward pact and a two-hour pact: all pacts only', resolve('pact', 595) == '/9' and resolve('pact', 999) == '/9')
check('ranged: Precast and Midcast', resolve('ra', 0) == '3/2')
setList('ma;3;0;', 'sk36;0;5;', 'el1;0;6;')
check('Precast and Midcast each by themselves', resolve('ma', 147) == '3/5,6' and resolve('ma', 1) == '3/')
setList('ma;0;7;night', 'sp147;0;6;', 'ma;0;5;', 'ma;0;9;night')
check('a condition that is not true: its row is left out', resolve('ma', 147) == '/5,6')
HOUR = 20
check('true: on top of every plain row, in the list\'s order, however wide', resolve('ma', 147) == '/5,6,7,9', resolve('ma', 147))
HOUR = 12
check('a spell nobody knows: only the widest row', resolve('ma', 4711) == '/5')

print('== conditions')
local function holds(text, element) return W.holds(W.readCondition(text), bot, element) end
HOUR = 18; check('18:00 is night', holds('night') and not holds('day'))
HOUR = 5; check('5:00 is night', holds('night'))
HOUR = 6; check('6:00 is day', holds('day') and not holds('night'))
bot.hp, bot.mp, bot.tp = 50, 49, 1000
check('below and at least', not holds('hpb50') and holds('hpa50') and holds('mpb50') and not holds('mpa50') and holds('tpa1000') and not holds('tpb1000'))
bot.effects[REFRESH] = true
check('a status effect', holds('st43') and not holds('st44'))
bot.effects[REFRESH] = nil
check('no target: no notorious monster', not holds('nm'))
bot.foe = { isNM = function() return true end }
check('the target is one', holds('nm'))
bot.foe = { isNM = function() return false end }
check('the target is not', not holds('nm'))
bot.foe = nil
DAY, bot.weather = 1, 0
check('the day is the spell\'s', holds('wd', 1) and not holds('wd', 2))
DAY, bot.weather = 8, 5
check('the weather is the spell\'s (a double one too)', holds('wd', 1) and not holds('wd', 6))
check('a spell without an element never matches', not holds('wd', 0) and not holds('wd', nil))
bot.weather = 0
check('and / or', holds('and(hpa50,mpb50)') and not holds('and(hpa50,mpa50)') and holds('or(mpa50,hpa50)') and not holds('or(mpa50,night)') and holds('and(or(night,day),mpb50)'))
bot.hp, bot.mp, bot.tp = 100, 100, 0
HOUR = 12

print('== on the body')
-- the plan's example: Precast Fast Cast; Midcast Nuke with the Fire set's staff and obi on top
setList('ma;3;0;', 'sk36;0;5;', 'el1;0;6;')
check('before: its outfit', wears(OUTFIT), select(2, wears(OUTFIT)))
check('the rule needs no set of its own', S.before(bot, 'ma', 147, 0) == true)
check('the cast begins in the Precast set alone', wears({ [0] = 100, [4] = 3004, [5] = 105, [6] = 3006 }), select(2, wears({ [0] = 100, [4] = 3004, [5] = 105, [6] = 3006 })))
S.started(bot)
check('it lands in Nuke with the staff and the obi of Fire on top, the Precast gone', wears({ [0] = 6000, [4] = 5004, [5] = 5005, [10] = 6010 }),
    select(2, wears({ [0] = 6000, [4] = 5004, [5] = 5005, [10] = 6010 })))
S.after(bot)
check('afterwards: its outfit', wears(OUTFIT), select(2, wears(OUTFIT)))
S.before(bot, 'ma', 1, 0)
S.started(bot)
check('a Cure has only a Precast: the outfit again when it lands', wears(OUTFIT) and S.acting(bot))
S.after(bot)
setList('sk36;0;5;')
S.before(bot, 'ma', 147, 0)
check('no Precast row: nothing changes as the cast begins', wears(OUTFIT) and S.acting(bot))
BUSY, clock = true, clock + 2
S.tick(bot)
check('the map server never said the cast began: the next think puts the Midcast on', bot.worn[0] == 5000)
S.after(bot)
BUSY = false
check('an action no row fits: nothing, the engine is told so', S.before(bot, 'ma', 1, 0) == false and not S.acting(bot) and S.before(bot, 'ja', 35, 0) == false)
check('a Blood Pact is only asked for with a row that fits it', S.wants(bot, 'pact', 634) == false)
setList('pgrage;0;5;')
check('... and is then', S.wants(bot, 'pact', 634) == true and S.wants(bot, 'pact', 595) == false)

setList('sk36;0;5;')
S.before(bot, 'ma', 147, 0)
S.started(bot)
check('the next action has no row: the last one\'s set is off before it begins', S.before(bot, 'ma', 1, 0) == false and wears(OUTFIT) and not S.acting(bot))


print('== a mate without an outfit that wears a piece of the set already')
do
    local kept = OUTFIT
    OUTFIT = {}
    setList('ma;3;0;', 'sk36;0;5;', 'el1;0;6;')
    bot:equipItem(6000, 0, 0)
    local own = { [0] = 6000, [4] = 104, [5] = 105 }
    check('(it holds the staff of the set as its own)', wears(own), select(2, wears(own)))
    bot.puts = 0
    S.before(bot, 'ma', 147, 0)
    S.started(bot)
    check('the spell lands in the sets, the staff stays on', wears({ [0] = 6000, [4] = 5004, [5] = 5005, [10] = 6010 }))
    S.after(bot)
    check('after it the staff is still there, and its own gear', wears(own), select(2, wears(own)))
    S.before(bot, 'ma', 147, 0)
    S.started(bot)
    S.after(bot)
    check('... also after the next one', wears(own), select(2, wears(own)))
    setList('midle;0;6;')
    clock = clock + 1
    S.tick(bot)
    me.engaged = true
    clock = clock + 1
    S.tick(bot)
    check('a mode\'s piece that the kit had put on comes off with the mode, as before', bot.worn[0] == nil, bot.worn[0])
    me.engaged = false
    OUTFIT = kept
    S.changed(me)
    setList('sk36;0;5;')
    for slot, id in pairs(OUTFIT) do bot:equipItem(id, 0, slot) end
    check('(its outfit again)', wears(OUTFIT), select(2, wears(OUTFIT)))
end

print('== a Bard\'s area sleep')
local function songs() clock = clock + 1; S.tick(bot); return bot['var_' .. S.SONGS_VAR] end
check('not a Bard: as with no list', songs() == 0)
bot.job, mate.mjob = 10, 10
local function bardList(...)
    local out = {}
    for i, text in ipairs({ ... }) do out[i] = assert(W.readRow(text)) end
    assert(W.save(me, 10, out))
end
G.save(me, 10, 'Harp', { [2] = 17000 })
G.save(me, 10, 'Song', { [5] = 2005 })
S.rules(bot, nil)
check('a Bard without rows: 0, a rule that names a set counts', songs() == 0)
bardList('sk40;0;2;')
check('songs in a set without an instrument: 1', songs() == 1)
bardList('sk40;0;2;', 'fa60;0;1;night')
check('a harp for the lullaby, also by a condition not true now: 2', songs() == 2)
bardList('sk40;1;2;')
check('a harp only as the song begins: it lands without it, 1', songs() == 1)
bardList('sk33;0;1;')
check('a harp for other spells only: 1', songs() == 1)
bardList('ma;0;1;')
check('a harp for all spells: 2', songs() == 2)
me.cvars[S.LOCK_VAR .. 31] = 1
check('Lock weapons: no instrument is changed, 1', songs() == 1)
me.cvars[S.LOCK_VAR .. 31] = nil
S.rules(bot, nil)
check('told as its rules are put in, before its first think', bot['var_' .. S.SONGS_VAR] == 2)
bot.job, mate.mjob = RDM, RDM

print('== a weapon skill, Lock weapons, a set put on by hand')
setList('ws;0;8;', 'sk36;5;5;')
bot.worn[0] = 100
S.before(bot, 'ws', 42, 0)
check('a weapon skill\'s set never changes a weapon', bot.worn[0] == 100 and bot.worn[5] == 8005)
S.after(bot)
me.cvars[S.LOCK_VAR .. 31] = 1
S.before(bot, 'ma', 147, 0)
check('Lock weapons: no weapon in the Precast', bot.worn[0] == 100 and bot.worn[4] == 5004)
S.started(bot)
check('... nor in the Midcast', bot.worn[0] == 100 and bot.worn[4] == 5004 and bot.worn[5] == 5005)
S.after(bot)
me.cvars[S.LOCK_VAR .. 31] = nil
setList('ma;0;5;', 'midle;0;1;')
me.cvars[S.WEAR_VAR .. 31] = RDM * 100 + 9
check('a set put on by hand: no row counts', S.before(bot, 'ma', 147, 0) == false)
S.tick(bot)
check('... and no mode either', bot.worn[5] == 9005, bot.worn[5])
me.cvars[S.WEAR_VAR .. 31] = nil
S.changed(me)
S.tick(bot)
check('taken off: the list again', bot.worn[5] == 1005, bot.worn[5])

print('== Level Sync')
LV[5004], LV[5000] = 75, 75
bot.level = 30
S.before(bot, 'ma', 147, 0)
S.started(bot)
check('a piece above its level is left out, the rest of the set goes on', bot.worn[0] == 100 and bot.worn[4] == 104 and bot.worn[5] == 5005)
S.after(bot)
setList('ma;0;4;', 'sk36;0;5;')
S.before(bot, 'ma', 147, 0)
S.started(bot)
check('... and that slot shows the wider row\'s piece', bot.worn[4] == 4004 and bot.worn[5] == 5005)
S.after(bot)
xi.settings = { map = { DISABLE_GEAR_SCALING = false } }
S.before(bot, 'ma', 147, 0)
S.started(bot)
check('with gear scaling on it is worn', bot.worn[4] == 5004 and bot.worn[0] == 5000)
S.after(bot)
xi.settings, LV, bot.level = nil, {}, 75

print('== the modes')
setList('midle;0;1;', 'mfight;0;2;', 'mrest;0;9;', 'mfight;0;9;mpb50')
clock = clock + 1
S.tick(bot)
check('out of a fight: Idle', wears({ [0] = 100, [4] = 104, [5] = 1005 }), select(2, wears({ [0] = 100, [4] = 104, [5] = 1005 })))
me.engaged = true
S.tick(bot)
check('a fight begins: TP at once, in the same second', bot.worn[5] == 2005 and bot.worn[6] == 2006)
bot.mp = 40
S.tick(bot)
check('a condition is not looked at twice in a second', bot.worn[5] == 2005)
clock = clock + 1
S.tick(bot)
check('a second later: Refresh on top of TP', bot.worn[5] == 9005 and bot.worn[6] == 2006, bot.worn[5])
bot.mp, bot.puts = 60, 0
for _ = 1, 3 do clock = clock + 1; S.tick(bot) end
check('MP over the limit again: it stays for a while', bot.worn[5] == 9005 and bot.puts == 0)
local layer = S.layer(bot, me, 31, { [5] = 105 })
check('and the kit is told the same', layer[5] == 9005)
clock = clock + 2
S.tick(bot)
check('after five seconds it changes back', bot.worn[5] == 2005, bot.worn[5])
bot.mp, bot.puts = 49, 0
for i = 1, 20 do clock = clock + 1; bot.mp = i % 2 == 0 and 49 or 51; S.tick(bot) end
check('MP going up and down for 20 seconds: at most four changes', bot.puts <= 4, bot.puts)
bot.mp = 40
me.engaged = false
S.tick(bot)
check('the fight ends: Idle at once, whatever was held', bot.worn[5] == 1005)
me.engaged = true
S.tick(bot)
check('a fight begins with low MP: Refresh from the start', bot.worn[5] == 9005)
bot.mp = 100
clock = clock + 10
setList('mfight;0;2;', 'mfight;0;9;mpb50', 'sk36;0;5;')
S.tick(bot)
S.before(bot, 'ma', 147, 0)
S.started(bot)
bot.mp = 30
S.after(bot)
check('the cast took its MP: looked at right after it', bot.worn[5] == 9005, bot.worn[5])
bot.mp = 100
bot.effects[HEALING], me.engaged = true, false
S.tick(bot)
check('resting without a row for it: its outfit', wears(OUTFIT), select(2, wears(OUTFIT)))
bot.effects[HEALING] = nil

print('== resting gear that changes the max HP and MP (2027-01-02, Discord blitz)')
do
    -- the idle set (1005) has 30 MP more, the resting set (9005) 75 HP more
    local life = { hp = 900, mp = 585 }
    function bot:getMaxHP() return 900 + (self.worn[5] == 9005 and 75 or 0) end
    function bot:getMaxMP() return 615 + (self.worn[5] == 1005 and 30 or 0) end
    function bot:getHP() return math.min(life.hp, self:getMaxHP()) end
    function bot:getMP() return math.min(life.mp, self:getMaxMP()) end
    local function think() clock = clock + 1; S.tick(bot) end
    local function usual() return (bot.var_SQUAD_REST_HP or 0) .. '/' .. (bot.var_SQUAD_REST_MP or 0) end
    me.engaged = false
    setList('midle;0;1;', 'mrest;0;9;')
    think()
    check('standing: its usual gear, and its rules go by what it has', bot.worn[5] == 1005 and usual() == '0/0', usual())
    bot.effects[HEALING] = true
    think()
    check('it sits for MP: the resting set, and its rules go by its usual gear', bot.worn[5] == 9005 and usual() == '900/645', bot.worn[5] .. ' ' .. usual())
    think()
    check('it sits on: the same numbers, not those of the set', usual() == '900/645')
    S.changed(me)
    think()
    think()
    check('its sets are changed meanwhile: still its usual gear', usual() == '900/645', usual())
    life.hp, life.mp = 900, 615
    check('all the MP this set can hold: its usual gear goes on while it sits', S.finishRest(bot) and bot.worn[5] == 1005 and usual() == '0/0', bot.worn[5] .. ' ' .. usual())
    bot.effects[HEALING] = nil
    think()
    check('up: its usual gear', bot.worn[5] == 1005 and usual() == '0/0')
    life.mp = 400
    bot.effects[HEALING] = true
    think()
    setList()
    S.changed(me) -- (as !squad gearwhen does)
    think()
    think() -- (the kit's turn first, the list a second later)
    check('its list goes away meanwhile: nothing is left behind', usual() == '0/0', usual())
    bot.effects[HEALING] = nil
    bot.getMaxHP, bot.getMaxMP, bot.getHP, bot.getMP = nil, nil, nil, nil
    setList('mfight;0;2;')
    think()
end

print('== the sets an old Rule Set names, and the list')
W.save(me, RDM, {})
TOLD = {}
local OLD = { gear = { idle = 'Idle' }, rules = { { id = 'r1', gs = 'Cure', gss = 'Fast Cast' } } }
S.rules(bot, OLD)
clock = clock + 1
S.tick(bot)
check('an empty list: its outfit, whatever the Rule Set names', wears(OUTFIT) and S.before(bot, 'ma', 1, 0) == false and #S.setsFor(bot).modes == 0, select(2, wears(OUTFIT)))
check('and its player is told once', #TOLD == 1 and TOLD[1] == S.MOVED and me.cvars[S.MOVED_VAR] == 1)
W.save(me, RDM, { W.readRow('mfight;0;2;') })
S.changed(me)
S.tick(bot)
check('one row in the list: only the list counts', wears(OUTFIT) and S.before(bot, 'ma', 1, 0) == false, select(2, wears(OUTFIT)))
local used = S.setsFor(bot)
check('the kit hands out the list\'s sets', table.concat(used.modes, ',') == 'TP' and #used.rules == 0)
setList('mfight;0;2;', 'ma;3;4;', 'ws;0;8;night')
used = S.setsFor(bot)
check('... all of them, also the ones with a condition', table.concat(used.modes, ',') == 'TP' and table.concat(used.rules, ',') == 'Fast Cast,Cure,WS', table.concat(used.rules, ','))
READS = 0
for _ = 1, 50 do S.tick(bot); S.before(bot, 'ma', 1, 0); S.after(bot) end
check('the table is not read at every action', READS == 0, READS)
BROKEN = true
W.forget()
check('a table that cannot be read: nil, never an empty list', W.list(me, RDM) == nil and W.dropSet(me, RDM, 2) == false)
BROKEN = false
W.forget()

print('== (2027-01-02) rows for one mate')
do
    setList('ma;3;0;', 'sp4;0;4;', 'ma;0;7;night', 'ma;0;5;;31', 'sp4;0;6;;31', 'ma;0;9;;77', 'midle;0;1;', 'midle;0;9;;31', 'mfight;0;2;;77')
    HOUR = 20
    local function own(mate, kind, id) local a, b = W.resolve(me, RDM, bot, kind, id, { mate = mate }) return nos(a) .. '/' .. nos(b) end
    check('nobody in particular: the shared rows only', own(nil, 'ma', 4) == '3/4,7', own(nil, 'ma', 4))
    check('its own rows over ALL shared ones, those with a condition too', own(31, 'ma', 4) == '3/4,7,5,6', own(31, 'ma', 4))
    check('another mate has its own', own(77, 'ma', 4) == '3/4,7,9')
    HOUR = 12
    local all, turned, bare = W.resolveMode(me, RDM, bot, 'idle', { mate = 31 })
    check('a mode: its own set over the shared one', nos(all) == '1,9' and turned == false and nos(bare) == '1,9', nos(all))
    check('... not for another', nos((W.resolveMode(me, RDM, bot, 'idle', { mate = 77 }))) == '1')
    local a, b = W.setsUsed(me, RDM, 31), W.setsUsed(me, RDM, 77)
    check('the pieces of its own rows only', a.actions[5] and a.actions[6] and not a.modes[2] and b.modes[2] and not b.actions[5])
    check('a landing it may have', W.possible(me, RDM, 'ma', 1, 31)[5] and not W.possible(me, RDM, 'ma', 1, 77)[5])
    bot.party = { bot }
    S.changed(me); clock = clock + 10; S.tick(bot)
    check('on the body: the mate with that card', bot.worn[5] == 9005, bot.worn[5])
    bot.party = { me, bot }
    W.moveMate(me, 31, 4294967000)
    check('its card gets another id: its rows go along', WHEN[ME .. ':' .. RDM][4] == 'ma;0;5;;4294967000' and #WHEN[ME .. ':' .. RDM] == 9, WHEN[ME .. ':' .. RDM][4])
    W.moveMate(me, 77, nil)
    check('a deleted mate: its rows go, the others stay', #W.list(me, RDM) == 7)
    W.moveMate(me, 4294967000, nil)
    check('... and in words', W.say(assert(W.readRow('ma;0;5;;31')), function() return 'Nuke' end, function(id) return id == 31 and 'Mira' end) == 'only Mira, All spells: Precast no change, Midcast Nuke')
    W.dropSet(me, RDM, 4)
    check('a deleted set is out of them too', WHEN[ME .. ':' .. RDM][2] == 'sp4;0;0;')
end

print('== (2027-01-02, the owner) a mate logs in: its pieces come before it looks for them')
do
    setList('midle;0;1;', 'mfight;0;2;', 'sk36;0;5;')
    local new = entity(16000900, true)
    CARD[new.id] = { 31, ME }
    new.party = { me, new }
    for slot, id in pairs(OUTFIT) do new:add(id); new:equipItem(id, 0, slot) end
    local kit, handed = xi.recruits.kit, 0
    kit.now = function(b)
        handed = handed + 1
        for _, name in ipairs(S.setsFor(b).modes) do for _, id in pairs(G.find(me, RDM, name).items) do if b:getItemCount(id) == 0 then b:add(id) end end end
        return true
    end
    TOLD = {}
    S.rules(new, nil)
    for _ = 1, 3 do clock = clock + 1; S.tick(new) end
    check('handed out at its first think, and worn', handed == 1 and new.worn[5] == 1005, handed .. ' ' .. tostring(new.worn[5]))
    check('not a word about pieces it does not carry', #TOLD == 0, TOLD[1])
    S.rules(new, nil)
    clock = clock + 1; S.tick(new)
    check('its rules put in again in the same stay: nothing is handed out again', handed == 1, handed)
    S.forget(new.id)
    S.rules(new, nil)
    clock = clock + 1; S.tick(new)
    check('a new stay: again', handed == 2, handed)
    kit.now = nil
    S.forget(new.id)
    PLAYERS[new.id], TOLD = nil, {}
end

print('== (2027-01-02) new conditions')
do
    local foe = { id = 900, level = 78, eva = 300, getID = function(s) return s.id end, isAlive = function(s) return not s.dead end, getMainLvl = function(s) return s.level end,
        getTarget = function(s) return s.at end, isNM = function() return true end }
    bot.getMainLvl, bot.getSubJob, bot.getPet = function() return 75 end, function() return 13 end, function(s) return s.pet end
    bot.getNotorietyList = function() return { foe } end
    me.getTarget = function() return foe end
    bot.foe, bot.engaged, me.engaged = nil, false, true
    check('it stands back: the level of what its party fights', holds('lva3') and not holds('lva4') and holds('nm'))
    me.engaged = false
    check('nobody fights: no level', not holds('lva1'))
    check('an enemy near it that looks at another', not holds('hate'))
    foe.at = bot
    check('an enemy attacks it', holds('hate'))
    foe.dead = true
    check('a dead one does not', not holds('hate'))
    foe.dead = nil
    check('support job', holds('sj13') and not holds('sj1'))
    check('no pet', not holds('pet'))
    bot.pet = { isAlive = function() return true end }
    check('a pet', holds('pet'))
    bot.pet = nil
    local ACC = { [2005] = 0, [2006] = 0, [8005] = 30, [8000] = 0 }
    xi.mod = { ACC = 25, DEX = 9 }
    local plainItem = GetReadOnlyItem
    GetReadOnlyItem = function(id) local o = plainItem(id) o.getMod = function(_, m) return m == 25 and (ACC[id] or 0) or 0 end return o end
    local asked = 0
    xi.combat = { physicalHitRate = { getPhysicalHitRate = function(b, f, bonus)
        asked = asked + 1
        local acc = 320 + bonus
        for _, id in pairs(b.worn) do acc = acc + (ACC[id] or 0) end
        return (75 + (acc - f.eva) / 2) / 100
    end } }
    check('hit rate: not out of a fight', not holds('hrb99') and asked == 0)
    for _, text in ipairs({ 'ma;0;1;hrb85', 'ra;0;1;and(night,hrb85)', 'pa;0;1;hrb85', 'ws;0;1;hrb0', 'ws;0;1;sj23', 'ma;0;33;', 'ma;0;1;;0', 'ma;0;1;;x', 'ma;0;1;;4294967296' }) do
        check('refused: ' .. text, W.readRow(text) == nil)
    end
    for _, text in ipairs({ 'mfight;0;32;and(hrb85,lva10);4294967295', 'ws;0;1;or(hate,pet);7', 'ja;0;1;sj13' }) do
        check('read and written the same: ' .. text, W.readRow(text) ~= nil and W.writeRow(W.readRow(text)) == text)
    end

    -- the accuracy set (number 8, body +30 accuracy = 15 %) under 80 %: 75 + (320 - 300) / 2 = 85 %, then 75 %
    setList('mfight;0;2;', 'mfight;0;8;hrb80')
    bot.foe, bot.engaged, foe.at = foe, true, nil
    local function think(n) for _ = 1, n or 1 do clock = clock + 1; S.tick(bot) end end
    think(2)
    check('it hits often enough: the plain set', bot.worn[5] == 2005, bot.worn[5])
    foe.eva = 320
    think(8)
    check('another enemy, 75 %: the accuracy set goes on', bot.worn[5] == 8005, bot.worn[5])
    local puts = bot.puts
    think(30)
    check('with it on it hits 90 %, and it STAYS on (asked without its own accuracy)', bot.worn[5] == 8005 and bot.puts == puts, bot.puts - puts)
    foe.eva = 308
    think(8)
    check('81 % without it: still on (the margin)', bot.worn[5] == 8005)
    foe.eva = 300
    think(8)
    check('85 %: off', bot.worn[5] == 2005, bot.worn[5])
    setList('mfight;0;2;', 'mfight;0;9;hate')
    foe.at = bot
    think(8)
    check('an enemy attacks it: that set', bot.worn[5] == 9005)
    foe.at = nil
    think(8)
    check('and off again', bot.worn[5] == 2005)
    setList('ws;0;8;hrb80', 'mfight;0;2;')
    foe.eva = 320
    check('a weapon skill by the hit rate', resolve('ws', 42) == '/8')
    foe.eva = 300
    check('... not needed', resolve('ws', 42) == '/')
    bot.foe, bot.engaged = nil, false
    GetReadOnlyItem = plainItem

    -- the magic hit rate: 60 + the accuracy of what it wears - the target's evasion
    for _, text in ipairs({ 'ma;0;1;mrb70', 'sk35;0;32;and(mrb70,night);31', 'sp147;1;0;night' }) do
        check('read and written the same: ' .. text, W.readRow(text) ~= nil and W.writeRow(W.readRow(text)) == text)
    end
    for _, text in ipairs({ 'mfight;0;1;mrb70', 'ws;0;1;mrb70', 'ra;0;1;or(night,mrb70)', 'ma;1;0;mrb70', 'ma;1;2;and(night,mrb70)', 'ma;0;1;mrb0', 'ma;0;1;mrb100' }) do
        check('refused: ' .. text, W.readRow(text) == nil)
    end
    local MACC, rates, seen = { [8005] = 30, [2005] = 5 }, 0, nil
    xi.skill = { SINGING = 40, DARK_MAGIC = 37 }
    xi.spells = { damage = { pTable = { [147] = { 48, 20 } } }, absorb = { absorbStatData = {} },
        enfeebling = { getAccuracyData = function(id) if id == 57 then return 13, 49, 0 end end, getSongAccuracyData = function() return 2, 0 end } }
    xi.data.statusEffect = { isTargetImmune = function(f) return f.immune == true end }
    xi.combat.magicBurst = { getMagicBurstTier = function() return 0 end }
    xi.combat.magicHitRate = { getMagicHitRate = function(b, f, p)
        rates, seen = rates + 1, p
        local acc = 60
        for _, id in pairs(b.worn) do acc = acc + (MACC[id] or 0) end
        return (acc - f.meva) / 100
    end }
    local realSpell = GetSpell
    GetSpell = function(id) local s = realSpell(id) if s then s.getSpellGroup = function() return 2 end end return s end
    foe.isMob, foe.meva = function() return true end, 0
    setList('midle;0;1;', 'ma;4;2;', 'ma;0;8;mrb70')
    think(8)
    local plain = bot.worn[5]
    local function cast(id, target)
        rates = 0
        local began = S.before(bot, 'ma', id)
        local pre = bot.worn[5]
        S.started(bot, target)
        local landed = bot.worn[5]
        S.after(bot)
        return began, pre, landed
    end
    local _, pre, landed = cast(147, foe)
    check('65 % in its Midcast set: the accuracy set over it as the cast begins', pre == 4005 and landed == 8005 and rates == 1, pre .. ' ' .. landed .. ' ' .. rates)
    check('asked with the spell\'s own numbers', seen.actorStat == 48 and seen.bonusMacc == 20 and seen.magicalElement == 1 and seen.skillType == 36 and seen.effectId == nil)
    check('after it: as before', bot.worn[5] == plain, bot.worn[5])
    foe.meva = -10
    _, pre, landed = cast(147, foe)
    check('an enemy it lands on 75 %: the usual set', pre == 4005 and landed == 2005, landed)
    foe.meva = 0
    _, _, landed = cast(57, foe)
    check('an enfeebling spell, by its effect and stat', landed == 8005 and seen.effectId == 13 and seen.actorStat == 49)
    foe.immune = true
    _, _, landed = cast(57, foe)
    check('an immune enemy: no set helps', landed == 2005 and rates == 0)
    foe.immune = nil
    _, _, landed = cast(147, { isMob = function() return false end })
    check('on a friend: never', landed == 2005 and rates == 0)
    _, _, landed = cast(1, foe)
    check('a spell without such numbers: never', landed == 2005 and rates == 0)
    _, _, landed = cast(147, nil)
    check('no word of the target: the usual set', landed == 2005)
    setList('midle;0;1;', 'sk36;0;8;mrb70')
    think(8)
    local began
    began, pre, landed = cast(147, foe)
    check('the only row for the spell: nothing for the start, then the set', began == true and pre == plain and landed == 8005, tostring(began) .. ' ' .. pre .. ' ' .. landed)
    foe.meva = -20
    began, _, landed = cast(147, foe)
    check('... and not when it lands anyway', landed == plain and bot.worn[5] == plain)
    check('no row for a cure: no set at all', S.before(bot, 'ma', 1) == false)
    xi.combat.magicHitRate.getMagicHitRate = function() error('broken') end
    _, _, landed = cast(147, foe)
    check('an error in the calculation: the usual gear', landed == plain and not S.acting(bot))
    check('its set is one it may land in (so it carries it)', W.possible(me, RDM, 'ma', 147, 31)[8] == true)
    check('in words', W.say(assert(W.readRow('sk36;0;8;mrb70')), function() return 'Acc' end):find('the spell lands less than 70%%') ~= nil)
    GetSpell = realSpell
    setList('midle;0;1;')
    think(2)
end

print('== !squad gearwhen')
local U = dofile('modules/custom/lua/squad_gearwhen_ui.lua')
local LINES = {}
local deps = { say = function(_, t) LINES[#LINES + 1] = t end, jobNames = { [RDM] = 'RDM' } }
local card31 = { id = 31, slot = 2, name = 'Mira', mjob = RDM }
local function run(...) LINES = {}; U.command(me, card31, { ... }, deps) end
W.save(me, RDM, {})
run('list')
check('empty: the end line', #LINES == 2 and LINES[1] == 'squadpanel:gwm|2|31' and LINES[2] == 'squadpanel:gwe|2|0|60|RDM|-', LINES[2])
run('save', '1', '3', 'midle;0;1;')
run('save', '2', '3', 'ma;3;0;')
check('nothing is changed or said before the last row', #LINES == 0 and #W.list(me, RDM) == 0)
run('save', '3', '3', 'sk33;0;4;mpb50')
check('the last row: the whole list', #W.list(me, RDM) == 3 and #LINES == 5 and LINES[3] == 'squadpanel:gw|2|3|sk33;0;4;mpb50' and LINES[5] == 'squadpanel:gwe|2|3|60|RDM|-', LINES[3])
run('save', '1', '2', 'midle;0;2;')
run('save', '2', '2', 'ws;3;4;')
check('a row that cannot be: said which, nothing changed', #W.list(me, RDM) == 3 and LINES[#LINES]:find('Row 2: only spells and ranged attacks have a Precast', 1, true) ~= nil, LINES[#LINES])
run('save', '1', '3', 'midle;0;2;')
run('save', '3', '3', 'ma;0;4;')
check('a row lost on the way: nothing changed', #W.list(me, RDM) == 3 and LINES[#LINES]:find('did not arrive whole', 1, true) ~= nil)
run('save', '1', '1', 'midle;0;12;')
check('a set that is not there', LINES[#LINES]:find('there is no gear set number 12', 1, true) ~= nil and #W.list(me, RDM) == 3)
run('save', '0', '0')
check('save 0 0: empty', #W.list(me, RDM) == 0 and #LINES == 2)
run('save', '1', '4', 'midle;0;1;/ma;3;0;/sk33;0;4;mpb50', 'RDM')
check('several rows in one command, more to come: nothing said yet', #LINES == 0)
run('save', '4', '4', 'ws;0;8;', 'RDM')
check('... and the rest: the whole list', table.concat(WHEN[ME .. ':' .. RDM], ' ') == 'midle;0;1; ma;3;0; sk33;0;4;mpb50 ws;0;8;' and LINES[6] == 'squadpanel:gwe|2|4|60|RDM|-', LINES[#LINES])
run('save', '1', '1', 'midle;0;1;/ma;3;0;', 'RDM')
check('more rows than said: nothing changed', #W.list(me, RDM) == 4 and LINES[#LINES]:find('did not arrive whole', 1, true) ~= nil)
run('save', '1', '3', 'midle;0;1;/ws;3;0;/ma;3;0;', 'RDM')
check('a row that cannot be, in the middle: its own number', #W.list(me, RDM) == 4 and LINES[#LINES]:find('Row 2: only spells', 1, true) ~= nil, LINES[#LINES])
run('save', '1', '1', 'midle;0;1;', 'WHM')
check('the mate has another job now: nothing changed, said so', #W.list(me, RDM) == 4 and LINES[#LINES]:find('Mira is RDM now: the list for WHM was not saved.', 1, true) ~= nil, LINES[#LINES])
run('save', '0', '0', '-', 'WHM')
check('... emptying it too', #W.list(me, RDM) == 4)
run('save', '0', '0', '-', 'RDM')
check('emptied for its own job', #W.list(me, RDM) == 0)

print('== !squad gearwhen <mate> names')
do
    local asked
    xi.gambitsEditor = {
        mateSpells = function(_, job, lv, sub, subLv) asked = job .. '/' .. lv .. '/' .. sub .. '/' .. subLv return { 'CURE:3', 'CURE_IV:48' }, { 'FIRE_IV:73s', 'HASTE:48', 'NO_SUCH:1' } end,
        mateAbilities = function() return { 'PROVOKE:5s', 'CURING_WALTZ_III:45' } end,
    }
    card31.sjob = 1
    local OUT = nil
    deps.mateBody = function() return OUT end
    function GetSquadWeaponSkillIds(who) return who and { { id = 42, name = 'Savage Blade' } } or nil end
    W.save(me, RDM, { W.readRow('ws1;0;8;'), W.readRow('midle;0;1;and(st44,night)') })
    run('names')
    local got, order, long, kinds = {}, {}, false, true
    for i, l in ipairs(LINES) do
        long = long or #l > 140
        local body = l:match('^squadpanel:gwn|2|(.+)$')
        kinds = kinds and (body ~= nil or i == #LINES)
        for entry in (body or ''):gmatch('[^~]+') do local c, n = entry:match('^(%w+)=(.+)$'); got[c] = n; order[#order + 1] = c end
    end
    check('asked for the job at 75 and its sub job at 37', asked == '5/75/1/37', asked)
    check('only name lines and the end line, none too long', kinds and not long and LINES[#LINES] == string.format('squadpanel:gwne|2|RDM|%d|0', #order), LINES[#LINES])
    check('the spells, by name', got.sp1 == 'Cure' and got.sp4 == 'Cure IV' and got.sp147 == 'Fire IV' and got.sp57 == 'Haste', got.sp4)
    check('the kinds and elements those spells have, no other', got.ma == 'All spells' and got.sk33 == 'Healing magic' and got.sk36 and got.sk34 and not got.sk40 and got.el1 == 'Fire spells' and not got.el2)
    check('a family with two spells, not one with a single spell', got.fa1 == 'Cure (all tiers)' and not got.fa30 and not got.fa50)
    check('abilities and their groups', got.ja == 'All abilities' and got.ja35 == 'Provoke' and got.ja192 == 'Curing Waltz III' and got.jgwaltz == 'Waltzes' and not got.jgroll)
    check('a mate that is not out: all weapon skills, and the one a row names', got.ws == 'All weapon skills' and got.ws1 == 'Combo' and not got.ws42)
    check('no Blood Pacts without a Summoner', not got.pa)
    check('the widest first', order[1] == 'ma' and order[2]:find('^sk'))
    check('a status a row uses is there though it is not in our list', got.st43 == 'Refresh' and got.st44 == '#44', got.st44)
    check('no mode among them', not got.midle)
    OUT, card31.sjob = bot, 15
    run('names')
    local all = table.concat(LINES, '~')
    check('out: its own weapon skills; a Summoner sub: the pacts it can have', all:find('ws42=Savage Blade', 1, true) and all:find('|1$') and all:find('pgrage=Blood Pacts: Rage', 1, true) and all:find('pa634=Predator Claws', 1, true))
    xi.gambitsEditor = nil
    run('names')
    check('without the Gambits lists: what is always there', LINES[1]:find('ws=All weapon skills', 1, true) ~= nil and LINES[#LINES]:find('^squadpanel:gwne|'))
    card31.sjob, deps.mateBody, GetSquadWeaponSkillIds = nil, nil, nil
    W.save(me, RDM, {})
end

run('add', 'healing_magic', 'fast_cast', '4', 'MPB50')
check('add, by names', WHEN[ME .. ':' .. RDM][1] == 'sk33;3;4;mpb50', WHEN[ME .. ':' .. RDM][1])
check('answered in words', LINES[2] == '  1. Healing magic: Precast Fast Cast, Midcast Cure, if its MP is below 50%', LINES[2])
for _, t in ipairs({ { 'in_a_fight', 'mfight' }, { 'Fire_spells', 'el1' }, { 'cure_all_tiers', 'fa1' }, { 'Cure_IV', 'sp4' }, { 'phantom_rolls', 'jgroll' }, { 'provoke', 'ja35' },
    { 'savage_blade', 'ws42' }, { 'all_blood_pacts', 'pa' }, { 'blood_pacts_rage', 'pgrage' }, { 'predator_claws', 'pa634' }, { 'searing_light', 'pa999' }, { 'ranged_attack', 'ra' }, { 'sk36', 'sk36' } }) do
    local r = W.findWhen(t[1])
    check('"' .. t[1] .. '"', r ~= nil and W.writeWhen(r) == t[2], r and W.writeWhen(r))
end
run('add', 'nonsense', '-', '4')
check('no such thing: said, nothing added', #LINES == 1 and LINES[1]:find('"nonsense" is no spell', 1, true) ~= nil and #W.list(me, RDM) == 1)
run('add', 'provoke', 'cure', '-')
check('a Precast on an ability: refused', LINES[1]:find('have a Precast', 1, true) ~= nil and #W.list(me, RDM) == 1)
run('add', 'provoke', '-', 'nosuch')
check('no such set', LINES[1]:find('no gear set "nosuch"', 1, true) ~= nil)
run('add', 'provoke', '-', 'cure')
run('remove', '1')
check('remove', #W.list(me, RDM) == 1 and WHEN[ME .. ':' .. RDM][1] == 'ja35;0;4;')
run('remove', '7')
check('remove a row that is not there', LINES[1] == 'There is no such row.')
local long = false
for i = 2, W.MAX do assert(W.readRow('sp4;3;4;')); W.save(me, RDM, (function() local r = {} for n = 1, i do r[n] = W.readRow('sp4;3;4;and(mpb50,night,nm)') end return r end)()) end
run('add', 'cure', '-', 'cure')
check('the most rows', #W.list(me, RDM) == W.MAX and LINES[1]:find('at most 60', 1, true) ~= nil, LINES[1])
run('show')
for _, l in ipairs(LINES) do long = long or #l >= 150 end
run('list')
for _, l in ipairs(LINES) do long = long or #l >= 150 end
check('every line is under 150 bytes', not long)
run('clear')
check('clear', #W.list(me, RDM) == 0)

print('== a set is renamed or deleted')
local Gu = dofile('modules/custom/lua/squad_gearset_ui.lua')
function GetSquadItemInfo() return { valid = false } end
local gdeps = { say = deps.say, jobNames = deps.jobNames, levelsFor = function() return 75 end, slotNames = {}, hasBit = function() return true end }
card31.equip, card31.race = {}, 1
GetSquadItemInfo = nil
function GetSquadItemInfo() return nil end
setList('midle;0;4;', 'ma;4;5;', 'ws;0;8;')
Gu.command(me, card31, { 'rename', '4', 'Big', 'Cure' }, gdeps)
check('renamed: the rows follow by themselves', W.say(W.list(me, RDM)[1], function(n) return G.byNo(me, RDM, n).name end) == 'Out of a fight: Big Cure')
Gu.command(me, card31, { 'delete', '4' }, gdeps)
check('deleted: no row points at its number, the rows stay', G.byNo(me, RDM, 4) == nil and table.concat(WHEN[ME .. ':' .. RDM], ' ') == 'midle;0;0; ma;0;5; ws;0;8;', table.concat(WHEN[ME .. ':' .. RDM], ' '))
Gu.command(me, card31, { 'new', 'Other' }, gdeps)
check('the next new set gets the number, and no old row wears it', G.byNo(me, RDM, 4).name == 'Other' and resolve('ma', 1) == '/5')
BROKEN = true
W.forget()
Gu.command(me, card31, { 'delete', '5' }, gdeps)
check('the list cannot be read: the set is not deleted', G.byNo(me, RDM, 5) ~= nil)
BROKEN = false
W.forget()
WHEN[ME .. ':' .. RDM] = { 'future9;1;2;x', 'ma;0;5;' }
W.forget()
check('a row of a later version does nothing ...', resolve('ma', 1) == '/5' and #W.list(me, RDM) == 2)
run('add', 'provoke', '-', 'nuke')
check('... and is not lost when something else is saved', WHEN[ME .. ':' .. RDM][1] == 'future9;1;2;x' and #WHEN[ME .. ':' .. RDM] == 3)
local get, put = GetSquadGearWhen, SaveSquadGearWhen
GetSquadGearWhen, SaveSquadGearWhen = nil, nil
W.forget()
check('an older map server: no list, and a set can still be deleted', U.ready() == false and W.list(me, RDM) == nil and W.dropSet(me, RDM, 5) == true)
run('show')
check('... and the command says so', #LINES == 1 and LINES[1]:find('updated map server', 1, true) ~= nil)
GetSquadGearWhen, SaveSquadGearWhen = get, put

os.time = realTime
print(string.format('\ntest_squad_gearwhen: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
