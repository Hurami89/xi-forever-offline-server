-----------------------------------
-- Bot players: quest turn-ins (2026-12-02 economy review). Loads after bots_live.lua (modules/init.txt).
-- Mode: bots_live.lua L.FEATURES.turnins ('off' / 'watch' / 'on').
--
-- Bots collect the items that repeatable town quests pay for (rabbit hides, bat wings, beehive chips, crawler calculi,
-- Gourmet's mushrooms and onions ...) and used to sell them to NPCs for a fraction of the quest's pay: a Crawler
-- Calculus vendors for 3 gil, Creepy Crawlies pays 300 for it. bots_quests.lua does each quest once and never hands
-- items over. Now, with turnins on:
--   * keep: the items its own nation's turn-in quests take (quests it can do: accepted or done before, or its fame
--     meets the quest's start), up to KEEP_TRADES trades' worth - kept like a goal's need (bots_inventory.lua
--     INV.addNeeds), so the town tidy doesn't sell them;
--   * trade: in town, with enough for a trade, its next town task (bots_craft.lua C.choose) is the turn-in. It walks
--     to the quest's NPC (a town zone of its nation: like bots_quests' trips it zones next to it), accepts the quest
--     if it hasn't yet (the cutscene a bot can't answer, as bots_quests does), and trades (BotTrade: the same packet a
--     player's trade window sends). The quest script checks the trade and pays (bots.cpp ends the cutscene).
--   * it checks the items really left its bag; a trade the script didn't take (must zone first, a fame or status
--     rule) backs that quest off for BACKOFF seconds.
-- The NPCs are spread over the three nations' towns, each bot uses its own nation's, and a trade takes a second: no
-- crowd at one place. Left out: A Flash in the Pan (its cooldown is on the NPC, shared by everyone), Buckets of Gold
-- (5 unstackable buckets: BotTrade hands over one bag slot), In a Stew (several NPCs and a conquest tally), Fallen
-- Comrades (the tag is wearable).
-- Logs: grep "[bots-live] turnins".
-----------------------------------
local L = require('modules/custom/lua/bots_live')
if L.turninsInstalled then
    return
end

local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
local okI, INV = pcall(require, 'modules/custom/lua/bots_inventory')
if not okC or type(C) ~= 'table' or type(C.choose) ~= 'function' or type(C.start) ~= 'function' or type(C.think) ~= 'function' then
    L.log('turnins', 'bots_craft.lua not found or changed: turn-ins not installed')
    return
end


L.turninsInstalled = true
L.FEATURES.turnins = L.FEATURES.turnins or 'on'

local T = {}
L.turnins = T

-- (2026-12-02 play test: checked at load, BotTrade was not there yet - bots.cpp registers its bindings after the modules
-- load - and turn-ins never installed) the C++ bindings are checked when they are needed, as bots_craft does
local saidMissing = false
local function cppReady()
    if type(BotTrade) == 'function' and type(BotMoveTo) == 'function' then
        return true
    end

    if not saidMissing then
        saidMissing = true
        L.log('turnins', 'BotTrade / BotMoveTo missing (an older xi_map.exe): no turn-ins')
    end

    return false
end
T.KEEP_TRADES = 4   -- items kept for this many trades of each quest
T.BACKOFF = 1800    -- seconds a quest is left alone after a trade it didn't take (or no way to the NPC)
T.WALK_LIMIT = 60   -- seconds to reach the NPC
-- (2026-12-02 play test: 24 of 56 trips to Salimah gave up - she stands behind a counter, the bot stops at it) yalms,
-- 3D: close enough to trade; the server takes an NPC trade within 6.0 (0x036_item_transfer.cpp)
T.NEAR = 5.5
T.MAX_TRADES = 3    -- trades at one NPC in one visit
T.ZONING = 60       -- seconds more to reach the NPC when it zones to it first

local SAN, BAS, WIN = 0, 1, 2
local LOG_SAN, LOG_BAS, LOG_WIN = 0, 1, 2 -- (xi.questLog: San d'Oria, Bastok, Windurst)
local FAME_SAN, FAME_BAS, FAME_WIN = 0, 1, 2

-- nation, quest (log, id), NPC (zone, name), fame needed to start (area, level), items { id, qty }, gil per trade
-- (the script's base: GIL_RATE applies), mustZone (one trade per visit). Item ids: sql/item_basic.sql.
T.LIST = {
    { name = "The Merchant's Bidding", nation = SAN, log = LOG_SAN, quest = 69, zone = 230, npc = 'Parvipon', items = { { 856, 3 } }, gil = 120 }, -- Rabbit Hide
    { name = 'Starting a Flame', nation = SAN, log = LOG_SAN, quest = 77, zone = 230, npc = 'Legata', items = { { 768, 4 } }, gil = 100 }, -- Flint Stone
    { name = "Tiger's Teeth", nation = SAN, log = LOG_SAN, quest = 23, zone = 230, npc = 'Taumila', fame = { FAME_SAN, 3 }, items = { { 884, 3 } }, gil = 2100 }, -- Black Tiger Fang
    { name = 'Fear of the Dark', nation = SAN, log = LOG_SAN, quest = 78, zone = 231, npc = 'Secodiand', items = { { 922, 2 } }, gil = 200 }, -- Bat Wing
    { name = 'Warding Vampires', nation = SAN, log = LOG_SAN, quest = 79, zone = 231, npc = 'Maloquedil', fame = { FAME_SAN, 3 }, items = { { 1018, 2 } }, gil = 900 }, -- Shaman Garlic
    { name = 'Thick Shells', nation = SAN, log = LOG_SAN, quest = 117, zone = 232, npc = 'Vounebariont', fame = { FAME_SAN, 2 }, items = { { 889, 5 } }, gil = 750 }, -- Beetle Shell
    { name = 'Gourmet', nation = BAS, log = LOG_BAS, quest = 12, zone = 235, npc = 'Salimah', mustZone = true,
      items = { { 4387, 1 }, { 4374, 1 }, { 953, 1 } }, gil = 350 }, -- Wild Onion, Sleepshroom, Treant Bulb (100-350 by the hour)
    { name = 'Bite the Dust', nation = BAS, log = LOG_BAS, quest = 46, zone = 236, npc = 'Yazan', fame = { FAME_BAS, 2 }, items = { { 1015, 1 } }, gil = 350 }, -- Sand Bat Fang
    { name = 'Vengeful Wrath', nation = BAS, log = LOG_BAS, quest = 32, zone = 234, npc = 'Goraow', fame = { FAME_BAS, 3 }, items = { { 501, 1 } }, gil = 900 }, -- Quadav Helm
    { name = 'Mandragora Mad', nation = WIN, log = LOG_WIN, quest = 34, zone = 239, npc = 'Yoran-Oran', items = { { 934, 1 }, { 17344, 1 } }, gil = 250 }, -- Yuhtunga Sulfur, Cornette
    { name = 'Creepy Crawlies', nation = WIN, log = LOG_WIN, quest = 39, zone = 241, npc = 'Illu_Bohjaa', items = { { 1156, 3 }, { 816, 3 } }, gil = 600 }, -- Crawler Calculus, Silk Thread
    { name = 'Paying Lip Service', nation = WIN, log = LOG_WIN, quest = 60, zone = 241, npc = 'Tapoh_Lihzeh', items = { { 912, 3 } }, gil = 200 }, -- Beehive Chip
}

local QUEST_AVAILABLE = 0

local function now()
    return os.time()
end

local function nationOf(bot)
    local ok, n = pcall(function()
        return bot:getNation()
    end)
    return ok and n or nil
end

local function inTown(bot)
    if okI and type(INV) == 'table' and type(INV.inTown) == 'function' then
        local ok, town = pcall(INV.inTown, bot)
        return ok and town
    end

    return false
end

-- may it trade with this quest's NPC? (accepted or done before, or it can start it now)
local function canDo(bot, q)
    local ok, status = pcall(function()
        return bot:getQuestStatus(q.log, q.quest)
    end)
    if not ok then
        return false
    end

    if status ~= QUEST_AVAILABLE then
        return true
    end

    if q.fame then
        local okF, lvl = pcall(function()
            return bot:getFameLevel(q.fame[1])
        end)
        return okF and (tonumber(lvl) or 0) >= q.fame[2]
    end

    return true
end

local backoff = {} -- ['<botId>:<quest index>'] = until
local function backedOff(bot, i)
    return (backoff[bot:getID() .. ':' .. i] or 0) > now()
end

local function mustZone(bot, q)
    if not q.mustZone then
        return false
    end

    local ok, must = pcall(function()
        return xi.quest.getMustZone(bot, q.log, q.quest)
    end)
    return ok and must == true
end

-- the biggest stack of this item in its bag that it doesn't wear (BotTrade hands over one stack, never a worn one)
local function stackOf(bot, id)
    local sizes = {}
    -- (2026-12-03 overnight soak: a bot tried a Treant Bulb priced in its bazaar every 30 min all night) an item up for
    -- sale in its bazaar is busy: the server refuses to trade it
    local onSale = {}
    if type(BotBazaarItems) == 'function' then
        local okZ, rows = pcall(BotBazaarItems, bot:getID())
        for _, r in ipairs((okZ and type(rows) == 'table') and rows or {}) do
            if r.id == id and r.slot then
                onSale[r.slot] = true
            end
        end
    end

    local ok, items = pcall(function()
        return bot:getItems(xi.inv.INVENTORY)
    end)
    for _, it in ipairs((ok and items) or {}) do
        pcall(function()
            if it:getID() == id and not (next(onSale) and onSale[it:getSlotID()]) then
                sizes[#sizes + 1] = tonumber(it:getQuantity()) or 1
            end
        end)
    end

    -- (2026-12-02 review) each worn copy is a row of its own (a Cornette): drop that many single rows, keep the spares
    local worn = 0
    for slot = 0, 15 do
        local okE, eq = pcall(function()
            return bot:getEquipID(slot)
        end)
        if okE and eq == id then
            worn = worn + 1
        end
    end

    table.sort(sizes)
    for i = 1, #sizes do
        if worn > 0 and sizes[i] == 1 then
            sizes[i], worn = 0, worn - 1
        end
    end

    local best = 0
    for _, n in ipairs(sizes) do
        best = math.max(best, n)
    end

    return best
end

local function countOf(bot, id)
    local ok, n = pcall(function()
        return bot:getItemCount(id)
    end)
    return ok and (tonumber(n) or 0) or 0
end

-- the items its nation's turn-ins take, for the keep rule
function T.needs(bot)
    local out = {}
    if L.mode('turnins') ~= 'on' or not cppReady() then
        return out
    end

    local nation = nationOf(bot)
    for _, q in ipairs(T.LIST) do
        if q.nation == nation and canDo(bot, q) then
            for _, it in ipairs(q.items) do
                out[it[1]] = math.max(out[it[1]] or 0, it[2] * T.KEEP_TRADES)
            end
        end
    end

    return out
end

-- the turn-in it can make now: quest index, item, qty - in the zone it is in first, then its nation's other towns
function T.ready(bot)
    local nation = nationOf(bot)
    local zone = bot:getZoneID()
    local best, bestScore
    for i, q in ipairs(T.LIST) do
        if q.nation == nation and not backedOff(bot, i) and canDo(bot, q) and not mustZone(bot, q) then
            for _, it in ipairs(q.items) do
                if stackOf(bot, it[1]) >= it[2] then
                    local score = q.gil + (q.zone == zone and 100000 or 0)
                    if not bestScore or score > bestScore then
                        best, bestScore = { index = i, q = q, id = it[1], qty = it[2] }, score
                    end

                    break
                end
            end
        end
    end

    return best
end

local function npcOf(q)
    local ok, npc = pcall(function()
        local found = GetZone(q.zone):queryEntitiesByName(q.npc)
        return found and found[1]
    end)
    return ok and npc or nil
end

local function d2(a, b)
    local dx, dy, dz = a.x - b.x, (a.y or 0) - (b.y or 0), a.z - b.z
    return dx * dx + dy * dy + dz * dz
end

local function giveUp(bot, st, why)
    local task = st.task
    backoff[bot:getID() .. ':' .. task.index] = now() + T.BACKOFF
    L.log('turnins', string.format('%s: %s (%s) - leaves it for %d min', bot:getName(), task.q.name, why, T.BACKOFF / 60))
    st.task = nil
end

local function start(bot, st)
    local plan = T.ready(bot)
    if not plan then
        return false
    end

    st.turninIndex = plan.index -- (an error before the task exists still backs this quest off)

    local npc = npcOf(plan.q)
    if not npc then
        backoff[bot:getID() .. ':' .. plan.index] = now() + T.BACKOFF
        L.log('turnins', string.format('%s: no %s in zone %d (%s): skipped', bot:getName(), plan.q.npc, plan.q.zone, plan.q.name))
        return false
    end

    local p = npc:getPos()
    -- (2026-12-03 play test: a bot 113 yalms across Bastok Markets gave up after 60 s) a second more per yalm to go
    local far = 0
    pcall(function()
        far = bot:getZoneID() == plan.q.zone and math.sqrt(d2(p, bot:getPos())) or 0 -- (it zones in beside it)
    end)
    st.task = { kind = 'turnin', index = plan.index, q = plan.q, npcId = npc:getID(), at = now() + 1, untilT = now() + T.WALK_LIMIT + math.floor(far),
        phase = 'walk', trades = 0 }
    local a = math.random() * 2 * math.pi
    local x, z = p.x + 2 * math.cos(a), p.z + 2 * math.sin(a)
    if bot:getZoneID() ~= plan.q.zone then
        -- (as bots_quests' trips: it zones in next to the NPC. 2026-12-29: one bot set off 6 times in a day, stood beside the
        -- NPC with nothing to do until its next idle choice, and a party took it before that) the task goes on there
        st.task.untilT = st.task.untilT + T.ZONING
        L.log('turnins', string.format('%s goes to %s for %s', bot:getName(), plan.q.npc, plan.q.name))
        if xi.navguard and type(xi.navguard.setPos) == 'function' then
            xi.navguard.setPos(bot, x, p.y, z, 0, plan.q.zone, { x = p.x, y = p.y, z = p.z })
        else
            bot:setPos(x, p.y, z, 0, plan.q.zone)
        end

        return 'zoning'
    end

    BotMoveTo(bot:getID(), x, p.y, z)
    return true
end

local function think(bot, st)
    local task = st.task
    local t = now()
    if t < task.at then
        return
    end

    local npc = GetNPCByID and GetNPCByID(task.npcId) or nil
    if not npc or bot:getZoneID() ~= task.q.zone then
        return giveUp(bot, st, 'the NPC is out of reach')
    end

    local q = task.q
    if task.phase == 'walk' then
        local p = npc:getPos()
        local dist2 = d2(p, bot:getPos())
        if dist2 > T.NEAR * T.NEAR then
            if t > task.untilT then
                return giveUp(bot, st, string.format('could not reach %s: %.1f yalms away', q.npc, math.sqrt(dist2)))
            end

            BotMoveTo(bot:getID(), p.x, p.y, p.z)
            task.at = t + 2
            return
        end

        local plan = T.ready(bot)
        if not plan or plan.index ~= task.index then
            st.task = nil
            return
        end

        -- the quest offer is a cutscene a bot can't answer: accepted as bots_quests does (addQuest)
        local okS, status = pcall(function()
            return bot:getQuestStatus(q.log, q.quest)
        end)
        if okS and status == QUEST_AVAILABLE then
            bot:addQuest(q.log, q.quest)
            L.log('turnins', string.format('%s accepts %s', bot:getName(), q.name))
        end

        task.id, task.qty = plan.id, plan.qty
        task.before, task.gil = countOf(bot, plan.id), bot:getGil()
        if not BotTrade(bot:getID(), npc, plan.id, plan.qty) then
            return giveUp(bot, st, 'the trade did not start')
        end

        task.phase, task.checks, task.at = 'check', 0, t + 4
        return
    end

    -- check: the script took the items and paid (bots.cpp ends its cutscene on the bot's next tick)
    if countOf(bot, task.id) < task.before then
        task.trades = task.trades + 1
        L.log('turnins', string.format('%s turned in %d x %d to %s (%s): +%d gil', bot:getName(), task.qty, task.id, q.npc, q.name, bot:getGil() - task.gil))
        if task.trades < T.MAX_TRADES and not mustZone(bot, q) then
            local plan = T.ready(bot)
            if plan and plan.index == task.index then
                task.phase, task.at = 'walk', t + math.random(2, 4)
                return
            end
        end

        st.task = nil
        return
    end

    task.checks = task.checks + 1
    if task.checks < 3 then
        task.at = t + 3
        return
    end

    return giveUp(bot, st, string.format('%s did not take the %d x %d', q.npc, task.qty, task.id))
end

-- ---- hooks --------------------------------------------------------------------------------------------------------
if okI and type(INV) == 'table' and type(INV.addNeeds) == 'function' then
    INV.addNeeds('turnins', T.needs)
end

-- (2026-12-29: 142 of 270 choices of bots with a full bag were a turn-in, 12 the market, and 206 bags stayed full) the rule
-- "its bag is full: it sells before anything else" (bots_craft.lua C.choose) comes before a turn-in too. Every other time
-- only: a bag that stays full (nothing of it may be listed now) does not keep it from its quests
local soldFirst = {} -- [botId] = its last start with a full bag was the market (set and cleared in C.start, below: a choice
                     -- can be looked at more than once, or end in something else)
function T.sellsFirst(bot)
    -- (2026-12-30: nearly full counts too, C.sellsFirst)
    return not soldFirst[bot:getID()] and C.sellsFirst(bot)
end

local watched = {} -- [botId] = last watch line
local choose = C.choose
C.choose = function(bot, ...)
    local mode = L.mode('turnins')
    if mode ~= 'off' and inTown(bot) and cppReady() then
        local ok, plan = pcall(T.ready, bot)
        if ok and plan then
            if mode == 'on' then
                local okF, sells = pcall(T.sellsFirst, bot)
                if okF and sells then
                    return 'market'
                end

                return 'turnin'
            end

            if (watched[bot:getID()] or 0) + 3600 <= now() then
                watched[bot:getID()] = now()
                L.log('turnins', string.format('%s WOULD turn in %d x %d to %s (%s)', bot:getName(), plan.qty, plan.id, plan.q.npc, plan.q.name))
            end
        end
    end

    return choose(bot, ...)
end

L.extend(C, 'start', 'turnins', function(startC, bot, st, kind, ...)
    if kind == 'market' then
        pcall(function()
            if bot:getFreeSlotsCount() <= math.max(2, C.BAG_LOW or 0) and T.ready(bot) then
                soldFirst[bot:getID()] = true
                L.log('turnins', string.format('%s has a full bag: it sells first, then its quest items', bot:getName()))
            end
        end)
    elseif kind == 'turnin' then
        soldFirst[bot:getID()] = nil
        st.turninIndex = nil
        local ok, r = pcall(start, bot, st)
        if not ok then
            -- (2026-12-02 review) back the quest off, or the next idle choice picks the same turn-in again
            L.log('turnins', 'error: ' .. tostring(r))
            if st.turninIndex then
                backoff[bot:getID() .. ':' .. st.turninIndex] = now() + T.BACKOFF
            end
            st.task = nil
            return false
        end

        return r
    end

    return startC(bot, st, kind, ...)
end)

local thinkC = C.think
C.think = function(bot, st, ...)
    if st.task and st.task.kind == 'turnin' then
        local index = st.task.index
        local ok, r = pcall(think, bot, st)
        if not ok then
            L.log('turnins', 'error: ' .. tostring(r))
            backoff[bot:getID() .. ':' .. tostring(index)] = now() + T.BACKOFF
            st.task = nil
        end

        return r
    end

    return thinkC(bot, st, ...)
end

local dropC = C.drop
C.drop = function(bot, st, ...)
    if st.task and st.task.kind == 'turnin' then
        st.task = nil
        return
    end

    return dropC(bot, st, ...)
end

if type(C.describe) == 'function' then
    local describeC = C.describe
    C.describe = function(st, ...)
        if st and st.task and st.task.kind == 'turnin' then
            return 'turning in quest items'
        end

        return describeC(st, ...)
    end
end

L.log('turnins', string.format('installed: %d quests (mode %s)', #T.LIST, L.mode('turnins')))
