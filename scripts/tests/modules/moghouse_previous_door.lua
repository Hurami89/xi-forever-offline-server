-----------------------------------
-- A saved second entrance must only select a door that exists in this district.
-----------------------------------
describe('Mog House previous entrance', function()
    local function leave(zone, line)
        local player = {}
        function player:inMogHouse()
            return false
        end

        function player:getCharVar()
            return 0
        end

        function player:getZoneID()
            return zone
        end

        function player:getPreviousZoneLineID()
            return line
        end

        function player:setPos(x, y, z, rot)
            self.x, self.y, self.z, self.rot = x, y, z, rot
        end

        player.getPreviousZone = player.getZoneID
        player.getXPos = player.getCharVar
        player.getYPos = player.getCharVar
        player.getZPos = player.getCharVar
        assert(xi.moghouse.onMoghouseZoneEvent(player, zone) == -1)
        return player
    end

    it('falls back to the Mines exit for stale second-door records', function()
        for _, line in ipairs({ 1634889082, 846425466, 1735552378, 0 }) do
            local p = leave(xi.zone.BASTOK_MINES, line)
            assert(p.x == 117 and p.y == 0.99 and p.rot == 127)
            assert(p.z >= -77 and p.z <= -67)
        end
    end)

    it('keeps both genuine Markets exits', function()
        local south = leave(xi.zone.BASTOK_MARKETS, 1668443514)
        local north = leave(xi.zone.BASTOK_MARKETS, 1634889082)
        assert(south.z >= -32 and south.z <= -28)
        assert(north.z >= 28 and north.z <= 32)
    end)
end)
