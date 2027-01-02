-----------------------------------
-- Stand-in tests for modules/custom/v2/gearswap.lua (gear swaps stage 3, 2026-12-14): the three layers on a squad
-- mate's body (its outfit, its mode's set, the running
-- action's set; which set it is comes from a stand-in of "When to wear", lib_gear_rows.lua). No game needed.
--   luajit modules/custom/tests/test_v2_gearswap.lua   (from the server root)
-----------------------------------
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end

local EQUIPPED, HEALING = 5, 33
xi = { itemState = { EQUIPPED = EQUIPPED }, msg = { channel = { SYSTEM_3 = 121 } }, effect = { HEALING = HEALING } }
local BOTS, PLAYERS, TOLD, CARD = {}, {}, {}, {}
function BotIsBot(id) return BOTS[id] == true end
function GetPlayerByID(id) return PLAYERS[id] end
function GetReadOnlyItem(id) return { getName = function() return 'item_' .. id end } end
package.loaded['modules/custom/v2/member'] = true
xi.v2 = { member = { cardOf = function(e) local c = CARD[type(e) == 'number' and e or e.id]; if c then return c[1], c[2] end return nil end } }

-- the player's sets, by name (squad_gearsets.lua G.find)
local SETS = {}
local NO, NEXT = { ['3:bcnm 40'] = 5, ['3:bcnm 30'] = 6, ['3:bcnm 31'] = 6 }, 10 -- (the sets' numbers)
local function allSets(_, job)
    local out, keys = {}, {}
    for k in pairs(SETS) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local items, of, name = SETS[k], k:match('^(%d+):(.*)$')
        if tonumber(of) == job then
            if NO[k] == nil then NO[k], NEXT = NEXT, NEXT + 1 end
            out[#out + 1] = { no = NO[k], name = name, items = items }
        end
    end
    table.sort(out, function(a, b) return a.no < b.no end)
    return out
end
package.loaded['modules/custom/lua/squad_gearsets'] = {
    list = allSets,
    find = function(_, job, name) local s = SETS[job .. ':' .. string.lower(name)]; return s and { name = name, items = s } or nil end,
    byNo = function(_, job, no) for _, set in ipairs(allSets(nil, job)) do if set.no == no then return set end end return nil end,
}
local ROWS = dofile('modules/custom/tests/lib_gear_rows.lua')(allSets)
local S = dofile('modules/custom/v2/gearswap.lua')

local TWO_HANDED = { [17000] = true }
local clock = 1000
local realTime = os.time
os.time = function() return clock end

local function entity(id, isBot)
    local e = { id = id, worn = {}, bag = {}, vars = {}, cvars = {}, job = 3, cannot = {}, tp = 0, engaged = false, effects = {}, party = {} }
    if isBot then BOTS[id] = true else PLAYERS[id] = e end
    function e:getID() return self.id end
    function e:getName() return 'E' .. self.id end
    function e:getMainJob() return self.job end
    function e:getCharVar(k) return self.cvars[k] or 0 end
    function e:setLocalVar() end
    function e:getEquipID(slot) return self.worn[slot] or 0 end
    function e:isEngaged() return self.engaged end
    function e:hasStatusEffect(x) return self.effects[x] == true end
    function e:getParty() return self.party end
    function e:getItemCount(item) local n = 0 for _, it in ipairs(self.bag) do if it.id == item then n = n + 1 end end return n end
    function e:findItems(item)
        local out = {}
        for _, it in ipairs(self.bag) do
            if it.id == item then out[#out + 1] = { getLocationID = function() return it.loc end, state = function() return it.worn and EQUIPPED or 0 end } end
        end
        return out
    end
    function e:canEquipItem(item) return not self.cannot[item] end
    function e:equipItem(item, loc, slot)
        for _, it in ipairs(self.bag) do
            if it.id == item and not it.worn and it.loc == loc then
                if self.worn[slot] then self:unequipItem(slot) end
                it.worn, self.worn[slot] = slot, item
                if slot <= 2 then self.tp = 0 end
                if slot == 0 and TWO_HANDED[item] and self.worn[1] then self:unequipItem(1) end
                -- Native EquipArmor removes a conflicting hat or cloak only on success.
                if slot == 5 and (item == 15100 or item == 15201) then
                    self:unequipItem(4)
                elseif slot == 4 and (self.worn[5] == 15100 or self.worn[5] == 15201) then
                    self:unequipItem(5)
                end
                return
            end
        end
    end
    function e:unequipItem(slot)
        for _, it in ipairs(self.bag) do if it.worn == slot then it.worn = nil end end
        if slot <= 2 and self.worn[slot] then self.tp = 0 end
        self.worn[slot] = nil
    end
    function e:add(item, loc) self.bag[#self.bag + 1] = { id = item, loc = loc or 0 } end
    function e:printToPlayer(text) TOLD[#TOLD + 1] = text end
    return e
end

local me = entity(5, false)
local bot = entity(16000500, true)
CARD[bot.id] = { 31, 5 }
bot.party = { me, bot }
local OUTFIT = { [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 } -- sword, shield, cap, ring
local mate = { id = 31, mjob = 3 }
xi.recruits = { mateRow = function(ownerId, mateId) return (ownerId == 5 and mateId == 31) and mate or nil end,
    kit = { wearing = function() local o = {} for k, v in pairs(OUTFIT) do o[k] = v end return o end } }
for slot, id in pairs(OUTFIT) do bot:add(id); bot:equipItem(id, 0, slot) end
-- what it carries for its sets
for _, id in ipairs({ 17000, 12500, 12600, 15000, 13600 }) do bot:add(id) end
SETS['3:cure'] = { [0] = 17000, [4] = 12500, [15] = 15000 } -- staff, hat, a cape (the outfit has no cape)
SETS['3:tp'] = { [5] = 12600 }                              -- a body piece
SETS['3:rest'] = { [4] = 12500, [13] = 13600 }
SETS['3:savage'] = { [0] = 17000, [5] = 12600 }

-- its player's list: the modes' sets; then one action after the other (ROWS.add gives the id that S.before is called with)
local function rules(body, modes) ROWS.clear(modes) S.rules(body, nil) end
local BUSY = false
function SquadActionBusy() return BUSY end
local function wears(t) for slot = 0, 15 do if (bot.worn[slot] or 0) ~= (t[slot] or 0) then return false, slot end end return true end

print('== nothing set up: nothing happens')
S.tick(bot)
check('a body without sets is left alone', wears(OUTFIT) and S.before(bot, 'ma', 1) == false and S.after(bot) == false and not S.acting(bot))
check('someone else gets nothing', S.apply(me) == nil and S.before(me, 'ma', 1) == false)

print('== an action\'s set')
rules(bot, nil)
ROWS.add('Cure') ROWS.add('Savage') -- 1, 2
bot.tp = 1200
check('before a Cure: its set is on', S.before(bot, 'ma', 1) == true and S.acting(bot))
check('staff, hat and cape on; the two-handed staff took the shield off; the ring stays',
    wears({ [0] = 17000, [4] = 12500, [15] = 15000, [13] = 13514 }))
check('a weapon change empties the TP', bot.tp == 0)
BUSY = true
clock = clock + 5
S.tick(bot)
check('while it casts the set stays on', S.acting(bot) and bot.worn[0] == 17000)
BUSY = false
S.tick(bot)
check('the cast is over (the map server says so): the outfit is back, the cape is off again', not S.acting(bot) and wears(OUTFIT))
S.before(bot, 'ma', 1)
S.tick(bot)
check('just asked for and not started yet: the set stays for a moment', S.acting(bot))
check('refused by the engine: off at once', S.after(bot) == true and wears(OUTFIT))
BUSY = true
S.before(bot, 'ma', 1)
clock = clock + S.HOLD_SECONDS
S.tick(bot)
check('whatever the map server says: off after HOLD_SECONDS', not S.acting(bot) and wears(OUTFIT))
BUSY = false
local keepBusy = SquadActionBusy
SquadActionBusy = nil
S.before(bot, 'ma', 1)
clock = clock + 10
S.tick(bot)
check('a map server that cannot say: it waits for HOLD_SECONDS', S.acting(bot))
clock = clock + S.HOLD_SECONDS
S.tick(bot)
check('and then takes it off', not S.acting(bot) and wears(OUTFIT))
SquadActionBusy = keepBusy
check('an action the list has nothing for: nothing', S.before(bot, 'ma', 9) == false and S.before(bot, 'ma', 0) == false)

print('== an action Lua sends itself (stage 6)')
do
    local sent, recast, can, starts, resting = {}, {}, true, true, false
    PLAYERS[bot.id] = bot
    xi.recast = { MAGIC = 1, ABILITY = 2 }
    function GetAbility(id) return { getRecastID = function() return id == 3 and 195 or 50 + id end } end
    function bot:hasRecast(kind, id) return recast[kind .. ':' .. id] == true end
    function bot:getTP() return self.tp end
    function BotCanAct() return can end
    for _, name in ipairs({ 'BotCast', 'BotAbility', 'BotWeaponSkill', 'BotShoot' }) do
        _G[name] = function(id, ...)
            sent[#sent + 1] = { name = name, id = id, args = { ... }, main = bot.worn[0], body = bot.worn[5], hat = bot.worn[4], kind = S.actKind(bot) }
            BUSY = starts
            return true
        end
    end
    local function last() return sent[#sent] end
    local function over() BUSY = false clock = clock + 5 S.tick(bot) end

    local plain = BotCast
    rules(bot, nil)
    ROWS.add('Cure') ROWS.add('Savage') ROWS.add('TP') -- 1, 2, 3
    check('the four functions are wrapped when a body gets its rules', BotCast ~= plain and S.raw.BotCast == plain and S.raw.BotShoot ~= nil)
    local once = BotCast
    S.wrap()
    check('... and only once', BotCast == once and S.raw.BotCast == plain)

    check('BotCast: the answer is the map server\'s, its arguments go through', BotCast(bot.id, 1, 'me') == true and last().args[1] == 1 and last().args[2] == 'me')
    check('... and the set was on as it was sent', last().main == 17000 and last().hat == 12500 and S.acting(bot))
    BotCast(bot.id, 2)
    check('a second one in the middle of the first: the first one\'s set stays', last().main == 17000 and last().hat == 12500 and last().body == nil)
    over()
    check('over: its outfit', wears(OUTFIT) and not S.acting(bot))

    starts = false
    BotCast(bot.id, 1)
    check('taken, but nothing began: off at once', last().main == 17000 and not S.acting(bot) and wears(OUTFIT))
    starts = true
    bot.tp = 900
    recast['1:1'] = true
    BotCast(bot.id, 1)
    check('on recast: sent all the same, nothing is put on, the TP stays', last().main == 16500 and bot.tp == 900 and not S.acting(bot))
    recast = {}
    BUSY, can = false, false
    BotCast(bot.id, 1)
    check('in its pause after a spell: nothing is put on', last().main == 16500 and bot.tp == 900)
    BUSY = false
    bot.effects[HEALING] = true
    BotCast(bot.id, 1)
    check('one that rests stands up in the call: its set is on', last().main == 17000)
    bot.effects[HEALING] = nil
    can = true
    over()

    BotAbility(bot.id, 3, 'me')
    check('BotAbility', last().body == 12600 and last().kind == 'ja')
    over()
    recast['2:195'] = true
    BotAbility(bot.id, 3)
    check('an ability with charges: its recast does not stop it', last().body == 12600)
    over()
    recast['2:51'] = true
    BotAbility(bot.id, 1)
    check('another ability on recast: nothing', last().main == 16500)
    BUSY, recast = false, {}

    ROWS.pacts = { [3] = true }
    BotAbility(bot.id, 3)
    check('a Blood Pact is asked for as one', last().body == 12600 and last().kind == 'pact')
    BUSY = false
    clock = clock + S.PACT_HOLD
    S.tick(bot)
    S.before(bot, 'pact', 3)
    local act = S.actKind(bot)
    BotAbility(bot.id, 3)
    check('... and left alone when bots_pets.lua has dressed it', act == 'pact' and last().kind == 'pact' and last().body == 12600)
    BUSY = false
    S.after(bot)
    ROWS.pacts = nil

    bot.tp = 900
    BotWeaponSkill(bot.id, 2)
    check('BotWeaponSkill without TP: nothing', last().body == nil)
    BUSY, bot.tp = false, 1500
    BotWeaponSkill(bot.id, 2)
    check('... with TP: the set without its weapon', last().body == 12600 and last().main == 16500 and bot.tp == 1500)
    over()

    local resolve = package.loaded['modules/custom/lua/squad_gearwhen'].resolve
    local askedId
    package.loaded['modules/custom/lua/squad_gearwhen'].resolve = function(o, j, b, kind, id) askedId = kind .. id return resolve(o, j, b, kind, 3) end
    BotShoot(bot.id, 'mob')
    check('BotShoot: a ranged attack, its target is no id', askedId == 'ra0' and last().body == 12600 and last().args[1] == 'mob')
    package.loaded['modules/custom/lua/squad_gearwhen'].resolve = resolve
    over()

    local before = S.before
    S.before = function() error('broken') end
    check('an error in the gear never stops the action', BotCast(bot.id, 1) == true and last().args[1] == 1)
    S.before, BUSY = before, false
    local asked = false
    S.before = function() asked = true return false end
    BotCast(16000999, 1)
    check('a bot that is no squad mate passes straight through', last().id == 16000999 and not asked)
    S.before, BUSY = before, false
    check('at the end its outfit', wears(OUTFIT))
    PLAYERS[bot.id] = nil
end

print('== a weapon skill\'s set never changes a weapon')
bot.tp = 1500
S.before(bot, 'ws', 2)
check('the body piece is on, the sword stays, the TP too', bot.worn[5] == 12600 and bot.worn[0] == 16500 and bot.tp == 1500)
S.after(bot)
check('and the body piece comes off (the outfit has none)', wears(OUTFIT))

print('== Lock weapons on the mate')
me.cvars[S.LOCK_VAR .. 31] = 1
bot.tp = 800
S.before(bot, 'ma', 1)
check('the Cure set without its staff: hat and cape only, TP kept', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12500 and bot.worn[15] == 15000 and bot.tp == 800)
S.after(bot)
me.cvars[S.LOCK_VAR .. 31] = nil

print('== the mode\'s set')
rules(bot, { fight = 'TP', rest = 'Rest', idle = nil })
ROWS.add('Cure')
S.tick(bot)
check('idle, and Idle has no set: its outfit', wears(OUTFIT))
me.engaged = true
S.tick(bot)
check('its party fights: Fighting, though it stands back', S.modeOf(bot) == 'fight' and bot.worn[5] == 12600)
S.before(bot, 'ma', 1)
check('a rule\'s set goes over the mode\'s: staff, hat, cape, and the TP set\'s body piece stays', bot.worn[0] == 17000 and bot.worn[4] == 12500 and bot.worn[5] == 12600)
S.after(bot)
check('after the Cure: back to the fight set, not to the bare outfit', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12432 and bot.worn[5] == 12600 and bot.worn[15] == nil)
S.before(bot, 'ma', 1)
me.engaged = false
S.after(bot)
check('the fight ended during the cast: Idle afterwards, the fight set is off', wears(OUTFIT))
bot.effects[HEALING] = true
S.tick(bot)
check('it rests: the Rest set', S.modeOf(bot) == 'rest' and bot.worn[4] == 12500 and bot.worn[13] == 13600)
check('finish the same rest in Idle gear', S.finishRest(bot) and wears(OUTFIT))
S.tick(bot)
check('the next think keeps Idle until it stands', wears(OUTFIT) and not S.finishRest(bot) and bot.effects[HEALING])
bot.effects[HEALING] = nil
S.tick(bot)
bot.effects[HEALING] = true
S.tick(bot)
check('a later rest starts in Resting gear again', bot.worn[4] == 12500 and bot.worn[13] == 13600)
S.before(bot, 'ma', 3, 1)
check('an active action keeps its own set', not S.finishRest(bot) and bot.worn[15] == 15000)
S.after(bot)
bot.effects[HEALING] = nil
S.tick(bot)
check('it stands up: its outfit, the outfit\'s own ring and cap back', wears(OUTFIT))
local layered = S.layer(bot, me, 31, { [0] = 16500 })
check('the kit\'s question: the outfit with the mode\'s set over it (idle: nothing)', layered[0] == 16500 and layered[5] == nil)
me.engaged = true
S.tick(bot)
layered = S.layer(bot, me, 31, { [0] = 16500 })
check('... and in a fight the TP set\'s piece', layered[5] == 12600 and layered[0] == 16500)
me.engaged = false
S.tick(bot)

print('== pieces it cannot wear or does not carry')
bot.cannot[12500] = true
S.before(bot, 'ma', 1)
check('a piece above its level: that slot keeps the outfit\'s, the rest goes on', bot.worn[4] == 12432 and bot.worn[0] == 17000 and #TOLD == 0)
S.after(bot)
bot.cannot[12500] = nil
SETS['3:cure'][6] = 14000 -- (gloves it does not carry)
TOLD = {}
S.before(bot, 'ma', 1); S.after(bot)
S.before(bot, 'ma', 1); S.after(bot)
check('a piece it does not carry: its player is told once', #TOLD == 1 and TOLD[1]:find('does not carry item 14000', 1, true) ~= nil, TOLD[1])
check('and everything is back', wears(OUTFIT))
SETS['3:cure'][6] = nil

-- (2026-12-19, Discord Yurial) a piece of the outfit itself that is not in the bag yet: the kit's matter, no line about a set
TOLD, OUTFIT[6] = {}, 14001
S.before(bot, 'ma', 1); S.after(bot)
check('a piece of its outfit it does not have yet: no line', #TOLD == 0, TOLD[1])
OUTFIT[6] = nil

print('== what the kit must hand out')
local used = S.setsFor(bot)
check('the sets of its modes and of its rules', table.concat(used.modes, ',') == 'rest,tp' and table.concat(used.rules, ',') == 'cure')
check('a body with nothing: none', #S.setsFor(entity(16000777, true)).modes == 0)

print('== a set\'s piece that takes a slot of the layer under it away (2026-12-15, the owner: a cloak over a hat)')
-- the game's own rules, from squad.lua's item details: 15100 is a cloak (it takes the head), 17000 is two-handed
local INFO = { [15100] = { valid = true, rslot = 2 ^ 4 }, [17000] = { valid = true, skill = 12 }, [12300] = { valid = true, shield = 1 },
    [16500] = { valid = true, skill = 3 }, [12432] = { valid = true }, [12500] = { valid = true }, [12600] = { valid = true }, [13514] = { valid = true } }
function GetSquadItemInfo(id) return INFO[id] or { valid = true } end
function squadSubConflict(main, sub)
    if sub == nil or not sub.valid then return nil end
    return (main and main.skill == 12 and (sub.shield or 0) ~= 0) and 'a two-handed weapon takes both hands' or nil
end
bot:add(15100)
SETS['3:refresh'] = { [5] = 15100 }
SETS['3:staffonly'] = { [0] = 17000 }
SETS['3:hat'] = { [4] = 12500 }
local out = S.overlay({ [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 }, { [5] = 15100 })
check('overlay: the cloak empties the head of the layer under it', out[5] == 15100 and out[4] == nil and out[0] == 16500 and out[13] == 13514)
out = S.overlay({ [5] = 15100, [13] = 13514 }, { [4] = 12500 })
check('overlay: a hat over a cloak takes the cloak away', out[4] == 12500 and out[5] == nil)
out = S.overlay({ [0] = 16500, [1] = 12300 }, { [0] = 17000 })
check('overlay: a two-handed Main empties the Sub under it', out[0] == 17000 and out[1] == nil)
out = S.overlay({ [0] = 17000 }, { [1] = 12300 })
check('overlay: a shield over a two-handed Main is left out', out[0] == 17000 and out[1] == nil)
out = S.overlay({ [4] = 12432 }, { [4] = 12500, [5] = 15100 })
check('overlay: what a set itself names is the set\'s own business (resolved when it is saved)', out[4] == 12500 and out[5] == 15100)
out = S.overlay({ [4] = 12432 }, {})
check('overlay: an empty set changes nothing', out[4] == 12432)
S.forget(bot.id)
rules(bot, { idle = 'Refresh' })
bot.cannot = {}
S.tick(bot)
check('idle with the cloak set: the cloak is on and the outfit\'s hat is off', bot.worn[5] == 15100 and bot.worn[4] == nil and bot.worn[0] == 16500 and bot.worn[1] == 12300)
local layer = S.layer(bot, me, 31, { [0] = 16500, [1] = 12300, [4] = 12432, [13] = 13514 })
check('the kit is told the same: no hat while the cloak set is the mode\'s', layer[5] == 15100 and layer[4] == nil)
S.tick(bot); S.tick(bot)
check('and it stays so at every later look (no to and fro)', bot.worn[5] == 15100 and bot.worn[4] == nil)
me.engaged = true
S.tick(bot)
check('a fight (no set for Fighting): the hat is back, the cloak is off', bot.worn[4] == 12432 and bot.worn[5] == nil)
me.engaged = false
S.tick(bot)
ROWS.add('StaffOnly')
S.before(bot, 'ma', 1)
check('a rule\'s two-handed staff over the outfit\'s shield: staff on, Sub empty, cloak still on', bot.worn[0] == 17000 and bot.worn[1] == nil and bot.worn[5] == 15100)
S.after(bot)
check('afterwards sword and shield again, under the Idle set', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[5] == 15100 and bot.worn[4] == nil)
rules(bot, nil)
S.tick(bot)
print('== a change while the mate is out (2026-12-15, the owner: an Idle set chosen in Gambits never went on)')
PLAYERS[bot.id] = bot
local NOW = 0
xi.recruits.kit.now = function(b) NOW = NOW + 1; return not b.engaged end
check('before: no set, its outfit', bot.worn[5] ~= 15100 and bot.worn[4] == 12432)
ROWS.clear({ idle = 'Refresh' })
local toldN = S.changed(me, function(mateId, job) return mateId == 31 and job == 3 end)
check('the body the change is for is told', toldN == 1)
S.tick(bot)
check('at its next think the Idle set is on (the kit handed the pieces out first)', bot.worn[5] == 15100 and bot.worn[4] == nil and NOW == 1)
S.tick(bot)
check('once: the kit is not asked at every think', NOW == 1)
check('a change that is not for this body tells nobody', S.changed(me, function() return false end) == 0)
check('another player\'s change tells nobody', S.changed(entity(6, false)) == 0)
SETS['3:refresh'] = { [4] = 12500 }
S.changed(me)
S.tick(bot)
check('the set itself was saved with other pieces: worn at the next think', bot.worn[4] == 12500 and bot.worn[5] ~= 15100)
bot.engaged = true
ROWS.clear({})
S.changed(me)
S.tick(bot)
check('the row is taken away in a fight: it waits for the fight to end', bot.worn[4] == 12500)
bot.engaged = false
S.tick(bot)
check('then its outfit again', bot.worn[4] == 12432 and #S.setsFor(bot).modes == 0)
-- (2027-01-02) more pieces than the kit hands out at a time: it is asked again at every think until all are there
do
    local kit, fights, asked, left = xi.recruits.kit, bot.engaged, 0, 2
    local toPlayer, lines = me.printToPlayer, 0
    me.printToPlayer = function() lines = lines + 1 end
    kit.more = { [bot.id] = true }
    kit.now = function(b)
        if b.engaged then return false end
        asked, left = asked + 1, left - 1
        kit.more[b.id] = left > 0 or nil
        return true
    end
    SETS['3:refresh'] = { [5] = 15999 } -- (a piece it does not carry yet)
    S.tick(bot)
    check('more to come: the kit is asked again', asked == 1 and kit.more[bot.id] == true)
    check('... and nothing is said about a piece that is on its way', lines == 0, lines)
    bot.engaged = true
    S.tick(bot)
    check('a fight begins: it waits, and it is not forgotten', asked == 1 and kit.more[bot.id] == true)
    bot.engaged = false
    S.tick(bot)
    clock = clock + 2
    S.tick(bot)
    S.tick(bot)
    check('after the fight the rest, then no more questions', asked == 2 and kit.more[bot.id] == nil, asked)
    kit.more, bot.engaged, me.printToPlayer = nil, fights, toPlayer
    SETS['3:refresh'] = nil
    S.changed(me)
    kit.now = function() return true end
    S.tick(bot)
end
xi.recruits.kit.now = nil
PLAYERS[bot.id] = nil
S.tick(bot)
GetSquadItemInfo, squadSubConflict = nil, nil
print('== a Level Sync (2026-12-16, Discord blitz): a level 75 mate at 30 with level 75 pieces in its sets')
local LV = { [15200] = 75, [15201] = 75, [17001] = 75, [15202] = 10 }
function GetSquadItemInfo(id)
    return { valid = true, level = LV[id] or 1, rslot = id == 15201 and 2 ^ 4 or 0, skill = id == 17001 and 12 or 3, shield = id == 12300 and 1 or 0 }
end
function squadSubConflict(main, sub)
    return (main and main.skill == 12 and sub and (sub.shield or 0) ~= 0) and 'a two-handed weapon takes both hands' or nil
end
TWO_HANDED[17001] = true
for _, id in ipairs({ 15200, 15201, 17001, 15202 }) do bot:add(id) end
local hadCan = bot.canEquipItem
bot.level, bot.own = 30, 75
function bot:getJobLevel() return self.own end
function bot:canEquipItem(item, chk) return not self.cannot[item] and (not chk or (LV[item] or 1) <= self.level) end
SETS['3:high'] = { [0] = 17001, [4] = 15200, [15] = 15202 } -- staff and hat for 75, a cape for 10
SETS['3:cloak'] = { [5] = 15201 }
local function lay(scaling)
    xi.settings = { map = { DISABLE_GEAR_SCALING = not scaling } }
    S.forget(bot.id); rules(bot, nil); ROWS.add('High')
end
lay(true)
S.before(bot, 'ma', 1)
check('scaling on: the level 75 set goes on at 30', bot.worn[0] == 17001 and bot.worn[1] == nil and bot.worn[4] == 15200 and bot.worn[15] == 15202)
S.after(bot)
check('and the outfit is back', wears(OUTFIT))
bot.own = 60
S.before(bot, 'ma', 1)
check('scaling on, but above its OWN level: left out, the shield and the hat stay', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12432 and bot.worn[15] == 15202)
S.after(bot); bot.own = 75
lay(false)
S.before(bot, 'ma', 1)
check('scaling off: only the piece for 30 goes on, the shield and the hat stay', bot.worn[0] == 16500 and bot.worn[1] == 12300 and bot.worn[4] == 12432 and bot.worn[15] == 15202)
S.after(bot)
xi.settings = nil
rules(bot, { idle = 'Cloak' }); S.tick(bot)
check('no setting to read: as off. The cloak is left out and the hat stays on', bot.worn[4] == 12432 and bot.worn[5] == nil)
bot.level = 75
rules(bot, { idle = 'Cloak' }); S.tick(bot)
check('at its own level the cloak goes on and the hat comes off', bot.worn[5] == 15201 and bot.worn[4] == nil)
rules(bot, nil); S.tick(bot)
bot.canEquipItem, bot.getJobLevel = hadCan, nil
print('== missing or refused covering pieces')
do
    local body = entity(16000831, true)
    local base = { [0] = 16500, [1] = 12300, [4] = 12432 }
    for slot, item in pairs(base) do
        body:add(item)
        body:equipItem(item, 0, slot)
    end

    local function kept()
        return body.worn[0] == 16500 and body.worn[1] == 12300 and body.worn[4] == 12432 and body.worn[5] == nil
    end

    body.tp = 1200
    local target = S.overlay({ [0] = 16500, [1] = 12300, [4] = 12432 }, { [0] = 17001, [5] = 15201 })
    check('the two-handed weapon and cloak cover the underlying slots', not target[1] and not target[4])
    check('missing set pieces leave the shield and hat alone', S.put(body, me, base, target) == 0 and kept() and body.tp == 1200)
    S.put(body, me, base, base)
    body:add(17001)
    body:add(15201)
    local equip = body.equipItem
    body.equipItem = function(self, id, loc, slot)
        if id ~= 17001 and id ~= 15201 then
            equip(self, id, loc, slot)
        end
    end
    check('a native refusal leaves covered slots equipped', S.put(body, me, base, target) == 0 and kept())
    body.equipItem = equip
    S.put(body, me, base, target)
    check('equipping both replacements removes the conflicts', body.worn[0] == 17001 and body.worn[5] == 15201 and not body.worn[1] and not body.worn[4])
    S.put(body, me, base, base)
    check('the original outfit returns', kept())
end

GetSquadItemInfo, squadSubConflict = nil, nil
print('== a set for the start of a cast only (2026-12-15, the owner: Fast Cast > switch > Cure Potency)')
local LISTEN = {}
function bot:addListener(event, id, fn) LISTEN[event] = { id = id, fn = fn } end
function bot:removeListener(id) for ev, l in pairs(LISTEN) do if l.id == id then LISTEN[ev] = nil end end end
bot:add(12700); bot:add(12510)
SETS['3:fc'] = { [4] = 12510, [6] = 12700 }       -- a Fast Cast hat and Fast Cast gloves
SETS['3:cure'] = { [4] = 12500, [15] = 15000 }    -- a Cure Potency hat and a cape
S.forget(bot.id)
rules(bot, nil)
check('the body listens for the start of a cast and of a shot', LISTEN.MAGIC_START ~= nil and LISTEN.RANGE_START ~= nil)
ROWS.add('Cure', 'FC') ROWS.add('Cure') ROWS.add(nil, 'FC') -- 1, 2, 3
check('the kit hands out the pieces of both', table.concat(S.setsFor(bot).rules, ',') == 'cure,fc', table.concat(S.setsFor(bot).rules, ','))
BUSY = false
S.before(bot, 'ma', 1)
check('before the cast: the start set over the rule\'s set (the Fast Cast hat and gloves, the Cure set\'s cape)',
    bot.worn[4] == 12510 and bot.worn[6] == 12700 and bot.worn[15] == 15000 and bot.worn[0] == 16500)
LISTEN.MAGIC_START.fn(bot)
check('the cast has begun: the Cure Potency hat is on, the Fast Cast gloves are off, the cape stays', bot.worn[4] == 12500 and bot.worn[6] == nil and bot.worn[15] == 15000)
check('said once: a second start changes nothing', S.started(bot) == false)
BUSY = true; clock = clock + 2
S.tick(bot)
check('while it casts: still the rule\'s set', bot.worn[4] == 12500 and bot.worn[15] == 15000)
BUSY = false
S.tick(bot)
check('it has landed: the outfit again', wears(OUTFIT))
S.before(bot, 'ma', 3)
check('a start set alone: on before the cast', bot.worn[4] == 12510 and bot.worn[6] == 12700 and bot.worn[15] == nil)
LISTEN.MAGIC_START.fn(bot)
check('and off as the cast begins: the outfit lands the spell', wears(OUTFIT))
S.after(bot)
S.before(bot, 'ma', 1)
S.after(bot)
check('a cast that was refused: both sets off at once', wears(OUTFIT))
S.before(bot, 'ma', 1)
BUSY = true; clock = clock + 2
LISTEN.MAGIC_START = nil
S.tick(bot)
check('no word from the map server: its next think takes the start set off', bot.worn[4] == 12500 and bot.worn[6] == nil)
BUSY = false
S.tick(bot)
S.before(bot, 'ja', 1)
check('an ability has no start of its own: the rule\'s set only', bot.worn[4] == 12500 and bot.worn[6] == nil)
S.after(bot)
check('an ability with a start set alone: nothing is worn', S.before(bot, 'ja', 3) == false and wears(OUTFIT))
S.before(bot, 'ra', 1)
check('a ranged attack has one (Snapshot)', bot.worn[6] == 12700)
S.started(bot)
check('and it comes off as the aim begins', bot.worn[6] == nil and bot.worn[4] == 12500)
S.after(bot)
rules(bot, nil)
SETS['3:cure'] = { [0] = 17000, [4] = 12500, [15] = 15000 }
bot.addListener, bot.removeListener = nil, nil
print('== another job, a new stay')
bot.job = 4
S.tick(bot)
check('its job changed: the sets of the job before are not its own', S.before(bot, 'ma', 1) == false and #S.setsFor(bot).rules == 0)
bot.job = 3
S.forget(bot.id)
check('forgotten: nothing left', S.before(bot, 'ma', 1) == false and not S.acting(bot))

print('== a set put on by hand (2026-12-29, Discord Hasuko: gear for level-capped battlefields)')
do
    SETS['3:bcnm 40'] = { [4] = 12500, [15] = 15000 }
    SETS['3:bcnm 30'] = { [5] = 12600 }
    function me:setCharVar(k, v) self.cvars[k] = v end
    rules(bot, { fight = 'TP', rest = 'Rest' })
    ROWS.add('Cure')
    S.tick(bot)
    check('before: its outfit', wears(OUTFIT))
    me.engaged = true
    local ok, why = S.wear(bot, { no = 5, name = 'BCNM 40' })
    check('its party fights: refused, nothing kept', ok == false and why == 'not in a fight' and (me.cvars[S.WEAR_VAR .. 31] or 0) == 0)
    me.engaged = false
    S.tick(bot)
    check('out of a fight: on at once, over the outfit', S.wear(bot, { no = 5, name = 'BCNM 40' }) == true
        and wears({ [0] = 16500, [1] = 12300, [4] = 12500, [13] = 13514, [15] = 15000 }))
    check('kept by its number', me.cvars[S.WEAR_VAR .. 31] == 305 and S.wornSet(me, 31, 3) == 'bcnm 40')
    check('its pieces are handed out', table.concat(S.setsFor(bot).modes, ',') == 'bcnm 40,rest,tp')
    me.engaged = true
    S.tick(bot)
    check('a fight: the Fighting set does not go on', bot.worn[5] == nil and bot.worn[4] == 12500)
    check('a rule\'s set does not go on either', S.before(bot, 'ma', 1) == false and bot.worn[0] == 16500 and not S.acting(bot))
    me.engaged = false
    S.tick(bot)
    clock = clock + 3600
    S.tick(bot)
    check('it stays on', bot.worn[4] == 12500 and bot.worn[15] == 15000)
    S.forget(bot.id)
    local layer = S.layer(bot, me, 31, { [0] = 16500, [4] = 12432 })
    check('called again: the kit is told of it at once', layer[4] == 12500 and layer[15] == 15000 and layer[0] == 16500
        and S.setsFor(bot).modes[1] == 'bcnm 40')
    rules(bot, { fight = 'TP' })
    S.wear(bot, { no = 6, name = 'BCNM 30' })
    check('another set: the first one\'s cape and hat are off, also when the kit had put them on',
        wears({ [0] = 16500, [1] = 12300, [4] = 12432, [5] = 12600, [13] = 13514 }))
    SETS['3:bcnm 31'] = SETS['3:bcnm 30']; SETS['3:bcnm 30'] = nil
    check('renamed: it follows', S.wornSet(me, 31, 3) == 'bcnm 31')
    S.wear(bot, nil)
    check('off: its outfit', wears(OUTFIT) and me.cvars[S.WEAR_VAR .. 31] == 0)
    me.engaged = true
    S.tick(bot)
    check('and the Fighting set goes on again', bot.worn[5] == 12600)
    me.engaged = false
    S.tick(bot)
    me.cvars[S.LOCK_VAR .. 31] = 1
    SETS['3:bcnm 40'][0] = 17000
    S.wear(bot, { no = 5, name = 'BCNM 40' })
    check('Lock weapons counts here too', bot.worn[0] == 16500 and bot.worn[4] == 12500)
    me.cvars[S.LOCK_VAR .. 31] = nil
    bot.job = 4
    check('another job: not worn', S.wornSet(me, 31, 4) == nil)
    rules(bot, nil)
    check('and forgotten', me.cvars[S.WEAR_VAR .. 31] == 0)
    bot.job = 3
    rules(bot, nil)
    S.wear(bot, { no = 5, name = 'BCNM 40' })
    local gone = SETS['3:bcnm 40']
    SETS['3:bcnm 40'] = nil
    S.changed(me)
    PLAYERS[bot.id] = bot; S.changed(me); S.tick(bot); PLAYERS[bot.id] = nil
    check('the set is gone: its outfit', wears(OUTFIT))
    SETS['3:bcnm 40'] = gone
    me.cvars[S.WEAR_VAR .. 31] = 305
    bot:equipItem(12500, 0, 4); bot:equipItem(15000, 0, 15) -- (the kit dressed it as it was called)
    S.forget(bot.id); rules(bot, nil)
    S.tick(bot)
    SETS['3:bcnm 40'] = nil
    PLAYERS[bot.id] = bot; S.changed(me); S.tick(bot); PLAYERS[bot.id] = nil
    check('gone after a new call: the pieces the kit had put on come off too', wears(OUTFIT))
    check('nobody else can', (S.wear(me, { no = 5 })) == false)
    me.cvars[S.WEAR_VAR .. 31] = nil
    S.forget(bot.id)
end

print('== a Rule Set of before 2027-01-02 that names gear (stage 5)')
do
    local list = ROWS.clear
    list({})
    local OLD = { gear = { fight = 'TP', idle = 'Rest' }, rules = { { id = 'r1', gs = 'Cure', gss = 'FC' } } }
    TOLD, me.cvars[S.MOVED_VAR] = {}, nil
    S.rules(bot, { rules = { { id = 'r1' } } }); S.rules(bot, nil); S.rules(bot, { gear = {}, rules = {} })
    check('a set without gear, a Stock set: nothing is said', #TOLD == 0 and me.cvars[S.MOVED_VAR] == nil)
    S.rules(bot, OLD)
    check('its player is told where gear is chosen now', #TOLD == 1 and TOLD[1] == S.MOVED and #S.MOVED < 150, TOLD[1])
    S.rules(bot, OLD); S.forget(bot.id); S.rules(bot, { rules = { { id = 'r1', gss = 'FC' } } })
    check('once per character, also after the next call', #TOLD == 1 and me.cvars[S.MOVED_VAR] == 1)
    me.engaged = true
    S.tick(bot)
    check('nothing of it is worn: not in a fight, not for an action', wears(OUTFIT) and S.before(bot, 'ma', 1) == false and wears(OUTFIT))
    me.engaged = false
    S.tick(bot)
    check('nor idle, and the kit hands nothing out for it', wears(OUTFIT) and #S.setsFor(bot).modes == 0 and #S.setsFor(bot).rules == 0)
    list({ idle = 'Hat' })
    S.rules(bot, OLD)
    S.tick(bot)
    check('with a list only the list counts', bot.worn[4] == 12500 and bot.worn[13] == 13514)
    list({})
    PLAYERS[bot.id] = bot
    S.changed(me)
    PLAYERS[bot.id] = nil
    S.tick(bot)
    check('the list emptied: its outfit', wears(OUTFIT))
    me.cvars[S.MOVED_VAR] = nil
    S.rules(bot, { rules = { { id = 'r1', gs = 'Cure' } } })
    check('gear on a rule alone is enough to say it', #TOLD == 2)
    S.forget(bot.id)
end

print('== saved hand positions')
do
    package.loaded['modules/module_utils'] = true
    for _, name in ipairs({ 'bots_gear', 'bots_inventory', 'bots_craft', 'bots_party', 'bots_live' }) do
        package.loaded[string.format('modules/custom/lua/%s', name)] = {}
    end
    dofile('modules/custom/lua/squad_recruit_kit.lua')
    local main, sub = 16448, 16480
    local saved = { [0] = main, [1] = sub }
    local body = entity(16000832, true)
    CARD[body.id] = { 31, 5 }
    mate.mjob, mate.equip, body.job = 6, { [6] = saved }, 6
    body:add(main, 8)
    body:add(sub, 10)
    body:equipItem(sub, 10, 0)
    body:equipItem(main, 8, 1)
    rules(body, { idle = 'NoWeapons' })
    SETS['6:noweapons'] = { [4] = 12432 }
    body:add(12432)
    body.engaged = true
    body.tp = 1200
    S.apply(body)
    check('an engaged body keeps its pair and TP', body.worn[0] == sub and body.worn[1] == main and body.tp == 1200)
    body.engaged = false
    local equip = body.equipItem
    body.equipItem = function(self, id, loc, slot)
        if id ~= sub or slot ~= 1 then
            equip(self, id, loc, slot)
        end
    end
    S.tick(body)
    check('refusal rolls the pair back and unrelated slots still apply', body.worn[0] == sub and body.worn[1] == main and body.worn[4] == 12432)
    body.equipItem = equip
    check('idle restores both saved hands in one pass', S.apply(body) == 2 and body.worn[0] == main and body.worn[1] == sub)
    check('rechecking is stable and uses only the two original copies', S.apply(body) == 0 and body:getItemCount(main) == 1 and body:getItemCount(sub) == 1)
    check('the saved card stays unchanged', saved[0] == main and saved[1] == sub and saved[4] == nil)
end

os.time = realTime
print(string.format('test_v2_gearswap: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
