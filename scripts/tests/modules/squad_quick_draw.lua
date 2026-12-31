-----------------------------------
-- Quick Draw is a menu. Each of its eight shots is a separate job ability.
-----------------------------------
describe('Squad Quick Draw', function()
    it('skips the menu in a saved COR set while keeping the named shots', function()
        local rules = require('modules/custom/lua/squad_rulesets')
        local job = { job = xi.job.COR, level = 40, subJob = 0, subLevel = 0 }
        local set = {
            format = rules.SET_FORMAT,
            version = rules.VERSION,
            num = 1,
            id = 'draw',
            name = 'Ranged',
            job = 'COR',
            rules = { { target = 'SELF', cond = { 'ALWAYS' }, action = { 'ja', 'QUICK_DRAW' } } },
        }
        local shots = { 'FIRE_SHOT', 'ICE_SHOT', 'WIND_SHOT', 'EARTH_SHOT', 'THUNDER_SHOT', 'WATER_SHOT', 'LIGHT_SHOT', 'DARK_SHOT' }
        for _, shot in ipairs(shots) do
            set.rules[#set.rules + 1] = { target = 'TARGET', cond = { 'ALWAYS' }, action = { 'ja', shot } }
        end

        local problems = rules.setProblems(set)
        assert(#problems == 0, table.concat(problems, ', '))
        local active, dropped = rules.usableRules(set, job)
        assert(#dropped == 1 and dropped[1][1] == 1, 'only the menu should be skipped')
        assert(#active == 8 and #set.rules == 9, 'the saved rows must remain intact')
        for i, shot in ipairs(shots) do
            assert(active[i].action[2] == shot, 'lost ' .. shot)
        end
    end)
end)
