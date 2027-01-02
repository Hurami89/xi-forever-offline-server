-- (2026-12-29) a bot does not pay far over what the piece it wanted costs for one no better, nor a shop's price far over
-- what a piece sells for (bots_live_market.lua L.fairPrice). The real gear, keep and market parts on stand-ins.
--   luajit test_bots_fair_price.lua <server root>
USUAL = {}
local ROOT = assert(arg[1], 'usage: test_bots_fair_price.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l, d) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', l, d ~= nil and ('  -- ' .. tostring(d)) or '', '\n') end end
local clock = os.time()
os.time = function() return clock end
GetSystemTime = os.time
local zero = setmetatable({}, { __index = function() return 0 end })
xi = { settings = { main = {}, map = {} }, bots = {}, itemType = { WEAPON = 16, ARMOR = 8 }, itemState = { FREE = 0, EQUIPPED = 1 }, zoneMisc = zero, itemFlag = zero, effect = zero,
    slot = { MAIN = 0, SUB = 1, RANGED = 2, AMMO = 3, HEAD = 4, BODY = 5, HANDS = 6, LEGS = 7, FEET = 8, NECK = 9, WAIST = 10, EAR1 = 11, EAR2 = 12, RING1 = 13, RING2 = 14, BACK = 15 },
    inv = { INVENTORY = 0, MOGSAFE = 1, MOG_CASE = 7, WARDROBE = 8, WARDROBE_2 = 10, WARDROBE_3 = 11, WARDROBE_4 = 12, WARDROBE_5 = 13, WARDROBE_6 = 14, WARDROBE_7 = 15 } }
print = function() end
package.loaded['modules/custom/lua/bots_growth'] = { pace = function() return 'off' end }
package.loaded['modules/custom/lua/bots_craft'] = { priceOf = function(id) return USUAL and USUAL[id] end }
local GR = require('modules/custom/lua/bots_gear')
local L = require('modules/custom/lua/bots_live')
require('modules/custom/lua/bots_live_keep')
L.fav = nil
require('modules/custom/lua/bots_live_market')
L.log = function() end
GetReadOnlyItem = function() return { getBasePrice = function() return 10 end, isType = function(_, t) return t == 8 end, getSkillType = function() return 0 end,
    isTwoHanded = function() return false end, isHandToHand = function() return false end, getReqLvl = function() return 1 end } end
local TANK, CAPE, MANTLE = 13684, 13583, 13594

local listings, cur = {}, nil
BotAucListings = function() return listings end
BotAucBuy = function(_, item, price)
    for i, l in ipairs(listings) do
        if l.id == item and l.price <= price then
            table.remove(listings, i)
            cur.gil = cur.gil - l.price
            cur.items[#cur.items + 1] = item
            return true
        end
    end
    return false
end
local nextId = 0
local function bot(job, lvl, gil)
    nextId = nextId + 1
    local b = { gil = gil, items = {}, back = 0, id = 16000000 + nextId }
    local m = { getID = function() return b.id end, getName = function() return 'B' end, getMainJob = function() return job end, getSubJob = function() return 0 end,
        getMainLvl = function() return lvl end, getJobLevel = function(_, j) return j == job and lvl or 0 end, getGil = function() return b.gil end,
        delGil = function(_, n) b.gil = b.gil - n end, addItem = function(_, i) b.items[#b.items + 1] = i return true end, getFreeSlotsCount = function() return 20 end,
        canUseMisc = function() return true end, canEquipItem = function() return true end, getEquipID = function(_, s) return s == 15 and b.back or s == 0 and 999999 or 0 end,
        equipItem = function(_, i, _, s) if s == 15 then b.back = i end end, unequipItem = function() end, getCharVar = function() return 0 end, setCharVar = function() end,
        getLocalVar = function() return 0 end, isPC = function() return true end, hasSpell = function() return true end }
    m.hasItem = function(_, i, c)
        for _, x in ipairs((not c or c == 0) and b.items or {}) do if x == i then return true end end
        return false
    end
    local function rows()
        local r = {}
        for n, i in ipairs(b.items) do
            r[n] = { getID = function() return i end, getSlotID = function() return n end, getLocationID = function() return 0 end, getQuantity = function() return 1 end,
                state = function() return i == b.back and 1 or 0 end, isType = function(_, t) return t == 8 end, getReqLvl = function() return 1 end }
        end
        return r
    end
    m.getItems = function(_, c) return (c or 0) == 0 and rows() or {} end
    m.findItems = function(_, i) local r = {} for _, x in ipairs(rows()) do if x:getID() == i then r[#r + 1] = x end end return r end
    return setmetatable(b, { __index = function(_, k) return m[k] end })
end

local BELT, BELT1, LIZARD, OPAL, REFLEX, MASK = 13194, 13240, 13193, 13443, 13521, 12424
USUAL = { [BELT] = 2900, [BELT1] = 9000, [LIZARD] = 2700, [OPAL] = 700, [REFLEX] = 5000, [MASK] = 900 }
local W, R = xi.slot.WAIST, xi.slot.RING1
local function alt(list, slot, pick, owned, lvl)
    cur = bot(1, lvl or 20, 60000)
    cur.items = owned or {}
    clock = clock + 10
    listings = {}
    for _, l in ipairs(list) do listings[#listings + 1] = { id = l[1], price = l[2], stack = false, seller = 5 } end
    -- (the shops sell nothing here)
    local a = L.marketAlternative(cur, slot, 60000, true, {}, false, { id = pick, cap = 1e9 })
    return a and a.id, a and a.price
end
local shops = package.loaded['modules/custom/lua/bots_npc_prices'] or require('modules/custom/lua/bots_npc_prices')
local kept = {}
for id, p in pairs(shops) do kept[id] = p; shops[id] = nil end

L.FAIR_TIMES = false
check(alt({ { BELT1, 9300 } }, W, BELT) == BELT1, 'the fault: switched off, the +1 for 9300')
L.FAIR_TIMES = 1.5
check(alt({ { BELT1, 9300 } }, W, BELT) == nil, 'wanted a belt of 2900: no +1 for 9300')
check(alt({ { BELT1, 4000 } }, W, BELT) == BELT1, '... for 4000: yes')
check(alt({ { BELT1, 9300 }, { LIZARD, 2700 } }, W, BELT) == LIZARD, 'nothing on: the plain belt for 2700 instead of the dear one')
check(alt({ { LIZARD, 2700 } }, W, BELT, { 13192 }) == nil, '... with a belt already: not for so little better')
check(alt({ { REFLEX, 7100 } }, R, OPAL, { 13443, 13443 }) == nil, 'wanted a ring of 700: none for 7100')
check(alt({ { BELT1, 9300 } }, W, 999999) == BELT1, 'the pick has no score here: only its own price counts')
check(alt({ { BELT1, 28000 } }, W, 999999) == nil, '... far over its own price: no')
USUAL[BELT] = nil
check(alt({ { BELT1, 9300 } }, W, BELT) == BELT1, 'no usual price of the pick: only its own price counts')
USUAL[BELT] = 2900
check(L.fairPrice(xi.slot.MAIN, MASK, 90000, 1, BELT, 1, false), 'weapons: as before')
check(L.fairPrice(xi.slot.HEAD, MASK, 2700) and not L.fairPrice(xi.slot.HEAD, MASK, 2701), 'the pick from a shop: 3 times what it sells for')
check(L.fairPrice(xi.slot.LEGS, OPAL, 2000, 1, OPAL, 1, false, 15) and not L.fairPrice(xi.slot.LEGS, OPAL, 2000, 1, OPAL, 1, false, 16), 'up to level 15, 2000 gil are free')
xi.settings.main.AH_PRICE_RATE = 0.5; USUAL[MASK] = 450
check(L.fairPrice(xi.slot.HEAD, MASK, 2700), 'auction prices halved in the launcher: a shop is no dearer for that')
xi.settings.main.AH_PRICE_RATE = nil; USUAL[MASK] = 900
check(L.fairPrice(xi.slot.HEAD, MASK, 3000, nil, nil, nil, true) and not L.fairPrice(xi.slot.HEAD, MASK, 3001, nil, nil, nil, true), '... a bare head: up to 3000')
check(L.fairPrice(xi.slot.EAR1, 1, 1000, 0.1, BELT, 5, true) and L.fairPrice(xi.slot.EAR1, MASK, 1400, 0.1, BELT, 5, true, 5) == false, 'junk: 1000 gil at most')

-- the whole gear check: a shop's Iron Mask at 10,162
for id in pairs(shops) do shops[id] = nil end
shops[MASK] = 10162
local plan = GR.plan
GR.plan = function(b, g, o) o = o or {} o.only = { [xi.slot.HEAD] = true } return plan(b, g, o) end
local function visits(on)
    L.FAIR_TIMES = on and 1.5 or false
    local n = 0
    for _, lvl in ipairs({ 24, 25, 26 }) do
        cur = bot(1, lvl, 60000); listings = {}
        for _ = 1, 4 do clock = clock + 3700 GR.check(cur, true) end
        for _, i in ipairs(cur.items) do n = n + (i == MASK and 1 or 0) end
    end
    return n
end
check(visits(false) > 0, 'the fault: switched off, it buys the shop\'s Iron Mask', visits(false))
check(visits(true) == 0, 'not at eleven times its price', visits(true))
shops[MASK] = 1300
check(visits(true) > 0, '... at a fair price: yes')
for id, p in pairs(kept) do shops[id] = p end

io.write(string.format('test_bots_fair_price: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
