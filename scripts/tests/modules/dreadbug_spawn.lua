-----------------------------------
-- A Boy's Dream. The quest marker is on a ledge outside the walkable tunnel.
-----------------------------------
describe('Dreadbug spawn in Crawlers Nest', function()
    it('has a clear line and a return path to the tunnel', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.CRAWLERS_NEST, job = xi.job.PLD, level = 60 })
        local zone = player:getZone()
        local mob = GetMobByID(zones[xi.zone.CRAWLERS_NEST].mob.DREADBUG)
        local home = mob:getSpawnPos()
        assert(math.abs(home.x + 21) < 0.1 and math.abs(home.y + 8.453) < 0.1 and math.abs(home.z - 124) < 0.1)
        local entry = { x = -20, y = -8.330, z = 130 }
        if zone:findClosestNavPoint(entry) then
            assert(zone:canReach(home, entry), 'spawn is isolated from the tunnel')
            assert(zone:canReach(entry, home), 'cannot reach Dreadbug from the tunnel')
            assert(zone:lineOfSight(entry, home), 'a wall blocks targeting Dreadbug')
        end
    end)
end)
