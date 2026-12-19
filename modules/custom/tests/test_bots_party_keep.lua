-----------------------------------
-- Stand-in tests for modules/custom/lua/bots_party_keep.lua (2026-12-19, the owner's decision: "If someone logs out with
-- their bots in the field, they should log back in and keep their bots present in the party if possible."): the bot
-- players of a player's party are saved as char vars, written only when the party changed, and brought back at the next
-- log in (not a change of area, not inside a Mog House or a battlefield), untimed, with one line. The real file is loaded
-- on a small model of the game's parties (BotJoinParty, BotLeaveParty, BotLogin as bots.cpp has them). No game needed.
--   luajit test_bots_party_keep.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_bots_party_keep.lua <server root>')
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

package.path = root .. '/?.lua;' .. package.path

-----------------------------------
-- the game, as far as the file asks it
-----------------------------------
local PC = 1
local clock = 1000
local world = {}  -- [char id] = character in the world
local roster = {} -- [bot id] = { name, online }: BotList
local chars = {}  -- [char id] = character, online or not
local held = {}   -- [bot id] = owner id: squadmates (xi.v2.member.heldBy)
local writes = 0
local joined = {} -- bot ids joined by xi.bots.joinBack
local summoned = {}

xi =
{
    objType = { PC = PC },
    msg = { channel = { SYSTEM_3 = 121 } },
    effect = { LEAVEGAME = 3 },
    v2 =
    {
        pace = { beside = function(_, leader) local pos = leader:getPos() return pos.x + 1, pos.y, pos.z + 1 end },
        member = { heldBy = function(id) return held[type(id) == 'number' and id or id:getID()] end },
    },
    bots = {},
}

function GetSystemTime()
    return clock
end

function BotIsBot(id)
    return roster[id] ~= nil
end

function BotList()
    return roster
end

function GetPlayerByID(id)
    return world[id]
end

local placed = {}
function BotPlace(id, zone)
    chars[id].zone = zone
    placed[id] = zone
end

function GetCharVar(id, name)
    return chars[id] ~= nil and chars[id].charVars[name] or 0
end

function BotLogin(id)
    roster[id].online = true
    world[id] = chars[id]
    return true
end

local function leaveParty(e)
    local p = e.party
    if p == nil then
        return false
    end

    for i = #p.members, 1, -1 do
        if p.members[i] == e then
            table.remove(p.members, i)
        end
    end

    e.party = nil
    if p.leader == e then
        p.leader = p.members[1]
    end

    return true
end

local leaves = 0
function BotLeaveParty(id)
    leaves = leaves + 1
    return leaveParty(chars[id])
end

function BotJoinParty(id, headId)
    local e, head = chars[id], world[headId]
    if e == nil or head == nil or world[id] == nil or e.party ~= nil then
        return false
    end

    if head.party == nil then
        head.party = { leader = head, members = { head } }
    end

    if head.party.leader ~= head or #head.party.members + (head.trusts or 0) >= 6 then
        return false
    end

    head.party.members[#head.party.members + 1] = e
    e.party = head.party
    return true
end

-- bots.lua xi.bots.joinBack, as far as the party goes (its own steps are checked in the source below)
xi.bots.joinBack = function(id, player)
    if not BotJoinParty(id, player:getID()) then
        return false
    end

    joined[#joined + 1] = id
    return true
end

local function character(id, name, isBot, online)
    local e = { id = id, name = name, charVars = {}, zone = 100, alive = true, told = {}, effects = {}, pos = { x = 0, y = 0, z = 0, rot = 0 } }
    chars[id] = e
    if isBot then
        roster[id] = { name = name, online = online ~= false }
    end

    if online ~= false then
        world[id] = e
    end

    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getObjType() return PC end
    function e:getZoneID() return self.zone end
    function e:getPos() return self.pos end
    function e:setPos(x, y, z, rot, zone) self.zone = zone or self.zone end
    function e:isDead() return not self.alive end
    function e:isInMogHouse() return self.mog == true end
    function e:getBattlefield() return self.battlefield end
    function e:hasStatusEffect(effect) return self.effects[effect] == true end
    function e:getCharVar(key) return self.charVars[key] or 0 end
    function e:setCharVar(key, value)
        writes = writes + 1
        self.charVars[key] = value
    end

    function e:printToPlayer(text) self.told[#self.told + 1] = text end
    function e:getParty() return self.party and self.party.members or { self } end
    function e:getPartyWithTrusts()
        local out = {}
        for _, member in ipairs(self:getParty()) do
            out[#out + 1] = member
        end

        for _ = 1, self.trusts or 0 do
            out[#out + 1] = {}
        end

        return out
    end

    function e:getPartyLeader() return self.party and self.party.leader or nil end
    return e
end

local function told(e)
    local text = table.concat(e.told, ' | ')
    e.told = {}
    return text
end

local botIds = 21000000
local function bot(name, online)
    botIds = botIds + 1
    return character(botIds, name, true, online)
end

local function partyOf(e)
    local names = {}
    for _, member in ipairs(e:getParty()) do
        names[#names + 1] = member.name
    end

    return table.concat(names, ' ')
end

-- the log out: the player leaves the world and his party; the game logs every bot out 60 s later
local function logOut(player, bots)
    world[player.id] = nil
    leaveParty(player)
    for _, b in ipairs(bots or {}) do
        leaveParty(b)
        roster[b.id].online, world[b.id] = false, nil
    end
end

-- the log in: a new character object with the same id and the char vars the database kept
local function logIn(old, zoning)
    local e = character(old.id, old.name, false)
    e.charVars = old.charVars
    e.zone = old.zone
    return e
end

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new()
        return { addOverride = function(_, target, fn) overrides[target] = fn end }
    end

    return true
end

dofile(root .. '/modules/custom/lua/bots_party_keep.lua')
local K = xi.bots.partyKeep
check(type(K) == 'table' and type(K.tick) == 'function' and type(overrides['xi.player.onGameIn']) == 'function',
    'bots_party_keep.lua loads, xi.bots.partyKeep.tick and its onGameIn override')
setfenv(overrides['xi.player.onGameIn'], setmetatable({ super = function() end }, { __index = _G }))
local function onGameIn(player, zoning)
    overrides['xi.player.onGameIn'](player, false, zoning)
end

-- the online real players, as bots.lua's heartbeat lists them
local function ticks(n, ...)
    local players = { ... }
    for _ = 1, n do
        clock = clock + 1
        local list = {}
        for _, p in ipairs(players) do
            if world[p.id] == p then
                list[#list + 1] = p
            end
        end

        K.tick(list, clock)
    end
end

local function holds(ids, a, b)
    return (ids[1] == a and ids[2] == b) or (ids[1] == b and ids[2] == a)
end

local function saved(player)
    local ids = {}
    for n = 1, K.MAX do
        ids[n] = player:getCharVar(string.format(K.VAR, n))
    end

    return ids
end

-----------------------------------
-- saved: the party's bot players, written when the party changed and only then
-----------------------------------
local me = character(1, 'Sprinkles', false)
onGameIn(me, false)
local ann, bea, mate = bot('Ann'), bot('Bea'), bot('Matey')
held[mate.id] = me.id
BotJoinParty(ann.id, me.id)
BotJoinParty(bea.id, me.id)
BotJoinParty(mate.id, me.id)
ticks(2, me)
check(saved(me)[1] == 0, 'nothing is read while the party is being put together after the log in')
ticks(K.SETTLE_S, me)
local s = saved(me)
check(s[1] == ann.id and s[2] == bea.id and s[3] == 0, 'the two bot players are saved in party order, the squadmate is not')
writes = 0
ticks(5, me)
check(writes == 0, 'a second where nothing changed writes nothing: ' .. writes)
leaveParty(ann) -- (kicked)
ticks(1, me)
s = saved(me)
check(s[1] == bea.id and s[2] == 0, 'a kick drops it from the list')
check(writes == 2, 'only the places that changed are written: ' .. writes)
BotJoinParty(ann.id, me.id)
ticks(1, me)
check(saved(me)[2] == ann.id, 'a new invite is saved')
me.effects[xi.effect.LEAVEGAME] = true
leaveParty(bea)
ticks(1, me)
check(saved(me)[1] == bea.id, 'not during the /logout countdown')
me.effects[xi.effect.LEAVEGAME] = nil
BotJoinParty(bea.id, me.id)
ticks(1, me)
-- a change of area: the party is put together again; nothing is read meanwhile and nothing is brought
onGameIn(me, true)
local p = me.party
leaveParty(me)
ticks(2, me)
check(saved(me)[1] ~= 0 and K.players[me.id].due == nil, 'a change of area: the list stays, no restore is planned')
me.party = p
table.insert(p.members, 1, me)
p.leader = me
ticks(K.SETTLE_S, me)
-- another real player leads the party: its bots are not his
local host = character(2, 'Hoster', false)
onGameIn(host, false)
ticks(K.SETTLE_S + 1, host)
local hostParty = { leader = host, members = { host, me, ann } }
local mineBefore = me.party
host.party, me.party, ann.party = hostParty, hostParty, hostParty
ticks(1, me, host)
check(saved(me)[1] == 0 and saved(host)[1] == ann.id, 'in a party another real player leads, the bots are his: ' .. tostring(saved(host)[1]))
host.party, me.party, ann.party = nil, mineBefore, mineBefore
world[host.id] = nil
ticks(1, me)
s = saved(me)
check(s[1] == ann.id and s[2] == bea.id and s[3] == 0, 'back in his own party, his bots again (party order)')

-----------------------------------
-- the log out and the log in after the bots logged out (more than 60 s): back beside him, in his party, one line
-----------------------------------
local bees = { bea, ann, mate }
logOut(me, bees)
ticks(90)
local back = logIn(me)
held[mate.id] = back.id
onGameIn(back, false)
check(K.players[back.id].due ~= nil, 'the log in plans the restore')
ticks(1, back)
check(saved(back)[1] == ann.id and roster[bea.id].online == false, 'before the restore the empty party is not read, nobody comes yet')
joined = {}
ticks(K.LOGIN_WAIT, back)
check(roster[bea.id].online and roster[ann.id].online and placed[bea.id] == back.zone and placed[ann.id] == back.zone,
    'both log in beside him')
check(roster[mate.id].online == false, 'the squadmate is not brought here (its own tick does that)')
check(told(back) == '[Party] Back with you from your last session: Ann, Bea.', 'one line names them')
ticks(2, back)
check(bea.party == back.party and ann.party == back.party and back.party ~= nil and back.party.leader == back and #joined == 2,
    'and they are in his party again: ' .. partyOf(back))
ticks(K.AFTER_S + 2, back)
s = saved(back)
check(holds(s, ann.id, bea.id) and s[3] == 0, 'the list is read again after the restore: the same two')

-----------------------------------
-- a quick relog: the bots are still in the world, in a party of their own (a bot leads it); they leave it and join
-----------------------------------
me = back
world[me.id] = nil
leaveParty(me)
bea.party.leader = bea
ticks(20)
back = logIn(me)
onGameIn(back, false)
leaves = 0
ticks(K.LOGIN_WAIT + 4, back)
check(bea.party == back.party and ann.party == back.party and leaves >= 1, 'a quick relog: out of the bots\' own party, into his: ' .. partyOf(back))
told(back)
me = back
ticks(K.AFTER_S, me)

-----------------------------------
-- a server restart: the module's memory is gone, the char vars are kept
-----------------------------------
logOut(me, { bea, ann })
for id in pairs(K.players) do
    K.players[id] = nil
end

back = logIn(me)
onGameIn(back, false)
ticks(K.LOGIN_WAIT + 3, back)
check(bea.party == back.party and ann.party == back.party, 'after a restart they come back from the saved list: ' .. partyOf(back))
told(back)
me = back
ticks(K.AFTER_S, me)

-----------------------------------
-- not inside a Mog House or a battlefield: the restore waits until he is out
-----------------------------------
logOut(me, { bea, ann })
back = logIn(me)
back.mog = true
onGameIn(back, false)
ticks(K.LOGIN_WAIT + 5, back)
check(roster[bea.id].online == false and K.players[back.id].due ~= nil and holds(saved(back), ann.id, bea.id), 'in his Mog House: nobody comes, the list is kept')
back.mog = false
back.battlefield = {}
onGameIn(back, true) -- (out of the Mog House into a battlefield area)
ticks(3, back)
check(roster[bea.id].online == false, 'in a battlefield: nobody comes')
back.battlefield = nil
ticks(3, back)
check(bea.party == back.party and ann.party == back.party, 'out of both: they come')
told(back)
me = back
ticks(K.AFTER_S, me)

-----------------------------------
-- what is left out: a bot that is gone (retired), one that is a squadmate now, one that plays with another player,
-- no room in the party
-----------------------------------
local cid = bot('Cid')
BotJoinParty(cid.id, me.id)
local dee = bot('Dee')
BotJoinParty(dee.id, me.id)
ticks(1, me)
check(#me:getParty() == 5, 'a party of five: ' .. partyOf(me))
logOut(me, { bea, ann, cid, dee })
roster[bea.id] = nil -- (retired: no bot player any more)
held[ann.id] = me.id -- (recruited as a squadmate)
local other = character(3, 'Otherone', false) -- (another real player took Cid into his party)
roster[cid.id].online, world[cid.id] = true, cid
other.party = { leader = other, members = { other, cid } }
cid.party = other.party
back = logIn(me)
back.trusts = 5 -- (his party is full by the time it comes)
onGameIn(back, false)
ticks(K.LOGIN_WAIT + 3, back)
local said = told(back)
check(said:find('Cid is playing with Otherone.', 1, true) ~= nil and said:find('No room in your party for Dee.', 1, true) ~= nil and
    said:find('Back with you', 1, true) == nil, 'who could not come is said: ' .. said)
check(cid.party == other.party and roster[dee.id].online == false and roster[ann.id].online == false, 'and nobody is taken or brought')
s = saved(back)
check(s[1] == 0, 'they are all dropped from the list: ' .. table.concat(s, ','))
held[ann.id] = nil

-----------------------------------
-- (2026-12-19, the owner's rule: a relog never charges a call/death timer, and never cancels one that runs) a bot whose
-- wait still runs ([Bot]BackAt ahead: invited in the field from another area, or at its Home Point after a fall) is not put
-- beside the player: it logs in where it was, or stays where it is, and joins; the zone follow brings it later
-----------------------------------
local walker = character(6, 'Walker', false)
walker.zone = 100
onGameIn(walker, false)
local far, home, near = bot('Farone'), bot('Homeone'), bot('Nearone')
for _, b in ipairs({ far, home, near }) do
    BotJoinParty(b.id, walker.id)
end

ticks(K.SETTLE_S + 1, walker)
far.zone, home.zone, near.zone = 200, 300, 200
far.charVars['[Bot]BackAt'] = os.time() + 300 -- (invited from another area: its travel time)
home.charVars['[Bot]BackAt'] = os.time() + 120 -- (at its Home Point after a fall)
logOut(walker, { home })
leaveParty(far)
leaveParty(near)
far.party = { leader = far, members = { far, near } } -- (still in the world: a quick relog, in a party of their own)
near.party = far.party
placed = {}
local walker2 = logIn(walker)
onGameIn(walker2, false)
ticks(K.LOGIN_WAIT + 4, walker2)
local wSaid = told(walker2)
check(roster[home.id].online and placed[home.id] == nil and home.zone == 300, 'a bot at its Home Point logs in where it was, not beside him')
check(far.zone == 200 and far.party == walker2.party and home.party == walker2.party,
    'one on its way from another area stays there; both join his party: ' .. partyOf(walker2))
check(far.charVars['[Bot]BackAt'] > os.time() and home.charVars['[Bot]BackAt'] > os.time(), 'their waits are left as they were')
check(near.zone == walker2.zone and near.party == walker2.party, 'one with no wait comes beside him as before')
check(wSaid:find('Back with you from your last session: Nearone.', 1, true) ~= nil and
    wSaid:find('still on the way to you: Farone, Homeone.', 1, true) ~= nil, 'the lines say which are on their way: ' .. wSaid)
-- the call/death timer (call_timer.lua) says wait, with no [Bot]BackAt: the same
logOut(walker2, { far, home, near })
far.charVars['[Bot]BackAt'], home.charVars['[Bot]BackAt'] = 0, 0
far.zone, near.zone = 200, 200
local asked = {}
xi.callTimer =
{
    left = function(player, id) asked[#asked + 1] = id return id == far.id and 90 or 0, id == far.id and 'wait' or nil end,
    fell = function(player, id) return id == far.id and os.time() - 10 or 0 end, -- (far fell: its wait runs)
}
placed = {}
local walker3 = logIn(walker2)
onGameIn(walker3, false)
ticks(K.LOGIN_WAIT + 4, walker3)
check(#asked > 0 and placed[far.id] == nil and far.zone == 200 and far.party == walker3.party, 'xi.callTimer: its fall wait runs: it logs in where it was and joins')
check(placed[near.id] == walker3.zone and placed[home.id] == walker3.zone, 'the others (timer 0) log in beside him')
told(walker3)
xi.callTimer = nil
-- the alliance's summon is asked with the same check (who.untimed): K.waitRunning answers it
far.charVars['[Bot]BackAt'] = os.time() + 60
check(K.waitRunning(walker3, far.id) == true and K.waitRunning(walker3, near.id) == false, 'K.waitRunning: a wait ahead, none')
far.charVars['[Bot]BackAt'] = os.time() - 5
check(K.waitRunning(walker3, far.id) == false, 'K.waitRunning: a wait that is over')
-- (second review) a call stamp alone is no wait: a bot called in his area (it walked over long ago) comes beside him; the
-- fall part and the fight are waits
xi.callTimer =
{
    left = function(player, id) return 90, 'wait' end, -- (every one has a call stamp running)
    fell = function(player, id) return id == home.id and os.time() - 30 or 0 end,
}
check(K.waitRunning(walker3, near.id) == false, 'K.waitRunning: the call part alone is no wait')
check(K.waitRunning(walker3, home.id) == true, 'K.waitRunning: the fall part is a wait')
xi.callTimer.left = function(player, id) return 1, 'fight' end
check(K.waitRunning(walker3, near.id) == true, 'K.waitRunning: a fallen one while the fight goes on')
xi.callTimer.left = function(player, id) return 90, 'wait' end
logOut(walker3, { far, home, near })
far.charVars['[Bot]BackAt'] = 0
far.zone, near.zone, home.zone = 200, 200, 300
placed = {}
local walker4 = logIn(walker3)
onGameIn(walker4, false)
ticks(K.LOGIN_WAIT + 4, walker4)
check(placed[near.id] == walker4.zone and placed[far.id] == walker4.zone and placed[home.id] == nil and home.zone == 300,
    'a quick relog: the ones with only a call stamp come beside him, the fallen one logs in where it was')
told(walker4)
xi.callTimer = nil
-- (second review) a waiting bot inside a battlefield is not taken out of it
logOut(walker4, { home })
far.charVars['[Bot]BackAt'] = os.time() + 300
leaveParty(far)
far.zone, far.battlefield = 200, {}
far.party = { leader = far, members = { far } }
local walker5 = logIn(walker4)
onGameIn(walker5, false)
ticks(K.LOGIN_WAIT + 4, walker5)
local bfSaid = told(walker5)
check(far.party ~= walker5.party and far.party ~= nil and far.party.leader == far and far.party.members[1] == far and
    bfSaid:find('Farone is inside a battlefield and cannot leave it now.', 1, true) ~= nil, 'a waiting bot in a battlefield stays in it: ' .. bfSaid)
check(saved(walker5)[1] ~= far.id and saved(walker5)[2] ~= far.id and saved(walker5)[3] ~= far.id, 'and it is dropped from the list')
far.battlefield = nil

-----------------------------------
-- nothing saved: the log in says nothing
-----------------------------------
local fresh = character(4, 'Fresh', false)
onGameIn(fresh, false)
ticks(K.LOGIN_WAIT + 2, fresh)
check(K.players[fresh.id].due == nil and #fresh.told == 0, 'nothing saved: no restore, no line')

-----------------------------------
-- alliances on: after the alliance's own restore; the run's pt1 is left to it; a bot comes through its summon, untimed
-----------------------------------
local lead = character(5, 'Leader', false)
onGameIn(lead, false)
local e1, e2 = bot('Eone'), bot('Etwo')
BotJoinParty(e1.id, lead.id)
BotJoinParty(e2.id, lead.id)
ticks(K.SETTLE_S + 1, lead)
logOut(lead, { e1, e2 })
local pending = true
xi.alliance =
{
    form =
    {
        wantedBy = { [e1.id] = lead.id },
        restorePending = function() return pending end,
        summon = function(player, who)
            summoned[#summoned + 1] = who
            return BotLogin(who.id)
        end,
    },
}
local lead2 = logIn(lead)
onGameIn(lead2, false)
ticks(K.LOGIN_WAIT + 3, lead2)
check(#summoned == 0 and K.players[lead2.id].due ~= nil, 'while the alliance\'s restore is due, the bots wait')
pending = false
ticks(3, lead2)
check(#summoned == 1 and summoned[1].id == e2.id and summoned[1].untimed == true and summoned[1].kind == 'bot',
    'then the one the alliance does not bring comes through its summon, untimed')
check(roster[e1.id].online == false and e2.party == lead2.party, 'the run\'s pt1 member is left to the alliance; the other joins')
s = saved(lead2)
check(s[1] == e1.id and s[2] == e2.id, 'both stay on the list')
xi.alliance = nil

-----------------------------------
-- (final soak, 2026-12-19) a short relog: his bots stay online in his old party, which the game leaves led by nobody. They
-- leave it, then join him
-----------------------------------
local shorty = character(9, 'Shorty', false)
shorty.zone = 100
onGameIn(shorty, false)
local stay1, stay2 = bot('Stayone'), bot('Staytwo')
BotJoinParty(stay1.id, shorty.id)
BotJoinParty(stay2.id, shorty.id)
ticks(K.SETTLE_S + 1, shorty)
stay1.zone, stay2.zone = 100, 100
local oldParty = shorty.party
world[shorty.id] = nil
leaveParty(shorty)
oldParty.leader = nil -- (the game leaves it led by nobody)
check(stay1.party == oldParty and stay1:getPartyLeader() == nil and #stay1:getParty() == 2, 'the model: his old party, led by nobody')
local shorty2 = logIn(shorty)
onGameIn(shorty2, false)
ticks(K.LOGIN_WAIT + K.LEAVE_WAIT + 4, shorty2)
check(stay1.party == shorty2.party and stay2.party == shorty2.party and stay1.party ~= nil,
    'a short relog: they leave the party led by nobody and join him: ' .. partyOf(shorty2))
check(told(shorty2) == '[Party] Back with you from your last session: Stayone, Staytwo.', 'one line names them')

-- (review) a party led by nobody that still has a real player in it (a co-op friend; his own party while he zones) is
-- not left: the bot stays with that player
local host = character(12, 'Host', false)
host.zone = 100
onGameIn(host, false)
local stay3 = bot('Staythree')
BotJoinParty(stay3.id, host.id)
ticks(K.SETTLE_S + 1, host)
stay3.zone = 100
local friend = character(13, 'Friend', false)
friend.zone = 100
local shared = host.party
shared.members[#shared.members + 1] = friend
friend.party = shared
world[host.id] = nil
leaveParty(host)
shared.leader = nil
local before = leaves
local host2 = logIn(host)
onGameIn(host2, false)
ticks(K.LOGIN_WAIT + K.LEAVE_WAIT + 4, host2)
check(stay3.party == shared and leaves == before, 'a party led by nobody with a real player still in it: the bot stays there')

-----------------------------------
-- the wiring, in the sources
-----------------------------------
local function read(path)
    local f = assert(io.open(root .. path, 'rb'))
    local text = f:read('*a')
    f:close()
    return text
end

local botsSrc = read('/modules/custom/lua/bots.lua')
local joinBack = botsSrc:match('xi%.bots%.joinBack = function%(id, player%)(.-)\nend\n')
check(joinBack ~= nil and joinBack:find('BotJoinParty(id, playerId)', 1, true) ~= nil and joinBack:find('BotTell', 1, true) == nil and
    joinBack:find('CalledAt', 1, true) == nil and joinBack:find('BackAt', 1, true) == nil and joinBack:find('callTimer', 1, true) == nil,
    'bots.lua xi.bots.joinBack joins quietly and stamps no timer')
check(botsSrc:find("rawget(xi.bots, 'partyKeep')", 1, true) ~= nil, 'bots.lua\'s heartbeat calls the keep')
check(read('/modules/init.txt'):find('custom/lua/bots_party_keep.lua', 1, true) ~= nil, 'init.txt loads it')
local formSrc = read('/modules/custom/lua/alliance_form.lua')
check(formSrc:find('F.restorePending = function', 1, true) ~= nil,
    'alliance_form.lua answers restorePending')

io.write(string.format('test_bots_party_keep: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
