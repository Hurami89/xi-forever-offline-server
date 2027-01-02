-----------------------------------
-- Bot players: real gear market under Live (handoff L4) and no conjured starting gil (handoff L5, part).
-- Loads after bots_live.lua (modules/init.txt). Modes: bots_live.lua L.FEATURES.market,
-- .startgil ('off' / 'watch' / 'on'). Both act only under Live (growth off).
--
-- L4: bots_gear.lua buys gear by taking the gil and adding the item (carryOut: delGil + addItem): no listing is used and
--   nothing is ever short. Under Live each piece GR.plan wants to buy is instead:
--     1. bought from the cheapest real auction house listing it can afford (BotAucBuy: the client's bid packet; the
--        server takes the cheapest listing at or below the bid, so the bid is that listing's price), else
--     2. bought from an NPC at its shop price if an NPC sells it (bots_npc_prices.lua; upstream's own carryOut buys it,
--        making room first), else
--     3. not bought: it keeps what it wears.
--   Within upstream's budget for the trip, cheaper pieces first. An auction purchase needs a free bag slot.
--   With the AH simulator on, listings refill every minute, so bots find most things; with it off, only what players,
--   bots and NPCs really supply. The plan entry is then marked bought, so carryOut only wears it.
-- L5 (start gil): a new bot gets 1500-6000 gil "from home" on its first day (bots_craft.lua C.personality). Under Live
--   that gil is taken back: it earns its gil.
-- Logs: grep "[bots-live] market" / "[bots-live] startgil".
-----------------------------------
local L = require('modules/custom/lua/bots_live')
local ECO = require('modules/custom/lua/bots_economy') -- (2026-12-23) the launcher's bot market settings
if L.marketInstalled then
    return
end

L.marketInstalled = true
L.FEATURES.market = L.FEATURES.market or 'on'
L.FEATURES.startgil = L.FEATURES.startgil or 'on'

local KEEP_GIL = 500 -- (bots_gear.lua keeps this much)
-- (2026-12-02) what it keeps back: its job's needs (L.reserveFor, below) while market is on, else upstream's 500
local function keepGil(bot)
    if L.mode('market') == 'on' and type(L.reserveFor) == 'function' then
        local ok, gil = pcall(L.reserveFor, bot)
        if ok and gil then
            return gil
        end
    end

    return KEEP_GIL
end
local PRICE_CAP = 3  -- a listing is bought at up to 3x the gear table's price
-- (2026-12-23, Redacted) with growth realistic or fast (not Live) the same trip looks at real listings first too, while
-- "Bots shop at the auction house" is on. Their gil comes more easily there, so a listing is only bought near its usual
-- price (times the launcher's "What bots will pay"), and what is not for sale comes from elsewhere as before, unless
-- "Bots buy only what is for sale" is on. Shopping done while you were away (GR.catchUp) stays as it was.
local PRICE_CAP_EASY = 1.25

-- the auction house answers here: an Auction House zone, or map.AH_ANYWHERE (off by default: the era).
-- 0x04e_auc.cpp validates the zone flag, so a bid elsewhere just fails (review 2026-12-01)
local function auctionHere(bot)
    local anywhere = xi.settings and xi.settings.map and tonumber(xi.settings.map.AH_ANYWHERE) == 1
    if anywhere then
        return true
    end

    local ok, yes = pcall(function()
        return bot:canUseMisc(xi.zoneMisc.AUCTION_HOUSE)
    end)

    return ok and yes or false
end

local function npcPrice(id)
    local ok, prices = pcall(require, 'modules/custom/lua/bots_npc_prices')
    return ok and type(prices) == 'table' and prices[id] or nil
end

-- the cheapest single listing of this item it may buy (not its own), or nil
local function cheapestListing(bot, itemId, maxPrice)
    if type(BotAucListings) ~= 'function' then
        return nil
    end

    local best
    for _, l in ipairs(BotAucListings(bot:getID(), 500) or {}) do
        if
            l.id == itemId and
            not l.stack and
            l.price <= maxPrice and
            (not best or l.price < best.price)
        then
            best = l
        end
    end

    return best
end

-- a single listing at about its usual price (the market data's, else the item's base value as the simulator prices it),
-- and never above an NPC shop's
local function nearUsual(listing)
    local usual
    local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
    if okC and type(C) == 'table' and type(C.priceOf) == 'function' then
        local ok, price = pcall(C.priceOf, listing.id)
        usual = ok and tonumber(price) or nil
    end

    if not usual then
        local ok, base = pcall(function()
            return GetReadOnlyItem(listing.id):getBasePrice()
        end)
        usual = ok and tonumber(base) and tonumber(base) * 4 or 0
    end

    local npc = npcPrice(listing.id)
    return listing.price <= usual * PRICE_CAP_EASY * ECO.payRate() and (not npc or listing.price <= npc)
end

-- (2026-12-29, five sessions of buying: a bot that wanted a Warrior's Belt, 1800 to 2900 gil, and saw none for sale took
-- the +1 for 9300, no better by the gear index; an Opal Ring at 800 became a Reflex Ring at 7100; a shop's Iron Mask cost 10,162
-- where one sells for 900: some 3.5 million gil in 2800 such purchases) what a piece in place of the pick may cost: FAIR_TIMES
-- the pick's usual price (the market data the bots sell by), by how good it is next to the pick, and FAIR_OWN times its own
-- usual price (PRICE_CAP, as for a listing: that data is well under what some pieces really go for). The pick itself from a shop:
-- by its own price. Small sums are free: FAIR_SMALL gil, up to FAIR_LOW_LV FAIR_LOW (starter gear comes from the shops), FAIR_EMPTY
-- while the bot has nothing at all for that slot (junk, a score under ALT_JUNK: FAIR_SMALL). Armour and accessories; a weapon, a shield
-- and ammunition as before, the back by its own rule below. No usual price known: as before. L.FAIR_TIMES = false: off.
if L.FAIR_TIMES == nil then
    L.FAIR_TIMES = 1.5
end
L.FAIR_SMALL, L.FAIR_EMPTY, L.FAIR_OWN = L.FAIR_SMALL or 1000, L.FAIR_EMPTY or 3000, L.FAIR_OWN or PRICE_CAP
L.FAIR_LOW, L.FAIR_LOW_LV = L.FAIR_LOW or 2000, L.FAIR_LOW_LV or 15
local FAIR_SLOTS = {}
for _, name in ipairs({ 'HEAD', 'BODY', 'HANDS', 'LEGS', 'FEET', 'NECK', 'WAIST', 'EAR1', 'EAR2', 'RING1', 'RING2' }) do
    FAIR_SLOTS[xi.slot[name] or name] = true
end

local function usualPrice(id)
    local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
    if okC and type(C) == 'table' and type(C.priceOf) == 'function' then
        local ok, price = pcall(C.priceOf, id)
        price = ok and tonumber(price) or 0
        -- (the launcher's "Auction house prices" under 1 lowers this, not a shop's price: the full one counts)
        local rate = tonumber(xi.settings and xi.settings.main and xi.settings.main.AH_PRICE_RATE) or 1
        return price > 0 and price / math.max(0.1, math.min(1, rate)) or nil
    end
end

-- is `price` fair for item `id` in `slot`? score, wanted: how good it is and the pick would be (nil: it is the pick), pickId: the
-- pick; bare: the bot has nothing for that slot; lvl: its level
function L.fairPrice(slot, id, price, score, pickId, wanted, bare, lvl)
    if not L.FAIR_TIMES or not FAIR_SLOTS[slot] then
        return true
    end

    local small = L.FAIR_SMALL
    if (score or 1) >= L.ALT_JUNK then
        small = bare and L.FAIR_EMPTY or (lvl or 99) <= L.FAIR_LOW_LV and L.FAIR_LOW or small
    end

    if price <= small then
        return true
    end

    local pay = math.max(1, ECO.payRate())
    local own = usualPrice(id)
    if own and price > own * L.FAIR_OWN * pay then
        return false
    end

    local pick = pickId and wanted and wanted > 0 and score and usualPrice(pickId)
    return not pick or price <= pick * L.FAIR_TIMES * pay * score / wanted
end

-- (2026-12-30: BotAucListings shows the newest 520 listings of about 19,500, and one restock put 13,000 up in a minute: four
-- capes at 670 to 804 gil stood there while bots with thousands skipped them as "no listing", 93 times in an hour) a player does
-- not see a listing's price either: it bids, a little more each time, and the server gives it the cheapest one at or under the
-- bid (auctionutils.cpp PurchasingItems; the bid is what it pays). So does a bot for the piece it wants and does not see, or
-- sees only dearer: from the usual price up by BID_STEP, BID_TRIES bids at most, never over `most`; BID_TRIP pieces a trip. A bid
-- that found nothing is remembered BID_KEEP s: nobody who would not go higher bids for that item meanwhile. Not for a Rare piece it
-- has (refused, and that says nothing about what is for sale). L.BID_STEP = false: off. What it paid, or nil.
if L.BID_STEP == nil then
    L.BID_STEP = 1.2
end
L.BID_TRIES, L.BID_KEEP, L.BID_TRIP = L.BID_TRIES or 7, L.BID_KEEP or 60, L.BID_TRIP or 2
L.BID_MOST = L.BID_MOST or 24 -- (2026-12-31) bids in one trip, won or not: with next to nothing for sale it made up to 148 in one turn
L.bidLate = {} -- [bot id] = { [slot] = true }: no bids were left for them on its last trip
local noBid = {} -- [itemId] = { price, at, all }: the highest bid that found nothing; all: no higher one is made
-- trip: { n = bids made on this trip }, or nil
function L.bidUnseen(bot, id, most, trip)
    local usual = L.BID_STEP and type(BotAucBuy) == 'function' and usualPrice(id)
    if not usual then
        return nil -- (no price history: no idea what to bid)
    end

    local okR, refused = pcall(function()
        return bot:hasItem(id) and bit.band(GetItemFlagsByID(id), xi.itemFlag.RARE) ~= 0
    end)
    if okR and refused then
        return nil
    end

    -- (usualPrice leaves the launcher's "Auction house prices" under 1 out, for the shops: here it counts)
    local rate = tonumber(xi.settings and xi.settings.main and xi.settings.main.AH_PRICE_RATE) or 1
    local t, price = os.time(), math.ceil(usual * math.max(0.1, math.min(1, rate)))
    most = math.min(most, bot:getGil())
    local seen = noBid[id]
    if seen and t - seen.at < L.BID_KEEP and (seen.all or most < seen.price * L.BID_STEP) then
        return nil
    end

    local last, tries = nil, 0
    while tries < L.BID_TRIES and price <= most and not (trip and trip.n >= L.BID_MOST) do
        tries = tries + 1
        if trip then
            trip.n = trip.n + 1
        end

        local before = bot:getGil()
        pcall(BotAucBuy, bot:getID(), id, price, false)
        if before - bot:getGil() >= price then
            return price
        end

        last, price = price, math.ceil(price * L.BID_STEP)
    end

    if last then
        noBid[id] = { price = last, at = t, all = tries >= L.BID_TRIES }
    end

    return nil
end

local PAIRED = { [xi.slot.EAR1] = xi.slot.EAR2, [xi.slot.EAR2] = xi.slot.EAR1, [xi.slot.RING1] = xi.slot.RING2, [xi.slot.RING2] = xi.slot.RING1 }

-- what to bid for: the pick, and before it what is as good by the gear index (BID_WORTH of its score) and usually costs less, the
-- cheapest first (the gear table's first choice for the waist at 15 is the Warrior's Belt +1 at 9000; the plain one, as good, 2900).
-- BID_FOR pieces at most. A weapon or shield: the pick only (another kind of weapon can score as high). Returns { { id, score } ... }
L.BID_WORTH, L.BID_FOR = L.BID_WORTH or 0.9, L.BID_FOR or 3
local pieces = {} -- ['job:slot'] = { { id, level, score } ... }: what the index has for it
local function piecesFor(job, slot)
    local key = job .. ':' .. slot
    if not pieces[key] then
        local list = {}
        for id in pairs(L.gearIndex) do
            for _, e in ipairs(L.entriesFor(job, id)) do
                if not e.dummy and (e.slot == slot or e.slot == PAIRED[slot]) then
                    list[#list + 1] = { id = id, level = e.level or 1, score = e.score }
                    break
                end
            end
        end

        pieces[key] = list
    end

    return pieces[key]
end

function L.bidList(bot, slot, pickId)
    local usual = usualPrice(pickId)
    local out = {}
    if usual and (FAIR_SLOTS[slot] or slot == xi.slot.BACK) and L.gearIndex and type(L.entriesFor) == 'function' and type(L.upgradeFor) == 'function' then
        local job, lvl = L.jobName(bot), bot:getMainLvl()
        local list, want = piecesFor(job, slot), nil
        for _, e in ipairs(list) do
            want = e.id == pickId and e.score or want
        end

        for _, e in ipairs(want and want > 0 and list or {}) do
            local price = e.id ~= pickId and e.level <= lvl and e.score >= want * L.BID_WORTH and usualPrice(e.id)
            if price and price < usual then
                out[#out + 1] = { id = e.id, score = e.score, price = price }
            end
        end

        table.sort(out, function(a, b)
            if a.price ~= b.price then
                return a.price < b.price
            end

            return a.id < b.id
        end)
        local good = {}
        for _, e in ipairs(out) do
            if #good >= L.BID_FOR - 1 then
                break
            end

            local okU, u = pcall(L.upgradeFor, bot, e.id, true)
            local okC, can = pcall(function()
                return bot:canEquipItem(e.id, true)
            end)
            if okU and u and (not okC or can) then
                good[#good + 1] = e
            end
        end

        out = good
    end

    out[#out + 1] = { id = pickId }
    return out
end

-- (2026-12-05) the best piece for an equipment slot that it can buy now when the gear table's pick is not for sale:
-- every item an NPC sells (at the shop price) and, with withAuction, every single listing here, that its main job can
-- wear at its level in that slot (the full gear index), is a true upgrade (L.upgradeFor) and the game lets it equip.
-- Each upgrade may take the same share of room as the table's pick (25% to 75% by how big a step it is).
-- Returns { id, price, how = 'NPC' | 'AH', listing, score, two } or nil.
-- (2026-12-29: no cheap cape listed, 6 bots in 19 minutes paid 9300 to 10600 gil for a Potion Tank, worth 0.11 where the cape
-- was worth 0.6 to 1.8) instead of = { id, cap }: the pick and the most it was to cost. For the back only: at least half as good
-- as the pick for no more than that (more only by as much as it is better); a weaker one only by as much cheaper. Other slots: L.fairPrice; weapons as before (a Monk
-- with no weapon takes what there is)
-- (a pick of 32,000 gil still let a costume worth 0.11 through at 4500) one with a score under ALT_JUNK (costumes, drink tanks:
-- 0.11; the capes they buy: 0.6 and more) for ALT_JUNK_GIL at most, what a plain cape sells for
L.ALT_WORTH, L.ALT_JUNK, L.ALT_JUNK_GIL = 0.5, 0.5, 1000
function L.marketAlternative(bot, slot, room, withAuction, taken, auctionOnly, insteadOf)
    if
        not (L.gearIndex and type(L.entriesFor) == 'function' and type(L.upgradeFor) == 'function') or
        slot == nil or
        room <= 0
    then
        return nil
    end

    local job, lvl = L.jobName(bot), bot:getMainLvl()
    local best
    local wanted -- what the pick is worth to it
    if insteadOf then
        for _, e in ipairs(L.entriesFor(job, insteadOf.id)) do
            if not e.dummy and (e.slot == slot or e.slot == PAIRED[slot]) then
                wanted = math.max(wanted or 0, e.score)
            end
        end
    end

    local function consider(id, price, how, listing)
        if taken[id] or price > room then
            return
        end

        local entry
        for _, e in ipairs(L.entriesFor(job, id)) do
            if
                not e.dummy and (e.slot == slot or e.slot == PAIRED[slot]) and (e.level or 1) <= lvl
            then
                entry = e
                break
            end
        end

        if
            not entry or (best and (entry.score < best.score or (entry.score == best.score and price >= best.price)))
        then
            return
        end

        if wanted and slot == xi.slot.BACK then
            local worth = entry.score / wanted
            local most = worth >= L.ALT_WORTH and insteadOf.cap * math.max(1, worth) or insteadOf.cap * worth
            if price > (entry.score < L.ALT_JUNK and math.min(most, L.ALT_JUNK_GIL) or most) then
                return
            end
        end

        if listing and auctionOnly and not nearUsual(listing) then
            return
        end

        local okU, u = pcall(L.upgradeFor, bot, id, true)
        if
            not okU or
            not u or
            price > math.floor(room * math.min(L.BUY_SHARE_MAX, L.BUY_SHARE_MIN + 0.5 * (u.rel or 0)))
        then
            return
        end

        if not auctionOnly and not L.fairPrice(slot, id, price, entry.score, insteadOf and insteadOf.id, wanted, u.bare, lvl) then
            return
        end

        local okC, can = pcall(function()
            return bot:canEquipItem(id, true)
        end)

        if okC and not can then
            return
        end

        local okT, two = pcall(function()
            local item = GetReadOnlyItem(id)
            -- (armor: the weapon checks log an error for anything but a weapon)
            return item:isType(xi.itemType.WEAPON) and (item:isTwoHanded() or item:isHandToHand())
        end)

        best = { id = id, price = price, how = how, listing = listing, score = entry.score, two = okT and two or false }
    end

    local okP, prices = pcall(require, 'modules/custom/lua/bots_npc_prices')
    for id, price in pairs(okP and type(prices) == 'table' and not auctionOnly and prices or {}) do
        consider(id, price, 'NPC', nil)
    end

    if withAuction and type(BotAucListings) == 'function' then
        for _, listing in ipairs(BotAucListings(bot:getID(), 500) or {}) do
            if not listing.stack then
                consider(listing.id, listing.price, 'AH', listing)
            end
        end
    end

    return best
end

local function owns(bot, id)
    local ok, has = pcall(function()
        return bot:hasItem(id)
    end)

    return ok and has
end

-- the launcher's "Auction house prices" rate (main.AH_PRICE_RATE, 0.1-10), read as bots_craft.lua reads it
local function priceRate()
    local r = tonumber(xi.settings and xi.settings.main and xi.settings.main.AH_PRICE_RATE) or 1
    return math.max(0.1, math.min(10, r))
end

-- ---- a weapon for a bot that has none (2026-12-02, the user) ---------------------------------------------------
-- A bot with nothing in its main hand fights bare-handed: its weapons were sold (B19, before the keep rule), it levels
-- a sub job its weapons don't fit, or its starting weapon is in no gear list (the gear check never picks it). After the
-- gear check: first it wears the best weapon it carries that its job can use now (bag or Wardrobes 1-7, the game's own
-- canEquipItem); with none, in town, it may spend its 500 gil reserve on one: the best its job can wear now that an NPC
-- sells, at the shop price, with its own gil. One purchase attempt per bot per hour.
pcall(require, 'modules/custom/lua/bots_gear_more') -- (2026-12-27) the optional jobs' lists and scores, laid over the tables
local okD, DATA = pcall(require, 'modules/custom/lua/bots_gear_data')
local WEAPON_GAP = 3600
local weaponTried = {} -- [botId] = os.time()

local function holds(bot, id)
    local ok, found = pcall(function()
        return bot:findItems(id)
    end)
    if ok and type(found) == 'table' then
        return #found > 0
    end

    local okH, has = pcall(function()
        return bot:hasItem(id)
    end)
    return okH and has
end

function L.weaponFor(bot)
    local okE, main = pcall(function()
        return bot:getEquipID(xi.slot.MAIN)
    end)
    if not okE or (tonumber(main) or 0) ~= 0 or not okD or type(DATA) ~= 'table' then
        return nil
    end

    local job, lvl = L.jobName(bot), bot:getMainLvl()
    -- { id, level, score }: what its job can wear in the main hand
    local list = {}
    -- (2026-12-03 soak log review: Samurai Lv1-4 with up to 10,000 gil bought nothing - upstream's lists hold no
    -- Samurai weapon under Lv10) with the full gear index: every weapon an NPC sells (bots consider all gear)
    local okP, prices = pcall(require, 'modules/custom/lua/bots_npc_prices')
    if L.gearIndex and type(L.entriesFor) == 'function' and okP and type(prices) == 'table' then
        for id in pairs(prices) do
            for _, e in ipairs(L.entriesFor(job, id)) do
                if e.slot == xi.slot.MAIN and not e.dummy then
                    list[#list + 1] = { id, e.level, e.score }
                    break
                end
            end
        end
    else
        list = DATA[job] and DATA[job][xi.slot.MAIN] or {}
    end

    local cands = {}
    for _, e in ipairs(list) do
        local id, need, score = e[1], e[2] or 1, e[3] or 0
        if need <= lvl then
            if holds(bot, id) then
                return nil, 'owns one' -- (a weapon it can wear is in its bags: the gear check equips it)
            end

            local price = npcPrice(id)
            if price and price <= bot:getGil() then
                cands[#cands + 1] = { id = id, price = price, score = score }
            end
        end
    end

    table.sort(cands, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end

        return a.price < b.price
    end)

    -- the game's own check last (job and level; the index may be off for an odd item)
    for _, c in ipairs(cands) do
        local okC, can = pcall(function()
            return bot:canEquipItem(c.id, true)
        end)
        if not okC or can then
            return c
        end
    end

    return nil, 'none an NPC sells within its gil'
end

local CARRY = { xi.inv.INVENTORY, xi.inv.WARDROBE, xi.inv.WARDROBE_2, xi.inv.WARDROBE_3, xi.inv.WARDROBE_4,
    xi.inv.WARDROBE_5, xi.inv.WARDROBE_6, xi.inv.WARDROBE_7 }

-- the best weapon it carries that its job can wear now, worn into the main hand; true when it is armed after
local function wearCarried(bot)
    local cands = {}
    -- (2026-12-02 storage review) and the Mog Case: the weapon comes to the bag first (bots_live_keep.lua L.fromCase)
    local scan = { unpack(CARRY) }
    if type(L.fromCase) == 'function' then
        scan[#scan + 1] = xi.inv.MOG_CASE
    end

    for _, c in ipairs(scan) do
        local ok, items = pcall(function()
            return bot:getItems(c)
        end)
        for _, it in ipairs((ok and items) or {}) do
            pcall(function()
                local id = it:getID()
                if
                    id and id > 0 and
                    it:state() == xi.itemState.FREE and
                    it:isType(xi.itemType.WEAPON) and
                    bot:canEquipItem(id, true)
                then
                    local okS, at = pcall(function()
                        return it:getSlotID()
                    end)
                    cands[#cands + 1] = { id = id, c = c, slot = okS and at or nil, lvl = tonumber(GetReadOnlyItem(id):getReqLvl()) or 0 }
                end
            end)
        end
    end

    table.sort(cands, function(a, b)
        return a.lvl > b.lvl
    end)

    for _, w in ipairs(cands) do
        pcall(function()
            if w.c == xi.inv.MOG_CASE then
                if not L.fromCase(bot, w.slot) then
                    return
                end

                w.c = xi.inv.INVENTORY
            end

            bot:equipItem(w.id, w.c, xi.slot.MAIN)
        end)
        local okE, main = pcall(function()
            return bot:getEquipID(xi.slot.MAIN)
        end)
        if okE and (tonumber(main) or 0) ~= 0 then
            L.log('market', string.format('%s had no weapon in hand: wears weapon %d it carries', bot:getName(), w.id))
            return true
        end
    end

    return false
end

local function buyWeapon(bot)
    if L.mode('market') == 'off' then
        return
    end

    -- any setting: a weapon it carries goes into an empty main hand (the purchase below is Live only)
    local okE, main = pcall(function()
        return bot:getEquipID(xi.slot.MAIN)
    end)
    if not okE or (tonumber(main) or 0) ~= 0 then
        return
    end

    -- (the full dressing step ran already, after the gear check; without the gear index: only a weapon it carries)
    if not (type(L.dress) == 'function' and L.gearIndex and L.mode('keep') == 'on') and L.mode('market') == 'on' and wearCarried(bot) then
        return
    end

    if not L.live() then
        return
    end

    local INV = xi.botsInventory
    local town = type(INV) == 'table' and type(INV.inTown) == 'function' and INV.inTown(bot)
    if not town or (weaponTried[bot:getID()] or 0) + WEAPON_GAP > os.time() then
        return
    end

    local w, why = L.weaponFor(bot)
    if not w and why ~= 'none an NPC sells within its gil' then
        return
    end

    if not w then
        weaponTried[bot:getID()] = os.time()
        L.log('market', string.format('%s has no weapon and finds none to buy (%s, %d gil)', bot:getName(), why, bot:getGil()))
        return
    end

    if not L.enforce('market') then
        L.log('market', string.format('%s WOULD buy weapon %d from an NPC for %d gil (it has none; reserve used)', bot:getName(), w.id, w.price))
        return
    end

    if bot:getFreeSlotsCount() < 1 then
        -- (2026-12-02 test) not an attempt: it tries again at its next gear check, once its bag has room
        L.log('market', string.format('%s has no weapon, but no bag room to buy weapon %d', bot:getName(), w.id))
        return
    end

    weaponTried[bot:getID()] = os.time()

    local gilBefore = bot:getGil()
    local okA, added = pcall(function()
        return bot:addItem(w.id, 1)
    end)
    if not okA or added == false then
        return
    end

    bot:delGil(w.price)
    pcall(function()
        bot:equipItem(w.id, 0, xi.slot.MAIN)
    end)
    local okW, nowMain = pcall(function()
        return bot:getEquipID(xi.slot.MAIN)
    end)
    local wearing = okW and nowMain == w.id
    L.log('market', string.format('%s bought weapon %d from an NPC for %d gil (it had none; gil %d -> %d)%s', bot:getName(), w.id, w.price, gilBefore, bot:getGil(),
        wearing and '' or '; not worn yet: the next gear check puts it on'))
end

-- ---- the gil it keeps back (2026-12-02, the user: "what do bots need the extra money for? ... they should use their
-- money on the best gear they can get") -------------------------------------------------------------------------
-- Bots travel for free; upstream keeps a flat 500 gil from gear (bots_gear.lua) for everything else it buys. Here it
-- keeps only what its job needs next: a ninja its tools, a caster (with the launcher's "Spells from scrolls" on) the
-- price of the cheapest scroll it is missing up to 5 levels ahead, a crafter or merchant money for materials; the rest
-- goes to gear (no 45% cap a trip). Needs bots_gear.lua's GR.reserve / GR.spendShare (in the diff).
local NIN = 13
local SCROLL_ITEM = 4608
local reserveCache = {} -- [botId] = { at, key, gil }
function L.reserveFor(bot)
    local main, lvl = bot:getMainJob(), bot:getMainLvl()
    local okS, sub = pcall(function()
        return bot:getSubJob()
    end)
    local key = string.format('%d:%d:%d', main, lvl, okS and sub or 0)
    local c = reserveCache[bot:getID()]
    if c and c.key == key and os.time() - c.at < 600 then
        return c.gil
    end

    local need = 0
    if main == NIN or (okS and sub == NIN) then
        need = need + 1000
    end

    -- (2026-12-02, the user: "casters really need to focus on saving gil for their spells first") every scroll it is
    -- missing that it could learn now, and the cheapest one coming up within 5 levels: spells before gear
    local scrollsOn = xi.bots and type(xi.bots.scrollsOn) == 'function' and xi.bots.scrollsOn()
    if scrollsOn and type(GetSpell) == 'function' then
        local now, soon = 0, nil
        for id = 1, 511 do
            pcall(function()
                local sp = GetSpell(id)
                local at = sp and sp:getLevel(main)
                if at and at >= 18 and at <= lvl + 5 and at < 255 and not bot:hasSpell(id) then
                    local price = math.floor((tonumber(GetReadOnlyItem(SCROLL_ITEM + id):getBasePrice()) or 0) * 1.5)
                    if price > 0 and at <= lvl then
                        now = now + price
                    elseif price > 0 and (not soon or price < soon) then
                        soon = price
                    end
                end
            end)
        end

        need = need + now + (soon or 0)
    end

    -- (its personality as bots_craft.lua stores it: 2 crafter, 4 merchant; read, never set: C.personality() hands out a
    -- new bot's first-day gil)
    local okY, style = pcall(function()
        return bot:getCharVar('[Bot]Style')
    end)
    if okY and (style == 2 or style == 4) then
        need = need + 1000
    end

    reserveCache[bot:getID()] = { at = os.time(), key = key, gil = need }
    return need
end

do
    local okR, GRr = pcall(require, 'modules/custom/lua/bots_gear')
    if okR and type(GRr) == 'table' and type(GRr.reserve) == 'function' and type(GRr.spendShare) == 'function' then
        local share = GRr.spendShare
        -- (2026-12-03 review: these acted outside Live too, and dropped the inner chain's supplies reserve of
        -- bots_live_fixes.lua) Live only; what its job needs next or one restock of its supplies, whichever is more
        L.extend(GRr, 'reserve', 'market', function(reserve, bot, ...)
            if not L.enforce('market') then
                return reserve(bot, ...)
            end

            local ok, gil = pcall(L.reserveFor, bot)
            local okS, supplies = pcall(function()
                return type(L.supplyReserve) == 'function' and L.supplyReserve(bot) or 0
            end)
            -- (2026-12-03 review) a restock keeps KEEP_GIL back too: with supplies to keep, that much more
            supplies = okS and tonumber(supplies) or 0
            if supplies > 0 then
                supplies = supplies + (tonumber(L.KEEP_GIL) or 500)
            end

            return math.max(ok and tonumber(gil) or 0, supplies)
        end)
        GRr.spendShare = function(bot)
            return L.enforce('market') and 1 or share(bot)
        end
    end
end

-- ---- L4 ---------------------------------------------------------------------------------------------------------
local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
if okG and type(GR) == 'table' and type(GR.check) == 'function' then
    L.extend(GR, 'check', 'market', function(check, bot, ...)
        local r = { check(bot, ...) }
        -- (2026-12-02 head-start test: dressing ran only for bots with an empty main hand) every bot dresses from all
        -- it carries (bots_live_keep.lua L.dress, keep on), then a bot still without a weapon may get one
        if type(L.dress) == 'function' then
            pcall(L.dress, bot)
        end

        pcall(buyWeapon, bot)
        return unpack(r)
    end)
end

-- shopping it did while you were away (bots_growth.lua): the old way, no listings (see PRICE_CAP_EASY)
if okG and type(GR) == 'table' and type(GR.catchUp) == 'function' then
    L.extend(GR, 'catchUp', 'market', function(catchUp, bot, ...)
        L.away = true
        local r = { pcall(catchUp, bot, ...) }
        L.away = nil
        if not r[1] then
            error(r[2], 0)
        end

        return unpack(r, 2, table.maxn(r))
    end)
end

local skipLogged = {} -- [botId:itemId] = os.time() of its last "skips item" line
L.BUY_SHARE_MIN = L.BUY_SHARE_MIN or 0.25
L.BUY_SHARE_MAX = L.BUY_SHARE_MAX or 0.75

if okG and type(GR) == 'table' and type(GR.plan) == 'function' then
    local plan = GR.plan
    -- (2026-12-01 review) Rules, as the handoff states them:
    --   * within upstream's budget for this trip (its share of the bot's gil), at the real price;
    --   * cheaper wanted pieces first;
    --   * an NPC purchase stays upstream's own buy (carryOut: it makes room in a full bag first, checks the gil, logs);
    --     only the price changes to the shop's. An auction purchase is done here (a real listing), and needs a free
    --     bag slot (auctionutils.cpp:254): with a full bag it falls back to an NPC if one sells it, else it waits.
    --     (Upstream, in carryOut's buy branch, makeRoom can run before an auction purchase too.)
    L.extend(GR, 'plan', 'market', function(plan, bot, budget, ...)
        local out = plan(bot, budget, ...)
        local opts = ...
        local easy = not L.live() -- (realistic or fast growth: see PRICE_CAP_EASY)
        if
            type(out) ~= 'table' or L.mode('market') == 'off' or
            (easy and (not ECO.shopping() or L.mode('market') ~= 'on' or L.away or (tonumber(budget) or 0) <= 0))
        then
            return out
        end

        local on = easy or L.enforce('market')
        local buys, kept = {}, {}
        local watching = not on
        for _, p in ipairs(out) do
            if p.buy then
                buys[#buys + 1] = p
            else
                kept[#kept + 1] = p
            end
        end

        -- where each piece can really be had, and for how much
        local ahHere = auctionHere(bot)
        for _, p in ipairs(buys) do
            -- (review) no listing above 3x the table price: a player's overpriced listing must not turn bots into a gil
            -- fountain (with the AH simulator on, bot gil partly comes from nowhere)
            -- (review 4) scaled by the launcher's "Auction house prices" rate, as the AH simulator scales its listings
            local cap = (p.price and p.price > 0) and p.price * (easy and PRICE_CAP_EASY or PRICE_CAP) * ECO.payRate() * priceRate() or math.huge
            p.lvCap = cap
            p.lvListing = ahHere and cheapestListing(bot, p.id, math.min(cap, math.max(0, bot:getGil() - keepGil(bot)))) or nil
            p.lvNpc = npcPrice(p.id)
            local best = p.lvListing and p.lvListing.price
            if p.lvNpc and (not best or p.lvNpc < best) then
                best = p.lvNpc
            end

            p.lvBest = best
        end

        table.sort(buys, function(a, b)
            return (a.lvBest or math.huge) < (b.lvBest or math.huge)
        end)

        local left = math.max(0, tonumber(budget) or 0)
        local bidsWon, trip = 0, { n = 0 } -- (L.BID_TRIP, L.BID_MOST)
        -- (the slots the last trip had no bids left for come first now; a look at some slots only, or with nothing to spend, is no trip)
        local whole = left > 0 and not (type(opts) == 'table' and opts.only)
        local late, cut = whole and L.bidLate[bot:getID()] or nil, nil
        local taken = {} -- [itemId] = true: bought on this trip (two rings are two different pieces)
        for _, p in ipairs(buys) do
            local l, npc = p.lvListing, p.lvNpc
            local room = math.min(left, math.max(0, bot:getGil() - keepGil(bot)))
            -- (2026-12-02 economy review, the user: bots spend everything on vendor gear) value for money: a piece that is
            -- no true upgrade by the full index (bots_live_keep.lua L.upgradeFor) is not bought; one that is may take a
            -- share of what it can spend: 25% for a small step up, up to 75% for a big one (twice as good, or an empty
            -- slot)
            -- (not outside Live unless it buys only what is for sale: there upstream's own rules for a trip stand)
            local bare = false -- (it has nothing at all for that slot)
            if (not easy or ECO.only()) and type(L.upgradeFor) == 'function' and L.gearIndex and L.gearIndex[p.id] then
                local okU, u = pcall(L.upgradeFor, bot, p.id, true) -- (no fit rule: an empty slot is filled)
                if okU and not u then
                    room = 0
                elseif okU and u then
                    bare = u.bare
                    room = math.floor(room * math.min(L.BUY_SHARE_MAX, L.BUY_SHARE_MIN + 0.5 * (u.rel or 0)))
                end
            end

            local bagFull = bot:getFreeSlotsCount() < 1
            local how, price
            if l and l.price <= room and (not npc or l.price <= npc) and not bagFull then
                how, price = 'AH', l.price
            elseif npc and npc <= room and (easy or L.fairPrice(p.slot, p.id, npc, nil, nil, nil, bare, bot:getMainLvl())) then
                how, price = 'NPC', npc
            end

            -- (2026-12-30) what it does not see, or sees only dearer (a listing, a shop): a bid
            if trip.n >= L.BID_MOST or (late and not late[p.slot]) then
                cut = cut or {}
                cut[p.slot] = trip.n >= L.BID_MOST or nil
            elseif on and not easy and ahHere and not bagFull and bidsWon < L.BID_TRIP then
                for _, e in ipairs(room > 0 and L.BID_STEP and L.bidList(bot, p.slot, p.id) or {}) do
                    local most = math.min(room, p.lvCap, npc or math.huge, how and price - 1 or math.huge)
                    if e.id ~= p.id then -- (as good for less: less than the pick usually costs, and than its own shop price)
                        most = math.min(most, (usualPrice(p.id) or math.huge) - 1, npcPrice(e.id) or math.huge)
                    end

                    local paid = not taken[e.id] and L.bidUnseen(bot, e.id, most, trip)
                    if paid then
                        if e.id ~= p.id then
                            L.log('market', string.format('%s takes item %d instead of %d: as good for less', bot:getName(), e.id, p.id))
                            p.id, p.score = e.id, e.score
                        end

                        how, price, bidsWon = 'BID', paid, bidsWon + 1
                        break
                    end
                end

                if trip.n >= L.BID_MOST and how ~= 'BID' then
                    cut = cut or {}
                    cut[p.slot] = true -- (cut short in the middle of its bids)
                end
            end

            -- (2026-12-05 play test: a Monk with 2000 gil and no weapon came back with nothing) the table's pick is not
            -- for sale here: the best piece for that slot an NPC sells or the auction house lists, within what it may spend
            -- (outside Live, and not only what is for sale: only another listing comes before the pick from elsewhere)
            local elsewhere = easy and not ECO.only()
            if elsewhere and how == 'NPC' then
                how, price = nil, nil -- (a player's listing before the shop: it is looked for first)
            end

            if not how and on then
                local alt = L.marketAlternative(bot, p.slot, math.min(left, math.max(0, bot:getGil() - keepGil(bot))), ahHere and not bagFull, taken, elsewhere,
                    { id = p.id, cap = p.lvCap })
                if alt then
                    L.log('market', string.format('%s finds no item %d for sale: item %d instead (%s, %d gil)', bot:getName(), p.id, alt.id, alt.how, alt.price))
                    p.id, p.score, p.two = alt.id, alt.score, alt.two
                    l, npc = alt.listing, alt.how == 'NPC' and alt.price or nil
                    how, price = alt.how, alt.price
                end
            end

            if not how and elsewhere and (p.price or 0) <= left then
                how, price = 'elsewhere', npc and npc <= (p.price or 0) and npc or p.price
            end

            if how then
                taken[p.id] = true
            end

            if not how then
                local why = (l and bagFull and l.price <= room) and 'bag full (the auction house needs a free slot), no NPC sells it' or
                    string.format('no listing or NPC within %d gil%s', room, npc and npc <= room and ' at a fair price' or '')
                -- (2026-12-03 overnight soak: ~490 lines an hour, the same pieces every gear check) once an hour per piece
                local skipKey = string.format('%d:%d', bot:getID(), p.id)
                if (skipLogged[skipKey] or 0) + 3600 <= os.time() then
                    skipLogged[skipKey] = os.time()
                    L.log('market', string.format('%s %s item %d: %s (table price %d)', bot:getName(), on and 'skips' or 'WOULD skip', p.id, why, p.price or 0))
                end
                if not on then
                    kept[#kept + 1] = p
                end
            elseif not on then
                L.log('market', string.format('%s WOULD buy item %d from %s for %d (table price %d)', bot:getName(), p.id, how, price, p.price or 0))
                left = left - price
                kept[#kept + 1] = p
            elseif how == 'elsewhere' then
                left = left - price
                p.price = price
                kept[#kept + 1] = p -- (upstream's carryOut buys it, as before)
            elseif how == 'NPC' then
                -- upstream's carryOut buys it at the shop price (and makes room first if the bag is full)
                L.log('market', string.format('%s buys item %d from an NPC for %d gil (table price %d)', bot:getName(), p.id, price, p.price or 0))
                left = left - price
                p.price = price
                kept[#kept + 1] = p
            else
                -- (review) bought = the gil went down by the price (owning a copy already, e.g. the 2nd ring, is fine)
                local ok = how == 'BID' -- (a bid that got it is paid already)
                if not ok then
                    local gilBefore = bot:getGil()
                    pcall(function()
                        BotAucBuy(bot:getID(), p.id, price, false)
                    end)

                    ok = gilBefore - bot:getGil() >= price
                end

                L.log('market', string.format('%s %s item %d from the AH for %d gil (table price %d)%s', bot:getName(),
                    ok and 'bought' or 'failed to buy', p.id, price, p.price or 0, how == 'BID' and ' by a bid' or ''))
                if not ok and elsewhere and not npc and p.price and p.price <= left and p.lvListing then
                    left = left - p.price
                    kept[#kept + 1] = p -- (the listing went: from elsewhere, as before)
                elseif not ok and npc and npc <= room and (easy or L.fairPrice(p.slot, p.id, npc, nil, nil, nil, bare, bot:getMainLvl())) then
                    -- (review) the listing went, or the AH refused: an NPC if one sells it (upstream's buy)
                    L.log('market', string.format('%s buys item %d from an NPC for %d gil instead', bot:getName(), p.id, npc))
                    left = left - npc
                    p.price = npc
                    kept[#kept + 1] = p
                end

                if ok then
                    left = left - price
                    -- (L9) now and then it says so, as players do
                    if math.random() < 0.25 and type(BotChat) == 'function' then
                        local lines = { 'finally found one on the ah :)', 'snagged an upgrade off the ah', 'new gear from the ah!' }
                        pcall(BotChat, bot:getID(), 0, lines[math.random(1, #lines)])
                    end

                    p.buy, p.price = false, price -- (bought: carryOut only wears it)
                    kept[#kept + 1] = p
                end
            end
        end

        if whole then
            L.bidLate[bot:getID()] = cut and next(cut) ~= nil and cut or nil
        end

        if watching then
            return out -- (watch: the plan exactly as upstream made it, in its own order; only the log above)
        end

        return kept
    end)
else
    L.log('market', 'bots_gear.lua not found or changed: market not installed')
end

-- ---- L5: starting gil -----------------------------------------------------------------------------------------------
local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
if okC and type(C) == 'table' and type(C.personality) == 'function' then
    local personality = C.personality
    C.personality = function(bot, ...)
        local first = bot:getCharVar('[Bot]Style') == 0
        local before = bot:getGil()
        local r = { personality(bot, ...) }
        if first and L.live() and L.mode('startgil') ~= 'off' then
            local gift = bot:getGil() - before
            if gift > 0 then
                if L.enforce('startgil') then
                    bot:delGil(gift)
                end

                L.log('startgil', string.format('%s %s %d starting gil (Live)', bot:getName(), L.enforce('startgil') and 'gave back' or 'WOULD give back', gift))
            end
        end

        return unpack(r)
    end
else
    L.log('startgil', 'bots_craft.lua not found or changed: start gil not installed')
end

-- ---- crafting on spare gil only (2026-12-03 overnight soak) ---------------------------------------------------------
-- The server's gil ledger (audit_gil) over 8 hours, 650 bots: crafting materials cost bots 811k gil (gear: 337k); the
-- results were worth at most 274k to an NPC, most stayed in the bag and 2 sessions' results were ever worn. Upstream
-- buys a session's missing materials (bots_craft.lua buyMaterials) with everything above 300 gil: one bot spent 39,200
-- of its 46,000 on one session; the median bot had 1,822 gil when it started one. (The user, 2026-12-03: poor bots
-- should not burn their gil on crafts; prices stay as upstream has them, the economy is a separate effort later.)
-- Under Live a bot buys craft materials only with the gil above its savings (GR.reserve: its job's needs and supplies,
-- 500) and L.CRAFT_FLOOR more. Below that it still crafts with materials it already holds (upstream buys only what is
-- missing), or does something else. Upstream reads bot:getGil(), so the rest is set aside for the C.start call
-- (delGil, then addGil back in the same call). Gathering and fishing (they earn) are left as upstream has them.
L.CRAFT_FLOOR = L.CRAFT_FLOOR or 5000
local SPEND_KINDS = { craft = true }
local CRAFT_MARGIN = 300 -- (upstream keeps this much above a session's cost)

local function spendBudget(bot)
    local okR, reserve = pcall(function()
        return okG and type(GR.reserve) == 'function' and GR.reserve(bot) or 0
    end)
    local keep = (okR and tonumber(reserve) or 0) + KEEP_GIL + L.CRAFT_FLOOR
    return math.max(0, bot:getGil() - keep), keep
end

if okC and type(C) == 'table' and type(C.start) == 'function' then
    L.extend(C, 'start', 'market', function(start, bot, st, kind, ...)
        if not SPEND_KINDS[kind] or not L.live() or L.mode('market') == 'off' then
            return start(bot, st, kind, ...)
        end

        local gil = bot:getGil()
        local okB, budget, keep = pcall(spendBudget, bot)
        if not okB then
            return start(bot, st, kind, ...)
        end

        local park = 0
        if L.enforce('market') then
            park = math.max(0, gil - (budget + CRAFT_MARGIN))
            if park > 0 then
                bot:delGil(park)
                if bot:getGil() ~= gil - park then
                    -- (not set aside as asked: give back whatever went, and start as upstream would)
                    if bot:getGil() < gil then
                        bot:addGil(gil - bot:getGil())
                    end

                    park = 0
                end
            end
        end

        local r = { pcall(start, bot, st, kind, ...) }
        if park > 0 then
            bot:addGil(park)
        end

        local spent = gil - bot:getGil()
        if spent > 0 then
            L.log('market', string.format('%s %s %d gil on %s (had %d, keeps %d: budget %d)', bot:getName(),
                (L.enforce('market') or spent <= budget) and 'spends' or 'WOULD keep its savings: spends', spent, kind, gil, keep, budget))
        end

        if not r[1] then
            error(r[2], 0)
        end

        return unpack(r, 2, table.maxn(r))
    end)
else
    L.log('market', 'bots_craft.lua not found or changed: crafting spends all its gil')
end

L.log('market', string.format('installed (market %s, startgil %s)', L.mode('market'), L.mode('startgil')))
