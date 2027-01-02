-- (2026-12-30) a bot bids for a piece it wants and does not see among the newest 520 listings, a little more each time, as a
-- player does (bots_live_market.lua L.bidUnseen). The real gear, keep and market parts on stand-ins.
--   luajit test_bots_bid.lua <server root>
USUAL = {}
local ROOT = assert(arg[1], 'usage: test_bots_bid.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l, d) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', l, d ~= nil and ('  -- ' .. tostring(d)) or '', '\n') end end
local clock = os.time()
os.time = function() return clock end
GetSystemTime = os.time
local zero = setmetatable({}, { __index = function() return 0 end })
xi = { item = { GIL = 65535 }, settings = { main = {}, map = {} }, bots = {}, itemType = { WEAPON = 16, ARMOR = 8 }, itemState = { FREE = 0, EQUIPPED = 1 }, zoneMisc = zero, itemFlag = { RARE = 0x8000, EXCLUSIVE = 0x4000, NO_SALE = 0x40 }, effect = zero,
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
local rare = false
bit = require('bit')
GetItemFlagsByID = function() return rare and 0x8000 or 0 end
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

local CAPE, BELT, BELT1 = 13583, 13194, 13240
USUAL = { [CAPE] = 500, [BELT] = 2900, [BELT1] = 9000 }
-- the whole auction house (what the server sells from); `listings` stays what the bots are shown
local stock, bids = {}, {}
BotAucBuy = function(_, item, price)
    bids[#bids + 1] = price
    local best
    for i, l in ipairs(stock) do if l.id == item and l.price <= price and (not best or l.price < stock[best].price) then best = i end end
    if not best or cur.gil < price then return false end
    table.remove(stock, best)
    cur.gil = cur.gil - price
    cur.items[#cur.items + 1] = item
    return true
end
local function bid(list, gil, most, keepClock)
    cur = bot(1, 20, gil or 60000)
    stock, bids = {}, {}
    for _, l in ipairs(list) do stock[#stock + 1] = { id = l[1], price = l[2] } end
    if not keepClock then clock = clock + 1000 end
    return L.bidUnseen(cur, CAPE, most or 1e9)
end

check(bid({ { CAPE, 450 } }) == 500 and #bids == 1, 'one under the usual price: the first bid gets it', bids[1])
check(bid({ { CAPE, 670 } }) == 720 and #bids == 3, 'one at 670: 500, 600, 720', table.concat(bids, ' '))
check(cur.gil == 60000 - 720, '... and pays the bid')
check(bid({ { CAPE, 800 }, { CAPE, 670 } }) == 720 and stock[1].price == 800, 'the cheapest one goes')
check(bid({}) == nil and #bids == 7 and bids[7] <= 1500, 'none there: 7 bids, 3 times the usual price at most', table.concat(bids, ' '))
bid({ { CAPE, 450 } }, nil, nil, true)
check(#bids == 0, '... nobody bids for it again at once', #bids)
clock = clock + 61
check(bid({ { CAPE, 450 } }, nil, nil, true) == 500, '... after a minute: yes')
check(bid({ { CAPE, 670 } }, nil, 650) == nil and bids[#bids] == 600, 'never over what it may spend')
check(bid({ { CAPE, 450 } }, nil, nil, true) == 500, 'one that would go higher begins at the usual price: a new cheap one is not overpaid', table.concat(bids, ' '))
-- a whole trip has an end: BID_MOST bids, whatever is not for sale
do
    local trip, made = { n = 0 }, 0
    for k = 1, 30 do
        clock = clock + 100
        cur, stock, bids = bot(1, 20, 60000), {}, {}
        L.bidUnseen(cur, CAPE, 1e9, trip)
        made = made + #bids
    end
    check(made == L.BID_MOST and trip.n == made, 'nothing for sale: 24 bids in one trip at most', made)
    check(bid({ { CAPE, 450 } }) == 500, '... the next trip bids again')
end
rare = true; cur = bot(1, 20, 60000); cur.items = { CAPE }; clock = clock + 100; bids = {}
check(L.bidUnseen(cur, CAPE, 1e9) == nil and #bids == 0, 'a Rare piece it has: no bid')
rare = false
check(bid({ { CAPE, 450 } }, nil, nil, true) == 500, '... and the others still bid for it')
xi.settings.main.AH_PRICE_RATE = 0.5; USUAL[CAPE] = 250
check(bid({ { CAPE, 240 } }) == 250, 'auction prices halved in the launcher: so are the bids', bids[1])
xi.settings.main.AH_PRICE_RATE = nil; USUAL[CAPE] = 500
check(bid({ { CAPE, 670 } }, 550) == nil and #bids == 1, 'no bid it cannot pay')
USUAL[CAPE] = nil
check(bid({ { CAPE, 450 } }) == nil and #bids == 0, 'no usual price known: no bid')
USUAL[CAPE] = 500
L.BID_STEP = false
check(bid({ { CAPE, 450 } }) == nil and #bids == 0, 'switched off')
L.BID_STEP = 1.2

-- the whole gear check, the waist only: the first choice of many jobs at 16 is the Warrior's Belt +1; the plain one is as good
-- nothing for sale at all, every slot of a new bot open: 24 bids a visit, and what they did not reach comes first on the next one
do
    setmetatable(USUAL, { __index = function(_, id) return id < 65000 and 300 + id % 700 or nil end })
    local real, most, cuts, round = BotAucBuy, 0, 0, nil
    BotAucBuy = function(_, _, price) bids[#bids + 1] = price return false end
    cur, listings, stock = bot(5, 20, 200000), {}, {}
    for visit = 1, 15 do
        clock, bids = clock + 3700, {}
        GR.check(cur, true)
        most = math.max(most, #bids)
        if L.bidLate[cur:getID()] then
            cuts = cuts + 1
        elseif cuts > 0 then
            round = round or visit
        end
    end

    check(most == L.BID_MOST and cuts > 0, 'a visit has its end', most)
    check(round ~= nil, 'and every slot had its turn after a few of them', round)
    local late = { [xi.slot.WAIST] = true }
    L.bidLate[cur:getID()] = late
    GR.plan(cur, 0)
    GR.plan(cur, 200000, { only = { [xi.slot.WAIST] = true } })
    check(L.bidLate[cur:getID()] == late, 'a look with nothing to spend, or at some slots only, is no trip')
    BotAucBuy = real
    setmetatable(USUAL, nil)
end

local plan = GR.plan
GR.plan = function(b, g, o) o = o or {} o.only = { [xi.slot.WAIST] = true } return plan(b, g, o) end
local all = {}
L.log = function(_, s) all[#all + 1] = s end
local function belts(on, seen)
    L.BID_STEP = on and 1.2 or false
    local n, gil, dear = 0, 0, 0
    for job = 1, 15 do
        cur = bot(job, 16, 30000)
        stock, listings = {}, {}
        for _ = 1, 4 do stock[#stock + 1] = { id = BELT, price = 3300 } stock[#stock + 1] = { id = BELT1, price = 9100 } end
        if seen then stock[#stock + 1] = { id = BELT1, price = seen }; listings[1] = { id = BELT1, price = seen, stack = false, seller = 5 } end
        for _ = 1, 3 do clock = clock + 3700 GR.check(cur, true) end
        for _, i in ipairs(cur.items) do n = n + (i == BELT and 1 or 0) dear = dear + (i == BELT1 and 1 or 0) end
        gil = math.max(gil, 30000 - cur.gil)
    end
    return n, gil, dear
end
local _, _, wanted = belts(false, 9100)
check(wanted >= 5, 'switched off, the +1 seen: bought as before', wanted)
local n, gil, dear = belts(false)
check(n == 0 and dear == 0, 'the fault: belts for sale that nobody sees, none bought', n + dear)
n, gil, dear = belts(true)
check(n >= wanted - 1 and n <= 15 and dear == 0, 'with bids: the plain belt, one each, not the +1', n .. ' and ' .. dear)
check(gil <= 3480 * 1.5, '... for the bid that got it: 2900, then 3480', gil)
local ok = false
for _, s in ipairs(all) do ok = ok or s:find('bought item 13194 from the AH for 3480 gil .* by a bid') ~= nil end
check(ok, '... and it says so')
n, gil, dear = belts(true, 9100)
check(n >= wanted - 1 and dear <= 1, 'the +1 in sight: still the plain one (one job is better off with the +1)', n .. ' and ' .. dear)
do
    cur = bot(1, 16, 30000)
    local list = L.bidList(cur, xi.slot.WAIST, BELT1)
    check(#list == 2 and list[1].id == BELT and list[2].id == BELT1, 'the list: the plain belt, then the +1', #list)
    check(#L.bidList(cur, xi.slot.MAIN, BELT1) == 1, 'a weapon: the pick only')
    USUAL[BELT1] = nil
    check(#L.bidList(cur, xi.slot.WAIST, BELT1) == 1, 'no price for the pick: the pick only (and no bid)')
    USUAL[BELT1] = 9000
end

io.write(string.format('test_bots_bid: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
