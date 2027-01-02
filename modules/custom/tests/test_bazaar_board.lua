-- The Bazaar Board's list (modules/custom/late/bazaar_board.lua) with stand-in characters. No server, no game.
-- Run from the server folder:  luajit modules/custom/tests/test_bazaar_board.lua
-- (UnNamedKiller's own test, taken over and extended, 2027-01-01)
local tick
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name)
        return { name = name, addOverride = function(_, _, fn) tick = fn end }
    end

    return true
end

local folder = os.tmpname()
os.remove(folder)
os.execute((package.config:sub(1, 1) == '\\' and 'mkdir "' or 'mkdir -p "') .. folder .. '/config/addons/bazaarboard"')
local here = folder .. '/config/addons/bazaarboard/'
local paths = { kit = 'x/', ashita = folder .. '/' }
package.preload['modules/custom/lua/kit_paths'] = function() return paths end

xi = {}
dofile('modules/custom/late/bazaar_board.lua')
local B = xi.bazaarBoard

local function put(name, text)
    local f = assert(io.open(here .. name, 'w'))
    f:write(text)
    f:close()
end

local function got()
    local f = io.open(here .. 'board.json', 'r')
    local text = f and f:read('*a') or nil
    if f then f:close() end
    return text
end

local names   = { [4096] = 'fire_crystal', [4410] = 'roast_mushroom' }
local forSale = { { slot = 2, id = 4410, qty = 6, price = 270 }, { slot = 1, id = 4096, qty = 3, price = 270 } }
local closed  = { [16000303] = true }
local scans   = 0
GetItemByID    = function(id) return { getName = function() return names[id] end } end
BotBazaarItems = function(id) return closed[id] and {} or forSale end

local function person(name, id, zoneId, broken)
    return
    {
        getPos     = function() if broken then error('zoning') end return { x = 11.2, y = 0.2, z = -16.4 } end,
        getID      = function() return id end,
        getName    = function() return name end,
        getMainLvl = function() return 75 end,
        getMainJob = function() return 11 end,
        getSubJob  = function() return 17 end,
        getZoneID  = function() return zoneId end,
        getGil     = function() error('the gil is nobody else\'s business') end,
    }
end

local wapoz, bexi = person('Wapoz', 4011, 245), person('Bexi', 16000102, 230)
local people = { [16000102] = bexi, [16000303] = person('Closed', 16000303, 230), [16000404] = person('Gone', 16000404, 230, true) }
GetPlayerByID = function(id) return people[id] end
BotList = function()
    return { [16000102] = { name = 'Bexi', online = true }, [16000303] = { name = 'Closed', online = true },
             [16000404] = { name = 'Gone', online = true }, [16000505] = { name = 'Away', online = false } }
end
GetZone = function(id)
    scans = scans + 1
    if id ~= 245 and id ~= 230 then return nil end
    return { getName = function() return id == 245 and 'Lower_Jeuno' or 'Southern_San_dOria' end,
             getPlayers = function() return id == 245 and { wapoz } or {} end }
end

-- the list: the player, the bot with something for sale, and the AFK shop with what is left of its stock
xi.bazaarSellers =
{
    today = function() return 1 end,
    sold  = function(_, _, id) return id == 4410 and 5 or 2 end,
    live  = function()
        return { [245] = { npcs = { [99] = { zone = 245, slot = 1, day = 1, items = { { id = 4096, price = 250, stock = 5 }, { id = 4410, price = 9, stock = 5 } } },
                                    [98] = { zone = 245, slot = 2, day = 0, items = { { id = 4096, price = 1, stock = 5 } } },
                                    [97] = { zone = 245, slot = 91, day = 1, crafter = true, items = {} } } } }
    end,
}
GetNPCByID = function() return { getPos = function() return { x = -40, y = 0, z = 60 } end, getPacketName = function() return 'Mimi' end } end

local status = B.status(1767190000)
local said = {}
for _, b in ipairs(status.bazaars) do said[#said + 1] = b.name end
assert(table.concat(said, ' ') == 'Bexi Mimi Wapoz', 'who is on the board: ' .. table.concat(said, ' '))
local one, shop = status.bazaars[3], status.bazaars[2]
assert(one.area == 'Lower Jeuno' and one.x == 11 and one.z == -16 and one.sub == 'COR' and one.bot == false and status.bazaars[1].bot == true)
assert(one.items[1].name == 'fire crystal' and one.items[1].qty == 3, 'sorted by price, then name')
assert(one.gil == nil, 'a seller\'s gil stays private')
assert(#shop.items == 1 and shop.items[1].qty == 3, 'the AFK shop shows what is left')
assert(B.encode({ name = 'a "b"\n\1', list = {}, n = 1.5 }):find('\\"b\\"\\n\\u0001', 1, true))

-- written only while the window says it is open
B.reset()
scans = 0
assert(B.tick(5000) == false and got() == nil and scans == 0, 'a closed window costs nothing')
put('want.txt', '4000')
assert(B.tick(5002) == false and scans == 0, 'a window closed long ago')
put('want.txt', 'x')
assert(B.tick(5004) == false)
put('want.txt', '5005')
assert(B.tick(5005) == false, 'not twice within two seconds')
assert(B.tick(5006) == true and got():find('"fire crystal"', 1, true))
assert(B.tick(5010) == false, 'every ten seconds')
assert(B.tick(5016) == true, 'the next list takes the place of the last one')

-- a hosted world has no game beside it
paths.ashita = nil
scans = 0
assert(B.tick(5030) == false and scans == 0)

-- the override never stops the server's own tick
paths.ashita = folder .. '/'
super = function() return 'done' end
GetSystemTime = function() return 5040 end
B.status = function() error('broken') end
local print_ = print
print = function() end
assert(tick() == 'done')
print = print_

for _, name in ipairs({ 'want.txt', 'board.json', 'board.tmp' }) do os.remove(here .. name) end
for _, d in ipairs({ here, folder .. '/config/addons', folder .. '/config', folder }) do os.remove((d:gsub('/$', ''))) end
print('bazaar board: PASS')
