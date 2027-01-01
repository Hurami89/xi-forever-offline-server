-----------------------------------
-- XI: Forever Offline (2026-12-31, the squad suggestions):
--   Discord blitz, "10 of 180 sleeps were Sleepga": an area sleep on an add takes the one whose area covers the most and
--   passes over one whose area would reach the fight; before, the rule stopped at the nearest add.
--   The conditions "Main job is" / "Support job is" (MAIN_JOB_IN, SUB_JOB_IN) choose the member a rule acts on.
-- Use an isolated test database with SQUAD_ALLIANCES enabled. Run: xi_test --file squad_sugg2_1231
-----------------------------------
local spells = xi.magic.spell

describe('Squad area sleep takes the add that covers the most', function()
    -- (the engine keeps an area sleep off the fight only with Alliances on)
    if not xi.squad or not xi.squad.alliancesOn() then
        return
    end

    -- Other West Ronfaure monsters for each case (index), so an earlier claim is not in the way (as squad_mixed_sleep.lua)
    local spawns = { 17186822, 17186842, 17186862, 17186847, 17186867 }
    local index = -1
    local mobs = {}
    local mage

    after_each(function()
        if mage then
            mage:removeListener('AREA_SLEEP')
            mage:setGambitsEnabled(false)
            mage:removeAllGambits()
            mage:setLocalVar('ALLY_SLEEP', 0)
            mage:setLocalVar('ALLY_KILL', 0)
            mage = nil
        end

        for _, mob in ipairs(mobs) do
            for _, name in ipairs({ 'SQUAD_ADD_BY', 'SQUAD_ADD_UNTIL', 'ALLY_SLEPT' }) do
                mob:setLocalVar(name, 0)
            end

            mob:delStatusEffect(xi.effect.SLEEP_I)
            mob:delStatusEffect(xi.effect.LULLABY)
            mob:respawn()
        end
    end)

    -- offsets: where the adds stand from the monster being fought, { x, z }. -> the number (in offsets) of the add slept, or nil
    local function sleeps(job, spell, offsets, instrument)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = 60 })
        player:setUnkillable(true)
        player:addSpell(spell)
        if instrument then
            player:addItem(instrument)
            player:equipItem(instrument, xi.inv.INVENTORY, xi.slot.RANGED)
            assert(player:getEquipID(xi.slot.RANGED) == instrument, 'the instrument is not worn')
            player:capAllSkills() -- (the skill is what widens the song)
            local radius = xi.combat.magicAoE.calculateSongRadius(player, GetSpell(spell))
            assert(radius > GetSpell(spell):getRadius() * 1.5, string.format('the harp does not widen the song: %d of %d, skill %d, ranged type %d, song level %d', radius, GetSpell(spell):getRadius(),
                player:getSkillLevel(xi.skill.STRING_INSTRUMENT), player:getWeaponSkillType(xi.slot.RANGED), GetSpell(spell):getLevel(xi.job.BRD)))
        end

        index = index + 1
        mobs = { player.entities:moveTo(spawns[1] + index) }
        for i = 1, #offsets do
            mobs[i + 1] = player.entities:get(spawns[i + 1] + (i == 4 and 0 or index))
        end

        for _, mob in ipairs(mobs) do
            mob:respawn()
            mob:setMobMod(xi.mobMod.NO_MOVE, 1)
            mob:setUnkillable(true)
            mob:setAutoAttackEnabled(false)
            mob:setMagicCastingEnabled(false)
            mob:setMobAbilityEnabled(false)
        end

        xi.test.world:skipTime(5)
        local main = mobs[1]
        local x, y, z = main:getXPos(), main:getYPos(), main:getZPos()
        local function place()
            for i, at in ipairs(offsets) do
                mobs[i + 1]:setPos(x + at[1], y, z + at[2])
            end

            player.actions:move(x + 1.5, y, z)
            for _, mob in ipairs(mobs) do
                mob:setMobMod(xi.mobMod.NO_MOVE, 1)
                mob:setMod(xi.mod.DARK_SLEEP_RES_RANK, 0)
                mob:setMod(xi.mod.LIGHT_SLEEP_RES_RANK, 0)
                mob:addEnmity(player, 500, 1000)
            end
        end

        place()
        player:lookAt(main:getPos())
        mage = player
        mage:setMP(mage:getMaxMP())
        mage:setGambitsEnabled(true)
        mage:removeAllGambits()
        local slept = nil
        mage:addListener('MAGIC_USE', 'AREA_SLEEP', function(_, target, cast)
            if cast:getID() == spell and slept == nil then
                for i, mob in ipairs(mobs) do
                    slept = mob:getID() == target:getID() and i - 1 or slept
                end
            end
        end)

        main:updateClaim(player)
        for _ = 1, 20 do
            player:engage(main:getTargID())
            xi.test.world:tick()
            if player:isEngaged() then
                break
            end

            xi.test.world:skipTime(1)
        end

        assert(player:isEngaged(), 'could not engage the monster')
        place()
        local foes = SquadPartyFoes(player, x, y, z, 40)
        assert(foes == #mobs, string.format('need %d monsters in the fight, got %d', #mobs, foes))
        mage:addGambit(ai.t.ENEMY_ADD, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SPECIFIC, spell })
        for _ = 1, 15 do
            mage:setLocalVar('ALLY_SLEEP', 1)
            mage:setLocalVar('ALLY_KILL', main:getID())
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if slept ~= nil then
                break
            end
        end

        local report = mage:getGambitReports()[1] or {}
        local wide = spell == spells.HORDE_LULLABY and xi.combat.magicAoE.calculateSongRadius(player, GetSpell(spell)) or GetSpell(spell):getRadius()
        return slept, string.format(' (slept %s, reason %s, detail %s, radius %.1f of %.1f, the first add %.1f yalms from the fight)', tostring(slept), tostring(report.reason),
            tostring(report.detail), wide, GetSpell(spell):getRadius(), main:checkDistance(mobs[2]))
    end

    it('passes over the near add whose area reaches the fight', function()
        local slept, why = sleeps(xi.job.BLM, spells.SLEEPGA, { { 4, 0 }, { 16, 0 }, { 17, 1 } })
        assert(slept == 2 or slept == 3, 'Sleepga goes to the two adds away from the fight' .. why)
    end)

    it('takes the group, not the nearer add that stands alone', function()
        local slept, why = sleeps(xi.job.BLM, spells.SLEEPGA, { { -13.5, 0 }, { 17, 0 }, { 18, 1 }, { 18, -1 } })
        assert(slept ~= nil and slept >= 2, 'Sleepga goes to the three that stand together' .. why)
    end)

    it('casts nothing when every add stands at the fight', function()
        local slept, why = sleeps(xi.job.BLM, spells.SLEEPGA, { { 4, 0 }, { 5, 1 } })
        assert(slept == nil, 'both areas reach the fight' .. why)
    end)

    it('a Bard without a string instrument counts the song\'s own radius', function()
        local slept, why = sleeps(xi.job.BRD, spells.HORDE_LULLABY, { { 6.5, 0 }, { 7, 1 } })
        assert(slept ~= nil, 'Horde Lullaby (4 yalms) does not reach the fight 6.5 yalms away' .. why)
    end)

    it('a Bard with a harp counts the wider one', function()
        local slept, why = sleeps(xi.job.BRD, spells.HORDE_LULLABY, { { 6.5, 0 }, { 7, 1 } }, xi.item.MAPLE_HARP)
        assert(slept == nil, 'with a harp Horde Lullaby (8 yalms) reaches the fight 6.5 yalms away' .. why)
    end)
end)

describe('Squad conditions about a member\'s jobs', function()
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

    -- a White Mage with "Party member: <conditions> -> Cure" beside a WAR/NIN (hurt worst), a NIN/DRK and a NIN/WAR: whom it cures first
    local function cures(conditions)
        local others = { spawnMate(xi.job.WAR, xi.job.NIN), spawnMate(xi.job.NIN, xi.job.DRK), spawnMate(xi.job.NIN, xi.job.WAR) }
        healer = spawnMate(xi.job.WHM, 0)
        local first
        healer:addListener('MAGIC_USE', 'TEST_JOB_CURE', function(_, target)
            first = first or target:getID()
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
            mate:setHP(math.floor(mate:getMaxHP() * (i == 1 and 0.3 or 0.5)))
        end

        healer:setPos(player:getXPos(), player:getYPos(), player:getZPos() + 1)
        healer:addGambit(ai.t.PARTY, conditions, { ai.r.MA, ai.s.HIGHEST, xi.magic.spellFamily.CURE })
        player:setCharVar('TrustEngageType', 1)
        mob:updateClaim(player)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        healer:engage(mob:getTargID())
        for _ = 1, 12 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if first ~= nil then
                break
            end
        end

        for i, mate in ipairs(others) do
            if mate:getID() == first then
                return i
            end
        end

        return first
    end

    local function mask(...)
        local out = 0
        for _, job in ipairs({ ... }) do
            out = out + 2 ^ job
        end

        return out
    end

    it('"Main job is NIN" passes over the Warrior that is hurt worse', function()
        local who = cures({ { ai.c.HPP_LT, 80 }, { ai.c.MAIN_JOB_IN, mask(xi.job.NIN, xi.job.PLD) } })
        assert(who == 2 or who == 3, 'a Ninja is cured: ' .. tostring(who))
    end)

    it('"Main job is NIN" and "Support job is WAR" is the NIN/WAR', function()
        local who = cures({ { ai.c.HPP_LT, 80 }, { ai.c.MAIN_JOB_IN, mask(xi.job.NIN) }, { ai.c.SUB_JOB_IN, mask(xi.job.WAR) } })
        assert(who == 3, 'the NIN/WAR is cured: ' .. tostring(who))
    end)

    it('nobody of that job: no cure', function()
        local who = cures({ { ai.c.HPP_LT, 80 }, { ai.c.MAIN_JOB_IN, mask(xi.job.DRG) } })
        assert(who == nil, 'nobody is a Dragoon: ' .. tostring(who))
    end)
end)