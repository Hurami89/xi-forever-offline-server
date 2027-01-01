-----------------------------------
-- XI: Forever Offline (2026-12-30): "Run from area spells" in a real fight (modules/custom/lua/squad_dodge.lua).
--
-- A Squadmates V2 tank (Paladin) and a White Mage fight a monster with the player. The monster is made to cast Meteor on the
-- tank, with the area King Behemoth's script gives it (25 yalms around the one it casts on; King_Behemoth.lua onSpellPrecast).
-- What is asked:
--   (a) when the cast ends, every mate is more than 28.5 yalms from the monster;
--   (b) the spell is interrupted: the monster does not finish it and nobody is hit by it;
--   (c) the mates come back and the tank fights on;
--   and the same fight with the switch off, where the monster finishes its Meteor (so a test that always passes would show).
-- The White Mage is casting Stoneskin (7 s) when Meteor starts: it must break its own spell to run.
--
-- The clock, and why the monster's cast is stretched (2026-12-30, found by running this): in xi_test the server's clock runs
-- faster than a body walks. Each world:tick() puts 0.4 s on the server's clock on top of the real time that passed
-- (lua_simulation.cpp, timer::add_offset), so an 8 s cast is over after about 4 s of the test; and a body is moved only when a
-- tick lets its walking timer run, about one step a tick (bots.cpp stepWalkingBots: at most 0.15 s of walking a step). On a
-- server people play on both run on the same clock and a body runs 5.0 yalms a second at speed 50 (bots.cpp
-- g_runYalmsPerSec). So the test first measures how far the tank gets for each second of the test server's clock
-- (calibrate), and lengthens the monster's cast by that much (the mod BLACK_MAGIC_CAST): the tank then has, during the cast,
-- the walking it would have in 8 real seconds at its real speed. Nothing else is changed; the story says the numbers.
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_v2_dodge
-----------------------------------
-- (minutes of real fighting: only when asked for, XI_TEST_DISPOSABLE_ALLIANCE=1)
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')

local METEOR    = xi.magic.spell.METEOR
local STONESKIN = xi.magic.spell.STONESKIN
local SAFE      = 28.5 -- (magic_state.cpp CanCastSpell: a monster's target further away than this ends its cast)
local SWORD     = { xi.item.MYTHRIL_SWORD, xi.slot.MAIN }
local SHIELD    = { xi.item.KITE_SHIELD, xi.slot.SUB }

-- (a set needs one rule that is on: this one never holds in these fights)
local function idleRule(ability)
    return { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'ja', ability } }
end

describe('Squad V2 combat: run from area spells (Meteor)', function()
    local player, sets

    before_each(function()
        F.startClock(true)
        sets = F.useRuleSets({
            { num = 1, id = 'test.dodge.pld', name = 'Dodge tank', job = 'PLD', rules = { idleRule('SENTINEL') } },
            { num = 2, id = 'test.dodge.whm', name = 'Dodge healer', job = 'WHM', rules = { idleRule('BENEDICTION') } },
        })
        player = F.player()
    end)

    after_each(function()
        if player then
            player:setCharVar('SQUAD_DODGE', 0)
        end

        local mod = xi.bots and xi.bots.dodgeMod
        if mod then
            mod.cache, mod.casts, mod.watch, mod.told = {}, {}, {}, {}
        end

        F.cleanUp(player)
        F.stopClock()
    end)

    local function switch(on)
        assert(xi.bots and xi.bots.dodgeMod, 'squad_dodge.lua is not loaded (modules/init.txt: custom/lua/squad_dodge.lua)')
        player:setCharVar('SQUAD_DODGE', on and 1 or 0)
        xi.bots.dodgeMod.cache = {}
    end

    -- How many yalms the tank walks for each second of the test server's clock, measured on a run of the dodge itself (the
    -- module is told of a cast that is not there, so the tank's own turn keeps it running; nothing is cast).
    -- -> how much longer the monster's cast must be for the test to be fair (1 = as it is)
    local function calibrate(mob, tank)
        local D = xi.bots.dodgeMod
        local body = tank.body()
        local speed = body:getSpeed()
        local real = 5.0 * speed / 50 -- (bots.cpp: g_runYalmsPerSec * pace / 50)
        local was = player:getCharVar('SQUAD_DODGE')
        player:setCharVar('SQUAD_DODGE', 1)
        D.cache = {}
        local pretend = { spell = METEOR, name = 'a measuring run', target = tank.id, at = os.time(), ends = os.time() + 60 }
        D.casts[mob:getID()] = pretend
        D.told[player:getID()] = pretend -- (no line to the player for it)
        local walked, clock, ticks = 0, 0, 0
        F.advance(30, function() -- (its next turn sees it and sets off)
            return BotIsMoving(tank.id) and tank.body():checkDistance(mob) > 4
        end)
        for _ = 1, 12 do
            local from, c0 = tank.body():getPos(), os.clock()
            F.advance(F.TICK)
            local to = tank.body():getPos()
            if BotIsMoving(tank.id) then
                walked = walked + math.sqrt((to.x - from.x) ^ 2 + (to.z - from.z) ^ 2)
                clock = clock + F.TICK + (os.clock() - c0) -- (the tick's own 0.4 s and the real time it took)
                ticks = ticks + 1
            end
        end

        pretend.over = true
        F.advance(2)
        player:setCharVar('SQUAD_DODGE', was)
        D.cache = {}
        assert(ticks >= 6 and walked > 3, string.format('the tank walked %.1f yalms in %d ticks: no measure', walked, ticks) .. F.story())
        local here = walked / clock
        local stretch = math.max(1, real / here)
        F.note('the tank (speed %d) walks %.2f yalms for each second of the test server\'s clock (%.1f yalms in %d ticks, %.1f s); in play %.1f: the cast is made %.2f times as long',
            speed, here, walked, ticks, clock, real, stretch)
        mob:setMod(xi.mod.BLACK_MAGIC_CAST, math.floor((stretch - 1) * 100 + 0.5))
        return stretch
    end

    -- the fight: the monster, a tank that fights it, a White Mage; hits of Meteor on anyone are counted
    local function fight()
        local mob = F.monster(player, 'Wild_Rabbit')
        mob:setAutoAttackEnabled(false) -- (it only casts what the test tells it to)
        mob:setMobAbilityEnabled(false)
        local tank = F.mate(player, { job = xi.job.PLD, level = 75, gear = { SWORD, SHIELD }, set = sets[1] })
        local whm = F.mate(player, { job = xi.job.WHM, level = 75, set = sets[2] })
        assert(F.engage(player, tank, mob, 40), 'the tank never joined the fight' .. F.story())
        F.advance(5) -- (their first turns in the fight: each watches the monster it fights)
        calibrate(mob, tank)
        local back = F.advance(30, function()
            return tank.body():checkDistance(mob) < 5
        end)
        assert(back, 'the tank did not come back to the monster after the measuring walk' .. F.story())

        local hits = { n = 0 }
        for _, who in ipairs({ player, tank.body(), whm.body() }) do
            who:addListener('MAGIC_TAKE', 'TEST_METEOR', function(target, _, spell)
                if spell:getID() == METEOR then
                    hits.n = hits.n + 1
                    F.note('%s is hit by Meteor', target:getName())
                end
            end)
        end

        -- Meteor as King Behemoth casts it: 25 yalms around the one it is cast on
        mob:addListener('MAGIC_START', 'TEST_AREA', function(_, _, spell)
            if spell:getID() == METEOR then
                spell:setAoE(xi.magic.aoe.RADIAL)
                spell:setRadius(25)
            end
        end)

        return mob, tank, whm, hits
    end

    -- the monster casts Meteor on the tank. -> how far each mate was when the cast ended, and whether the healer was casting
    local function meteor(mob, tank, whm)
        -- the White Mage begins a long spell of its own, so it is casting when Meteor starts
        local ownCast = BotCast(whm.id, STONESKIN, whm.body()) == true
        F.advance(1.2)
        ownCast = ownCast and F.isCasting(whm.body())
        F.note('the White Mage %s casting Stoneskin when Meteor starts', ownCast and 'is' or 'is NOT')

        local sawCast, least = false, { tank = 999, whm = 999 }
        local at = { tank = 0, whm = 0 }
        local D = xi.bots.dodgeMod
        local function state(label)
            for name, m in pairs({ tank = tank, whm = whm }) do
                local b = m.body()
                local p = b:getPos()
                local w = (D.watch[mob:getID()] or {})[m.id]
                F.note('%s %s: watch %s, run var %d, pulling %d, os.time %d, sys %d, moving %s, engaged %s, casting %s, speed %d, at (%.1f %.1f %.1f), dodge wanted %s', label, name,
                    w and tostring(os.time() - w.at) or 'none', b:getLocalVar('SQUAD_DODGE_RUN'), b:getLocalVar('GAMBIT_PULLING'), os.time(), GetSystemTime(),
                    tostring(BotIsMoving(m.id)), tostring(b:isEngaged()), tostring(F.isCasting(b)), b:getSpeed(), p.x, p.y, p.z, tostring(D.wanted(b, player)))
            end
        end

        state('before')
        mob:castSpell(METEOR, tank.body())
        F.advance(0.4)
        state('after one tick')
        F.advance(60, function(gone)
            local casting = F.isCasting(mob)
            sawCast = sawCast or casting
            at.tank, at.whm = tank.body():checkDistance(mob), whm.body():checkDistance(mob)
            if math.floor(gone / 4) ~= math.floor((gone - F.TICK) / 4) then
                F.note('Meteor %.1f s: the tank %.1f yalms from it, the White Mage %.1f', gone, at.tank, at.whm)
            end

            return sawCast and not casting
        end)
        assert(sawCast, 'the monster never began Meteor: the test proves nothing' .. F.story())
        F.note('the cast ended: the tank %.1f yalms from it, the White Mage %.1f', at.tank, at.whm)
        -- (time for the listeners: a stopped spell does not always say so)
        F.advance(3, function()
            return mob:getLocalVar('TEST_STOPPED') + mob:getLocalVar('TEST_CAST') > 0
        end)

        return at, ownCast, least
    end

    it('everyone, the tank too, is past 28.5 yalms when the cast ends; Meteor is interrupted; they come back and fight on', function()
        switch(true)
        local mob, tank, whm, hits = fight()
        local stoneskinBefore = whm.cast[STONESKIN] or 0
        local at, ownCast = meteor(mob, tank, whm)

        -- (a)
        assert(at.tank > SAFE, string.format('the tank was %.1f yalms from the monster when the cast ended, not past %.1f', at.tank, SAFE) .. F.story())
        assert(at.whm > SAFE, string.format('the White Mage was %.1f yalms from the monster when the cast ended, not past %.1f', at.whm, SAFE) .. F.story())
        -- (b)
        assert(mob:getLocalVar('TEST_CAST') == 0, 'the monster finished its Meteor' .. F.story())
        assert(hits.n == 0, hits.n .. ' hit(s) of Meteor landed' .. F.story())
        -- the White Mage broke its own spell to run (only said when it really was casting)
        if ownCast then
            assert((whm.cast[STONESKIN] or 0) == stoneskinBefore, 'the White Mage finished its Stoneskin instead of running' .. F.story())
        end

        -- (c) they come back: the tank to the monster, swinging again; the White Mage into its range
        local swings = tank.swings
        local back = F.advance(45, function()
            return tank.body():checkDistance(mob) < 6 and tank.swings > swings and whm.body():checkDistance(mob) < 26
        end)
        F.note('after the cast: the tank %.1f yalms from it, %d new swings; the White Mage %.1f yalms', tank.body():checkDistance(mob), tank.swings - swings,
            whm.body():checkDistance(mob))
        assert(back, 'they did not come back and fight on' .. F.story())
        assert(tank.body():getLocalVar('GAMBIT_PULLING') == 0 and tank.body():getLocalVar('SQUAD_DODGE_RUN') == 0, 'the run left its holds on the tank' .. F.story())
    end)

    it('a second Meteor 40 s later is run from as well', function()
        switch(true)
        local mob, tank, whm, hits = fight()
        meteor(mob, tank, whm)
        F.advance(40) -- (King Behemoth casts it about every 40 s)
        local casts = mob:getLocalVar('TEST_CAST')
        local at = meteor(mob, tank, whm)
        assert(at.tank > SAFE and at.whm > SAFE, string.format('the second time: the tank %.1f, the White Mage %.1f yalms from it', at.tank, at.whm) .. F.story())
        assert(mob:getLocalVar('TEST_CAST') == casts and hits.n == 0, 'the second Meteor was finished or hit somebody' .. F.story())
    end)

    it('with the switch off nobody runs and the monster finishes its Meteor', function()
        switch(false)
        local mob, tank, whm = fight()
        local at = meteor(mob, tank, whm)
        assert(at.tank < 10, string.format('the tank left the monster (%.1f yalms) with the switch off', at.tank) .. F.story())
        assert(mob:getLocalVar('TEST_CAST') == 1, 'the monster did not finish its Meteor: something else stopped it' .. F.story())
    end)
end)
