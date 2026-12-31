-----------------------------------
-- XI: Forever Offline (2026-12-31, the owner): two Bards / two Corsairs in one party, each with its own row of Plan > Support
-- (alliance_support.lua). New squad mates (characters) with the rule "Songs / Rolls from the plan": the plan, the build of
-- their rules, their own think and the gambit engine do everything.
-- It creates characters: only on an isolated, disposable database (XI_TEST_DISPOSABLE_ALLIANCE=1), with SQUAD_ALLIANCES on.
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_plan_music_1231
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' or not xi.squad or not xi.squad.alliancesOn() then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')

describe('Squad V2 combat: songs and rolls from the plan', function()
    local V = xi.alliance.support
    local player, sets, testMob

    before_each(function()
        F.startClock()
        sets = F.useRuleSets({
            { num = 1, id = 'test.plan.songs', name = 'Plan songs', job = 'BRD', rules = { { on = true, target = 'SELF', cond = { 'ALWAYS' }, action = { 'plansongs' } } } },
            { num = 2, id = 'test.plan.rolls', name = 'Plan rolls', job = 'COR', rules = { { on = true, target = 'SELF', cond = { 'ALWAYS' }, action = { 'planrolls' } } } },
        })
        player = F.player()
    end)

    after_each(function()
        F.cleanUp(player)
        if testMob then
            pcall(function() testMob:despawn() end)
            testMob = nil
            F.advance(1)
        end

        F.stopClock()
    end)

    -- rows = { the first one's two names, the second one's two }; each must do its own, and all of them be on the player
    local function play(job, set, kind, music, rows, idOf, usedOf, seconds)
        assert(xi.alliance.plans.on(player), 'the player has no plans')
        xi.alliance.plan(player).support = assert(V.clean({ music = { music } }), 'the plan took no music')
        testMob = F.monster(player, 'Wild_Rabbit')
        testMob:setMobAbilityEnabled(false)
        testMob:setAutoAttackEnabled(false)
        testMob:setMaxHP(60000)
        testMob:setHP(60000)
        local byId = {}
        for _ = 1, 2 do
            -- (a Bard without an instrument keeps one song at a time: lua_base_entity.cpp addBardSong)
            local m = F.mate(player, { job = job, level = 75, set = set, gear = kind == 'song' and { { xi.item.FLUTE, xi.slot.RANGED } } or nil })
            byId[m.id] = m
            for _, row in ipairs(rows) do
                for _, name in ipairs(row) do
                    if kind == 'song' then
                        m.body():addSpell(idOf(name))
                    end
                end
            end
        end

        local order = V.performers(player, 1, kind)
        assert(#order == 2, 'performers: ' .. #order)
        F.engage(player, byId[order[1]:getID()], testMob, 30)

        local function left()
            local out = {}
            for n, row in ipairs(rows) do
                local m = byId[order[n]:getID()]
                for _, name in ipairs(row) do
                    if not usedOf(m)[idOf(name)] then
                        out[#out + 1] = string.format('no. %d: %s', n, name)
                    end
                end
            end

            return out
        end

        F.advance(seconds, function() return #left() == 0 end)
        assert(#left() == 0, 'not done: ' .. table.concat(left(), ', ') .. F.story())
        F.advance(20)
        -- nobody does the other one's
        for n, row in ipairs(rows) do
            for _, name in ipairs(rows[3 - n]) do
                local mine = row[1] == name or row[2] == name
                assert(mine or not usedOf(byId[order[n]:getID()])[idOf(name)], string.format('no. %d also did %s', n, name) .. F.story())
            end
        end
    end

    local function song(name) return assert(xi.magic.spell[name], name) end
    local function roll(name) return assert(xi.jobAbility[name], name) end
    local function cast(m) return m.cast end
    local function used(m) return m.used end
    local function count(effects)
        local n = 0
        for _, effect in pairs(player:getStatusEffects()) do
            n = n + (effects[effect:getEffectType()] and 1 or 0)
        end

        return n
    end

    it('two Bards: each sings its own row, four songs on the player', function()
        play(xi.job.BRD, sets[1], 'song', { song1 = 'VICTORY_MARCH', song2 = 'VALOR_MINUET_IV', song3 = 'BLADE_MADRIGAL', song4 = 'ADVANCING_MARCH' },
            { { 'VICTORY_MARCH', 'VALOR_MINUET_IV' }, { 'BLADE_MADRIGAL', 'ADVANCING_MARCH' } }, song, cast, 120)
        local n = count({ [xi.effect.MARCH] = true, [xi.effect.MINUET] = true, [xi.effect.MADRIGAL] = true })
        assert(n == 4, 'songs on the player: ' .. n .. F.story())
    end)

    it('two Corsairs: each rolls its own row, four rolls on the player', function()
        play(xi.job.COR, sets[2], 'roll', { roll1 = 'CHAOS_ROLL', roll2 = 'SAMURAI_ROLL', roll3 = 'HUNTERS_ROLL', roll4 = 'FIGHTERS_ROLL' },
            { { 'CHAOS_ROLL', 'SAMURAI_ROLL' }, { 'HUNTERS_ROLL', 'FIGHTERS_ROLL' } }, roll, used, 200)
        local n = count({ [xi.effect.CHAOS_ROLL] = true, [xi.effect.SAMURAI_ROLL] = true, [xi.effect.HUNTERS_ROLL] = true, [xi.effect.FIGHTERS_ROLL] = true })
        assert(n == 4, 'rolls on the player: ' .. n .. F.story())
    end)
end)
