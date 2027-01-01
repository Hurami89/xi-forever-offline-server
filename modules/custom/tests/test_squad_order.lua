-- (Squadmates V2, 2026-12-11) 18 squad slots: the "call all" order is the column squad_mate.call_order
-- (squad_body.cpp GetSquadOrder / SetSquadOrder) instead of the char var SQUAD_ORDER (one digit per slot).
-- The order functions are cut out of the real squad.lua (from "local orderSeen" to the end of orderedSquad) and run with
-- stand-ins; the command and menu lines are checked as text.
--   luajit test_squad_order.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_order.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local f = assert(io.open(SERVER .. '/modules/custom/lua/squad.lua', 'rb'))
local src = f:read('*a')
f:close()

local from = src:find('local orderSeen = {}', 1, true)
local fnAt = src:find('local function orderedSquad(player, list)', 1, true)
local to = fnAt and select(2, src:find('\n    return out\nend\n', fnAt, true))
check(from ~= nil and to ~= nil, 'the order functions are found in squad.lua')
if not (from and to) then
    print(string.format('test_squad_order: %d passed, %d failed', passed, failed))
    os.exit(1)
end

local chunk = src:sub(from, to) .. '\nreturn { set = setSquadOrder, slots = squadOrderSlots, ordered = orderedSquad, seen = orderSeen }\n'

-- the map server
local column, setFails, readFails, reads = {}, false, false, 0 -- column[charid] = { [slot] = rank }
local function engineOn()
    GetSquadOrder = function(id)
        reads = reads + 1
        if readFails then return nil end
        local out = {}
        for s, r in pairs(column[id] or {}) do out[s] = r end
        return out
    end
    SetSquadOrder = function(id, slots)
        if setFails then return false end
        column[id] = {}
        for i, s in ipairs(slots) do column[id][s] = i end
        return true
    end
end

local function engineOff()
    GetSquadOrder, SetSquadOrder = nil, nil
end

local function newPlayer(id)
    local vars = {}
    return {
        vars = vars,
        getID = function() return id end,
        getCharVar = function(_, k) return vars[k] or 0 end,
        setCharVar = function(_, k, v) vars[k] = v end,
    }
end

local function load()
    local fn = assert(loadstring(chunk, 'squad.lua order functions'))
    return fn()
end

local function squadOf(...)
    local out = {}
    for _, s in ipairs({ ... }) do out[#out + 1] = { slot = s, name = 'M' .. s } end
    return out
end

local function slotsOf(list)
    local out = {}
    for i, m in ipairs(list) do out[i] = m.slot end
    return table.concat(out, ',')
end

-- 1: with the column, slots 10-18 can be ordered
do
    engineOn()
    local O, p = load(), newPlayer(1)
    check(O.set(p, { 12, 3, 17 }) == true, 'an order with slots 12, 3, 17 is saved')
    check(slotsOf(O.ordered(p, squadOf(1, 3, 5, 12, 17))) == '12,3,17,1,5', 'call all: 12, 3, 17 first, then slot order')
    check(table.concat(O.slots(p), ',') == '12,3,17', 'the listed slots in order')
end

-- 2: an old SQUAD_ORDER is moved into the column once and the var cleared
do
    engineOn()
    column = {}
    local O, p = load(), newPlayer(2)
    p.vars.SQUAD_ORDER = 312
    check(slotsOf(O.ordered(p, squadOf(1, 2, 3, 4))) == '3,1,2,4', 'the old digits still give the order')
    check(p.vars.SQUAD_ORDER == 0, 'the old var is cleared after the move')
    check(column[2] and column[2][3] == 1 and column[2][1] == 2 and column[2][2] == 3, 'the column holds 3, 1, 2')
end

-- 3: a failed move keeps the var (nothing lost) and still orders by it
do
    engineOn()
    setFails = true
    local O, p = load(), newPlayer(3)
    p.vars.SQUAD_ORDER = 21
    check(slotsOf(O.ordered(p, squadOf(1, 2, 3))) == '2,1,3', 'order from the var while the move fails')
    check(p.vars.SQUAD_ORDER == 21, 'the var stays when the move failed')
    setFails = false
end

-- 4: a failed read is not cached and gives slot order
do
    engineOn()
    column = { [4] = { [5] = 1 } }
    local O, p = load(), newPlayer(4)
    readFails = true
    check(slotsOf(O.ordered(p, squadOf(1, 5))) == '1,5', 'a failed read: slot order')
    readFails = false
    check(slotsOf(O.ordered(p, squadOf(1, 5))) == '5,1', 'read again at once after a failed read')
end

-- 5: the cache: one read for many calls; a save reads again
do
    engineOn()
    column = { [5] = { [2] = 1 } }
    local O, p = load(), newPlayer(5)
    reads = 0
    for _ = 1, 5 do O.ordered(p, squadOf(1, 2)) end
    check(reads == 1, 'five calls, one read')
    O.set(p, { 1 })
    check(slotsOf(O.ordered(p, squadOf(1, 2))) == '1,2', 'the new order at once after a save')
end

-- 6: reset (empty list) clears it
do
    engineOn()
    local O, p = load(), newPlayer(6)
    O.set(p, { 9, 2 })
    O.set(p, {})
    check(slotsOf(O.ordered(p, squadOf(2, 9))) == '2,9', 'reset: slot order again')
end

-- 7: a map server without the column keeps the digits (slots 1-9 only)
do
    engineOff()
    local O, p = load(), newPlayer(7)
    check(O.set(p, { 3, 12, 1 }) == true, 'saved without the column')
    check(p.vars.SQUAD_ORDER == 31, 'only slots 1-9 go into the digits')
    check(slotsOf(O.ordered(p, squadOf(1, 3, 12))) == '3,1,12', 'ordered from the digits')
end

-- the command and the menu line
check(src:find('slot >= 1 and slot <= MAX_SLOTS and findMate(squad, slot)', 1, true) ~= nil, '!squad order takes slots up to MAX_SLOTS')
check(src:find("arg5 or '', arg6 or ''", 1, true) ~= nil, '!squad order reads every word')
check(src:find("(wide and (table.concat(orderSlots, ',') .. ',')", 1, true) ~= nil, 'the menu line has commas once a slot is 10-18')
check(src:find('local MAX_SLOTS = 36', 1, true) ~= nil, 'MAX_SLOTS is 36')
do
    local all = {}
    for slot = 1, 36 do all[slot] = slot end
    check(#('!squad order ' .. table.concat(all, ',')) <= 118, 'the order of a full squad fits one chat line')
end
check(not src:find("setCharVar('SQUAD_ORDER', tonumber(code))", 1, true), 'no digit-only save left')

print(string.format('test_squad_order: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
