-----------------------------------
-- Sagheera names her rewards by item ID. The squad gear menu uses the generated era table.
-----------------------------------
describe('Squad gear from Sagheera', function()
    it('lists both Warrior upgrades at their own levels and keeps unsupported gear out', function()
        xi.test.world:setSetting('main.RESTRICT_CONTENT', 1)
        xi.test.world:setSetting('main.ENABLE_COP', 1)

        local function choices(level)
            local found = {}
            for _, entry in ipairs(squadPoolSlotFits(xi.job.WAR, xi.slot.HEAD, level)) do
                found[entry.id] = true
            end

            return found
        end

        local low = choices(74)
        local high = choices(75)
        assert(low[xi.item.FIGHTERS_MASK_P1] and not low[xi.item.WARRIORS_MASK_P1])
        assert(high[xi.item.FIGHTERS_MASK_P1] and high[xi.item.WARRIORS_MASK_P1])
        assert(not high[xi.item.ASKAR_ZUCCHETTO])

        xi.test.world:setSetting('main.ENABLE_COP', 0)
        local closed = choices(75)
        assert(not closed[xi.item.FIGHTERS_MASK_P1] and not closed[xi.item.WARRIORS_MASK_P1])
    end)

    it('allows both optional jobs to choose the Brutal Earring at 75 with CoP on', function()
        xi.test.world:setSetting('main.ENABLE_GEO_RUN', 1)
        xi.test.world:setSetting('main.ENABLE_COP', 1)
        for _, job in ipairs({ xi.job.GEO, xi.job.RUN }) do
            local found = false
            for _, entry in ipairs(squadPoolSlotFits(job, xi.slot.EAR1, 75)) do
                if entry.id == xi.item.BRUTAL_EARRING then
                    found = true
                    break
                end
            end

            assert(found, 'Brutal Earring missing from a level 75 gear list')
        end
    end)
end)
