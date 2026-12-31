-- Run from area spells (2026-12-30, squad_dodge.lua). The real file with stand-in characters, a stand-in monster with
-- listeners, and a recorder where the walking functions would be. No server, nothing is written.
--   luajit test_squad_dodge.lua <server root>
local root = assert(arg[1], 'usage: test_squad_dodge.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. tostring(label))
    end
end

local clock = 5000
local realTime = os.time
os.time = function() return clock end
local function tick(s) clock = clock + (s or 1) end

xi = { objType = { MOB = 1, PC = 2 }, bots = {}, magic = { spell = { METEOR = 218, METEOR_II = 244, FIRAGA_III = 176, FLARE = 204, BIG_ONE = 900 } },
    effect = { HEALING = 0 } }

local moves, moving, stood, told = {}, {}, {}, {}
function BotMoveTo(id, x, y, z) moves[#moves + 1] = { id = id, x = x, y = y, z = z } moving[id] = true return true end
function BotIsMoving(id) return moving[id] == true end
function BotStop(id) moving[id] = nil end
function BotHeal(id, on) stood[#stood + 1] = { id = id, on = on } return true end

local zone = { bad = nil }
function zone:isNavigablePoint(p) return self.bad == nil or not self.bad(p) end
function zone:getName() return 'Test_Zone' end

local ENTITIES = {}
local function entity(id, x, z, kind)
    local e = { id = id, x = x, z = z, alive = true, vars = {}, char = {}, zoneId = 100, kind = kind or xi.objType.PC, listeners = {}, effects = {} }
    function e:getID() return self.id end
    function e:getName() return self.name or ('E' .. self.id) end
    function e:getObjType() return self.kind end
    function e:getPos() return { x = self.x, y = 0, z = self.z } end
    function e:isAlive() return self.alive end
    function e:isDead() return not self.alive end
    function e:getZoneID() return self.zoneId end
    function e:getZone() return zone end
    function e:isEngaged() return self.target ~= nil end
    function e:getTarget() return self.target end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.char[k] or 0 end
    function e:setCharVar(k, v) self.char[k] = v end
    function e:hasStatusEffect(k) return self.effects[k] == true end
    function e:lookAt() end
    function e:printToPlayer(text) told[#told + 1] = text end
    function e:addListener(event, name, fn) self.listeners[name] = { event = event, fn = fn } end
    function e:removeListener(name) self.listeners[name] = nil end
    function e:fire(event, ...)
        for _, l in pairs(self.listeners) do
            if l.event == event then
                l.fn(self, ...)
            end
        end
    end

    ENTITIES[id] = e
    return e
end

GetPlayerByID = function(id) return ENTITIES[id] end
GetMobByID = function(id) return ENTITIES[id] end

local function spell(id, area, radius, castMs)
    local s = {}
    function s:getID() return id end
    function s:isAoE() return area end
    function s:getRadius() return radius end
    function s:getCastTime() return castMs end
    return s
end

local D = dofile(root .. '/modules/custom/lua/squad_dodge.lua')
check(type(xi.bots.dodge) == 'function' and xi.bots.dodgeMod == D and dofile(root .. '/modules/custom/lua/squad_dodge.lua') == D, 'the hook is on xi.bots; run again: the same table')

-- which spells
check(D.runsFrom(spell(218, false, 0, 8000)) == true, 'Meteor is run from by its name (its area is set by the monster\'s own script)')
check(D.runsFrom(spell(900, true, 25, 8000)) == true, 'any spell that hits 25 yalms around and takes 8 s')
check(D.runsFrom(spell(176, true, 10, 6000)) == false, 'a -ga spell of 10 yalms: not run from (nobody gets out of it in time)')
check(D.runsFrom(spell(900, true, 25, 3000)) == false, 'a wide spell that takes 3 s: not run from')
check(D.runsFrom(spell(204, false, 0, 9000)) == false, 'a long spell on one target: not run from')
check(D.spellName(218) == 'Meteor' and D.spellName(244) == 'Meteor ii' and D.spellName(31337) == 'an area spell', 'the spell\'s name for the line to the player')

-- the party: you, a tank at the monster, a mage 15 yalms behind it; the monster at 0, 0
local you = entity(1, -3, 0)
you.name = 'You'
local tank = entity(2, 4, 0)
local mage = entity(3, -15, 0)
local mob = entity(900, 0, 0, xi.objType.MOB)
mob.name = 'King_Behemoth'
you.target, tank.target, mage.target, mob.target = mob, mob, mob, tank
local stT, stM = { attacking = 900 }, { attacking = 900 }

-- off by default
check(xi.bots.dodge(tank, stT, you) == false and next(mob.listeners) == nil, 'off by default: no listener, no run')

local said = {}
local function say(_, text) said[#said + 1] = text end
D.command(you, 'on', say)
check(you.char.SQUAD_DODGE == 1 and said[#said] == 'squadpanel:dodge|1' and D.panelLine(you) == 'squadpanel:dodge|1', '!squad dodge on: kept, said, the panel line follows')
check(D.capLine() == 'squadpanel:cap4|dodge1', 'the cap line without alliances: dodge1 alone')

-- a turn with nothing cast: the member watches the monster it fights, and plays as usual
check(xi.bots.dodge(tank, stT, you) == false and xi.bots.dodge(mage, stM, you) == false, 'nothing is cast: they play as usual')
check(mob.listeners.SQUAD_DODGE ~= nil and mob.listeners.SQUAD_DODGE_END ~= nil and mob.vars.SQUAD_DODGE_ON == 1, 'the listeners are on the monster they fight')

-- a short single spell: nobody runs
mob:fire('MAGIC_START', tank, spell(204, false, 0, 9000))
check(#moves == 0 and #told == 0 and D.castOf(900) == nil, 'Flare on the tank: nobody runs, nothing is said')

-- Meteor starts: everybody runs at once, from the listener (no turn of theirs has passed)
mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
check(#moves == 2, 'Meteor starts: both run in the moment of the cast')
local function moveOf(id)
    for i = #moves, 1, -1 do
        if moves[i].id == id then
            return moves[i]
        end
    end
end

local tm, mm = moveOf(2), moveOf(3)
check(tm ~= nil and math.abs(tm.x - D.RUN_TO) < 0.01 and math.abs(tm.z) < 0.01, 'the tank too: straight away from it, to 31 yalms')
check(mm ~= nil and math.abs(mm.x + D.RUN_TO) < 0.01 and math.abs(mm.z) < 0.01, 'the mage: straight away on its own side')
check(D.RUN_TO > D.SAFE + 2, 'the spot is past the 28.5 yalms that interrupt the spell')
check(tank.vars.GAMBIT_PULLING == clock + D.HOLD and tank.vars.SQUAD_DODGE_RUN == clock + D.HOLD, 'its rules wait and its own spell may break (GAMBIT_PULLING, SQUAD_DODGE_RUN)')
check(#told == 1 and told[1] == 'King Behemoth starts casting Meteor: run! (more than 29 yalms from it)', 'you are told, once: ' .. tostring(told[1]))

-- their turns while it casts: the whole turn is the run
tick()
check(xi.bots.dodge(tank, stT, you) == true and xi.bots.dodge(mage, stM, you) == true, 'while it casts the run is their whole turn')
check(#told == 1 and tank.vars.GAMBIT_PULLING == clock + D.HOLD, 'no second line; the hold is renewed each turn')
check(stT.dodge ~= nil and stT.dodge.mob == 900, 'the run is kept in the member\'s state')

-- far enough: it waits there
tank.x = 30
moving[2] = nil
local n = #moves
tick()
check(xi.bots.dodge(tank, stT, you) == true and #moves == n, 'past 29.5 yalms: it stands and waits for the end of the cast')

-- a resting member gets up first
mage.effects[xi.effect.HEALING] = true
moving[3] = nil
tick(3)
xi.bots.dodge(mage, stM, you)
check(#stood >= 1 and stood[#stood].id == 3 and stood[#stood].on == false, 'a member that rests gets up to run')
mage.effects[xi.effect.HEALING] = nil

-- the cast is over (finished or interrupted): back to the usual turn
mob:fire('MAGIC_STATE_EXIT', spell(218, true, 25, 8000))
check(D.castOf(900) == nil, 'the cast is over')
moving[2] = true
check(xi.bots.dodge(tank, stT, you) == false and stT.dodge == nil and tank.vars.GAMBIT_PULLING == 0 and tank.vars.SQUAD_DODGE_RUN == 0 and moving[2] == nil,
    'after the cast: the holds are off, it stops, and its usual turn takes it back')
check(xi.bots.dodge(mage, stM, you) == false and stM.dodge == nil, 'the mage too')

-- a cast nobody ends (the monster died in it, a listener lost): over by the clock
tank.x, mage.x = 4, -15
moves, told = {}, {}
mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
check(#moves == 2 and #told == 1, 'the next Meteor: they run again, and you are told again')
tick(8 + D.OVER + 1)
-- (2026-12-30, the fight test) its time is up but the monster still casts (its cast takes longer than the spell's own time): not over
mob.getCurrentAction = function() return 30 end
check(xi.bots.dodge(tank, stT, you) == true and stT.dodge ~= nil, 'its time is up but the monster still casts: they stay out')
tick(D.LONGEST)
check(xi.bots.dodge(tank, stT, you) == false and stT.dodge == nil, 'a minute past its time: over whatever the monster does')
mob.getCurrentAction = nil
moves, told = {}, {}
mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
tick(8 + D.OVER + 1)
check(xi.bots.dodge(tank, stT, you) == false and stT.dodge == nil, 'a cast nobody ended is over by the clock when the monster casts no more')

-- no ground straight away: a little to one side
zone.bad = function(p) return p.x > 25 and math.abs(p.z) < 5 end
moves = {}
tick()
mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
tm = moveOf(2)
local far = tm and math.sqrt(tm.x ^ 2 + tm.z ^ 2) or 0
check(tm ~= nil and math.abs(far - D.RUN_TO) < 0.01 and math.abs(tm.z) > 5, string.format('no ground straight away: to one side, still 31 yalms out (%.1f, %.1f)', tm and tm.x or 0, tm and tm.z or 0))
zone.bad = nil
mob:fire('MAGIC_STATE_EXIT', spell(218, true, 25, 8000))
xi.bots.dodge(tank, stT, you)
xi.bots.dodge(mage, stM, you)

-- (2026-12-30, the first fight test: a White Mage stood still) the area says the spot is ground, but there is no way to it:
-- the next one is tried until the walk takes one
do
    local realMove, refused = BotMoveTo, 0
    BotMoveTo = function(id, x, y, z)
        if x > 25 and math.abs(z) < 20 then -- (straight away and 25 degrees to either side: no way)
            refused = refused + 1
            return false
        end

        return realMove(id, x, y, z)
    end
    moves = {}
    tick()
    mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
    tm = moveOf(2)
    check(tm ~= nil and refused >= 3 and math.abs(tm.z) >= 20 and math.abs(math.sqrt(tm.x ^ 2 + tm.z ^ 2) - D.RUN_TO) < 0.01,
        string.format('no way to the first three spots: the fourth is taken (%.1f, %.1f)', tm and tm.x or 0, tm and tm.z or 0))
    -- no way anywhere: it stays, its turn is still the run (its rules wait), and nothing breaks
    BotMoveTo = function() return false end
    moving[2] = nil
    stT.dodge = nil
    local realPrint2 = print
    print = function() end
    tick(3)
    check(xi.bots.dodge(tank, stT, you) == true and stT.dodge ~= nil and stT.dodge.spot == nil and stT.dodge.noWay == true, 'no way to any spot: it stays where it is, said once in the log')
    print = realPrint2
    BotMoveTo = realMove
    mob:fire('MAGIC_STATE_EXIT', spell(218, true, 25, 8000))
    xi.bots.dodge(tank, stT, you)
    xi.bots.dodge(mage, stM, you)
end

-- a dead member, a member in another area, the switch off
moves = {}
tank.alive = false
mage.zoneId = 101
tick()
xi.bots.dodge(tank, stT, you)
mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
check(#moves == 0, 'a dead member and one in another area do not run')
tank.alive, mage.zoneId = true, 100
mob:fire('MAGIC_STATE_EXIT', spell(218, true, 25, 8000))
D.command(you, 'off', say)
moves = {}
tick()
mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
check(#moves == 0 and xi.bots.dodge(tank, stT, you) == false and said[#said] == 'squadpanel:dodge|0', '!squad dodge off: nobody runs')
mob:fire('MAGIC_STATE_EXIT', spell(218, true, 25, 8000))

-- the order "dodgespells" for one member (alliance_calls.lua keeps it as a standing call)
local calls = { [3] = true }
xi.alliance = { call = function(member, key) return key == 'dodgespells' and calls[member:getID()] or nil end, AUTO = { dispellers = {} }, calls = { holdHateValue = function() end } }
check(D.capLine() == 'squadpanel:cap4|dodge1,allydispel1,allyhathate1', 'the cap line with the alliance words of the same day')
tick(D.STALE + 1)
xi.bots.dodge(tank, stT, you)
xi.bots.dodge(mage, stM, you)
moves = {}
mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
check(#moves == 1 and moves[1].id == 3, 'the order "dodgespells" for the mage alone: the mage runs, the tank stands')
mob:fire('MAGIC_STATE_EXIT', spell(218, true, 25, 8000))
xi.bots.dodge(mage, stM, you)

-----------------------------------
-- (2026-12-31, the owner) how far: Auto follows the spell, a number is a fixed distance, the order wins over the switch
-----------------------------------
do
    local function reset()
        mob:fire('MAGIC_STATE_EXIT', spell(900, true, 15, 6000))
        xi.bots.dodge(tank, stT, you)
        xi.bots.dodge(mage, stM, you)
        tank.x, tank.z, mage.x, mage.z = 4, 0, -15, 0
        moving, moves, told = {}, {}, {}
        tick(D.STALE + 1)
        xi.bots.dodge(tank, stT, you) -- (their watch on the monster again)
        xi.bots.dodge(mage, stM, you)
    end

    -- what each wants: the old saved form (true) and the switch are Auto, a number is itself, neither is nothing
    calls = {}
    xi.alliance.call = function(member, key) return key == 'dodgespells' and calls[member:getID()] or nil end
    check(D.wanted(mage, you) == nil, 'no order, the switch off: it does not run')
    calls[3] = true
    check(D.wanted(mage, you) == 'auto', 'a plain "dodgespells" (as a plan saved before there were distances has it) is Auto')
    calls[3] = 25
    check(D.wanted(mage, you) == 25 and D.wanted(tank, you) == nil, '"dodgespells 25" for the mage: 25 for it, nothing for the tank')
    D.command(you, 'on', say)
    check(D.wanted(mage, you) == 25 and D.wanted(tank, you) == 'auto', 'the switch on as well: the order wins for the mage, the tank goes by the switch (Auto)')
    calls[3] = 99
    check(D.wanted(mage, you) == D.FIXED[2], 'a number out of range is held to the most (30)')
    calls = {}

    -- Auto, by the numbers: radius + how far the one it is cast on stands from the monster + 2
    check(D.auto({ radius = 15, reach = 3 }, mage) == 20, 'Auto: a 15 yalm spell on a tank 3 yalms from the monster: 20 yalms')
    check(D.auto({ radius = 15, reach = 6.4 }, mage) == 24, 'Auto: the same on a tank 6.4 yalms from a large monster: 24 yalms')
    check(D.auto({ radius = 15 }, mage) == 20 and D.auto({ radius = 20, reach = 3 }, mage) == 25, 'Auto: the tank\'s distance not known: 3; a 20 yalm spell: 25')
    check(D.auto({ radius = 22, reach = 3 }, mage) == D.RUN_TO and D.auto({ radius = 25, reach = 3 }, mage) == D.RUN_TO and D.auto({ radius = 30, reach = 3 }, mage) == D.RUN_TO,
        'Auto: from 26 yalms on it is 31, out of the cast\'s reach (the 25 and 30 yalm Meteors of the game)')
    check(D.auto({ radius = 15, reach = 3, named = true }, mage) == D.RUN_TO, 'Auto: a spell named in D.SPELLS (Meteor) is 31 whatever its radius')
    check(D.auto({ radius = 0 }, mage) == D.RUN_TO and D.auto({}, mage) == D.RUN_TO, 'Auto: no radius to read: 31')
    check(D.auto({ radius = 15, reach = 3, target = 3 }, mage) == D.RUN_TO and D.auto({ radius = 15, reach = 3, target = 3 }, nil) == 20,
        'Auto: the member the spell is cast on cannot leave its area: 31, where the cast is interrupted')
    check(D.farAt(31) == D.SAFE + 1 and D.farAt(20) == 19, 'far enough: past 29.5 for 31, a yalm short of its spot otherwise')

    -- a 15 yalm spell, Auto for both (the switch): the mage 15 yalms out runs to 21 (the tank stands 4 from it), the tank
    -- (the one it is cast on) to 31; the player is told 21
    reset()
    mob:fire('MAGIC_START', tank, spell(900, true, 15, 6000))
    local mm, tm = moveOf(3), moveOf(2)
    check(mm ~= nil and math.abs(mm.x + 21) < 0.01 and tm ~= nil and math.abs(tm.x - D.RUN_TO) < 0.01,
        string.format('Auto, a 15 yalm spell: the mage to 21 yalms, the tank it is cast on to 31 (%.1f, %.1f)', mm and mm.x or 0, tm and tm.x or 0))
    check(told[1] == 'King Behemoth starts casting Big one: run! (21 yalms from it)', 'the player is told how far Auto asks: ' .. tostring(told[1]))

    -- a member that stands far enough when the cast starts is not held: no walk, no holds, its usual turn
    reset()
    mage.x = -22
    xi.bots.dodge(mage, stM, you)
    mob:fire('MAGIC_START', tank, spell(900, true, 15, 6000))
    check(moveOf(3) == nil and mage.vars.GAMBIT_PULLING == 0 and mage.vars.SQUAD_DODGE_RUN == 0, 'far enough already (22 of 21): not sent anywhere, nothing held')
    tick()
    check(xi.bots.dodge(mage, stM, you) == false and mage.vars.GAMBIT_PULLING == 0 and xi.bots.dodge(tank, stT, you) == true, 'its turn is its usual one (it cures on); the tank runs')
    mage.x = -16 -- (its usual turn took it closer)
    tick()
    check(xi.bots.dodge(mage, stM, you) == true and moveOf(3) ~= nil and mage.vars.GAMBIT_PULLING == clock + D.HOLD, 'it came closer during the cast: now it runs')
    mage.x = -21
    moving[3] = nil
    tick()
    check(xi.bots.dodge(mage, stM, you) == true and mage.vars.GAMBIT_PULLING == clock + D.HOLD, 'one that had to run waits out there until the cast is over')

    -- a fixed distance: the mage by its order (25, also for Meteor), the tank by the switch (Auto: 31)
    reset()
    calls[3] = 25
    mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
    mm, tm = moveOf(3), moveOf(2)
    check(mm ~= nil and math.abs(mm.x + 25) < 0.01 and tm ~= nil and math.abs(tm.x - D.RUN_TO) < 0.01,
        string.format('Meteor: the mage with "dodgespells 25" to 25 yalms, the tank by the switch to 31 (%.1f, %.1f)', mm and mm.x or 0, tm and tm.x or 0))
    check(told[1] == 'King Behemoth starts casting Meteor: run! (more than 29 yalms from it)', 'the player is told Meteor\'s own distance')
    mage.x = -24.5
    moving[3] = nil
    tick()
    local n = #moves
    check(xi.bots.dodge(mage, stM, you) == true and #moves == n, '24.5 of 25 yalms: it is there and waits')

    -- the order changes during the cast: a new spot
    calls[3] = 30
    tick()
    check(xi.bots.dodge(mage, stM, you) == true and moveOf(3) ~= nil and math.abs(moveOf(3).x + 30) < 0.01, 'the order changed to 30 during the cast: it goes on to 30')

    -- the order alone, the switch off: only the mage
    reset()
    D.command(you, 'off', say)
    calls[3] = 20
    moves = {}
    mob:fire('MAGIC_START', tank, spell(900, true, 15, 6000))
    check(moveOf(3) ~= nil and math.abs(moveOf(3).x + 20) < 0.01 and moveOf(2) == nil, 'the switch off, "dodgespells 20" for the mage: the mage to 20, the tank stands')
    reset()
    calls = {}

    -- (review) a spell the monster casts on itself or on another monster is nothing to run from
    D.command(you, 'on', say)
    reset()
    mob:fire('MAGIC_START', mob, spell(900, true, 25, 8000))
    check(#moves == 0 and D.castOf(900) == nil and D.runsFrom(spell(218, true, 25, 8000), mob) == false and D.runsFrom(spell(218, true, 25, 8000), tank) == true,
        'a wide spell on the monster itself (a cure, a buff): nobody runs')

    -- (review) what nobody needs any more goes: the watches, the casts, the lines, the choices
    mob:fire('MAGIC_START', tank, spell(218, true, 25, 8000))
    mob:fire('MAGIC_STATE_EXIT', spell(218, true, 25, 8000))
    xi.bots.dodge(tank, stT, you)
    xi.bots.dodge(mage, stM, you)
    check(next(D.watch) ~= nil and next(D.told) ~= nil and next(D.cache) ~= nil, 'after a fight the tables hold entries')
    tick(D.LONGEST + D.SWEEP + 20)
    D.sweepAt = 0
    D.sweep()
    check(next(D.watch) == nil and next(D.told) == nil and next(D.cache) == nil and next(D.casts) == nil, 'a while later they are empty again')
    D.command(you, 'off', say)
    moves, told = {}, {}
end

-- the answer to the switch stays under the 150 bytes a chat line takes
do
    local lines = {}
    D.command(you, 'on', function(_, text) lines[#lines + 1] = text end)
    D.command(you, 'off', function(_, text) lines[#lines + 1] = text end)
    local longest = 0
    for _, line in ipairs(lines) do
        longest = math.max(longest, #line)
    end

    check(longest < 150 and lines[1]:find('Meteor: 31 yalms', 1, true) ~= nil, 'the answers are under 150 bytes (' .. longest .. '), and say Meteor\'s distance')
end

-- how far a tank gets in the cast, by the numbers of the code (bots.cpp g_runYalmsPerSec 5.0 at speed 50; Meteor 8 s)
do
    local speed, cast = 5.0, 8
    local needs = (D.SAFE - 6) / speed -- (a tank about 6 yalms from the middle of a large monster)
    check(needs < cast - 2, string.format('at normal speed the tank needs %.1f s of the %d s cast to pass %.1f yalms (2 s and more to spare)', needs, cast, D.SAFE))
    check((D.SAFE - 6) / (speed * 0.5) > cast, 'with its speed halved (Gravity, weighed down) it does not: said in the notes')
end

-- an error inside never stops a member's turn
local realTurn, realPrint = D.turn, print
D.turn = function() error('boom') end
print = function() end
check(xi.bots.dodge(tank, stT, you) == false, 'an error: the turn goes on as usual')
print = realPrint
D.turn = realTurn

os.time = realTime
print(string.format('test_squad_dodge: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
