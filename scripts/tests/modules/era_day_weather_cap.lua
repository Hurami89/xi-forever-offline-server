-----------------------------------
-- XI: Forever Offline: era day and weather bonus cap (main.ERA_DAY_WEATHER_CAP).
-- Covers: modules/custom/lua/era_day_weather_cap.lua
--
-- Off is guaranteed by the loader, which installs no override when the key is not 1. The module reads its key when
-- the server loads, so the "off" branches below run only when the suite is started with the key at 0.
-----------------------------------
local moduleTest = require('scripts.tests.helpers.modules')

local modulePath = 'modules/custom/lua/era_day_weather_cap.lua'
local setting    = xi.settings.main.ERA_DAY_WEATHER_CAP
local switchedOn = setting == 1 or setting == true

describe('Era day and weather cap', function()
    local player
    local stock -- the server's own function, under every override

    local function assertMultiplier(got, want, what)
        assert(math.abs(got - want) < 0.000001, string.format('%s: expected %.2f, got %.4f', what, want, got))
    end

    setup(function()
        local _, upstream = moduleTest.overrideAndUpstream('xi.spells.damage.calculateDayAndWeather', modulePath)
        stock = upstream

        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BLM, level = 75 })
    end)

    before_each(function()
        xi.test.world:setVanaDay(xi.day.EARTHSDAY)
        player:setWeather(xi.weather.NONE)
        player:setMod(xi.mod.DAY_NUKE_BONUS, 0)
        player:setMod(xi.mod.FORCE_DW_BONUS_PENALTY, 0)
    end)

    it('is installed exactly when the switch is on', function()
        if switchedOn then
            moduleTest.assertOverridesApplied(modulePath)
        else
            local installed = moduleTest.overrideAndUpstream('xi.spells.damage.calculateDayAndWeather', modulePath)
            assert(installed == nil, 'the switch is off but the override is installed')
        end
    end)

    it('stops at 1.35 where the server stops at 1.40', function()
        -- Earthsday, double earth weather and a day bonus from gear: 1 + 0.10 + 0.25 + 0.05 and more.
        player:setWeather(xi.weather.SAND_STORM)

        for _, dayBonus in ipairs({ 5, 10, 30 }) do
            player:setMod(xi.mod.DAY_NUKE_BONUS, dayBonus)

            local forced = xi.spells.damage.calculateDayAndWeather(player, xi.element.EARTH, true)
            assertMultiplier(stock(player, xi.element.EARTH, true), 1.40, string.format('the server with a day bonus of %d', dayBonus))
            assertMultiplier(forced, switchedOn and 1.35 or 1.40, string.format('a day bonus of %d', dayBonus))
        end

        -- The same through the waist item's modifier, as a cast asks (alwaysApply false).
        player:setMod(xi.mod.FORCE_DW_BONUS_PENALTY, 1)
        local asCast = xi.spells.damage.calculateDayAndWeather(player, xi.element.EARTH, false)
        assertMultiplier(asCast, switchedOn and 1.35 or 1.40, 'with the bonus forced by gear')
    end)

    it('leaves every multiplier up to 1.35 as the server has it', function()
        local cases =
        {
            -- { what, weather, day bonus from gear, element, multiplier }
            { 'matching day and double weather', xi.weather.SAND_STORM, 0, xi.element.EARTH, 1.35 },
            { 'matching day and single weather', xi.weather.DUST_STORM, 0, xi.element.EARTH, 1.20 },
            { 'matching day and a day bonus',    xi.weather.NONE,       5, xi.element.EARTH, 1.15 },
            { 'matching day only',               xi.weather.NONE,       0, xi.element.EARTH, 1.10 },
            { 'double weather only',             xi.weather.SAND_STORM, 0, xi.element.FIRE,  1.00 },
            { 'weak day and weak double weather', xi.weather.SAND_STORM, 0, xi.element.THUNDER, 0.65 },
            { 'no element',                      xi.weather.SAND_STORM, 0, xi.element.NONE,  1.00 },
        }

        for _, case in ipairs(cases) do
            player:setWeather(case[2])
            player:setMod(xi.mod.DAY_NUKE_BONUS, case[3])

            local got = xi.spells.damage.calculateDayAndWeather(player, case[4], true)
            assertMultiplier(stock(player, case[4], true), case[5], string.format('the server, %s', case[1]))
            assertMultiplier(got, case[5], case[1])
        end
    end)
end)
