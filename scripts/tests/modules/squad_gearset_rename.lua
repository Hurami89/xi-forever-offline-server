-----------------------------------
-- Exercise two active members with the same set name on different jobs.
-- Keep the player's persistent gear and rule files out of the test.
-----------------------------------
local F = dofile('modules/custom/tests/lib_squad_fight.lua')

describe('Squad gear set names by job #exhaustive', function()
    local owner
    local G = require('modules/custom/lua/squad_gearsets')
    local W = require('modules/custom/lua/squad_gearwhen')
    local real = { engine = G.engine, list = G.list, rename = G.rename, rows = W.list }

    before_each(function()
        F.startClock()
        owner = F.player()
    end)

    after_each(function()
        G.engine, G.list, G.rename, W.list = real.engine, real.list, real.rename, real.rows
        F.cleanUp(owner)
        F.stopClock()
    end)

    it('renames the set on only the selected job, and its row in "When to wear" follows', function()
        -- each job has one set, number 1, and one row that names it
        local names = { [xi.job.WHM] = 'Shared', [xi.job.PLD] = 'Shared' }
        G.engine = function()
            return true
        end

        G.list = function(_, job)
            return { { no = 1, name = names[job], items = {} } }
        end

        G.rename = function(_, job, old, new)
            assert(job == xi.job.WHM and old == 'Shared')
            names[job] = new
            return { no = 1, name = new, items = {} }
        end

        W.list = function()
            return { W.readRow('midle;0;1;') }
        end

        local healer = F.mate(owner, { job = xi.job.WHM })
        local tank = F.mate(owner, { job = xi.job.PLD })
        local swap = xi.v2.gearswap
        assert(swap.setsFor(healer.body()).modes[1] == 'Shared' and swap.setsFor(tank.body()).modes[1] == 'Shared')

        local ui = assert(loadfile('modules/custom/lua/squad_gearset_ui.lua'))()
        ui.list = function()
        end
        ui.command(owner, healer.row, { 'rename', '1', 'Healing' }, {})
        assert(swap.setsFor(healer.body()).modes[1] == 'Healing')
        assert(swap.setsFor(tank.body()).modes[1] == 'Shared')
    end)
end)
