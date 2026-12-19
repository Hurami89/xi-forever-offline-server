-- The call/death timer (2026-12-19, the owner's call/death timer decisions): modules/custom/lua/call_timer.lua, the town
-- clear (late/call_timer_town.lua), its use in squad_recruits.lua (R.call, the fall wait), bots.lua (backReady, the dead
-- branch's way back, an offline friend's log in), alliance_form.lua (summon), squad.lua (Classic keeps its own timer) and
-- the Dynamis re-entry rule (late/dynamis_squad_mates.lua, Q1). A fixed clock, stand-ins for the game; no server, no
-- database.
--   luajit test_call_death_timer.lua <server root>
local SERVER = assert(arg[1], 'usage: test_call_death_timer.lua <server root>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
local passed, failed = 0, 0
local realPrint = print
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

print = function() end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from, 1, true), name .. ': start not found')
    local _, b = text:find(to, a, true)
    assert(b, name .. ': end not found')
    return text:sub(a, b)
end

local clock = 1000000
os.time = function()
    return clock
end

local STATE = string.format('%s/test_call_death_timer_state.lua', os.getenv('TEMP') or '.')
local function clean()
    for _, ending in ipairs({ '', '.bak', '.tmp' }) do
        os.remove(string.format('%s%s', STATE, ending))
    end
end

clean()

-- ---------------------------------------------------------------- the world
local cfg = { min = 5 }
package.preload['modules/custom/lua/squad_config'] = function() return { call_cooldown_min = cfg.min } end

local people, offline, cards = {}, {}, {} -- online characters; offline characters' vars; [bot id] = { mate, owner }
local CITY, FIELD = 230, 100

local function character(id, name, zone)
    local e = { id = id, name = name, zone = zone, vars = {}, engaged = false, hate = false, hp = 1000, party = {}, alliance = {} }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getObjType() return 1 end
    function e:getZoneID() return self.zone end
    function e:getZone()
        local town = self.zone == CITY
        return { getTypeMask = function() return town and 1 or 0 end }
    end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:isEngaged() return self.engaged end
    function e:hasEnmity() return self.hate end
    function e:getHP() return self.hp end
    function e:isDead() return self.hp == 0 end
    function e:isAlive() return self.hp > 0 end
    function e:getParty() return self.party end
    function e:getPartyWithTrusts() return self.party end
    function e:getAlliance() return #self.alliance > 0 and self.alliance or self.party end
    function e:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
    function e:printToPlayer() end
    function e:getPreviousZone() return self.prev or 0 end
    e.locals = {}
    function e:getLocalVar(k) return self.locals[k] or 0 end
    function e:setLocalVar(k, v) self.locals[k] = v end
    people[id] = e
    return e
end

function GetPlayerByID(id) return people[id] end
function BotIsBot(id) return id >= 16000000 end
function GetCharVar(id, k) return (offline[id] or {})[k] or 0 end
function SetCharVar(id, k, v)
    offline[id] = offline[id] or {}
    offline[id][k] = v
end

xi = {
    objType = { PC = 1, TRUST = 4 },
    msg = { channel = { SYSTEM_3 = 29 } },
    zoneType = { CITY = 1 },
    v2 = {
        member = {
            cardOf = function(e)
                local id = type(e) == 'number' and e or e:getID()
                local c = cards[id]
                if c then
                    return c.mate, c.owner
                end
                return nil
            end,
            heldBy = function(e)
                local id = type(e) == 'number' and e or e:getID()
                return cards[id] and cards[id].owner or nil
            end,
        },
    },
}

local T = require('modules/custom/lua/call_timer')
check(xi.callTimer == T, 'call_timer.lua is xi.callTimer')
local function setTimer(min)
    cfg.min = min
    T.forget()
end

local you = character(21, 'You', FIELD)
local MATE = { mate = 7 }

-- ---------------------------------------------------------------- 1. the later of the last call and the fall
check(T.seconds(you) == 300 and T.baseSeconds() == 300, 'the launcher\'s 5 minutes')
check(T.left(you, MATE) == 0, 'never called, never fell: no wait')
T.noteCall(you, MATE)
local left, why = T.left(you, MATE)
check(left == 300 and why == 'wait' and you.vars.SQUAD_CALLED_7 == clock, 'called: 5 minutes, kept as SQUAD_CALLED_<mate> on you')
clock = clock + 100
T.noteFall(you, MATE)
check(T.left(you, MATE) == 300 and you.vars.SQUAD_FELL_7 == clock, 'called, then it fell 100 s later: 5 minutes from the fall')
clock = clock + 299
check(T.left(you, MATE) == 1, '... 1 s before the end')
clock = clock + 1
left, why = T.left(you, MATE)
check(left == 0 and why == nil and you.vars.SQUAD_FELL_7 == 0, 'the wait is over: it may come, and the fall is forgotten')
you.vars.SQUAD_CALLED_7 = 0
T.noteFall(you, MATE)
clock = clock + 200
T.noteCall(you, MATE)
check(T.left(you, MATE) == 300, 'fell, then called 200 s later: 5 minutes from the call')

-- ---------------------------------------------------------------- 2. a Raise ends the fall part only
you.vars.SQUAD_CALLED_7, you.vars.SQUAD_FELL_7 = 0, 0
T.noteCall(you, MATE)
clock = clock + 50
T.noteFall(you, MATE)
T.raised(you, MATE)
check(T.left(you, MATE) == 250 and you.vars.SQUAD_FELL_7 == 0, 'raised: the call part runs on (250 s), the fall part ends')
you.vars.SQUAD_CALLED_7 = 0

-- ---------------------------------------------------------------- 3. the fight rule, at 0 minutes too
setTimer(0)
T.noteFall(you, MATE)
you.engaged = true
left, why = T.left(you, MATE)
check(why == 'fight' and left >= 1, 'timer 0, you fight: a fallen one still waits for the end of the fight')
check(T.line(you, MATE, 'Zelda'):find('until it is over', 1, true) ~= nil, '... and is told so')
you.engaged = false
you.hate = true
check(select(2, T.left(you, MATE)) == 'fight', 'a monster has you on its list: a fight too')
you.hate = false
check(T.left(you, MATE) == 0 and you.vars.SQUAD_FELL_7 == 0, 'timer 0, the fight is over: no wait')
T.noteCall(you, MATE)
you.engaged = true
check(T.left(you, MATE) == 0, 'the fight rule is for a fallen one only: a dismissed one comes at timer 0 mid-fight')
you.engaged = false

-- ---------------------------------------------------------------- 4. whose fight counts
local body = character(16000020, 'Zelda', FIELD)
local bot = character(16000030, 'Hollow', FIELD)
local pt2 = character(16000040, 'Pt2', FIELD)
local far = character(16000041, 'Far', FIELD + 1)
cards[body.id] = { mate = 7, owner = you.id }
you.party = { you, body, bot }
you.alliance = { you, body, bot, pt2, far }
T.noteFall(you, MATE)
for _, who in ipairs({ { body, 'a squadmate\'s body' }, { bot, 'a bot player' }, { pt2, 'a member of party 2 of the alliance' } }) do
    who[1].engaged = true
    check(select(2, T.left(you, MATE)) == 'fight', string.format('%s fights in your area: a fight', who[2]))
    who[1].engaged = false
end

far.engaged = true
check(select(2, T.left(you, MATE)) ~= 'fight', 'an alliance member fighting in another area: no fight here')
far.engaged = false
you.vars.SQUAD_FELL_7 = 0
check(T.who(you, body).mate == 7 and T.who(you, bot).bot == bot.id, 'a body\'s times are its squad row\'s, a bot player\'s its own')

-- (review) back by any way: its fall is over; an old fall of one that never came back holds a fight only so long
T.noteFall(you, MATE)
T.arrived(you, body)
you.engaged = true
check(you.vars.SQUAD_FELL_7 == 0 and T.left(you, MATE) == 0, 'it came back (T.arrived): a later fight does not hold it')
T.noteFall(you, MATE)
clock = clock + T.FIGHT_HOLD_S + 1
check(select(2, T.left(you, MATE)) ~= 'fight', 'a fall older than T.FIGHT_HOLD_S whose wait is over: no fight rule')
you.engaged = false
you.vars.SQUAD_FELL_7 = 0

-- (review) a member that logged in dead lies with the fall it logged out with: no new fall
body.locals[T.DEAD_IN] = 1
you.vars.SQUAD_FELL_7 = clock - 5000
T.noteFall(you, body, clock)
check(you.vars.SQUAD_FELL_7 == clock - 5000, 'logged in dead: its old fall is kept, even with its wait over')
you.vars.SQUAD_FELL_7 = 0
T.noteFall(you, MATE, clock, body)
check(you.vars.SQUAD_FELL_7 == 0, '... and none is written when it had none')
body.locals[T.DEAD_IN] = 0
T.noteFall(you, body, clock)
check(you.vars.SQUAD_FELL_7 == clock, 'once it stood again, a fall is a fall')
you.vars.SQUAD_FELL_7 = 0

-- ---------------------------------------------------------------- 5. Iron, Steel, Silver: 2 minutes after a fall at least
for mode = 1, 6 do
    you.vars['[HC]Mode'] = mode
    you.vars.SQUAD_FELL_7 = 0
    T.noteFall(you, MATE)
    local floor = (mode >= 1 and mode <= 3) and 120 or 0
    check(T.left(you, MATE) == floor, string.format('timer 0, [HC]Mode %d: %d s after a fall', mode, floor))
end

you.vars['[HC]Mode'] = 2
you.vars.SQUAD_FELL_7 = 0
you.zone = CITY
T.noteFall(you, MATE)
check(T.left(you, MATE) == 120, 'Steel in a town: the 2 minutes hold')
for _, case in ipairs({ { perma = 1, floor = 120 }, { perma = 0, floor = 0 } }) do
    you.vars['[HC]Mode'], you.vars['[HC]Perma'], you.vars.SQUAD_FELL_7 = 4, case.perma, 0
    T.noteFall(you, MATE)
    check(T.left(you, MATE) == case.floor, string.format('Randomized, [HC]Perma %d: %d s after a fall (permadeath falls like Silver)', case.perma, case.floor))
end

you.vars['[HC]Perma'] = 0
you.zone = FIELD
you.vars['[HC]Mode'], you.vars.SQUAD_FELL_7 = 0, 0
setTimer(5)

-- ---------------------------------------------------------------- 6. towns: no timer
T.noteCall(you, MATE)
you.zone = CITY
check(T.seconds(you) == 0 and T.left(you, MATE) == 0, 'in a town a call goes at once')
check(T.baseSeconds() == 300, '... the launcher\'s value is unchanged (a bot\'s job trip)')
you.zone = FIELD
check(T.left(you, MATE) == 300, 'back in the field: the timer applies again')

-- ---------------------------------------------------------------- 7. entering a town ends every running timer
local onGameIn = nil
Module = { new = function() return { addOverride = function(_, name, fn) if name == 'xi.player.onGameIn' then onGameIn = fn end end } end }
package.preload['modules/module_utils'] = function() return true end
super = function() return nil end
assert(loadfile(string.format('%s/modules/custom/late/call_timer_town.lua', SERVER)))()
check(type(onGameIn) == 'function', 'call_timer_town.lua wraps xi.player.onGameIn')

local MATE2, RECRUIT = 8, 16000050 -- a squad row out of the party; a recruit that is offline
local classicOnly = false
function GetSquad() return { { id = 7, slot = 1, name = 'Zelda' }, { id = MATE2, slot = 2, name = 'Ayame' } } end
xi.recruits = {
    loadState = function() return { [body.id] = { owner = you.id, mate = 7 }, [RECRUIT] = { owner = you.id, mate = 0 } } end,
    comesNew = function() return not classicOnly end,
}
local function stampAll(fell)
    you.vars.SQUAD_CALLED_7, you.vars.SQUAD_FELL_7 = clock, fell
    you.vars['SQUAD_CALLED_' .. MATE2] = clock
    bot.vars['[Bot]CalledAt'], bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock, fell, clock + 300
    offline[RECRUIT] = { ['[Bot]CalledAt'] = clock, ['[Bot]BackAt'] = clock + 300 }
end

stampAll(clock)
onGameIn(you, false, true)
check(you.vars.SQUAD_CALLED_7 == clock, 'zoning in the field: nothing ends')
you.zone = CITY
onGameIn(you, false, true)
check(you.vars.SQUAD_CALLED_7 == 0 and you.vars.SQUAD_FELL_7 == 0 and you.vars['SQUAD_CALLED_' .. MATE2] == 0,
    'into a town: every squad row\'s call and fall times end')
check(bot.vars['[Bot]CalledAt'] == 0 and bot.vars['[Bot]FellAt'] == 0 and bot.vars['[Bot]BackAt'] == 0,
    '... and those of a bot player in your party (its way back too)')
check(offline[RECRUIT]['[Bot]CalledAt'] == 0 and offline[RECRUIT]['[Bot]BackAt'] == 0, '... and of a recruit that is offline')
you.zone = FIELD
you.vars['[HC]Mode'] = 1
stampAll(clock - 30)
you.zone = CITY
onGameIn(you, true, false)
check(you.vars.SQUAD_CALLED_7 == 0 and you.vars.SQUAD_FELL_7 == clock - 30, 'Iron, logging in in a town: the calls end, the fall wait stays')
check(bot.vars['[Bot]FellAt'] == clock - 30 and bot.vars['[Bot]BackAt'] == clock - 30 + 120,
    '... a fallen bot player comes at the end of its 2 minutes')
you.vars['[HC]Mode'] = 0
classicOnly = true
stampAll(clock)
onGameIn(you, false, true)
check(you.vars.SQUAD_CALLED_7 == clock and you.vars.SQUAD_FELL_7 == clock, 'Classic squadmates keep their own timers (Q9)')
classicOnly = false
-- (the owner) a job-change trip's way back is no call/death timer: a town leaves it (bot_job_request.lua marks it)
bot.vars['[Bot]BackAt'], bot.vars['[Bot]JobTrip'] = clock + 200, clock + 200
onGameIn(you, false, true)
check(bot.vars['[Bot]BackAt'] == clock + 200, 'into a town: a bot\'s job-change trip goes on')
-- a member that logs in dead is marked: its fall stays the one it logged out with
local corpse = character(16000070, 'Corpse', FIELD)
corpse.hp = 0
onGameIn(corpse, true, false)
check(corpse.locals[T.DEAD_IN] == 1, 'a bot that logs in dead is marked (T.DEAD_IN)')
corpse.hp, corpse.locals = 1000, {}
onGameIn(corpse, false, true)
check((corpse.locals[T.DEAD_IN] or 0) == 0, '... not one that changes areas, nor one alive')
people[corpse.id] = nil
you.zone = FIELD
for k in pairs(you.vars) do you.vars[k] = 0 end
bot.vars, body.vars = {}, {}

-- ---------------------------------------------------------------- 8. a bot player you invite: travel time (bots.lua backReady)
local botsSrc = readAll(string.format('%s/modules/custom/lua/bots.lua', SERVER))
xi.bots = {}
assert(loadstring(cut(botsSrc, 'xi.bots.backReady = function(bot, leader)', '\nend\n', 'backReady')))()
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars['[Bot]BackAt'] == clock + 300 and bot.vars['[Bot]CalledAt'] == clock,
    'invited in the field from another area: it arrives after the timer ([Bot]BackAt), its call noted')
check(xi.bots.backReady(bot) == false, '... the zone follow waits')
clock = clock + 20
check(T.arrive(you, bot.id, FIELD + 5) == 'travel' and bot.vars['[Bot]BackAt'] == clock - 20 + 300, 'the same call tried again: its way is not longer')
clock = clock + 280
check(xi.bots.backReady(bot) == true and bot.vars['[Bot]BackAt'] == 0, '... and comes after 5 minutes')
check(T.arrive(you, bot.id, FIELD) == 'walk' and bot.vars['[Bot]BackAt'] == 0, 'in your area: it walks over, no timer (Q4)')
you.zone = CITY
bot.vars['[Bot]BackAt'] = clock + 100
check(T.arrive(you, bot.id, FIELD + 5) == 'town' and bot.vars['[Bot]BackAt'] == 0, 'you are in a town: at once')
-- (review) Iron: a bot that fell 30 s ago and is invited again from a town still waits its 2 minutes from the fall
you.vars['[HC]Mode'] = 1
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock - 30, clock + 270
check(T.arrive(you, bot.id, FIELD + 5) == 'town' and bot.vars['[Bot]BackAt'] == clock - 30 + 120, 'Iron, invited in a town 30 s after a fall: 2 minutes from the fall')
bot.vars['[Bot]FellAt'] = clock - 200
T.arrive(you, bot.id, FIELD + 5)
check(bot.vars['[Bot]BackAt'] == 0, 'Iron, the 2 minutes are over: at once')
you.vars['[HC]Mode'], bot.vars['[Bot]FellAt'] = 0, 0
you.zone = FIELD
check(T.arrive(you, RECRUIT, FIELD + 5) == 'travel' and offline[RECRUIT]['[Bot]BackAt'] == clock + 300,
    'an offline one: its way back is written while it is offline')

-- (soak J4) the game's own party invite (bots.cpp asks xi.bots.onInvite): the same travel rule
local told = {}
local onInvite = assert(loadstring(string.format([[
local tell, tele, state = ...
%s
return xi.bots.onInvite]], cut(botsSrc, 'xi.bots.onInvite = function(bot, inviterName)', '\nend\n', 'onInvite'))))(
    function(_, text) told[#told + 1] = text end, nil, {})
local answers = {}
BotAnswerInvite = function(id, yes) answers[#answers + 1] = yes end
function GetPlayerByName(name) return name == 'You' and you or nil end
bot.timer = function() end
bot.vars = {}
bot.zone = FIELD + 5
onInvite(bot, 'You')
check(answers[1] == true and bot.vars['[Bot]BackAt'] == clock + 300 and told[1] ~= nil and told[1]:find('on the way: about 5 min 00 s', 1, true) ~= nil,
    'a party invite in the field from another area: it accepts and travels 5 minutes, you are told')
bot.vars, told = {}, {}
bot.zone = FIELD
onInvite(bot, 'You')
check((bot.vars['[Bot]BackAt'] or 0) == 0 and #told == 0, 'a party invite in your area: it walks over')
you.zone = CITY
bot.zone = FIELD + 5
onInvite(bot, 'You')
check((bot.vars['[Bot]BackAt'] or 0) == 0, 'a party invite in a town: at once')
you.zone, bot.zone, bot.vars = FIELD, FIELD, {}

-- a fallen bot player: the fight rule (Q3). Its player is found through its party (call_timer.lua T.playerOf)
bot.party = you.party
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock - 1000, 0
you.engaged = true
check(xi.bots.backReady(bot) == false, 'a fallen bot player does not come while you fight, its time over or not')
you.engaged = false
check(xi.bots.backReady(bot) == true and bot.vars['[Bot]FellAt'] == 0, 'the fight is over: it comes')
local realLeft, asked = T.left, 0
T.left = function(...) asked = asked + 1 return realLeft(...) end
you.engaged = true
check(xi.bots.backReady(bot) == true and asked == 0, 'no fall on its timer: the fight is not even asked about')
you.engaged = false
T.left = realLeft
-- (final soak J2) it took its Home Point while its player relogged (no leader: no [Bot]BackAt written): its fall still holds it
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock - 60, 0
check(xi.bots.backReady(bot) == false, 'fallen 1 min ago, no [Bot]BackAt (Home Point during a relog): it still waits')
clock = clock + 241
check(xi.bots.backReady(bot) == true, '... and comes once its 5 minutes from the fall are over')
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock + 500, 0
check(xi.bots.backReady(bot) == true, 'a fall stamped in the future (a clock that went back): never stuck')
you.zone = CITY
bot.vars['[Bot]FellAt'] = clock - 10
check(xi.bots.backReady(bot) == true, 'you are in a town: no fall wait')
-- (final soak J3) a town ends its way back here too: at the zone-in the town clear cannot see the bots of the party yet
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock - 10, clock + 110
check(xi.bots.backReady(bot) == true and bot.vars['[Bot]BackAt'] == 0, 'you are in a town, its Home Point wait runs: it comes at once')
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = 0, clock + 200
check(xi.bots.backReady(bot) == true and bot.vars['[Bot]BackAt'] == 0, 'you are in a town, its travel time runs: it comes at once')
you.vars['[HC]Mode'] = 1
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock - 10, clock + 110
check(xi.bots.backReady(bot) == false and bot.vars['[Bot]BackAt'] == clock + 110, 'Iron, in a town: its 2 minutes from the fall still hold')
you.vars['[HC]Mode'] = 0
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'], bot.vars[T.BOT_TRIP] = 0, clock + 200, clock + 200
check(xi.bots.backReady(bot) == false, 'in a town: a job-change trip goes on')
you.zone = FIELD
bot.vars['[Bot]BackAt'], bot.vars[T.BOT_TRIP] = clock + 200, 0
check(xi.bots.backReady(bot) == false, 'in the field: its travel time holds')
-- (review) Iron, in a town, its Home Point taken during a relog (no [Bot]BackAt): its 2 minutes from the fall hold, then end
you.zone, you.vars['[HC]Mode'] = CITY, 1
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'], bot.vars[T.BOT_TRIP] = clock - 60, 0, 0
check(xi.bots.backReady(bot) == false, 'Iron, in a town, no [Bot]BackAt: its 2 minutes from the fall still hold')
clock = clock + 61
check(xi.bots.backReady(bot) == true, '... and it comes once the 2 minutes are over')
you.vars['[HC]Mode'] = 0
-- (review) co-op: the town rule asks the player it follows, not the first player of its party
local other = character(22, 'Other', FIELD)
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = 0, clock + 200
check(xi.bots.backReady(bot, other) == false and bot.vars['[Bot]BackAt'] == clock + 200,
    'co-op: you are in a town, the player it follows is in the field: its travel time holds')
check(xi.bots.backReady(bot, you) == true, '... and when the one it follows is in the town, it comes at once')
-- (soak, co-op) its fall too is asked of the player it follows: the first player of its party (you, in the field) does not
-- hold it at its Home Point when the one it follows is in a town
you.zone, other.zone = FIELD, CITY
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock - 20, clock + 100
check(xi.bots.backReady(bot, other) == true and bot.vars['[Bot]BackAt'] == 0,
    'co-op: fallen 20 s ago, the player it follows is in a town, you are in the field: it comes at once')
bot.vars['[Bot]FellAt'], bot.vars['[Bot]BackAt'] = clock - 20, clock + 100
check(xi.bots.backReady(bot, nil) == false, '... without a followed player: its party\'s first player (you, in the field) holds it')
bot.vars = {}
-- (review) co-op, alliances off: your own members follow another player (the party leader), but their keeper is you.
-- Iron: your squadmate fell 20 s ago (its fall on its squad row, on you); the player it follows entered a town, whose
-- town clear wiped the body's own stamp: Iron's 2 minutes from the fall still hold it
local prevMin = T.baseSeconds() / 60
setTimer(0)
you.zone, other.zone, you.vars['[HC]Mode'] = FIELD, CITY, 1
you.vars.SQUAD_FELL_7 = clock - 20
body.vars['[Bot]FellAt'], body.vars['[Bot]BackAt'] = 0, clock + 10
check(xi.bots.backReady(body, other) == false, 'co-op, Iron: your squadmate follows a player in a town: your 2 minutes from its fall hold it')
clock = clock + 101
check(xi.bots.backReady(body, other) == true, '... and it comes once they are over')
-- your recruited bot (no squad row: its fall is its own) with the timer at 0: Iron's floor is yours, not the other player's
local recruit = character(16000050, 'Recruit', FIELD)
cards[recruit.id] = { owner = you.id }
other.zone = FIELD
recruit.vars['[Bot]FellAt'], recruit.vars['[Bot]BackAt'] = clock - 20, clock - 20
check(xi.bots.backReady(recruit, other) == false, 'co-op, Iron, timer 0: your recruit that follows another player waits your 2 minutes')
you.vars['[HC]Mode'] = 0
check(xi.bots.backReady(recruit, other) == true, '... not Iron: timer 0, it comes')
-- the player it follows fights: a fallen member does not come into that fight, whoever its keeper is
recruit.vars['[Bot]FellAt'], recruit.vars['[Bot]BackAt'] = clock - 20, 0
other.engaged = true
check(xi.bots.backReady(recruit, other) == false, 'co-op: the player it follows fights: your fallen recruit waits')
other.engaged = false
-- not Iron, your squadmate's fall still runs on you, and the player it follows is in a town: it comes (the town rule)
you.vars.SQUAD_FELL_7, other.zone = clock - 20, CITY
setTimer(5)
check(xi.bots.backReady(body, other) == true, 'co-op: your squadmate follows a player in a town: no fall wait there')
you.vars.SQUAD_FELL_7, other.zone = 0, FIELD
-- (review 2) the player it follows fights: only within T.FIGHT_HOLD_S of the fall, as T.left's own fight rule
body.vars['[Bot]FellAt'], body.vars['[Bot]BackAt'] = clock - 7200, 0
other.engaged = true
check(xi.bots.backReady(body, other) == true, 'co-op: a fall two hours old is not held by the fight of the player it follows')
other.engaged = false
-- (review) one rule everywhere: your town ends your timers, also for a member that follows another player; asked twice,
-- so a hold that only lasts one think is caught
you.zone, other.zone = CITY, FIELD
you.vars.SQUAD_FELL_7, body.vars['[Bot]FellAt'], body.vars['[Bot]BackAt'] = clock - 20, 0, 0
check(xi.bots.backReady(body, other) == true and xi.bots.backReady(body, other) == true,
    'co-op: you in a town, it follows a player in the field: your town ended its wait (twice the same)')
-- and the other way round, held until its fall wait is over, think after think
you.zone, other.zone, you.vars['[HC]Mode'] = FIELD, CITY, 1
you.vars.SQUAD_FELL_7, body.vars['[Bot]FellAt'], body.vars['[Bot]BackAt'] = clock - 20, 0, 0
check(xi.bots.backReady(body, other) == false and xi.bots.backReady(body, other) == false,
    'co-op, Iron: it follows a player in a town, you in the field: your 2 minutes hold it, think after think')
you.zone, other.zone, you.vars['[HC]Mode'], you.vars.SQUAD_FELL_7 = FIELD, FIELD, 0, 0
-- (review 1) back with the player it follows: its fall ends on your squad row too (bots.lua's arrival asks its owner)
check(botsSrc:find('pcall(xi.callTimer.arrived, owner, bot)', 1, true) ~= nil, 'the arrival also ends the fall on its owner\'s squad row')
T.arrived(you, body)
check(you.vars.SQUAD_FELL_7 == 0, '... T.arrived on its owner clears SQUAD_FELL_<mate>')
cards[recruit.id], recruit.vars, body.vars = nil, {}, {}
setTimer(prevMin)
you.zone = FIELD
bot.vars = {}

-- the dead branch: its way back counts from its fall; "release" no longer skips it (Q2)
local dead = cut(botsSrc, '        if st.releaseNow then\n', '            BotHomepoint(id)\n', 'dead branch')
local release = assert(loadstring(string.format([[
local bot, st, leader, id, wait = ...
local since = st.deadAt
%s
            return 'home'
        end
        return 'waits'
]], dead)))
BotHomepoint = function() end
bot.vars['[Bot]FellAt'] = clock - 100 -- (noted when it fell)
check(release(bot, { releaseNow = true, releaseBack = true, deadAt = clock - 100 }, you, bot.id, math.huge) == 'home' and
    bot.vars['[Bot]BackAt'] == clock - 100 + 300, 'released after a wipe: back 5 minutes after its fall, not at once')
check(bot.vars[T.HOME_TRIP] == 1, 'its trip to its Home Point is flagged (the Dynamis rule)')
bot.vars['[Bot]FellAt'] = 0
release(bot, { releaseNow = true, deadAt = clock - 100 }, you, bot.id, math.huge)
check(bot.vars['[Bot]BackAt'] == 0, 'its fall ended meanwhile (a town): no wait, the clear is not undone')
setTimer(0)
you.vars['[HC]Mode'] = 3
bot.vars['[Bot]FellAt'] = clock - 10
release(bot, { releaseNow = true, deadAt = clock - 10 }, you, bot.id, math.huge)
check(bot.vars['[Bot]BackAt'] == clock - 10 + 120, 'Silver, timer 0: 2 minutes after its fall')
you.vars['[HC]Mode'] = 0
setTimer(5)
bot.vars = {}

-- an offline friend invited in the field logs in where it was (bots.lua wakeBeside without the alliance module)
local placed, logins = {}, {}
local wakeBeside = assert(loadstring(string.format('%s\nreturn wakeBeside', cut(botsSrc, 'local function wakeBeside(player, id)', '\nend\n', 'wakeBeside'))))()
BotList = function() return { [RECRUIT] = { name = 'Rest', online = false, zone = FIELD + 3 } } end
BotPlace = function(id, zone) placed[#placed + 1] = zone end
BotLogin = function(id) logins[#logins + 1] = id return true end
xi.v2.pace = { beside = function() return 1, 2, 3 end }
check(wakeBeside(you, RECRUIT) == true and #placed == 0 and logins[1] == RECRUIT, 'in the field: it logs in where it was (no place beside you)')
you.zone = CITY
wakeBeside(you, RECRUIT)
check(placed[1] == CITY and #logins == 2, 'in a town: beside you, as before')
you.zone = FIELD
check(botsSrc:find('pcall(xi.callTimer.arrive, leader, id, bot:getZoneID())', 1, true) ~= nil, 'bots.lua joinAskedParty: the joined bot travels by the timer')
local formSrc = readAll(string.format('%s/modules/custom/lua/alliance_form.lua', SERVER))
check(formSrc:find('xi.callTimer.arrive(controller, id, bot ~= nil and bot:getZoneID() or row.zone)', 1, true) ~= nil,
    'alliance_form.lua summon: a line-up\'s bot player in the field travels the same way')
check(formSrc:find('if not who.untimed and not xi.callTimer.inTown(controller) then', 1, true) ~= nil,
    'alliance_form.lua summon: a member put back at a log in (who.untimed) is neither delayed nor charged')
check(formSrc:find("controller:setCharVar(string.format('SQUAD_FELL_%d', recruit.mate), 0)", 1, true) == nil,
    'alliance_form.lua F.releaseFallen no longer ends a squadmate\'s fall wait (Q2)')

-- ---------------------------------------------------------------- 9. squad_recruits.lua: calls, mate-0 recruits, the fall
local MATE_ROW = { id = 7, slot = 1, name = 'Zelda', race = 6, face = 3, mjob = 5, sjob = 3, jobs = { [5] = { level = 30, exp = 0 } } }
function GetSquad() return { MATE_ROW } end
local online = {}
function BotList()
    return { [body.id] = { online = online[body.id] == true, name = 'Zelda' }, [RECRUIT] = { online = online[RECRUIT] == true, name = 'Rest' } }
end
function BotLogin() return true end
function BotLogout() return true end
function BotJoinParty() return true end
function BotLeaveParty() end
for _, name in ipairs({ 'modules/custom/v2/member', 'modules/custom/v2/pace', 'modules/custom/v2/party' }) do
    package.preload[name] = function() return true end
end

local said = {}
you.printToPlayer = function(_, text) said[#said + 1] = text end
local function lastSaid(text)
    return tostring(said[#said] or ''):find(text, 1, true) ~= nil
end

people[body.id], people[RECRUIT] = nil, nil
cards[body.id] = nil
xi.recruits = { STATE_PATH = STATE }
xi.squad = { MAX_SLOTS = 18, alliancesOn = function() return false end, plansOn = function() return false end }
xi.settings = { main = {}, map = {} }
xi.zoneMisc, xi.zone = {}, {}
xi.v2.member.perk = function() return true end
assert(loadfile(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER)))()
local R = xi.recruits
R.newBodies = function() return true end
local state = R.loadState()
state[body.id] = { owner = you.id, at = 1, out = 0, name = 'Zelda', mj = 5, ml = 30, sj = 1, sl = 15, ws = {}, mate = 7, built = 1,
    off = 0, snap = '', rec = 1, mn = 'Zelda', lk = 6 * 256 + 3 }
state[RECRUIT] = { owner = you.id, at = 1, out = 0, name = 'Rest', mj = 1, ml = 30, sj = 0, sl = 0, ws = {}, mate = 0, built = 1, off = 0 }
offline[RECRUIT] = {}

you.vars.SQUAD_CALLED_7 = clock - 10
R.call(you, tostring(body.id), true)
check(state[body.id].out == 0 and lastSaid('not ready to come out yet: 4 min 50 s left'), 'a squadmate called 10 s ago: it waits')
you.zone = CITY
R.call(you, tostring(body.id), true)
check(state[body.id].out == 1 and you.vars.SQUAD_CALLED_7 == clock, 'in a town: it comes at once, its call noted')
you.zone = FIELD
state[body.id].out = 0
you.vars.SQUAD_CALLED_7 = 0
R.call(you, tostring(body.id), false)
check(state[body.id].out == 1 and you.vars.SQUAD_CALLED_7 == 0, 'brought back by the game (a town\'s edge, off a mount): untimed, no stamp')
state[body.id].out = 0

R.call(you, 'Rest', true)
check(state[RECRUIT].out == 1 and offline[RECRUIT]['[Bot]CalledAt'] == clock, 'a recruited bot player (mate 0): its call noted on itself (Q7)')
state[RECRUIT].out = 0
clock = clock + 60
R.call(you, 'Rest', true)
check(state[RECRUIT].out == 0 and lastSaid('Rest is not ready to come out yet: 4 min 00 s left.'), '... and it waits as a squadmate does')
clock = clock + 240
offline[RECRUIT]['[Bot]FellAt'] = clock - 10
you.engaged = true
R.call(you, 'Rest', true)
check(state[RECRUIT].out == 0 and lastSaid('fell in this fight'), 'a fallen recruited bot player: not while you fight')
you.engaged = false
R.call(you, 'Rest', true)
check(state[RECRUIT].out == 0 and lastSaid('still recovering from the last fight'), '... then the call/death timer from its fall')
clock = clock + 300
R.call(you, 'Rest', true)
check(state[RECRUIT].out == 1 and offline[RECRUIT]['[Bot]FellAt'] == 0, '... then it comes')

-- the fall of a body, and one that logged out dead (R.noteFall)
local zelda = character(body.id, 'Zelda', FIELD)
people[body.id] = nil
zelda.hp = 0
local r = {}
you.vars.SQUAD_FELL_7 = clock - 100
R.chargeFall = function() end
R.noteFall(zelda, you, state[body.id], r)
check(you.vars.SQUAD_FELL_7 == clock - 100, 'logged out dead and in again dead: the same fall, its wait goes on')
zelda.hp, r = 1000, { fell = { zone = FIELD, x = 0, z = 0 } }
R.returnFall = function() end
R.noteFall(zelda, you, state[body.id], r)
check(you.vars.SQUAD_FELL_7 == 0, 'up where it fell (a Raise): the fall part ends')
you.vars.SQUAD_FELL_7 = clock - 1000
zelda.hp, r = 0, {}
R.noteFall(zelda, you, state[body.id], r)
check(you.vars.SQUAD_FELL_7 == clock, 'an old fall whose wait is over: a new fall')

-- held at its Home Point while the timer runs from its fall (R.heldAfterFall)
zelda.hp, zelda.zone = 1000, FIELD + 9
you.vars.SQUAD_FELL_7 = clock - 100
check(R.heldAfterFall(zelda, you, state[body.id], clock) == true and zelda.vars['[Bot]BackAt'] == clock + R.HOLD_STEP_S,
    'at its Home Point 100 s after its fall: held')
clock = clock + 200
check(R.heldAfterFall(zelda, you, state[body.id], clock) == false, '... 5 minutes after its fall: it comes')
-- (review) at timer 0 a fallen one is still held while you fight
setTimer(0)
you.vars.SQUAD_FELL_7 = clock - 10
you.engaged = true
check(R.heldAfterFall(zelda, you, state[body.id], clock) == true, 'timer 0, you fight: held at its Home Point')
you.engaged = false
check(R.heldAfterFall(zelda, you, state[body.id], clock) == false, 'timer 0, the fight is over: it comes')
setTimer(5)

-- (review) called while it lies fallen in your party: its wait, not "with you already"
function BotList()
    return { [body.id] = { online = true, name = 'Zelda' }, [RECRUIT] = { online = online[RECRUIT] == true, name = 'Rest' } }
end
people[body.id] = zelda
zelda.hp, zelda.zone, zelda.party = 0, FIELD, { you, zelda }
you.party = { you, zelda }
zelda.getPartyLeader = function() return you end
you.vars.SQUAD_FELL_7 = clock - 10
state[body.id].out = 1
R.call(you, tostring(body.id), true)
check(lastSaid('still recovering from the last fight'), 'called while it lies in your party: you are told its wait')
people[body.id], zelda.hp, you.vars.SQUAD_FELL_7, state[body.id].out = nil, 1000, 0, 0

-- (review) a log in does not end a running fall wait: the log-in pass places it beside you only when it may come
local recruitsSrc = readAll(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER))
check(recruitsSrc:find('local okW, waiting = pcall(fallWait, owner, e, id)\n            if not (okW and waiting ~= nil) then\n                place(id, owner)', 1, true) ~= nil,
    'squad_recruits.lua: one that still waits after a fall logs in where it is')

-- (review) a squadmate whose enlistment is refused comes as a Trust: the Classic call timer still holds it
local enlist = R.enlist
R.enlist = function() return false end
local ROW2 = { id = 9, slot = 2, name = 'Ayame', race = 1, face = 1, mjob = 1, sjob = 0, jobs = { [1] = { level = 30, exp = 0 } } }
you.vars.SQUAD_CALLED_9 = clock - 10
check(R.callMate(you, ROW2, true) == true and lastSaid('Ayame is not ready to come out yet: 4 min 50 s left.'), 'Trust after a refused enlistment: its call timer holds')
you.vars.SQUAD_CALLED_9 = 0
check(R.callMate(you, ROW2, true) == false, '... over: it comes as a Trust (squad.lua callMate)')
R.enlist = enlist
you.vars.SQUAD_FELL_7 = 0

-- ---------------------------------------------------------------- 10. Classic keeps its own call timer and fall wait (Q9)
local squadSrc = readAll(string.format('%s/modules/custom/lua/squad.lua', SERVER))
local classic = assert(loadstring(string.format([[
local function say(player, text) player:printToPlayer(text) end
local function isSummoned() return false end
local trusts = 0
local function callMate(player, mate, opts) trusts = trusts + 1 return { trust = true } end
%s
%s
%s
return callWithCooldown, function() return trusts end]], cut(squadSrc, 'local function callCooldownSec()', '\nend\n', 'callCooldownSec'),
    cut(squadSrc, 'local function cooldownLeft(', '\nend\n', 'cooldownLeft'), cut(squadSrc, 'local function callWithCooldown(', '\nend\n', 'callWithCooldown'))))
local callClassic, trustCount = classic()
xi.recruits = { comesNew = function() return false end }
you.zone = CITY
you.vars.SQUAD_CALLED_7 = clock - 10
callClassic(you, MATE_ROW)
check(trustCount() == 0 and lastSaid('not ready to come out yet'), 'Classic: its call timer as before, in a town too')
you.vars.SQUAD_CALLED_7 = 0
callClassic(you, MATE_ROW)
check(trustCount() == 1 and you.vars.SQUAD_CALLED_7 == clock, 'Classic: called, its timer starts')
xi.recruits = { comesNew = function() return true end }
you.vars.SQUAD_CALLED_7 = clock
callClassic(you, MATE_ROW)
check(trustCount() == 2, 'New: squad.lua\'s own check is skipped (R.call alone decides)')
you.zone = FIELD
assert(loadstring(cut(squadSrc, 'xi.squad.fallenWaitSeconds = function()', '\nend\n', 'fallenWaitSeconds')))()
check(squadSrc:find('tonumber(xi.settings.main.SQUAD_FALLEN_WAIT_MIN)', 1, true) ~= nil and
    squadSrc:find('tonumber(xi.settings.main.SQUAD_FALLEN_RECALL)', 1, true) ~= nil, 'Classic: its fall wait still reads its own two settings')
xi.settings.main.SQUAD_FALLEN_WAIT_MIN = 3
check(xi.squad.fallenWaitSeconds() == 180, 'Classic: SQUAD_FALLEN_WAIT_MIN, not the call/death timer')

-- ---------------------------------------------------------------- 11. Dynamis: a member that walked out with you (Q1)
local overrides = {}
Module = { new = function() return { addOverride = function(_, name, fn) overrides[name] = fn end } end }
local DYNA, START = 186, 777000
local serverVars = { [string.format('[DYNA]StartTime_%d', DYNA)] = START }
function GetServerVariable(k) return serverVars[k] or 0 end
xi.dynamis = { dynaInfoEra = { [DYNA] = {} } }
super = function() return -1 end
assert(loadfile(string.format('%s/modules/custom/late/dynamis_squad_mates.lua', SERVER)))()
local zoneIn, gameIn = overrides['xi.dynamis.zoneOnZoneInEra'], overrides['xi.player.onGameIn']
check(type(zoneIn) == 'function' and type(gameIn) == 'function', 'dynamis_squad_mates.lua wraps zone in and game in')
local walker = character(16000060, 'Walker', FIELD)
walker.prev = DYNA
local entered = string.format('[DYNA]EnteredRun_%d', DYNA)
local leftKey = string.format('[DYNA]LeftRun_%d', DYNA)
you.party = { you, walker }
you.alliance = {}
walker.party = you.party
gameIn(walker, false, true)
check(walker.vars[leftKey] == START, 'zoned out of the run alive, beside its player: marked')
walker.zone, walker.vars[entered] = DYNA, START
zoneIn(walker, FIELD)
check(walker.vars[entered] == START and walker.vars[leftKey] == 0, 'back into the run, timer 5: the era\'s re-entry rule applies, the mark is used up')
walker.vars[leftKey] = START
setTimer(0)
zoneIn(walker, FIELD)
check(walker.vars[entered] == 0, 'timer 0: spared (#166)')
setTimer(5)
walker.zone, walker.vars = FIELD, {}
gameIn(walker, true, false)
check((walker.vars[leftKey] or 0) == 0, 'a log in (it was dismissed inside): not marked')
walker.vars[T.HOME_TRIP] = 1 -- (bots.lua sets it as it sends a fallen one to its Home Point)
gameIn(walker, false, true)
check((walker.vars[leftKey] or 0) == 0 and walker.vars[T.HOME_TRIP] == 0, 'at its Home Point after a fall: not marked, the flag used up')
walker.vars = {}
walker.zone = FIELD + 4
gameIn(walker, false, true)
check((walker.vars[leftKey] or 0) == 0, 'its player is elsewhere: not marked')
walker.zone = DYNA
walker.vars[entered] = START
zoneIn(walker, FIELD)
check(walker.vars[entered] == 0, 'an unmarked body: spared, as #165 / #166')

-- (soak) an invited bot player arriving outside: its party is not linked again yet; the player it played with is its
-- brain's (bots.lua st.withName), or it is looked at again a few seconds later
local guest = character(16000080, 'Guest', FIELD)
guest.prev = DYNA
local brains = {}
xi.bots = { state = function(id) return brains[id] end }
local later = {}
guest.timer = function(self, ms, fn) later[#later + 1] = fn end
brains[guest.id] = { withName = 'You' }
gameIn(guest, false, true)
check(guest.vars[leftKey] == START, 'an invited bot player with no party linked yet: its player from its brain, marked')
guest.vars, brains[guest.id] = {}, nil
gameIn(guest, false, true)
check((guest.vars[leftKey] or 0) == 0 and #later == 1, 'no player found at all: looked at again later')
guest.party = { you, guest }
later[1](guest)
check(guest.vars[leftKey] == START, '... and marked then, its party linked again')
guest.zone, guest.vars[entered] = DYNA, START
zoneIn(guest, FIELD)
check(guest.vars[entered] == START and guest.vars[leftKey] == 0, 'an invited bot player back into the run: the re-entry rule, as its player')

clean()
realPrint(string.format('test_call_death_timer: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
