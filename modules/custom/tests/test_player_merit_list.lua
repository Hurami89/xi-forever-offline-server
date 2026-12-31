-- Run from the server root with code-generated Lua enums present.
local root = (arg and arg[1] or '.') .. '/'
local source = (arg and arg[2] or arg and arg[1] or '.') .. '/'
package.loaded['modules/module_utils'] = true
xi = { module = {}, msg = { channel = { SYSTEM_3 = 0 } }, commands = {} }
xi.module.registerCommand = function(name, command)
    xi.commands[name] = command
end
for _, name in ipairs({ 'job', 'merit', 'merit_category' }) do
    dofile(root .. 'scripts/enum/' .. name .. '.codegen.lua')
end

dofile(source .. 'modules/custom/late/merits_command.lua')
local count = 0
describe = function(_, body) body() end
it = function(_, body)
    body()
    count = count + 1
end
dofile(source .. 'scripts/tests/modules/player_merit_list.lua')
assert(count == 4)
local output = {}
local id, rank = xi.job.DNC, 0
local player =
{
    getMainJob = function() return id end,
    getMeritCount = function() return 8 end,
    getMeritUpgrade = function(_, merit)
        return { count = rank, max = 5, next = 2, group = rank }
    end,
    inMogHouse = function() return true end,
    raiseMerit = function(_, merit, down)
        assert(merit == xi.merit.STEP_ACCURACY and not down)
        rank = rank + 1
        return rank
    end,
    printToPlayer = function(_, text) output[#output + 1] = text end,
}
local function query(text)
    output = {}
    xi.commands.merits.onTrigger(player, text)
    return table.concat(output, '\n')
end

for job = 1, 22 do
    id = job
    local list = query('list')
    assert(list:find('Group 1:', 1, true) and list:find('Group 2:', 1, true), 'job ' .. id)
    assert(rank == 0)
end
id = xi.job.MON
assert(query('list'):find('No job merits', 1, true))
id = xi.job.DNC
assert(query(''):find('!merits list', 1, true))
assert(query('step accuracy'):find('0/5', 1, true))
assert(query('up step_accuracy'):find('raised 1 time', 1, true))
assert(rank == 1)
rank = 5
assert(not query('list'):find('next costs', 1, true))
print('Passed 4 focused tests, all 22 job catalogues, fallback, help, query, purchase and max rank')
