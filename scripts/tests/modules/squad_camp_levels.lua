-----------------------------------
-- A zone can include uninitialized spawns alongside living monsters.
-----------------------------------
describe('Squad camp monster levels', function()
    it('keeps a real level when the same kind also has an uninitialized spawn', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        local target = player.entities:moveTo('Wild_Rabbit')
        local pos = target:getPos()
        assert(target:isAlive() and target:getMainLvl() > 0, 'expected a living rabbit')

        local placeholder = {}
        function placeholder:isNM() return false end
        function placeholder:getAllegiance() return xi.allegiance.MOB end
        function placeholder:getPos() return pos end
        function placeholder:getName() return target:getName() end
        function placeholder:getMainLvl() return 0 end
        function placeholder:isAlive() return false end

        local zone = {}
        function zone:getMobs() return { placeholder, target } end
        local owner = {}
        function owner:getZone() return zone end
        function owner:getMainLvl() return player:getMainLvl() end
        function owner:getCharVar(key) return player:getCharVar(key) end

        local list = xi.squad.campKinds(owner, pos)
        assert(#list == 1 and list[1].count == 1, 'expected one live rabbit')
        assert(list[1].lo == target:getMainLvl() and list[1].hi == target:getMainLvl(), 'unexpected range')
    end)
end)
