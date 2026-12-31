-----------------------------------
-- Standalone LuaJIT fixture. Use the actual learning, migration and profile
-- code with a disposable card, spellbook and shared unlock table.
-----------------------------------
local root = arg[1] or '.'
local function path(name)
    return string.format('%s/modules/custom/lua/%s.lua', root, name)
end

local data = dofile(path('core_spell_data'))
local book = { SPELL = {}, ABILITY = {} }
local byId = {}
for _, name in ipairs({ 'GRAVITY', 'DIA_II', 'FIRE', 'ASPIR', 'KURAYAMI_ICHI' }) do
    local spell = assert(data.SPELL[name])
    book.SPELL[name], byId[spell.id] = spell, spell
end

local owner, body = {}, { main = 5, level = 31, sub = 4, subLevel = 15 }
local card = { id = 8, mjob = 5 }
local shared = { [60216] = true }
local private = { [24] = true, [144] = true, [216] = true, [247] = true, [347] = true }
local vars, sent = {}, {}
local sharing = true
function owner:getID()
    return 22
end

function owner:getParty()
    return { owner, body }
end

function owner:hasSpell()
    return false
end

function body:getID()
    return 16000002
end

function body:getName()
    return 'Testmate'
end

function body:getObjType()
    return 1
end

function body:getMainJob()
    return self.main
end

function body:getMainLvl()
    return self.level
end

function body:getSubJob()
    return self.sub
end

function body:getSubLvl()
    return self.subLevel
end

function body:getCharVar(name)
    return vars[name] or 0
end

function body:setCharVar(name, value)
    vars[name] = value
end

function body:hasSpell(id)
    return private[id] == true
end

function body:addSpell(id)
    private[id] = true
end

function body:delSpell(id)
    private[id] = nil
end

local member = {}
function member.heldBy(entity)
    if entity == body then
        return owner:getID()
    end
end

function member.cardOf(entity)
    if entity == body then
        return card.id, owner:getID()
    end
end

function member.perk(entity, name)
    return entity == body and name == 'spells' and sharing
end

xi = { squad = {}, recruits = {}, v2 = { member = member }, bots = {}, objType = { TRUST = 4 }, job = { COR = 17 } }
Module = {}
function Module:new()
    return { addOverride = function() end }
end

for _, name in ipairs({ 'modules/module_utils', 'modules/custom/v2/party', 'modules/custom/v2/member',
    'modules/custom/lua/call_timer', 'modules/custom/lua/gambits_member' }) do
    package.loaded[name] = {}
end
package.loaded['modules/custom/lua/core_spell_data'] = book

function SquadBodyEngine()
    return 1
end

function GetSquadBodies()
    return { [body:getID()] = { owner = owner:getID(), mate = card.id, built = 1, out = 1 } }
end

function SaveSquadBodies()
    error('the spell check must not save a roster')
end

function GetPlayerByID(id)
    if id == owner:getID() then
        return owner
    elseif id == body:getID() then
        return body
    end
end

function GetSquadUnlocks(id)
    assert(id == owner:getID())
    return shared
end

function squadScrollsOn(player)
    return player == owner
end

function GetSpell(id)
    if byId[id] then
        return { getLevel = function(_, job)
            return byId[id].lv[job] or 255
        end }
    end
end

function SquadScrollSpell(item)
    if byId[item - 4608] then
        return { spell = item - 4608 }
    end
end

local party = dofile(path('bots_party'))
package.loaded['modules/custom/lua/bots_party'] = party
dofile(path('squad_recruits'))
local recruits = xi.recruits
local locked = dofile(path('squad_spells_locked'))
local source = assert(io.open(path('squad'), 'rb'))
local code = source:read('*a'):gsub('\r\n', '\n')
source:close()
local first = assert(code:find('local function bodyKnownActions(body)', 1, true))
local last = assert(code:find('return out\nend', first, true))
local known = assert(loadstring(string.format('%s\nreturn bodyKnownActions', code:sub(first, last + 13))))()
local ctx = { spellKey = 60000, jobNames = { [5] = 'RDM', [13] = 'NIN', [4] = 'BLM' } }
function ctx.say(_, text)
    sent[#sent + 1] = text
end

local function compare(expected, summary)
    local names = {}
    for _, row in ipairs(known(body).spells) do
        names[#names + 1] = row.name
    end

    local actual = table.concat(names, ',')
    assert(actual == expected, actual)
    sent = {}
    locked.sheet(owner, card, 31, 4, 15, shared, ctx)
    assert(sent[#sent] == string.format('squadsheet:lockedlater|%s', summary), table.concat(sent, '\n'))
end

-- The owner requires scrolls even though the world default is off.
local ownerRule = squadScrollsOn
function squadScrollsOn()
    error('temporary owner rule failure')
end

recruits.learnScrolls(owner)
assert(not vars[recruits.PRUNE_VAR] and private[347], 'defer migration while the owner rule is unavailable')
squadScrollsOn = ownerRule
recruits.learnScrolls(owner)
assert(vars[recruits.PRUNE_VAR] == 1)
assert(not private[24] and not private[247] and not private[347])
compare('fire,gravity', '1|1|0|')
body:addSpell(24)
recruits.learnScrolls(owner)
compare('dia_ii,fire,gravity', '1|0|1|dia_ii')
assert(not shared[60024])
shared[60024] = true
recruits.learnScrolls(owner)
compare('dia_ii,fire,gravity', '1|0|0|')

-- The card changes before the body reaches town. The spellbook is untouched.
card.mjob = 13
compare('dia_ii,fire,gravity', '1|0|0|')
body.main, body.level, body.sub, body.subLevel = 13, 19, 0, 0
local heldBy = member.heldBy
member.heldBy = function()
    return nil
end

recruits.learnScrolls(owner)
assert(not private[347], 'a recall must use the known owner even if the roster has not caught up')
member.heldBy = heldBy
compare('', '0|1|0|')
body.level = 18
shared[60347] = true
recruits.learnScrolls(owner)
assert(not private[347], 'an unlock does not teach under the effective job level')
body.level = 19
recruits.learnScrolls(owner)
compare('kurayami_ichi', '0|0|0|')
body.main, body.level, card.mjob = 4, 25, 4
recruits.learnScrolls(owner)
compare('fire', '0|1|0|')

-- P.act repeats the check at the same level. An expired cache and a transient
-- error must not switch a member to unrestricted learning for the next minute.
local realTime = os.time
local later = realTime() + 61
os.time = function()
    return later
end

function squadScrollsOn()
    error('temporary failure on a party tick')
end

party.learn(body)
assert(not private[247], 'a failed refresh taught Aspir on a party tick')
squadScrollsOn = ownerRule
assert(party.learn(body) == true and not private[247], 'the next tick retries the owner rule')
os.time = realTime

-- The inventory pass calls buyScrolls in town, even for a squad member with its own bag.
local gil = 100000
function body:getGil()
    return gil
end

function body:delGil(price)
    gil = gil - price
end

function squadScrollsOn()
    return true
end

assert(party.scrollsOn(nil, true))
assert(party.buyScrolls(body) == 0 and gil == 100000 and not private[247], 'town shopping bypassed missing Aspir')
body.main, body.level = 13, 19
private[347], shared[60347] = nil, nil
assert(party.buyScrolls(body) == 0 and gil == 100000 and not private[347], 'town shopping bypassed missing Kurayami')
sharing = false
assert(party.buyScrolls(body) == 1 and gil < 100000 and private[347], 'personal shopping still works with sharing off')
body.main, body.level = 4, 25
shared[60247] = true
recruits.learnScrolls(owner)
assert(not private[247], 'sharing off must not grant Aspir')
sharing = true
recruits.learnScrolls(owner)
compare('fire,aspir', '0|0|0|')
assert(private[24] and private[216] and private[347])
print('Ownership checks passed for RDM/BLM, NIN, BLM, the one-time cleanup and a pending job change.')
