-----------------------------------
-- XI: Forever Offline (2026-12-30): the plan row "Hold at hate" in a real fight (alliance_calls.lua CALL.holdhate; the engine:
-- gambits_container.cpp HateHoldNow, squad_alliance.h HateHeld).
--
-- A Squadmates V2 tank (Paladin, Tank in Party roles) and a Warrior fight a monster with the player. The row "holdhate 80 40"
-- is put in the plan's Defaults. The test keeps the hate of the two on the monster at fixed values and counts the Warrior's swings:
--   at 15 % of the tank's hate      the Warrior hits
--   above the tank's hate           it stops (its normal attacks are off, as under "hold")
--   back at 60 %                    it still waits (the lower value is 40 %: no flutter)
--   at 15 %                         it hits again
--   at 60 % coming from below       it hits (the same value that held it before)
--   and the tank, far above itself, never stops; with "holdhate off" the Warrior hits at 90 % too.
--
-- Needs Alliances switched on (settings main SQUAD_ALLIANCES = 1, or XI_MAIN_SQUAD_ALLIANCES=1): without it the engine reads no
-- alliance var at all and the test says so. The clock is the real one (the engine reads the hate twice a second by the
-- program's clock). Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_v2_hold_hate
-----------------------------------
-- (minutes of real fighting: only when asked for, XI_TEST_DISPOSABLE_ALLIANCE=1)
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' or not xi.squad or not xi.squad.alliancesOn() then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')

local SWORD  = { xi.item.MYTHRIL_SWORD, xi.slot.MAIN }
local SHIELD = { xi.item.KITE_SHIELD, xi.slot.SUB }
local AXE    = { xi.item.MYTHRIL_AXE, xi.slot.MAIN }
local TANK_HATE = 20000

local function idleRule(ability)
    return { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'ja', ability } }
end

describe('Squad V2 combat: hold at hate', function()
    local player, sets

    before_each(function()
        F.startClock(true)
        sets = F.useRuleSets({
            { num = 1, id = 'test.hate.pld', name = 'Hate tank', job = 'PLD', rules = { idleRule('SENTINEL') } },
            { num = 2, id = 'test.hate.war', name = 'Hate fighter', job = 'WAR', rules = { idleRule('WARCRY') } },
        })
        player = F.player()
    end)

    -- The plan is kept in a file of the server (modules/custom/lua/alliance_plans_data.lua) by the character's id, and a test's
    -- characters get the same ids run after run: a "holdhate" row of an earlier run is taken out before and after each test
    local function dropRows()
        local plans = rawget(xi, 'alliance') and xi.alliance.plans or nil
        if not (player and type(plans) == 'table' and xi.squad.plansOn(player)) then
            return
        end

        local function has()
            for _, row in ipairs(plans.working(player).defaultCalls or {}) do
                if string.find(row, 'holdhate', 1, true) then
                    return true
                end
            end

            return false
        end

        -- (the rows are numbered as the player reads them; a test's plan has no other row of its own, and the rows every plan
        -- has cannot be removed: each number is tried until the row is gone)
        for i = 1, 40 do
            if not has() then
                return
            end

            plans.command(player, { 'default', 'remove', tostring(i) })
        end
    end
    after_each(function()
        if player and rawget(xi, 'alliance') and xi.alliance.calls then
            pcall(xi.alliance.calls.line, player, 'holdhate off')
            pcall(dropRows)
        end

        F.cleanUp(player)
        F.stopClock()
    end)

    local function fight()
        assert(type(rawget(xi, 'alliance')) == 'table' and type(xi.alliance.calls) == 'table',
            'Alliances are switched off in this test world (SQUAD_ALLIANCES): "holdhate" is an order of the alliance code')
        local mob = F.monster(player, 'Wild_Rabbit')
        mob:setAutoAttackEnabled(false)
        mob:setMobAbilityEnabled(false)
        mob:setMagicCastingEnabled(false)
        local tank = F.mate(player, { job = xi.job.PLD, level = 75, gear = { SWORD, SHIELD }, set = sets[1] })
        local war = F.mate(player, { job = xi.job.WAR, level = 75, gear = { AXE }, set = sets[2] })
        assert(F.engage(player, tank, mob, 40), 'the tank never joined the fight' .. F.story())
        local joined = F.advance(40, function()
            return war.swings > 0
        end)
        assert(joined, 'the Warrior never hit the monster' .. F.story())
        return mob, tank, war
    end

    -- the fight goes on for `seconds` with the Warrior's hate held at `percent` of the tank's. -> the swings of both in that time
    local function hold(mob, tank, war, percent, seconds)
        local w0, t0 = war.swings, tank.swings
        -- (the two go on acting between two ticks: a Provoke, a Flash, a hit each add hate before the test sets it again. The
        -- lowest and highest the engine can have read are kept, and said)
        local low, high, first = 999, 0, true
        F.advance(seconds, function()
            local t, w = tank.body(), war.body()
            local theirs = mob:getCE(t) + mob:getVE(t)
            if not first and theirs > 0 then
                local seen = (mob:getCE(w) + mob:getVE(w)) * 100 / theirs
                low, high = math.min(low, seen), math.max(high, seen)
            end

            first = false
            t:setLocalVar('SQUAD_ROLE', 1) -- (Tank in Party roles: whom "the tank" means with no tanks order)
            mob:addEnmity(t, 1, 1) -- (an entry, when it has none yet)
            mob:addEnmity(w, 1, 1)
            mob:setCE(t, TANK_HATE)
            mob:setVE(t, 0)
            mob:setCE(w, math.floor(TANK_HATE * percent / 100))
            mob:setVE(w, 0)
        end)
        F.note('hate set to %d %% of the tank\'s for %d s (between two ticks it was %.0f to %.0f %%): the Warrior swung %d times, the tank %d (ALLY_HOLD_HATE %d)', percent, seconds,
            low, high, war.swings - w0, tank.swings - t0, war.body():getLocalVar('ALLY_HOLD_HATE'))
        return war.swings - w0, tank.swings - t0, low, high
    end

    it('the Warrior stops at 80 % of the tank\'s hate and starts again only below the lower value; the tank never stops', function()
        local mob, tank, war = fight()
        -- as the owner ordered it: a row of the plan's Defaults (an order by hand given in a member's first seconds is replaced
        -- by the Defaults when they reach it, as any hold is: found by running this)
        local plansOn = xi.squad.plansOn(player) and type(xi.alliance.plans) == 'table'
        if plansOn then
            dropRows()
            xi.alliance.plans.command(player, { 'default', 'add', 'holdhate', '80', '40' })
            local rows = xi.alliance.plans.working(player).defaultCalls or {}
            F.note('the plan\'s Defaults: %s', table.concat(rows, '; '))
            local kept = false
            for _, row in ipairs(rows) do
                kept = kept or row == 'holdhate 80 40'
            end

            assert(kept, 'the row was not kept in the plan\'s Defaults' .. F.story())
        else
            xi.alliance.calls.line(player, 'holdhate 80 40')
        end

        F.note('plans %s; after the order: the call on the Warrior %s, its var %d', tostring(plansOn), tostring(xi.alliance.call(war.body(), 'holdhate')), war.body():getLocalVar('ALLY_HOLD_HATE'))
        local _, waited = F.advance(20, function()
            return war.body():getLocalVar('ALLY_HOLD_HATE') ~= 0
        end)
        F.note('the Warrior has the value after %.1f s', waited)
        assert(war.body():getLocalVar('ALLY_HOLD_HATE') == 80 + 256 * 40, 'the order did not reach the Warrior (ALLY_HOLD_HATE ' ..
            war.body():getLocalVar('ALLY_HOLD_HATE') .. ')' .. F.story())

        -- The values are set well away from the two limits (80 and 40): the mates' own actions move their hate by some percent
        -- between two ticks (the first run of this test set 70 against a lower value of 60, and a Provoke of the tank took it under)
        local free = hold(mob, tank, war, 15, 12)
        assert(free >= 2, 'at 15 % the Warrior should hit, it swung ' .. free .. ' times' .. F.story())

        hold(mob, tank, war, 130, 3) -- (the engine reads the hate twice a second; a swing already begun may still land)
        local held, tankSwings = hold(mob, tank, war, 130, 12)
        assert(held == 0, 'above the tank\'s hate the Warrior should wait, it swung ' .. held .. ' times' .. F.story())
        assert(tankSwings >= 2, 'the tank stopped too (' .. tankSwings .. ' swings)' .. F.story())
        assert(war.body():isEngaged(), 'the hold made the Warrior put its weapon away' .. F.story())

        -- between the two limits: under 80, where a free member would hit, and over 40: it must still wait
        local between, _, low, high = hold(mob, tank, war, 60, 12)
        assert(low >= 40 and high < 80, string.format('the hate did not stay between the limits (%.0f to %.0f %%): the test proves nothing', low, high) .. F.story())
        assert(between == 0, 'back at 60 % it should still wait (the lower value is 40 %), it swung ' .. between .. ' times' .. F.story())

        hold(mob, tank, war, 15, 3)
        local again
        again, _, low, high = hold(mob, tank, war, 15, 12)
        assert(again >= 2, 'at 15 % again the Warrior should hit, it swung ' .. again .. ' times' .. F.story())

        -- and a free member between the limits hits (60 % again, coming from below this time). No word about the range here: a
        -- Provoke of the Warrior itself can lift it over 80 for a moment (its hate is small then), and had that held it, it
        -- would have stayed held at 60 and this would fail
        local up
        up, _, low, high = hold(mob, tank, war, 60, 12)
        assert(up >= 2, 'at 60 % coming from below the Warrior should hit, it swung ' .. up .. ' times' .. F.story())
    end)
    it('with "holdhate off" the Warrior hits above the tank\'s hate as well', function()
        local mob, tank, war = fight()
        xi.alliance.calls.line(player, 'holdhate 80')
        F.advance(2)
        hold(mob, tank, war, 130, 3)
        local held = hold(mob, tank, war, 130, 8)
        assert(held == 0, 'above the tank\'s hate the Warrior should wait, it swung ' .. held .. ' times' .. F.story())
        xi.alliance.calls.line(player, 'holdhate off')
        F.advance(2)
        assert(war.body():getLocalVar('ALLY_HOLD_HATE') == 0, 'the order was not ended' .. F.story())
        local free = hold(mob, tank, war, 130, 12)
        assert(free >= 2, 'with the order off the Warrior should hit above the tank\'s hate, it swung ' .. free .. ' times' .. F.story())
    end)
    -- (2026-12-31, the owner; review finding 1) the order typed by hand as the first thing of the session, before any plan is
    -- named: General is made by itself some seconds later (the keep timer), and the order must still be in force after it
    it('a first order by hand is still in force after General is made by itself', function()
        local mob, tank, war = fight()
        dropRows()
        xi.alliance.calls.line(player, 'holdhate 80 40')
        F.advance(1)
        assert(war.body():getLocalVar('ALLY_HOLD_HATE') == 80 + 256 * 40, 'the order did not reach the Warrior' .. F.story())
        local named = false
        F.advance(20, function(gone)
            named = named or (xi.alliance.plans ~= nil and xi.alliance.plans.working(player).name ~= nil)
            return named and gone > 12
        end)
        F.note('20 s later: the plan in use is %s, the call on the Warrior %s, its var %d', tostring(xi.alliance.plans ~= nil and xi.alliance.plans.working(player).name),
            tostring(xi.alliance.call(war.body(), 'holdhate')), war.body():getLocalVar('ALLY_HOLD_HATE'))
        assert(named, 'no plan was made in 20 s: the test proves nothing' .. F.story())
        assert(war.body():getLocalVar('ALLY_HOLD_HATE') == 80 + 256 * 40, 'the first order by hand was gone after General was made (ALLY_HOLD_HATE ' ..
            war.body():getLocalVar('ALLY_HOLD_HATE') .. ')' .. F.story())
        hold(mob, tank, war, 130, 3)
        local held = hold(mob, tank, war, 130, 10)
        assert(held == 0, 'above the tank\'s hate the Warrior should wait, it swung ' .. held .. ' times' .. F.story())
    end)end)
