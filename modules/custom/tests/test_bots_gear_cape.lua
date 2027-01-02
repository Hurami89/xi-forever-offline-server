-- (2026-12-28) a bot wearing a costume cape with no stats buys a cheap real cape (bots_gear.lua GR.plan).
--   luajit test_bots_gear_cape.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_gear_cape.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l, d) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, d ~= nil and ('  -- ' .. tostring(d)) or '', '\n') end end

local GR = dofile(ROOT .. '/modules/custom/lua/bots_gear.lua')
local DATA = require('modules/custom/lua/bots_gear_data')
local INDEX = require('modules/custom/lua/bots_gear_index')
local GHOST, CAPE, BLM = 16257, 13583, 4

local function newBot(job, lvl, back, bag)
    local b = { bag = bag or {} }
    function b:getID() return 16000239 end
    function b:getMainJob() return job end
    function b:getMainLvl() return lvl end
    function b:getEquipID(s) return s == 15 and back or 0 end
    function b:hasItem(id) return id == back or self.bag[id] == true end
    function b:getLocalVar() return 0 end
    return b
end

local function backOf(bot, budget)
    for _, p in ipairs(GR.plan(bot, budget, { only = { [15] = true } })) do
        if p.slot == 15 then return p end
    end
end

local p = backOf(newBot(BLM, 27, GHOST), 4692)
check(p and p.buy and p.price <= 4692, 'a BLM 27 in a Ghost Cape buys a real cape it can afford', p and p.id)
p = backOf(newBot(BLM, 27, GHOST), 600)
check(p and p.buy and p.id == CAPE, 'with little gil, the plain Cape', p and p.id)
check(backOf(newBot(BLM, 27, GHOST), 100) == nil, 'with no gil for one, nothing')
check(backOf(newBot(BLM, 5, GHOST), 4692) == nil, 'no cape above its level')
check(backOf(newBot(BLM, 27, CAPE), 4692) == nil, 'a real cape still needs a clear step up')
p = backOf(newBot(BLM, 27, GHOST, { [CAPE] = true }), 4692)
check(p and not p.buy and p.id == CAPE, 'it wears the real cape it owns before buying', p and p.id)
p = backOf(newBot(BLM, 27, 0), 4692)
check(p and p.buy and p.price <= 4692, 'an empty back: a cape it can afford', p and p.id)
p = backOf(newBot(BLM, 27, 0), 600)
check(p and p.buy and p.id == CAPE, '... with little gil, the plain Cape', p and p.id)
check(backOf(newBot(BLM, 27, 0), 100) == nil, '... with no gil for one, nothing')
check(backOf(newBot(BLM, 5, 0), 4692) == nil, '... none above its level')
p = backOf(newBot(BLM, 27, 0, { [CAPE] = true }), 4692)
check(p and not p.buy and p.id == CAPE, '... one it owns goes on first', p and p.id)

local bad, none = 0, 0
for job, name in ipairs({ 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN' }) do
    for lvl = 1, 75 do
        local q = DATA[name] and backOf(newBot(job, lvl, GHOST), 5000)
        local o = DATA[name] and backOf(newBot(job, lvl, 0), 5000)
        if (q and q.id) ~= (o and o.id) then none = none + 1 end
        local e = q and INDEX[q.id]
        if q and (not e or e[1] > lvl or not e[6][job] or e[6][job] <= INDEX[GHOST][6][job]) then
            bad = bad + 1
        end
    end
end
check(none == 0, 'every job and level: an empty back buys what a Ghost Cape does', none)
check(bad == 0, 'every job and level: what it buys is wearable and better than the Ghost Cape', bad)
io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then error('failed') end
