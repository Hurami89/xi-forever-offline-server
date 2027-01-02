-----------------------------------
-- XI: Forever Offline: era elemental magic damage (main.ERA_ELEMENTAL_MAGIC_DAMAGE).
-- Covers: modules/custom/lua/era_elemental_magic_damage.lua
--
-- The numbers are era measurements: 30 cells of the printed January 2007 damage table (Hunter's Bible 2nd, p. 392:
-- six spells at five INT values, Magic Attack Bonus +42), the measured -ga and tier I damage caps and the measured
-- tier I floors against a higher INT. The era value of every spell is also worked out here, apart from the module,
-- from the server's own table and the 18 era corrections.
-- Off is guaranteed by the loader, which installs no override when the key is not 1. The module reads its key when
-- the server loads, so the "off" branches below run only when the suite is started with the key at 0.
-----------------------------------
local moduleTest = require('scripts.tests.helpers.modules')

local modulePath = 'modules/custom/lua/era_elemental_magic_damage.lua'
local setting    = xi.settings.main.ERA_ELEMENTAL_MAGIC_DAMAGE
local switchedOn = setting == 1 or setting == true
local spell      = xi.magic.spell

describe('Era elemental magic damage', function()
    -- The 18 values in which the era differs from the server's old-formula table.
    local corrections =
    {
        [spell.STONEGA    ] = { threshold =  35 },
        [spell.WATERGA    ] = { threshold =  46 },
        [spell.AEROGA     ] = { threshold =  60 },
        [spell.FIRAGA     ] = { threshold =  78 },
        [spell.BLIZZAGA   ] = { threshold =  95 },
        [spell.THUNDAGA   ] = { threshold = 113 },
        [spell.STONEGA_II ] = { threshold = 113 },
        [spell.WATERGA_II ] = { threshold = 133 },
        [spell.AEROGA_II  ] = { threshold = 155 },
        [spell.FIRAGA_II  ] = { threshold = 178 },
        [spell.BLIZZAGA_II] = { threshold = 210 },
        [spell.THUNDAGA_II] = { multiplier = 1.5 },
        [spell.FREEZE     ] = { base = 526 },
        [spell.TORNADO    ] = { base = 552 }, -- (as the server has it)
        [spell.QUAKE      ] = { base = 577 },
        [spell.BURST      ] = { base = 603 },
        [spell.FLOOD      ] = { base = 630 },
        [spell.FLARE      ] = { base = 657 },
    }

    -- The covered spells by family: { names, tiers, how many of the tiers stop the loss to a higher INT }.
    local families =
    {
        { { 'STONE', 'WATER', 'AERO', 'FIRE', 'BLIZZARD', 'THUNDER' },           { '', '_II', '_III', '_IV' }, 2 },
        { { 'STONEGA', 'WATERGA', 'AEROGA', 'FIRAGA', 'BLIZZAGA', 'THUNDAGA' },  { '', '_II', '_III' },        2 },
        { { 'FREEZE', 'TORNADO', 'QUAKE', 'BURST', 'FLOOD', 'FLARE' },           { '', '_II' },                0 },
    }

    -- [spellId] = { base, multiplier, threshold, lossStops }: the server's old-formula columns (4 = base value,
    -- 5 = multiplier, 7 = threshold; their names are local to damage_spell.lua) with the corrections on top.
    local rows     = {}
    local rowCount = 0
    for _, family in ipairs(families) do
        for _, name in ipairs(family[1]) do
            for tier, suffix in ipairs(family[2]) do
                local spellId  = spell[string.format('%s%s', name, suffix)]
                local stockRow = xi.spells.damage.pTable[spellId]
                local fix      = corrections[spellId] or {}

                rows[spellId] =
                {
                    base       = fix.base or stockRow[4],
                    multiplier = fix.multiplier or stockRow[5],
                    threshold  = fix.threshold or stockRow[7],
                    lossStops  = tier <= family[3] and spellId ~= spell.THUNDAGA_II,
                }

                rowCount = rowCount + 1
            end
        end
    end

    -- The era base damage from a row, written apart from the module's own function.
    local function eraValue(spellId, statDiff)
        local row = rows[spellId]
        if statDiff >= 0 then
            local counted = math.min(statDiff, 3 * row.threshold)
            local atFull  = math.min(counted, row.threshold)

            return row.base + math.floor(atFull * row.multiplier) + math.floor((counted - atFull) * row.multiplier / 2)
        end

        local loss = math.ceil(-statDiff * (row.multiplier - 0.5))
        if row.lossStops then
            loss = math.min(loss, math.floor(row.threshold / 5))
        end

        return row.base - loss
    end

    describe('the era formula', function()
        it('reproduces the printed 2007 table (target INT 5, caster INT 79 to 99, Magic Attack Bonus +42)', function()
            local printed =
            {
                { spell.THUNDER,      {  190,  195,  200,  203,  207 } },
                { spell.THUNDER_II,   {  357,  364,  372,  379,  386 } },
                { spell.THUNDER_III,  {  647,  657,  668,  678,  690 } },
                { spell.THUNDER_IV,   {  978,  992, 1006, 1020, 1035 } },
                { spell.THUNDAGA_III, { 1147, 1157, 1168, 1178, 1189 } },
                { spell.BURST_II,     { 1218, 1232, 1246, 1260, 1275 } },
            }

            for _, row in ipairs(printed) do
                for step, damage in ipairs(row[2]) do
                    local statDiff = 79 + 5 * (step - 1) - 5
                    local got      = math.floor(xi.eraMagic.baseDamage(row[1], statDiff) * 142 / 100)
                    assert(got == damage, string.format('spell %d at INT difference %d: expected %d, got %d', row[1], statDiff, damage, got))
                end
            end

            -- The base values under the first row.
            local thunder = { 134, 138, 141, 143, 146 }
            for step, base in ipairs(thunder) do
                assert(xi.eraMagic.baseDamage(spell.THUNDER, 74 + 5 * (step - 1)) == base, string.format('Thunder base at step %d', step))
            end
        end)

        it('stops at base + 2 x threshold from an INT difference of 3 x threshold (measured caps)', function()
            local caps =
            {
                -- { spell, threshold, measured cap }
                { spell.STONEGA,      35, 126 },
                { spell.WATERGA,      46, 166 },
                { spell.AEROGA,       60, 213 },
                { spell.FIRAGA,       78, 276 },
                { spell.BLIZZAGA,     95, 335 },
                { spell.THUNDAGA,    113, 398 },
                { spell.STONEGA_II,  113, 427 },
                { spell.WATERGA_II,  133, 498 },
                { spell.AEROGA_II,   155, 576 },
                { spell.FIRAGA_II,   178, 668 },
                { spell.BLIZZAGA_II, 210, 770 },
                { spell.STONE,        16,  42 },
                { spell.WATER,        25,  66 },
                { spell.AERO,         35,  95 },
                { spell.FIRE,         46, 127 },
                { spell.BLIZZARD,     60, 166 },
                { spell.THUNDER,      78, 216 },
            }

            for _, row in ipairs(caps) do
                local atCap  = xi.eraMagic.baseDamage(row[1], 3 * row[2])
                local beyond = xi.eraMagic.baseDamage(row[1], 3 * row[2] + 50)
                local before = xi.eraMagic.baseDamage(row[1], 3 * row[2] - 2)
                assert(atCap == row[3], string.format('spell %d: expected the cap %d, got %d', row[1], row[3], atCap))
                assert(beyond == row[3], string.format('spell %d: %d past the cap, expected %d', row[1], beyond, row[3]))
                assert(before == row[3] - 1, string.format('spell %d: %d two points before the cap, expected %d', row[1], before, row[3] - 1))
            end
        end)

        it('loses (multiplier - 0.5) per point to a higher INT, down to the measured floors', function()
            local floors =
            {
                { spell.STONE,       7 },
                { spell.WATER,      11 },
                { spell.AERO,       18 },
                { spell.FIRE,       26 },
                { spell.BLIZZARD,   34 },
                { spell.THUNDER,    45 },
                { spell.STONE_II,   59 },
                { spell.STONEGA,    49 },
            }

            for _, row in ipairs(floors) do
                local got = xi.eraMagic.baseDamage(row[1], -200)
                assert(got == row[2], string.format('spell %d: expected the floor %d, got %d', row[1], row[2], got))
            end

            local examples =
            {
                -- { spell, INT difference, base damage }
                { spell.STONE,        -5,   7 }, -- 2.5 lost, rounded to 3
                { spell.STONE,        -1,   9 },
                { spell.THUNDER,     -20,  50 },
                { spell.FIRE_IV,     -20, 442 }, -- no floor: 1.5 per point
                { spell.STONE_IV,    -20, 351 },
                { spell.STONE_III,   -21, 189 }, -- no floor: 1 per point
                { spell.THUNDAGA_II, -100, 292 }, -- multiplier 1.5, no floor
                { spell.FLARE,       -10, 642 },
            }

            for _, row in ipairs(examples) do
                local got = xi.eraMagic.baseDamage(row[1], row[2])
                assert(got == row[3], string.format('spell %d at INT difference %d: expected %d, got %d', row[1], row[2], row[3], got))
            end
        end)

        it('uses the measured Ancient Magic base values, and Thundaga II at 1.5 per point', function()
            local bases =
            {
                { spell.FREEZE,  526 },
                { spell.TORNADO, 552 },
                { spell.QUAKE,   577 },
                { spell.BURST,   603 },
                { spell.FLOOD,   630 },
                { spell.FLARE,   657 },
            }

            for _, row in ipairs(bases) do
                local got = xi.eraMagic.baseDamage(row[1], 0)
                assert(got == row[2], string.format('spell %d: expected the base value %d, got %d', row[1], row[2], got))
            end

            assert(xi.eraMagic.baseDamage(spell.FLARE_II, 0) == 710, 'Flare II base value')
            assert(xi.eraMagic.baseDamage(spell.THUNDAGA_II, 20) == 422, 'Thundaga II at an INT difference of 20')
        end)

        it('has the server\'s old-formula values for all 54 spells, except the 18 era corrections', function()
            assert(rowCount == 54, string.format('expected 54 covered spells, got %d', rowCount))

            for spellId, row in pairs(rows) do
                local atZero      = xi.eraMagic.baseDamage(spellId, 0)
                local atThreshold = xi.eraMagic.baseDamage(spellId, row.threshold)
                local justPast    = xi.eraMagic.baseDamage(spellId, row.threshold + 2)
                local farBelow    = xi.eraMagic.baseDamage(spellId, -1000)
                local fullRate    = math.floor(row.threshold * row.multiplier)

                -- Base value; full rate up to the threshold; half rate right after it; the loss and where it stops.
                assert(atZero == row.base, string.format('spell %d: base value %s, expected %d', spellId, tostring(atZero), row.base))
                assert(atThreshold == row.base + fullRate, string.format('spell %d: %d at its threshold %d, expected %d', spellId, atThreshold, row.threshold, row.base + fullRate))
                assert(justPast == atThreshold + math.floor(row.multiplier), string.format('spell %d: %d two points past its threshold, expected %d', spellId, justPast, atThreshold + math.floor(row.multiplier)))

                if row.lossStops then
                    assert(farBelow == row.base - math.floor(row.threshold / 5), string.format('spell %d: floor %d, expected %d', spellId, farBelow, row.base - math.floor(row.threshold / 5)))
                else
                    assert(farBelow == row.base - 1000 * (row.multiplier - 0.5), string.format('spell %d: %d at -1000, expected no floor', spellId, farBelow))
                end
            end

            -- Nothing else in the server's table is covered.
            for spellId in pairs(xi.spells.damage.pTable) do
                if rows[spellId] == nil then
                    assert(xi.eraMagic.baseDamage(spellId, 0) == nil, string.format('spell %d is covered', spellId))
                end
            end
        end)
    end)

    describe('base damage of a cast', function()
        local player
        local mate
        local mob
        local stock -- the server's own function, under every override

        -- The module's value with the switch on, the server's own with it off.
        local function expected(caster, target, spellId, additions)
            local statDiff = caster:getStat(xi.mod.INT) - target:getStat(xi.mod.INT)
            if
                switchedOn and
                rows[spellId] and
                (caster:isPC() or caster:isSquadMate())
            then
                return eraValue(spellId, statDiff) + additions
            end

            return stock(caster, target, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)
        end

        local function cast(caster, target, spellId)
            return xi.spells.damage.calculateBaseDamage(caster, target, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)
        end

        -- Gives the caster the INT for this INT difference to the target.
        local function setStatDiff(caster, target, statDiff)
            caster:addMod(xi.mod.INT, statDiff - (caster:getStat(xi.mod.INT) - target:getStat(xi.mod.INT)))
            assert(caster:getStat(xi.mod.INT) - target:getStat(xi.mod.INT) == statDiff, string.format('could not set an INT difference of %d', statDiff))
        end

        setup(function()
            local _, upstream = moduleTest.overrideAndUpstream('xi.spells.damage.calculateBaseDamage', modulePath)
            stock = upstream

            player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BLM, level = 75 })
            mob    = player.entities:moveTo('Forest_Hare')
            mob:spawn()
            mob:addMod(xi.mod.INT, 60) -- room for a caster with less INT than its target

            -- A squad mate as the game makes one (modules/custom/cpp/squad.cpp).
            local saveMate  = rawget(_G, 'SaveSquadMate')
            local spawnMate = rawget(_G, 'SpawnSquadMate')
            assert(type(saveMate) == 'function' and type(spawnMate) == 'function', 'the squad module functions are missing')

            local record = { name = 'Eramate', race = xi.race.HUME_M, face = 0, nation = 0, mjob = xi.job.BLM, sjob = 0, template = 0 }
            local id     = saveMate(player:getID(), 1, record)
            assert(id ~= nil and id > 0, 'no squad record')

            mate = spawnMate(player, { id = id, mjob = xi.job.BLM, sjob = 0, mlevel = 75, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
            assert(mate ~= nil, 'the squad mate was not spawned')
            xi.test.world:tickEntity(player)
        end)

        it('is installed exactly when the switch is on', function()
            if switchedOn then
                moduleTest.assertOverridesApplied(modulePath)
            else
                local installed = moduleTest.overrideAndUpstream('xi.spells.damage.calculateBaseDamage', modulePath)
                assert(installed == nil, 'the switch is off but the override is installed')
            end
        end)

        it('gives a player the printed 2007 values at the printed INT difference', function()
            setStatDiff(player, mob, 74)

            local printed = { [spell.THUNDER] = 134, [spell.THUNDER_II] = 252, [spell.THUNDER_III] = 456, [spell.THUNDER_IV] = 689, [spell.THUNDAGA_III] = 808, [spell.BURST_II] = 858 }
            for spellId, base in pairs(printed) do
                local got = cast(player, mob, spellId)
                assert(got == expected(player, mob, spellId, 0), string.format('spell %d: expected %d, got %d', spellId, expected(player, mob, spellId, 0), got))

                if switchedOn then
                    assert(got == base, string.format('spell %d: expected the era value %d, got %d', spellId, base, got))
                end
            end
        end)

        it('gives a player with less INT than the target the era loss and floor', function()
            setStatDiff(player, mob, -20)

            local values = { [spell.STONE] = 7, [spell.THUNDER] = 50, [spell.FIRE_IV] = 442, [spell.STONE_IV] = 351 }
            for spellId, base in pairs(values) do
                local got = cast(player, mob, spellId)
                assert(got == expected(player, mob, spellId, 0), string.format('spell %d: expected %d, got %d', spellId, expected(player, mob, spellId, 0), got))

                if switchedOn then
                    assert(got == base, string.format('spell %d: expected the era value %d, got %d', spellId, base, got))
                end
            end
        end)

        it('gives a squad mate the same value as a player', function()
            setStatDiff(player, mob, 40)
            setStatDiff(mate, mob, 40)

            for _, spellId in ipairs({ spell.FIRE_III, spell.THUNDER_IV, spell.STONEGA_II, spell.FREEZE, spell.QUAKE_II }) do
                local asPlayer = cast(player, mob, spellId)
                local asMate   = cast(mate, mob, spellId)
                assert(asMate == asPlayer, string.format('spell %d: player %d, squad mate %d', spellId, asPlayer, asMate))
                assert(asMate == expected(mate, mob, spellId, 0), string.format('spell %d: expected %d, got %d', spellId, expected(mate, mob, spellId, 0), asMate))
            end
        end)

        it('leaves a monster caster on the server\'s own value', function()
            for _, spellId in ipairs({ spell.FIRE_III, spell.THUNDER_IV, spell.STONEGA_II, spell.FLARE, spell.THUNDAGA_II }) do
                local got  = cast(mob, player, spellId)
                local want = stock(mob, player, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)
                assert(got == want, string.format('spell %d cast by a monster: expected %d, got %d', spellId, want, got))
            end

            -- The monster keeps the server's base value of 552 for Flare, a player gets the measured 657.
            setStatDiff(mob, player, 0)
            assert(cast(mob, player, spell.FLARE) == 552, 'a monster\'s Flare base value changed')
        end)

        it('leaves an ordinary trust and an automaton on the server\'s own value', function()
            local owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.PUP, level = 75 })
            xi.test.world:setSetting('main.ENABLE_TRUST_CASTING', 1)
            owner:addSpell(spell.KUPIPI)
            owner.actions:useSpell(owner, spell.KUPIPI)
            xi.test.world:tickEntity(owner)
            xi.test.world:skipTime(10)

            local casters = {}
            for _, member in ipairs(owner:getPartyWithTrusts()) do
                if member:isTrust() and not member:isSquadMate() then
                    casters.trust = member
                end
            end

            owner:unlockAttachment(xi.item.HARLEQUIN_FRAME)
            owner:unlockAttachment(xi.item.HARLEQUIN_HEAD)
            owner:spawnPet(xi.petId.HARLEQUIN_FRAME)
            casters.automaton = owner:getPet()
            assert(casters.trust ~= nil, 'no trust was called')
            assert(casters.automaton ~= nil and casters.automaton:isAutomaton(), 'no automaton was called')

            for what, caster in pairs(casters) do
                for _, spellId in ipairs({ spell.STONE, spell.FIRE_III, spell.THUNDER_IV, spell.STONEGA_II, spell.THUNDAGA_II, spell.FLARE }) do
                    local got  = cast(caster, mob, spellId)
                    local want = stock(caster, mob, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)
                    assert(got == want, string.format('spell %d cast by the %s: expected %d, got %d', spellId, what, want, got))
                end
            end
        end)

        it('leaves spells outside the list on the server\'s own value', function()
            setStatDiff(player, mob, 40)

            for _, spellId in ipairs({ spell.STONE_V, spell.BIO_II, spell.BANISH_II, spell.GEOHELIX, spell.KATON_NI }) do
                local got  = cast(player, mob, spellId)
                local want = stock(player, mob, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)
                assert(got == want, string.format('spell %d: expected %d, got %d', spellId, want, got))
            end
        end)

        it('adds gear magic damage exactly as the server does', function()
            setStatDiff(player, mob, 40)

            for _, spellId in ipairs({ spell.STONE, spell.FIRE_III, spell.THUNDER_IV, spell.BLIZZAGA_II, spell.BURST }) do
                local eraBefore   = cast(player, mob, spellId)
                local stockBefore = stock(player, mob, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)

                player:addMod(xi.mod.MAGIC_DAMAGE, 25)
                local eraAfter   = cast(player, mob, spellId)
                local stockAfter = stock(player, mob, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)
                local want       = expected(player, mob, spellId, 25)
                player:delMod(xi.mod.MAGIC_DAMAGE, 25)

                assert(stockAfter - stockBefore == 25, string.format('spell %d: the server added %d for 25 magic damage', spellId, stockAfter - stockBefore))
                assert(eraAfter - eraBefore == 25, string.format('spell %d: %d added for 25 magic damage', spellId, eraAfter - eraBefore))
                assert(eraAfter == want, string.format('spell %d: expected %d, got %d', spellId, want, eraAfter))
            end
        end)

        it('does not depend on the server\'s USE_OLD_MAGIC_DAMAGE setting', function()
            setStatDiff(player, mob, 40)
            player:addMod(xi.mod.MAGIC_DAMAGE, 25)

            for _, spellId in ipairs({ spell.STONE, spell.FIRE_III, spell.THUNDER_IV, spell.BLIZZAGA_II, spell.BURST }) do
                xi.test.world:setSetting('main.USE_OLD_MAGIC_DAMAGE', false)
                local withNew = cast(player, mob, spellId)
                local wantNew = expected(player, mob, spellId, 25)

                xi.test.world:setSetting('main.USE_OLD_MAGIC_DAMAGE', true)
                local withOld = cast(player, mob, spellId)
                local wantOld = expected(player, mob, spellId, 25)

                assert(withNew == wantNew, string.format('spell %d, new formula in settings: expected %d, got %d', spellId, wantNew, withNew))
                assert(withOld == wantOld, string.format('spell %d, old formula in settings: expected %d, got %d', spellId, wantOld, withOld))

                if switchedOn then
                    assert(withOld == withNew, string.format('spell %d: %d with the old formula in settings, %d with the new', spellId, withOld, withNew))
                end
            end

            player:delMod(xi.mod.MAGIC_DAMAGE, 25)
        end)

        -- The module takes the server's base value off what the server answers for a stat difference of 0.
        -- If the server's function stops answering "table value + additions" there, the module must follow.
        it('reads the base value the server really uses at a stat difference of 0', function()
            for _, oldFormula in ipairs({ false, true }) do
                xi.test.world:setSetting('main.USE_OLD_MAGIC_DAMAGE', oldFormula)

                for spellId in pairs(rows) do
                    local got  = stock(player, player, spellId, xi.magic.spellGroup.BLACK, xi.skill.ELEMENTAL_MAGIC, xi.mod.INT)
                    local want = xi.spells.damage.pTable[spellId][oldFormula and 4 or 6]
                    assert(got == want, string.format('spell %d, old formula %s: the server answers %d, its table has %d', spellId, tostring(oldFormula), got, want))
                end
            end
        end)

        it('gives every covered spell its era value over a sweep of INT differences', function()
            for _, statDiff in ipairs({ -30, -7, 0, 1, 20, 40, 80, 150 }) do
                setStatDiff(player, mob, statDiff)

                for spellId in pairs(rows) do
                    local got  = cast(player, mob, spellId)
                    local want = expected(player, mob, spellId, 0)
                    assert(got == want, string.format('spell %d at INT difference %d: expected %d, got %d', spellId, statDiff, want, got))
                end
            end
        end)
    end)
end)
