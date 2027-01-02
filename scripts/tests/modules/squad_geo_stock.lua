-----------------------------------
-- Plan > Members uses the job default even when the member stands in melee range.
-----------------------------------
describe('Squad caster attack and stock Geomancer spells', function()
    it('keeps Scholar and Geomancer out of melee until ordered to attack', function()
        local member = require('modules/custom/lua/gambits_member')
        local attack = { byJob = 0, melee = 3, off = 5 }

        for _, job in ipairs({ xi.job.SCH, xi.job.GEO }) do
            local default = member.attackMode(attack.byJob, job, false)
            assert(default.mode == 'off' and not default.chosen and default.rules)
            local chosen = member.attackMode(attack.melee, job, false)
            assert(chosen.mode == 'melee' and chosen.chosen)
            assert(member.attackMode(attack.off, job, false).mode == 'off')
        end

        assert(member.attackMode(attack.byJob, xi.job.RUN, false).mode == 'melee')
        assert(member.attackMode(attack.byJob, xi.job.COR, false).mode == 'ranged')
    end)

    it('keeps Geo-Frailty on the enemy and places Geo-Precision on a melee ally', function()
        local stock = require('modules/custom/lua/squad_default_sets')
        for _, sets in ipairs({ stock.sets, stock.alliance }) do
            local expected = { GEO_FRAILTY = 'TARGET', GEO_PRECISION = 'MELEE' }
            for _, row in ipairs(sets.GEO.rules) do
                local name = row.action[2]
                if row.action[1] == 'spell' and expected[name] then
                    assert(row.on and row.target == expected[name], name)
                    local condition = row.conds[1]
                    assert(condition[1] == 'NOT_HAS_PET' and condition.of == 'SELF', name)
                    expected[name] = nil
                end
            end

            assert(next(expected) == nil, 'missing stock Geo spell')
        end
    end)
end)
