-- (2026-12-31) who puts a bot party's adds to sleep: bots_sleep.lua while it hunts, the Gambit Library's own rows on a battlefield
-- run, where bots_sleep.lua is not asked. The real bots_gambit_library.lua.
--   luajit test_bots_add_sleep.lua <server root>
local root = assert(arg[1], 'usage: test_bots_add_sleep.lua <server root>')
package.path = root .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end
end

local states = {}
xi = { bots = { state = function(id) return states[id] end } }
local L = dofile(root .. '/modules/custom/lua/bots_gambit_library.lua')
local mage = { getID = function() return 16000001 end }
local sleep, dia = { target = 'ENEMY_ADD', action = { 'family', 'SLEEP' } }, { target = 'ENEMY_ADD', action = { 'spell', 'DIA' } }

check(L.sleepsAdd(sleep, mage), 'no state known: the row is left to bots_sleep.lua')
states[16000001] = { hunt = {} }
check(L.sleepsAdd(sleep, mage), 'out hunting: the same')
check(not L.sleepsAdd(dia, mage), 'another spell on an add stays')
states[16000001] = { bf = { phase = 'gather' } }
check(not L.sleepsAdd(sleep, mage), 'on a battlefield run: the row stays')
states[16000001] = {}
check(L.sleepsAdd(sleep, mage), 'the run is over: left to bots_sleep.lua again')
xi.bots.state = nil
check(L.sleepsAdd(sleep, mage) and L.sleepsAdd(sleep), 'without that function: as when hunting')

io.write(string.format('test_bots_add_sleep: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
