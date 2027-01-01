-----------------------------------
-- Creates a temporary squad body. Run only on an isolated, disposable database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('V2 support and pet commands', function()
    local id, leader, slot, card
    after_each(function()
        if id then
            local bot = GetPlayerByID(id)
            if bot and bot:getBattlefield() then
                bot:leaveBattlefield(xi.battlefield.leaveCode.EXIT)
            end

            if leader:getBattlefield() then
                leader:leaveBattlefield(xi.battlefield.leaveCode.EXIT)
            end

            xi.recruits.dismiss(leader, tostring(id), true, 'player')
            BotLogout(id)
            xi.test.world:tick()
            xi.test.world:skipTime(11)
            xi.test.world:tick()
        end

        if card and leader then
            for _, row in ipairs(GetSquad(leader:getID())) do
                if row.id == card and row.slot == slot then
                    DeleteSquadMate(leader:getID(), slot)
                    break
                end
            end
        end

        xi.recruits.forgetState()
        id, leader, slot, card = nil, nil, nil, nil
    end)

    local function recruit(job, level, ownerJob, zone)
        zone = zone or xi.zone.WEST_RONFAURE
        leader = xi.test.world:spawnPlayer({ zone = zone, job = ownerJob or xi.job.WAR, level = level })
        if zone == xi.zone.QUBIA_ARENA then
            leader.entities:moveTo('BC_Entrance')
        end

        local owner = leader:getID()
        assert(owner >= 20000000 and owner < 21000000, 'expected a test character')
        local cards = GetSquad(owner)
        slot = (#cards > 0 and cards[#cards].slot or 0) + 1
        local name = 'Deltatest' .. string.char(97 + owner % 26, 97 + slot % 26)
        card = SaveSquadMate(owner, slot, { name = name, race = xi.race.HUME_M, mjob = job })
        assert(card and card > 0)
        SetSquadJob(card, job, level, 0)
        local e = { owner = owner, mate = card, name = name, mn = name, on = leader:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = level }
        local p = leader:getPos()
        id = BotCreateSquad(name, xi.race.HUME_M, 0, job, xi.nation.SANDORIA, zone, p.x + 1, p.y, p.z, e)
        assert(id and id > 0)
        xi.recruits.forgetState()
        assert(BotLogin(id))
        local bot = assert(GetPlayerByID(id))
        local state = assert(xi.bots.state(id))
        state.token, state.thoughtAt = nil, nil
        bot:unlockJob(job)
        if bot:getMainJob() ~= job then
            bot:changeJob(job)
        end

        bot:setLevel(level)
        bot:updateHealth()
        assert(BotJoinParty(id, owner), 'recruit did not join its owner')
        xi.test.world:skipTime(5)
        assert(bot:getMainJob() == job and bot:getMainLvl() == level, 'incorrect level')
        if bot:getGambitsEnabled() then
            bot:removeAllGambits()
        end

        bot:setUnkillable(true)
        leader:setUnkillable(true)
        return bot
    end

    local function advance(n)
        for _ = 1, n do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    -- 17186842 through 17186851 are rabbits. The next IDs are worms that
    -- can be underground when a weapon skill is attempted.
    local rabbit = 17186841
    local function engage(bot)
        rabbit = rabbit + 1
        assert(rabbit <= 17186851, 'the test needs another target above ground')
        local mob = leader.entities:moveTo(rabbit)
        mob:respawn()
        advance(5)
        mob:setUnkillable(true)
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setAutoAttackEnabled(false)
        advance(4)
        mob:setMaxHP(8000)
        mob:setHP(8000)
        leader:setPos(mob:getXPos() + 2, mob:getYPos(), mob:getZPos())
        bot:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        leader:lookAt(mob:getPos())
        bot:lookAt(mob:getPos())
        mob:updateClaim(leader)
        mob:updateEnmity(leader)
        leader:engage(mob:getTargID())
        bot:engage(mob:getTargID())
        advance(2)
        assert(leader:isEngaged() and bot:isEngaged(), 'engage failed')
        return mob
    end

    for _, inCombat in ipairs({ true, false }) do
        it('WHM44 heals an injured owner with an eligible Cure, in combat = ' .. tostring(inCombat), function()
            local bot = recruit(xi.job.WHM, 44)
            local smart = require('modules/custom/lua/squad_smart')
            local spells = xi.magic.spell
            if inCombat then
                engage(bot)
            end

            for _, s in ipairs({ spells.CURE, spells.CURE_II, spells.CURE_III, spells.CURE_VI }) do
                if not bot:hasSpell(s) then
                    bot:addSpell(s)
                end
            end

            for _, s in ipairs({ spells.CURE_IV, spells.CURE_V }) do
                if bot:hasSpell(s) then
                    bot:delSpell(s)
                end
            end

            leader:addMod(xi.mod.HP, 3000)
            leader:updateHealth()
            leader:setHP(90)
            bot:setMP(bot:getMaxMP())
            local chosen
            bot:addListener('MAGIC_USE', 'CHECK_CURE', function(_, target, spell)
                if target:getID() == leader:getID() then
                    chosen = chosen or spell:getID()
                end
            end)
            bot:setGambitsEnabled(true)
            bot:removeAllGambits()
            bot:setLocalVar('SQUAD_REST_RULES', 1)
            local arg = smart.arg(smart.KIND.CUREFIT)
            assert(smart.spell(bot, leader, arg, 1) == spells.CURE_III, 'picker did not select III')
            bot:addGambit(ai.t.PARTY_LOWEST_HPP, { ai.c.HPP_LT, 75 }, { ai.r.MA, ai.s.SQUAD_PICK, arg })
            advance(11)
            local r = bot:getGambitReports()[1] or {}
            assert(chosen == spells.CURE_III and leader:getHP() > 90, string.format('first %s, reason %s, HP %d, MP %d',
                tostring(chosen), tostring(r.reason), leader:getHP(), bot:getMP()))
            bot:removeListener('CHECK_CURE')
        end)
    end

    local function jugRule(bot)
        bot:setGambitsEnabled(true)
        bot:removeAllGambits()
        bot:setLocalVar('SQUAD_REST_RULES', 1)
        bot:setLocalVar('SQUAD_PET_RULES', 1)
        local listeners = require('modules/custom/lua/gambits_member').BOT_LISTENERS
        bot:addListener('SQUAD_PET_REQUEST', 'TEST_PET_V2', listeners.SQUAD_PET_REQUEST)
        bot:addGambit(ai.t.SELF, { { ai.c.NOT_HAS_PET, 0 }, { ai.c.ALSO_OUT_OF_COMBAT, 0 } },
            { ai.r.PET, ai.s.SPECIFIC, ai.pet.CALL })
    end

    it('BST40 calls a jug through a pet rule before engaging and keeps it', function()
        local bot = recruit(xi.job.BST, 40)
        assert(not bot:isEngaged() and not bot:getPet(), 'expected idle Beastmaster')
        jugRule(bot)
        advance(12)
        local report = bot:getGambitReports()[1] or {}
        local pet = assert(bot:getPet(), 'no jug before combat, reason ' .. tostring(report.reason))
        local first = pet:getID()
        advance(6)
        assert(not bot:isEngaged() and bot:getPet() and bot:getPet():getID() == first, 'jug changed')
    end)

    for _, existing in ipairs({ false, true }) do
        it(string.format('Undying Promise caps BST75 at 40 and permits a jug before combat, existing = %s', existing), function()
            local zone = xi.zone.QUBIA_ARENA
            local bot  = recruit(xi.job.BST, 75, xi.job.WAR, zone)
            local state = assert(xi.bots.state(id))
            if existing then
                bot:spawnPet(xi.petId.HARE_FAMILIAR)
                advance(2)
                assert(bot:hasJugPet(), 'the entry control needs an existing jug')
            end

            -- Install the stock rules through the same proxy used for edited sets.
            -- The pet listener and the out-of-combat condition must survive entry.
            local member = require('modules/custom/lua/gambits_member')
            bot:setGambitsEnabled(true)
            assert(member.install(bot, leader), 'rules not installed')
            assert(bot:getLocalVar('SQUAD_PET_RULES') == 3, 'stock pet rules missing')
            assert(existing or not bot:getPet(), 'unexpected jug before entry')
            leader:addItem(xi.item.STAR_ORB)
            leader.bcnm:enter('BC_Entrance', xi.battlefield.id.UNDYING_PROMISE, { xi.item.STAR_ORB })
            local field = assert(leader:getBattlefield())
            local mob = assert(GetMobByID(zones[zone].mob.GHUL_I_BEABAN + (field:getArea() - 1) * 3))
            -- The test client does not send the cutscene exit position.
            leader:setPos(mob:getXPos(), mob:getYPos(), mob:getZPos() - 22, 0)
            assert(not xi.v2.arena.tick(bot, state, leader), 'the member waited outside')
            assert(field:getPlayerCount() == 2 and bot:getBattlefield(), 'the party did not enter together')
            assert(bot:getMainLvl() == 40 and leader:getMainLvl() == 40, 'missing level cap')
            assert(existing or not bot:getPet(), 'expected a fresh call inside the arena')
            advance(12)
            local report = bot:getGambitReports()[1] or {}
            local pet = assert(bot:getPet(), string.format('no jug after entry, reason %s', report.reason))
            local room = assert(pet:getBattlefield(), 'jug outside the battlefield')
            assert(room:getID() == field:getID() and room:getArea() == field:getArea(), 'wrong room')
            assert(pet:isJugPet() and pet:isAlive() and pet:getMaster():getID() == id, 'wrong pet')
            assert(pet:checkDistance(bot) <= xi.v2.arena.BESIDE, 'jug left at the entrance')
            assert(not bot:isEngaged() and not leader:isEngaged(), 'party already fighting')
            local first = pet:getID()
            advance(6)
            assert(bot:getPet() and bot:getPet():getID() == first, 'rule replaced the active jug')
        end)
    end

    it('BST calls a jug, sends the pet after the current target and heals it with Reward', function()
        local bot = recruit(xi.job.BST, 75)
        local pets = require('modules/custom/lua/bots_pets')
        local cmd = require('modules/custom/lua/squad_pet_rule').COMMANDS
        local target = engage(bot)
        assert(pets.command(bot, cmd.CALL), 'call rejected')
        advance(6)
        local pet = assert(bot:getPet(), 'no jug pet')
        assert(pet:isAlive())
        if not pet:getTarget() then
            assert(pets.command(bot, cmd.FIGHT), 'fight rejected')
        end

        advance(5)
        assert(pet:getTarget() and pet:getTarget():getID() == target:getID(), 'wrong target')
        pet:setHP(math.floor(pet:getMaxHP() / 4))
        local before = pet:getHP()
        local food = xi.item.PET_FOOD_ALPHA_BISCUIT
        bot:addItem(food, 2)
        bot:equipItem(food, nil, xi.slot.AMMO)
        assert(bot:getEquipID(xi.slot.AMMO) == food)
        assert(pets.command(bot, cmd.REWARD), 'reward rejected')
        advance(6)
        assert(pet:getHP() > before, 'pet not healed')
    end)

    it('PUP calls the automaton and sends it after the current target', function()
        local bot = recruit(xi.job.PUP, 75)
        local pets = require('modules/custom/lua/bots_pets')
        local cmd = require('modules/custom/lua/squad_pet_rule').COMMANDS
        local target = engage(bot)
        assert(pets.command(bot, cmd.CALL), 'activate rejected')
        advance(6)
        local pet = assert(bot:getPet(), 'no automaton')
        assert(pet:isAutomaton() and pet:isAlive())
        if not pet:getTarget() then
            assert(pets.command(bot, cmd.FIGHT), 'deploy rejected')
        end

        advance(5)
        assert(pet:getTarget() and pet:getTarget():getID() == target:getID(), 'wrong target')
    end)

    for _, preference in ipairs({ 'empty', 'other skills', 'Leaden Salute' }) do
        it('uses learned Leaden Salute when preferences are ' .. preference, function()
            local bot = recruit(xi.job.COR, 75)
            local ws = xi.weaponskill
            bot:setSkillLevel(xi.skill.DAGGER, 1000)
            bot:setSkillLevel(xi.skill.MARKSMANSHIP, 2000)
            for _, pair in ipairs({ { xi.slot.MAIN, xi.item.BRONZE_KNIFE }, { xi.slot.RANGED, xi.item.TRUMP_GUN }, { xi.slot.AMMO, xi.item.BULLET, 12 } }) do
                bot:addItem(pair[2], pair[3] or 1)
                bot:equipItem(pair[2], nil, pair[1])
                assert(bot:getEquipID(pair[1]) == pair[2], 'equipment missing')
            end

            bot:addLearnedWeaponskill(xi.wsUnlock.LEADEN_SALUTE)
            engage(bot)
            bot:setGambitsEnabled(true)
            bot:removeAllGambits()
            local prefs = {}
            if preference == 'Leaden Salute' then
                prefs = { ws.LEADEN_SALUTE }
            elseif preference == 'other skills' then
                prefs = { ws.HOT_SHOT, ws.SPLIT_SHOT, ws.SNIPER_SHOT, ws.SLUG_SHOT, ws.WASP_STING, ws.GUST_SLASH }
            end
            assert(SquadPreferWeaponSkills(bot, prefs) == #prefs, 'could not set preferences')
            local used
            bot:addListener('WEAPONSKILL_USE', 'NAMED_V2_COR', function(_, _, action)
                used = used or action:getID()
            end)
            bot:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1000 }, { ai.r.WS, ai.s.SPECIFIC, ws.LEADEN_SALUTE })
            bot:setTP(3000)
            advance(9)
            assert(used == ws.LEADEN_SALUTE, 'first weapon skill was ' .. tostring(used))
            bot:removeListener('NAMED_V2_COR')
        end)
    end

    it('opens with Gekko for a thief with Evisceration at level 73', function()
        local bot = recruit(xi.job.SAM, 73, xi.job.THF)
        local ws = xi.weaponskill
        leader:setSkillLevel(xi.skill.DAGGER, 2500)
        leader:addLearnedWeaponskill(xi.wsUnlock.EVISCERATION)
        bot:setSkillLevel(xi.skill.GREAT_KATANA, 2500)
        for member, weapon in pairs({ [leader] = xi.item.BRONZE_KNIFE, [bot] = xi.item.UCHIGATANA }) do
            member:addItem(weapon)
            member:equipItem(weapon, nil, xi.slot.MAIN)
            assert(member:getEquipID(xi.slot.MAIN) == weapon)
        end

        engage(bot)
        stub('xi.weaponskills.getHitRate', 1)
        for _, member in ipairs({ leader, bot }) do
            member:setGambitsEnabled(true)
            member:removeAllGambits()
        end

        assert(SquadPreferWeaponSkills(leader, { ws.EVISCERATION }) == 1)
        assert(SquadPreferWeaponSkills(bot, { ws.TACHI_GEKKO }) == 1)
        local used = {}
        for _, member in ipairs({ leader, bot }) do
            member:addListener('WEAPONSKILL_USE', 'TEST_EVISC', function(_, _, action)
                used[#used + 1] = action:getID()
            end)
        end

        local enemy = ai.subject.ENEMY * ai.SUBJECT_STEP
        leader:addGambit(ai.t.SELF, { ai.c.SC_AVAILABLE + enemy, 0 }, { ai.r.WS, ai.s.SPECIFIC, ws.EVISCERATION })
        bot:addGambit(ai.t.SELF, { { ai.c.TP_GTE, 1000 }, { ai.c.NOT_SC_AVAILABLE + enemy, 0 }, { ai.c.SC_PARTNER_READY, 0 } },
            { ai.r.WS, ai.s.SPECIFIC, ws.TACHI_GEKKO })
        bot:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1500 }, { ai.r.WS, ai.s.SPECIFIC, ws.TACHI_GEKKO })
        bot:setTP(1200)
        leader:setTP(3000)
        advance(12)
        assert(used[1] == ws.TACHI_GEKKO and used[2] == ws.EVISCERATION, 'observed WS ' .. table.concat(used, ','))
        bot:removeListener('TEST_EVISC')
        leader:removeListener('TEST_EVISC')
    end)

    it('uses named Kaiten with Amanomurakumo while Enpi is preferred', function()
        local bot = recruit(xi.job.SAM, 75)
        local ws = xi.weaponskill
        bot:setSkillLevel(xi.skill.GREAT_KATANA, 2690)
        bot:addItem(xi.item.AMANOMURAKUMO_75)
        bot:equipItem(xi.item.AMANOMURAKUMO_75, nil, xi.slot.MAIN)
        assert(bot:getEquipID(xi.slot.MAIN) == xi.item.AMANOMURAKUMO_75)
        engage(bot)
        bot:setGambitsEnabled(true)
        bot:removeAllGambits()
        assert(SquadPreferWeaponSkills(bot, { ws.TACHI_ENPI }) == 1)
        local used
        bot:addListener('WEAPONSKILL_USE', 'NAMED_KAITEN', function(_, _, action)
            used = used or action:getID()
        end)
        bot:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1000 }, { ai.r.WS, ai.s.SPECIFIC, ws.TACHI_KAITEN })
        bot:setTP(3000)
        advance(9)
        assert(used == ws.TACHI_KAITEN, 'first weapon skill was ' .. tostring(used))
        bot:removeListener('NAMED_KAITEN')
    end)

    it('uses named Gekko with its TP rule while Enpi is preferred', function()
        local bot = recruit(xi.job.SAM, 75)
        local ws = xi.weaponskill
        bot:setSkillLevel(xi.skill.GREAT_KATANA, 2250)
        bot:addItem(xi.item.UCHIGATANA)
        bot:equipItem(xi.item.UCHIGATANA, nil, xi.slot.MAIN)
        assert(bot:getEquipID(xi.slot.MAIN) == xi.item.UCHIGATANA)
        engage(bot)
        bot:setGambitsEnabled(true)
        bot:removeAllGambits()
        assert(SquadPreferWeaponSkills(bot, { ws.TACHI_ENPI }) == 1)
        local used
        bot:addListener('WEAPONSKILL_USE', 'NAMED_V2_SAM', function(_, _, action)
            used = used or action:getID()
        end)
        bot:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1000 }, { ai.r.WS, ai.s.SPECIFIC, ws.TACHI_GEKKO })
        bot:setTP(3000)
        advance(9)
        assert(used == ws.TACHI_GEKKO, 'first weapon skill was ' .. tostring(used))
        bot:removeListener('NAMED_V2_SAM')
    end)
end)
