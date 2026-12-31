-----------------------------------
-- The era overlay zeroes the two optional magic skills.
-----------------------------------
describe('Optional Geomancer skill merits', function()
    for _, enabled in ipairs({ 0, 1 }) do
        it(string.format('uses the job switch (%d) with expanded caps off', enabled), function()
            xi.test.world:setSetting('main.ENABLE_GEO_RUN', enabled)
            xi.test.world:setSetting('map.FULL_MERITS', 0)
            xi.test.world:setSetting('map.MERIT_CAPS_EXPANDED', 0)
            local player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME, job = xi.job.GEO, level = 75 })
            player:setMerits(5)
            for _, skill in ipairs({ xi.merit.GEOMANCY_SKILL, xi.merit.HANDBELL_SKILL }) do
                assert(player:raiseMerit(skill) == enabled, 'wrong skill rank')
                assert(player:getMerit(skill) == 2 * enabled, 'wrong skill value')
            end

            assert(player:getMeritCount() == 5 - 2 * enabled, 'wrong merit cost')
        end)
    end
end)
