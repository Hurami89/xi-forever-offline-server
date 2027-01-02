-- (2026-12-05: "the blackmage, rdm, brd, whm can sleep the aggro") bots_sleep.lua: who sleeps an add, with what,
-- re-sleeps, resists, immunities, area sleeps. Stand-in bots and monsters.
--   luajit test_bots_sleep.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_sleep.lua <server root>')
local passed, failed = 0, 0
local function check(c, l, d) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, d ~= nil and ('  -- ' .. tostring(d)) or '', '\n') end end

xi = { bots = {} }
local casts = {}
BotCast = function(id, spell, target) casts[#casts + 1] = { id = id, spell = spell, target = target:getID() } end
local S = dofile(ROOT .. '/modules/custom/lua/bots_sleep.lua')

local JOB = { WAR = 1, WHM = 3, BLM = 4, RDM = 5, PLD = 7, DRK = 8, BRD = 10 }
local nextId = 0
local function ent(t)
    nextId = nextId + 1
    local e = { id = nextId, x = t.x or 0, z = t.z or 0, zone = 103, name = t.name or ('E' .. nextId), alive = true,
                job = JOB[t.job or 'WAR'], lvl = t.lvl or 60, sjob = JOB[t.sub or ''] or 0, slvl = t.slvl or 0, mp = t.mp or 200,
                spells = t.spells or {}, effects = {}, immune = t.immune or 0 }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getPos() return { x = self.x, y = 0, z = self.z } end
    function e:getZoneID() return self.zone end
    function e:isAlive() return self.alive end
    function e:getMainJob() return self.job end
    function e:getMainLvl() return self.lvl end
    function e:getSubJob() return self.sjob end
    function e:getSubLvl() return self.slvl end
    function e:getMP() return self.mp end
    function e:hasSpell(s) return self.spells[s] == true end
    function e:hasStatusEffect(id) return self.effects[id] ~= nil end
    function e:getStatusEffect(id)
        local left = self.effects[id]
        if not left then return nil end
        return { getTimeRemaining = function() return left * 1000 end }
    end
    e.recast = {}
    function e:hasRecast(kind, s) return kind == 1 and self.recast[s] == true end
    function e:hasImmunity(flag) return (self.immune % (flag * 2)) >= flag end
    return e
end
local function knows(...) local t = {} for _, s in ipairs({ ... }) do t[s] = true end return t end
local ALL = knows(253, 259, 273, 274, 376, 463, 98)
local SLEEP, SLEEP2, SLEEPGA, HORDE, FOE, REPOSE = 253, 259, 273, 376, 463, 98

local T = 1000
local function reset() casts = {}; S.reset(); T = T + 100 end

-- 1. who: a Black Mage before a Red Mage, a Bard, a White Mage
reset()
local whm = ent({ job = 'WHM', spells = ALL, x = 5 })
local brd = ent({ job = 'BRD', spells = ALL, x = 5 })
local rdm = ent({ job = 'RDM', spells = ALL, x = 5 })
local blm = ent({ job = 'BLM', spells = ALL, x = 5 })
local main = ent({ name = 'Crab', x = -10 }) -- (20 yalms from the add)
local add = ent({ name = 'Goblin', x = 10 })
local who, sp = S.pick({ whm, brd, rdm, blm }, add, main, {}, T)
check(who == blm and sp.id == SLEEP2, 'a Black Mage sleeps first, with Sleep II', who and who.name)
who = S.pick({ whm, brd, rdm }, add, main, {}, T)
check(who == rdm, '... then a Red Mage')
who, sp = S.pick({ whm, brd }, add, main, {}, T)
check(who == brd and sp.id == FOE, '... then a Bard (Foe Lullaby)')
who, sp = S.pick({ whm }, add, main, {}, T)
check(who == whm and sp.id == REPOSE, '... then a White Mage that knows Repose')
local whmNoRepose = ent({ job = 'WHM', spells = knows(1), x = 5 })
check(S.pick({ whmNoRepose }, add, main, {}, T) == nil, '... a White Mage without Repose (the era) cannot')

-- 2. levels, MP, range, support job
local lowBlm = ent({ job = 'BLM', lvl = 15, spells = ALL, x = 5 })
check(S.pick({ lowBlm }, add, main, {}, T) == nil, 'a level 15 Black Mage has no Sleep yet (20)')
local dryBlm = ent({ job = 'BLM', mp = 10, spells = ALL, x = 5 })
check(S.pick({ dryBlm }, add, main, {}, T) == nil, 'a Black Mage with 10 MP cannot')
local farBlm = ent({ job = 'BLM', spells = ALL, x = 40 })
check(S.pick({ farBlm }, add, main, {}, T) == nil, 'a Black Mage 30 yalms from the add cannot')
local whmBlm = ent({ job = 'WHM', sub = 'BLM', slvl = 20, spells = knows(SLEEP, SLEEP2), x = 5 }) -- (no Repose: the era)
who, sp = S.pick({ whmBlm }, add, main, {}, T)
check(who == whmBlm and sp.id == SLEEP, 'a WHM/BLM20 sleeps with its support job\'s Sleep')
who = S.pick({ whmBlm, ent({ job = 'BRD', spells = ALL, x = 5 }) }, add, main, {}, T)
check(who and who.job == JOB.BRD, '... after a main-job Bard')

-- 3. immunities: dark-immune -> lullaby; both -> nobody
local undead = ent({ name = 'Ghoul', x = 10, immune = 0x1000 })
who, sp = S.pick({ blm, brd }, undead, main, {}, T)
check(who == brd and sp.kind == 'light', 'immune to dark sleep: the Bard lulls it')
check(S.pick({ blm }, undead, main, {}, T) == nil, '... a Black Mage alone cannot')

-- 4. area sleeps: two adds together and the target far: Sleepga; the target close: one at a time
local add2 = ent({ name = 'Goblin2', x = 14 })
local who4, sp4, reach4 = S.pick({ blm }, add, main, { add, add2 }, T)
check(who4 == blm and sp4.aoe and sp4.kind == 'dark' and #reach4 == 2, 'two adds together, the target 13+ away: Sleepga (II) on both', sp4 and sp4.name)
local mainClose = ent({ name = 'Crab2', x = 4 })
local _, sp5 = S.pick({ blm }, add, mainClose, { add, add2 }, T)
check(sp5 and not sp5.aoe, '... the target too close: a single Sleep (it would sleep the target too)')
local _, sp6 = S.pick({ ent({ job = 'BRD', spells = ALL, x = 5 }) }, add, main, { add, add2 }, T)
check(sp6 and sp6.id == HORDE, '... a Bard: Horde Lullaby')

-- 5. turn: an add is slept, the target is not, the caster is busy for a while
reset()
local h = {}
local blmA = ent({ job = 'BLM', spells = ALL, x = 5 })
local crab = ent({ name = 'Crab', x = -10 })
local gob = ent({ name = 'Goblin', x = 10 })
local n = S.turn(h, { blmA }, { crab, gob }, crab, T)
check(n == 1 and casts[1].target == gob.id and casts[1].spell == SLEEP2, 'turn: the add is slept, not the target')
check(S.held(h, gob, T + 1) and not S.held(h, crab, T + 1), '... the add is held while the sleep is on its way')
n = S.turn(h, { blmA }, { crab, gob }, crab, T + 1)
check(n == 0, '... no second cast while it is on its way')

-- 6. it landed: held; re-slept 6 s before it wakes
gob.effects[19] = 80
check(S.held(h, gob, T + 10), 'asleep: held')
n = S.turn(h, { blmA }, { crab, gob }, crab, T + 10)
check(n == 0, '... nothing to do while it sleeps')
gob.effects[19] = 5
n = S.turn(h, { blmA }, { crab, gob }, crab, T + 85)
check(n == 1 and casts[#casts].target == gob.id, '... re-slept with 5 s left')

-- 7. resisted: tried again (the next sleeper free), and after 3 casts (2 retries) it is fought
reset()
h = {}
gob.effects = {}
local rdmA = ent({ job = 'RDM', spells = ALL, x = 5 })
S.turn(h, { blmA, rdmA }, { crab, gob }, crab, T)
check(casts[1] and casts[1].id == blmA.id, 'resist: first the Black Mage')
S.turn(h, { blmA, rdmA }, { crab, gob }, crab, T + 2)
check(#casts == 1, '... not again before the sleep had time to land')
S.turn(h, { blmA, rdmA }, { crab, gob }, crab, T + 7)
check(#casts == 2, '... still awake after 6 s: cast again', #casts)
S.turn(h, { blmA, rdmA }, { crab, gob }, crab, T + 14)
check(#casts == 3 and not h.cc[gob.id].fight, '... the second retry', #casts)
for k = 3, 8 do S.turn(h, { blmA, rdmA }, { crab, gob }, crab, T + 7 * k) end
check(#casts == 3, '... and no more', #casts)
check(h.cc[gob.id].fight == true and not S.held(h, gob, T + 100), '... after 3 casts that did not hold: it is fought', h.cc[gob.id].tries)

-- 8. the target dies: the slept add becomes the target, out of the book
reset()
h = {}
gob.effects = { [2] = 50 }
h.cc = { [gob.id] = { tries = 1, castAt = T } }
S.turn(h, { blmA }, { gob }, gob, T + 1)
check(h.cc[gob.id] == nil, 'the add is the party\'s target now: no longer held')

-- 9. a sleeper that is casting or silenced is passed over
reset()
local busyBlm = ent({ job = 'BLM', spells = ALL, x = 5 })
xi.bots.isCasting = function(b) return b == busyBlm end
local silent = ent({ job = 'BLM', spells = ALL, x = 5 })
silent.effects[6] = 30
who = S.pick({ busyBlm, silent, rdmA }, add, main, {}, T)
check(who == rdmA, 'a Black Mage casting, one silenced: the Red Mage sleeps')
xi.bots.isCasting = nil

-- 10. one add, two sleepers: one cast only
reset()
h = {}
gob.effects = {}
S.turn(h, { blmA, rdmA }, { crab, gob }, crab, T)
check(#casts == 1, 'one add, two sleepers: one cast')

-- 11. (2026-12-27) on recast: no try, and none counted; another sleeper steps in; ready again: the retry
reset()
h = {}
S.turn(h, { rdmA }, { crab, gob }, crab, T)
for _, s in ipairs({ 253, 259, 273, 274 }) do rdmA.recast[s] = true end
for k = 7, 29 do S.turn(h, { rdmA }, { crab, gob }, crab, T + k) end
check(#casts == 1 and h.cc[gob.id].tries == 1, 'on recast: it does not try, nothing is counted', h.cc[gob.id].tries)
check(not S.held(h, gob, T + 20), '... and the add is not held meanwhile: whoever it is on fights it')
S.turn(h, { rdmA, blmA }, { crab, gob }, crab, T + 30)
check(casts[2] and casts[2].id == blmA.id, '... a Black Mage with it ready steps in')
rdmA.recast = {}
S.turn(h, { rdmA }, { crab, gob }, crab, T + 40)
check(casts[3] and casts[3].id == rdmA.id, '... ready again: it retries')

-- 12. a sleep that held to its end is no failed try: a long fight keeps its add asleep
reset()
h = {}
for k = 0, 5 do
    gob.effects = {}
    S.turn(h, { blmA }, { crab, gob }, crab, T + 100 * k)
    gob.effects = { [2] = 50 }
    S.turn(h, { blmA }, { crab, gob }, crab, T + 100 * k + 10)
    gob.effects = { [2] = 4 }
    S.turn(h, {}, { crab, gob }, crab, T + 100 * k + 56) -- (no sleeper free: it wakes)
end
check(#casts == 6 and not h.cc[gob.id].fight, 'slept six times to the end: still put to sleep', #casts)
gob.effects = {}

io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
