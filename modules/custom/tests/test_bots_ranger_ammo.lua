-- (2026-12-28) Rangers that ran out of arrows stood back and did nothing; pullers with 24 rounds were refused their pull shots.
-- The real bots_live_fixes.lua, bots_party.lua and gambits_member.lua on stand-ins.
--   luajit test_bots_ranger_ammo.lua <server root>
local root = assert(arg[1], 'usage: test_bots_ranger_ammo.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n') end
end

package.path = root .. '/?.lua;' .. package.path
local clock = 100000
os.time = function() return clock end
local said = {}
print = function(s) said[#said + 1] = tostring(s) end
local function heard(p) local n = 0; for _, s in ipairs(said) do if s:find(p, 1, true) then n = n + 1 end end return n end

-- any table the modules read at load: missing names give a number of their own
local seq = 9000
local function names(t)
    return setmetatable(t, { __index = function(s, k) seq = seq + 1; rawset(s, k, seq); return rawget(s, k) end })
end
local settings = { main = {}, map = {}, login = {}, network = {}, logging = {} }
xi = setmetatable({
    job = names({ WAR = 1, WHM = 3, THF = 6, BRD = 10, RNG = 11, COR = 17 }), slot = names({ MAIN = 0, SUB = 1, RANGED = 2, AMMO = 3 }),
    skill = names({ ARCHERY = 25, MARKSMANSHIP = 26, THROWING = 27 }), inv = names({ INVENTORY = 0 }),
    settings = settings, bots = {}, squad = {}, objType = { PC = 1, MOB = 16 },
}, { __index = function(s, k) if k == 'alliance' or k == 'recruits' or k == 'v2' or k:find('^bots') then return nil end local t = names({}); rawset(s, k, t); return t end })

local WOOD, BOW, IRON = 17318, 17152, 17320
local ents = {}
local E = {}
E.__index = function(_, k)
    return rawget(E, k) or (type(k) == 'string' and k:find('^%l+%u') and function() return 0 end) or nil
end
local function item(id, n) return { id = id, n = n, getID = function(s) return s.id end, getQuantity = function(s) return s.n end } end
local nextId = 16000000
local function bot(name, job, lvl, gil, ranged, stacks, wornAmmo)
    nextId = nextId + 1
    local e = setmetatable({ id = nextId, name = name, job = job, lvl = lvl, gil = gil, bag = {}, eq = { [2] = ranged or 0, [3] = wornAmmo or 0 }, free = 10 }, E)
    for _, s in ipairs(stacks or {}) do e.bag[#e.bag + 1] = item(s[1], s[2]) end
    ents[e.id] = e
    return e
end
function E:getID() return self.id end
function E:getName() return self.name end
function E:getMainJob() return self.job end
function E:getMainLvl() return self.lvl end
function E:getGil() return self.gil end
function E:delGil(n) self.gil = self.gil - n end
function E:getFreeSlotsCount() return self.free end
function E:getItems(c) return c == 0 and self.bag or {} end
function E:addItem(id, n)
    assert(n <= 99, 'more than a stack at once')
    self.bag[#self.bag + 1] = item(id, n); self.free = self.free - 1
end
function E:getEquipID(s) return self.eq[s] or 0 end
function E:canEquipItem() return true end
function E:equipItem(id, _, s) self.eq[s] = id end
function E:getWeaponSkillType(s) local id = self.eq[s] or 0; return id == 0 and 0 or 25 end
function E:getParty() return self.party or { self } end
function E:getPartyLeader() return (self.party or { self })[1] end
function E:getGambitsEnabled() return true end
function E:getLocalVar(k) return k == 'GAMBIT_DIST' and (self.dist or 0) or 0 end
function E:getCharVar() return 0 end
function E:count() local n = 0; for _, i in ipairs(self.bag) do n = n + i.n end return n end
function GetPlayerByID(id) return ents[id] end
function GetMobByID() return nil end
function BotIsBot(id) return id >= 16000000 end
local shots = 0
function BotShoot() shots = shots + 1; return true end

local L = require('modules/custom/lua/bots_live')
require('modules/custom/lua/bots_live_fixes')
L.wrapBindings()
local P = require('modules/custom/lua/bots_party')
local FAR = 100 + 12 -- (GAMBIT_DIST: the squad's rule build keeps a Ranger back)

check(L.mode('ammo') == 'on', 'the ammo feature is on')
check(L.ammoCount(bot('Count', 11, 12, 0, BOW, { { WOOD, 24 } }, WOOD)) == 24, 'the stand-ins carry ammo the module knows')

-- pull shots
local thf = bot('Puller', 6, 12, 0, BOW, { { WOOD, 24 } }, WOOD)
check(BotShoot(thf.id, 1) == true and shots == 1, 'a puller with 24 rounds may shoot')
local none = bot('Empty', 6, 12, 0, BOW, {}, 0)
check(BotShoot(none.id, 1) == false and shots == 1, 'with none it is still refused')

-- where a Ranger stands
local wasAt
local function ranger(...) local b = bot(...); b.dist = FAR; b.party = { b, bot('Mate', 1, 12, 0) }; return b end
local r = ranger('Ranger', 11, 12, 0, BOW, { { WOOD, 30 } }, WOOD)
check(P.stayBack(r) == true, 'a Ranger with arrows stays back')
r.bag, r.eq[3] = {}, 0
check(P.stayBack(r) == true, 'it is not looked at more than every few seconds')
clock = clock + 6
check(P.stayBack(r) == false, 'out of arrows it fights up close')
check(heard('Ranger has nothing left to shoot') == 1, 'and says so')
clock = clock + 6
P.stayBack(r)
check(heard('Ranger has nothing left to shoot') == 1, 'once')
r.bag = { item(WOOD, 50) }
clock = clock + 6
check(P.stayBack(r) == true and r.eq[3] == WOOD, 'a stack in its bag goes on, and it steps back')
check(heard('Ranger can shoot again') == 1, 'and says so')
local noBow = ranger('NoBow', 11, 12, 0, 0, {}, 0)
check(P.stayBack(noBow) == false, 'a Ranger without a bow fights up close')
local cor = ranger('Corsair', 17, 40, 0, 0, {}, 0)
check(P.stayBack(cor) == false, 'so does a Corsair without a gun')
local whm = bot('Healer', 3, 12, 0); whm.party = r.party
check(P.stayBack(whm) == true, 'a White Mage stays back as before')
local war = bot('Fighter', 1, 12, 0)
check(P.stayBack(war) == false, 'a Warrior fights up close as before')
local withYou = ranger('WithYou', 11, 12, 0, BOW, {}, 0)
withYou.party[2] = setmetatable({ id = 5, job = 1 }, E)
check(P.stayBack(withYou) == true, 'in a real player\'s party nothing changes')

-- what it carries
local function shop(b) L.restockSupplies(b) end
local rich = bot('Rich', 11, 12, 5000, BOW, { { WOOD, 5 } }, WOOD)
shop(rich)
check(rich:count() >= 150 and rich:count() <= 198 + 5, 'a Ranger leaves town with about two stacks', rich:count())
-- (in a real player's party it buys no spare stack; nor does a body whose supplies are never used up)
do
    local you = setmetatable({ id = 5, getID = function() return 5 end }, E)
    local guest = bot('Guest', xi.job.RNG, 30, 50000, BOW, { { WOOD, 60 } }, WOOD)
    guest.party = { you, guest }
    local gil = guest.gil
    L.spareStack(guest, WOOD, 1)
    check(guest.gil == gil and guest:count() == 60, 'in your party: no gil spent on a spare stack', guest:count())
    guest.party = nil
    L.spareStack(guest, WOOD, 1)
    check(guest:count() > 60, 'on its own again: it buys one', guest:count())
    local free = bot('Free', xi.job.RNG, 30, 50000, BOW, { { WOOD, 60 } }, WOOD)
    free.getLocalVar = function(_, v) return v == 'SQUAD_FREE_SUPPLIES' and 1 or 0 end
    L.spareStack(free, WOOD, 1)
    check(free:count() == 60, 'supplies never used up: one stack is enough', free:count())
end
local paid = 5000 - rich.gil
check(paid > 0 and rich.gil >= 500, 'paid for, and it keeps its 500 gil', rich.gil)
local gilNow = rich.gil
shop(rich)
check(rich.gil == gilNow, 'and buys no more next time')
local poor = bot('Poor', 11, 12, 560, BOW, { { WOOD, 60 } }, WOOD)
shop(poor)
check(poor.gil == 560 or poor.gil >= 530, 'a poor one spends at most half of what it has over 500', poor.gil)
local w = bot('War', 1, 12, 5000, BOW, { { WOOD, 60 } }, WOOD)
shop(w)
check(w:count() == 60, 'a Warrior with 60 rounds buys none', w:count())
local full = bot('Full', 11, 12, 5000, BOW, { { WOOD, 60 } }, WOOD); full.free = 0
shop(full)
check(full:count() == 60 and full.gil == 5000, 'no room in the bag: nothing bought, nothing paid')

io.write(string.format('test_bots_ranger_ammo: %d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
return true
