-----------------------------------
-- Dahu (Western Altepa Desert) comes with fire or earth weather, an hour after the area starts or it was last there.
-- It is Wings of the Goddess content: an older world does not have it.
-----------------------------------
describe('Dahu', function()
    local old = xi.pre(xi.expansion.WOTG)
    ---@type CClientEntityPair
    local player
    ---@type CTestEntity
    local dahu

    local function waitForSpawns(seconds)
        xi.test.world:skipTime(seconds)
        xi.test.world:tick(xi.tick.SPAWN)
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WESTERN_ALTEPA_DESERT })
        player:setWeather(xi.weather.NONE)
        if not old then
            dahu = player.entities:get(zones[xi.zone.WESTERN_ALTEPA_DESERT].mob.DAHU)
            waitForSpawns(3660)
        end
    end)

    if old then
        it('is not there before Wings of the Goddess', function()
            assert(GetMobByID(zones[xi.zone.WESTERN_ALTEPA_DESERT].mob.DAHU) == nil)
        end)

        return
    end

    it('stays away in other weather', function()
        dahu.assert.no:isSpawned()
        player:setWeather(xi.weather.RAIN)
        waitForSpawns(60)
        dahu.assert.no:isSpawned()
    end)

    it('appears in fire weather, leaves with it, and waits for the next', function()
        player:setWeather(xi.weather.HOT_SPELL)
        waitForSpawns(60)
        dahu.assert:isSpawned()

        player:setWeather(xi.weather.NONE)
        for _ = 1, 3 do
            xi.test.world:skipTime(5)
            xi.test.world:tickEntity(dahu)
        end

        dahu.assert.no:isSpawned()

        -- Its respawn time runs out while the weather stays clear.
        waitForSpawns(3660)
        dahu.assert.no:isSpawned()

        player:setWeather(xi.weather.DUST_STORM)
        waitForSpawns(60)
        dahu.assert:isSpawned()
    end)
end)
