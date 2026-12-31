-- From the server root, run luajit modules/custom/tests/test_quick_draw.lua .
local root = assert(arg[1])
package.path = root .. '/?.lua;' .. package.path
-- Never open a real editor store or attempt recovery in this fixture.
package.preload['modules/custom/lua/squad_rulesets_store'] = function() return {} end
xi = { job = { COR = 17 }, objType = { PC = 1 }, recast = { ABILITY = 2 } }
dofile(root .. '/scripts/enum/job_ability.codegen.lua')
dofile(root .. '/scripts/globals/gambits.lua')
local A = require('modules/custom/lua/squad_ability_rules')
local G = require('modules/custom/lua/gambits_squad')
local L = require('modules/custom/lua/sq_logic')
local failed, passed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. label)
    end
end

local cor = {
    getID = function() return 1 end,
    getMainJob = function() return 17 end,
    getMainLvl = function() return 40 end,
    getSubJob = function() return 0 end,
    getSubLvl = function() return 0 end,
    getMaster = function() return nil end,
    hasRecast = function() return false end,
    isAlive = function() return true end,
}
check(not G.abilityLoaded(124), 'the editor also hides the menu without GetAbility')
GetAbility = function(id) return { getRecastID = function() return id end } end
local sent = {}
SquadTryAbilityRaw = function(_, _, id) sent[#sent + 1] = id return 'cast' end
SquadUseAbilityRaw = SquadTryAbilityRaw
check(L.tryAbility({}, cor, 124) == 'unknown' and L.useAbility({}, cor, 124) == 'unknown' and #sent == 0, 'classic and retry')
check(not A.allowGambit(cor, 124), 'a bot profile cannot install the menu without a master')
local offer = table.concat(G.mateAbilities({}, 17, 40, 0, 0), ',')
check(not offer:find('QUICK_DRAW:', 1, true), 'member editor hides the menu')
local lines = {}
G.reply = function(_, _, kind, _, category, data)
    if kind == 'cat' and category == 'j' then
        lines[#lines + 1] = data
    end
end
G.handle({}, 'cat 1 COR')
local catalog = table.concat(lines, ',')
check(#catalog > 0 and not catalog:find('QUICK_DRAW:', 1, true), 'job editor hides the menu')

-- The legacy bot runner uses local functions. Execute its real action handler with fake packet delivery.
local file = assert(io.open(root .. '/modules/custom/lua/bots_party.lua', 'rb'))
local src = file:read('*a'):gsub('\r\n', '\n')
file:close()
local first = assert(src:find('local function doAction(', 1, true))
local last = select(2, src:find('\nend\n', first, true))
local run = assert(loadstring('local ai, now, abilityRecast, JA_WAIT, JA_RETRY, JA_RECAST = ...\n' ..
    src:sub(first, last) .. '\nreturn doAction'))({ r = { JA = 2 }, s = { SPECIFIC = 1 } },
        function() return 10 end, function() return 195 end, 2, 5, 60)
BotAbility = function(_, id) sent[#sent + 1] = id end
sent = {}
local state = {}
check(not run(cor, state, { 2, 1, 124 }, cor) and #sent == 0 and not state.partyWait, 'fallback skips the menu without a wait')
for name, id in pairs(xi.jobAbility) do
    if id >= 125 and id <= 132 then
        check(offer:find(name .. ':40', 1, true) and catalog:find(name .. ':40', 1, true), name .. ' is offered')
        check(L.tryAbility({}, cor, id) == 'cast' and sent[#sent] == id, name .. ' classic')
        check(run(cor, {}, { 2, 1, id }, {}) and sent[#sent] == id, name .. ' fallback')
    end
end
describe = function(_, fn) fn() end
it = function(label, fn)
    local ok, why = pcall(fn)
    check(ok, label .. ' ' .. tostring(why))
end
dofile(root .. '/scripts/tests/modules/squad_quick_draw.lua')
print(string.format('test_quick_draw: %d passed, %d failed', passed, failed))
assert(failed == 0)
