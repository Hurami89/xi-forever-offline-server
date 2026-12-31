-----------------------------------
-- "Use the matching elemental staff", one box per gear set (2026-12-31, Discord squad-suggestions). Stand-in tests with
-- the real squad_gearsets.lua, squad_gearset_ui.lua, modules/custom/v2/gearswap.lua and squad_recruit_kit.lua's K.swapNeed
-- over a stand-in for the map server. No game needed.
--   luajit modules/custom/tests/test_squad_gsstaff_1231.lua   (from the server root)
-----------------------------------
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end
local function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end

local EQUIPPED, HEALING = 5, 33
xi = { itemState = { EQUIPPED = EQUIPPED }, msg = { channel = { SYSTEM_3 = 121 } }, effect = { HEALING = HEALING }, squad = { bagGear = false }, v2 = {} }

-- the map server's three functions, as modules/custom/cpp/squad_gearsets.h has them: a row per slot 0-15 with an item
-- above 0, whatever the slot is; everything else is dropped
local DB = {}
local function rows(c, j) DB[c] = DB[c] or {}; DB[c][j] = DB[c][j] or {}; return DB[c][j] end
function GetSquadGearSets(c, j)
    local out = {}
    for no, s in pairs(rows(c, j)) do
        local it = {}
        for k, v in pairs(s.items) do it[k] = v end
        out[no] = { name = s.name, items = it }
    end
    return out
end
function SaveSquadGearSet(c, j, no, name, items)
    local it = {}
    for k, v in pairs(items) do
        if type(k) == 'number' and k >= 0 and k <= 15 and type(v) == 'number' and v > 0 then it[k] = v end
    end
    rows(c, j)[no] = { name = name, items = it }
    return true
end
function DeleteSquadGearSet(c, j, no) rows(c, j)[no] = nil return true end

local G = dofile('modules/custom/lua/squad_gearsets.lua')
package.loaded['modules/custom/lua/squad_gearsets'] = G
local ME, WHM, BLM = 5, 3, 4
local me -- (the player, made below)
local FIRE_NQ, FIRE_HQ, EARTH_NQ, EARTH_HQ, LIGHT_NQ, LIGHT_HQ, DARK_HQ = 17545, 17546, 17551, 17552, 17557, 17558, 17560

print('== the staves by element')
check('eight elements, the better staff first', G.stavesFor(1)[1] == FIRE_HQ and G.stavesFor(1)[2] == FIRE_NQ and G.stavesFor(7)[1] == LIGHT_HQ
    and G.stavesFor(8)[1] == DARK_HQ and G.stavesFor(4)[2] == EARTH_NQ)
check('no element, an unknown one: none', G.stavesFor(0) == nil and G.stavesFor(nil) == nil and G.stavesFor(9) == nil)
-- the ids against the item data, when the test runs in a server tree
do
    local f = io.open('sql/item_equipment.sql', 'r')
    if f then
        local text = f:read('*a')
        f:close()
        local names = { 'fire', 'ice', 'wind', 'earth', 'thunder', 'water', 'light', 'dark' }
        local hq = { 'vulcans', 'aquilos', 'austers', 'terras', 'jupiters', 'neptunes', 'apollos', 'plutos' }
        local fine, why = true, nil
        for element = 1, 8 do
            local pair = G.stavesFor(element)
            for i, name in ipairs({ hq[element] .. '_staff', names[element] .. '_staff' }) do
                -- (id, 'name', level, ilevel, jobs, ...
                local level, jobs = text:match("%(" .. pair[i] .. ",'" .. name .. "',(%d+),%d+,(%d+),")
                if level ~= '51' or jobs ~= '4194303' then fine, why = false, pair[i] .. ' ' .. name .. ' ' .. tostring(level) .. ' ' .. tostring(jobs) end
            end
        end
        check('the sixteen ids are those staves in sql/item_equipment.sql: level 51, every job', fine, why)
    else
        print('   (no sql/item_equipment.sql here: the ids are not compared with the item data)')
    end
end

print('== where the box is kept')
local owner7 = { getID = function() return 7 end }
G.save(owner7, WHM, 'Cure', { [0] = 17100, [4] = 12500 })
local cure = G.find(owner7, WHM, 'Cure')
check('a new set: the box is off, nothing but its pieces is kept', cure.staff == false and DB[7][WHM][1].items[3] == nil)
-- a set as it was saved before this change: rows of pieces only
DB[7][WHM][2] = { name = 'Old', items = { [0] = 17100, [5] = 12600 } }
G.forget()
check('a set saved before this change reads as off', G.find(owner7, WHM, 'Old').staff == false)
local on = G.setStaff(owner7, WHM, 'cure', true)
G.forget()
cure = G.find(owner7, WHM, 'Cure')
check('on: kept with the set, in the slot a set never holds, as a mark that is no item', on and on.staff == true and cure.staff == true
    and DB[7][WHM][1].items[G.STAFF_SLOT] == G.STAFF_MARK and G.STAFF_SLOT == 3)
check('the mark is never one of the set\'s pieces', cure.items[3] == nil and cure.items[0] == 17100 and cure.items[4] == 12500)
check('the list says it too, per set', G.list(owner7, WHM)[1].staff == true and G.list(owner7, WHM)[2].staff == false)
local okSlots = true
for slot in pairs(DB[7][WHM][1].items) do
    local known = slot == 3
    for _, s in ipairs(G.SLOTS) do known = known or s == slot end
    okSlots = okSlots and known
end
check('a server from before this: the only row it does not know is slot 3, which it leaves out when it reads', okSlots)
G.setPiece(owner7, WHM, 'Cure', 5, 12600)
G.forget()
check('a piece changed: the box stays', G.find(owner7, WHM, 'Cure').staff == true and G.find(owner7, WHM, 'Cure').items[5] == 12600)
G.save(owner7, WHM, 'Cure', { [0] = 17100 })
G.forget()
check('the pieces saved again (the Gear sets tab\'s Save): the box stays', G.find(owner7, WHM, 'Cure').staff == true and G.find(owner7, WHM, 'Cure').items[5] == nil)
G.rename(owner7, WHM, 'Cure', 'Cure II')
G.forget()
check('renamed: the box stays', G.find(owner7, WHM, 'Cure II').staff == true)
local copy = G.copy(owner7, WHM, 'Cure II', 'Cure copy')
G.forget()
check('a copy has it as the set it was made from', copy.staff == true and G.find(owner7, WHM, 'Cure copy').staff == true
    and G.copy(owner7, WHM, 'Old', 'Old copy').staff == false)
G.setStaff(owner7, WHM, 'Cure II', false)
G.forget()
check('off again: the mark is gone, the pieces are as they were', G.find(owner7, WHM, 'Cure II').staff == false and DB[7][WHM][1].items[3] == nil
    and DB[7][WHM][1].items[0] == 17100)
check('a set that is not there: said', G.setStaff(owner7, WHM, 'Nothing', true) == nil)
check('another job\'s sets are another list', G.find(owner7, BLM, 'Cure II') == nil)
DB[7] = nil
G.forget()

-----------------------------------
-- the Gear sets tab's server side
-----------------------------------
print('== !squad gearset <mate> staff <no> on|off')
local ITEMS, UNLOCKS = {}, {}
local function item(id, name, slot, o)
    o = o or {}
    ITEMS[id] = { valid = true, name = name, level = o.level or 1, jobs = o.jobs or 0xFFFFFF, slot = 2 ^ slot, skill = o.skill or 0, shield = o.shield or 0, rslot = 0, mods = {} }
    UNLOCKS[id] = true
end
item(16500, 'sword', 0, { skill = 3 }) item(12300, 'shield', 1, { shield = 1 }) item(12432, 'cap', 4) item(13514, 'ring', 13)
item(17100, 'wand', 0, { skill = 11 }) item(12301, 'buckler', 1, { shield = 1 }) item(12500, 'hat', 4) item(12600, 'robe', 5) item(15000, 'cape', 15)
item(19000, 'grip', 1) item(18000, 'scythe', 0, { skill = 7 })
item(12510, 'own_hat', 4) item(15100, 'cloak', 5)
ITEMS[15100].rslot = 2 ^ 4 -- (it takes the head slot away)
for element = 1, 8 do
    for _, id in ipairs(G.stavesFor(element)) do item(id, 'staff_' .. id, 0, { level = 51, skill = 12 }); UNLOCKS[id] = nil end
end
function GetSquadItemInfo(id) return ITEMS[id] or { valid = false } end
function GetSquadUnlocks() return UNLOCKS end
local ALL_GEAR = false
function squadAllGearAllows() return ALL_GEAR end
function squadNotGivenWhy(i) return i.name .. ' has not been given to your squad yet.' end
function squadRaceFits() return true end
function squadRaceWhy() return '' end
local TWO_HANDED_SKILL = { [4] = true, [6] = true, [7] = true, [8] = true, [10] = true, [12] = true }
function squadSubConflict(mainInfo, subInfo) -- (squad.lua's rule, the part these tests need)
    if subInfo == nil or not subInfo.valid then return nil end
    local grip = (subInfo.shield or 0) == 0 and (subInfo.skill or 0) == 0
    if TWO_HANDED_SKILL[mainInfo and mainInfo.valid and mainInfo.skill or 0] then return not grip and 'a two-handed weapon takes both hands' or nil end
    return grip and 'a grip needs a two-handed weapon in Main' or nil
end

local U = dofile('modules/custom/lua/squad_gearset_ui.lua')
local LINES, NOW, TOLD_BODIES = {}, 0, 0
local uiPlayer = { vars = {} }
function uiPlayer:getID() return 7 end
function uiPlayer:getCharVar(k) return self.vars[k] or 0 end
function uiPlayer:setCharVar(k, v) self.vars[k] = v end
local uiMate = { id = 31, slot = 2, name = 'Alla', mjob = WHM, race = 1, equip = { [WHM] = { [0] = 17100 } } }
local BODY = { name = 'body' }
local deps = { say = function(_, t) LINES[#LINES + 1] = t end, hasBit = hasBit, jobNames = { [WHM] = 'WHM' }, levelsFor = function() return 60, 0, 0 end,
    slotNames = { [0] = 'main', 'sub', 'range', 'ammo', 'head', 'body', 'hands', 'legs', 'feet', 'neck', 'waist', 'ear1', 'ear2', 'ring1', 'ring2', 'back' },
    requireUnlock = true, mateBody = function() return BODY end }
xi.recruits = { kit = { now = function(b) if b == BODY then NOW = NOW + 1 end end } }
xi.v2.gearswap = { LOCK_VAR = 'SQUAD_GSLOCK_', changed = function() TOLD_BODIES = TOLD_BODIES + 1 end }
local function run(...) LINES = {}; U.command(uiPlayer, uiMate, { ... }, deps) end
local function line(prefix) for _, l in ipairs(LINES) do if l:find(prefix, 1, true) == 1 then return l end end end
local function note() return (line('squadpanel:gste|') or ''):match('|([^|]*)$') end
-- what an add-on from before this reads (servermenu 1.81-1.95): these three lines, by these patterns, and nothing else
local function oldMenuReads(l)
    local p = l:match('^squadpanel:(.*)$')
    return p:match('^gst|(%d+)|(%d+)|([^|]*)|(%w*)$') ~= nil or p:match('^gsf|(%d+)|(%d+)|(%d+)|(%d+)|(.*)$') ~= nil
        or p:match('^gste|(%d+)|(%d+)|(%d+)|([01])|([^|]*)|(.*)$') ~= nil
end
local function oldMenuTakes(l) return l:match('^squadpanel:(.*)$'):find('^gst?[tfe]|') ~= nil end

check('the capability word', U.STAFF_CAP == 'gsstaff1' and U.CAP == 'gearsets1')
run('new', 'Nuke')
run('new', 'Heal')
check('two sets, the box off: the list is as it was before this change, no gstaff line', #LINES == 5 and line('squadpanel:gstaff|') == nil)
local before = table.concat(LINES, '\n')
NOW, TOLD_BODIES = 0, 0
run('staff', '1', 'on')
check('on: kept', G.find(uiPlayer, WHM, 'Nuke').staff == true and G.find(uiPlayer, WHM, 'Heal').staff == false and note() == '-')
check('the list says it on a line of its own, right after that set\'s gst line', LINES[1]:find('squadpanel:gst|2|1|Nuke|', 1, true) == 1
    and LINES[2] == 'squadpanel:gstaff|2|1|1' and #LINES == 6, LINES[2])
check('the mates that are out are told, and the body is handed its pieces again', TOLD_BODIES == 1 and NOW == 1)
local same, taken, long = true, 0, false
local rest = {}
for _, l in ipairs(LINES) do
    long = long or #l >= 150
    if oldMenuTakes(l) then taken = taken + 1; same = same and oldMenuReads(l); rest[#rest + 1] = l end
end
check('an older menu takes the same five lines as before and reads each; the new line is not one of them', same and taken == 5
    and table.concat(rest, '\n') == before and not oldMenuTakes('squadpanel:gstaff|2|1|1'))
check('every line is under 150 bytes', not long)
run('save', '1', require('modules/custom/lua/squad_gearsave').encode('e', true, { { slot = 4, id = 12500 } }):sub(2))
check('the tab\'s Save of that set\'s pieces keeps the box', G.find(uiPlayer, WHM, 'Nuke').staff == true and G.find(uiPlayer, WHM, 'Nuke').items[4] == 12500
    and line('squadpanel:gstaff|2|1|1') ~= nil)
run('copy', '1', 'Nuke', 'two')
check('Copy: the copy has it too', G.find(uiPlayer, WHM, 'Nuke two').staff == true and line('squadpanel:gstaff|2|3|1') ~= nil)
run('staff', '1', 'off')
check('off: kept, and the line is gone for that set', G.find(uiPlayer, WHM, 'Nuke').staff == false and line('squadpanel:gstaff|2|1|') == nil
    and line('squadpanel:gstaff|2|3|1') ~= nil)
run('staff', '9', 'on')
check('a set that is not there: said, nothing changed', note() == 'There is no such gear set.' and G.find(uiPlayer, WHM, 'Heal').staff == false)
run('staff', '2')
check('without on or off: on (as "lock")', G.find(uiPlayer, WHM, 'Heal').staff == true)
DB[7] = nil
G.forget()

-----------------------------------
-- what the body wears (modules/custom/v2/gearswap.lua)
-----------------------------------
local BOTS, PLAYERS, TOLD, CARD = {}, {}, {}, {}
function BotIsBot(id) return BOTS[id] == true end
function GetPlayerByID(id) return PLAYERS[id] end
function GetReadOnlyItem(id) return { getName = function() return 'item_' .. id end } end
package.loaded['modules/custom/v2/member'] = true
xi.v2 = { member = { cardOf = function(e) local c = CARD[type(e) == 'number' and e or e.id]; if c then return c[1], c[2] end return nil end } }
local S = dofile('modules/custom/v2/gearswap.lua')

local clock = 1000
local realTime = os.time
os.time = function() return clock end
local MAIN_PUTS = 0

local function entity(id, isBot)
    local e = { id = id, worn = {}, bag = {}, vars = {}, cvars = {}, job = WHM, cannot = {}, tp = 0, engaged = false, effects = {}, party = {}, lvars = {} }
    if isBot then BOTS[id] = true else PLAYERS[id] = e end
    function e:getID() return self.id end
    function e:getName() return 'E' .. self.id end
    function e:getMainJob() return self.job end
    function e:getCharVar(k) return self.cvars[k] or 0 end
    function e:setCharVar(k, v) self.cvars[k] = v end
    function e:setLocalVar(k, v) self.lvars[k] = v end
    function e:getLocalVar(k) return self.lvars[k] or 0 end
    function e:removeListener() end
    function e:addListener() end
    function e:getEquipID(slot) return self.worn[slot] or 0 end
    function e:isEngaged() return self.engaged end
    function e:hasStatusEffect(x) return self.effects[x] == true end
    function e:getParty() return self.party end
    function e:getItemCount(it) local n = 0 for _, i in ipairs(self.bag) do if i.id == it then n = n + 1 end end return n end
    function e:findItems(it)
        local out = {}
        for _, i in ipairs(self.bag) do
            if i.id == it then out[#out + 1] = { getLocationID = function() return i.loc end, state = function() return i.worn and EQUIPPED or 0 end } end
        end
        return out
    end
    function e:canEquipItem(it) return not self.cannot[it] end
    function e:equipItem(it, loc, slot)
        for _, i in ipairs(self.bag) do
            if i.id == it and not i.worn and i.loc == loc then
                if self.worn[slot] then self:unequipItem(slot) end
                i.worn, self.worn[slot] = slot, it
                if slot <= 2 then self.tp = 0 end
                if slot == 0 then MAIN_PUTS = MAIN_PUTS + 1 end
                -- the game's own rule: a two-handed Main takes a Sub that is no grip off
                local info, sub = ITEMS[it], self.worn[1] and ITEMS[self.worn[1]] or nil
                if slot == 0 and info and TWO_HANDED_SKILL[info.skill] and sub and not ((sub.shield or 0) == 0 and (sub.skill or 0) == 0) then self:unequipItem(1) end
                -- ... and a cloak takes the head piece off, a head piece a cloak (EquipArmor, on success only)
                if slot == 5 and it == 15100 and self.worn[4] then
                    self:unequipItem(4)
                elseif slot == 4 and self.worn[5] == 15100 then
                    self:unequipItem(5)
                end
                return
            end
        end
    end
    function e:unequipItem(slot)
        for _, i in ipairs(self.bag) do if i.worn == slot then i.worn = nil end end
        if slot <= 2 and self.worn[slot] then self.tp = 0 end
        self.worn[slot] = nil
    end
    function e:add(it, loc) self.bag[#self.bag + 1] = { id = it, loc = loc or 0 } end
    function e:drop(it) for n = #self.bag, 1, -1 do if self.bag[n].id == it and not self.bag[n].worn then table.remove(self.bag, n) end end end
    function e:printToPlayer(text) TOLD[#TOLD + 1] = text end
    return e
end

me = entity(ME, false)
local bot = entity(16000500, true)
CARD[bot.id] = { 31, ME }
bot.party = { me, bot }
local OUTFIT = { [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 } -- sword, shield, cap, ring
local mate = { id = 31, mjob = WHM, equip = { [WHM] = OUTFIT } }
xi.recruits = { mateRow = function(ownerId, mateId) return (ownerId == ME and mateId == 31) and mate or nil end,
    kit = { wearing = function() local o = {} for k, v in pairs(OUTFIT) do o[k] = v end return o end } }
for slot, id in pairs(OUTFIT) do bot:add(id); bot:equipItem(id, 0, slot) end
for _, id in ipairs({ 17100, 12301, 12500, 12600, 15000 }) do bot:add(id) end

function SetGambitGearSet(e) return e == bot end
local BUSY = false
function SquadActionBusy() return BUSY end
local FIRE, CURE, STONE, NO_ELEMENT, BROKEN = 144, 1, 159, 900, 901
local ELEMENT = { [FIRE] = 1, [CURE] = 7, [STONE] = 4, [NO_ELEMENT] = 0 }
function GetSpell(id)
    if id == BROKEN then return nil end
    return { getElement = function() return ELEMENT[id] or 0 end }
end
local function wears(t) for slot = 0, 15 do if (bot.worn[slot] or 0) ~= (t[slot] or 0) then return false, slot .. '=' .. (bot.worn[slot] or 0) end end return true end

-- the sets: Nuke has a wand, a buckler and a hat; Plain the same without the box; Hat only a hat; Fast a start set
G.save(me, WHM, 'Nuke', { [0] = 17100, [1] = 12301, [4] = 12500 })
G.setStaff(me, WHM, 'Nuke', true)
G.save(me, WHM, 'Plain', { [0] = 17100, [1] = 12301, [4] = 12500 })
G.save(me, WHM, 'Hat', { [4] = 12500 })
G.setStaff(me, WHM, 'Hat', true)
G.save(me, WHM, 'Fast', { [0] = 17100, [5] = 12600 })
S.rules(bot, nil)
S.rule(bot, '1_1_1', 'Nuke')          -- 1
S.rule(bot, '2_1_1', 'Plain')         -- 2
S.rule(bot, '3_1_1', 'Hat')           -- 3
S.rule(bot, '4_1_1', 'Nuke', 'Fast')  -- 4
S.rule(bot, '5_1_1', nil, 'Hat')      -- 5: a start set only
local NUKE_OWN = { [0] = 17100, [1] = 12301, [4] = 12500, [13] = 13514 }
local function done() BUSY = false; S.after(bot) end

print('== no staff: the set\'s own Main and Sub')
S.before(bot, 'ma', FIRE, 1)
check('the box on, no Fire staff carried: the set as it is', wears(NUKE_OWN), select(2, wears(NUKE_OWN)))
done()
check('and the outfit back after', wears(OUTFIT))

print('== the staff of the spell\'s element')
bot:add(FIRE_NQ)
bot.tp = 900
S.before(bot, 'ma', FIRE, 1)
check('Fire, a Fire Staff in its bag: in Main at the cast; the Sub is off; the rest of the set is on',
    wears({ [0] = FIRE_NQ, [4] = 12500, [13] = 13514 }), select(2, wears({ [0] = FIRE_NQ, [4] = 12500, [13] = 13514 })))
check('changing the weapon reset the TP', bot.tp == 0)
BUSY = true
clock = clock + 3
S.tick(bot)
check('it stays while the spell is cast', bot.worn[0] == FIRE_NQ and S.acting(bot))
BUSY = false
S.tick(bot)
check('after the spell: its own sword and shield again, the hat off', not S.acting(bot) and wears(OUTFIT), select(2, wears(OUTFIT)))
bot:add(FIRE_HQ)
S.before(bot, 'ma', FIRE, 1)
check('both staves carried: Vulcan\'s before the Fire Staff', bot.worn[0] == FIRE_HQ and bot.worn[1] == nil)
done()
S.before(bot, 'ma', STONE, 1)
check('a Stone with only Fire staves: the set\'s own wand and buckler', wears(NUKE_OWN))
done()
bot:add(EARTH_HQ)
S.before(bot, 'ma', STONE, 1)
check('each spell its own element: Terra\'s for Stone', bot.worn[0] == EARTH_HQ)
done()
S.before(bot, 'ma', NO_ELEMENT, 1)
check('a spell without an element: the set\'s own Main and Sub', wears(NUKE_OWN))
done()
S.before(bot, 'ma', BROKEN, 1)
check('a spell that cannot be looked up: the set\'s own Main and Sub', wears(NUKE_OWN))
done()
S.before(bot, 'ma', nil, 1)
check('no spell id at all: the same', wears(NUKE_OWN))
done()
check('the outfit is whole again', wears(OUTFIT))

print('== the box off, and a set without a Main')
S.before(bot, 'ma', FIRE, 2)
check('the same pieces, the box off: its own wand although the staves are in the bag', wears(NUKE_OWN))
done()
S.before(bot, 'ma', FIRE, 3)
check('a set of a hat only, the box on: the staff over the outfit\'s sword, the shield off, the hat on',
    wears({ [0] = FIRE_HQ, [4] = 12500, [13] = 13514 }))
done()
check('sword and shield back', wears(OUTFIT))

print('== cannot wear it')
bot.cannot[FIRE_HQ] = true
S.before(bot, 'ma', FIRE, 1)
check('Vulcan\'s cannot be worn: the Fire Staff', bot.worn[0] == FIRE_NQ)
done()
bot.cannot[FIRE_NQ] = true
S.before(bot, 'ma', FIRE, 1)
check('neither can (below level 51, a level sync): the set\'s own Main and Sub', wears(NUKE_OWN))
done()
bot.cannot = {}

print('== Lock weapons, a weapon skill, other actions')
me.cvars['SQUAD_GSLOCK_31'] = 1
bot.tp = 700
S.before(bot, 'ma', FIRE, 1)
check('Lock weapons: no staff, no weapon of the set; the hat goes on; the TP is kept', wears({ [0] = 16500, [1] = 12300, [4] = 12500, [13] = 13514 }) and bot.tp == 700)
done()
me.cvars['SQUAD_GSLOCK_31'] = 0
bot.tp = 1500
S.before(bot, 'ws', FIRE, 1)
check('a weapon skill (whatever its id): no staff, no weapon changes, the TP is kept', wears({ [0] = 16500, [1] = 12300, [4] = 12500, [13] = 13514 }) and bot.tp == 1500)
done()
S.before(bot, 'ja', FIRE, 1)
check('a job ability: the set\'s own Main, no staff', wears(NUKE_OWN))
done()
S.before(bot, 'ra', FIRE, 1)
check('a ranged attack: the same', wears(NUKE_OWN))
done()
check('"Try on" shows the set itself', S.try(bot, 'Nuke', 5) == true and wears(NUKE_OWN))
done()

print('== a start set, and a Blood Pact that asks in between')
MAIN_PUTS = 0
S.before(bot, 'ma', FIRE, 4)
check('with a start set: the staff is on from the start of the cast (not the start set\'s wand)', bot.worn[0] == FIRE_HQ and bot.worn[5] == 12600)
S.started(bot)
check('the cast has begun: the start set\'s robe is off, the staff stays', bot.worn[0] == FIRE_HQ and bot.worn[5] == nil and bot.worn[4] == 12500)
check('Main changed once for that spell', MAIN_PUTS == 1, MAIN_PUTS)
check('a Blood Pact never replaces the set of a spell that is on: refused, the staff stays', S.before(bot, S.PACT_KIND, 0, 2) == false and bot.worn[0] == FIRE_HQ
    and S.actKind(bot) == 'ma')
check('and a refused pact takes only a pact\'s set off', S.after(bot, S.PACT_KIND) == false and bot.worn[0] == FIRE_HQ)
done()
check('the outfit again', wears(OUTFIT))
S.before(bot, 'ma', CURE, 5)
check('a rule with a start set only, the box on there, no Light staff: just the hat', wears({ [0] = 16500, [1] = 12300, [4] = 12500, [13] = 13514 }))
done()
bot:add(LIGHT_NQ)
S.before(bot, 'ma', CURE, 5)
check('... with a Light Staff: it is worn for the Cure', bot.worn[0] == LIGHT_NQ)
done()

print('== a grip stays')
local SCYTHE_OUTFIT = { [0] = 18000, [1] = 19000 }
local keep = OUTFIT
bot:add(18000) bot:add(19000)
OUTFIT = SCYTHE_OUTFIT
mate.equip[WHM] = OUTFIT
S.apply(bot)
bot:unequipItem(4) bot:unequipItem(13)
S.before(bot, 'ma', FIRE, 3)
check('a two-handed outfit with a grip: the staff in Main, the grip stays in Sub', bot.worn[0] == FIRE_HQ and bot.worn[1] == 19000)
done()
check('and the scythe is back', bot.worn[0] == 18000 and bot.worn[1] == 19000)
OUTFIT = keep
mate.equip[WHM] = OUTFIT
S.apply(bot)
check('(the first outfit again)', wears(OUTFIT), select(2, wears(OUTFIT)))

print('== the staff worn already')
local STAFF_OUTFIT = { [0] = FIRE_HQ, [4] = 12432 }
bot:unequipItem(1)
OUTFIT = STAFF_OUTFIT
mate.equip[WHM] = OUTFIT
S.apply(bot)
MAIN_PUTS = 0
S.before(bot, 'ma', FIRE, 3)
check('the outfit\'s own Main is that staff: nothing to change', bot.worn[0] == FIRE_HQ and MAIN_PUTS == 0)
done()
OUTFIT = keep
mate.equip[WHM] = OUTFIT
S.apply(bot)
check('(the first outfit again)', wears(OUTFIT), select(2, wears(OUTFIT)))
check('the owner was never told a staff is missing', #TOLD == 0, TOLD[1])

print('== weapons its outfit does not name (its starting gear): they come back too')
-- (the fight test found this: a mate whose outfit names no Main stood empty-handed after the spell)
local BARE_OUTFIT = { [4] = 12432, [13] = 13514 }
OUTFIT = BARE_OUTFIT
mate.equip[WHM] = OUTFIT
check('(it wears its sword and shield, though its outfit names neither)', bot.worn[0] == 16500 and bot.worn[1] == 12300)
S.before(bot, 'ma', FIRE, 3)
check('the staff over its own sword: in Main, the shield off', bot.worn[0] == FIRE_HQ and bot.worn[1] == nil)
BUSY = true
clock = clock + 2
S.tick(bot)
check('and nothing is put back while the spell is cast', bot.worn[0] == FIRE_HQ and bot.worn[1] == nil)
done()
check('after the spell: its own sword and shield again, not empty hands', bot.worn[0] == 16500 and bot.worn[1] == 12300, (bot.worn[0] or 0) .. '/' .. (bot.worn[1] or 0))
S.before(bot, 'ma', FIRE, 3)
done()
check('and again at the next spell', bot.worn[0] == 16500 and bot.worn[1] == 12300)
S.before(bot, 'ma', FIRE, 2)
check('a set\'s own Main and Sub over them (the box off) ...', bot.worn[0] == 17100 and bot.worn[1] == 12301)
done()
check('... give its own Main and Sub back as well', bot.worn[0] == 16500 and bot.worn[1] == 12300, (bot.worn[0] or 0) .. '/' .. (bot.worn[1] or 0))
-- an outfit that names the Main but not the Sub it wears
local MAIN_ONLY = { [0] = 16500, [4] = 12432, [13] = 13514 }
OUTFIT = MAIN_ONLY
mate.equip[WHM] = OUTFIT
S.before(bot, 'ma', FIRE, 3)
check('an outfit that names only the Main: the staff on, the shield not put back beside it', bot.worn[0] == FIRE_HQ and bot.worn[1] == nil)
done()
check('after the spell: the sword, and the shield it wore', bot.worn[0] == 16500 and bot.worn[1] == 12300, (bot.worn[0] or 0) .. '/' .. (bot.worn[1] or 0))
OUTFIT = keep
mate.equip[WHM] = OUTFIT
S.apply(bot)
check('(the first outfit again)', wears(OUTFIT), select(2, wears(OUTFIT)))

-----------------------------------
-- what the kit hands out (S.staffNeed, squad_recruit_kit.lua K.swapNeed)
-----------------------------------
print('== the staves the kit hands out')
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local need = S.staffNeed(bot, me, 31)
check('what it holds already: the best of each element it has (Vulcan\'s, Terra\'s, Light Staff)', need[FIRE_HQ] == 1 and need[FIRE_NQ] == nil
    and need[EARTH_HQ] == 1 and need[LIGHT_NQ] == 1 and count(need) == 3)
bot:drop(FIRE_HQ) bot:drop(FIRE_NQ) bot:drop(EARTH_HQ) bot:drop(LIGHT_NQ)
check('nothing held, nothing given to the squad: none', count(S.staffNeed(bot, me, 31)) == 0)
UNLOCKS[FIRE_NQ], UNLOCKS[DARK_HQ] = true, true
need = S.staffNeed(bot, me, 31)
check('given to the squad: those', need[FIRE_NQ] == 1 and need[DARK_HQ] == 1 and count(need) == 2)
UNLOCKS[FIRE_HQ] = true
need = S.staffNeed(bot, me, 31)
check('both of an element given: only the better one', need[FIRE_HQ] == 1 and need[FIRE_NQ] == nil and count(need) == 2)
bot.cannot[FIRE_HQ] = true
check('... unless it cannot wear that one', S.staffNeed(bot, me, 31)[FIRE_NQ] == 1 and S.staffNeed(bot, me, 31)[FIRE_HQ] == nil)
bot.cannot = {}
me.cvars['SQUAD_GSLOCK_31'] = 1
check('Lock weapons: none', count(S.staffNeed(bot, me, 31)) == 0)
me.cvars['SQUAD_GSLOCK_31'] = 0
function squadGearNeedsUnlock() return false end
check('a world where gear needs no giving: the better one of all eight', count(S.staffNeed(bot, me, 31)) == 8 and S.staffNeed(bot, me, 31)[LIGHT_HQ] == 1)
squadGearNeedsUnlock = function() return true end
-- gear level 3: only what lies in the mate's own bag
local STOCK = { [EARTH_NQ] = 1 }
xi.squad.bagGear = { on = function() return true end, stock = function(_, mateId) return mateId == 31 and STOCK or {} end }
need = S.staffNeed(bot, me, 31)
check('gear level 3: what lies in its bag, not what was given to the squad', need[EARTH_NQ] == 1 and count(need) == 1)
xi.squad.bagGear = false
check('someone who is no squad mate\'s body: none', count(S.staffNeed(me, me, 31)) == 0)
-- no set with the box on
S.rules(bot, nil)
S.rule(bot, '2_1_1', 'Plain')
check('no rule uses a set with the box on: none', count(S.staffNeed(bot, me, 31)) == 0)
S.rule(bot, '1_1_1', 'Nuke')
check('one does: the staves again', count(S.staffNeed(bot, me, 31)) == 2)

-- the kit's own count (the real file)
package.loaded['modules/module_utils'] = true
-- the bots' own dressing (bots_live_keep.lua L.dress), as the fight test met it: it wears the best piece the body carries.
-- Here: the Fire Staff in Main (a two-handed weapon: the Sub off first) and the hat, when they lie loose in the bag
local BOT_DRESS = 0
local LIVE = { supplyMode = function() return 'own' end }
LIVE.dress = function(b, skip)
    BOT_DRESS = BOT_DRESS + 1
    local n = 0
    -- (per slot its candidates, the best first; as the real rule it tries the best one that is a candidate, no other)
    for _, slot in ipairs({ { 0, FIRE_NQ }, { 4, 12500, 12510 } }) do
        for k = 2, #slot do
            local id, found = slot[k], nil
            for _, i in ipairs(b.bag) do
                if i.id == id and not (LIVE.OLD ~= true and type(skip) == 'table' and skip[id]) then found = i end
            end
            if found then
                if not found.worn then
                    if slot[1] == 0 and b.worn[1] then b:unequipItem(1) end
                    b:equipItem(id, found.loc, slot[1])
                    n = n + 1
                end
                break
            end
        end
    end
    return n
end
package.loaded['modules/custom/lua/bots_live'] = LIVE
xi.v2.member.control = function(b) return b == bot and 'owner' or 'self' end
xi.recruits.mateOf = function(id) return id == bot.id and 31 or nil end
xi.recruits.ownerOf = function(id) return id == bot.id and ME or nil end
local okK, whyK = pcall(function()
    assert(loadfile('modules/custom/lua/squad_recruit_kit.lua'))()
end)
check('squad_recruit_kit.lua loads here', okK, whyK)
if okK then
    local K = xi.recruits.kit
    local kitNeed = K.swapNeed(bot, me, mate)
    check('K.swapNeed: the sets\' pieces as before, and one copy of each staff to hand out', kitNeed[17100] == 1 and kitNeed[12301] == 1 and kitNeed[12500] == 1
        and kitNeed[FIRE_HQ] == 1 and kitNeed[DARK_HQ] == 1 and kitNeed[FIRE_NQ] == nil, tostring(kitNeed[FIRE_HQ]))
    local keepNeed = S.staffNeed
    S.staffNeed = nil
    local without = K.swapNeed(bot, me, mate)
    check('with a gearswap.lua from before this: the sets\' pieces only', without[17100] == 1 and without[FIRE_HQ] == nil)
    S.staffNeed = keepNeed
    S.rules(bot, nil)
    S.rule(bot, '2_1_1', 'Plain')
    check('no set with the box on: no staff is asked for', K.swapNeed(bot, me, mate)[FIRE_HQ] == nil and K.swapNeed(bot, me, mate)[17100] == 1)

    print('== a mate without an outfit: the bots\' own dressing keeps its hands off the sets\' pieces')
    -- (the fight test of 12-31 02:20: the test mate has no outfit, so the bots' own rule dressed it; it took the Earth Staff
    -- from its bag as its weapon and the set's ring as its ring before the first cast, and after the spell that staff, the
    -- weapon it had "worn before the set", came back instead of its own)
    check('the kit stands before the bots\' own dressing', LIVE._recruitDress == true)
    local NO_OUTFIT = {}
    OUTFIT = NO_OUTFIT
    mate.equip[WHM] = OUTFIT
    S.rules(bot, nil)
    S.rule(bot, '1_1_1', 'Hat') -- (a hat, the box on)
    bot:add(FIRE_NQ) bot:add(FIRE_HQ)
    local OWN = { [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 }
    check('(no outfit; it wears its own sword, shield, cap and ring; both Fire staves and the set\'s hat lie in its bag)', wears(OWN))
    local only = K.setOnly(bot, me, mate)
    check('what is in its bag for its sets only: the set\'s hat and every elemental staff', only[12500] and only[FIRE_NQ] and only[FIRE_HQ] and only[EARTH_NQ]
        and not only[16500] and not only[12300])

    -- the sequence as it went wrong, without the kit in between
    local liveDress = LIVE.dress -- (what the bots call now: the kit's rule around the stand-in)
    check('(what the bots\' dressing did before this fix: the Fire Staff and the hat go on)', (function()
        local b4 = BOT_DRESS
        -- its own rule, as before this fix: straight to the stand-in
        for _, piece in ipairs({ { FIRE_NQ, 0 }, { 12500, 4 } }) do
            if piece[2] == 0 then bot:unequipItem(1) end
            bot:equipItem(piece[1], 0, piece[2])
        end
        return bot.worn[0] == FIRE_NQ and bot.worn[4] == 12500 and bot.worn[1] == nil and b4 == BOT_DRESS
    end)())
    S.before(bot, 'ma', FIRE, 1)
    check('as it went wrong: Vulcan\'s for the spell ...', bot.worn[0] == FIRE_HQ)
    done()
    check('... and after it the Fire Staff it wore before the set, not its sword: gearswap.lua gives back what the body wore', bot.worn[0] == FIRE_NQ)
    -- put right by hand for the next part
    bot:unequipItem(0) bot:unequipItem(4)
    bot:equipItem(16500, 0, 0) bot:equipItem(12300, 0, 1) bot:equipItem(12432, 0, 4)
    check('(its own again)', wears(OWN), select(2, wears(OWN)))

    -- the same sequence with the kit's rule
    BOT_DRESS = 0
    bot.tp = 500
    MAIN_PUTS = 0
    local n = liveDress(bot)
    check('the bots\' dressing ran and left the sets\' pieces alone: sword, shield, cap as before', BOT_DRESS == 1 and wears(OWN), select(2, wears(OWN)))
    check('nothing was put on and taken off again: no weapon change, the TP is kept (review 3)', n == 0 and MAIN_PUTS == 0 and bot.tp == 500,
        n .. '/' .. MAIN_PUTS .. '/' .. bot.tp)
    S.before(bot, 'ma', FIRE, 1)
    check('Vulcan\'s for the spell, the set\'s hat on', bot.worn[0] == FIRE_HQ and bot.worn[4] == 12500 and bot.worn[1] == nil)
    liveDress(bot)
    check('while a rule\'s set is on the bots\' dressing does not run at all', BOT_DRESS == 1 and bot.worn[0] == FIRE_HQ)
    done()
    check('after the spell: its own sword and shield from before the fight, the cap back', wears(OWN), select(2, wears(OWN)))
    S.before(bot, 'ma', FIRE, 1)
    done()
    liveDress(bot)
    check('and so at every later spell and dressing', wears(OWN) and BOT_DRESS == 2, select(2, wears(OWN)))

    -- (review 3) the mate's own next-best piece is worn: the set's hat is the best hat in its bag, its own hat the second
    bot:add(12510)
    bot.tp, MAIN_PUTS = 500, 0
    n = liveDress(bot)
    check('its own better hat lies in the bag beside the set\'s hat: the bots\' dressing wears its own one', n == 1 and bot.worn[4] == 12510, n .. '/' .. (bot.worn[4] or 0))
    check('... and Main and the TP are untouched', bot.worn[0] == 16500 and bot.worn[1] == 12300 and MAIN_PUTS == 0 and bot.tp == 500)
    n = liveDress(bot)
    check('the next pass changes nothing: no put-on and take-off every few minutes', n == 0 and bot.worn[4] == 12510 and MAIN_PUTS == 0)
    -- a ring slot that was empty stays its own to fill
    bot:unequipItem(4)
    check('an empty slot: its own hat goes on, the slot is not left bare', liveDress(bot) == 1 and bot.worn[4] == 12510)
    -- a bots_live_keep.lua that does not know the argument: the kit still puts it right
    LIVE.OLD = true
    liveDress(bot)
    check('behind a dressing rule from before this: the set\'s pieces come off again and what it wore goes back', bot.worn[0] == 16500 and bot.worn[1] == 12300
        and bot.worn[4] == 12510, (bot.worn[0] or 0) .. '/' .. (bot.worn[1] or 0) .. '/' .. (bot.worn[4] or 0))
    LIVE.OLD = nil
    bot:unequipItem(4)
    bot:drop(12510)
    bot:equipItem(12432, 0, 4)
    check('(its cap again)', wears(OWN), select(2, wears(OWN)))

    -- what is its own stays its own
    bot:unequipItem(1) bot:unequipItem(0)
    bot:equipItem(FIRE_NQ, 0, 0)
    liveDress(bot)
    check('a staff it wore already before the dressing is left on (it is the body\'s own choice from before any set)', bot.worn[0] == FIRE_NQ)
    S.before(bot, 'ma', FIRE, 1)
    done()
    check('... and that one comes back after a spell', bot.worn[0] == FIRE_NQ)
    bot:unequipItem(0)
    bot:equipItem(16500, 0, 0) bot:equipItem(12300, 0, 1)
    local STAFF_NAMED = { [0] = FIRE_NQ }
    OUTFIT = STAFF_NAMED
    mate.equip[WHM] = OUTFIT
    check('a staff its outfit names is not a set-only piece', K.setOnly(bot, me, mate)[FIRE_NQ] == nil and K.setOnly(bot, me, mate)[FIRE_HQ] == true)
    OUTFIT = NO_OUTFIT
    mate.equip[WHM] = OUTFIT
    S.rules(bot, nil)
    S.rule(bot, '2_1_1', 'Plain')
    check('no set with the box on: the staves are not held back (its sets\' own pieces still are)', K.setOnly(bot, me, mate)[FIRE_NQ] == nil
        and K.setOnly(bot, me, mate)[17100] == true)
    liveDress(bot)
    check('... so the bots\' dressing may wear the Fire Staff then, as before this change', bot.worn[0] == FIRE_NQ)
    -- someone the owner does not dress
    local other = entity(16000900, true)
    other:add(FIRE_NQ)
    check('a bot that is no squad mate is dressed by the bots\' rule as ever', liveDress(other) == 1 and other.worn[0] == FIRE_NQ)
    other:add(12500) other:add(12510)
    check('... with every piece it carries as a candidate: nothing is held back for it', liveDress(other) == 1 and other.worn[4] == 12500)

    print('== (review 4) a set\'s piece that covers another slot: that slot\'s own piece comes back too')
    local function wearOnly(t)
        for slot = 0, 15 do bot:unequipItem(slot) end
        for slot, id in pairs(t) do
            if bot:getItemCount(id) == 0 then bot:add(id) end
            bot:equipItem(id, 0, slot)
        end
    end
    OUTFIT = NO_OUTFIT
    mate.equip[WHM] = OUTFIT
    G.save(me, WHM, 'Cloak', { [5] = 15100 })
    bot:add(15100)
    S.forget(bot.id)
    S.rules(bot, nil)
    S.rule(bot, '7_1_1', 'Cloak') -- 1
    S.rule(bot, '8_1_1', 'Hat')   -- 2 (a hat, the box on; no staff in this part)
    bot:drop(FIRE_NQ) bot:drop(FIRE_HQ)
    local CAPPED = { [0] = 16500, [1] = 12300, [4] = 12432, [5] = 12600 } -- sword, shield, cap, robe: all its own, no outfit
    wearOnly(CAPPED)
    check('(no outfit; it wears a cap and a robe of its own)', wears(CAPPED), select(2, wears(CAPPED)))
    S.before(bot, 'ma', NO_ELEMENT, 1)
    check('the set\'s cloak goes on: the robe is replaced and the game takes the cap off', bot.worn[5] == 15100 and bot.worn[4] == nil)
    BUSY = true
    clock = clock + 2
    S.tick(bot)
    check('nothing is put back under the cloak while the spell is cast', bot.worn[5] == 15100 and bot.worn[4] == nil)
    done()
    check('after the spell: the robe AND the cap are back', wears(CAPPED), select(2, wears(CAPPED)))
    S.before(bot, 'ma', NO_ELEMENT, 1)
    done()
    check('and again at the next spell', wears(CAPPED), select(2, wears(CAPPED)))
    -- the other way round: its own cloak, a set's hat
    local CLOAKED = { [0] = 16500, [1] = 12300, [5] = 15100 }
    wearOnly(CLOAKED)
    S.before(bot, 'ma', NO_ELEMENT, 2)
    check('the set\'s hat goes on: the game takes its own cloak off', bot.worn[4] == 12500 and bot.worn[5] == nil)
    done()
    check('after the spell: the hat is off and its own cloak is back', wears(CLOAKED), select(2, wears(CLOAKED)))
    -- a piece it no longer carries is forgotten, not waited for
    S.before(bot, 'ma', NO_ELEMENT, 2)
    bot:drop(15100)
    done()
    check('a covered piece it no longer carries: the slot stays empty, nothing else is put there', bot.worn[5] == nil and bot.worn[4] == nil)
    S.apply(bot)
    check('and nothing is tried again later', bot.worn[5] == nil and bot.worn[4] == nil)
    -- an outfit that names the slot: the outfit's rule, as before
    bot:add(15100)
    local CAP_NAMED = { [4] = 12432 }
    OUTFIT = CAP_NAMED
    mate.equip[WHM] = OUTFIT
    wearOnly({ [0] = 16500, [4] = 12432, [5] = 12600 })
    S.before(bot, 'ma', NO_ELEMENT, 1)
    check('an outfit that names the cap: the cloak takes it off for the spell', bot.worn[5] == 15100 and bot.worn[4] == nil)
    done()
    check('... and the outfit\'s cap and its own robe are back after it', bot.worn[4] == 12432 and bot.worn[5] == 12600, (bot.worn[4] or 0) .. '/' .. (bot.worn[5] or 0))
    OUTFIT = NO_OUTFIT
    mate.equip[WHM] = OUTFIT

    print('== (review 6) the end of a stay: nothing remembered is worn at the next one')
    bot:add(FIRE_HQ)
    wearOnly({ [0] = 16500, [1] = 12300, [4] = 12432 })
    S.forget(bot.id)
    S.rules(bot, nil)
    S.rule(bot, '8_1_1', 'Hat') -- 1
    BUSY = true
    S.before(bot, 'ma', FIRE, 1)
    check('(in mid-cast: Vulcan\'s and the set\'s hat on, its sword, shield and cap remembered)', bot.worn[0] == FIRE_HQ and bot.worn[4] == 12500 and S.acting(bot))
    -- it is released in mid-cast (squad_recruits.lua -> K.leave); its owner then arranges its bag and hands
    K.leave(bot.id, nil, nil, {})
    check('the kit\'s leave forgets the stay in gearswap.lua too', not S.acting(bot))
    BUSY = false
    for slot = 0, 15 do bot:unequipItem(slot) end
    bot:equipItem(17100, 0, 0) -- (a wand in Main now; Sub and head left empty on purpose)
    local NEXT = { [0] = 17100 }
    S.rules(bot, nil) -- the next stay: its rules are put in
    S.rule(bot, '8_1_1', 'Hat')
    clock = clock + S.HOLD_SECONDS + 5
    S.tick(bot)
    S.apply(bot)
    check('the first thinks of the next stay: nothing is taken off, and no sword, shield or cap of the stay before is put on', wears(NEXT), select(2, wears(NEXT)))
    S.before(bot, 'ma', FIRE, 1)
    done()
    check('a spell in the new stay gives back what it wears NOW (the wand)', wears(NEXT), select(2, wears(NEXT)))
    -- the same through K.forget (a mate that is deleted)
    S.before(bot, 'ma', FIRE, 1)
    K.forget(bot.id)
    check('K.forget does the same', not S.acting(bot))
    for slot = 0, 15 do bot:unequipItem(slot) end
    S.rules(bot, nil)
    S.rule(bot, '8_1_1', 'Hat')
    clock = clock + S.HOLD_SECONDS + 5
    S.tick(bot)
    S.apply(bot)
    check('... and bare stays bare', wears({}), select(2, wears({})))
end

-----------------------------------
-- the bots' own dressing itself (bots_live_keep.lua L.dress), the real code cut out of the file, with a small gear index
-----------------------------------
print('== (review 3) L.dress and the pieces it is told to leave alone')
do
    local f = assert(io.open('modules/custom/lua/bots_live_keep.lua', 'rb'))
    local src = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local function cut(from, to)
        local a = assert(src:find(from, 1, true), 'not found: ' .. from)
        local b = assert(src:find(to, a, true), 'not found: ' .. to)
        return src:sub(a, b - 1)
    end
    xi.inv = {}
    for i, name in ipairs({ 'INVENTORY', 'MOG_SAFE', 'MOG_CASE', 'WARDROBE', 'WARDROBE_2', 'WARDROBE_3', 'WARDROBE_4', 'WARDROBE_5', 'WARDROBE_6', 'WARDROBE_7' }) do
        xi.inv[name] = i
    end
    xi.itemState.FREE = 0
    xi.slot = { RANGED = 2, AMMO = 3 }
    xi.itemType = { WEAPON = 4 }
    local BLMJ = 4
    -- { level, slot mask, shield, -, two-handed, { [job id] = score }, dummy }
    local function entry(level, mask, two, score) return { level, mask, 0, 0, two and 1 or 0, { [BLMJ] = score }, 0 } end
    local OLD_STAFF, OWN_STAFF, ICE_STAFF, SET_RING, OWN_RING = 17090, 17091, 17548, 13454, 13455
    local INDEX = { [OLD_STAFF] = entry(30, 1, true, 10), [OWN_STAFF] = entry(50, 1, true, 20), [ICE_STAFF] = entry(51, 1, true, 30),
        [SET_RING] = entry(1, 24576, false, 5), [OWN_RING] = entry(1, 24576, false, 3) }
    local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
    local make = assert(loadstring([[
local INDEX, JOBS, PAIR = ...
local bit = require('bit')
local L, VALUE, OUTGROWN, DATA = {}, {}, 20, {}
L.mode = function() return 'on' end
L.log = function() end
]] .. cut('local JOB_ID = {}', 'L.gearIndex = INDEX') .. cut('local CARRY = {', '-- (2026-12-02 test: rings and shields swapped back and forth') .. 'return L', '=keep'))
    local L = make(INDEX, JOBS, { [11] = true, [12] = true, [13] = true, [14] = true })
    local realItem = GetReadOnlyItem
    GetReadOnlyItem = function() return { getSkillType = function() return 12 end, isType = function() return false end } end

    local function mage(wornNow, carried)
        local b = { worn = {}, bag = {}, puts = 0 }
        function b:getMainJob() return BLMJ end
        function b:getMainLvl() return 51 end
        function b:getEquipID(slot) return self.worn[slot] or 0 end
        function b:getAnimation() return 0 end
        function b:canEquipItem() return true end
        function b:getName() return 'Mage' end
        function b:getItems(c)
            local out = {}
            for n, i in ipairs(c == xi.inv.INVENTORY and self.bag or {}) do
                out[#out + 1] = { getID = function() return i.id end, state = function() return i.worn and EQUIPPED or 0 end, getSlotID = function() return n end }
            end
            return out
        end
        function b:unequipItem(slot) for _, i in ipairs(self.bag) do if i.worn == slot then i.worn = nil end end self.worn[slot] = nil end
        function b:equipItem(id, _, slot)
            for _, i in ipairs(self.bag) do
                if i.id == id and not i.worn then
                    self:unequipItem(slot)
                    i.worn, self.worn[slot] = slot, id
                    self.puts = self.puts + 1
                    return
                end
            end
        end
        for slot, id in pairs(wornNow) do b.bag[#b.bag + 1] = { id = id }; b:equipItem(id, 1, slot) end
        for _, id in ipairs(carried) do b.bag[#b.bag + 1] = { id = id } end
        b.puts = 0
        return b
    end

    local b = mage({ [0] = OLD_STAFF }, { OWN_STAFF, ICE_STAFF, SET_RING, OWN_RING })
    local n = L.dress(b)
    check('no list given (every bot that is no squad mate): the best pieces it carries, as before', b.worn[0] == ICE_STAFF and b.worn[13] == SET_RING and b.worn[14] == OWN_RING and n == 3,
        (b.worn[0] or 0) .. '/' .. (b.worn[13] or 0) .. '/' .. tostring(n))
    b = mage({ [0] = OLD_STAFF }, { OWN_STAFF, ICE_STAFF, SET_RING, OWN_RING })
    n = L.dress(b, { [ICE_STAFF] = true, [SET_RING] = true })
    check('the set\'s staff and ring held back: its own level 50 staff and its own ring are worn, each put on once', b.worn[0] == OWN_STAFF and b.worn[13] == OWN_RING
        and n == 2 and b.puts == 2, (b.worn[0] or 0) .. '/' .. (b.worn[13] or 0) .. '/' .. tostring(n) .. '/' .. b.puts)
    n = L.dress(b, { [ICE_STAFF] = true, [SET_RING] = true })
    check('the next pass changes nothing', n == 0 and b.puts == 2 and b.worn[0] == OWN_STAFF)
    b = mage({ [0] = OLD_STAFF }, { ICE_STAFF })
    n = L.dress(b, { [ICE_STAFF] = true })
    check('only the set\'s staff is better: nothing is touched', n == 0 and b.puts == 0 and b.worn[0] == OLD_STAFF)
    b = mage({ [0] = OLD_STAFF }, { OWN_STAFF, ICE_STAFF })
    n = L.dress(b, 'not a list')
    check('anything that is no list counts as none', b.worn[0] == ICE_STAFF)
    GetReadOnlyItem = realItem
end

os.time = realTime
print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
