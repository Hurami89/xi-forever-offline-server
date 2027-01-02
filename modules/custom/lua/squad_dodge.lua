-----------------------------------
-- Run from area spells (XI: Forever Offline, 2026-12-30; Discord squad-suggestions "Stand back", the owner: everyone, the tank
-- too, runs from King Behemoth's Meteor).
--
-- What the game does (read in the code): a monster's area spell is measured from the one it casts on, normally the tank
-- (King Behemoth's Meteor: 25 yalms around its target, King_Behemoth.lua onSpellPrecast; battle_entity.cpp OnCastFinished).
-- When the cast is over the distance is asked again: a target more than 28.5 yalms from the monster interrupts the spell
-- for everybody (magic_state.cpp CanCastSpell, asked at the end of the cast). A casting monster stands still. So when the
-- one it casts on gets further away than that before the cast ends, nobody is hit. Meteor takes 8 seconds.
--
-- With this on, every member (New squadmates and bot players in your party or alliance; the main tank too) runs straight
-- away from a monster that starts such a spell, to RUN_TO yalms from it, and goes back to its usual place when the cast is
-- over, finished or not. A member that is casting breaks its own spell to run (bots.cpp lets it walk while SQUAD_DODGE_RUN
-- lies ahead; the engine starts nothing new while GAMBIT_PULLING does, as for a camp puller and a kiter).
--
--   on for all your members    !squad dodge on | off                      (char var SQUAD_DODGE = 1; off by default)
--   as an order / in a tactic  dodgespells [auto | <10-30>] | dodgespells off   (party chat, a row of a plan's Defaults or of
--                              a tactic: alliance_calls.lua CALL.dodgespells; for the members that line reaches)
--
-- How far (2026-12-31, the owner): the switch and a plain "dodgespells" mean Auto; "dodgespells 25" is a fixed distance from
-- the monster for the members the line names ("healers dodgespells 25"). A member with an order goes by its order, the
-- others by the switch. Auto follows the spell (D.auto): the spell hits RADIUS yalms round the one it is cast on, not round
-- the monster, so a member on that one's side must be RADIUS + how far that one stands from the monster + AUTO_ROOM away:
-- about 20 yalms for a 15 yalm spell on a tank in melee. From AUTO_FAR yalms on, for a spell named in D.SPELLS (Meteor),
-- for the member the spell is cast on, and when the radius cannot be read, Auto is RUN_TO (31): past the 28.5 yalms at
-- which the cast is interrupted. A fixed distance of 28 or less never interrupts Meteor: whoever it reaches is still hit.
-- A member that stands far enough already when the cast starts is not held: it plays on from there.
--
-- Which spells (D.runsFrom): the ones named in D.SPELLS (Meteor), and any spell that hits an area of MIN_RADIUS yalms or
-- more and takes MIN_CAST seconds or longer. The usual -ga spells reach 10 yalms and are not run from: they are over before
-- anyone is out of them. Add a spell by its name in D.SPELLS.
--
-- How a member learns of the cast: a MAGIC_START listener on the monsters it and its player fight (put there by its own
-- turn, D.watchMob), so the run starts in the moment of the cast, not at the member's next turn a second later.
-- MAGIC_STATE_EXIT ends it. The player's own character cannot be moved: the player is told once per cast.
--
-- Where it runs: straight away from the monster; when it has no way there (no ground, a wall: BotMoveTo says so), a little
-- to one side, then the other, further each time (D.BEARINGS). Never into a spot from which the monster draws its target back in (alliance_marks.lua M.drawnIn).
--
-- What this does not do, said plainly: it cannot make a slowed, bound, stunned or weighed down tank fast enough; a Classic
-- squadmate (a Trust body) is not moved; the player must run himself. See the notes of 2026-12-30 for the numbers.
--
-- bots.lua asks xi.bots.dodge(bot, st, leader) once in a member's turn. This file defines no globals.
-- One init.txt line, after custom/lua/bots.lua: custom/lua/squad_dodge.lua
-----------------------------------
xi = xi or {}
if rawget(xi, 'bots') == nil then
    rawset(xi, 'bots', {})
end

-- (one table however this file is run: listed in init.txt, by require, or again by the file watcher)
local D = type(rawget(xi.bots, 'dodgeMod')) == 'table' and xi.bots.dodgeMod or {}

D.VAR        = 'SQUAD_DODGE'
D.CALL       = 'dodgespells'          -- the standing call of alliance_calls.lua
D.SAFE       = 28.5                   -- yalms: further than this from the monster at the end of the cast, the spell is interrupted
D.RUN_TO     = 31                     -- yalms from the monster it runs to (the owner: a bit over 30): Auto for Meteor, and the most
D.AUTO_ROOM  = 2                      -- yalms Auto adds to the spell's radius and its target's distance from the monster
D.AUTO_TANK  = 3                      -- yalms the spell's target is taken to stand from the monster when that cannot be read
D.AUTO_FAR   = 26                     -- yalms: when Auto comes to this or more it is RUN_TO (out of the cast's reach altogether)
D.FIXED      = { 10, 30 }             -- the least and the most "dodgespells <n>" takes
D.SWEEP      = 60                     -- seconds between two looks for entries nobody needs any more (D.sweep)
D.MIN_RADIUS = 15                     -- yalms: an area spell this wide or wider is run from ...
D.MIN_CAST   = 5                      -- ... when its cast takes this many seconds or longer
D.SPELLS     = { 'METEOR', 'METEOR_II' } -- names in xi.magic.spell: always run from, whatever the data says of them
D.BEARINGS   = { 0, 25, -25, 50, -50, 75, -75, 100, -100, 125, -125 } -- degrees off "straight away", tried in this order for a spot it has a way to
D.SNAP       = 4                      -- yalms: a spot is put on the walking map's nearest point when that is this close
D.HOLD       = 2                      -- seconds its own rules and its own spell are held ahead, renewed each turn of the run
D.OVER       = 3                      -- seconds after the cast's time before a cast nobody ended counts as over, when the monster casts no more
D.LONGEST    = 60                     -- seconds after the cast's time at which it is over whatever the monster does
D.STALE      = 20                     -- seconds a member's watch on a monster lasts without being renewed
D.KEEP       = 10                     -- seconds the player's choice is kept before it is read again
D.LISTENER   = 'SQUAD_DODGE'
D.cache      = D.cache or {}          -- [player id] = { at = second, on = bool }
D.casts      = D.casts or {}          -- [monster id] = { spell, name, target, at, ends, over, radius, named, reach (the target's distance) }
D.watch      = D.watch or {}          -- [monster id] = { [member id] = { at = second, leader = player id } }
D.told       = D.told or {}           -- [player id] = the cast (monster id : second) the player was told about

local function now()
    return os.time()
end

function D.on(player)
    if player == nil then
        return false
    end

    local id, t = player:getID(), now()
    local kept = D.cache[id]
    if kept == nil or t >= kept.at + D.KEEP then
        kept = { at = t, on = player:getCharVar(D.VAR) == 1 }
        D.cache[id] = kept
    end

    return kept.on
end

-- does this member run from area spells now, and how far? Its own order "dodgespells" first (a number: that many yalms; else
-- Auto), then its player's switch (Auto). -> 'auto', a number of yalms, or nil when it does not run
function D.wanted(bot, leader)
    local A = rawget(xi, 'alliance')
    if type(A) == 'table' and type(A.call) == 'function' then
        local ok, value = pcall(A.call, bot, D.CALL)
        if ok and value ~= nil then
            local yalms = tonumber(value)
            if yalms ~= nil then
                return math.max(D.FIXED[1], math.min(D.FIXED[2], yalms))
            end

            return 'auto' -- (true: a plain "dodgespells", also one saved before there were distances)
        end
    end

    if D.on(leader) then
        return 'auto'
    end

    return nil
end

-- Auto: how far from the monster this cast asks for. bot: the member (nil: for the line to the player)
function D.auto(c, bot)
    local radius = tonumber(c.radius) or 0
    if c.named or radius <= 0 or (bot ~= nil and c.target == bot:getID()) then
        return D.RUN_TO
    end

    local yalms = math.ceil(radius + (c.reach or D.AUTO_TANK) + D.AUTO_ROOM)
    if yalms >= D.AUTO_FAR then
        return D.RUN_TO
    end

    return yalms
end

-- how far this member runs from this cast: want as D.wanted gives it
function D.goal(c, bot, want)
    if type(want) == 'number' then
        return want
    end

    return D.auto(c, bot)
end

-- from how far on it stands far enough (a little short of its spot; for RUN_TO, past where the cast is interrupted)
function D.farAt(goal)
    if goal >= D.RUN_TO then
        return D.SAFE + 1
    end

    return goal - 1
end

-- squadpanel:dodge|<1/0>: the switch; the line itself tells the menu the server has it
function D.panelLine(player)
    return string.format('squadpanel:dodge|%d', player:getCharVar(D.VAR) == 1 and 1 or 0)
end

-- the words of this file for the panel answer's cap4 line (squad.lua), with the alliance words of the same day:
--   dodge1       !squad dodge on | off, the dodge line, the order "dodgespells"
--   allydispel1  the Dispellers turn order (!squad role dispellers; alliance.lua A.AUTO.dispellers)
--   allyhathate1 the order "holdhate <n> | off" (alliance_calls.lua C.holdHateValue)
function D.capLine()
    local words = { 'dodge1' }
    local A = rawget(xi, 'alliance')
    if type(A) == 'table' then
        if type(rawget(A, 'AUTO')) == 'table' and A.AUTO.dispellers ~= nil then
            words[#words + 1] = 'allydispel1'
        end

        local calls = rawget(A, 'calls')
        if type(calls) == 'table' and type(calls.holdHateValue) == 'function' then
            words[#words + 1] = 'allyhathate1'
        end
    end

    return string.format('squadpanel:cap4|%s', table.concat(words, ','))
end

-- !squad dodge on|off
function D.command(player, value, say)
    value = value and string.lower(value) or ''
    if value == 'on' or value == 'off' then
        player:setCharVar(D.VAR, value == 'on' and 1 or 0)
        D.cache[player:getID()] = nil
    end

    local on = player:getCharVar(D.VAR) == 1
    say(player, on and string.format('Run from area spells on: at a wide area spell everyone, the tank too, runs clear of it (Meteor: %d yalms), then returns. Run yourself!', D.RUN_TO) or
        'Run from area spells off: your members stand where they are when a monster casts. On: !squad dodge on')
    say(player, D.panelLine(player))
end

-----------------------------------
-- the cast
-----------------------------------

-- is this a spell named in D.SPELLS?
function D.named(id)
    local names = rawget(xi, 'magic') ~= nil and xi.magic.spell or {}
    for _, name in ipairs(D.SPELLS) do
        if names[name] ~= nil and names[name] == id then
            return true
        end
    end

    return false
end

-- is this a spell to run from? spell: the cast's own spell object (its area and radius as the monster's script set them).
-- target: whom it is cast on. (2026-12-31, review) Never one the monster casts on itself or on another monster: a wide cure
-- or buff of its own is nothing to run from (the spell object cannot be asked whom it may be cast on, the cast's target can)
function D.runsFrom(spell, target)
    if target ~= nil then
        local okT, kind = pcall(function() return target:getObjType() end)
        if okT and kind == xi.objType.MOB then
            return false
        end
    end

    if D.named(spell:getID()) then
        return true
    end

    local okA, area = pcall(function() return spell:isAoE() end)
    local okR, radius = pcall(function() return spell:getRadius() end)
    local okT, cast = pcall(function() return spell:getCastTime() end)
    if not (okA and okR and okT) then
        return false
    end

    return (area == true or area == 1) and (tonumber(radius) or 0) >= D.MIN_RADIUS and (tonumber(cast) or 0) >= D.MIN_CAST * 1000
end

function D.spellName(id)
    for name, value in pairs(rawget(xi, 'magic') ~= nil and xi.magic.spell or {}) do
        if value == id then
            return (string.gsub(string.lower(name), '_', ' '):gsub('^%l', string.upper))
        end
    end

    return 'an area spell'
end

-- the cast of this monster that is still going on, or nil
function D.castOf(mobId)
    local c = D.casts[mobId]
    if c == nil then
        return nil
    end

    if c.over then
        D.casts[mobId] = nil

        return nil
    end

    -- nobody ended it and its time is up: over, unless the monster is still casting (2026-12-30, the fight test: a cast that
    -- takes longer than the spell's own time, by the monster's cast time mods, was left too early and the members walked
    -- back into it)
    if now() > c.ends + D.OVER then
        local mob = GetMobByID(mobId)
        local ok, action = pcall(function() return mob:isAlive() and mob:getCurrentAction() end)
        local casting = (xi.action and xi.action.category and xi.action.category.MAGIC_CASTING) or 30
        if not (ok and action == casting) or now() > c.ends + D.LONGEST then
            D.casts[mobId] = nil

            return nil
        end
    end

    return c
end

local function tell(player, text)
    local squad = rawget(xi, 'squad')
    if type(squad) == 'table' and type(rawget(squad, 'say')) == 'function' then
        squad.say(player, text)

        return
    end

    player:printToPlayer(text)
end

-- the monster began a spell (the MAGIC_START listener)
function D.started(mob, target, spell)
    if not D.runsFrom(spell, target) then
        return
    end

    local mobId, t = mob:getID(), now()
    local seconds = math.ceil((tonumber(spell:getCastTime()) or 0) / 1000)
    local c = { spell = spell:getID(), name = D.spellName(spell:getID()), target = target ~= nil and target:getID() or 0, at = t, ends = t + seconds }
    -- for Auto: how wide it is, and how far the one it is cast on stands from the monster
    local okR, radius = pcall(function() return spell:getRadius() end)
    c.radius, c.named = okR and tonumber(radius) or 0, D.named(c.spell)
    if target ~= nil then
        local okP, reach = pcall(function()
            local tp, mp = target:getPos(), mob:getPos()
            return math.sqrt((tp.x - mp.x) ^ 2 + (tp.z - mp.z) ^ 2)
        end)
        c.reach = okP and reach or nil
    end

    D.casts[mobId] = c

    -- every member that watches this monster runs now; each player is told once
    for memberId, w in pairs(D.watch[mobId] or {}) do
        if t > w.at + D.STALE then
            D.watch[mobId][memberId] = nil
        else
            local bot = GetPlayerByID(memberId)
            local leader = GetPlayerByID(w.leader)
            if leader ~= nil and D.told[w.leader] ~= c then
                D.told[w.leader] = c
                tell(leader, D.runLine(mob, c, leader))
            end

            local want = (bot ~= nil and leader ~= nil and bot:isAlive() and bot:getZoneID() == mob:getZoneID()) and D.wanted(bot, leader) or nil
            if want ~= nil then
                local ok, err = pcall(D.run, bot, mob, c, nil, want)
                if not ok then
                    print('[squad-dodge] ' .. tostring(err))
                end
            end
        end
    end
end

-- the line to the player, who must run himself: how far Auto asks for this cast
function D.runLine(mob, c, leader)
    -- (review) the player the spell is cast on stands in its middle: Meteor's distance for him
    local yalms = D.auto(c, leader)
    local far = yalms >= D.RUN_TO and string.format('more than %d', math.ceil(D.SAFE)) or tostring(yalms)

    return string.format('%s starts casting %s: run! (%s yalms from it)', (string.gsub(mob:getName(), '_', ' ')), c.name, far)
end

-- (2026-12-31, review) what nobody needs any more is dropped, once a minute: a member's watch that was not renewed, a
-- monster nobody watches, a cast that is over, a player's line and choice that are old
function D.sweep()
    local t = now()
    if t < (D.sweepAt or 0) then
        return
    end

    D.sweepAt = t + D.SWEEP
    for mobId, members in pairs(D.watch) do
        for memberId, w in pairs(members) do
            if t > w.at + D.STALE then
                members[memberId] = nil
            end
        end

        if next(members) == nil then
            D.watch[mobId] = nil
        end
    end

    for mobId, c in pairs(D.casts) do
        if c.over or t > c.ends + D.LONGEST then
            D.casts[mobId] = nil
        end
    end

    for playerId, c in pairs(D.told) do
        if c.over or t > c.ends + D.LONGEST then
            D.told[playerId] = nil
        end
    end

    for playerId, kept in pairs(D.cache) do
        if t > kept.at + D.SWEEP then
            D.cache[playerId] = nil
        end
    end
end

-- the monster's cast is over, finished or not (the MAGIC_STATE_EXIT listener)
function D.ended(mob)
    local c = D.casts[mob:getID()]
    if c ~= nil then
        c.over = true
    end
end

-- this member watches this monster: the listeners are on it, and a cast it starts reaches the member at once
function D.watchMob(bot, leader, mob)
    if mob == nil or mob:getObjType() ~= xi.objType.MOB or not mob:isAlive() then
        return
    end

    local mobId = mob:getID()
    if mob:getLocalVar('SQUAD_DODGE_ON') ~= 1 then
        mob:setLocalVar('SQUAD_DODGE_ON', 1)
        mob:removeListener(D.LISTENER)
        mob:removeListener(D.LISTENER .. '_END')
        mob:addListener('MAGIC_START', D.LISTENER, function(m, target, spell)
            local mod = xi.bots.dodgeMod
            local ok, err = pcall(mod.started, m, target, spell)
            if not ok then
                print('[squad-dodge] ' .. tostring(err))
            end
        end)
        mob:addListener('MAGIC_STATE_EXIT', D.LISTENER .. '_END', function(m)
            pcall(xi.bots.dodgeMod.ended, m)
        end)
    end

    D.watch[mobId] = D.watch[mobId] or {}
    D.watch[mobId][bot:getID()] = { at = now(), leader = leader:getID() }
    D.sweep()
end

-----------------------------------
-- the run
-----------------------------------

-- would the monster draw back in someone standing there (its script's Draw In)? Unknown counts as no
function D.drawnIn(zone, spot)
    local A = rawget(xi, 'alliance')
    local marks = type(A) == 'table' and rawget(A, 'marks') or nil
    if type(marks) ~= 'table' or type(marks.drawIn) ~= 'function' then
        return false
    end

    local ok, regions = pcall(marks.drawIn, zone)
    for _, region in ipairs(ok and regions or {}) do
        if marks.drawnIn(region, spot) == true then
            return true
        end
    end

    return false
end

-- the spots to run to, the best first: goal yalms from the monster, straight away from it, then further and further to
-- either side (D.BEARINGS). Each is put on the ground there when the area can say where that is. Spots the area says can be
-- stood on come first; one from which the monster would draw its target back in is left out.
function D.spots(bot, mob, goal)
    goal = goal or D.RUN_TO
    local me, mp = bot:getPos(), mob:getPos()
    local dx, dz = me.x - mp.x, me.z - mp.z
    local dist = math.sqrt(dx * dx + dz * dz)
    local base = dist > 0.1 and math.atan2(dz, dx) or (bot:getID() % 628) / 100
    local zone = bot:getZone()
    local good, rest = {}, {}
    for _, off in ipairs(D.BEARINGS) do
        local a = base + math.rad(off)
        local spot = { x = mp.x + math.cos(a) * goal, y = me.y, z = mp.z + math.sin(a) * goal }
        -- (the ground 30 yalms on is seldom at the height it stands at: the nearest point of the walking map, when it is close
        -- by and still far enough from the monster)
        if zone ~= nil and type(zone.findClosestNavPoint) == 'function' then
            local ok, p = pcall(zone.findClosestNavPoint, zone, { x = spot.x, y = spot.y, z = spot.z })
            if
                ok and type(p) == 'table' and p.x ~= nil and
                (p.x - spot.x) ^ 2 + (p.z - spot.z) ^ 2 <= D.SNAP * D.SNAP and
                (p.x - mp.x) ^ 2 + (p.z - mp.z) ^ 2 >= D.farAt(goal) ^ 2
            then
                spot = { x = p.x, y = p.y, z = p.z }
            end
        end

        if not D.drawnIn(zone, spot) then
            local ground = zone == nil or not zone.isNavigablePoint or zone:isNavigablePoint(spot)
            local list = ground and good or rest
            list[#list + 1] = spot
        end
    end

    for _, spot in ipairs(rest) do
        good[#good + 1] = spot
    end

    return good
end

-- it sets off for the first of the spots it has a way to. -> that spot, or nil when there is a way to none
function D.setOff(bot, mob, goal)
    local id = bot:getID()
    for _, spot in ipairs(D.spots(bot, mob, goal)) do
        if BotMoveTo(id, spot.x, spot.y, spot.z) then
            return spot
        end
    end

    return nil
end

-- it runs (again): its own spell breaks, its rules wait, and it walks to its spot. st: its turn's state, nil from the
-- listener. want: as D.wanted gives it. -> false when it need not run: it stood far enough when the cast began, and plays on
function D.run(bot, mob, c, st, want)
    local id, t = bot:getID(), now()
    local goal = D.goal(c, bot, want or 'auto')
    local me, mp = bot:getPos(), mob:getPos()
    local far = (me.x - mp.x) ^ 2 + (me.z - mp.z) ^ 2 >= D.farAt(goal) ^ 2
    local d = st ~= nil and st.dodge or nil
    -- (a goal that changed under it, an order given during the cast: a new spot)
    if d ~= nil and d.goal ~= goal then
        d.goal, d.spot = goal, nil
    end

    if far and bot:getLocalVar('SQUAD_DODGE_MOB') ~= mob:getID() then
        return false -- (it never had to run from this one: its cures and its rules go on where it stands)
    end

    bot:setLocalVar('GAMBIT_PULLING', t + D.HOLD)
    bot:setLocalVar('SQUAD_DODGE_RUN', t + D.HOLD)
    bot:setLocalVar('SQUAD_DODGE_MOB', mob:getID())
    if far then
        -- far enough: it walks on to its spot, or stands there and waits for the end of the cast
        if not BotIsMoving(id) then
            pcall(function() bot:lookAt(mp) end)
        end

        return true
    end

    if d ~= nil and d.spot ~= nil and BotIsMoving(id) and t < (d.moveAt or 0) then
        return true -- (on its way)
    end

    if xi.effect ~= nil and xi.effect.HEALING ~= nil and bot:hasStatusEffect(xi.effect.HEALING) and type(BotHeal) == 'function' then
        BotHeal(id, false) -- (it rests: up first)
    end

    -- the spot it was on its way to, while there is still a way; else the first of the others it has a way to. With no way to
    -- any of them it stays where it is (its rules still wait: the next turn asks again from where it stands then)
    local spot = d ~= nil and d.spot or nil
    if spot == nil or not BotMoveTo(id, spot.x, spot.y, spot.z) then
        spot = D.setOff(bot, mob, goal)
    end

    if d ~= nil then
        d.spot, d.moveAt = spot, t + 2
        if spot == nil and not d.noWay then
            d.noWay = true
            print(string.format('[squad-dodge] %s finds no way %d yalms from %s', bot:getName(), goal, mob:getName()))
        end
    end

    return true
end

-- the cast this member should run from now: of the monster it fights, its player fights, or it ran from last
function D.threat(bot, st, leader)
    local seen = {}
    local function look(mob)
        if mob == nil or seen[mob:getID()] then
            return nil
        end

        seen[mob:getID()] = true
        D.watchMob(bot, leader, mob)
        local c = D.castOf(mob:getID())

        return c ~= nil and mob or nil, c
    end

    local mine = bot:isEngaged() and bot:getTarget() or nil
    local mob, c = look(mine)
    if mob ~= nil then
        return mob, c
    end

    local theirs = leader:isEngaged() and leader:getTarget() or nil
    mob, c = look(theirs)
    if mob ~= nil then
        return mob, c
    end

    local last = st.attacking ~= nil and GetMobByID(st.attacking) or nil
    if last ~= nil and last:getZoneID() == bot:getZoneID() then
        return look(last)
    end

    return nil
end

-- the run is over: its rules run again, and its usual turn takes it back to its place
function D.finish(bot, st)
    st.dodge = nil
    if bot:getLocalVar('SQUAD_DODGE_MOB') == 0 then
        return -- (it stood far enough and never ran: nothing of this file is on it)
    end

    bot:setLocalVar('GAMBIT_PULLING', 0)
    bot:setLocalVar('SQUAD_DODGE_RUN', 0)
    bot:setLocalVar('SQUAD_DODGE_MOB', 0)
    if BotIsMoving(bot:getID()) then
        BotStop(bot:getID())
    end
end

-- true: this turn the member runs from a monster's area spell (or waits out of its reach), nothing else moves it
function D.turn(bot, st, leader)
    local want = (leader ~= nil and not bot:isDead() and leader:getZoneID() == bot:getZoneID()) and D.wanted(bot, leader) or nil
    if want == nil then
        if st.dodge ~= nil then
            D.finish(bot, st)
        end

        return false
    end

    local mob, c = D.threat(bot, st, leader)
    if mob == nil or not mob:isAlive() then
        -- (also a run the listener began that no turn of its own saw: its mark is still on it)
        if st.dodge ~= nil or bot:getLocalVar('SQUAD_DODGE_MOB') ~= 0 then
            D.finish(bot, st)
        end

        return false
    end

    if st.dodge == nil or st.dodge.cast ~= c then
        -- (a run of another cast that was not ended: its holds go before this one is looked at)
        if st.dodge ~= nil then
            D.finish(bot, st)
        end

        st.dodge = { cast = c, mob = mob:getID(), since = now() }
        if D.told[leader:getID()] ~= c then
            D.told[leader:getID()] = c
            tell(leader, D.runLine(mob, c, leader))
        end
    end

    if not D.run(bot, mob, c, st, want) then
        return false -- (far enough from the start: its usual turn; st.dodge stays, so the cast is not looked at anew)
    end

    st.resting = nil

    return true
end

-- (bots.lua's hook: an error here never stops a member's turn)
xi.bots.dodge = function(bot, st, leader)
    local ok, busy = pcall(D.turn, bot, st, leader)
    if not ok then
        pcall(D.finish, bot, st)
        if now() >= (D.saidAt or 0) then
            D.saidAt = now() + 30
            print('[squad-dodge] ' .. tostring(busy))
        end

        return false
    end

    return busy == true
end

xi.bots.dodgeMod = D

return D
