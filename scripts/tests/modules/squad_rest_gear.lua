-----------------------------------
-- (2027-01-02, Discord blitz and Hasuko) Resting gear and the rules between fights, on the real map server. A mate with a set for
-- Resting that changes its max HP or MP sat down and stood up for ever:
--   * the set gives HP: at full HP it is at 93 % of the new max, so "HP below 97 %: Regen" came true, the spell took MP, and it
--     sat down for that MP in the same set again;
--   * the set has less MP than its usual gear: full in it, it stood up, put its usual gear on and was not full any more.
-- It creates characters: only on an isolated, disposable database (XI_TEST_DISPOSABLE_ALLIANCE=1).
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_rest_gear
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')
local REGEN = xi.magic.spell.REGEN
local HP_RING, MP_EARRING = 13567, 14812 -- Bomb Queen Ring: HP +75; Loquacious Earring: MP +30

local function regen(num, below, wake)
    return { num = num, id = 'test.rest.regen' .. num, name = 'Regen ' .. num, job = 'WHM', rules =
    {
        { on = true, target = 'SELF', conds = { { 'HPP_LT', below }, { 'NOT_STATUS', 'REGEN' } }, ooc = true, wake = wake, action = { 'spell', 'REGEN' } },
    } }
end

local SETS = { regen(1, 1), regen(2, 97), regen(3, 97, true) }

describe('Squad V2: resting gear between fights', function()
    local player, mate
    local G = require('modules/custom/lua/squad_gearsets')
    local W = require('modules/custom/lua/squad_gearwhen')

    before_each(function()
        F.startClock(false)
        F.useRuleSets(SETS)
        player = F.player()
        player:setCharVar('SQUAD_IDLEREST_OFF', 0)
        player:setCharVar('SQUAD_IDLEREST_PCT', 100)
    end)

    after_each(function()
        player:setCharVar('SQUAD_IDLEREST_PCT', 0)
        F.cleanUp(player)
        F.stopClock()
    end)

    -- a White Mage with this Rule Set, its usual gear (MP) and its resting gear (HP)
    local function whiteMage(set)
        assert(W.save(player, xi.job.WHM, {}), 'the list was not emptied')
        G.forget()
        for no in pairs(GetSquadGearSets(player:getID(), xi.job.WHM) or {}) do
            DeleteSquadGearSet(player:getID(), xi.job.WHM, no)
        end

        G.forget()
        assert(G.save(player, xi.job.WHM, 'Idle', { [xi.slot.EAR1] = MP_EARRING }), 'no set Idle')
        assert(G.save(player, xi.job.WHM, 'Rest', { [xi.slot.RING1] = HP_RING }), 'no set Rest')
        assert(W.save(player, xi.job.WHM, { assert(W.readRow('midle;0;1;')), assert(W.readRow('mrest;0;2;')) }), 'the list was not saved')
        G.forget()
        W.forget()

        mate = F.mate(player, { job = xi.job.WHM, set = set })
        for _, id in ipairs({ HP_RING, MP_EARRING }) do
            if not mate.body():hasItem(id) then
                mate.body():addItem(id)
            end
        end

        F.advance(15)
        local b = mate.body()
        b:setHP(b:getMaxHP())
        b:setMP(b:getMaxMP())
        -- (it may have sat down for the MP of the new gear: the case starts with a mate that stands, full)
        assert(F.advance(60, function()
            return b:getAnimation() ~= xi.animation.HEALING and b:getHPP() == 100 and b:getMPP() == 100
        end), 'it did not stand up full before the case')
        F.advance(5)
        return b
    end

    local function seated(b)
        return b:getAnimation() == xi.animation.HEALING
    end

    -- lets it rest for this long -> how often it sat down, and whether it wore its resting gear
    local function watch(b, seconds)
        local sits, was, wore = 0, seated(b), false
        F.advance(seconds, function()
            local now = seated(b)
            if now ~= was then
                F.note('%s: HP %d/%d, MP %d/%d, ring %d, ear %d', now and 'sits down' or 'stands up', b:getHP(), b:getMaxHP(), b:getMP(), b:getMaxMP(),
                    b:getEquipID(xi.slot.RING1), b:getEquipID(xi.slot.EAR1))
                sits = sits + (now and 1 or 0)
                was = now
            end

            wore = wore or b:getEquipID(xi.slot.RING1) == HP_RING
        end)
        F.note('after %d s: sat down %d times, Regen %d times', seconds, sits, mate.cast[REGEN] or 0)
        return sits, wore
    end

    local function rested(b)
        return not seated(b) and b:getHPP() == 100 and b:getMPP() == 100 and b:getEquipID(xi.slot.RING1) ~= HP_RING and
            b:getEquipID(xi.slot.EAR1) == MP_EARRING
    end

    it('the resting set has less MP than the usual gear: it rests once', function()
        local b = whiteMage(1)
        b:setMP(b:getMaxMP() - 200)
        local sits, wore = watch(b, 150)
        print('[restgear] less MP' .. F.story())
        assert(wore, 'it never wore its resting gear' .. F.story())
        assert(sits == 1, 'it sat down ' .. sits .. ' times' .. F.story())
        assert(rested(b), 'it is not rested in its usual gear' .. F.story())
    end)

    for _, case in ipairs({ { 2, 'without' }, { 3, 'with' } }) do
        it('the resting set gives HP: no Regen for a mate that lost none, ' .. case[2] .. ' "Wake to act"', function()
            local b = whiteMage(case[1])
            b:setMP(b:getMaxMP() - 200)
            local sits, wore = watch(b, 180)
            print('[restgear] more HP, ' .. case[2] .. ' wake' .. F.story())
            assert(wore, 'it never wore its resting gear' .. F.story())
            assert((mate.cast[REGEN] or 0) == 0, 'Regen on a mate that lost no HP' .. F.story())
            assert(sits == 1, 'it sat down ' .. sits .. ' times' .. F.story())
            assert(rested(b), 'it is not rested in its usual gear' .. F.story())
        end)
    end

    it('a mate that is really hurt still gets its Regen, and rests until it is full', function()
        local b = whiteMage(3)
        b:setMP(b:getMaxMP() - 200)
        b:setHP(math.floor(b:getMaxHP() * 0.6))
        watch(b, 240)
        print('[restgear] hurt' .. F.story())
        assert((mate.cast[REGEN] or 0) >= 1, 'no Regen on a hurt mate' .. F.story())
        assert(rested(b), 'it is not rested in its usual gear' .. F.story())
    end)
end)
