-----------------------------------
-- (2026-12-30, Discord squad-suggestions: Summoner and pets) on the real map server:
--   1  the Summoner settings a Rule Set carries win over a Summoner's own (no squad mate needed)
--   2  a Blood Pact rule with a gear set, in a real fight: the set is worn as the Blood Pact is used, not while its avatar is
--      only called, it is still on when the avatar has finished the pact, and it comes off afterwards
--   3  the Pet opener at a real camp, for a Summoner, a Beastmaster and a Puppetmaster: the puller sends its pet, the monster
--      turns on the pet, and the monster ends at the camp
-- 2 and 3 call a New squad mate (a character) and run on the real clock: the mate's own think (bots.lua), the gambit engine
-- and the camp (squad.lua, bots.lua campPullTurn) do everything; the test only sets things up, watches and measures.
-- They create characters: only on an isolated, disposable database (XI_TEST_DISPOSABLE_ALLIANCE=1, as v2_support_pets.lua).
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_sugg_smn_1230
-----------------------------------
describe('Summoner settings a Rule Set carries', function()
    it('win over the Summoner\'s own, each only when the set gives it', function()
        local pets = require('modules/custom/lua/bots_pets')
        local smn = require('modules/custom/lua/squad_summoner')
        local owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        local member = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.SMN, level = 75 })
        member:setLocalVar('GAMBIT_LEADER', owner:getID())
        owner:setCharVar(smn.choiceVar(member:getID()), smn.indexOf('IFRIT'))
        assert(smn.setSettings(owner, member:getID(), { engage = true, rage = 0, ward = 0, between = 0 }))

        local own = pets.smnPrefs(member)
        assert(own.choice == smn.indexOf('IFRIT') and own.settings.engage == true and own.settings.between == 0, 'its own settings were not read')

        assert(smn.putSet(member, { avatar = smn.indexOf('GARUDA'), engage = false, between = 1 }))
        local set = pets.smnPrefs(member)
        assert(set.choice == smn.indexOf('GARUDA') and set.settings.engage == false and set.settings.between == 1,
            string.format('the set did not win: avatar %s, attacks %s, between %s', tostring(set.choice), tostring(set.settings.engage), tostring(set.settings.between)))

        assert(smn.putSet(member, { between = 2 }))
        local one = pets.smnPrefs(member)
        assert(one.choice == smn.indexOf('IFRIT') and one.settings.engage == true and one.settings.between == 2, 'one setting alone changed more than itself')

        assert(smn.putSet(member, nil))
        local back = pets.smnPrefs(member)
        assert(back.choice == smn.indexOf('IFRIT') and back.settings.between == 0, 'without the set its own did not come back')
        assert(owner:getCharVar(smn.choiceVar(member:getID())) == smn.indexOf('IFRIT'), 'its own choice was written')
    end)
end)

if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')

-- a rule that never fires: a Rule Set needs one rule
local function idleRule(ability)
    return { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'ja', ability } }
end

describe('Squad V2 combat: a Blood Pact\'s gear set', function()
    local player, sets
    local gearSets = require('modules/custom/lua/squad_gearsets')
    local when = require('modules/custom/lua/squad_gearwhen')
    local realFind, realByNo, realList, realRows = gearSets.find, gearSets.byNo, gearSets.list, when.list
    local realSwapTo, realBefore, testMob
    local RING = xi.item.COPPER_RING -- (level 1, every job: no outfit of a level 75 Summoner holds it)

    before_each(function()
        F.startClock(true)
        sets = F.useRuleSets({
            {
                num = 1, id = 'test.pact.gear', name = 'Pact gear', job = 'SMN',
                rules = { { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'pact', 'CLAW' } } },
            },
        })
        -- the player's gear set "Pact test" for Summoner, the ring, and a row for every Blood Pact (not written to the database)
        gearSets.find = function(owner, job, name)
            if job == xi.job.SMN and string.lower(tostring(name)) == 'pact test' then
                return { no = 1, name = 'Pact test', items = { [xi.slot.RING1] = RING } }
            end

            return realFind(owner, job, name)
        end
        gearSets.byNo = function(owner, job, no)
            return job == xi.job.SMN and gearSets.find(owner, job, 'pact test') or realByNo(owner, job, no)
        end
        gearSets.list = function(owner, job)
            return job == xi.job.SMN and { gearSets.find(owner, job, 'pact test') } or realList(owner, job)
        end
        when.list = function(owner, job)
            return job == xi.job.SMN and { when.readRow('pa;0;1;') } or realRows(owner, job)
        end
        player = F.player()
    end)

    after_each(function()
        gearSets.find, gearSets.byNo, gearSets.list, when.list = realFind, realByNo, realList, realRows
        if realSwapTo then
            require('modules/custom/lua/bots_pets').swapTo, xi.v2.gearswap.before = realSwapTo, realBefore
            realSwapTo, realBefore = nil, nil
        end

        F.cleanUp(player)
        if testMob then
            pcall(function() testMob:despawn() end) -- (left in a fight it would keep the next test's camp from pulling)
            testMob = nil
            F.advance(1)
        end

        F.stopClock()
    end)

    it('goes on as the pact is used (not while Garuda is only called), is on when the avatar has finished, and comes off after', function()
        local swap = xi.v2.gearswap
        local smn = require('modules/custom/lua/squad_summoner')
        local pets = require('modules/custom/lua/bots_pets')
        assert(swap.PACT_KIND == 'pact' and pets.PACT_GEAR == true, 'the server does not know a pact\'s gear set')
        local mob = F.monster(player, 'Wild_Rabbit')
        testMob = mob
        mob:setMobAbilityEnabled(false)
        mob:setAutoAttackEnabled(false)
        mob:setMaxHP(60000)
        mob:setHP(60000)
        local m = F.mate(player, { job = xi.job.SMN, level = 75, set = sets[1] })
        -- avatar None: no avatar of its own, so the rule's pact has to call Garuda first
        player:setCharVar(smn.choiceVar(m.mateId), smn.NONE)
        local body = m.body()
        if not body:hasItem(RING) then
            body:addItem(RING)
        end

        assert(body:canEquipItem(RING, true), 'the test ring cannot be worn')
        assert(body:getEquipID(xi.slot.RING1) ~= RING, 'the ring is on before the fight')
        body:setMP(body:getMaxMP())
        local outfit = body:getEquipID(xi.slot.RING1)

        local seen = { actions = {}, avatarWithoutRing = 0, avatarWithRingEarly = 0 }
        -- the two moments themselves, written down where they happen: the avatar is called for the pact (Pets.swapTo), and the
        -- set is asked for (gearswap.lua S.before). The mate's own code calls both; the test only looks.
        realSwapTo, realBefore = pets.swapTo, swap.before
        pets.swapTo = function(bot, name, ...)
            local had = bot:getPet() ~= nil
            local ok = realSwapTo(bot, name, ...)
            if ok and not had and bot:getID() == m.id and seen.calledAt == nil then
                seen.calledAt, seen.wornAtCall, seen.called = F.now, bot:getEquipID(xi.slot.RING1), name
                F.note('%s is called for the pact: ring slot %d', tostring(name), seen.wornAtCall)
            end

            return ok
        end
        swap.before = function(bot, kind, ...)
            if bot:getID() == m.id and kind == swap.PACT_KIND and seen.beforeAt == nil then
                seen.beforeAt, seen.avatarAtBefore = F.now, bot:getPet() ~= nil
                F.note('the set is asked for (kind %s): avatar out %s', tostring(kind), tostring(seen.avatarAtBefore))
            end

            return realBefore(bot, kind, ...)
        end
        body:addListener('ABILITY_USE', 'TEST_PACT_GEAR', function(user, _, ability)
            if ability:getID() == xi.jobAbility.CLAW and seen.useAt == nil then
                seen.useAt, seen.wornAtUse = F.now, user:getEquipID(xi.slot.RING1)
                F.note('Claw is used: ring slot %d (the set\'s ring is %d)', seen.wornAtUse, RING)
            end
        end)

        mob:clearPath()
        player.actions:engage(mob)
        F.advance(1.2)
        assert(player:isEngaged(), 'the player is not fighting the monster' .. F.story())
        local hooked = nil
        F.hurry = true
        F.advance(90, function(gone)
            local b = m.body()
            local pet = b:getPet()
            local worn = b:getEquipID(xi.slot.RING1) == RING
            if pet ~= nil and hooked ~= pet:getID() then
                hooked = pet:getID()
                F.note('%s is out: ring worn %s', pet:getName(), tostring(worn))
                -- (the end of the avatar's pact: the event bots_pets.lua watches too)
                pet:addListener('WEAPONSKILL_STATE_EXIT', 'TEST_PACT_END', function(entity)
                    if seen.useAt ~= nil and seen.petEndAt == nil then
                        local master = entity:getMaster()
                        seen.petEndAt, seen.wornAtPetEnd = F.now, master and master:getEquipID(xi.slot.RING1) or -1
                        F.note('the avatar has finished its pact: ring slot %d', seen.wornAtPetEnd)
                    end
                end)
            end

            if worn and seen.wornFirstAt == nil then
                seen.wornFirstAt = F.now
            end

            if seen.useAt == nil and pet ~= nil then
                if worn then
                    seen.avatarWithRingEarly = seen.avatarWithRingEarly + 1
                else
                    seen.avatarWithoutRing = seen.avatarWithoutRing + 1
                end
            end

            if seen.useAt ~= nil and pet ~= nil then
                local action = pet:getCurrentAction()
                if worn and not seen.actions[action] then
                    seen.actions[action] = true
                    F.note('with the set on the avatar\'s action is %d', action)
                end

                if seen.petEndAt == nil and not swap.PET_FREE[action] then
                    seen.busyAction = action -- (what gearswap.lua S.tick takes for "the avatar is in the pact")
                end
            end

            if seen.useAt ~= nil and seen.offAt == nil and not worn and not swap.acting(b) then
                seen.offAt = F.now
                F.note('the set is off again: ring slot %d', b:getEquipID(xi.slot.RING1))
            end

            return seen.offAt ~= nil and gone > 0
        end)
        F.hurry = false
        m.body():removeListener('TEST_PACT_GEAR')

        local b = m.body()
        assert(seen.useAt ~= nil, string.format('Claw was never used: avatar %s, MP %d', tostring(b:getPet() and b:getPet():getName()), b:getMP()) .. F.story())
        print(string.format('PACTGEAR ring at the pact %s, at the avatar\'s end %s; turns with the avatar out before the pact: %d without the set, %d with it; '
            .. 'the avatar\'s action in the pact %s; off %.1f s after the pact, %s s after the avatar\'s end', tostring(seen.wornAtUse), tostring(seen.wornAtPetEnd),
            seen.avatarWithoutRing, seen.avatarWithRingEarly, tostring(seen.busyAction), (seen.offAt or -1) - seen.useAt,
            seen.petEndAt and seen.offAt and string.format('%.1f', seen.offAt - seen.petEndAt) or '?'))
        assert(seen.wornAtUse == RING, 'the gear set was not on as the Blood Pact was used: ring slot ' .. tostring(seen.wornAtUse) .. F.story())
        assert(seen.calledAt ~= nil and seen.called == 'GARUDA', 'Garuda was not called for the pact: the test does not show that the set waits for the pact' .. F.story())
        assert(seen.wornAtCall ~= RING, 'the gear set was on while Garuda was only being called' .. F.story())
        assert(seen.beforeAt ~= nil and seen.avatarAtBefore == true, 'the set was asked for before its avatar was out' .. F.story())
        -- Pets.usePact puts the set on and sends the Blood Pact in the same pass; the game runs the ability a tick or two later
        -- (ABILITY_USE). So the set may be seen on for that moment before the event, and no longer: 1 second at most.
        local lead = seen.useAt - (seen.wornFirstAt or seen.useAt)
        print(string.format('PACTGEAR the set went on %.1f s before the ability\'s own event; Garuda had been out %.1f s by then', lead,
            seen.avatarWithoutRing * F.TICK))
        assert(lead <= 1.0, string.format('the gear set went on %.1f s before the pact was used, while its avatar was only called or sent in', lead) .. F.story())
        assert(seen.petEndAt ~= nil, 'the avatar\'s pact never ended: the test does not show what the avatar read' .. F.story())
        assert(seen.wornAtPetEnd == RING, 'the gear set was off before the avatar had finished the pact: ring slot ' .. tostring(seen.wornAtPetEnd) .. F.story())
        assert(seen.offAt ~= nil, 'the gear set stayed on after the pact' .. F.story())
        assert(seen.offAt - seen.useAt <= swap.PACT_HOLD + 3, string.format('the set came off only %.1f s after the pact', seen.offAt - seen.useAt) .. F.story())
        assert(b:getEquipID(xi.slot.RING1) == outfit, 'the ring slot is not what the outfit had: ' .. tostring(b:getEquipID(xi.slot.RING1)) .. F.story())
    end)
end)

describe('Squad V2 combat: the Pet opener at a camp', function()
    local player, sets, hare
    local campSpot -- (the ground found for the camp in the first case is used again: the monsters that show it walk about)
    -- the party's level: the monsters of West Ronfaure (1 to 8) must be inside the camp's pull levels (at most 30 below)
    local LEVEL = 12

    before_each(function()
        F.startClock(true)
        sets = F.useRuleSets({
            { num = 1, id = 'test.petpull.smn', name = 'Pet pull SMN', job = 'SMN', rules = { idleRule('ASTRAL_FLOW') } },
            { num = 2, id = 'test.petpull.bst', name = 'Pet pull BST', job = 'BST', rules = { idleRule('FAMILIAR') } },
            { num = 3, id = 'test.petpull.pup', name = 'Pet pull PUP', job = 'PUP', rules = { idleRule('OVERDRIVE') } },
        })
        player = F.player({ level = LEVEL })
    end)

    after_each(function()
        if player then
            pcall(xi.commands.squad.onTrigger, player, 'camp', 'off')
        end

        F.cleanUp(player)
        if hare then
            pcall(function() hare:despawn() end)
            hare = nil
            F.advance(1)
        end

        F.stopClock()
    end)

    local function flat(a, b)
        return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
    end

    -- One pull of the camp with the mate as its puller and Pet as its opener.
    -- The monster: a Forest Hare of the area put on the open spot of lib_squad_fight (F.SPOT). It is held there (NO_MOVE) until
    -- something has its attention, so that it does not walk off by itself before the pull; from then on it is free.
    -- The camp: where another monster of the area stands, the farthest one 20 to 34 yalms from that spot (the pet is sent from
    -- 18 yalms: the puller has to walk out for it, and home again; which monsters stand where differs from run to run) (ground a character can stand on).
    -- The camp is told to want Forest Hares: it goes for this one or for another Forest Hare of the area, and the test follows the
    -- one it chose (made unkillable as the pull begins: the pull is what is looked at, not the fight). Everything else is the
    -- camp's and the mate's own doing.
    local function pull(job, set, label)
        local placed = F.monster(player, 'Forest_Hare')
        hare = placed
        local mob = placed -- (until the camp has chosen: it may go for another Forest Hare of the area that is nearer by its count)
        local at = placed:getPos()
        local camp = campSpot
        for _, other in pairs(camp == nil and player:getZone():getMobs() or {}) do
            if other:getID() ~= mob:getID() and other:isSpawned() and other:isAlive() then
                local q = other:getPos()
                local d = flat(q, at)
                if d >= 20 and d <= 34 and math.abs(q.y - at.y) < 4 and (camp == nil or d > flat(camp, at)) then
                    camp = { x = q.x, y = q.y, z = q.z }
                end
            end
        end

        assert(camp ~= nil, 'no ground for a camp 20 to 34 yalms from the monster was found')
        campSpot = camp
        player:setPos(camp.x, camp.y, camp.z, 0)
        F.advance(1)
        local m = F.mate(player, { job = job, level = LEVEL, set = set })
        m.body():setMP(m.body():getMaxMP())
        xi.commands.squad.onTrigger(player, 'camp', 'here')
        xi.commands.squad.onTrigger(player, 'camp', 'levels', '-30', '10')
        xi.commands.squad.onTrigger(player, 'camp', 'want', 'Forest_Hare')
        xi.commands.squad.onTrigger(player, 'pull', tostring(m.row.slot))
        xi.commands.squad.onTrigger(player, 'camp', 'opener', 'pet')
        xi.commands.squad.onTrigger(player, 'camp', 'start') -- (a new camp waits, paused, for this word)
        assert(player:getCharVar('SQUAD_PULLOPEN_' .. m.mateId) == 4, 'the opener Pet was not kept for the puller' .. F.story())
        F.note('the camp is %.0f yalms from the %s; the puller stands %.0f yalms from it', flat(camp, at), mob:getName(), m.body():checkDistance(mob))

        local r = { casts = 0, petFought = false }
        local last, freed = -10, false
        F.hurry = true
        F.advance(200, function(gone)
            local b = m.body()
            local st = xi.bots.state(m.id)
            local p = st and st.pull or nil
            local pet = b:getPet()
            local on = mob:getTarget()
            if p ~= nil and r.startAt == nil then
                r.startAt, r.pulled = gone, GetMobByID(p.mob)
                mob = r.pulled or mob
                mob:setUnkillable(true)
                mob:setMaxHP(60000)
                mob:setHP(60000)
                r.far, r.own = flat(mob:getPos(), camp), mob:getID() == placed:getID()
                on = mob:getTarget()
                F.note('the pull begins: the camp sends it for %s, %.0f yalms from the camp (the one the test put out: %s)', mob:getName(), r.far, tostring(r.own))
            end

            if on ~= nil and not freed then
                freed = true
                mob:setMobMod(xi.mobMod.NO_MOVE, 0)
                mob:setHP(60000)
                r.firstOn, r.firstOnPet = on:getName(), pet ~= nil and on:getID() == pet:getID()
                r.turnedAt, r.pullerFar = gone, b:checkDistance(mob)
                F.note('the monster turns on %s (its pet: %s); the puller stands %.1f yalms from it, engaged %s', r.firstOn, tostring(r.firstOnPet), r.pullerFar,
                    tostring(b:isEngaged()))
            end

            if p ~= nil then
                if p.petSent ~= nil and r.sentAt == nil then
                    r.sentAt, r.sentFrom, r.engagedAtSend = gone, b:checkDistance(mob), b:isEngaged()
                    F.note('the pet is sent from %.1f yalms; the puller engaged %s', r.sentFrom, tostring(r.engagedAtSend))
                end

                if p.petFail and not r.failed then
                    r.failed = true
                    F.note('the pet opener gave up for this pull')
                end

                if p.phase == 'back' and r.backAt == nil then
                    r.backAt = gone
                    F.note('the puller turns for home: the monster is on %s, %.0f yalms from the camp', on and on:getName() or 'nobody', flat(mob:getPos(), camp))
                end

                if (r.backAt ~= nil or r.turnedAt ~= nil) and pet ~= nil and pet:getTarget() == nil and not r.petCalledBack then
                    r.petCalledBack = true
                    F.note('the pet has let go of the monster (called back): pet %.0f yalms from the camp', flat(pet:getPos(), camp))
                end
            end

            if r.homeAt == nil then
                r.swingsOut = m.swings
            end

            if gone - last >= 4 then
                last = gone
                F.note('%.0f s: phase %s, monster %.0f yalms from camp on %s, puller %.0f yalms from camp (engaged %s), pet %s', gone, tostring(p and p.phase),
                    flat(mob:getPos(), camp), on and on:getName() or 'nobody', flat(b:getPos(), camp), tostring(b:isEngaged()),
                    pet and string.format('%.0f yalms from camp, target %s', flat(pet:getPos(), camp), pet:getTarget() and pet:getTarget():getName() or 'none') or 'none')
            end

            -- home: the camp has taken the monster as its own (bots.lua campPullOver -> SQUAD_CAMP_FOCUS, a target id)
            if r.homeAt == nil and r.startAt ~= nil and p == nil and player:getLocalVar('SQUAD_CAMP_FOCUS') == mob:getTargID() then
                r.homeAt, r.homeLeft = gone, flat(mob:getPos(), camp)
                F.note('home: the camp takes the monster, %.1f yalms from the camp spot; "Join fights" of the puller: %s', r.homeLeft, tostring(select(2, pcall(xi.bots.joins, b, player))))
            end

            -- then 20 seconds of the camp's fight are watched, and that is the end
            if r.homeAt ~= nil then
                if pet ~= nil and pet:getTarget() ~= nil and pet:getTarget():getID() == mob:getID() then
                    r.petFought = true
                end

                return gone - r.homeAt >= 20
            end

            -- the pull ended some other way: nothing more will come
            return r.startAt ~= nil and p == nil and gone - r.startAt > 60
        end)
        F.hurry = false

        for _ in pairs(m.cast) do
            r.casts = r.casts + 1
        end

        if r.startAt == nil then
            -- why not: the camp's own line for the menu, the puller's state, and what the camp answers when asked now
            local st = xi.bots.state(m.id) or {}
            local okN, next = pcall(xi.squad.campNextPull, player, m.body(), false)
            F.note('the camp line: %s', tostring(SQUAD_CAMPX.line(player)))
            F.note('the puller: mode %s, stopped %s, resting %s, engaged %s, HP %d%%, MP %d; asked now: %s %s', tostring(st.mode), tostring(st.stopped), tostring(st.resting),
                tostring(m.body():isEngaged()), m.body():getHPP(), m.body():getMP(), tostring(okN), tostring(next and (type(next) == 'string' and next or next:getName())))
        end

        assert(r.startAt ~= nil, 'the camp never sent the puller out' .. F.story())
        r.left = flat(mob:getPos(), camp)
        r.mateFought = m.swings > (r.swingsOut or 0)
        local on = mob:getTarget()
        F.note('in the end: the monster %.1f yalms from the camp, on %s; after it came home the mate swung %d times, its pet fought it: %s', r.left,
            on and on:getName() or 'nobody', m.swings - (r.swingsOut or 0), tostring(r.petFought))
        print(string.format('PETPULL %s: camp %.0f yalms from the %s; pet sent %s from %s yalms; the monster turned on %s %s, the puller %s yalms from it; '
            .. 'turned for home %s; pet called back %s; home %s, %s yalms from the camp spot; in the end %.1f yalms; the puller swung %d times before home, cast %d; '
            .. 'gave up the pet: %s; at the camp the mate fought it: %s, its pet: %s', label, r.far or -1, mob:getName(),
            r.sentAt and string.format('at %.0f s', r.sentAt - r.startAt) or 'NEVER', r.sentFrom and string.format('%.1f', r.sentFrom) or '?', tostring(r.firstOn),
            r.turnedAt and string.format('at %.0f s', r.turnedAt - r.startAt) or 'NEVER', r.pullerFar and string.format('%.1f', r.pullerFar) or '?',
            r.backAt and string.format('at %.0f s', r.backAt - r.startAt) or 'NEVER', tostring(r.petCalledBack == true),
            r.homeAt and string.format('at %.0f s', r.homeAt - r.startAt) or 'NEVER', r.homeLeft and string.format('%.1f', r.homeLeft) or '?', r.left, r.swingsOut or 0, r.casts,
            tostring(r.failed == true), tostring(r.mateFought), tostring(r.petFought)))
        assert(r.pulled ~= nil, 'the monster of the pull is gone' .. F.story())
        return r
    end

    for _, case in ipairs({ { xi.job.BST, 2, 'Beastmaster' }, { xi.job.SMN, 1, 'Summoner' }, { xi.job.PUP, 3, 'Puppetmaster' } }) do
        it(case[3] .. ': the pet is sent, the monster turns on the pet and comes to the camp', function()
            local r = pull(case[1], sets[case[2]], case[3])
            assert(r.far ~= nil and r.far >= 20, string.format('the monster was only %.0f yalms from the camp: too near to show a pull', r.far or -1) .. F.story())
            assert(r.sentAt ~= nil, 'the pet was never sent' .. F.story())
            assert(not r.failed, 'the pet opener gave up and the pull opened as on Auto' .. F.story())
            assert(r.sentFrom >= 8, string.format('the pet was sent from %.1f yalms: the puller walked up to the monster', r.sentFrom) .. F.story())
            assert(r.engagedAtSend == false and (r.swingsOut or 0) == 0 and r.casts == 0, 'the puller itself attacked before the monster was home' .. F.story())
            assert(r.firstOnPet == true, 'the monster turned on ' .. tostring(r.firstOn) .. ' first, not on the pet' .. F.story())
            -- (its turn for home is the pull's phase 'back'; so near the camp that phase can be over within one look of the test, so
            -- it is not asked for by itself: being home with the monster, below, is)
            assert(r.petCalledBack, 'the pet was never called back on the way home' .. F.story())
            assert(r.homeAt ~= nil, 'the pull never reached the camp' .. F.story())
            -- (the camp takes the monster as its own when the PULLER is home; the monster is then still on its way after the pet.
            -- What counts is where it is 20 seconds later.)
            assert(r.left <= 15, string.format('the monster did not come to the camp: it ended %.1f yalms away (it was %.1f when the puller was home)', r.left, r.homeLeft) .. F.story())
            assert(r.far - r.left >= 10, string.format('the monster came only %.1f yalms nearer the camp', r.far - r.left) .. F.story())
            assert(r.mateFought or r.petFought, 'the monster came home, and then nobody of the squad fought it' .. F.story())
        end)
    end
end)
