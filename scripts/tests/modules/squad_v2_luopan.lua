-----------------------------------
-- XI: Forever Offline (2026-12-31, Discord Syfin): a squad Geomancer's luopan with an aura for the party reaches 20 yalms, as
-- her own Indi aura; a player's luopan keeps its 6 (status_effect_container.cpp HandleAura).
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_v2_luopan
-----------------------------------
local F = require('modules/custom/tests/lib_squad_fight')

describe('Squad V2 combat: how far a luopan reaches', function()
    local player, sets

    before_each(function()
        F.startClock(true)
        -- (a rule that never fires: she casts no Indi or Geo spell of her own)
        sets = F.useRuleSets({ { num = 1, id = 'test.luopan.geo', name = 'Luopan', job = 'GEO',
            rules = { { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'ja', 'BOLSTER' } } } } })
    end)

    after_each(function()
        F.cleanUp(player)
        F.stopClock()
    end)

    -- a luopan of this Geomancer that far from the player: does its aura reach the player?
    local function reaches(owner, yalms)
        xi.pet.spawnPet(owner, xi.petId.LUOPAN)
        local luopan = owner:getPet()
        assert(luopan ~= nil, 'no luopan' .. F.story())
        local at = player:getPos()
        local function place()
            luopan:setPos(at.x + yalms, at.y, at.z, 0)
        end

        -- in its place before it gets the aura (it pulses at once), and nothing left of an earlier one
        place()
        F.advance(6)
        place()
        assert(not player:hasStatusEffect(xi.effect.GEO_CHR_BOOST), 'an aura from before is still on the player' .. F.story())
        xi.job_utils.geomancer.addAura(luopan, 0, xi.effect.GEO_CHR_BOOST, 10, xi.auraTarget.ALLIES)
        local got = false
        for _ = 1, 7 do
            place()
            F.advance(1)
            got = got or player:hasStatusEffect(xi.effect.GEO_CHR_BOOST)
        end
        F.note('luopan %.1f yalms from the player: %s', luopan:checkDistance(player), got and 'reached' or 'not reached')
        return got
    end

    it('a squad Geomancer\'s luopan reaches the player 15 yalms away, not 25', function()
        player = F.player()
        local mate = F.mate(player, { job = xi.job.GEO, level = 75, set = sets[1] })
        F.advance(1)
        assert(reaches(mate.body(), 15), '15 yalms' .. F.story())
        mate.body():despawnPet()
        F.advance(6)
        assert(not reaches(mate.body(), 25), '25 yalms' .. F.story())
    end)

    it('a player\'s own luopan keeps its 6 yalms', function()
        player = F.player()
        F.advance(1)
        assert(reaches(player, 4), '4 yalms' .. F.story())
        player:despawnPet()
        F.advance(6)
        assert(not reaches(player, 15), '15 yalms' .. F.story())
    end)end)