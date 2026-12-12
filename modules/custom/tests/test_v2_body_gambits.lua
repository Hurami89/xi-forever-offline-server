-- (Squadmates V2, 2026-12-11, "Gambits on bot bodies" A-E) what a squad mate's body does with its card's Gambits settings,
-- run on the real bots_pets.lua, gambits_member.lua, squad_summoner.lua and squad_item_rule.lua with stand-ins for the map
-- server: a Summoner / Beastmaster bot, its player (char vars) and the bot calls (BotAbility, spawnPet ...).
--   A  the Summoner section: avatar (a fixed one, None), normal attacks off, between pulls, the chosen avatar back
--   C  Use item: an item it does not carry is issued by the kit (the Supplies perk) and used from its bag
--   D  Blood Pact rule: no avatar out calls the pact's avatar; a Rage pact only in a fight; one switch per hold
--   E  Reward: the real ability with Pet Food in the ammo slot
-- An invited bot nobody set anything for plays as before (the defaults). Reads and writes nothing on disk.
--   luajit test_v2_body_gambits.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_body_gambits.lua <server root>')
package.path = SERVER .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
local realPrint = print
print = function(s) logs[#logs + 1] = tostring(s) end

-- ---------------------------------------------------------------- the world
xi = {
    job = { WAR = 1, WHM = 3, BST = 9, SMN = 15 },
    petId = { CARBUNCLE = 8, IFRIT = 10, TITAN = 11, LEVIATHAN = 12, GARUDA = 13, SHIVA = 14, RAMUH = 15, FENRIR = 9 },
    magic = { spell = { CARBUNCLE = 296, IFRIT = 297, TITAN = 298, LEVIATHAN = 299, GARUDA = 300, SHIVA = 301, RAMUH = 302, FENRIR = 297 } },
    jobAbility = { REWARD = 78, PUNCH = 520, CLAW = 568, AERIAL_ARMOR = 571, HEALING_RUBY = 513 },
    recast = { ABILITY = 1 },
    inv = { INVENTORY = 0 },
    slot = { AMMO = 3 },
    effect = { SILENCE = 6, REFRESH = 43 },
    msg = { channel = { SYSTEM_3 = 29 } },
    settings = { main = {} },
    bots = { scrollsOn = function() return false end },
    job_utils = { beastmaster = { petFoodData = { [17016] = {}, [17017] = {} } } },
    squad = {},
}
xi.v2 = { member = { settingsId = function(entity) return entity.card or entity:getID() end } }
ai = { tp = { ASAP = 0 }, s = { HIGHEST = 0 } }

local clock = 100000
os.time = function() return clock end -- (the files ask os.time())

local players, abilities, spawned = {}, {}, {}
function GetPlayerByID(id) return players[id] end
function BotIsBot(id) return id >= 16000000 end
function BotAbility(id, abilityId, target) abilities[#abilities + 1] = { id = id, ability = abilityId, target = target }; return true end
function BotUseItem() return true end
function GetAbility(id) return { getRecastID = function() return id end } end
function GetSpell() return { getMPCost = function() return 7 end, getLevel = function() return 1 end } end

package.preload['scripts/items/flask_of_echo_drops'] = function()
    return { onItemUse = function(target) target.cured = (target.cured or 0) + 1 end }
end
package.preload['modules/custom/lua/squad_spell_jobs_data'] = function() return {} end

local Pets = dofile(SERVER .. '/modules/custom/lua/bots_pets.lua')
local GM = dofile(SERVER .. '/modules/custom/lua/gambits_member.lua')
local S = require('modules/custom/lua/squad_summoner')
local meds = require('modules/custom/lua/squad_meds')
-- (the real v2/member.lua came in with the modules: its card lookup is the stand-in's, a body knows its card)
xi.v2.member.settingsId = function(entity) return entity.card or entity:getID() end

local function player(id)
    local p = { id = id, cv = {}, said = {}, engaged = false }
    function p:getID() return self.id end
    function p:getCharVar(k) return self.cv[k] or 0 end
    function p:setCharVar(k, v) self.cv[k] = v end
    function p:isEngaged() return self.engaged end
    function p:printToPlayer(text) self.said[#self.said + 1] = text end
    players[id] = p
    return p
end

local function bot(opts)
    local b = { id = opts.id or 16000020, job = opts.job or xi.job.SMN, level = opts.level or 75, vars = {}, mp = opts.mp or 500,
                maxMp = opts.maxMp or 500, items = opts.items or {}, ammo = 0, engaged = opts.engaged or false, effects = {},
                card = opts.card, attacks = 0 }
    function b:getID() return self.id end
    function b:getName() return 'Body' end
    function b:getPacketName() return 'Body' end
    function b:getMainJob() return self.job end
    function b:getMainLvl() return self.level end
    function b:getLocalVar(k) return self.vars[k] or 0 end
    function b:setLocalVar(k, v) self.vars[k] = v end
    function b:getMP() return self.mp end
    function b:getMaxMP() return self.maxMp end
    function b:getMPP() return math.floor(self.mp * 100 / math.max(1, self.maxMp)) end
    function b:delMP(n) self.mp = self.mp - n end
    function b:getHP() return 500 end
    function b:getMaxHP() return 1000 end
    function b:isEngaged() return self.engaged end
    function b:isDead() return false end
    function b:isAlive() return true end
    function b:hasRecast() return false end
    function b:hasSpell() return true end
    function b:hasStatusEffect(id) return self.effects[id] == true end
    function b:getTarget() return nil end
    function b:getGambitsEnabled() return true end
    function b:getPet() return self.pet end
    function b:spawnPet(petId)
        local name
        for n, v in pairs(xi.petId) do if v == petId and n ~= 'FENRIR' then name = n end end
        spawned[#spawned + 1] = name
        self.pet = { name = name or tostring(petId), hpp = 100, target = nil }
        function self.pet:getName() return self.name end
        function self.pet:getHPP() return self.hpp end
        function self.pet:getMaxHP() return 1000 end
        function self.pet:addHP() self.hpp = 100 end
        function self.pet:getTarget() return self.target end
        function self.pet:getPetID() return petId end
    end
    function b:despawnPet() self.pet = nil end
    function b:petAttack() self.attacks = self.attacks + 1 end
    function b:getItems() return self.items end
    function b:getEquipID() return self.ammo end
    function b:equipItem(id, _, slot) if slot == xi.slot.AMMO then self.ammo = id end end
    return b
end

local function item(id, req)
    return { getID = function() return id end, getSlotID = function() return 1 end, getReqLvl = function() return req or 1 end }
end

local function target()
    return { getID = function() return 777 end, isAlive = function() return true end }
end

local owner = player(4)
local CARD = 7

-- ---------------------------------------------------------------- A: the Summoner section
do
    -- a fixed avatar: Garuda is the one it calls
    local b = bot({ card = CARD })
    b.vars.GAMBIT_LEADER = owner:getID()
    owner.cv[S.choiceVar(CARD)] = 5 -- (S.AVATARS[5] = GARUDA)
    Pets.fight(b, {}, target())
    check(b.pet ~= nil and b.pet.name == 'GARUDA', 'A: the avatar chosen on its card (Garuda) is the one it calls (' .. tostring(b.pet and b.pet.name) .. ')')
    check(b.attacks == 1, 'A: with normal attacks on, the avatar is sent at the enemy')

    -- normal attacks off: not sent
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ engage = false })
    local b2 = bot({ card = CARD })
    b2.vars.GAMBIT_LEADER = owner:getID()
    Pets.fight(b2, {}, target())
    check(b2.pet ~= nil and b2.attacks == 0, 'A: normal attacks off: the avatar is out but not sent at the enemy')
    owner.cv[S.settingsVar(CARD)] = nil

    -- None: no avatar of its own
    owner.cv[S.choiceVar(CARD)] = S.NONE
    local b3 = bot({ card = CARD })
    b3.vars.GAMBIT_LEADER = owner:getID()
    Pets.fight(b3, {}, target())
    check(b3.pet == nil, 'A: avatar None: it calls no avatar of its own')

    -- None after a pact: sent home once the pact is a few seconds old
    b3:spawnPet(xi.petId.GARUDA)
    b3.vars.BOT_PACT_AT = clock - 2
    Pets.fight(b3, {}, target())
    check(b3.pet ~= nil, 'A: avatar None: the avatar called for a pact stays while the pact is fresh')
    b3.vars.BOT_PACT_AT = clock - Pets.PACT_GRACE - 1
    Pets.fight(b3, {}, target())
    check(b3.pet == nil, 'A: avatar None: ... and goes home after it')

    -- the fixed avatar back after a borrowed pact (between fights, the switch hold over)
    owner.cv[S.choiceVar(CARD)] = 5
    local b4 = bot({ card = CARD })
    b4.vars.GAMBIT_LEADER = owner:getID()
    b4:spawnPet(xi.petId.IFRIT)
    local st = { smnFightAt = clock - 30 }
    local mp = b4.mp
    Pets.idle(b4, st)
    check(b4.pet ~= nil and b4.pet.name == 'GARUDA', 'A: between fights its chosen avatar (Garuda) comes back after a borrowed one')
    check(b4.mp == mp - 7, 'A: ... and the summon costs its MP')

    -- between pulls: release
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ between = 1 })
    Pets.idle(b4, { smnFightAt = clock - 30 })
    check(b4.pet == nil, 'A: between pulls "release": the avatar goes once the fight is a few seconds over')
    b4:spawnPet(xi.petId.GARUDA)
    Pets.idle(b4, { smnFightAt = clock - 2 })
    check(b4.pet ~= nil, 'A: ... not right after the fight')

    -- release when MP is under half
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ between = 2 })
    b4.mp = 400
    Pets.idle(b4, { smnFightAt = clock - 30 })
    check(b4.pet ~= nil, 'A: between pulls "when MP is low": kept with MP over half')
    b4.mp = 100
    Pets.idle(b4, { smnFightAt = clock - 30 })
    check(b4.pet == nil, 'A: ... released with MP under half')

    -- (v0.4.22, D10) resting with an avatar out: it stays up above the line of its "Between pulls" choice
    check(Pets.keepsAvatarUp(b4) == false, 'A rest: no avatar out: it may sit as before')
    b4:spawnPet(xi.petId.GARUDA)
    b4.mp = math.floor(b4.maxMp * 0.6)
    check(Pets.keepsAvatarUp(b4) == true, 'A rest: "when MP is low" with 60 % MP: stays up, avatar kept')
    b4.mp = math.floor(b4.maxMp * 0.4)
    check(Pets.keepsAvatarUp(b4) == false, 'A rest: ... under 50 %: it sits (and lets the avatar go)')
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ between = 0 })
    b4.mp = math.floor(b4.maxMp * 0.3)
    check(Pets.keepsAvatarUp(b4) == true, 'A rest: "keep it" with 30 % MP: stays up')
    b4.mp = math.floor(b4.maxMp * 0.2)
    check(Pets.keepsAvatarUp(b4) == false, 'A rest: ... under 25 %: it sits')
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ between = 1 })
    b4.mp = b4.maxMp - 1
    check(Pets.keepsAvatarUp(b4) == false, 'A rest: "release" with any MP missing: it sits, as before')
    owner.cv[S.settingsVar(CARD)] = S.packSettings({ between = 2 })
    b4.vars.SQUAD_PET_RULES = 3
    b4.mp = math.floor(b4.maxMp * 0.3)
    check(Pets.keepsAvatarUp(b4) == true, 'A rest: pets by rules: the 25 % line, whatever Between pulls says')
    b4.vars.SQUAD_PET_RULES = nil
    b4.pet = nil
    owner.cv[S.settingsVar(CARD)] = nil
    owner.cv[S.choiceVar(CARD)] = nil

    -- an invited bot nobody set anything for: Auto, as before (its own pick for its level)
    local invited = bot({ id = 16000099 })
    invited.vars.GAMBIT_LEADER = owner:getID()
    check(Pets.smnPrefs(invited).choice == 0 and Pets.smnPrefs(invited).settings.engage == true and Pets.smnPrefs(invited).settings.between == 0,
        'A: a bot with no Summoner settings reads the defaults (Auto, attacks on, keep it)')
    Pets.fight(invited, {}, target())
    check(invited.pet ~= nil and invited.attacks == 1, 'A: ... and calls and sends its avatar as before')

    -- a bot led by another bot, or by nobody: no settings read
    local alone = bot({ id = 16000098 })
    check(Pets.smnPrefs(alone) == nil, 'A: a bot with no player leading it reads no Summoner settings')
    alone.vars.GAMBIT_LEADER = 16000097
    check(Pets.smnPrefs(alone) == nil, 'A: ... nor one led by another bot')
    check(Pets.smnPrefs(bot({ job = xi.job.WAR, card = CARD })) == nil, 'A: not a Summoner: nothing to read')
end

-- ---------------------------------------------------------------- D: Blood Pact rules
do
    local pact = GM.BOT_LISTENERS.SQUAD_PACT_REQUEST
    local b = bot({ card = CARD })
    b.vars.GAMBIT_LEADER = owner:getID()
    local mp = b.mp
    abilities = {}
    pact(b, b, xi.jobAbility.AERIAL_ARMOR)
    check(b.pet ~= nil and b.pet.name == 'GARUDA' and b.vars.SQUAD_PACT_ACCEPTED == 0, 'D: no avatar out: a Garuda pact calls Garuda (the pact goes next pass)')
    check(b.mp == mp - 7 and #abilities == 0, 'D: ... paying the summon, no pact yet')
    pact(b, b, xi.jobAbility.AERIAL_ARMOR)
    check(b.vars.SQUAD_PACT_ACCEPTED == 1 and #abilities == 1 and abilities[1].ability == xi.jobAbility.AERIAL_ARMOR, 'D: ... then the pact goes')
    check(b.vars.BOT_PACT_AT == clock, 'D: ... and the time of the pact is kept (the chosen avatar comes back after it)')

    -- another avatar's pact within the switch hold: no switch
    pact(b, b, xi.jobAbility.HEALING_RUBY)
    check(b.pet.name == 'GARUDA' and b.vars.SQUAD_PACT_ACCEPTED == 0, 'D: a second switch within the hold is refused (no swapping back and forth)')
    clock = clock + S.SWAP_SECONDS + 1
    pact(b, b, xi.jobAbility.HEALING_RUBY)
    check(b.pet.name == 'CARBUNCLE', 'D: ... after the hold it switches')

    -- Rage only in a fight
    clock = clock + S.SWAP_SECONDS + 1
    local b2 = bot({ card = CARD })
    b2.vars.GAMBIT_LEADER = owner:getID()
    pact(b2, target(), xi.jobAbility.PUNCH)
    check(b2.pet == nil and b2.vars.SQUAD_PACT_ACCEPTED == 0, 'D: a Rage pact out of a fight does nothing')
    owner.engaged = true
    pact(b2, target(), xi.jobAbility.PUNCH)
    check(b2.pet ~= nil and b2.pet.name == 'IFRIT', 'D: ... in its player\'s fight it calls Ifrit for it')
    owner.engaged = false
end

-- ---------------------------------------------------------------- E: Reward
do
    local b = bot({ job = xi.job.BST, level = 30, items = { item(4151), item(17017, 50), item(17016, 12) } })
    b:spawnPet(20)
    abilities = {}
    check(Pets.reward(b) == true and b.ammo == 17016 and abilities[1].ability == xi.jobAbility.REWARD,
        'E: Reward: the best Pet Food for its level goes in the ammo slot and the real ability is used')
    local b2 = bot({ job = xi.job.BST, level = 30, items = { item(4151) } })
    b2:spawnPet(20)
    abilities = {}
    check(Pets.reward(b2) == false and #abilities == 0, 'E: no Pet Food: no Reward')
    local b3 = bot({ job = xi.job.BST, level = 10, items = { item(17016, 1) } })
    b3:spawnPet(20)
    check(Pets.reward(b3) == false, 'E: under level 12: no Reward')
    local b4 = bot({ job = xi.job.BST, level = 30 })
    b4.ammo = 17016
    b4:spawnPet(20)
    abilities = {}
    check(Pets.reward(b4) == true and #abilities == 1, 'E: Pet Food already in the ammo slot: used as it is')
end

-- ---------------------------------------------------------------- C: Use item
-- (2026-12-12, one supplies model) an item it does not carry is issued by the kit (squad_recruit_kit.lua K.supplyFor: the
-- "Supplies" perk, levels 1 and 2) and used from its bag; your traded counts are moved into its bag by the kit, never read here
do
    local use = GM.BOT_LISTENERS.SQUAD_ITEM_REQUEST
    local asked, allow = {}, true
    xi.recruits = { kit = { supplyFor = function(bot, id)
        asked[#asked + 1] = id
        if not allow then
            return false
        end

        bot.items[#bot.items + 1] = item(id)
        return true
    end } }

    local b = bot({ job = xi.job.WHM, card = CARD })
    b.vars.GAMBIT_LEADER = owner:getID()
    b.effects[xi.effect.SILENCE] = true
    owner.cv[meds.varName(CARD, 4151)] = 2
    use(b, 4151)
    check(b.vars.SQUAD_ITEM_USED == 1 and asked[1] == 4151, 'C: an item it does not carry is issued by the kit and used from its own bag')
    check(owner.cv[meds.varName(CARD, 4151)] == 2 and b.cured == nil, 'C: ... the counts on you are never read or used here (no stand-in use)')
    use(b, 4151)
    check(b.vars.SQUAD_ITEM_USED == 0, 'C: ... and not again within the item gap')

    -- the perk off, level 3, an invited bot: the kit gives nothing, nothing is used, no line to the player
    clock = clock + 10
    allow = false
    local said = #owner.said
    local invited = bot({ id = 16000099, job = xi.job.WHM })
    invited.vars.GAMBIT_LEADER = owner:getID()
    invited.effects[xi.effect.SILENCE] = true
    use(invited, 4151)
    check(invited.vars.SQUAD_ITEM_USED == 0 and #owner.said == said, 'C: nothing issued: nothing used, nothing said')

    -- carried in its own bag: used, the kit is not asked
    clock = clock + 10
    allow, asked = true, {}
    local b2 = bot({ job = xi.job.WHM, card = CARD, items = { item(4151) } })
    b2.vars.GAMBIT_LEADER = owner:getID()
    b2.effects[xi.effect.SILENCE] = true
    use(b2, 4151)
    check(b2.vars.SQUAD_ITEM_USED == 1 and #asked == 0, 'C: an item it carries is used from its own bag, the kit is not asked')

    -- (Squadmates V2, 2026-12-12, every item) an item unlocked for the squad, on the rule's target (an Anima on the enemy)
    clock = clock + 10
    local unlocked = { [5261] = true }
    xi.v2.items = {
        why = function() return nil end,
        unlocked = function(o, id) return o == owner and unlocked[id] == true end,
        bodyOwner = function() return owner end,
    }
    local calls, realUse = {}, BotUseItem
    BotUseItem = function(...) calls[#calls + 1] = { ... }; return true end
    local enemy = { getID = function() return 17000001 end, getTargID = function() return 321 end }
    local b3 = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b3.vars.GAMBIT_LEADER = owner:getID()
    use(b3, 5261, 1, enemy)
    check(b3.vars.SQUAD_ITEM_USED == 1 and calls[1] and calls[1][4] == 17000001 and calls[1][5] == 321,
        'C: an unlocked item is used on the rule\'s target (an Anima on the enemy: its id and index go to BotUseItem)')
    clock = clock + 10
    unlocked[5261] = nil
    local b4 = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b4.vars.GAMBIT_LEADER = owner:getID()
    use(b4, 5261, 1, enemy)
    check(b4.vars.SQUAD_ITEM_USED == 0 and #calls == 1, 'C: ... not unlocked for the squad: not used, even when it carries one')
    -- (2026-12-12, the owner) world level 3: what its bag holds is enough
    clock = clock + 10
    xi.v2.items.levelThree = function() return true end
    local b4b = bot({ job = xi.job.WAR, card = CARD, items = { item(5261) } })
    b4b.vars.GAMBIT_LEADER = owner:getID()
    use(b4b, 5261, 1, enemy)
    check(b4b.vars.SQUAD_ITEM_USED == 1 and #calls == 2, 'C: world level 3: carried, not unlocked: used (its bag decides)')
    xi.v2.items.levelThree = nil
    table.remove(calls)
    clock = clock + 10
    local b5 = bot({ job = xi.job.WHM, card = CARD, items = { item(4151) } })
    b5.vars.GAMBIT_LEADER = owner:getID()
    b5.effects[xi.effect.SILENCE] = true
    use(b5, 4151, 1, b5)
    check(b5.vars.SQUAD_ITEM_USED == 1 and calls[2] and calls[2][4] == nil, 'C: on itself: no target given to BotUseItem')
    BotUseItem, xi.v2.items = realUse, nil

    -- no kit (a server without recruits): as an invited bot
    clock = clock + 10
    xi.recruits = nil
    local b3 = bot({ job = xi.job.WHM, card = CARD })
    b3.vars.GAMBIT_LEADER = owner:getID()
    b3.effects[xi.effect.SILENCE] = true
    use(b3, 4151)
    check(b3.vars.SQUAD_ITEM_USED == 0, 'C: no kit: nothing used')
end

print = realPrint
for _, l in ipairs(logs) do
    if l:find('failed', 1, true) or l:find('error', 1, true) then
        io.write('log: ', l, '\n')
    end
end
io.write(string.format('test_v2_body_gambits: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
