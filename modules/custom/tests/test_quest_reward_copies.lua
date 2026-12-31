-- Run with LuaJIT from the server root. The reward catalogue and UI are real.
-- No game, inventory, saves or database connections are needed.
package.loaded['modules/custom/lua/squad_bags'] = {}
local R = require('modules/custom/lua/squad_rewards')
local owned = {}
local world = 3
local player = { gil = 22500, completed = {} }
local mate = { id = 11, slot = 1, name = 'Vega', mjob = 2, jobs = { [2] = { level = 13 } } }

function player:hasCompletedQuest(log, quest)
    return self.completed[log] == quest
end

function player:getName()
    return 'Test'
end

function player:getGil()
    return self.gil
end

function player:delGil(cost)
    self.gil = self.gil - cost
    return true
end

function R.bags.worldOn()
    return world == 3
end

function R.bags.ready()
    return true
end

function R.bags.stock()
    return owned
end

function R.bags.used()
    return 0, 80
end

function R.bags.add(_, member, item, amount, reason)
    assert(member == mate.id and amount == 1 and reason == 'reward')
    owned[item] = (owned[item] or 0) + amount
    return true
end

local gi, cape = 12590, 13585
local function listed()
    return table.concat(R.uiLines(player, { mate }, 1), '\n')
end

assert(not R.buy(player, mate, gi) and not R.buy(player, mate, cape))
assert(player.gil == 22500 and not next(owned))
player.completed[2] = 15
assert(listed():find('12590.6500.0.1.32', 1, true))
assert(listed():find('12590~Overnight Delivery', 1, true))
assert(not listed():find('13585~', 1, true))
assert(R.buy(player, mate, gi))
assert(not R.buy(player, mate, gi) and owned[gi] == 1 and player.gil == 16000)
player.completed[0] = 74
assert(listed():find('13585~Distant Loyalties', 1, true))
assert(listed():find('13585.16000.0.0.32768', 1, true))
mate.mjob, mate.jobs[3] = 3, { level = 32 }
assert(listed():find('13585.16000.0.1.32768', 1, true))
world = 2
assert(not R.buy(player, mate, cape) and player.gil == 16000 and not owned[cape])
world = 3
assert(R.buy(player, mate, cape))
assert(not R.buy(player, mate, cape) and owned[cape] == 1 and player.gil == 0)
print('PASS Power Gi and White Cape eligibility, display, price, ownership and world-level checks')
