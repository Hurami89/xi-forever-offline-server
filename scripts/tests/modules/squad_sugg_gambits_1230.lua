-----------------------------------
-- XI: Forever Offline (2026-12-30, the squad suggestions):
--   "Best Threnody for its weakness": the Threnody of the element the enemy resists least, else the next weakest the Bard
--   can sing; nothing while that one is on the enemy.
--   A party role as a condition's subject: "Healer: MP below 35%" holds when any living member with that role meets it.
-----------------------------------
describe('Squad Best Threnody for its weakness', function()
    local slot = 0
    local player
    local mob
    local mate
    local songs

    local RANKS = { xi.mod.FIRE_RES_RANK, xi.mod.ICE_RES_RANK, xi.mod.WIND_RES_RANK, xi.mod.EARTH_RES_RANK,
                    xi.mod.THUNDER_RES_RANK, xi.mod.WATER_RES_RANK, xi.mod.LIGHT_RES_RANK, xi.mod.DARK_RES_RANK }

    -- a Bard of that level with the one rule "Enemy: Always -> Best Threnody for its weakness", fighting the monster
    local function bard(level)
        local cards = GetSquad(player:getID())
        slot = math.max(slot, cards[#cards] and cards[#cards].slot or 0) + 1
        local id = SaveSquadMate(player:getID(), slot, { name = string.format('Dirge%d', slot), race = xi.race.HUME_M, face = 0, nation = 0, mjob = xi.job.BRD, sjob = 0, template = 0 })
        assert(id and id > 0, 'missing Bard record')
        mate = SpawnSquadMate(player, { id = id, mjob = xi.job.BRD, sjob = 0, mlevel = level, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
        assert(mate, 'failed to call the test Bard')
        mate:setPos(mob:getXPos() - 1, mob:getYPos(), mob:getZPos())
        mate:removeAllGambits()
        local log = {}
        local targetId = mob:getID()
        songs = log
        mate:addListener('MAGIC_USE', 'TEST_THRENODY', function(_, target, spell)
            if target:getID() == targetId then
                table.insert(log, spell:getID())
            end
        end)

        mate:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.THRENODY_MOB_WEAKNESS, 0 })
        player:setCharVar('TrustEngageType', 1)
        mob:updateClaim(player)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        mate:engage(mob:getTargID())
        xi.test.world:tick()
    end

    local function runRules()
        for _ = 1, 12 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    local function trace()
        local report = mate:getGambitReports()[1] or {}
        return string.format(' sang [%s], engaged %s, reason %s, detail %s, distance %.2f', table.concat(songs, ','),
            tostring(mate:isEngaged()), tostring(report.reason), tostring(report.detail), mate:checkDistance(mob))
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 30 })
        player:setUnkillable(true)
        mob = player.entities:moveTo('Fungus_Beetle')
        mob:respawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        mob:setMobAbilityEnabled(false)
        xi.test.world:skipTime(5)
        -- every element resisted alike, then the test's own weakness
        for _, rank in ipairs(RANKS) do
            mob:setMod(rank, 0)
        end

        player.actions:move(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
    end)

    after_each(function()
        if mate then
            mate:removeListener('TEST_THRENODY')
            mate:removeAllGambits()
        end

        mob:delStatusEffect(xi.effect.THRENODY)
        mob:respawn()
    end)

    it('sings the Threnody of the element the enemy resists least', function()
        mob:setMod(xi.mod.ICE_RES_RANK, -3)
        mob:setMod(xi.mod.EARTH_RES_RANK, -2)
        bard(30) -- (knows all eight: Ice Threnody is level 22)
        runRules()
        assert(songs[1] == xi.magic.spell.ICE_THRENODY, 'Ice is the weakest: Ice Threnody' .. trace())
    end)

    it('a Bard that cannot sing that one takes the next weakest', function()
        mob:setMod(xi.mod.ICE_RES_RANK, -3)
        mob:setMod(xi.mod.EARTH_RES_RANK, -2)
        bard(15) -- (Light 10, Dark 12, Earth 14; Ice Threnody is level 22)
        runRules()
        assert(songs[1] == xi.magic.spell.EARTH_THRENODY, 'Ice Threnody not known yet: Earth, the next weakest' .. trace())
    end)

    it('Light and Dark count too', function()
        mob:setMod(xi.mod.DARK_RES_RANK, -3)
        bard(30)
        runRules()
        assert(songs[1] == xi.magic.spell.DARK_THRENODY, 'Dark is the weakest: Dark Threnody' .. trace())
    end)

    it('sings nothing while that Threnody is on the enemy', function()
        mob:setMod(xi.mod.ICE_RES_RANK, -3)
        mob:addStatusEffect(xi.effect.THRENODY, { power = 50, duration = 120, origin = player, subPower = xi.mod.ICE_MEVA })
        bard(30)
        runRules()
        assert(#songs == 0, 'Ice Threnody is on: nothing to sing' .. trace())
    end)

    it('replaces a Threnody of a worse element', function()
        mob:setMod(xi.mod.ICE_RES_RANK, -3)
        mob:addStatusEffect(xi.effect.THRENODY, { power = 50, duration = 120, origin = player, subPower = xi.mod.EARTH_MEVA })
        bard(30)
        runRules()
        assert(songs[1] == xi.magic.spell.ICE_THRENODY, 'Earth Threnody is on, Ice is weaker: Ice Threnody' .. trace())
    end)
end)

describe('Squad conditions about a party role', function()
    local slot = 0
    local player
    local mob

    local function spawnMate(job, level)
        local cards = GetSquad(player:getID())
        slot = math.max(slot, cards[#cards] and cards[#cards].slot or 0) + 1
        local id = SaveSquadMate(player:getID(), slot, { name = string.format('Role%d', slot), race = xi.race.HUME_M, face = 0, nation = 0, mjob = job, sjob = 0, template = 0 })
        assert(id and id > 0, 'no squad record')
        local mate = SpawnSquadMate(player, { id = id, mjob = job, sjob = 0, mlevel = level, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = { [xi.slot.MAIN] = xi.item.CESTI } })
        assert(mate ~= nil, 'the squad mate was not spawned')
        mate:setPos(mob:getXPos() - 1, mob:getYPos(), mob:getZPos())
        mate:removeAllGambits()

        return mate
    end

    -- the Monk fights for a few seconds with the one rule "Self: <condition> -> Boost": did it act?
    local function acts(mate, condition, value)
        local used = 0
        mate:addListener('ABILITY_USE', 'TEST_ROLE_ABILITY', function()
            used = used + 1
        end)

        mate:addGambit(ai.t.SELF, { condition, value }, { ai.r.JA, ai.s.SPECIFIC, xi.jobAbility.BOOST })
        player:setCharVar('TrustEngageType', 1)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        mate:engage(mob:getTargID())
        for _ = 1, 8 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(mate:isEngaged(), 'precondition: the mate engaged')

        return used > 0
    end

    local healerMpBelow = ai.c.MPP_LT + ai.subject.ROLE_HEALER * ai.SUBJECT_STEP
    local tankHpBelow   = ai.c.HPP_LT + ai.subject.ROLE_TANK * ai.SUBJECT_STEP
    local meleeHpBelow  = ai.c.HPP_LT + ai.subject.ROLE_MELEE * ai.SUBJECT_STEP

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        player:setUnkillable(true)
        mob = player.entities:moveTo('Carrion_Worm')
        mob:spawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        mob:setMobAbilityEnabled(false)
        xi.test.world:skipTime(1)
        xi.test.world:tick()
        mob:updateClaim(player)
        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
    end)

    it('"Healer: MP below 35%" holds when the White Mage is low on MP', function()
        local monk   = spawnMate(xi.job.MNK, 5)
        local healer = spawnMate(xi.job.WHM, 10)
        healer:setMP(0)
        assert(acts(monk, healerMpBelow, 35), 'the White Mage has no MP')
    end)

    it('and does not hold while the White Mage has its MP', function()
        local monk   = spawnMate(xi.job.MNK, 5)
        local healer = spawnMate(xi.job.WHM, 10)
        healer:setMP(healer:getMaxMP())
        assert(not acts(monk, healerMpBelow, 35), 'the White Mage is full')
    end)

    it('is false when nobody has the role', function()
        local monk = spawnMate(xi.job.MNK, 5)
        spawnMate(xi.job.MNK, 5)
        -- (a Monk has no MP: its "MP below 35%" would hold, were it asked)
        assert(not acts(monk, healerMpBelow, 35), 'no Healer in the party: false')
    end)

    it('takes the role set with !squad partyrole, not only the job', function()
        local monk  = spawnMate(xi.job.MNK, 5)
        local other = spawnMate(xi.job.MNK, 5)
        other:setLocalVar('SQUAD_ROLE', 1) -- (Tank)
        other:setHP(math.max(1, math.floor(other:getMaxHP() * 0.3)))
        assert(acts(monk, tankHpBelow, 50), 'the Monk set as Tank is at 30% HP')
    end)

    it('counts the member itself when it has the role', function()
        local monk = spawnMate(xi.job.MNK, 5) -- (Melee by its job)
        monk:setHP(math.max(1, math.floor(monk:getMaxHP() * 0.3)))
        assert(acts(monk, meleeHpBelow, 50), 'the Monk itself is Melee and at 30% HP')
    end)

    it('and is false while every member with the role is above it', function()
        local monk = spawnMate(xi.job.MNK, 5)
        player:setHP(player:getMaxHP())
        monk:setHP(monk:getMaxHP())
        assert(not acts(monk, meleeHpBelow, 50), 'every Melee member is at full HP')
    end)
end)

-- (2026-12-31, the owner: "Kupipi: MP below 35% -> Convert") one named member of the squad as a condition's subject: the
-- condition is read on the member of that name (a called mate carries its card's name as its packet name), or on the player
-- ("you"). Nobody of that name: false, never somebody else. The engine gets { condition + 10 * ai.SUBJECT_STEP, value, who }
-- with who = 1 (the player) or the name's number (squad_rulesets.lua R.memberArg / squad_enemy_name.h IsNamedMember).
describe('Squad conditions about a named member', function()
    local slot = 0
    local player
    local mob
    local rulesets = require('modules/custom/lua/squad_rulesets')
    local called   = {} -- the name each mate of this test got: "Whama" -> "Whama7" (the slot makes it one of a kind)

    -- a mate of that job with its card's name on it, as squad.lua's call gives it (trust:renameEntity(mate.name, true)); the
    -- test's own spawn leaves the Trust template's name on it. Returns the mate and the template's name it had
    local function spawnMate(job, level, base)
        local cards = GetSquad(player:getID())
        slot = math.max(slot, cards[#cards] and cards[#cards].slot or 0) + 1
        local name = string.format('%s%d', base, slot)
        called[base] = name
        local id = SaveSquadMate(player:getID(), slot, { name = name, race = xi.race.HUME_M, face = 0, nation = 0, mjob = job, sjob = 0, template = 0 })
        assert(id and id > 0, 'no squad record')
        local mate = SpawnSquadMate(player, { id = id, mjob = job, sjob = 0, mlevel = level, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = { [xi.slot.MAIN] = xi.item.CESTI } })
        assert(mate ~= nil, 'the squad mate was not spawned')
        local templateName = mate:getName()
        mate:renameEntity(name, true)
        mate:setPos(mob:getXPos() - 1, mob:getYPos(), mob:getZPos())
        mate:removeAllGambits()

        return mate, templateName
    end

    -- the number the server's Lua makes for a member's name, as the editor writes it (of = 'NAME_' .. the plain name)
    local function whoIs(base)
        local name = called[base] or base
        return assert(rulesets.memberArg(rulesets.MEMBER_PREFIX .. rulesets.plainName(name)), 'no number for the name ' .. tostring(name))
    end

    -- the Monk fights for a few seconds with the one rule "Self: <who>: <condition> -> Boost": did it act?
    -- (a condition with a third number always goes in a list: a bare one is read with two numbers only)
    local function acts(mate, condition, value, who)
        local used = 0
        mate:addListener('ABILITY_USE', 'TEST_NAMED_ABILITY', function()
            used = used + 1
        end)

        mate:addGambit(ai.t.SELF, { { condition + ai.subject.MEMBER * ai.SUBJECT_STEP, value, who } }, { ai.r.JA, ai.s.SPECIFIC, xi.jobAbility.BOOST })
        player:setCharVar('TrustEngageType', 1)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        mate:engage(mob:getTargID())
        for _ = 1, 8 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(mate:isEngaged(), 'precondition: the mate engaged')

        return used > 0
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        player:setUnkillable(true)
        mob = player.entities:moveTo('Carrion_Worm')
        mob:spawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        mob:setMobAbilityEnabled(false)
        xi.test.world:skipTime(1)
        xi.test.world:tick()
        mob:updateClaim(player)
        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        called = {}
    end)

    it('"Whama: MP below 35%" holds when the named White Mage is low on MP', function()
        local monk   = spawnMate(xi.job.MNK, 5, 'Fista')
        local healer = spawnMate(xi.job.WHM, 10, 'Whama')
        healer:setMP(0)
        assert(whoIs('Whama') > 1, 'a name has its own number, not the player\'s')
        assert(acts(monk, ai.c.MPP_LT, 35, whoIs('Whama')), 'the named White Mage has no MP')
    end)

    it('and does not hold while the named White Mage has its MP', function()
        local monk   = spawnMate(xi.job.MNK, 5, 'Fista')
        local healer = spawnMate(xi.job.WHM, 10, 'Whama')
        healer:setMP(healer:getMaxMP())
        assert(not acts(monk, ai.c.MPP_LT, 35, whoIs('Whama')), 'the named White Mage is full')
    end)

    it('is false when nobody in the party has that name', function()
        local monk   = spawnMate(xi.job.MNK, 5, 'Fista')
        local healer = spawnMate(xi.job.WHM, 10, 'Whama')
        healer:setMP(0)
        -- (the White Mage without MP and the Monk, which has no MP at all, would both meet it, were they asked)
        assert(not acts(monk, ai.c.MPP_LT, 35, whoIs('Kupipi')), 'nobody is named Kupipi: false, never somebody else')
    end)

    it('is false without a name (the number 0 names nobody)', function()
        local monk   = spawnMate(xi.job.MNK, 5, 'Fista')
        local healer = spawnMate(xi.job.WHM, 10, 'Whama')
        healer:setMP(0)
        assert(not acts(monk, ai.c.MPP_LT, 35, 0), 'no name: false')
    end)

    it('of two mates of one job only the named one counts: the other is low, the named one is not', function()
        local monk  = spawnMate(xi.job.MNK, 5, 'Fista')
        local low   = spawnMate(xi.job.WHM, 10, 'Whama')
        local named = spawnMate(xi.job.WHM, 10, 'Whamb')
        low:setMP(0)
        named:setMP(named:getMaxMP())
        assert(not acts(monk, ai.c.MPP_LT, 35, whoIs('Whamb')), 'Whamb is full; Whama, of the same job and template, is not asked')
    end)

    it('of two mates of one job only the named one counts: the named one is low, the other is not', function()
        local monk  = spawnMate(xi.job.MNK, 5, 'Fista')
        local other = spawnMate(xi.job.WHM, 10, 'Whama')
        local named = spawnMate(xi.job.WHM, 10, 'Whamb')
        other:setMP(other:getMaxMP())
        named:setMP(0)
        assert(acts(monk, ai.c.MPP_LT, 35, whoIs('Whamb')), 'Whamb has no MP, whoever comes first in the party')
    end)

    it('the Trust template\'s name, which every mate of that job shares, names nobody', function()
        local monk             = spawnMate(xi.job.MNK, 5, 'Fista')
        local healer, template = spawnMate(xi.job.WHM, 10, 'Whama')
        healer:setMP(0)
        local plain = rulesets.plainName(template)
        if rulesets.isPlainName(plain) and plain ~= rulesets.plainName(called.Whama) then
            assert(not acts(monk, ai.c.MPP_LT, 35, rulesets.nameHash(plain)), 'the template\'s name (' .. tostring(template) .. ') is not the mate\'s own')
        end
    end)

    it('"you" is the player: holds while the player is hurt', function()
        local monk = spawnMate(xi.job.MNK, 5, 'Fista')
        assert(whoIs('You') == 1, 'you is the number 1')
        player:setHP(math.max(1, math.floor(player:getMaxHP() * 0.3)))
        assert(acts(monk, ai.c.HPP_LT, 50, 1), 'the player is at 30% HP')
    end)

    it('"you" does not hold while the player is at full HP, though the mate itself is hurt', function()
        local monk = spawnMate(xi.job.MNK, 5, 'Fista')
        player:setHP(player:getMaxHP())
        monk:setHP(math.max(1, math.floor(monk:getMaxHP() * 0.3)))
        assert(not acts(monk, ai.c.HPP_LT, 50, 1), 'the player is at full HP; the hurt Monk is not asked')
    end)

    it('a member may be named in its own rule: the Monk by its own name', function()
        local monk = spawnMate(xi.job.MNK, 5, 'Fista')
        monk:setHP(math.max(1, math.floor(monk:getMaxHP() * 0.3)))
        assert(acts(monk, ai.c.HPP_LT, 50, whoIs('Fista')), 'the Monk itself is Fista and at 30% HP')
    end)
end)
