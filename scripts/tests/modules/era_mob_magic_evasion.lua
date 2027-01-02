-----------------------------------
-- XI: Forever Offline: era monster magic evasion (main.ERA_MOB_MAGIC_EVASION).
-- Covers: modules/custom/lua/era_mob_magic_evasion.lua
--
-- The hit rates are read from xi.combat.magicHitRate.getMagicHitRate (no roll), which the module wraps exactly as
-- the resist roll.
-- Off is guaranteed by the loader, which installs no override when the key is not 1. The module reads its key when
-- the server loads, so the "off" branches below run only when the suite is started with the key at 0.
-----------------------------------
local moduleTest = require('scripts.tests.helpers.modules')

local modulePath = 'modules/custom/lua/era_mob_magic_evasion.lua'
local setting    = xi.settings.main.ERA_MOB_MAGIC_EVASION
local switchedOn = setting == 1 or setting == true

describe('Era monster magic evasion', function()
    describe('the monster rank C curve', function()
        it('equals the rank C skill cap to level 60 and is above it from 61', function()
            local aboveTable =
            {
                [ 1] =  0, [30] =  0, [50] =  0, [60] =  0, [61] =  2, [65] = 13, [66] = 15, [70] = 26, [75] = 37,
                [78] = 36, [80] = 36, [82] = 33, [84] = 31, [85] = 30, [90] = 24, [95] = 13, [99] =  4, [120] = 4,
            }

            for level, difference in pairs(aboveTable) do
                local _, got = xi.eraMagic.mobMagicEvasion(level)
                assert(got == difference, string.format('level %d: expected %d above the rank C cap, got %d', level, difference, got))
            end

            for level = 1, 60 do
                local _, got = xi.eraMagic.mobMagicEvasion(level)
                assert(got == 0, string.format('level %d: the curve is %d away from the rank C cap', level, got))
            end

            for level = 61, 99 do
                local _, got = xi.eraMagic.mobMagicEvasion(level)
                assert(got > 0, string.format('level %d: the curve is not above the rank C cap (%d)', level, got))
            end
        end)

        it('gives the values of the monster defence and evasion curve', function()
            local curve = { [1] = 5, [50] = 142, [51] = 146, [55] = 166, [66] = 218, [75] = 262, [78] = 276, [84] = 305, [99] = 377 }
            for level, value in pairs(curve) do
                local got = xi.eraMagic.mobMagicEvasion(level)
                assert(got == value, string.format('level %d: expected %d, got %d', level, value, got))
            end
        end)
    end)

    describe('a resist check', function()
        local caster
        local mob
        local stockRate -- the server's own getMagicHitRate, under every override

        -- What a nuke of that element (fire unless named) feeds the hit rate functions.
        local function fed(bonusMacc, element)
            return { magicalElement = element or xi.element.FIRE, skillType = xi.skill.ELEMENTAL_MAGIC, actorStat = xi.mod.INT, bonusMacc = bonusMacc }
        end

        -- The monster at that level with the magic evasion the server gives it, and that resistance rank to the
        -- element (fire unless named).
        local function prepare(level, rank, element)
            mob:setMobLevel(level)
            mob:setMod(xi.data.element.getElementalResistanceRankModifier(element or xi.element.FIRE), rank)
            mob:setMod(xi.data.element.getElementalMEVAModifier(element or xi.element.FIRE), 0)

            local cap = xi.data.skillLevel.getSkillCap(level, xi.skillRank.C)
            assert(mob:getMod(xi.mod.MEVA) == cap, string.format('a level %d monster has %d magic evasion, not the rank C cap %d', level, mob:getMod(xi.mod.MEVA), cap))
        end

        -- Runs check() and returns its result with what the server's function saw while it ran: the monster's
        -- magic evasion and the answer of the level correction zone check.
        -- (The server's function asks for the element's magic evasion modifier right after it read the monster's own.)
        local function watch(check)
            local realModifier = xi.data.element.getElementalMEVAModifier
            local seen         = {}
            xi.data.element.getElementalMEVAModifier = function(element)
                seen.meva          = mob:getMod(xi.mod.MEVA)
                seen.zoneCorrected = xi.data.levelCorrection.isLevelCorrectedZone(caster)

                return realModifier(element)
            end

            local ok, result = pcall(check)
            xi.data.element.getElementalMEVAModifier = realModifier

            assert(ok, string.format('the check failed: %s', tostring(result)))
            assert(seen.meva ~= nil, 'the check never read the magic evasion')
            seen.result = result

            return seen
        end

        -- Runs check() while the level correction zone check answers that for everyone, whatever is installed.
        local function withZoneCheck(answer, check)
            local realCheck = xi.data.levelCorrection.isLevelCorrectedZone
            xi.data.levelCorrection.isLevelCorrectedZone = function()
                return answer
            end

            local ok, result = pcall(check)
            xi.data.levelCorrection.isLevelCorrectedZone = realCheck

            assert(ok, string.format('the check failed: %s', tostring(result)))

            return result
        end

        -- The server's own hit rate with the monster's magic evasion raised by hand and no level term at all: the
        -- rule "the level penalty is part of the evasion", worked out by the server's own code.
        local function rateWithEvasionRaised(actor, raise, bonusMacc)
            mob:addMod(xi.mod.MEVA, raise)
            local rate = withZoneCheck(false, function()
                return stockRate(actor, mob, fed(bonusMacc))
            end)

            mob:delMod(xi.mod.MEVA, raise)

            return rate
        end

        -- The actor's magic accuracy for fed(0), measured with the server's own function: against a magic evasion
        -- that puts the rate between 60% and 90%, the rate is 75 + accuracy - evasion - 4 per level of difference.
        local function measureAccuracy(actor, rankMultiplier, element)
            local kept     = mob:getMod(xi.mod.MEVA)
            local levelGap = math.max(mob:getMainLvl() - actor:getMainLvl(), 0)
            local accuracy = nil

            for evasion = 0, 1000, 10 do
                mob:setMod(xi.mod.MEVA, evasion)
                local rate = stockRate(actor, mob, fed(0, element))
                if rate >= 0.6 and rate <= 0.9 then
                    accuracy = math.floor(rate * 100 + 0.5) - 75 + math.floor(evasion * rankMultiplier) + 4 * levelGap
                    break
                end
            end

            mob:setMod(xi.mod.MEVA, kept)
            assert(accuracy ~= nil, 'could not measure the magic accuracy')

            return accuracy
        end

        -- The hit rate in percent. The era rule has the level penalty in the evasion; the server's own rule takes it
        -- off after the halving.
        local function ruleRate(accuracy, evasion, afterHalving)
            local rate = accuracy - evasion + 25
            if rate < 0 then
                rate = math.floor(rate / 2)
            end

            return utils.clamp(50 + rate - afterHalving, 5, 95)
        end

        local function assertRate(got, want, what)
            assert(math.abs(got * 100 - want) < 0.0001, string.format('%s: expected %.2f%%, got %.2f%%', what, want, got * 100))
        end

        setup(function()
            local _, upstream = moduleTest.overrideAndUpstream('xi.combat.magicHitRate.getMagicHitRate', modulePath)
            stockRate = upstream

            caster = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BLM, level = 75 })
            caster:capAllSkills()
            mob = caster.entities:moveTo('Forest_Hare')
            mob:spawn()
        end)

        it('is installed exactly when the switch is on', function()
            if switchedOn then
                moduleTest.assertOverridesApplied(modulePath)
            else
                for _, name in ipairs({ 'xi.combat.magicHitRate.calculateResistRate', 'xi.combat.magicHitRate.getMagicHitRate', 'xi.data.levelCorrection.isLevelCorrectedZone' }) do
                    local installed = moduleTest.overrideAndUpstream(name, modulePath)
                    assert(installed == nil, string.format('the switch is off but the override of %s is installed', name))
                end
            end
        end)

        it('raises a level 75 monster to the curve for the check, and puts it back', function()
            prepare(75, 0)

            for _, name in ipairs({ 'calculateResistRate', 'getMagicHitRate' }) do
                local seen = watch(function()
                    return xi.combat.magicHitRate[name](caster, mob, fed(0))
                end)

                assert(seen.meva == (switchedOn and 262 or 225), string.format('%s: the check saw %d magic evasion', name, seen.meva))
                assert(seen.zoneCorrected == true, string.format('%s: the zone check changed for a monster of the caster\'s level', name))
                assert(mob:getMod(xi.mod.MEVA) == 225, string.format('%s: %d magic evasion left after the check', name, mob:getMod(xi.mod.MEVA)))
            end
        end)

        it('lets a monster\'s own magic evasion prevail', function()
            local cases =
            {
                -- { what, how the modifier is changed, by or to how much, magic evasion during the check with the switch on }
                { 'ordinary',                           false,       0, 262 },
                { 'magic evasion down 30',              'addMod',  -30, 232 },
                { 'set above the curve (380)',          'setMod',  380, 380 },
                { 'raised above the curve (+95)',       'addMod',   95, 320 },
                { 'raised between cap and curve (+30)', 'addMod',   30, 262 },
                { 'set exactly on the curve',           'setMod',  262, 262 },
                { 'set far below (25)',                 'setMod',   25,  62 },
            }

            for _, case in ipairs(cases) do
                prepare(75, 0)
                if case[2] then
                    mob[case[2]](mob, xi.mod.MEVA, case[3])
                end

                local before = mob:getMod(xi.mod.MEVA)
                local seen   = watch(function()
                    return xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(0))
                end)

                local want = switchedOn and case[4] or before
                assert(seen.meva == want, string.format('%s: the check saw %d magic evasion, expected %d', case[1], seen.meva, want))
                assert(mob:getMod(xi.mod.MEVA) == before, string.format('%s: %d magic evasion left after the check, %d before', case[1], mob:getMod(xi.mod.MEVA), before))
            end
        end)

        it('gives a monster at or below the caster\'s level the curve and nothing else', function()
            for _, level in ipairs({ 50, 61, 70, 75 }) do
                prepare(level, 0)

                local _, aboveTable = xi.eraMagic.mobMagicEvasion(level)
                for bonusMacc = -160, 80, 9 do
                    local got = xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(bonusMacc))

                    mob:addMod(xi.mod.MEVA, switchedOn and aboveTable or 0)
                    local want = stockRate(caster, mob, fed(bonusMacc))
                    mob:delMod(xi.mod.MEVA, switchedOn and aboveTable or 0)

                    assert(got == want, string.format('level %d, bonus %d: expected %.2f, got %.2f', level, bonusMacc, want, got))
                end
            end
        end)

        it('counts the level penalty inside the accuracy difference for a monster 3 levels up', function()
            for _, rankCase in ipairs({ { 0, 1 }, { 2, 1.049 }, { -3, 0.95 } }) do
                prepare(78, rankCase[1])

                local accuracy = measureAccuracy(caster, rankCase[2])
                local seen     = watch(function()
                    return xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(0))
                end)

                if switchedOn then
                    assert(seen.meva == 276 + 12, string.format('rank %d: the check saw %d magic evasion, expected 288', rankCase[1], seen.meva))
                    assert(seen.zoneCorrected == false, 'the server\'s own level term was not switched off for the check')
                else
                    assert(seen.meva == 240, string.format('rank %d: the check saw %d magic evasion, expected 240', rankCase[1], seen.meva))
                    assert(seen.zoneCorrected == true, 'the zone check changed with the switch off')
                end

                assert(mob:getMod(xi.mod.MEVA) == 240, string.format('%d magic evasion left after the check', mob:getMod(xi.mod.MEVA)))
                assert(xi.data.levelCorrection.isLevelCorrectedZone(caster) == true, 'the zone check did not come back after the check')

                local halfSlope = 0
                local fullSlope = 0
                for bonusMacc = -accuracy + 120, -accuracy + 420 do
                    local got  = xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(bonusMacc))
                    local want = ruleRate(accuracy + bonusMacc, math.floor((276 + 12) * rankCase[2]), 0)
                    if not switchedOn then
                        want = ruleRate(accuracy + bonusMacc, math.floor(240 * rankCase[2]), 12)
                    end

                    assertRate(got, want, string.format('rank %d, accuracy %d', rankCase[1], accuracy + bonusMacc))

                    if got > 0.38 and got < 0.5 then
                        halfSlope = halfSlope + 1
                    elseif got > 0.5 and got < 0.95 then
                        fullSlope = fullSlope + 1
                    end
                end

                -- Between 38% and 50% a point of accuracy is worth half a point of hit rate (two accuracy values per
                -- percent), above 50% a whole one. The server's own placement has a whole one from 38%.
                if switchedOn then
                    assert(halfSlope >= 22 and halfSlope <= 24, string.format('rank %d: %d accuracy values between 38%% and 50%%', rankCase[1], halfSlope))
                else
                    assert(halfSlope >= 11 and halfSlope <= 12, string.format('rank %d: %d accuracy values between 38%% and 50%%', rankCase[1], halfSlope))
                end

                assert(fullSlope == 44, string.format('rank %d: %d accuracy values between 50%% and 95%%', rankCase[1], fullSlope))
            end
        end)

        it('helps a low level caster below 50% against a higher monster under level 61', function()
            prepare(56, 0)
            local low = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BLM, level = 50 })
            low:capAllSkills()

            -- Accuracy 153 lands 42% of the time, 34% by the server's own rule.
            local accuracy = measureAccuracy(low, 1)
            local example  = xi.combat.magicHitRate.getMagicHitRate(low, mob, fed(153 - accuracy))
            assertRate(example, switchedOn and 42 or 34, 'accuracy 153 against a level 56 monster from level 50')

            for bonusMacc = -200, 100, 7 do
                local got   = xi.combat.magicHitRate.getMagicHitRate(low, mob, fed(bonusMacc))
                local stock = stockRate(low, mob, fed(bonusMacc))

                if not switchedOn or stock >= 0.5 then
                    assert(got == stock, string.format('bonus %d: expected the server\'s own %.2f, got %.2f', bonusMacc, stock, got))
                else
                    assert(got >= stock and got <= stock + 0.12 + 0.0001, string.format('bonus %d: %.2f against the server\'s own %.2f', bonusMacc, got, stock))
                end
            end
        end)

        it('reproduces rows of era resist tests', function()
            local rows =
            {
                -- { what, monster level, element, resistance rank, its multiplier, magic accuracy, percent on, percent off }
                { 'level 66 worm, Water with a staff (2006)', 66, xi.element.WATER, -2, 0.96019, 169, 42, 50 },
                { 'level 66 worm, Water without (2006)',      66, xi.element.WATER, -2, 0.96019, 139, 27, 35 },
                { 'level 76 crab, Paralyze (2009)',           76, xi.element.ICE,   -3, 0.95,    217, 43, 70 },
            }

            for _, row in ipairs(rows) do
                prepare(row[2], row[4], row[3])

                local accuracy = measureAccuracy(caster, row[5], row[3])
                local got      = xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(row[6] - accuracy, row[3]))
                assertRate(got, switchedOn and row[7] or row[8], row[1])
            end
        end)

        it('never counts the level penalty twice when the zone check keeps answering yes', function()
            prepare(78, 0)

            -- As if this file's override of the zone check were not in place (the server's file reloaded, a stub):
            -- the server subtracts its own level term, so only the curve may be added.
            for bonusMacc = -160, 80, 9 do
                local seen = withZoneCheck(true, function()
                    return watch(function()
                        return xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(bonusMacc))
                    end)
                end)

                mob:addMod(xi.mod.MEVA, switchedOn and 36 or 0)
                local want = withZoneCheck(true, function()
                    return stockRate(caster, mob, fed(bonusMacc))
                end)

                mob:delMod(xi.mod.MEVA, switchedOn and 36 or 0)

                assert(seen.meva == (switchedOn and 276 or 240), string.format('bonus %d: the check saw %d magic evasion', bonusMacc, seen.meva))
                assert(seen.result == want, string.format('bonus %d: expected %.2f, got %.2f', bonusMacc, want, seen.result))
                assert(mob:getMod(xi.mod.MEVA) == 240, string.format('%d magic evasion left after the check', mob:getMod(xi.mod.MEVA)))
            end

            -- And the next ordinary check carries the penalty in the evasion again.
            local after = watch(function()
                return xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(0))
            end)

            assert(after.meva == (switchedOn and 288 or 240), string.format('the next check saw %d magic evasion', after.meva))
        end)

        it('adds nothing for level where the zone is not level corrected', function()
            -- With the 2013 weapon skill rules switched on, only listed zones are level corrected. King Ranperre's
            -- Tomb is not one of them (scripts/data/level_correction.lua).
            local _, stockZoneCheck = moduleTest.overrideAndUpstream('xi.data.levelCorrection.isLevelCorrectedZone', modulePath)
            local keptCaster        = caster
            local keptMob           = mob
            xi.test.world:setSetting('main.USE_ADOULIN_WEAPON_SKILL_CHANGES', true)

            caster = xi.test.world:spawnPlayer({ zone = xi.zone.KING_RANPERRES_TOMB, job = xi.job.BLM, level = 75 })
            caster:capAllSkills()
            mob = caster.entities:moveTo('Carrion_Worm')
            mob:spawn()

            local ok, message = pcall(function()
                assert(stockZoneCheck(caster) == false, 'King Ranperre\'s Tomb is level corrected: pick another zone for this test')
                prepare(78, 0)

                for bonusMacc = -160, 80, 9 do
                    local seen = watch(function()
                        return xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(bonusMacc))
                    end)

                    -- The curve only; the server's own level term does not apply here either.
                    mob:addMod(xi.mod.MEVA, switchedOn and 36 or 0)
                    local want = stockRate(caster, mob, fed(bonusMacc))
                    mob:delMod(xi.mod.MEVA, switchedOn and 36 or 0)

                    assert(seen.meva == (switchedOn and 276 or 240), string.format('bonus %d: the check saw %d magic evasion', bonusMacc, seen.meva))
                    assert(seen.zoneCorrected == false, 'the zone check answered yes')
                    assert(seen.result == want, string.format('bonus %d: expected %.2f, got %.2f', bonusMacc, want, seen.result))
                end
            end)

            caster = keptCaster
            mob    = keptMob
            assert(ok, tostring(message))
        end)

        it('treats a trust and a pet as the caster like any caster', function()
            prepare(78, 0)

            local master = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.SMN, level = 70 })
            xi.test.world:setSetting('main.ENABLE_TRUST_CASTING', 1)
            master:addSpell(xi.magic.spell.KUPIPI)
            master.actions:useSpell(master, xi.magic.spell.KUPIPI)
            xi.test.world:tickEntity(master)
            xi.test.world:skipTime(10)

            local casters = {}
            for _, member in ipairs(master:getPartyWithTrusts()) do
                if member:isTrust() and not member:isSquadMate() then
                    casters.trust = member
                end
            end

            master:spawnPet(xi.petId.CARBUNCLE)
            casters.pet = master:getPet()
            assert(casters.trust ~= nil and casters.pet ~= nil, 'no trust or no pet')

            for what, actor in pairs(casters) do
                local levelGap = 78 - actor:getMainLvl()
                assert(levelGap > 0, string.format('the %s is not below the monster', what))

                for bonusMacc = 0, 400, 25 do
                    local seen = watch(function()
                        return xi.combat.magicHitRate.getMagicHitRate(actor, mob, fed(bonusMacc))
                    end)

                    if switchedOn then
                        local want = rateWithEvasionRaised(actor, 36 + 4 * levelGap, bonusMacc)
                        assert(seen.meva == 276 + 4 * levelGap, string.format('%s: the check saw %d magic evasion', what, seen.meva))
                        assert(seen.result == want, string.format('%s, bonus %d: expected %.2f, got %.2f', what, bonusMacc, want, seen.result))
                    else
                        local want = stockRate(actor, mob, fed(bonusMacc))
                        assert(seen.meva == 240 and seen.result == want, string.format('%s, bonus %d: not the server\'s own result', what, bonusMacc))
                    end
                end
            end
        end)

        it('puts everything back when the server\'s function fails', function()
            prepare(78, 0)

            for _, name in ipairs({ 'calculateResistRate', 'getMagicHitRate' }) do
                local realModifier = xi.data.element.getElementalMEVAModifier
                xi.data.element.getElementalMEVAModifier = function()
                    error('forced failure')
                end

                local ok, message = pcall(xi.combat.magicHitRate[name], caster, mob, fed(0))
                xi.data.element.getElementalMEVAModifier = realModifier

                assert(not ok and string.find(tostring(message), 'forced failure', 1, true), string.format('%s: the failure was not passed on', name))
                assert(mob:getMod(xi.mod.MEVA) == 240, string.format('%s: %d magic evasion left after a failed check', name, mob:getMod(xi.mod.MEVA)))
                assert(xi.data.levelCorrection.isLevelCorrectedZone(caster) == true, string.format('%s: the zone check did not come back after a failed check', name))
            end
        end)

        it('leaves a player, a squad mate and a trust as the target alone', function()
            prepare(50, 0)

            local saveMate  = rawget(_G, 'SaveSquadMate')
            local spawnMate = rawget(_G, 'SpawnSquadMate')
            assert(type(saveMate) == 'function' and type(spawnMate) == 'function', 'the squad module functions are missing')

            local owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.SMN, level = 70 })
            local id    = saveMate(owner:getID(), 1, { name = 'Evamate', race = xi.race.HUME_M, face = 0, nation = 0, mjob = xi.job.WHM, sjob = 0, template = 0 })
            assert(id ~= nil and id > 0, 'no squad record')

            local mate = spawnMate(owner, { id = id, mjob = xi.job.WHM, sjob = 0, mlevel = 70, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
            assert(mate ~= nil, 'the squad mate was not spawned')

            local caller = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.SMN, level = 70 })
            xi.test.world:setSetting('main.ENABLE_TRUST_CASTING', 1)
            caller:addSpell(xi.magic.spell.KUPIPI)
            caller.actions:useSpell(caller, xi.magic.spell.KUPIPI)
            xi.test.world:tickEntity(caller)
            xi.test.world:skipTime(10)

            local targets = { player = owner, ['squad mate'] = mate }
            for _, member in ipairs(caller:getPartyWithTrusts()) do
                if member:isTrust() and not member:isSquadMate() then
                    targets.trust = member
                end
            end

            assert(targets.trust ~= nil, 'no trust was called')

            -- A level 50 monster casts on each of them. They are 20 levels above it, so the server's own level term
            -- counts for the trust (not for the player and the squad mate), and stays where the server has it.
            for what, target in pairs(targets) do
                local before = target:getMod(xi.mod.MEVA)
                for bonusMacc = -100, 300, 25 do
                    local got  = xi.combat.magicHitRate.getMagicHitRate(mob, target, fed(bonusMacc))
                    local want = stockRate(mob, target, fed(bonusMacc))
                    assert(got == want, string.format('%s, bonus %d: expected %.2f, got %.2f', what, bonusMacc, want, got))
                end

                xi.combat.magicHitRate.calculateResistRate(mob, target, fed(0))
                assert(target:getMod(xi.mod.MEVA) == before, string.format('%s: the magic evasion changed', what))
            end
        end)

        it('answers the zone check as usual outside a resist check', function()
            local _, stockZoneCheck = moduleTest.overrideAndUpstream('xi.data.levelCorrection.isLevelCorrectedZone', modulePath)
            prepare(78, 0)

            for _, adoulinRules in ipairs({ false, true }) do
                xi.test.world:setSetting('main.USE_ADOULIN_WEAPON_SKILL_CHANGES', adoulinRules)

                assert(xi.data.levelCorrection.isLevelCorrectedZone(caster) == stockZoneCheck(caster), 'the zone check differs before a resist check')
                xi.combat.magicHitRate.calculateResistRate(caster, mob, fed(0))
                assert(xi.data.levelCorrection.isLevelCorrectedZone(caster) == stockZoneCheck(caster), 'the zone check differs after a resist check')
            end
        end)

        it('keeps the server\'s own level term for a check that runs inside a monster check', function()
            -- A level 50 player casts on a level 70 trust: the server takes 4 per level off for a trust. That check is
            -- made once by itself and once from inside a check on a level 78 monster, which carries its penalty in
            -- the evasion and has the server's own term switched off.
            local low   = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BLM, level = 50 })
            local owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.SMN, level = 70 })
            low:capAllSkills()
            xi.test.world:setSetting('main.ENABLE_TRUST_CASTING', 1)
            owner:addSpell(xi.magic.spell.KUPIPI)
            owner.actions:useSpell(owner, xi.magic.spell.KUPIPI)
            xi.test.world:tickEntity(owner)
            xi.test.world:skipTime(10)

            local trust = nil
            for _, member in ipairs(owner:getPartyWithTrusts()) do
                if member:isTrust() and not member:isSquadMate() then
                    trust = member
                end
            end

            assert(trust ~= nil, 'no trust was called')
            prepare(78, 0)

            local outerAlone    = xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(-60))
            local levelTermSeen = false
            for bonusMacc = -100, 300, 20 do
                local alone        = xi.combat.magicHitRate.getMagicHitRate(low, trust, fed(bonusMacc))
                local realModifier = xi.data.element.getElementalMEVAModifier
                local inside       = nil
                xi.data.element.getElementalMEVAModifier = function(element)
                    if inside == nil then
                        inside = false -- (the check below comes through here as well)
                        inside = xi.combat.magicHitRate.getMagicHitRate(low, trust, fed(bonusMacc))
                    end

                    return realModifier(element)
                end

                local ok, message = pcall(xi.combat.magicHitRate.getMagicHitRate, caster, mob, fed(-60))
                xi.data.element.getElementalMEVAModifier = realModifier

                assert(ok, string.format('the check failed: %s', tostring(message)))
                assert(message == outerAlone, string.format('bonus %d: the monster check gave %s, %.2f by itself', bonusMacc, tostring(message), outerAlone))
                assert(inside == alone, string.format('bonus %d: %.2f by itself, %s inside a monster check', bonusMacc, alone, tostring(inside)))

                local withoutTerm = withZoneCheck(false, function()
                    return stockRate(low, trust, fed(bonusMacc))
                end)

                levelTermSeen = levelTermSeen or withoutTerm ~= alone
            end

            assert(levelTermSeen, 'the level term never showed in this test: it proves nothing')
        end)

        it('hands a check without an actor to the server as it is', function()
            prepare(78, 0)

            -- Nothing resists an action without an element; the server answers before it needs the actor.
            local none = { magicalElement = xi.element.NONE }
            assert(xi.combat.magicHitRate.calculateResistRate(nil, mob, none) == 1, 'the resist roll without an actor')
            assert(xi.combat.magicHitRate.getMagicHitRate(nil, mob, none) == 1, 'the hit rate without an actor')
            assert(mob:getMod(xi.mod.MEVA) == 240, string.format('%d magic evasion left after the check', mob:getMod(xi.mod.MEVA)))
        end)

        -- (A monster's own pet as the target is not covered: it needs a pet-owning monster family in the test zone.
        -- It is object type MOB like a charmed monster.)
        it('counts a charmed monster as a monster', function()
            prepare(75, 0)

            local charmer = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BST, level = 75 })
            charmer:charm(mob, 600)
            local charmed = mob:isCharmed()
            local before  = mob:getMod(xi.mod.MEVA)
            local ok, seen = pcall(watch, function()
                return xi.combat.magicHitRate.getMagicHitRate(caster, mob, fed(0))
            end)

            local after = mob:getMod(xi.mod.MEVA)
            mob:uncharm()

            assert(charmed, 'the monster was not charmed')
            assert(ok, string.format('the check failed: %s', tostring(seen)))
            assert(before == 225, string.format('a charmed level 75 monster has %d magic evasion', before))
            assert(seen.meva == (switchedOn and 262 or 225), string.format('the check saw %d magic evasion', seen.meva))
            assert(after == before, string.format('%d magic evasion left after the check', after))
        end)
    end)
end)
