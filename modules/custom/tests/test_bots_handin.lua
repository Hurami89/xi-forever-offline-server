-- (2026-12-29) quest hand-ins (bots_live_turnins.lua): a full bag sells first, every other time; one that zones to its NPC
-- goes on with the hand-in there, and no party takes it meanwhile (bots_hunt_parties.lua freeForParty)
--   luajit test_bots_handin.lua <server root>
local root = assert(arg[1], 'usage: test_bots_handin.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n') end
end

local clock = 100000
os.time = function() return clock end
local said, trades, moves = {}, {}, 0
local L = { FEATURES = {}, mode = function() return 'on' end, log = function(_, s) said[#said + 1] = s end }
L.extend = function(m, name, _, f) local before = m[name] m[name] = function(...) return f(before, ...) end end
local sellable, chosen, started = true, 'hunt', nil
local C = {
    -- (the rule of bots_craft.lua C.choose: something to sell and 2 or fewer free slots: the market)
    choose = function(bot) return sellable and bot.free <= 2 and 'market' or chosen end,
    start = function(_, _, kind) started = kind return true end,
    think = function() return 'other' end,
    drop = function() end,
    hasSellables = function() return sellable end,
}
-- (2026-12-30: the rule itself is tested in test_bots_full_bags.lua)
C.sellsFirst = function(bot) return bot.free <= 2 and C.hasSellables(bot) end
package.loaded['modules/custom/lua/bots_live'] = L
package.loaded['modules/custom/lua/bots_craft'] = C
package.loaded['modules/custom/lua/bots_inventory'] = { inTown = function() return true end, addNeeds = function() end }
xi = { quest = {} }
local npc = { getID = function() return 77 end, getPos = function() return { x = 10, y = 0, z = 10 } end }
GetNPCByID = function() return npc end
GetZone = function() return { queryEntitiesByName = function() return { npc } end } end
BotMoveTo = function() moves = moves + 1 return true end
dofile(root .. '/modules/custom/lua/bots_live_turnins.lua')
local T = L.turnins
check(T ~= nil and type(T.sellsFirst) == 'function', 'installed')
if not T then os.exit(1) end

local chips -- [912] = 3: enough for "Paying Lip Service", zone 241
local nextId = 0
local function bot(zone, free)
    nextId = nextId + 1
    local b = { id = nextId, zone = zone, free = free, pos = { x = 0, y = 0, z = 0 }, gil = 100 }
    function b:getID() return self.id end
    function b:getName() return 'Sorrel' end
    function b:getNation() return 2 end
    function b:getZoneID() return self.zone end
    function b:getPos() return self.pos end
    function b:setPos(x, y, z, _, z2) self.pos, self.zone = { x = x, y = y, z = z }, z2 or self.zone end
    function b:getFreeSlotsCount() return self.free end
    function b:getQuestStatus() return 1 end
    function b:getGil() return self.gil end
    function b:addQuest() end
    return b
end
T.ready = function() return chips and chips >= 3 and { index = 12, q = T.LIST[12], id = 912, qty = 3 } or nil end
-- (the bag itself is not what is tested: the item count goes down with the trade)
local items = {}
for i = 1, 200 do items[i] = nil end
BotTrade = function(id) trades[#trades + 1] = id return true end

-- 1. a full bag: sells first, then the hand-in, then sells again
do
    chips = 3
    -- (bots.lua: it chooses, then starts that)
    local function turn(b) local k = C.choose(b) C.start(b, {}, k) return k end
    local b = bot(241, 0)
    check(C.choose(b) == 'market' and C.choose(b) == 'market' and C.choose(b) == 'market', 'a full bag: the market first, however often it is asked')
    check(turn(b) == 'market' and started == 'market', '... it goes there')
    check(said[#said]:find('sells first'), '... and says so', said[#said])
    check(turn(b) == 'turnin', '... still full: the hand-in now, it is not kept from it')
    check(turn(b) == 'market', '... and the market again after that')
    b.free = 10
    check(turn(b) == 'turnin', 'room again: the hand-in at once')
    b.free = 2
    check(turn(b) == 'market', '2 free slots count as full')
    b.free = 9
    local n = #said
    C.start(b, {}, 'market')
    check(#said == n, 'the market with room in the bag: nothing said, nothing kept')
    sellable = false
    check(C.choose(bot(241, 0)) == 'turnin', 'full, nothing to sell: the hand-in')
    sellable = true
    C.hasSellables = function() error('no list') end
    check(C.choose(bot(241, 0)) == 'turnin', 'the look fails: the hand-in, as before')
    C.hasSellables = function() return sellable end
    chips = 0
    check(C.choose(bot(241, 20)) == 'hunt', 'nothing to hand in: its own choice, as before')
    local d, e = bot(241, 0), bot(241, 0)
    chips = 3
    turn(d)
    check(C.choose(e) == 'market', 'each bot by itself')
end

-- 2. it zones to the NPC and hands in there at once, no idle choice in between
do
    chips = 3
    local b, st = bot(238, 10), {}
    b.pos = { x = 700, y = 0, z = 700 }
    check(C.start(b, st, 'turnin') == 'zoning' and b.zone == 241, 'the NPC is in another area: it zones there')
    check(st.task ~= nil and st.task.kind == 'turnin', '... its task goes on')
    check(st.task.untilT - clock <= 125, '... with two minutes for it, whatever the distance between two areas looks like', st.task.untilT - clock)
    clock = clock + 40 -- (the area loads)
    C.think(b, st)
    check(#trades == 1, '... and it trades on its first turn there', #trades)
    clock = clock + 5
    chips = 0
    for _ = 1, 6 do clock = clock + 4 if st.task then C.think(b, st) end end
    check(st.task == nil, '... then the task is over')

    -- never got there: it lets go
    chips = 3
    local c, sc = bot(238, 10), {}
    c.setPos = function() end
    C.start(c, sc, 'turnin')
    clock = clock + 5
    C.think(c, sc)
    check(sc.task == nil, 'it did not get there: no task that stays for good')
    clock = clock + 2000

    -- in the same area: it walks, as before
    local d, sd = bot(241, 10), {}
    moves = 0
    check(C.start(d, sd, 'turnin') == true and moves == 1 and sd.task.untilT <= clock + 90, 'the same area: it walks there', sd.task and sd.task.untilT - clock)
end

-- 3. no party takes one that is handing in
do
    local f = assert(io.open(root .. '/modules/custom/lua/bots_hunt_parties.lua', 'r'))
    local src = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local a = src:find('local function freeForParty(id)', 1, true)
    local z = src:find('\nend\n', a, true)
    local one = bot(241, 10)
    function one:isAlive() return true end
    function one:getMainLvl() return 28 end
    function one:getPartySize() return 1 end
    function one:isEngaged() return false end
    local state = { [one.id] = {} }
    local env = setmetatable({ bringingPearl = function() return false end, GetPlayerByID = function() return one end, PARTY_MIN_LVL = 10, state = state,
        weaponOn = function() return true end, craftMod = { drop = function() end } }, { __index = _G })
    local free = setfenv(assert(loadstring(src:sub(a, z + 4) .. '\nreturn freeForParty')), env)()
    check(free(one.id) == one, 'nothing to do: free')
    state[one.id] = { seek = { since = 1 }, task = { kind = 'fish' } }
    check(free(one.id) == one, 'fishing while it looks for a party: free, as before')
    state[one.id] = { seek = { since = 1 }, task = { kind = 'turnin' } }
    local r, why = free(one.id)
    check(r == nil and why == 'handing in quest items', 'handing in while it looks for a party: not yet', why)
end

io.write(string.format('test_bots_handin: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
