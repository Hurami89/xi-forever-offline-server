-----------------------------------
-- XI: Forever Offline (2026-12-30): Camp, "Tank turns the monster away" in a real fight (modules/custom/lua/squad_camp_face.lua).
--
-- A camp is set where the monster stands. The player then stands 10 yalms west of it and calls a Paladin (Tank in Party roles)
-- and a White Mage, and attacks the monster. The tank comes from the player's side, so without the choice it fights from
-- there and the monster looks at the party. With "!squad camp face on" it walks round the monster.
--   asked, with the choice on:  the tank ends on the far side of the monster seen from the others (the player and the White
--                               Mage: where they are on average), the monster faces the tank, and it has not been moved
--   asked, with the choice off: the tank stays on the party's side (so a test that always passes would show)
--
-- The monster of the test stands still by itself (lib_squad_fight: NO_MOVE), so "not moved" says little here: on a server a
-- monster follows the tank only when the tank leaves its reach, and the tank's walk stays at its fighting distance.
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_v2_camp_face
-----------------------------------
-- (minutes of real fighting: only when asked for, XI_TEST_DISPOSABLE_ALLIANCE=1)
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')

local SWORD  = { xi.item.MYTHRIL_SWORD, xi.slot.MAIN }
local SHIELD = { xi.item.KITE_SHIELD, xi.slot.SUB }

local function idleRule(ability)
    return { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'ja', ability } }
end

describe('Squad V2 combat: the camp\'s tank turns the monster away from the party', function()
    local player, sets

    before_each(function()
        F.startClock(true)
        sets = F.useRuleSets({
            {
                num = 1, id = 'test.face.pld', name = 'Face tank', job = 'PLD',
                rules = { { on = true, target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'PROVOKE' } }, idleRule('SENTINEL') },
            },
            { num = 2, id = 'test.face.whm', name = 'Face healer', job = 'WHM', rules = { idleRule('BENEDICTION') } },
        })
        player = F.player()
    end)

    after_each(function()
        if player then
            pcall(xi.commands.squad.onTrigger, player, 'camp', 'face', 'off')
            pcall(xi.commands.squad.onTrigger, player, 'camp', 'off')
        end

        F.cleanUp(player)
        F.stopClock()
    end)

    -- the angle at the monster between the tank and the others (0: the tank stands among them, 180: right across)
    local function across(mob, tank, others)
        local mp, tp = mob:getPos(), tank:getPos()
        local gx, gz = 0, 0
        for _, who in ipairs(others) do
            local p = who:getPos()
            gx, gz = gx + p.x / #others, gz + p.z / #others
        end

        local ax, az, bx, bz = tp.x - mp.x, tp.z - mp.z, gx - mp.x, gz - mp.z
        local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
        if la < 0.1 or lb < 0.1 then
            return 0, lb
        end

        return math.deg(math.acos(math.max(-1, math.min(1, (ax * bx + az * bz) / (la * lb))))), lb
    end

    local function fight(face)
        assert(xi.bots and xi.bots.campFaceMod, 'squad_camp_face.lua is not loaded (modules/init.txt: custom/lua/squad_camp_face.lua)')
        local mob = F.monster(player, 'Wild_Rabbit')
        mob:setMobAbilityEnabled(false)
        mob:setMagicCastingEnabled(false)
        -- the camp: where the monster stands (the player stands by it now)
        xi.commands.squad.onTrigger(player, 'camp', 'here')
        xi.commands.squad.onTrigger(player, 'camp', 'face', face and 'on' or 'off')
        assert(player:getCharVar('SQUAD_CAMP_FACE') == (face and 1 or 0), 'the Camp choice was not kept' .. F.story())
        -- the player, and with it the mates it calls, 10 yalms west of the monster
        local mp = mob:getPos()
        player:setPos(mp.x - 10, mp.y, mp.z, 0)
        F.advance(1)
        local tank = F.mate(player, { job = xi.job.PLD, level = 75, gear = { SWORD, SHIELD }, set = sets[1] })
        local whm = F.mate(player, { job = xi.job.WHM, level = 75, set = sets[2] })
        tank.body():setLocalVar('SQUAD_ROLE', 1) -- (Tank in Party roles)

        mob:clearPath()
        player.actions:engage(mob)
        F.advance(1.2)
        assert(player:isEngaged(), 'the player is not fighting the monster' .. F.story())
        local start = mob:getPos()
        local last = -10
        F.hurry = true
        F.advance(60, function(gone)
            local t = tank.body()
            t:setLocalVar('SQUAD_ROLE', 1)
            -- the monster is the tank's, whatever the player's first hit did
            if t:isEngaged() then
                mob:addEnmity(t, 1, 1)
                mob:setCE(t, 20000)
            end

            if gone - last >= 5 then
                last = gone
                local angle = across(mob, t, { player, whm.body() })
                local on = mob:getTarget()
                F.note('%.0f s: the tank %.1f yalms from it, %.0f degrees across from the others, the monster on %s, the tank %s', gone, t:checkDistance(mob), angle,
                    on and on:getName() or 'nobody', BotIsMoving(tank.id) and 'walks' or 'stands')
            end
        end)
        F.hurry = false

        local t = tank.body()
        local angle, room = across(mob, t, { player, whm.body() })
        local now = mob:getPos()
        local moved = math.sqrt((now.x - start.x) ^ 2 + (now.z - start.z) ^ 2)
        local on = mob:getTarget()
        F.note('in the end: %.0f degrees across, the others %.1f yalms from it, the monster moved %.1f yalms, it is on %s, the tank swung %d times', angle, room, moved,
            on and on:getName() or 'nobody', tank.swings)
        return { mob = mob, tank = tank, angle = angle, room = room, moved = moved, onTank = on ~= nil and on:getID() == tank.id }
    end

    it('with the choice on the tank ends across the monster from the others, and the monster looks at the tank', function()
        local r = fight(true)
        assert(r.tank.swings > 0, 'the tank never fought the monster' .. F.story())
        assert(r.onTank, 'the monster is not on the tank: the test proves nothing' .. F.story())
        assert(r.room >= 1.5, string.format('the others stand at the monster (%.1f yalms): no side can be told, the test proves nothing', r.room) .. F.story())
        assert(r.angle >= 125, string.format('the tank is %.0f degrees across from the others, not on the far side (125 and more)', r.angle) .. F.story())
        assert(r.mob:isFacing(r.tank.body()), 'the monster does not face the tank' .. F.story())
        assert(r.moved < 1.5, string.format('the monster was moved %.1f yalms', r.moved) .. F.story())
    end)

    it('with the choice off the tank stays on the party\'s side', function()
        local r = fight(false)
        assert(r.tank.swings > 0, 'the tank never fought the monster' .. F.story())
        assert(r.angle < 90, string.format('the tank went round the monster by itself (%.0f degrees across)', r.angle) .. F.story())
    end)
end)
