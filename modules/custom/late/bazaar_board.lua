-----------------------------------
-- XI: Forever Offline: the Bazaar Board's list (2027-01-01, UnNamedKiller; the add-on is bazaarboard, /bb)
--
-- While the board's window is open in the game, this writes who has a bazaar open in this world: the seller, where they
-- stand, their level and jobs, and each item with its price for one. The bot players' bazaars and the AFK shops
-- (bazaar_sellers.lua) are on it too. Nothing in the game or the database is changed.
--
-- The add-on and this file meet in Ashita's folder (kit_paths.lua, which the launcher writes):
--   config/addons/bazaarboard/want.txt     the add-on writes the time in it while its window is open
--   config/addons/bazaarboard/board.json   the list, written here every 10 s while want.txt is fresh
-- So a closed window costs the world one look at a small file, and a world with no game beside it (a hosted one) does
-- nothing at all.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('bazaar_board')

xi = xi or {}
xi.bazaarBoard = xi.bazaarBoard or {}
local B = xi.bazaarBoard

B.EVERY     = 10       -- seconds between two lists
B.FRESH     = 30       -- the window counts as open this long after its last sign of life
local botIdBase = 16000000 -- bot characters have ids from here (bots.cpp), real players below

local jobNames = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local escapes  = { ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }

local nextAt    = 0
local zoneNames = {}

-- JSON of strings, numbers, booleans, arrays and objects (all this file writes)
local function encode(v)
    local t = type(v)
    if t == 'string' then
        return string.format('"%s"', (v:gsub('[%c"\\]', function(c)
            return escapes[c] or string.format('\\u%04x', c:byte())
        end)))
    elseif t == 'number' then
        if v ~= v or v == math.huge or v == -math.huge then
            return 'null'
        end

        return math.floor(v) == v and string.format('%d', v) or string.format('%.2f', v)
    elseif t == 'boolean' then
        return v and 'true' or 'false'
    elseif t == 'table' then
        local parts = {}
        if v[1] ~= nil or next(v) == nil then
            for _, item in ipairs(v) do
                table.insert(parts, encode(item))
            end

            return string.format('[%s]', table.concat(parts, ','))
        end

        for k, item in pairs(v) do
            table.insert(parts, string.format('%s:%s', encode(tostring(k)), encode(item)))
        end

        return string.format('{%s}', table.concat(parts, ','))
    end

    return 'null'
end

B.encode = encode -- (for the tests)

-- where the board and its sign of life are: nil in a world with no game beside it
function B.folder()
    local ok, paths = pcall(require, 'modules/custom/lua/kit_paths')
    if ok and type(paths) == 'table' and type(paths.ashita) == 'string' and paths.ashita ~= '' then
        return paths.ashita .. 'config/addons/bazaarboard/'
    end

    return nil
end

-- the window is open now: the add-on wrote the time a moment ago
function B.wanted(folder, now)
    local f = io.open(folder .. 'want.txt', 'r')
    if not f then
        return false
    end

    local at = tonumber(f:read('*l') or '')
    f:close()
    return at ~= nil and math.abs(now - at) <= B.FRESH
end

-- an area's name, read once per area
local function zoneName(zoneId)
    if not zoneNames[zoneId] then
        local zone = GetZone(zoneId)
        zoneNames[zoneId] = zone and (zone:getName():gsub('_', ' ')) or string.format('area %d', zoneId)
    end

    return zoneNames[zoneId]
end

local function itemName(id)
    local ok, name = pcall(function()
        return GetItemByID(id):getName()
    end)

    return ok and name and (name:gsub('_', ' ')) or string.format('item %d', id)
end

local function byPrice(a, b)
    if a.price ~= b.price then
        return a.price < b.price
    end

    return a.name < b.name
end

-- rows: { slot, id, qty, price }
local function named(rows)
    local out = {}
    for _, r in pairs(rows) do
        out[#out + 1] = { slot = r.slot, id = r.id, name = itemName(r.id), qty = r.qty, price = r.price }
    end

    table.sort(out, byPrice)
    return out
end

local function place(row, entity, zoneId)
    local pos = entity:getPos()
    row.zone, row.area = zoneId, zoneName(zoneId)
    row.x, row.y, row.z = math.floor(pos.x + 0.5), math.floor(pos.y + 0.5), math.floor(pos.z + 0.5)
    return row
end

-- one character's open bazaar, player or bot; nil when it has nothing for sale
-- (BotBazaarItems, bots.cpp, reads the prices: Lua's items have none)
function B.row(p)
    local id   = p:getID()
    local rows = BotBazaarItems(id)
    if next(rows) == nil then
        return nil
    end

    return place({
        id    = id,
        bot   = id >= botIdBase,
        name  = p:getName(),
        lvl   = p:getMainLvl(),
        job   = jobNames[p:getMainJob()] or '?',
        sub   = jobNames[p:getSubJob()] or '',
        items = named(rows),
    }, p, p:getZoneID())
end

-- the AFK shops: sitting NPCs with a shop window, not characters
function B.shops(add)
    local sellers = xi.bazaarSellers
    if not sellers or type(sellers.live) ~= 'function' then
        return
    end

    local today = sellers.today()
    for zoneId, here in pairs(sellers.live()) do
        for npcId, seller in pairs(here.npcs) do
            if not seller.crafter and seller.day == today then
                add(function()
                    local rows = {}
                    for slot, it in ipairs(seller.items) do
                        local left = it.stock - sellers.sold(seller.zone, seller.slot, it.id)
                        if left > 0 then
                            rows[#rows + 1] = { slot = slot, id = it.id, qty = left, price = it.price }
                        end
                    end

                    if #rows == 0 then
                        return nil
                    end

                    local npc = GetNPCByID(npcId)
                    return place({ id = npcId, bot = true, name = npc:getPacketName(), items = named(rows) }, npc, zoneId)
                end)
            end
        end
    end
end

-- the board now: { time, every, bazaars }
function B.status(now)
    local bazaars, seen = {}, {}

    -- a character that is changing areas or logging out is left out of this list, never an error
    local function add(make, ...)
        local ok, row = pcall(make, ...)
        if ok and row then
            bazaars[#bazaars + 1] = row
        end
    end

    for zoneId = 0, 299 do
        local ok, players = pcall(function()
            return GetZone(zoneId):getPlayers()
        end)

        for _, p in pairs(ok and players or {}) do
            seen[p:getID()] = true
            add(B.row, p)
        end
    end

    -- zone:getPlayers() gives real players only: the bots come from their roster
    local okList, list = pcall(function()
        return BotList()
    end)

    for id, bot in pairs(okList and type(list) == 'table' and list or {}) do
        if bot.online and not seen[id] then
            add(function()
                local p = GetPlayerByID(id)
                return p and B.row(p)
            end)
        end
    end

    B.shops(add)

    table.sort(bazaars, function(a, b)
        if a.zone ~= b.zone then
            return a.zone < b.zone
        end

        return a.name < b.name
    end)

    return { time = now, every = B.EVERY, bazaars = bazaars }
end

-- true when it wrote the list. The file is written beside the old one first: the window never reads half a list.
function B.tick(now)
    if now < nextAt then
        return false
    end

    nextAt = now + 2            -- a window that was just opened does not wait long for its first list
    local folder = B.folder()
    if not folder or not B.wanted(folder, now) then
        return false
    end

    nextAt = now + B.EVERY
    local out = io.open(folder .. 'board.tmp', 'w')
    if not out then
        return false
    end

    out:write(encode(B.status(now)))
    out:close()
    os.remove(folder .. 'board.json')
    os.rename(folder .. 'board.tmp', folder .. 'board.json')
    return true
end

-- (for the tests)
function B.reset()
    nextAt    = 0
    zoneNames = {}
end

m:addOverride('xi.server.onTimeServerTick', function(...)
    local result = super(...)
    local ok, err = pcall(B.tick, GetSystemTime())
    if not ok then
        print(string.format('[bazaar_board] could not write the bazaar board: %s', tostring(err)))
        nextAt = GetSystemTime() + 60
    end

    return result
end)

return m
