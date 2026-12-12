-----------------------------------
-- FFXI Offline: bot players - pets. Used by bots.lua and bots_hunt.lua (not listed in init.txt).
--
-- A bot on a pet job has its pet out when it fights, in the field (never in town):
--   Dragoon       its wyvern
--   Beastmaster   a jug pet for its level (pets_data.lua); the pet is tended when it is hurt (as Reward does)
--   Summoner      an avatar for its level; it uses a Blood Pact: Rage when it can (the real ability: MP and
--                 the Blood Pact timer apply), and the avatar is released while the bot rests (it costs MP)
--   Puppetmaster  its automaton (the Harlequin head and frame, as the job quest gives)
-- A bot loses its pet when it changes area (it has no game window to carry it over): it calls it again at camp.
-----------------------------------
local Pets = {}

local BST, DRG, SMN, PUP = 9, 14, 15, 18
local RETRY      = 45    -- seconds between two tries to call a pet
local BP_EVERY   = 20    -- seconds between two Blood Pact tries (the server's own timer decides)
local TEND_EVERY = 90    -- seconds between two times a Beastmaster tends its pet
local SUMMON_MPP = 50    -- a Summoner needs this much MP (%) to call its avatar

local okData, data = pcall(require, 'modules/custom/lua/pets_data')
if not okData or type(data) ~= 'table' then
    print('[bots] pets are off: pets_data.lua could not be loaded: ' .. tostring(data))
    data = nil
end

local function now()
    return os.time()
end

local function petOf(bot)
    local ok, pet = pcall(function()
        return bot:getPet()
    end)
    return ok and pet or nil
end

function Pets.hasPetJob(bot)
    local job = bot:getMainJob()
    return job == BST or job == DRG or job == SMN or job == PUP
end

-- A Puppetmaster's automaton: a random frame and head, chosen once per bot and kept ([Bot]Puppet), the way a
-- player settles on a build. Bots unlock the job without doing the quest, so the parts are unlocked here.
local FRAMES = { 'HARLEQUIN', 'VALOREDGE', 'SHARPSHOT', 'STORMWAKER' }
local HEADS  = { 'HARLEQUIN', 'VALOREDGE', 'SHARPSHOT', 'STORMWAKER', 'SOULSOOTHER', 'SPIRITREAVER' }

-- its attachments, by frame (item ids from sql/item_puppet.sql; names in item_basic aren't unique, so ids):
-- what a player of that build would fit first. The game refuses ones the head and frame have no element room for.
local ATTACH = {
    VALOREDGE  = { 8449, 8545, 8451, 8450, 8453, 8546, 8577, 8454, 8641, 8609, 8610, 8643 },            -- tank
    HARLEQUIN  = { 8449, 8450, 8451, 8453, 8513, 8514, 8577, 8641, 8673, 8545, 8546, 8456 },            -- all-round
    SHARPSHOT  = { 8514, 8450, 8451, 8453, 8513, 8577, 8641, 8517, 8673, 8456, 8528, 8519 },            -- ranged
    STORMWAKER = { 8482, 8481, 8485, 8673, 8641, 8609, 8675, 8483, 8497, 8643, 8610, 8486 },            -- magic
}
local attachedKey = {}

-- how many it wants fitted by now: a couple at the start, all twelve by the 70s
local function attachCount(level)
    return math.min(12, 2 + math.floor(level / 7))
end

local function pupLevel(bot)
    return bot:getMainJob() == xi.job.PUP and bot:getMainLvl() or bot:getSubLvl()
end

local function frameOf(bot)
    local build = bot:getCharVar('[Bot]Puppet')
    return FRAMES[math.floor(build / 10)] or 'HARLEQUIN'
end

-- the attachments of its list that it owns, in its order
local function owned(bot, frame)
    local out = {}
    for _, id in ipairs(ATTACH[frame] or ATTACH.HARLEQUIN) do
        if bot:hasAttachment(id) then
            out[#out + 1] = id
        end
    end

    return out
end

-- the launcher's "spells from scrolls" switch also covers attachments: on = a Puppetmaster buys them (buyAttachments,
-- in town); off = it gets the ones for its level by itself, more as it levels
local function mustBuy()
    return xi.bots and xi.bots.scrollsOn and xi.bots.scrollsOn() or false
end

-- fits what it owns (BotSetAttachments, bots.cpp), up to its count for its level; again only when that changes
local function fitAttachments(bot, frame)
    if not BotSetAttachments then
        return
    end

    if not mustBuy() then
        local list, n = ATTACH[frame] or ATTACH.HARLEQUIN, attachCount(pupLevel(bot))
        for i = 1, math.min(n, #list) do
            if not bot:hasAttachment(list[i]) then
                bot:unlockAttachment(list[i])
            end
        end
    end

    local have = owned(bot, frame)
    local key = frame .. ':' .. attachCount(pupLevel(bot)) .. ':' .. #have
    if attachedKey[bot:getID()] == key then
        return
    end

    attachedKey[bot:getID()] = key
    BotSetAttachments(bot:getID(), have, attachCount(pupLevel(bot)))
end

-- (spells from scrolls on) in town now and then: a Summoner goes and fights for an avatar pact it doesn't have yet,
-- the way a player does the avatar fights (about 1 in 4 visits once it is ready; the elementals from 20, Fenrir from
-- 60). Off, it has every avatar for its level. Returns the avatar's name when it won one.
function Pets.avatarFights(bot)
    if not (xi.bots and xi.bots.scrollsOn and xi.bots.scrollsOn()) or bot:getMainJob() ~= SMN or not data or not data.PACT_FIGHTS then
        return nil
    end

    if math.random() > 0.25 or not (xi.magic and type(xi.magic.spell) == 'table') then
        return nil
    end

    for _, fight in ipairs(data.PACT_FIGHTS) do
        local sid = xi.magic.spell[fight[1]]
        if sid and bot:getMainLvl() >= fight[2] and not bot:hasSpell(sid) then
            bot:addSpell(sid, { silentLog = true })
            return fight[1]:sub(1, 1) .. fight[1]:sub(2):lower()
        end
    end

    return nil
end

-- (switch on) in town now and then (with its gear shopping, bots.lua): a Puppetmaster buys the next attachments on its list it
-- doesn't own yet, up to its count for its level, when it can spare the gil (about the shop price; keeps half its
-- gil). They are fitted the next time it calls its automaton. Returns how many it bought.
function Pets.buyAttachments(bot)
    if not mustBuy() or (bot:getMainJob() ~= xi.job.PUP and bot:getSubJob() ~= xi.job.PUP) then
        return 0
    end

    local frame = frameOf(bot)
    local want = attachCount(pupLevel(bot)) - #owned(bot, frame)
    local bought = 0
    for _, id in ipairs(ATTACH[frame] or ATTACH.HARLEQUIN) do
        if bought >= math.min(want, 2) then
            break
        end

        if not bot:hasAttachment(id) then
            local okP, price = pcall(function()
                return GetItemByID(id):getBasePrice()
            end)
            price = (okP and tonumber(price) and price > 0) and price or 1500
            if bot:getGil() < price * 2 then
                break -- (saves up for this one before the next)
            end

            bot:delGil(price)
            bot:unlockAttachment(id)
            bought = bought + 1
        end
    end

    return bought
end

local function automatonReady(bot)
    return pcall(function()
        if bot:getAutomatonName() == '' then
            bot:setPetName(xi.petType.AUTOMATON, xi.petName.MK_IV)
        end

        -- (unified gambits) an animator in the ranged slot: the game refuses a maneuver without one (automaton.lua
        -- onManeuverCheck). The job quest gives a player its Animator; a bot unlocks the job without the quest, so it is given
        -- one, once ([Bot]Animator: a bot that sells it gets no second one), and wears it whenever the slot has no animator
        -- (sub skill 10 / 11; the fishing rod comes off for it)
        local subSkill = bot:getWeaponSubSkillType(xi.slot.RANGED)
        if subSkill ~= 10 and subSkill ~= 11 then
            if
                not bot:hasItem(xi.item.ANIMATOR, xi.inv.INVENTORY) and
                bot:getCharVar('[Bot]Animator') == 0
            then
                bot:setCharVar('[Bot]Animator', 1)
                bot:addItem(xi.item.ANIMATOR)
            end

            if bot:hasItem(xi.item.ANIMATOR, xi.inv.INVENTORY) then
                bot:equipItem(xi.item.ANIMATOR, xi.inv.INVENTORY, xi.slot.RANGED)
            end
        end

        -- (2026-12-10, recruits) an enlisted squad mate's automaton is the squad setup of that mate (frame, head and
        -- attachments: squad_recruit_kit.lua asks squad_puppet.lua), not a bot's own build
        if xi.recruits and xi.recruits.kit and xi.recruits.kit.automaton and xi.recruits.kit.automaton(bot) then
            return
        end

        local build = bot:getCharVar('[Bot]Puppet')
        if build == 0 then
            build = math.random(1, #FRAMES) * 10 + math.random(1, #HEADS)
            bot:setCharVar('[Bot]Puppet', build)
        end

        local frame = FRAMES[math.floor(build / 10)] or 'HARLEQUIN'
        local head = HEADS[build % 10] or 'HARLEQUIN'
        for _, item in ipairs({ frame .. '_FRAME', head .. '_HEAD' }) do
            if xi.item[item] and not bot:hasAttachment(xi.item[item]) then
                bot:unlockAttachment(xi.item[item])
            end
        end

        if bot:getAutomatonFrame() ~= xi.automaton.frame[frame] then
            bot:setAutomatonFrame(xi.automaton.frame[frame])
        end

        if bot:getAutomatonHead() ~= xi.automaton.head[head] then
            bot:setAutomatonHead(xi.automaton.head[head])
        end

        fitAttachments(bot, frame)
    end)
end

-- (Gambits-only plan, unified gambits) which avatar a Summoner bot calls: the one a rule names, else the one the enemy is
-- weakest to, else one for its level: the squad Summoner's own choice (squad_summoner.lua S.allowed, S.bestFor), so a bot
-- and a mate on the same Rule Set call the same avatar. Returns the pet id and the avatar's name, or nil.
-- (spells from scrolls on) has(name): the bot won the pact with that avatar; nil = every avatar its level allows (the same
-- shape as the squad's xi.squad.avatarHas)
local function avatarHas(bot)
    if
        xi.bots and
        xi.bots.scrollsOn and
        xi.bots.scrollsOn() and
        xi.magic and
        type(xi.magic.spell) == 'table'
    then
        return function(name)
            local sid = xi.magic.spell[name]
            return sid ~= nil and bot:hasSpell(sid)
        end
    end

    return nil
end

-- (Squadmates V2, 2026-12-11, "Gambits on bot bodies" A) the Summoner section of Gambits for a Summoner bot: what its player
-- chose for it in that section (squad_summoner.lua, char vars on the player under the bot's settings id, which is the card's
-- id for a squad mate's body: SQUAD_AVATAR_<id>, SQUAD_SMN_<id>). Read here, so a body plays its card's Summoner section:
--   avatar        0 Auto (the enemy's weakness), 1-8 that avatar, 9 keep the one out, 10 None (one only for a pact)
--   normal attacks off: the avatar is not sent at the enemy (its Blood Pacts still go)
--   between pulls  1 release, 2 release when its MP is under half, 0 keep it out
-- A Rule Set's Blood Pact rule may borrow another avatar (as for a mate: the rule is the permission); a fixed avatar comes
-- back afterwards. A bot nobody chose anything for reads the defaults (Auto, attacks on, keep it), as it played before.
-- Returns { S = squad_summoner, choice = n, settings = t } or nil (not a Summoner, no player leading it).
function Pets.smnPrefs(bot)
    if bot:getMainJob() ~= SMN then
        return nil
    end

    local okS, S = pcall(require, 'modules/custom/lua/squad_summoner')
    if not okS or type(S) ~= 'table' or type(S.getSettings) ~= 'function' then
        return nil
    end

    local leaderId = bot:getLocalVar('GAMBIT_LEADER')
    if leaderId == 0 or leaderId == bot:getID() or (type(BotIsBot) == 'function' and BotIsBot(leaderId)) then
        return nil
    end

    local leader = type(GetPlayerByID) == 'function' and GetPlayerByID(leaderId) or nil
    if leader == nil then
        return nil
    end

    local id = bot:getID()
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.settingsId) == 'function' then
        id = v2.member.settingsId(bot, leader)
    end

    return { S = S, choice = tonumber(leader:getCharVar(S.choiceVar(id))) or 0, settings = S.getSettings(leader, id) }
end

-- the avatar out now (its name: 'GARUDA'), or nil
local function avatarOut(bot)
    local pet = petOf(bot)
    if pet == nil then
        return nil
    end

    local ok, name = pcall(function()
        return string.upper(pet:getName())
    end)

    return ok and name or nil
end

-- (A, D) a Summoner bot sends its avatar away and calls name instead (or calls it when none is out): only an avatar its
-- level allows (with "Spells from scrolls" on, one it has the pact of), paying the summon's MP, and at most one switch per
-- squad_summoner.lua S.SWAP_SECONDS (two pact rules for two avatars must not swap back and forth). force: not held by the
-- switch time (the first call of a fight). Returns true when name is out now.
function Pets.swapTo(bot, name, force)
    local okS, S = pcall(require, 'modules/custom/lua/squad_summoner')
    if not okS or type(S) ~= 'table' or name == nil then
        return false
    end

    if avatarOut(bot) == name then
        return true
    end

    local t = now()
    if (not force and t < bot:getLocalVar('BOT_PACT_SWAP_AT')) or not S.allowed(name, bot:getMainLvl(), avatarHas(bot)) or not xi.petId[name] then
        return false
    end

    local cost = S.summonCost(name)
    if bot:getMP() < cost then
        return false
    end

    bot:setLocalVar('BOT_PACT_SWAP_AT', t + (S.SWAP_SECONDS or 45))
    local ok = pcall(function()
        if petOf(bot) then
            bot:despawnPet()
        end

        bot:spawnPet(xi.petId[name])
    end)

    if ok and petOf(bot) then
        bot:delMP(cost)
        return true
    end

    return false
end

local function avatarFor(bot, which, target)
    local lvl, has = bot:getMainLvl(), avatarHas(bot)
    local okS, S = pcall(require, 'modules/custom/lua/squad_summoner')
    if okS and type(S) == 'table' and type(S.allowed) == 'function' then
        if which ~= nil then
            if not S.allowed(which, lvl, has) then
                return nil
            end

            return xi.petId[which], which
        end

        -- (A) the avatar chosen in its Summoner section
        local prefs = Pets.smnPrefs(bot)
        local fixed = prefs and S.AVATARS[prefs.choice] or nil
        if fixed ~= nil and S.allowed(fixed, lvl, has) then
            return xi.petId[fixed], fixed
        end

        local best = (target ~= nil and target:isAlive()) and S.bestFor(target, lvl, has) or nil
        if best ~= nil and xi.petId[best] ~= nil then
            return xi.petId[best], best
        end
    end

    local petId = data.avatarFor(lvl, has)
    return petId, data.avatarName(petId)
end

-- calls its pet now (which: the jug pet or avatar a rule names; target: the enemy, for a Summoner's choice). A Summoner pays
-- the summon's MP, as a squad Summoner does (squad_summoner.lua S.summon). Returns true when the pet came out; false and a
-- wait in seconds when it could not (nil: try again soon).
-- byRule: a Rule Set's Call (2026-12-09 test: a Titan rule waited minutes for MP) - as for a squad Summoner, only the
-- summon's own MP is needed then; the bot's own choice to call keeps SUMMON_MPP in reserve
local function callPet(bot, which, target, byRule)
    local job, lvl = bot:getMainJob(), bot:getMainLvl()
    local petId, cost
    if job == DRG then
        petId = xi.petId and xi.petId.WYVERN
    elseif job == BST then
        -- (a named jug pet that needs a higher level: no pet, as for a mate)
        petId = data.jugFor(lvl)
        if which ~= nil then
            petId = data.jugByName(which, lvl)
        end
    elseif job == SMN then
        if bot:getMaxMP() == 0 or (not byRule and bot:getMPP() < SUMMON_MPP) then
            return false
        end

        local name
        petId, name = avatarFor(bot, which, target)
        local okC, mp = pcall(function()
            return GetSpell(xi.magic.spell[name]):getMPCost()
        end)

        cost = okC and tonumber(mp) or 0
        if bot:getMP() < cost then
            return false
        end
    elseif job == PUP then
        if not automatonReady(bot) then
            return false, 3600
        end

        petId = xi.petId and xi.petId.AUTOMATON
    end

    if not petId then
        return false
    end

    local ok, err = pcall(function()
        bot:spawnPet(petId)
    end)
    if not ok then
        print(string.format('[bots] %s could not call its pet (%s): %s', bot:getName(), tostring(petId), tostring(err)))
        return false, 3600
    end

    if cost ~= nil and cost > 0 then
        bot:delMP(cost)
    end

    return petOf(bot) ~= nil
end

-- (Gambits-only plan: pet behaviour wholly in Gambits) true while the engine runs this bot with a Rule Set that decides its
-- pet, as squad.lua decides for a mate: a Beastmaster, Dragoon or Puppetmaster with any set (SQUAD_PET_BYRULES, also when
-- the set holds no pet command: then it has no pet), a Summoner whose set holds pet commands (squad_summoner.lua
-- petByRules). Then this file calls, sends and tends nothing by itself; the rules do it through Pets.command.
function Pets.byRules(bot)
    if not bot:getGambitsEnabled() or bot:getLocalVar('SQUAD_HAS_SET') ~= 1 then
        return false
    end

    if bot:getMainJob() == SMN then
        return bot:getLocalVar('SQUAD_PET_RULES') > 0
    end

    return bot:getLocalVar('SQUAD_PET_BYRULES') == 1
end

-- calls its pet when it has none (st: the table the fight keeps its timers in)
function Pets.ensure(bot, st, target)
    if not data or not Pets.hasPetJob(bot) or bot:isDead() or petOf(bot) then
        return
    end

    local t = now()
    if t < (st.petNext or 0) then
        return
    end

    -- (A) avatar None in its Summoner section: no avatar of its own (one comes only for a Blood Pact rule)
    local prefs = Pets.smnPrefs(bot)
    if prefs ~= nil and prefs.choice == prefs.S.NONE then
        return
    end

    st.petNext = t + RETRY
    st.petTarget = nil
    local _, wait = callPet(bot, nil, target)
    if wait ~= nil then
        st.petNext = t + wait
    end
end

-- the next maneuver a Puppetmaster bot wants: the one a rule names (1-8, squad_puppet.lua PU.ELEMENTS), else the next one
-- missing from the squad preset of its frame (PU.PRESETS: a Valoredge bot keeps Fire, Thunder, Wind up as a melee mate does)
local function nextManeuver(bot, puppet, element)
    if element ~= nil then
        return element
    end

    local frame = string.lower(frameOf(bot))
    for _, key in ipairs(puppet.PRESET_ORDER) do
        local preset = puppet.PRESETS[key]
        if preset.frame == frame then
            local wanted, have = {}, {}
            for i, name in ipairs(preset.maneuvers) do
                for e, element2 in ipairs(puppet.ELEMENTS) do
                    if element2 == name then
                        wanted[i] = e
                    end
                end
            end

            for e, name in ipairs(puppet.ELEMENTS) do
                have[e] = bot:countEffect(xi.effect[string.format('%s_MANEUVER', string.upper(name))])
            end

            return puppet.nextManeuver(wanted, have)
        end
    end

    return nil
end

Pets.REWARD_LEVEL = 12

-- the best Pet Food for its level in its main bag: item id, or nil
local function petFoodFor(bot)
    local foods = xi.job_utils and xi.job_utils.beastmaster and xi.job_utils.beastmaster.petFoodData
    if type(foods) ~= 'table' then
        return nil
    end

    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)

    local best, lvl = nil, bot:getMainLvl()
    for _, item in ipairs((ok and items) or {}) do
        local okI, id = pcall(function()
            return item:getID()
        end)

        -- getReqLvl is for gear only: on a crystal or food it reads past the item and crashes the map server (pcall
        -- cannot catch that). Pet Food is gear, so its level is asked only once the ID says it is Pet Food.
        if okI and foods[id] ~= nil then
            local okL, req = pcall(function()
                return item:getReqLvl()
            end)

            if okL and (tonumber(req) or 0) <= lvl and (best == nil or id > best) then
                best = id
            end
        end
    end

    return best
end

-- (2026-12-11, Gambits on bot bodies E) a Beastmaster bot's Reward is the real ability now, as a player's: Pet Food in the
-- ammo slot (the best for its level from its bag is put there when none is), its recast, its own healing (MND, Reward gear).
-- Before, the pet got 30 % of its HP for nothing. No Pet Food: no Reward (the rule waits; trade it Pet Food).
-- Returns done, and when not done why: 'recast' (Reward is recharging), or nil (it cannot use Reward at all).
function Pets.reward(bot)
    if bot:getMainLvl() < Pets.REWARD_LEVEL or type(BotAbility) ~= 'function' or not xi.jobAbility or not xi.jobAbility.REWARD then
        return false
    end

    local okR, onRecast = pcall(function()
        return bot:hasRecast(xi.recast.ABILITY, GetAbility(xi.jobAbility.REWARD):getRecastID())
    end)
    if not okR then
        return false
    end

    if onRecast then
        return false, 'recast'
    end

    local foods = xi.job_utils and xi.job_utils.beastmaster and xi.job_utils.beastmaster.petFoodData or {}
    local okA, inAmmo = pcall(function()
        return bot:getEquipID(xi.slot.AMMO)
    end)

    if not (okA and foods[inAmmo] ~= nil) then
        local food = petFoodFor(bot)
        if food == nil then
            return false
        end

        local okE = pcall(function()
            bot:equipItem(food, xi.inv.INVENTORY, xi.slot.AMMO)
        end)
        if not okE then
            return false
        end
    end

    -- (on itself: the ability's script feeds the pet)
    return BotAbility(bot:getID(), xi.jobAbility.REWARD, bot) == true
end

-- (review of #88) a Beastmaster bot tends its pet: the real Reward when it carries Pet Food and has the level; else the
-- tending it had before (30 % of the pet's HP), since no bot buys Pet Food yet and a trust's tending is free. Without this
-- every Beastmaster bot (hunting alone, in your party, a mate-body) stopped healing its pet.
-- The free tending keeps Reward's pace: never while Reward is recharging, and at most once per TEND_EVERY (90 s, Reward's
-- recast) by itself, so a Reward rule that fires often does not heal the pet faster than Reward could.
function Pets.tend(bot, pet)
    local done, why = Pets.reward(bot)
    if done then
        return true
    end

    local t = now()
    if why == 'recast' or t < bot:getLocalVar('BOT_PET_TEND_AT') then
        return false
    end

    local ok = pcall(function()
        pet:addHP(math.floor(pet:getMaxHP() * 0.3))
    end)
    if ok then
        bot:setLocalVar('BOT_PET_TEND_AT', t + TEND_EVERY)
    end

    return ok
end

-- (Gambits-only plan, unified gambits) a pet command rule of the bot's Rule Set (squad_pet_rule.lua for a squad mate): the
-- engine asks through SQUAD_PET_REQUEST (gambits_member.lua). The same commands as a mate's, carried out the way this file
-- handles a bot's pet. command: the engine's number (squad_pet_rule.lua P.split). Returns true when something was done.
function Pets.command(bot, command)
    if not data or not Pets.hasPetJob(bot) or bot:isDead() then
        return false
    end

    local petRule = require('modules/custom/lua/squad_pet_rule')
    local commands = petRule.COMMANDS
    local which
    command, which = petRule.split(command)
    local job, pet = bot:getMainJob(), petOf(bot)
    local target = bot:getTarget()
    if target ~= nil and not target:isAlive() then
        target = nil
    end

    if command == commands.CALL then
        return pet == nil and callPet(bot, which, target, true) == true
    elseif command == commands.FIGHT then
        if pet == nil or target == nil then
            return false
        end

        local petTarget = pet:getTarget()
        if petTarget ~= nil and petTarget:getID() == target:getID() then
            return false
        end

        bot:petAttack(target)
        return true
    elseif command == commands.HEEL then
        if pet == nil or pet:getTarget() == nil then
            return false
        end

        bot:petRetreat()
        return true
    elseif command == commands.RELEASE then
        if pet == nil then
            return false
        end

        bot:despawnPet()
        return true
    elseif command == commands.REWARD then
        if job ~= BST or pet == nil or pet:getHPP() == 0 or pet:getHPP() >= 100 then
            return false
        end

        return Pets.tend(bot, pet)
    end

    if job ~= PUP or pet == nil then
        return false
    end

    -- Repair and the maneuvers: as for a squad Puppetmaster (squad_puppet.lua: Repair at level 15 restores PU.REPAIR_PART of
    -- the automaton's HP; a maneuver is the real ability, not while Overloaded or with a high overload chance)
    local puppet = rawget(_G, 'SQUAD_PUPPET')
    if type(puppet) ~= 'table' then
        return false
    end

    if command == commands.REPAIR then
        if
            bot:getMainLvl() < puppet.REPAIR_LEVEL or
            pet:getHPP() == 0 or
            pet:getHPP() >= 100
        then
            return false
        end

        pet:addHP(math.floor(pet:getMaxHP() * puppet.REPAIR_PART))
        return true
    elseif command == commands.MANEUVER then
        local e = nextManeuver(bot, puppet, which)
        if
            e == nil or
            bot:hasStatusEffect(xi.effect.OVERLOAD) or
            bot:getOverloadChance(e - 1) > puppet.OVERLOAD_CAP
        then
            return false
        end

        local abilityId = puppet.maneuverAbility(e)
        if bot:hasRecast(xi.recast.ABILITY, GetAbility(abilityId):getRecastID()) then
            return false
        end

        return BotAbility(bot:getID(), abilityId, bot) == true
    end

    return false
end

-- one fighting turn: the pet is out, it goes for the target, and the job's own pet actions
function Pets.fight(bot, st, target)
    if not data or not Pets.hasPetJob(bot) or not target then
        return
    end

    -- (Gambits-only plan) its Rule Set decides the pet (Pets.byRules): nothing of its own here. With a set the built-in Rage
    -- choice is gone too, as for a mate (squad.lua SQUAD_HAS_SET): the set's Blood Pact rules decide the pacts.
    if Pets.byRules(bot) then
        return
    end

    Pets.ensure(bot, st, target)
    local pet = petOf(bot)
    if not pet then
        return
    end

    local t = now()
    local tid = target:getID()
    -- (A) its Summoner section: the chosen avatar back after a borrowed pact, Auto's weakness switch, None's release
    local prefs = Pets.smnPrefs(bot)
    if prefs ~= nil then
        st.smnFightAt = t
        if Pets.smnSettle(bot, st, prefs, target) then
            return
        end

        pet = petOf(bot)
        if not pet then
            return
        end
    end

    -- (sent again every 10 s: a pet that was only just called may miss the first order)
    -- (A) not with normal attacks turned off in its Summoner section: only its Blood Pacts reach the enemy
    if prefs ~= nil and not prefs.settings.engage then
        st.petTarget = tid
    elseif st.petTarget ~= tid or t >= (st.petOrderAt or 0) then
        st.petTarget, st.petOrderAt = tid, t + 10
        pcall(function()
            bot:petAttack(target)
        end)
    end

    local job = bot:getMainJob()
    -- (2026-12-06) a Rule Set with Blood Pact rules decides the pacts (the engine asks through gambits_member.lua): one
    -- controller for the avatar, so no Rage pact of its own then
    local hasSet = bot:getGambitsEnabled() and bot:getLocalVar('SQUAD_HAS_SET') == 1
    if
        job == SMN and
        not hasSet and
        bot:getLocalVar('SQUAD_PACT_RULES') == 0 and
        t >= (st.bpNext or 0)
    then
        st.bpNext = t + BP_EVERY
        local okId, pid = pcall(function()
            return pet:getPetID()
        end)
        local pact = okId and data.rageFor(pid, bot:getMainLvl()) or nil
        if pact and BotAbility then
            BotAbility(bot:getID(), pact, target)
        end
    elseif job == BST and t >= (st.tendNext or 0) then
        local okHp, hpp = pcall(function()
            return pet:getHPP()
        end)
        if okHp and hpp and hpp > 0 and hpp < 50 then
            st.tendNext = t + TEND_EVERY
            pcall(Pets.tend, bot, pet)
        end
    end
end

-- (A) the Summoner section's avatar choice, once a borrowed pact is over (PACT_GRACE seconds after the bot's last Blood Pact):
-- avatar None sends the avatar home; a fixed avatar (1-8) comes back; Auto switches to the avatar a new enemy is clearly weak
-- to (as squad_summoner.lua's plan for a mate). target: the enemy, or nil between fights. Returns true when it did something.
Pets.PACT_GRACE = 8

function Pets.smnSettle(bot, st, prefs, target)
    local S, current = prefs.S, avatarOut(bot)
    if current == nil or now() - bot:getLocalVar('BOT_PACT_AT') < Pets.PACT_GRACE then
        return false
    end

    if prefs.choice == S.NONE then
        bot:despawnPet()
        return true
    end

    local fixed = S.AVATARS[prefs.choice]
    if fixed ~= nil then
        return fixed ~= current and Pets.swapTo(bot, fixed)
    end

    if prefs.choice == 0 and target ~= nil and st.smnTarget ~= target:getID() then
        st.smnTarget = target:getID()
        local best = S.bestFor(target, bot:getMainLvl(), avatarHas(bot))
        if best ~= nil and best ~= current then
            return Pets.swapTo(bot, best)
        end
    end

    return false
end

-- (A) every think out of a fight while it plays with its player (bots.lua): the Summoner section's "between pulls" (release, or
-- release when its MP is under half, a few seconds after the fight) and its avatar choice (smnSettle)
function Pets.idle(bot, st)
    if bot:getMainJob() ~= SMN or petOf(bot) == nil or Pets.byRules(bot) then
        return
    end

    local prefs = Pets.smnPrefs(bot)
    if prefs == nil or now() - (st.smnFightAt or 0) < prefs.S.IDLE_RELEASE then
        return
    end

    local between = prefs.settings.between
    local low = bot:getMaxMP() > 0 and bot:getMP() * 2 < bot:getMaxMP()
    if (between == 1 or (between == 2 and low)) and now() - bot:getLocalVar('BOT_PACT_AT') >= Pets.PACT_GRACE then
        bot:despawnPet()
        st.petNext, st.petTarget = 0, nil
        return
    end

    Pets.smnSettle(bot, st, prefs, nil)
end

-- resting: an avatar costs MP every tick, so a Summoner lets it go
-- (2026-12-11, as squad_summoner.lua S.campRestMpLow does for a trust since v0.4.22, Discord Jaymz D10) a Summoner bot
-- with an avatar out pays its upkeep every tick, so its MP is never full: it does not sit down for MP (with you, at camp
-- or when idle) while its MP is above the line of its "Between pulls" choice. Keep it out (or pets by rules) 25 %,
-- Release when MP < 50% 50 %, Release it: any missing MP (as before). A bot nobody set anything for has Keep (0): 25 %.
-- true = it stays up and keeps the avatar
function Pets.keepsAvatarUp(bot)
    if bot:getMainJob() ~= SMN or avatarOut(bot) == nil then
        return false
    end

    local prefs = Pets.smnPrefs(bot)
    local maxMp = bot:getMaxMP()
    if prefs == nil or maxMp <= 0 then
        return false
    end

    local S = prefs.S
    local between = tonumber(type(prefs.settings) == 'table' and prefs.settings.between) or 0
    local byRules = bot:getLocalVar('SQUAD_PET_RULES') > 0
    if between == 1 and not byRules then
        return false
    end

    local line = (between == 2 and not byRules) and (S.CAMP_REST_LOW_MPP or 50) or (S.CAMP_REST_KEEP_MPP or 25)
    return bot:getMP() * 100 >= maxMp * line
end

function Pets.rest(bot, st)
    if bot:getMainJob() == SMN and petOf(bot) then
        pcall(function()
            bot:despawnPet()
        end)
        st.petNext, st.petTarget = 0, nil
    end
end

return Pets
