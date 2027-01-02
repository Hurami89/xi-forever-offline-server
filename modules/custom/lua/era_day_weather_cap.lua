-----------------------------------
-- XI: Forever Offline: era day and weather bonus cap (main.ERA_DAY_WEATHER_CAP; 2027-01-02)
--
-- The day and weather multiplier stops at 1.35 where the server stops it at 1.40: anything above 1.35 is cut.
-- Matching day and double weather give 1.35 by themselves, so with era gear that means a further bonus on top of
-- both (a day bonus such as the Zodiac Ring's). It holds for everything that asks the server's day and weather
-- function: damage spells, cures, drains, blue magic, skillchains, monster skills, additional effects, spikes and a
-- few job abilities.
-- One era cast measured 1.35 exactly and the era's printed sources say 30%; either way it was below 1.40.
-- Sources: FFXIclopedia, Calculating Magic Damage (revision of February 2008: the measured 1.35); Hunter's Bible 2nd
-- (2007, p. 392) and Studio Gobli (2007) for the printed 30%.
--
-- Switched off (0, or the key missing), no override is installed and the server's function runs untouched.
-- The setting is read when the map server starts.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local setting = xi.settings.main.ERA_DAY_WEATHER_CAP -- the launcher writes 1 or 0; anything but 1 or true is off
local m       = Module:new('era_day_weather_cap', setting == 1 or setting == true)

m:addOverride('xi.spells.damage.calculateDayAndWeather', function(caster, spellElement, alwaysApply)
    return math.min(super(caster, spellElement, alwaysApply), 1.35)
end)

return m
