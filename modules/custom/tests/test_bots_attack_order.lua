-- !squad attack for bot bodies (Squadmates V2 and invited bots), run on the real code: the bot tick's choice of what to fight
-- and xi.bots.orderedTarget are cut out of bots.lua (as test_bots_rest_rules.lua does).
-- (2026-12-11, Discord: petrified by one monster, the player targeted a second and said !squad attack; the squad stayed on the
-- first.) The order only counted while the player was not fighting. Now it comes first and holds until its monster is dead
-- or !squad stop, also while the player fights something else; then the bots take the player's own target again.
--   luajit test_bots_attack_order.lua <server root>
local root = assert(arg[1], 'usage: test_bots_attack_order.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

-- the text from the first match of `from` to the end of the first match of `to` after it
local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

local zoneId = 100
local later = 2147483647 -- (an order looked at just now: far from stale)
local mobs = {}
local function newMob(targid, x, z)
    local m = { targid = targid, alive = true, pos = { x = x, y = 0, z = z } }
    m.getID = function()
        return 0x1000000 + zoneId * 4096 + targid
    end

    m.isAlive = function()
        return m.alive
    end

    m.getObjType = function()
        return 2
    end

    m.getPos = function()
        return m.pos
    end

    m.getCE = function()
        return 0
    end

    m.getVE = function()
        return 0
    end

    mobs[m.getID()] = m
    return m
end

local leader = { vars = {}, engaged = false, target = nil }
leader.getLocalVar = function(_, k)
    return leader.vars[k] or 0
end

leader.setLocalVar = function(_, k, v)
    leader.vars[k] = v
end

leader.getCharVar = function()
    return 0
end

leader.getZoneID = function()
    return zoneId
end

leader.isAlive = function()
    return true
end

leader.isEngaged = function()
    return leader.engaged
end

leader.getTarget = function()
    return leader.target
end

leader.checkDistance = function(_, mob)
    return math.sqrt(mob.pos.x ^ 2 + mob.pos.z ^ 2)
end

local bot = {}
bot.getGambitsEnabled = function()
    return true
end

bot.isEngaged = function()
    return false
end

-- the parts of bots.lua the cut code uses, as stand-ins
GetMobByID = function(id)
    return mobs[id]
end

CAMP_FIGHT = 20
nearCamp = function(c, ent, range)
    local p = ent:getPos()
    return (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 <= range * range
end

local campPick = nil
campTarget = function()
    return campPick
end

xi = { objType = { MOB = 2 }, bots = {} }
xi.bots.fightOnTarget = function()
    return nil
end

local src = readAll(root .. '/modules/custom/lua/bots.lua')
compile(cut(src, 'xi%.bots%.ORDER_LEASH, xi%.bots%.ORDER_STALE', '\nend\n', 'orderedTarget'), 'bots.lua orderedTarget')()
local pick = cut(src, '        local target = xi%.bots%.orderedTarget%(leader%)',
    '\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait', 'the tick\'s choice')
pick = pick:gsub('\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait$', '')
local choose = compile(string.format('return function(bot, leader, camp, st)\n%s\n        return target\nend', pick),
    'bots.lua tick choice')()

local lizard1 = newMob(10, 5, 0)
local lizard2 = newMob(11, 8, 3)
local function order(mob)
    leader.vars.SQUAD_ATTACK_TARGET = mob.targid
    leader.vars.SQUAD_ATTACK_ZONE = zoneId
    leader.vars.SQUAD_ATTACK_SEEN = later
end

-- the old case still works: you are not fighting, the order is the target
order(lizard1)
check(choose(bot, leader, nil, {}) == lizard1, '1. not fighting yourself: the bots take the ordered monster')

-- the report: you fight lizard 1 (petrified, so you cannot switch), and order lizard 2
leader.engaged, leader.target = true, lizard1
order(lizard2)
check(choose(bot, leader, nil, {}) == lizard2, '2. fighting lizard 1 yourself, the order on lizard 2 comes first')

-- the order holds while you switch your own target, and past the old 15 s staleness while it is looked at
leader.target = newMob(12, 3, 3)
check(choose(bot, leader, nil, {}) == lizard2, '3. you switch your own target: the order still holds')
check(choose(bot, leader, nil, {}) == lizard2 and leader.vars.SQUAD_ATTACK_SEEN ~= later,
    '4. each look renews the order, so it does not go stale while the bots are on it')

-- dead: back to your own target, and the order is gone
lizard2.alive = false
check(choose(bot, leader, nil, {}) == leader.target and leader.vars.SQUAD_ATTACK_TARGET == 0,
    '5. the ordered monster dies: back to your own target, the order is over')

-- !squad stop (squad.lua sets the target to 0): your own target
order(lizard1)
leader.vars.SQUAD_ATTACK_TARGET = 0
check(choose(bot, leader, nil, {}) == leader.target, '6. !squad stop: your own target again')

-- no order, not fighting: nothing
leader.engaged, leader.target = false, nil
check(choose(bot, leader, nil, {}) == nil, '7. no order and you are not fighting: nothing to fight')

-- at a camp: the order within the camp's reach comes first; one out of reach leaves the camp's own pick
local camp = { x = 0, z = 0 }
campPick = lizard1
lizard2.alive = true
order(lizard2)
check(choose(bot, leader, camp, {}) == lizard2, '8. at a camp: an order within its reach comes before the camp\'s pick')
local far = newMob(13, 40, 0)
order(far)
check(choose(bot, leader, camp, {}) == lizard1, '9. at a camp: an order out of its reach leaves the camp\'s pick')

io.write(string.format('test_bots_attack_order: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
