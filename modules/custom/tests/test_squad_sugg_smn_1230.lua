-----------------------------------
-- (2026-12-30, Discord squad-suggestions, part 3: Summoner and pets) stand-in tests, no game and no database:
--   1  a gear set on a Blood Pact rule: the rule check (squad_rulesets.lua), the swap code's kind 'pact'
--      (custom/v2/gearswap.lua) and when bots_pets.lua Pets.usePact puts the set on: as the pact is really used, not when
--      the rule matched and its avatar had to be called first
--   2  the Summoner settings a Rule Set carries (set.smn): packed on the mate, laid over its own settings for a Classic mate
--      (squad_summoner.lua) and for a mate's body (bots_pets.lua Pets.smnPrefs), kept on the set (squad_rulesets_store.lua),
--      asked for and saved by the editor (gambits_squad.lua smnmode / smnmodeset)
-- The Pet opener is tested in test_v2_camp_puller.lua (its last section).
--   luajit modules/custom/tests/test_squad_sugg_smn_1230.lua   (from the server root)
-----------------------------------
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end

local clock = 100000
local realTime = os.time
os.time = function() return clock end

local EQUIPPED = 5
xi = {
    msg = { channel = { SYSTEM_3 = 1 } }, itemState = { EQUIPPED = EQUIPPED },
    job = { WAR = 1, BST = 9, DRG = 14, SMN = 15, PUP = 18 },
    petId = { CARBUNCLE = 8, FENRIR = 9, IFRIT = 10, TITAN = 11, LEVIATHAN = 12, GARUDA = 13, SHIVA = 14, RAMUH = 15, WYVERN = 48, AUTOMATON = 69 },
    magic = { spell = { CARBUNCLE = 296, FENRIR = 297, IFRIT = 298, TITAN = 299, LEVIATHAN = 300, GARUDA = 301, SHIVA = 302, RAMUH = 303 } },
    jobAbility = { PUNCH = 520, CLAW = 568, HASTEGA = 570 },
    recast = { ABILITY = 1 }, animation = { NONE = 0, HEALING = 33 }, zoneMisc = { PET = 1 },
    inv = { INVENTORY = 0 }, slot = { AMMO = 3 }, effect = { ASTRAL_FLOW = 55, HEALING = 33 }, objType = { PC = 1, TRUST = 2, MOB = 3 },
    settings = { main = {} }, bots = { scrollsOn = function() return false end },
    job_utils = { summoner = { getBaseMPCost = function() return 20 end } }, squad = {},
}

local bots, players, states, CARD = {}, {}, {}, {}
function GetPlayerByID(id) return players[id] or bots[id] end
function BotIsBot(id) return id >= 16000000 end
function GetAbility() return { getRecastID = function() return 173 end } end
function GetSpell() return { getMPCost = function() return 7 end, getLevel = function() return 1 end } end
function GetReadOnlyItem(id) return { getName = function() return 'item_' .. id end } end
xi.bots.state = function(id) return states[id] end
package.loaded['modules/custom/v2/member'] = true
xi.v2 = { member = {
    settingsId = function(entity) return entity:getID() end,
    cardOf = function(e) local c = CARD[type(e) == 'number' and e or e:getID()]; if c then return c[1], c[2] end return nil end,
} }

-- ================================================================= 1. a gear set on a Blood Pact rule
print('== the rule check: a gear set goes with a Blood Pact, a start set does not')
local R = require('modules/custom/lua/squad_rulesets')
local function said(problems, text) return table.concat(problems, ' | '):find(text, 1, true) ~= nil end
local pact = { target = 'ENEMY', cond = { 'ALWAYS' }, action = { 'pact', 'CLAW' } }
local base = #R.ruleProblems(pact)
pact.gs = 'BP damage'
check('a Blood Pact rule may name a gear set', R.GEAR_SET_ACTIONS.pact == true and #R.ruleProblems(pact) == base and not said(R.ruleProblems(pact), 'a gear set goes with'),
    table.concat(R.ruleProblems(pact), ' | '))
pact.gss = 'Fast Cast'
check('but no set for a start: a pact has no cast time', R.GEAR_START_ACTIONS.pact == nil and said(R.ruleProblems(pact), 'a gear set for the start goes with'))
check('a pet command and an item still take none',
    said(R.ruleProblems({ target = 'SELF', cond = { 'ALWAYS' }, action = { 'pet', 'FIGHT' }, gs = 'TP' }), 'a gear set goes with') and R.GEAR_SET_ACTIONS.pet == nil
    and R.GEAR_SET_ACTIONS.item == nil)
check('the spells, weapon skills and abilities are as before', R.GEAR_SET_ACTIONS.spell and R.GEAR_SET_ACTIONS.ws and R.GEAR_SET_ACTIONS.ja and R.GEAR_SET_ACTIONS.ranged
    and R.GEAR_START_ACTIONS.spell and not R.GEAR_START_ACTIONS.ja)

print('== the swap code: kind \'pact\' holds the set until the avatar is done')
local SETS = {}
package.loaded['modules/custom/lua/squad_gearsets'] = {
    find = function(_, job, name) local s = SETS[job .. ':' .. string.lower(name)]; return s and { name = name, items = s } or nil end,
    cleanName = function(name) return name end,
}
local G = dofile('modules/custom/v2/gearswap.lua')
local function body(id)
    local e = { id = id, worn = {}, bag = {}, cvars = {}, vars = {}, job = 15, engaged = true, effects = {}, party = {} }
    function e:getID() return self.id end
    function e:getName() return 'Mira' end
    function e:getMainJob() return self.job end
    function e:getCharVar(k) return self.cvars[k] or 0 end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getEquipID(slot) return self.worn[slot] or 0 end
    function e:isEngaged() return self.engaged end
    function e:hasStatusEffect(x) return self.effects[x] == true end
    function e:getParty() return self.party end
    function e:getPet() return self.pet end
    function e:getItemCount(item) local n = 0 for _, it in ipairs(self.bag) do if it.id == item then n = n + 1 end end return n end
    function e:findItems(item)
        local out = {}
        for _, it in ipairs(self.bag) do
            if it.id == item then out[#out + 1] = { getLocationID = function() return it.loc end, state = function() return it.worn and EQUIPPED or 0 end } end
        end
        return out
    end
    function e:canEquipItem() return true end
    function e:equipItem(item, loc, slot)
        for _, it in ipairs(self.bag) do
            if it.id == item and not it.worn and it.loc == loc then
                if self.worn[slot] then self:unequipItem(slot) end
                it.worn, self.worn[slot] = slot, item
                return
            end
        end
    end
    function e:unequipItem(slot)
        for _, it in ipairs(self.bag) do if it.worn == slot then it.worn = nil end end
        self.worn[slot] = nil
    end
    function e:add(item) self.bag[#self.bag + 1] = { id = item, loc = 0 } end
    function e:printToPlayer() end
    return e
end

local me = body(5)
players[5] = me
local smn = body(16000500)
bots[smn.id] = smn
CARD[smn.id] = { 31, 5 }
smn.party = { me, smn }
local OUTFIT = { [4] = 12432, [5] = 12600 } -- a hat and a robe
local mate = { id = 31, mjob = 15 }
xi.recruits = { mateRow = function(ownerId, mateId) return (ownerId == 5 and mateId == 31) and mate or nil end,
    kit = { wearing = function() local o = {} for k, v in pairs(OUTFIT) do o[k] = v end return o end } }
for slot, id in pairs(OUTFIT) do smn:add(id); smn:equipItem(id, 0, slot) end
smn:add(15500) -- (a Blood Pact hat)
smn:add(13700) -- (a ring)
SETS['15:bp damage'] = { [4] = 15500, [13] = 13700 }
local TOLD_ENGINE = {}
function SetGambitGearSet(_, id, n) TOLD_ENGINE[id] = n; return true end
local BUSY = false
function SquadActionBusy() return BUSY end
local avatar = { action = 16 }
function avatar:getCurrentAction() return self.action end
smn.pet = avatar

G.rules(smn, nil)
check('the pact rule\'s set gets a number, as a spell\'s does', G.rule(smn, '7_1_1', 'BP damage') == true and TOLD_ENGINE['7_1_1'] == 1)
check('its pieces are named for the kit to hand out', G.setsFor(smn).rules[1] == 'BP damage')
check('nothing is worn for it before the pact is used', smn.worn[4] == 12432 and not G.acting(smn))
check('as the pact is used: the set goes on', G.before(smn, G.PACT_KIND, 568, 1) == true and G.acting(smn) and smn.worn[4] == 15500 and smn.worn[13] == 13700
    and smn.worn[5] == 12600)
BUSY = true
G.tick(smn)
check('the Summoner\'s own ability is still going: it stays', smn.worn[4] == 15500)
BUSY, avatar.action = false, 13 -- (the avatar readies the pact)
clock = clock + 1
G.tick(smn)
check('one second later, the avatar not started yet or in the pact: it stays', smn.worn[4] == 15500 and G.acting(smn))
clock = clock + 2
G.tick(smn)
check('the avatar is in the pact: it stays', smn.worn[4] == 15500)
avatar.action = 1 -- (done, it fights on)
G.tick(smn)
check('the avatar is done: the outfit again, and the ring is off', not G.acting(smn) and smn.worn[4] == 12432 and smn.worn[13] == nil)

G.before(smn, G.PACT_KIND, 568, 1)
avatar.action = 16
clock = clock + 1
G.tick(smn)
check('not before the avatar can have begun (S.PACT_SETTLE)', G.acting(smn))
clock = clock + 1
G.tick(smn)
check('an avatar that never took the pact: off after the settle time', not G.acting(smn) and smn.worn[4] == 12432)

G.before(smn, G.PACT_KIND, 568, 1)
avatar.action = 13
clock = clock + G.PACT_HOLD - 1
G.tick(smn)
check('an avatar stuck in an action: the set still on just before the hold ends', G.acting(smn))
clock = clock + 1
G.tick(smn)
check('and off at the hold', not G.acting(smn))

G.before(smn, G.PACT_KIND, 568, 1)
smn.pet = nil
clock = clock + G.PACT_SETTLE
G.tick(smn)
check('the avatar is gone: off', not G.acting(smn) and smn.worn[4] == 12432)
check('the game refused the pact: off at once', G.before(smn, G.PACT_KIND, 568, 1) and G.after(smn) == true and smn.worn[4] == 12432)
check('a number no rule has: nothing', G.before(smn, G.PACT_KIND, 568, 9) == false)
check('a spell\'s set still comes off the old way', (function()
    G.before(smn, 'ma', 3, 1)
    clock = clock + 1
    G.tick(smn)
    return not G.acting(smn)
end)())

print('== (review, 2026-12-31) a pact\'s set never replaces the set of an action that is on')
G.rules(smn, nil)
G.rule(smn, '7_1_1', 'BP damage')
smn.pet = avatar
avatar.action = 16
SETS['15:cure'] = { [5] = 12700 }
smn:add(12700)
check('a Cure rule\'s set gets the next number', G.rule(smn, '8_1_1', 'Cure') == true and TOLD_ENGINE['8_1_1'] == 2)
BUSY = true
check('the Cure is being cast: its set is on', G.before(smn, 'ma', 4, 2) == true and G.actKind(smn) == 'ma' and smn.worn[5] == 12700 and smn.worn[4] == 12432)
check('a Blood Pact asked for now gets no set: the Cure set stays', G.before(smn, G.PACT_KIND, 568, 1) == false and G.actKind(smn) == 'ma' and smn.worn[5] == 12700
    and smn.worn[4] == 12432)
check('a refused pact takes only a pact\'s set off: the Cure set stays', G.after(smn, G.PACT_KIND) == false and G.actKind(smn) == 'ma' and smn.worn[5] == 12700)
BUSY = false
clock = clock + 2
G.tick(smn)
check('the cast is over: its set comes off as before', not G.acting(smn) and G.actKind(smn) == nil and smn.worn[5] == 12600)
check('then the pact gets its set', G.before(smn, G.PACT_KIND, 568, 1) == true and G.actKind(smn) == G.PACT_KIND and smn.worn[4] == 15500)
check('a second ask of the same pact is taken (its own act)', G.before(smn, G.PACT_KIND, 568, 1) == true)
check('a refused pact takes its own set off', G.after(smn, G.PACT_KIND) == true and not G.acting(smn) and smn.worn[4] == 12432)
G.before(smn, 'ws', 40, 1)
check('nor a weapon skill\'s set', G.before(smn, G.PACT_KIND, 568, 1) == false and G.actKind(smn) == 'ws')
check('the engine\'s own "refused" still takes off whatever is on', G.after(smn) == true and not G.acting(smn))
G.before(smn, G.PACT_KIND, 568, 1)
avatar.action = 13
clock = clock + G.PACT_HOLD
G.tick(smn)
check('the 12 seconds at most still hold for the pact\'s own set', not G.acting(smn))
avatar.action = 16

print('== (review) the numbers start again when the rules are put in: a pact that waits with a number ends its wait')
smn.vars.BOT_PACT_WAIT, smn.vars.BOT_PACT_WAIT_GS = 568, 1
G.rules(smn, nil)
check('the wait and its number are gone', smn.vars.BOT_PACT_WAIT == 0 and smn.vars.BOT_PACT_WAIT_GS == 0)
check('and the old number means nothing until its rule gives a new one', G.before(smn, G.PACT_KIND, 568, 1) == false)

print('== Pets.usePact: the set goes on when the Blood Pact is used, not when its avatar is called')
local Pets = dofile('modules/custom/lua/bots_pets.lua')
local S = require('modules/custom/lua/squad_summoner')
local owner = { cv = {} }
function owner:getID() return 4 end
function owner:getCharVar(k) return self.cv[k] or 0 end
function owner:setCharVar(k, v) self.cv[k] = v end
function owner:isEngaged() return true end
function owner:hasStatusEffect() return false end
players[4] = owner
local foe = { alive = true }
function foe:getID() return 777 end
function foe:isAlive() return self.alive end
function foe:isMob() return true end
function foe:getHitboxSize() return 0.5 end
function foe:getZoneID() return 1 end
function foe:getTarget() return nil end
local function newBot(dist)
    local b = { id = 16000020, mp = 100, vars = {}, dist = dist or 5, anim = 0, summons = 0, pacts = {}, recast = 0, sight = true }
    b.vars.GAMBIT_LEADER = 4
    function b:getID() return self.id end
    function b:getName() return 'Body' end
    function b:getMainJob() return 15 end
    function b:getMainLvl() return 75 end
    function b:getLocalVar(k) return self.vars[k] or 0 end
    function b:setLocalVar(k, v) self.vars[k] = v end
    function b:getMP() return self.mp end
    function b:getMaxMP() return 100 end
    function b:getMPP() return self.mp end
    function b:delMP(n) self.mp = self.mp - n end
    function b:isDead() return false end
    function b:isAlive() return true end
    function b:getZoneID() return 1 end
    function b:getHitboxSize() return 0.5 end
    function b:getAnimation() return self.anim end
    function b:canUseMisc() return true end
    function b:hasRecast() return clock < self.recast end
    function b:hasStatusEffect() return false end
    function b:getTarget() return foe end
    function b:getParty() return { self } end
    function b:getGambitsEnabled() return true end
    function b:checkDistance() return self.dist end
    function b:getPet() return self.pet end
    function b:despawnPet() self.pet = nil end
    function b:petAttack(t) self.pet.target = t; self.pet.dist = 2 end
    function b:petRetreat() self.pet.target = nil end
    function b:spawnPet(petId)
        local name = 'OTHER'
        for n, v in pairs(xi.petId) do name = v == petId and n or name end
        self.summons = self.summons + 1
        local p = { name = name, dist = self.dist }
        function p:getName() return self.name end
        function p:getID() return 900 end
        function p:isAlive() return true end
        function p:getTarget() return self.target end
        function p:getPetID() return petId end
        function p:getCurrentAction() return self.target and 1 or 16 end
        function p:getHitboxSize() return 0.5 end
        function p:checkDistance() return self.dist end
        function p:addListener() end
        self.pet = p
    end
    bots[b.id], states[b.id] = b, {}
    return b
end
BotHeal = function(id, on) bots[id].anim = on and 33 or 0 return true end
local ACCEPT = true
function BotAbility(id, ability)
    local b = bots[id]
    if not ACCEPT then return false end
    b.pacts[#b.pacts + 1], b.recast, b.mp = ability, clock + 60, b.mp - 20
    return true
end

-- the swap code, written down: what Pets.usePact asks of it and when
local LOG = {}
local realSwap = xi.v2.gearswap
local ACT = nil -- (the kind of another action whose set is on, as gearswap.lua S.actKind says)
xi.v2.gearswap = { PACT_KIND = 'pact',
    before = function(bot, kind, id, n) LOG[#LOG + 1] = string.format('before %s %d %d pacts=%d', kind, id, n, #bot.pacts); return true end,
    after = function(bot, only) LOG[#LOG + 1] = 'after' .. (only and (' ' .. only) or ''); return true end,
    actKind = function() return ACT end }
owner.cv[S.choiceVar(16000020)] = S.NONE

local b = newBot(5)
check('no avatar out: the rule\'s pact calls Garuda, and is not used yet', Pets.usePact(b, foe, 'CLAW', 1, 3) == false and b.pet ~= nil and b.pet.name == 'GARUDA'
    and #b.pacts == 0)
check('... and the set is NOT put on for the call', #LOG == 0, table.concat(LOG, ' / '))
check('its number waits with the pact', b.vars.BOT_PACT_WAIT == 568 and b.vars.BOT_PACT_WAIT_GS == 3)
clock = clock + 1
b.pet.dist = 2
Pets.finishPact(b, foe) -- (the turn after: its rule no longer asks, the pact still goes)
check('the pact goes on the next pass, and the set went on right before it', #b.pacts == 1 and LOG[1] == 'before pact 568 3 pacts=0' and #LOG == 1,
    table.concat(LOG, ' / '))

LOG = {}
b = newBot(5)
b:spawnPet(xi.petId.GARUDA)
b.pet.dist = 2
check('its avatar is out: the set goes on and the pact is used on the same pass', Pets.usePact(b, foe, 'CLAW', 1, 2) == true and LOG[1] == 'before pact 568 2 pacts=0'
    and #b.pacts == 1 and #LOG == 1, table.concat(LOG, ' / '))

LOG, ACCEPT = {}, false
b = newBot(5)
b:spawnPet(xi.petId.GARUDA)
b.pet.dist = 2
check('the game does not take the ability: the set comes off at once', Pets.usePact(b, foe, 'CLAW', 1, 2) == false and LOG[1] and LOG[1]:find('^before') ~= nil
    and LOG[2] == 'after pact', table.concat(LOG, ' / '))
ACCEPT = true

-- (review, 2026-12-31) while the Summoner is in another action the pact waits; it still goes afterwards
for _, why in ipairs({ 'cast', 'set' }) do
    LOG = {}
    b = newBot(5)
    b:spawnPet(xi.petId.GARUDA)
    b.pet.dist = 2
    local CASTING = why == 'cast'
    xi.bots.isCasting = function() return CASTING end
    ACT = why == 'set' and 'ma' or nil
    local label = why == 'cast' and 'it is casting' or 'another action\'s set is on'
    check(label .. ': the pact is not used and no set is asked for', Pets.usePact(b, foe, 'CLAW', 1, 2) == false and #LOG == 0 and #b.pacts == 0, table.concat(LOG, ' / '))
    check(label .. ': the pact waits, with its set\'s number', b.vars.BOT_PACT_WAIT == 568 and b.vars.BOT_PACT_WAIT_GS == 2)
    clock = clock + 1
    Pets.finishPact(b, foe)
    check(label .. ': asked again a second later, still not', #b.pacts == 0 and #LOG == 0 and b.vars.BOT_PACT_WAIT == 568)
    CASTING, ACT = false, nil
    clock = clock + 1
    Pets.finishPact(b, foe)
    check(label .. ': over: the pact goes, with its set', #b.pacts == 1 and LOG[1] == 'before pact 568 2 pacts=0' and #LOG == 1 and b.vars.BOT_PACT_WAIT == 0,
        table.concat(LOG, ' / '))
end

LOG = {}
b = newBot(5)
b:spawnPet(xi.petId.GARUDA)
b.pet.dist = 2
xi.bots.isCasting = function() return true end
check('a pact rule WITHOUT a gear set is not held back by this (as before)', Pets.usePact(b, foe, 'CLAW', 1, 0) == true and #b.pacts == 1 and #LOG == 0)
xi.bots.isCasting = nil

-- (review) two rules for one pact: the set of the rule that asks now is the one that waits
LOG = {}
b = newBot(5)
b:spawnPet(xi.petId.GARUDA)
b.pet.dist = 30
function b:petAttack() end -- (the avatar does not get there in this case)
check('rule 7 without a set starts the wait', Pets.usePact(b, foe, 'CLAW', 7, 0) == false and b.vars.BOT_PACT_WAIT == 568 and b.vars.BOT_PACT_WAIT_GS == 0)
clock = clock + 1
check('rule 3 with a set asks: its set waits now', Pets.usePact(b, foe, 'CLAW', 3, 4) == false and b.vars.BOT_PACT_WAIT_GS == 4)
clock = clock + 1
b.pet.dist = 2
Pets.finishPact(b, foe)
check('and the pact goes with that set', #b.pacts == 1 and LOG[1] == 'before pact 568 4 pacts=0', table.concat(LOG, ' / '))

LOG = {}
b = newBot(5)
b:spawnPet(xi.petId.GARUDA)
b.pet.dist = 2
check('a rule without a set: the swap code is not asked', Pets.usePact(b, foe, 'CLAW', 1, 0) == true and Pets.usePact(newBot(5), foe, 'CLAW', 1) == false and #LOG == 0)

LOG = {}
b = newBot(5)
b:spawnPet(xi.petId.GARUDA)
b.pet.dist = 30 -- (the avatar is too far from the enemy: the pact waits, the avatar is sent in)
check('the avatar not in reach: no pact, no set', Pets.usePact(b, foe, 'CLAW', 1, 4) == false and #LOG == 0 and #b.pacts == 0 and b.vars.BOT_PACT_WAIT_GS == 4)
xi.v2.gearswap = realSwap
check('the capability: the swap code and the Summoner code both know the kind', Pets.PACT_GEAR == true and G.PACT_KIND == 'pact' and R.pactGearReady() == true)

print('== (review, 2026-12-31) the Pet opener: whose monster is it (squad_pet_pull.lua M.holds)')
do
    local PP = require('modules/custom/lua/squad_pet_pull')
    local function thing(id, target)
        local e = { id = id, target = target }
        function e:getID() return self.id end
        function e:getTarget() return self.target end
        function e:isEngaged() return self.target ~= nil end
        return e
    end
    local hare = thing(99)
    local pet = thing(900)
    local puller = thing(16000020)
    function puller:getPet() return self.pet end
    function puller:getMainJob() return 9 end
    puller.pet = pet
    local rival = thing(555)
    local sent, none, gaveUp = { petSent = 100 }, {}, { petWas = true, petFail = true }
    hare.target, pet.target = pet, hare
    check('the monster is on the pet it sent: its pull', PP.holds(puller, hare, sent) == true)
    hare.target = nil
    check('claimed but with no target yet, and its pet is on it: its pull (the Puppetmaster\'s fight test)', PP.holds(puller, hare, sent) == true)
    pet.target = nil
    check('no target, and the pet is not on it: not its pull', PP.holds(puller, hare, sent) == false)
    hare.target, pet.target = rival, hare
    check('the monster is on somebody else: never its pull, whatever its pet does', PP.holds(puller, hare, sent) == false)
    hare.target = puller
    check('on the puller itself: its pull', PP.holds(puller, hare, sent) == true)
    hare.target = pet
    check('after the pet opener gave up (the monster turned as the wait ran out): still its pull', PP.holds(puller, hare, gaveUp) == true)
    check('a pull that never sent a pet (Auto, Ranged, Spell, Provoke): never asked this way', PP.holds(puller, hare, none) == false)
    puller.pet = nil
    check('the pet is gone: no', PP.holds(puller, hare, sent) == false and PP.holds(puller, hare, gaveUp) == false)
    puller.pet = { getID = function() error('gone') end, getTarget = function() error('gone') end }
    check('a pet that cannot be read any more: no, and no error', PP.holds(puller, hare, sent) == false)
    puller.pet = pet
    pet.target = hare
    local called = 0
    function puller:petRetreat() called = called + 1 end
    check('on the way home the pet is called back, also after the opener gave up', PP.back(puller, gaveUp, 1000) == true and called == 1
        and PP.back(puller, none, 1000) == false and called == 1)
    check('M.character: a body that is out, or an invited bot; not a mate that is not out as a character', PP.character(nil, 7, puller) == true
        and PP.character(nil, 16000020, nil) == true and PP.character(nil, 7, nil) == false)
end

-- ================================================================= 2. the Summoner settings a Rule Set carries
print('== set.smn: what a set may carry')
check('nothing, or any of the three', #S.setProblems(nil) == 0 and #S.setProblems({}) == 0 and #S.setProblems({ avatar = 5 }) == 0
    and #S.setProblems({ avatar = 0, engage = false, between = 2 }) == 0 and #S.setProblems({ avatar = S.NONE }) == 0 and #S.setProblems({ avatar = S.KEEP }) == 0
    and #S.setProblems({ avatar = 11 }) == 0)
check('not an avatar that does not exist, a wrong kind of value or another setting', #S.setProblems({ avatar = 12 }) == 1 and #S.setProblems({ avatar = 1.5 }) == 1
    and #S.setProblems({ engage = 1 }) == 1 and #S.setProblems({ between = 3 }) == 1 and #S.setProblems({ rage = 1 }) == 1 and #S.setProblems('x') == 1)
check('the rule set check takes it for a Summoner\'s set only', #R.smnProblems({ avatar = 5 }, 'SMN') == 0 and #R.smnProblems(nil, 'WHM') == 0
    and said(R.smnProblems({ avatar = 5 }, 'WHM'), 'belong to a Summoner') and said(R.smnProblems({ avatar = 99 }, 'SMN'), 'smn.avatar'))

print('== packed on the mate, and read back')
for _, t in ipairs({ { avatar = 0 }, { avatar = 5 }, { avatar = 11 }, { avatar = S.NONE }, { engage = true }, { engage = false }, { between = 0 }, { between = 2 },
    { avatar = 0, engage = false, between = 1 }, { avatar = 8, engage = true, between = 2 } }) do
    local back = S.unpackSet(S.packSet(t)) or {}
    check(string.format('avatar %s, attacks %s, between %s', tostring(t.avatar), tostring(t.engage), tostring(t.between)),
        back.avatar == t.avatar and back.engage == t.engage and back.between == t.between and S.packSet(t) > 0)
end
check('nothing given, or something wrong: 0, and nil back', S.packSet(nil) == 0 and S.packSet({}) == 0 and S.packSet({ avatar = 12 }) == 0 and S.unpackSet(0) == nil)

print('== a Classic mate: its Rule Set\'s settings win over its own, one by one')
local master = { cv = {} }
function master:getCharVar(k) return self.cv[k] or 0 end
function master:setCharVar(k, v) self.cv[k] = v end
local classic = { vars = { SQUAD_ID = 31 } }
function classic:getLocalVar(k) return self.vars[k] or 0 end
function classic:setLocalVar(k, v) self.vars[k] = v end
S.setSettings(master, 31, { engage = true, rage = 2, ward = 1, between = 1, idle = true })
master.cv[S.choiceVar(31)] = 2 -- (its own: Ifrit)
check('no set: its own avatar and settings, as before', S.choiceOf(classic, master) == 2 and S.settingsNow(classic, master, 31).engage == true
    and S.settingsNow(classic, master, 31).between == 1 and S.setOf(classic) == nil)
S.putSet(classic, { avatar = 5 })
local now = S.settingsNow(classic, master, 31)
check('the set gives the avatar only: Garuda, the rest its own', S.choiceOf(classic, master) == 5 and now.engage == true and now.between == 1 and now.rage == 2 and now.idle == true)
S.putSet(classic, { engage = false, between = 2 })
now = S.settingsNow(classic, master, 31)
check('the set gives attacks and between pulls: those, and its own avatar', S.choiceOf(classic, master) == 2 and now.engage == false and now.between == 2 and now.ward == 1)
S.putSet(classic, { avatar = 0 })
check('Auto in the set is a value too: it wins over its own Ifrit', S.choiceOf(classic, master) == 0)
classic.vars.SMN_ORDER, classic.vars.SMN_MANUAL_UNTIL = 6, clock + 100
check('your order in chat still comes first while it holds', S.choiceOf(classic, master) == 6)
classic.vars.SMN_ORDER = 0
S.putSet(classic, nil)
check('the set carries none any more: its own again', S.choiceOf(classic, master) == 2 and S.settingsNow(classic, master, 31).between == 1)
check('its own vars were never written', master.cv[S.choiceVar(31)] == 2 and S.getSettings(master, 31).between == 1 and S.getSettings(master, 31).engage == true)

print('== a mate\'s body: Pets.smnPrefs reads the same')
b = newBot(5)
owner.cv[S.choiceVar(16000020)] = 3 -- (its own: Titan)
S.setSettings(owner, 16000020, { engage = true, rage = 0, ward = 0, between = 0 })
local prefs = Pets.smnPrefs(b)
check('no set: its own', prefs.choice == 3 and prefs.settings.engage == true and prefs.settings.between == 0 and prefs.fromSet == nil)
S.putSet(b, { avatar = 6, engage = false, between = 1 })
prefs = Pets.smnPrefs(b)
check('the set\'s three win', prefs.choice == 6 and prefs.settings.engage == false and prefs.settings.between == 1 and prefs.fromSet ~= nil)
S.putSet(b, { between = 2 })
prefs = Pets.smnPrefs(b)
check('one alone: only that one', prefs.choice == 3 and prefs.settings.engage == true and prefs.settings.between == 2)
S.putSet(b, { avatar = S.NONE })
check('avatar None from the set: no avatar of its own is called', Pets.smnPrefs(b).choice == S.NONE)
b.vars.SMN_ORDER, b.vars.SMN_MANUAL_UNTIL, b.vars.SMN_ORDER_LEADER = 5, clock + 100, 4
check('your order in chat first, for a body too', Pets.smnPrefs(b).choice == 5)

print('== kept on the Rule Set by itself (the store)')
local St = require('modules/custom/lua/squad_rulesets_store')
local disk = {}
local fs = { exists = function(p) return disk[p] ~= nil end, read = function(p) return disk[p] end, write = function(p, t) disk[p] = t return true end,
    rename = function(a, c) disk[c], disk[a] = disk[a], nil return true end, remove = function(p) disk[p] = nil return true end,
    replace = function(a, c) disk[c], disk[a] = disk[a], nil return true end, windows = function() return false end }
local PATH = 'mem/squad_rulesets_data.lua'
local function setOf(job, num)
    return { format = St.SET_FORMAT, version = St.VERSION, num = num, id = 'user.4.' .. num, name = 'Set ' .. num, job = job, owner = 4, readonly = false,
             rules = { { id = 'r1', on = true, target = 'SELF', cond = { 'ALWAYS' }, action = { 'ja', 'ELEMENTAL_SIPHON' } } } }
end
disk[PATH] = St.serialize({ format = St.STORE_FORMAT, version = St.VERSION, sets = { setOf('SMN', 6), setOf('WHM', 7) } })
local function stored(num)
    local raw = assert(St.readRaw(PATH, fs))
    return (St.findByNum(raw, num))
end
local revBefore = St.rev(stored(6))
check('saved on a Summoner\'s set', St.setSmn(6, { avatar = 5, engage = false }, 4, PATH, fs) == true and stored(6).smn.avatar == 5 and stored(6).smn.engage == false
    and stored(6).smn.between == nil)
check('its rules are not touched, and its revision is the same (a Save of the rules is not "changed on the server")', #stored(6).rules == 1 and St.rev(stored(6)) == revBefore)
check('the set with it is a valid set', #R.setProblems(stored(6)) == 0, table.concat(R.setProblems(stored(6)), ' | '))
check('one taken out again, the others stay', St.setSmn(6, { engage = false }, 4, PATH, fs) == true and stored(6).smn.avatar == nil and stored(6).smn.engage == false)
check('all taken out: the field goes', St.setSmn(6, {}, 4, PATH, fs) == true and stored(6).smn == nil)
local okW, codeW = St.setSmn(7, { avatar = 5 }, 4, PATH, fs)
check('not on another job\'s set', okW == nil and codeW == 'invalid' and stored(7).smn == nil)
local okO = St.setSmn(6, { avatar = 5 }, 99, PATH, fs)
check('not on somebody else\'s set', okO == nil and stored(6).smn == nil)
St.setSmn(6, { avatar = 5, between = 1 }, 4, PATH, fs)
local raw = assert(St.readRaw(PATH, fs))
local kept = St.applyEdit(raw, { op = 'save', num = 6, rev = St.rev(stored(6)), job = 'SMN', name = 'Renamed', rules = stored(6).rules }, 4, R)
check('a Save of the rules keeps what the set carries', type(kept) == 'table' and kept.smn ~= nil and kept.smn.avatar == 5 and kept.smn.between == 1)
raw = assert(St.readRaw(PATH, fs))
local moved = St.applyEdit(raw, { op = 'save', num = 6, rev = St.rev(stored(6)), job = 'WHM', name = 'Now WHM',
    rules = { { id = 'r1', on = true, target = 'SELF', cond = { 'ALWAYS' }, action = { 'ja', 'DIVINE_SEAL' } } } }, 4, R)
check('a set saved for another job loses them', type(moved) == 'table' and moved.smn == nil, type(moved) == 'table' and 'kept' or tostring(moved))

print('== the editor\'s requests: smnmode, smnmodeset')
local GS = dofile('modules/custom/lua/gambits_squad.lua')
local SENT = {}
local player = { cv = {} }
function player:getID() return 4 end
function player:printToPlayer(l) SENT[#SENT + 1] = l end
function player:getCharVar(k) return self.cv[k] or 0 end
local out = { vars = { SQUAD_ID = 31 } }
function out:getObjType() return xi.objType.TRUST end
function out:getLocalVar(k) return self.vars[k] or 0 end
function out:setLocalVar(k, v) self.vars[k] = v end
function out:getMainJob() return 15 end
function player:getPartyWithTrusts() return { out } end
function GetSquad() return { { id = 31, slot = 1, name = 'Mira', mjob = 15 }, { id = 32, slot = 2, name = 'Other', mjob = 3 } } end
local function caps() return table.concat({ tostring(GS.caps()), tostring(GS.capsMore and GS.capsMore() or ''), tostring(GS.capsMore2 and GS.capsMore2() or '') }, ',') end
check('the capability word smnset1', GS.smnSetReady() == true and (',' .. caps() .. ','):find(',smnset1,', 1, true) ~= nil, caps())
check('G.requests has the two', type(GS.requests.smnmode) == 'function' and type(GS.requests.smnmodeset) == 'function')
local load, setSmn = R.load, St.setSmn
local STORE = { [6] = { num = 6, id = 'user.4.6', job = 'SMN', owner = 4, rules = {} }, [8] = { num = 8, id = 'user.9.8', job = 'SMN', owner = 9, rules = {} } }
R.load = function() return { byNum = STORE, list = { STORE[6], STORE[8] } } end
local SAVED = {}
St.setSmn = function(num, t, charId)
    if STORE[num] == nil or STORE[num].owner ~= charId then return nil, 'denied', 'not your Rule Set' end
    SAVED[#SAVED + 1] = { num = num, smn = t }
    local keptNow = {}
    for k, v in pairs(t) do keptNow[k] = v end
    STORE[num].smn = next(keptNow) ~= nil and keptNow or nil
    return true
end
SENT = {}; GS.requests.smnmode(player, { 'gsq', '5', '6' })
check('smnmode of a set that carries none: three "-"', SENT[1] == 'GSQ|5|smnmode|-|-|-' and SENT[2] == 'GSQ|5|end|1', table.concat(SENT, ' / '))
player.cv[R.varName(31, 15)] = 6 -- (Mira runs set 6)
SENT = {}; GS.requests.smnmodeset(player, { 'gsq', '6', '6', '5', '0', '-' })
check('smnmodeset: saved on the set, and the answer says what it carries now', SAVED[1] and SAVED[1].num == 6 and SAVED[1].smn.avatar == 5 and SAVED[1].smn.engage == false
    and SAVED[1].smn.between == nil and SENT[1] == 'GSQ|6|smnmode|5|0|-' and SENT[2] == 'GSQ|6|end|1', table.concat(SENT, ' / '))
check('the Summoner that is out and runs the set takes it at once', S.setOf(out) ~= nil and S.setOf(out).avatar == 5 and S.setOf(out).engage == false
    and S.setOf(out).between == nil)
SENT = {}; GS.requests.smnmodeset(player, { 'gsq', '7', '6', '-', '-', '2' })
check('one setting alone', SENT[1] == 'GSQ|7|smnmode|-|-|2' and S.setOf(out).avatar == nil and S.setOf(out).between == 2, table.concat(SENT, ' / '))
SENT = {}; GS.requests.smnmodeset(player, { 'gsq', '8', '6', '-', '-', '-' })
check('all three taken out: the mate has its own again', SENT[1] == 'GSQ|8|smnmode|-|-|-' and S.setOf(out) == nil, table.concat(SENT, ' / '))
SENT = {}; GS.requests.smnmodeset(player, { 'gsq', '9', '6', '12', '-', '-' })
check('an avatar that is none: refused, nothing saved', SENT[1] and SENT[1]:find('^GSQ|9|err|invalid|') ~= nil and #SAVED == 3, table.concat(SENT, ' / '))
SENT = {}; GS.requests.smnmodeset(player, { 'gsq', '10', '6', '5', 'x', '-' })
check('a word that is no value: refused', SENT[1] and SENT[1]:find('^GSQ|10|err|invalid|') ~= nil and #SAVED == 3, table.concat(SENT, ' / '))
SENT = {}; GS.requests.smnmodeset(player, { 'gsq', '11', '8', '5', '-', '-' })
check('somebody else\'s set: refused by the store', SENT[1] and SENT[1]:find('^GSQ|11|err|denied|') ~= nil, table.concat(SENT, ' / '))
SENT = {}; GS.requests.smnmode(player, { 'gsq', '12', '8' })
check('and not shown either', SENT[1] and SENT[1]:find('^GSQ|12|err|') ~= nil, table.concat(SENT, ' / '))
player.cv[R.varName(31, 15)] = 0 -- (Mira runs the Stock set now)
SENT = {}; GS.requests.smnmodeset(player, { 'gsq', '13', '6', '3', '-', '-' })
check('a Summoner that does not run the set is left alone', SENT[1] == 'GSQ|13|smnmode|3|-|-' and S.setOf(out) == nil, table.concat(SENT, ' / '))
R.load, St.setSmn = load, setSmn

os.time = realTime
print(string.format('test_squad_sugg_smn_1230: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
