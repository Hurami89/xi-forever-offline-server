-----------------------------------
-- XI: Forever Offline (2026-12-31, Discord blitz): what asks the plan (Plan > Support). The target ACTIVE_TANK is the member this
-- healer was told (its local var ALLY_HEAL_TANK, alliance_support.lua V.publish), PLAN_HP_LT reads the plan's number (ALLY_HEAL_HPP,
-- 0: the rule's own), PLAN_REGEN the plan's Regen (ALLY_HEAL_REGEN).
-- Use an isolated test database with SQUAD_ALLIANCES enabled. Run: xi_test --file squad_plan_support_1231
-----------------------------------
describe('Squad rules that ask the plan', function()
    -- (a plan is a part of Alliances: with them off the engine reads none)
    if not xi.squad or not xi.squad.alliancesOn() then
        return
    end

    local slot = 0
    local player, healer

    local function spawnMate(job, sub)
        local cards = GetSquad(player:getID())
        slot = math.max(slot, cards[#cards] and cards[#cards].slot or 0) + 1
        local id = SaveSquadMate(player:getID(), slot, { name = string.format('Jobs%d', slot), race = xi.race.HUME_M, face = 0, nation = 0, mjob = job, sjob = sub, template = 0 })
        assert(id and id > 0, 'no squad record')
        local mate = SpawnSquadMate(player, { id = id, mjob = job, sjob = sub, mlevel = 40, slevel = sub ~= 0 and 20 or 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
        assert(mate ~= nil, 'the squad mate was not spawned')
        mate:setPos(player:getXPos() + 1, player:getYPos(), player:getZPos())
        mate:removeAllGambits()
        return mate
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 40 })
        player:setUnkillable(true)
    end)

    after_each(function()
        if healer then
            healer:removeListener('TEST_JOB_CURE')
            healer:removeAllGambits()
            healer = nil
        end
    end)

    -- a White Mage beside two Warriors at half HP and one at 30 %. told = { tank = the number of a Warrior, hpp, regen }. -> the number of
    -- the first one it casts on, and the spell
    local function casts(conditions, told, family)
        local others = { spawnMate(xi.job.WAR, xi.job.NIN), spawnMate(xi.job.WAR, xi.job.NIN), spawnMate(xi.job.WAR, xi.job.NIN) }
        healer = spawnMate(xi.job.WHM, 0)
        local first, spell
        healer:addListener('MAGIC_USE', 'TEST_JOB_CURE', function(_, target, cast)
            if first == nil then
                first, spell = target:getID(), cast:getID()
            end
        end)

        local mob = player.entities:moveTo('Carrion_Worm')
        mob:spawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        mob:setMobAbilityEnabled(false)
        xi.test.world:skipTime(1)
        for i, mate in ipairs(others) do
            mate:setPos(player:getXPos() + i, player:getYPos(), player:getZPos())
            mate:setHP(math.floor(mate:getMaxHP() * (i == 3 and 0.3 or 0.5)))
        end

        healer:setPos(player:getXPos(), player:getYPos(), player:getZPos() + 1)
        healer:addGambit(ai.t.ACTIVE_TANK, conditions, { ai.r.MA, ai.s.HIGHEST, family or xi.magic.spellFamily.CURE })
        player:setCharVar('TrustEngageType', 1)
        mob:updateClaim(player)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        healer:engage(mob:getTargID())
        for _ = 1, 12 do
            -- (as the server's Lua tells it, once a second)
            healer:setLocalVar('ALLY_HEAL_TANK', told.tank and others[told.tank]:getID() or 0)
            healer:setLocalVar('ALLY_HEAL_HPP', told.hpp or 0)
            healer:setLocalVar('ALLY_HEAL_REGEN', told.regen and 1 or 0)
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if first ~= nil then
                break
            end
        end

        for i, mate in ipairs(others) do
            if mate:getID() == first then
                return i, spell
            end
        end

        return first, spell
    end

    it('the target Active tank is the one it was told, not the one hurt worst', function()
        local who = casts({ { ai.c.HPP_LT, 80 } }, { tank = 2 })
        assert(who == 2, 'the second is cured: ' .. tostring(who))
    end)

    it('the plan\'s number above its HP: a cure, though the rule itself says less', function()
        local who = casts({ { ai.c.PLAN_HP_LT, 20 } }, { tank = 1, hpp = 60 })
        assert(who == 1, 'below 60 %: ' .. tostring(who))
    end)

    it('the plan\'s number below its HP: no cure, though the rule itself says more', function()
        local who = casts({ { ai.c.PLAN_HP_LT, 80 } }, { tank = 1, hpp = 40 })
        assert(who == nil, 'not below 40 %: ' .. tostring(who))
    end)

    it('Gambit in the plan: the rule\'s own number', function()
        local who = casts({ { ai.c.PLAN_HP_LT, 80 } }, { tank = 1 })
        assert(who == 1, 'below 80 %: ' .. tostring(who))
    end)

    it('Regen only when the plan says so', function()
        local who, spell = casts({ { ai.c.PLAN_REGEN, 0 }, { ai.c.NOT_STATUS, xi.effect.REGEN } }, { tank = 2, regen = true }, xi.magic.spellFamily.REGEN)
        assert(who == 2 and spell == xi.magic.spell.REGEN, 'Regen on the second: ' .. tostring(who) .. ' ' .. tostring(spell))
    end)

    it('and none when it does not', function()
        local who = casts({ { ai.c.PLAN_REGEN, 0 }, { ai.c.NOT_STATUS, xi.effect.REGEN } }, { tank = 2 }, xi.magic.spellFamily.REGEN)
        assert(who == nil, 'no Regen: ' .. tostring(who))
    end)
end)
