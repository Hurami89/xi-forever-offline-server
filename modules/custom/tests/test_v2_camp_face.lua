-- Camp: the tank turns the monster away from the others (2026-12-30, squad_camp_face.lua). The real file with stand-in
-- characters, a stand-in monster and a recorder where the walking functions would be. No server, nothing is written.
--   luajit test_v2_camp_face.lua <server root>
local root = assert(arg[1], 'usage: test_v2_camp_face.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. tostring(label))
    end
end

-- the clock
local clock = 1000
local realTime = os.time
os.time = function() return clock end

xi = { objType = { MOB = 1, PC = 2 }, bots = {} }
local casting = {}
xi.bots.isCasting = function(bot) return casting[bot:getID()] == true end
xi.bots.campTank = function(bot) return bot.role == 1 end

local moves, moving, stops = {}, {}, 0
function BotMoveTo(id, x, y, z) moves[#moves + 1] = { id = id, x = x, y = y, z = z } moving[id] = true return true end
BotCombatMoveTo = nil
function BotIsMoving(id) return moving[id] == true end
function BotStop(id) moving[id] = nil stops = stops + 1 end

local zone = { blocked = false }
function zone:isNavigablePoint() return not self.blocked end

local function entity(id, x, z, extra)
    local e = { id = id, x = x, z = z, alive = true, vars = {}, zoneId = 100 }
    for k, v in pairs(extra or {}) do e[k] = v end
    function e:getID() return self.id end
    function e:getPos() return { x = self.x, y = 0, z = self.z } end
    function e:isAlive() return self.alive end
    function e:getZoneID() return self.zoneId end
    function e:getZone() return zone end
    function e:getTarget() return self.target end
    function e:getHitboxSize() return 1 end
    function e:getMeleeRange() return 3 end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    return e
end

local F = dofile(root .. '/modules/custom/lua/squad_camp_face.lua')
check(type(xi.bots.campFace) == 'function' and xi.bots.campFaceMod == F, 'the file hangs its hook on xi.bots')
check(dofile(root .. '/modules/custom/lua/squad_camp_face.lua') == F, 'run again (the file watcher, a require): the same table')

-- the party: you and two mages west of the monster, the tank next to it on the WEST side too (the monster faces the party)
local you = entity(1, -10, 0)
local tank = entity(2, -2.5, 0, { role = 1 })
local mage1 = entity(3, -12, 3)
local mage2 = entity(4, -12, -3)
local mob = entity(900, 0, 0)
mob.target = tank
local party = { you, tank, mage1, mage2 }
for _, m in ipairs(party) do
    m.getParty = function() return party end
end

local camp = { x = 0, y = 0, z = 0 }
local st = {}
local function turn() return xi.bots.campFace(tank, st, you, camp, mob) end
local function tick(s) clock = clock + (s or 1) end

-- off by default
check(turn() == false and #moves == 0, 'off by default: nothing moves the tank')

-- the command
local said = {}
local function say(_, text) said[#said + 1] = text end
F.command(you, 'on', say)
check(you.vars.SQUAD_CAMP_FACE == 1 and said[#said] == 'squadpanel:campface|1' and said[1]:find('far side', 1, true) ~= nil, '!squad camp face on: kept, said, and the panel line follows')
check(F.panelLine(you) == 'squadpanel:campface|1', 'the panel line')

-- on: first turn only notes where the monster stands; the next one walks
check(turn() == false and #moves == 0, 'the first turn only sees where the monster stands')
tick()
check(turn() == true and #moves == 1, 'the monster stands still and looks at the party: the tank walks')
local spot = moves[1]
check(spot.x > 1.5 and math.abs(spot.z) < 0.5, string.format('to the far side of it, seen from the others (%.1f, %.1f)', spot.x, spot.z))
check(math.abs(math.sqrt(spot.x ^ 2 + spot.z ^ 2) - 1.8) < 0.01, 'at its fighting distance (the monster is not moved)')
tick()
check(turn() == true and #moves == 1, 'on its way: no new order every second')

-- it arrives: content, no more walking
tank.x, tank.z = spot.x, spot.z
moving[tank.id] = nil
tick()
check(turn() == false and #moves == 1, 'there: the monster has its back to the party, the tank fights as usual')
tick(10)
check(turn() == false and #moves == 1, 'and stays')

-- a little off is not walked for (nobody dances)
tank.x, tank.z = 1.6, 1.0 -- (about 32 degrees off)
tick(10)
check(turn() == false and #moves == 1, '32 degrees off: left alone')
tank.x, tank.z = 0.5, 1.8 -- (about 74 degrees off)
tick(10)
check(turn() == true and #moves == 2, '74 degrees off: it walks again')
moving[tank.id] = nil
tank.x, tank.z = moves[2].x, moves[2].z
tick()
turn()

-- not while the monster is on somebody else, moves, or the tank casts
tank.x, tank.z = -2.5, 0
tick(10)
mob.target = mage1
check(turn() == false and st.campFace == nil, 'the monster is on somebody else: nothing')
mob.target = tank
turn()
tick()
mob.x = 6 -- (it is being brought somewhere)
check(turn() == false, 'the monster moved: not walked round')
mob.x = 0
tank.x = -2.5
turn()
tick()
casting[tank.id] = true
local before = #moves
check(turn() == false and #moves == before, 'the tank casts: it stands')
casting[tank.id] = nil

-- no ground on that side: it stays, and tries again only after a while
zone.blocked = true
tick()
check(turn() == false and #moves == before, 'no ground on the far side: it stays where it is')
zone.blocked = false
tick(5)
check(turn() == false and #moves == before, 'and does not ask again at once')
tick(F.NO_WAY)
check(turn() == true and #moves == before + 1, 'later it tries again')
moving[tank.id] = nil
st.campFace = nil

-- the others stand all round the monster: the middle of the camp tells the side
you.x, you.z, mage1.x, mage1.z, mage2.x, mage2.z = 3, 0, -1.5, 2.6, -1.5, -2.6 -- (their middle is the monster's spot)
camp = { x = -4, y = 0, z = 0 }
tank.x, tank.z = -2.5, 0
tick(30)
turn()
tick()
before = #moves
check(turn() == true and #moves == before + 1 and moves[#moves].x > 1.5, 'the others all round it: away from the middle of the camp')
moving[tank.id] = nil
st.campFace = nil
camp = { x = 0, y = 0, z = 0 }
tick(30)
turn()
tick()
before = #moves
check(turn() == false and #moves == before, 'no side can be told (they stand round it, in the middle of the camp): nothing')

-- not the tank, no camp, a mark of an alliance plan, the switch off
you.x, you.z, mage1.x, mage1.z, mage2.x, mage2.z = -10, 0, -12, 3, -12, -3
tank.role = 0
st.campFace = nil
tick(30)
turn()
tick()
check(turn() == false and #moves == before, 'a member that is not Tank in Party roles: nothing')
tank.role = 1
check(xi.bots.campFace(tank, st, you, nil, mob) == false, 'no camp: nothing')
st.markCamp = { mark = 'wall' }
check(turn() == false, 'at a mark of an alliance plan: the plan\'s Tank position decides, not this')
st.markCamp = nil
F.command(you, 'off', say)
tick()
turn()
tick()
check(you.vars.SQUAD_CAMP_FACE == 0 and turn() == false and #moves == before and said[#said] == 'squadpanel:campface|0', '!squad camp face off: at once')

-- an error inside never stops the tank's turn
F.command(you, 'on', say)
local realTurn = F.turn
F.turn = function() error('boom') end
local realPrint = print
print = function() end
check(xi.bots.campFace(tank, st, you, camp, mob) == false, 'an error: the turn goes on as usual')
print = realPrint
F.turn = realTurn

os.time = realTime
print(string.format('test_v2_camp_face: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
