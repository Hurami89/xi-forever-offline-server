-----------------------------------
-- A stalled puller and a failed drag use the same camp leash.
-----------------------------------
describe('Squad camp handoff', function()
    it('keeps a distant monster out of the camp focus until it arrives', function()
        local camp = { zone = xi.zone.DYNAMIS_BASTOK, x = 0, y = 0, z = 0, fight = 20 }
        local pos = { x = 45, y = 0, z = 0 }
        local mob = {}
        function mob:getPos()
            return pos
        end

        assert(not xi.bots.campHandoffInRange(camp, mob), '45 yalms is outside the default leash')
        camp.fight = 25
        assert(xi.bots.campHandoffInRange(camp, mob), 'a wider plan can accept a caster at 45')
        camp.fight = 20
        pos.x = 40
        assert(xi.bots.campHandoffInRange(camp, mob), 'the edge of the leash is included')
        pos.x = 8
        pos.y = 30
        assert(not xi.bots.campHandoffInRange(camp, mob), 'no handoff to another floor')
        pos.y = 0
        assert(xi.bots.campHandoffInRange(camp, mob), 'arrival at camp')
    end)
end)
