-----------------------------------
-- (2026-12-31, Discord squad-suggestions) "Use the matching elemental staff", a box per gear set, on the real map server:
-- a New squad mate (a character) whose rule casts Stone with a gear set that has the box on, and two Earth staves in its
-- bag. The mate's own think, the gambit engine and gearswap.lua do everything; the test sets things up, watches, measures:
--   * the box is kept by the real database functions (squad_gearsets.h) and read back, and is no piece of the set;
--   * as the spell starts and as it lands the better staff (Terra's) is in Main, and the set's ring is on;
--   * after the spell Main and Sub are what they were, and the ring is off.
-- It creates characters: only on an isolated, disposable database (XI_TEST_DISPOSABLE_ALLIANCE=1).
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_gsstaff_1231
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')

describe('Squad V2 combat: a gear set\'s elemental staff', function()
    local player, sets, testMob
    local gearSets = require('modules/custom/lua/squad_gearsets')
    local SET = 'Staff test'
    local RING = xi.item.COPPER_RING -- (level 1, every job: no outfit of a level 75 Black Mage holds it)
    local TERRAS, EARTH = 17552, 17551

    before_each(function()
        F.startClock(true)
        sets = F.useRuleSets({
            {
                num = 1, id = 'test.staff.gear', name = 'Staff gear', job = 'BLM',
                rules = { { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'spell', 'STONE' }, gs = SET } },
            },
        })
        player = F.player()
    end)

    after_each(function()
        pcall(gearSets.delete, player, xi.job.BLM, SET)
        F.cleanUp(player)
        if testMob then
            pcall(function() testMob:despawn() end)
            testMob = nil
            F.advance(1)
        end

        F.stopClock()
    end)

    it('is in Main as the spell starts and lands (the better one), and Main and Sub come back after', function()
        local swap = xi.v2.gearswap
        assert(type(swap.staffPick) == 'function' and type(gearSets.setStaff) == 'function', 'the server does not know the box')

        -- the set, through the real database functions
        assert(gearSets.save(player, xi.job.BLM, SET, { [xi.slot.RING1] = RING }), 'the gear set was not saved')
        gearSets.forget()
        local plain = gearSets.find(player, xi.job.BLM, SET)
        assert(plain ~= nil and plain.staff == false, 'a new set does not read as off')
        assert(gearSets.setStaff(player, xi.job.BLM, SET, true), 'the box was not saved')
        gearSets.forget()
        local kept = gearSets.find(player, xi.job.BLM, SET)
        local raw = GetSquadGearSets(player:getID(), xi.job.BLM)
        assert(kept ~= nil and kept.staff == true, 'the box did not come back from the database')
        assert(kept.items[xi.slot.RING1] == RING and kept.items[gearSets.STAFF_SLOT] == nil, 'the set\'s pieces are not what was saved')
        assert(raw[kept.no].items[gearSets.STAFF_SLOT] == gearSets.STAFF_MARK, 'the mark is not in the database row')
        print(string.format('GSSTAFF kept by the database: set %d, mark %s in slot %d, pieces: ring %s', kept.no, tostring(raw[kept.no].items[gearSets.STAFF_SLOT]),
            gearSets.STAFF_SLOT, tostring(kept.items[xi.slot.RING1])))

        local mob = F.monster(player, 'Wild_Rabbit')
        testMob = mob
        mob:setMobAbilityEnabled(false)
        mob:setAutoAttackEnabled(false)
        mob:setMaxHP(60000)
        mob:setHP(60000)
        local m = F.mate(player, { job = xi.job.BLM, level = 75, set = sets[1] })
        local body = m.body()
        for _, id in ipairs({ RING, EARTH, TERRAS }) do
            if not body:hasItem(id) then
                body:addItem(id)
            end
        end

        assert(body:canEquipItem(TERRAS, true) and body:canEquipItem(EARTH, true), 'the test staves cannot be worn')
        local main, sub = body:getEquipID(xi.slot.MAIN), body:getEquipID(xi.slot.SUB)
        local ring = body:getEquipID(xi.slot.RING1)
        assert(main ~= TERRAS and main ~= EARTH, 'a test staff is on before the fight')
        assert(body:hasItem(TERRAS) and body:hasItem(EARTH), 'the staves are not in its bag')
        body:setMP(body:getMaxMP())
        F.note('before the fight: Main %d, Sub %d, ring %d', main, sub, body:getEquipID(xi.slot.RING1))

        local seen = {}
        body:addListener('MAGIC_START', 'TEST_GSSTAFF_START', function(caster, _, spell)
            if spell:getID() == xi.magic.spell.STONE and seen.startAt == nil then
                seen.startAt, seen.mainAtStart, seen.subAtStart = F.now, caster:getEquipID(xi.slot.MAIN), caster:getEquipID(xi.slot.SUB)
                seen.picked = swap.staffPick(caster, spell:getID())
                F.note('Stone starts: Main %d, Sub %d, ring %d', seen.mainAtStart, seen.subAtStart, caster:getEquipID(xi.slot.RING1))
            end
        end)
        body:addListener('MAGIC_USE', 'TEST_GSSTAFF_USE', function(caster, _, spell)
            if spell:getID() == xi.magic.spell.STONE and seen.useAt == nil then
                seen.useAt, seen.mainAtUse, seen.ringAtUse = F.now, caster:getEquipID(xi.slot.MAIN), caster:getEquipID(xi.slot.RING1)
                seen.bothThen = caster:hasItem(EARTH) and caster:hasItem(TERRAS)
                F.note('Stone lands: Main %d, Sub %d, ring %d', seen.mainAtUse, caster:getEquipID(xi.slot.SUB), seen.ringAtUse)
            end
        end)

        mob:clearPath()
        player.actions:engage(mob)
        F.advance(1.2)
        assert(player:isEngaged(), 'the player is not fighting the monster' .. F.story())
        F.hurry = true
        local last = ''
        F.advance(90, function(gone)
            local b = m.body()
            local now = string.format('Main %d, Sub %d, ring %d, acting %s (%s)', b:getEquipID(xi.slot.MAIN), b:getEquipID(xi.slot.SUB), b:getEquipID(xi.slot.RING1),
                tostring(swap.acting(b)), tostring(swap.actKind(b)))
            if not swap.acting(b) and seen.startAt == nil then
                seen.mainAtFirst, seen.ringAtFirst = b:getEquipID(xi.slot.MAIN), b:getEquipID(xi.slot.RING1) -- (the last look before the first cast)
            end

            if now ~= last then
                last = now
                F.note('%s; it has its own Main %s, Terra\'s %s, Earth Staff %s; engaged %s', now, tostring(b:hasItem(main)), tostring(b:hasItem(TERRAS)), tostring(b:hasItem(EARTH)),
                    tostring(b:isEngaged()))
            end

            if seen.useAt ~= nil and seen.offAt == nil and not swap.acting(b) then
                seen.offAt, seen.mainAfter, seen.subAfter, seen.ringAfter = F.now, b:getEquipID(xi.slot.MAIN), b:getEquipID(xi.slot.SUB), b:getEquipID(xi.slot.RING1)
                F.note('the set is off again: Main %d, Sub %d, ring %d', seen.mainAfter, seen.subAfter, seen.ringAfter)
            end

            return seen.offAt ~= nil and gone > 0
        end)
        F.hurry = false
        m.body():removeListener('TEST_GSSTAFF_START')
        m.body():removeListener('TEST_GSSTAFF_USE')

        local b = m.body()
        assert(seen.startAt ~= nil and seen.useAt ~= nil, string.format('Stone was never cast: MP %d', b:getMP()) .. F.story())
        print(string.format('GSSTAFF Main before %d, as Stone starts %s, as it lands %s (Terra\'s %d, Earth Staff %d, both in the bag then: %s); Sub before %d, '
            .. 'as it starts %s; after the spell Main %s, Sub %s; off %.1f s after it landed', main, tostring(seen.mainAtStart), tostring(seen.mainAtUse), TERRAS, EARTH,
            tostring(seen.bothThen), sub, tostring(seen.subAtStart), tostring(seen.mainAfter), tostring(seen.subAfter), (seen.offAt or -1) - seen.useAt))
        assert(seen.picked == TERRAS, 'the staff chosen for Stone is not Terra\'s: ' .. tostring(seen.picked) .. F.story())
        assert(seen.mainAtStart == TERRAS, 'Terra\'s Staff was not in Main as the spell started: ' .. tostring(seen.mainAtStart) .. F.story())
        assert(seen.mainAtUse == TERRAS, 'Terra\'s Staff was not in Main as the spell landed: ' .. tostring(seen.mainAtUse) .. F.story())
        assert(seen.ringAtUse == RING, 'the rest of the set (its ring) was not on as the spell landed' .. F.story())
        assert(seen.offAt ~= nil, 'the set stayed on after the spell' .. F.story())
        -- strict: its own weapons and ring from before the fight. (The test mate has no outfit, so the bots' own dressing
        -- runs on it: on 12-31 02:20 that rule took the Earth Staff and the set's ring out of its bag as its own, before the
        -- first cast. squad_recruit_kit.lua K.keepSetsOff now takes such pieces off again.)
        assert(seen.mainAtFirst == main and seen.ringAtFirst == ring, string.format('before the cast its Main is %s and its ring %s; before the fight they were %d and %d',
            tostring(seen.mainAtFirst), tostring(seen.ringAtFirst), main, ring) .. F.story())
        assert(seen.mainAfter == main, string.format('Main after the spell is %s, before the fight it was %d', tostring(seen.mainAfter), main) .. F.story())
        assert(seen.subAfter == sub, string.format('Sub after the spell is %s, before the fight it was %d', tostring(seen.subAfter), sub) .. F.story())
        assert(seen.ringAfter == ring, string.format('the ring after the spell is %s, before the fight it was %d', tostring(seen.ringAfter), ring) .. F.story())
    end)
end)
