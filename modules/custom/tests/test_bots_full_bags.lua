-- (2026-12-30) bots with a full bag: they go to the market while a few places are still free (once in half an
-- hour), and a shop takes the full stacks of crystals the auction house has no listing for. The real bots_craft.lua.
--   luajit test_bots_full_bags.lua <server root>
local root = assert(arg[1], 'usage: test_bots_full_bags.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n') end
end
package.path = root .. '/?.lua;' .. package.path
print = function() end
local clock = 1000000
os.time = function() return clock end
local realOpen = io.open
io.open = function(p, m) -- (rates.json: the auction house simulator is on)
    if tostring(p):find('rates.json', 1, true) then
        return { read = function() return '{"ah_sim": true}' end, close = function() end }
    end
    return realOpen(p, m)
end
local none = setmetatable({}, { __index = function() return 0 end })
xi = setmetatable({ settings = { main = {}, map = {} }, inv = none, slot = none, zoneMisc = none, skill = none, itemType = none, bots = {},
    helm = { helmType = {}, dataTable = {} }, botsEconomy = false }, { __index = function() return none end })
local bags, vendor = {}, { [4096] = 15, [4097] = 30, [4098] = 15, [4099] = 15, [4100] = 30, [4101] = 15, [4102] = 80, [4103] = 80, [17000] = 50 }
BotInventory = function(id) return bags[id] end
GetReadOnlyItem = function(id) return { getBasePrice = function() return vendor[id] or 0 end, getFlag = function() return 0 end } end
local listed, up = {}, {}
BotAucCount = function(id) return up[id] or 0 end
BotAucSell = function(id, item, price, stack)
    listed[#listed + 1] = { item, stack }
    up[id] = (up[id] or 0) + 1
    for i, r in ipairs(bags[id]) do if r.id == item then table.remove(bags[id], i) break end end
    return true
end
BotAucBuy = function() return true end
BotAucListings = function() return {} end
BotCollectSales = function() return 0 end
BotTrade = function() end
BotSynth, BotHeal, BotStop, BotMoveTo, BotIsMoving, BotChat = function() end, function() end, function() end, function() end, function() return false end, function() end

package.loaded['modules/custom/lua/kit_paths'] = { kit = '' }
local C = require('modules/custom/lua/bots_craft')
local n = 0
-- a bag: { { item, quantity }, ... }; free: 80 less what is in it, or given
local function bot(rows, free)
    n = n + 1
    local b = { id = 16000000 + n, gil = 1000, vars = { ['[Bot]Style'] = 1, ['[Bot]Craft'] = 1, ['[Bot]Helm'] = 1, ['[Bot]Thrift'] = 1, ['[Bot]Goal'] = 1, ['[Bot]GoalN'] = 99 } }
    bags[b.id] = {}
    for i, r in ipairs(rows) do bags[b.id][i] = { id = r[1], qty = r[2], slot = i, stack = 12, ah = true } end
    local fixed = 80 - #rows
    function b:getID() return self.id end
    function b:getName() return 'Tansy' end
    function b:getGil() return self.gil end
    function b:addGil(x) self.gil = self.gil + x end
    function b:getMainLvl() return 20 end
    function b:getMainJob() return 1 end
    function b:getNation() return 0 end
    function b:getRank() return 1 end
    function b:getCharVar(k) return self.vars[k] or 0 end
    function b:setCharVar(k, v) self.vars[k] = v end
    function b:getCharSkillLevel() return 0 end
    function b:getSkillRank() return 0 end
    function b:getStorageItem() return nil end
    function b:getEquipID() return 0 end
    function b:getFreeSlotsCount() return free or (fixed + #rows - #bags[self.id]) end
    function b:delItemAt(id, qty, _, slot)
        for i, r in ipairs(bags[self.id]) do if r.slot == slot and r.id == id then table.remove(bags[self.id], i) return true end end
        return false
    end
    function b:setPos() end
    return b
end
local function crystals(k, extra)
    local t = {}
    for i = 1, k do t[i] = { 4096 + (i - 1) % 8, 12 } end
    for i = 1, extra or 0 do t[#t + 1] = { 30000 + i, 1 } end -- (nobody pays for these: they stay)
    return t
end
local function count(list, f) local x = 0 for _, r in ipairs(list) do x = x + (f(r) and 1 or 0) end return x end
local isC = function(r) return r.id >= 4096 and r.id <= 4103 end

-- 1. what goes where
do
    local b = bot(crystals(40, 40))
    local ah, shop = C.sellPlan(b)
    check(#ah == 6, 'a full bag of crystals: six of them for the auction house', #ah)
    check(#shop > 10 and count(shop, isC) == #shop, '... and the rest of the surplus for a shop', #shop)
    up[b.id] = 6
    ah, shop = C.sellPlan(b)
    check(#ah == 0 and #shop > 10, 'six listings up already: the shop takes them', #shop)
    check(C.hasSellables(b), '... so there is something to sell')
    C.CRYSTAL_ROOM = false
    check(not C.hasSellables(b), 'switched off: nothing to sell, as before')
    C.CRYSTAL_ROOM = 20
    local roomy = bot(crystals(40, 10))
    up[roomy.id] = 6
    check(#(select(2, C.sellPlan(roomy))) == 0, '30 places free: no crystals to a shop')
end

-- 2. its reserve stays, part stacks too
do
    local b = bot(crystals(8, 72))
    check(not C.hasSellables(b), 'one stack of each: kept')
    b = bot({ { 4099, 12 }, { 4099, 5 }, { 4099, 5 } }, 0)
    up[b.id] = 6
    local _, shop = C.sellPlan(b)
    check(count(shop, isC) == 0, 'part stacks: not to a shop', #shop)
end

-- 3. a whole visit empties a full bag, but not past the mark
do
    local b = bot(crystals(60, 20))
    listed = {}
    local gil = b.gil
    for _ = 1, 12 do C.sellNow(b, 1) end
    local left = count(bags[b.id], isC)
    check(#listed <= 6 and #listed > 0, 'never over six listings', #listed)
    check(b:getFreeSlotsCount() >= 8, 'a visit makes room', b:getFreeSlotsCount())
    check(left >= 8 and b.gil > gil, 'its reserve is still there, and the shop paid', left)
end

-- 3b. the shop gets the crystals worth least at auction; the dear ones wait for a listing
do
    local rows = {}
    for i = 1, 20 do rows[#rows + 1] = { 4096, 12 } end -- (fire: about 3000 a stack)
    for i = 1, 20 do rows[#rows + 1] = { 4099, 12 } end -- (earth: about 1000)
    for i = 1, 40 do rows[#rows + 1] = { 30000 + i, 1 } end
    local b = bot(rows)
    up[b.id] = 6
    for _ = 1, 3 do C.sellNow(b, 1) end
    local fire, earth = count(bags[b.id], function(r) return r.id == 4096 end), count(bags[b.id], function(r) return r.id == 4099 end)
    check(earth <= 12 and fire == 20, 'earth to the shop, fire kept', fire .. ' fire, ' .. earth .. ' earth')
end

-- 4. when it sells first
do
    local function first(free, sellable)
        local b = bot(sellable == false and crystals(8, 72) or crystals(40, 40), free)
        return C.sellsFirst(b), b
    end
    check(first(0) and first(2) and first(3) and first(8), '8 free places or fewer: it sells first')
    check(not first(9) and not first(40), '... not with more')
    check(not first(0, false), '... not with nothing to sell')
    local _, b = first(5)
    C.soldAt[b.id] = clock
    check(not C.sellsFirst(b), 'it just was there and still has only 5 places: its own things now')
    clock = clock + C.SELL_AGAIN
    check(C.sellsFirst(b), '... again after half an hour')
    local _, f = first(1)
    C.soldAt[f.id] = clock
    check(C.sellsFirst(f), '2 or fewer: every time, as before')
    local _, e = first(5, false)
    check(not C.sellsNow(e), 'nothing to sell: no such visit')
    check(not C.sellsNow(f) and C.sellsNow(b), 'the subjob rule gives way to a visit once in half an hour')
    C.BAG_LOW = false
    local _, o = first(5)
    check(not C.sellsFirst(o) and C.sellsFirst(f) and not C.sellsNow(b), 'switched off: 2 or fewer only')
    C.BAG_LOW = 8
end

-- 5. the choice itself, and the visit is noted
do
    local b = bot(crystals(40, 40), 6)
    check(C.choose(b) == 'market', '6 places free: the market')
    xi.crowds = { zoneSpots = function() return { { kind = 'ah', x = 0, y = 0, z = 0 } } end }
    function b:getZoneID() return 230 end
    local st = {}
    check(C.start(b, st, 'market') and st.task and C.soldAt[b.id] == clock, 'the visit is noted')
    local lost = bot(crystals(40, 40), 6)
    function lost:getZoneID() return 230 end
    local spots = xi.crowds
    xi.crowds = { zoneSpots = function() return {} end }
    check(C.start(lost, {}, 'market') == false and not C.sellsFirst(lost), 'no auction house to go to: it does not ask again at once')
    xi.crowds = spots
    local other = 0
    for _ = 1, 200 do other = other + (C.choose(b) ~= 'market' and 1 or 0) end
    check(other > 0, 'then it does other things too', other)
end

io.write(string.format('test_bots_full_bags: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
