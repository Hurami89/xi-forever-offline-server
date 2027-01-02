-- (2026-12-29) no cheap cape for sale: a bot does not pay thousands for a Potion Tank instead (bots_live_market.lua
-- L.marketAlternative). The real bots_gear.lua, bots_live_keep.lua and bots_live_market.lua on stand-ins.
--   luajit test_bots_back_price.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_back_price.lua <server root>')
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
package.loaded['modules/custom/lua/bots_craft'] = { priceOf = function() return nil end }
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
local plan = GR.plan
GR.plan = function(b, g, o) o = o or {} o.only = { [15] = true } return plan(b, g, o) end

-- one bot, `visits` gear checks, these listings: what it bought and what it paid
local function shop(job, lvl, gil, list, visits)
    cur = bot(job, lvl, gil)
    listings = {}
    for _, l in ipairs(list) do for _ = 1, 5 do listings[#listings + 1] = { id = l[1], price = l[2], stack = false, seller = 5 } end end
    for _ = 1, visits or 6 do clock = clock + 3700 GR.check(cur, true) end
    return cur.items, gil - cur.gil, cur.back
end

local NPC = require('modules/custom/lua/bots_npc_prices')
local tanks, spent, capes, most, n = 0, 0, 0, 0, 0
for job = 1, 15 do
    for _, lvl in ipairs({ 8, 13, 17, 27, 45 }) do
        for _, gil in ipairs({ 4000, 15000, 45000, 450000 }) do
            n = n + 1
            local got, paid = shop(job, lvl, gil, { { TANK, 9500 } })
            for _, i in ipairs(got) do if i == TANK then tanks = tanks + 1 spent = spent + paid end end
            for _, junk in ipairs({ { 16224, 4500 }, { TANK, 3000 } }) do -- (nothing else for sale; 0.11 each)
                got = shop(job, lvl, gil, { junk })
                for _, i in ipairs(got) do if i == junk[1] then tanks = tanks + 1 end end
            end
            got, paid = shop(job, lvl, gil, { { TANK, 9500 }, { CAPE, 700 }, { MANTLE, 420 } })
            for _, i in ipairs(got) do
                if i == CAPE or i == MANTLE then capes = capes + 1 most = math.max(most, paid) end
                if i == TANK then tanks = tanks + 1 end
            end
        end
    end
end
check(tanks == 0, 'a Potion Tank is never bought in place of a cape', tanks .. ' of ' .. n * 4 .. ', ' .. spent .. ' gil')
check(capes >= n * 0.6, 'with cheap capes for sale most still buy one', capes .. ' of ' .. n)
check(most <= 10000, '... for a cape\'s price', most)

-- the rule itself
do
    cur = bot(1, 27, 40000)
    local score = {}
    for _, id in ipairs({ TANK, CAPE, MANTLE }) do for _, e in ipairs(L.entriesFor('WAR', id)) do score[id] = e.score end end
    local real = L.entriesFor
    local fake = { [900006] = 10, [900001] = 0.7, [900002] = 0.4, [900003] = 1.4, [900004] = 1.4, [900005] = 0.7 } -- (the pick is worth 1)
    L.entriesFor = function(j, id) return id == 900000 and { { slot = 15, score = 1, level = 1 } } or fake[id] and { { slot = 15, score = fake[id], level = 1 } } or {} end
    local up = L.upgradeFor
    L.upgradeFor = function() return { rel = 1 } end
    local function alt(id, price, slot, pick)
        listings = { { id = id, price = price, stack = false, seller = 5 } }
        local a = L.marketAlternative(cur, slot or 15, 30000, true, {}, false, pick or { id = 900000, cap = 1000 })
        return a and a.id
    end
    check(alt(900001, 900) == 900001, 'nearly as good, at its price: yes')
    check(alt(900005, 1100) == nil, '... dearer than that: no')
    check(alt(900002, 390) == 900002, '0.4 times as good, at 0.4 times the price: yes')
    check(alt(900002, 500) == nil, '... not more')
    check(alt(900002, 1500, 15, { id = 900000, cap = 96000 }) == nil and alt(900002, 900, 15, { id = 900000, cap = 96000 }) == 900002, '... junk for 1000 gil at most, however dear the pick')
    check(alt(900001, 3000, 15, { id = 900006, cap = 96000 }) == 900001, 'a real cape at a middling price, the pick very dear: yes')
    check(alt(900003, 1300) == 900003, '1.4 times as good, up to 1.4 times the price: yes')
    check(alt(900004, 1500) == nil, '... not more')
    L.entriesFor = function(_, id) return id == 900000 and { { slot = 0, score = 1, level = 1 } } or fake[id] and { { slot = 0, score = fake[id], level = 1 } } or {} end
    check(alt(900002, 9000, 0) == 900002, 'another slot (no weapon on): whatever helps, as before')
    L.entriesFor, L.upgradeFor = real, up
end
io.write(string.format('test_bots_back_price: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
