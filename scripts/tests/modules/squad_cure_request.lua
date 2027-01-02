-----------------------------------
-- Party chat expands <t> to a name before the server reads the request.
-----------------------------------
describe('Squad Cure requests', function()
    it('keeps an explicit recipient when all casters are asked', function()
        local caller = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WHM, level = 75 })
        local tank = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.PLD, level = 75 })
        caller.actions:inviteToParty(tank)
        tank.actions:acceptPartyInvite()
        xi.test.world:tick()
        caller:setHP(math.floor(caller:getMaxHP() / 2))
        tank:setHP(math.floor(tank:getMaxHP() / 2))

        local named = SQUAD_REQ.read(caller, string.format('all cure ii %s', tank:getName()), {})
        assert(named and #named.units == 1 and named.units[1].target:getID() == tank:getID())
        assert(named.units[1].tiers[1].id == xi.magic.spell.CURE_II)
        local own = SQUAD_REQ.read(caller, 'all cure me', {})
        assert(own and #own.units == 1 and own.units[1].target:getID() == caller:getID())
        local group = SQUAD_REQ.read(caller, 'cure all', {})
        assert(group and #group.units == 2)
    end)
end)
