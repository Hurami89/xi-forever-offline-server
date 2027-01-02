-----------------------------------
-- (2027-01-02) How many copies of each piece a squad mate must carry for its "When to wear" list (squad_recruit_kit.lua
-- K.swapNeed), checked against what its layers really show; and that the largest list fits in its bags.
-- Run from the server root: luajit modules/custom/tests/test_squad_swap_need.lua
-----------------------------------
local passed, failed = 0, 0
local function check(what, ok, more)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('  FAIL: ' .. what .. (more ~= nil and ' (' .. tostring(more) .. ')' or ''))
    end
end

-- the real code, cut out of the file
local function read(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return text
end

local src = read('modules/custom/lua/squad_recruit_kit.lua')
local a = assert(src:find('-- can the set over lie on top of the set under?', 1, true))
local b = assert(src:find('-- (2026-12-31) the pieces that are in its bag for its gear sets only', a, true))
local SETS, USED, OUTFIT = {}, {}, {}
local GS = { find = function(_, _, name) return SETS[name] and { items = SETS[name] } or nil end }
package.loaded['modules/custom/lua/squad_gearsets'] = GS
local K = { swap = function() return { setsFor = function() return USED end } end, wanted = function() return OUTFIT end }
assert(loadstring('local K = ...\n' .. src:sub(a, b - 1), '=kit'))(K)
local function need() return K.swapNeed({}, {}, { mjob = 4 }) end

local R1, R2, MAIN, SUB = 13, 14, 0, 1
local RING, OTHER = 13454, 13455
local function use(modes, rules, when) USED = { modes = modes, rules = rules, when = when } end

OUTFIT = { [R1] = RING }
use({}, {})
check('no set: nothing', next(need()) == nil)
SETS = { A = { [R1] = RING }, B = { [R2] = RING }, C = { [R1] = OTHER, [R2] = RING }, D = { [R1] = RING, [R2] = RING } }
OUTFIT = {}
use({}, { 'A', 'B' }, { A = { ['ma mid'] = true }, B = { ['ma mid'] = true } })
check('the ring in Ring 1 of one row and Ring 2 of another, both for a spell as it lands: two', need()[RING] == 2)
use({}, { 'A', 'B' }, { A = { ['ma pre'] = true }, B = { ['ma mid'] = true } })
check('one for the start, one for the landing: never on together, one', need()[RING] == 1)
use({}, { 'A', 'B' }, { A = { ['ma mid'] = true }, B = { ['ws mid'] = true } })
check('a spell\'s and a weapon skill\'s: one', need()[RING] == 1)
use({ 'A', 'B' }, {}, { A = { ['mode fight'] = true }, B = { ['mode idle'] = true } })
check('in a fight and out of one: one', need()[RING] == 1)
use({ 'A', 'B' }, {}, { A = { ['mode fight'] = true }, B = { ['mode fight'] = true } })
check('two rows for a fight: two', need()[RING] == 2)
use({ 'A' }, { 'B' }, { A = { ['mode fight'] = true }, B = { ['ma mid'] = true } })
check('a mode\'s and an action\'s: two', need()[RING] == 2)
use({ 'A' }, { 'B' })
check('moments not known: two, to be safe', need()[RING] == 2)
use({ 'A' }, { 'B' }, { A = {}, B = { ['ma mid'] = true } })
check('A put on by hand: no other set is on with it, one', need()[RING] == 1)
use({}, { 'D' }, { D = { ['ma mid'] = true } })
check('twice in one set: two', need()[RING] == 2)
OUTFIT = { [R1] = RING }
use({}, { 'B' }, { B = { ['ma mid'] = true } })
check('the outfit\'s ring and the set\'s in the other slot: two', need()[RING] == 2)
use({}, { 'C' }, { C = { ['ma mid'] = true } })
check('... but the set covers the outfit\'s slot with another ring: one', need()[RING] == 1 and need()[OTHER] == 1)

-----------------------------------
-- against every way the layers can lie, by brute force: random small lists. Never too few (a slot would be bare); too many
-- only when no order of two layers shows it
-----------------------------------
print('== random lists against every stack they can make')
math.randomseed(20270102)
local MOMENTS = { 'mode fight', 'mode idle', 'ma pre', 'ma mid', 'ws mid' }
local few, many, cases, twos = 0, 0, 1500, 0
local SLOTS = { R1, R2, MAIN, SUB }
for _ = 1, cases do
    local function pieces(chance)
        local t = {}
        for _, slot in ipairs(SLOTS) do
            if math.random() < chance then t[slot] = (slot >= R1 and 100 or 200) + math.random(3) end
        end
        return t
    end
    OUTFIT = pieces(0.5)
    SETS = {}
    local when, modes, rules, n = {}, {}, {}, math.random(1, 5)
    for i = 1, n do
        local name = 's' .. i
        SETS[name], when[name] = pieces(0.45), {}
        for _ = 1, math.random(2) do when[name][MOMENTS[math.random(#MOMENTS)]] = true end
        local m, r = false, false
        for k in pairs(when[name]) do if k:sub(1, 4) == 'mode' then m = true else r = true end end
        if m then modes[#modes + 1] = name end
        if r then rules[#rules + 1] = name end
    end
    use(modes, rules, when)
    local got, want = need(), {}
    -- every stack: some sets of one mode in any order, then some of one action's moment in any order (conditions: any subset)
    local function count(worn)
        local c = {}
        for _, id in pairs(worn) do c[id] = (c[id] or 0) + 1 end
        for id, k in pairs(c) do if k > (want[id] or 0) then want[id] = k end end
    end
    local function stacks(moment, worn, left, done)
        done(worn)
        for i = 1, n do
            local name = 's' .. i
            if left[name] == nil and when[name][moment] then
                local over = {}
                for slot, id in pairs(worn) do over[slot] = id end
                for slot, id in pairs(SETS[name]) do over[slot] = id end
                left[name] = true
                stacks(moment, over, left, done)
                left[name] = nil
            end
        end
    end
    for _, mode in ipairs({ 'mode fight', 'mode idle' }) do
        stacks(mode, OUTFIT, {}, function(worn)
            count(worn)
            for _, act in ipairs({ 'ma pre', 'ma mid', 'ws mid' }) do stacks(act, worn, {}, count) end
        end)
    end
    for id, k in pairs(want) do
        if k == 2 then twos = twos + 1 end
        if (got[id] or 0) < k then few = few + 1 elseif got[id] > k then many = many + 1 end
    end
end
check(string.format('%d random lists, %d pieces wanted twice: never a copy too few', cases, twos), few == 0, few)
check('and never one too many', many == 0, many)

-----------------------------------
-- room and time with the most a job can have
-----------------------------------
print('== the most a job can have: 16 sets, every slot another piece')
SETS, OUTFIT = {}, {}
local id, when, modes, rules = 20000, {}, {}, {}
for slot = 0, 15 do id = id + 1; OUTFIT[slot] = id end
for i = 1, 16 do
    local name = 's' .. i
    SETS[name] = {}
    for slot = 0, 15 do
        if slot ~= 3 then id = id + 1; SETS[name][slot] = id end
    end
    when[name] = { [i <= 8 and 'mode fight' or 'ma mid'] = true }
    local into = i <= 8 and modes or rules
    into[#into + 1] = name
end
use(modes, rules, when)
local total, kinds = 0, 0
for _, n in pairs(need()) do total, kinds = total + n, kinds + 1 end
print(string.format('   %d pieces to carry; the wardrobes hold 560 (7 x 80)', total))
check('all of them fit in its Mog Wardrobes', total == 256 and kinds == 256 and total < 7 * 80, total)
local t = os.clock()
for _ = 1, 500 do need() end
print(string.format('   one count: %.3f ms', (os.clock() - t) * 1000 / 500))

print(string.format('\n%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
