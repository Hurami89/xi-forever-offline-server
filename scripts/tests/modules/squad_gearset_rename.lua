-----------------------------------
-- Exercise two active members with the same set name on different jobs.
-- Keep the player's persistent gear and rule files out of the test.
-----------------------------------
local F = dofile('modules/custom/tests/lib_squad_fight.lua')

describe('Squad gear set names by job #exhaustive', function()
    local owner

    before_each(function()
        F.startClock()
        owner = F.player()
    end)

    after_each(function()
        F.cleanUp(owner)
        F.stopClock()
    end)

    it('renames the active set on only the selected job', function()
        local healer = F.mate(owner, { job = xi.job.WHM })
        local tank = F.mate(owner, { job = xi.job.PLD })
        local swap = xi.v2.gearswap
        swap.rules(healer.body(), { idle = 'Shared' })
        swap.rules(tank.body(), { idle = 'Shared' })

        local sets = {}
        function sets.engine()
            return true
        end

        function sets.list()
            return { { no = 1, name = 'Shared', items = {} } }
        end

        function sets.rename(_, job, old, new)
            assert(job == xi.job.WHM and old == 'Shared')
            return { no = 1, name = new, items = {} }
        end

        local env = setmetatable({}, { __index = _G })
        function env.require(path)
            if path == 'modules/custom/lua/squad_gearsets' then
                return sets
            elseif path == 'modules/custom/lua/squad_rulesets' then
                return {}
            end
            return require(path)
        end

        local ui = setfenv(assert(loadfile('modules/custom/lua/squad_gearset_ui.lua')), env)()
        ui.list = function()
        end
        ui.command(owner, healer.row, { 'rename', '1', 'Healing' }, {})
        assert(swap.setsFor(healer.body()).modes[1] == 'Healing')
        assert(swap.setsFor(tank.body()).modes[1] == 'Shared')
    end)
end)
