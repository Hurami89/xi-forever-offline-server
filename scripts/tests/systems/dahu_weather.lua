-----------------------------------
-- Dahu (Western Altepa Desert) comes with fire or earth weather, an hour after the area starts or it was last there.
-----------------------------------
describe('Dahu', function()
    ---@type CClientEntityPair
    local player
    ---@type CTestEntity
    local dahu

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WESTERN_ALTEPA_DESERT })
        dahu   = player.entities:get(zones[xi.zone.WESTERN_ALTEPA_DESERT].mob.DAHU)
        player:setWeather(xi.weather.NONE)
        xi.test.world:skipTime(3660)
        xi.test.world:tick(xi.tick.SPAWN)
    end)

    it('stays away in other weather', function()
        dahu.assert.no:isSpawned()
        player:setWeather(xi.weather.RAIN)
        xi.test.world:tick(xi.tick.SPAWN)
        dahu.assert.no:isSpawned()
    end)

    it('appears in fire weather and leaves with it', function()
        player:setWeather(xi.weather.HOT_SPELL)
        xi.test.world:tick(xi.tick.SPAWN)
        dahu.assert:isSpawned()

        player:setWeather(xi.weather.NONE)
        for _ = 1, 3 do
            xi.test.world:skipTime(5)
            xi.test.world:tickEntity(dahu)
        end

        dahu.assert.no:isSpawned()

        -- Its respawn time runs out while the weather stays clear.
        xi.test.world:skipTime(3660)
        xi.test.world:tick(xi.tick.SPAWN)
        dahu.assert.no:isSpawned()

        player:setWeather(xi.weather.DUST_STORM)
        xi.test.world:tick(xi.tick.SPAWN)
        dahu.assert:isSpawned()
    end)
end)
