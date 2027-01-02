-----------------------------------
-- Camp: the tank turns the monster away from the others (XI: Forever Offline, 2026-12-30; Discord squad-suggestions "Tank
-- position", the owner: for a plain party, not an alliance).
--
--   !squad camp face on|off     off by default (char var SQUAD_CAMP_FACE = 1 when on)
--
-- With Camp on, the member that is Tank in Gambits' Party roles holds the monster in the middle of the camp (bots.lua
-- xi.bots.campTankTurn) and stood wherever it happened to stand. With this choice on it then walks to the far side of the
-- monster, seen from the others: the monster turns to the tank, its back to the party, so a breath or a cone goes away from them.
--   * the others: every other living member of its party in the area within GROUP yalms of the monster (you too); where they are
--     on average. When that is the monster's own spot (they stand all round it), the middle of the camp counts instead.
--   * only while the monster is on the tank and stands still, the tank is at it and is not casting, and the walk home to the
--     camp (campTankTurn) is over. The monster is not moved: the tank goes round it, so nothing is dragged out of the camp.
--   * nobody dances: it walks when it stands more than WRONG degrees off that side, is content within OK degrees, and waits
--     AGAIN seconds between two walks. No ground on that side: it stays where it is and tries again after NO_WAY seconds.
--   * a member with a Position of its own (behind, side: Sneak Attack, Trick Attack) goes by the monster's front as before, and
--     that front is now the tank's side. Not at a mark of an alliance plan (the plan's Tank position is for that).
--
-- bots.lua asks xi.bots.campFace(bot, st, leader, camp, target) in the tank's turn; squad.lua's Camp command and panel answer
-- reach F.command and F.panelLine with require, as squad_camp_prio.lua. This file defines no globals.
-- One init.txt line, after custom/lua/bots.lua: custom/lua/squad_camp_face.lua
-----------------------------------
xi = xi or {}
if rawget(xi, 'bots') == nil then
    rawset(xi, 'bots', {})
end

-- (one table however this file is run: listed in init.txt, by require, or again by the file watcher)
local F = type(rawget(xi.bots, 'campFaceMod')) == 'table' and xi.bots.campFaceMod or {}

F.VAR     = 'SQUAD_CAMP_FACE'
F.GROUP   = 30           -- yalms from the monster: members further away do not count as "the others"
F.MIN     = 1.5          -- yalms between the others and the monster below which no side can be told
F.WRONG   = math.rad(55) -- it walks when it stands this far off the far side
F.OK      = math.rad(25) -- and is content this close to it
F.AGAIN   = 6            -- seconds between two walks
F.NO_WAY  = 20           -- seconds before it tries again after it found no ground there
F.MOVED   = 1.5          -- yalms: the monster moved since the last turn (it is still being brought somewhere)
F.REACH   = 3            -- yalms beyond its melee reach: closer than this it is "at the monster"
F.NEAR    = 0.8          -- yalms from the spot: it is there
F.KEEP    = 10           -- seconds the player's choice is kept before it is read again
F.cache   = F.cache or {} -- [player id] = { at = second, on = bool }

function F.on(player)
    if player == nil then
        return false
    end

    local id, now = player:getID(), os.time()
    local kept = F.cache[id]
    if kept == nil or now >= kept.at + F.KEEP then
        kept = { at = now, on = player:getCharVar(F.VAR) == 1 }
        F.cache[id] = kept
    end

    return kept.on
end

-- squadpanel:campface|<1/0>: the switch; the line itself tells the menu the server has it
function F.panelLine(player)
    return string.format('squadpanel:campface|%d', player:getCharVar(F.VAR) == 1 and 1 or 0)
end

-- !squad camp face on|off
function F.command(player, value, say)
    value = value and string.lower(value) or ''
    if value == 'on' or value == 'off' then
        player:setCharVar(F.VAR, value == 'on' and 1 or 0)
        F.cache[player:getID()] = nil
    end

    local on = player:getCharVar(F.VAR) == 1
    say(player, on and 'Camp: your tank turns the monster away from the party (it stands on the far side of it). Off: !squad camp face off' or
        'Camp: your tank holds the monster where it stands, facing any way. On: !squad camp face on')
    say(player, F.panelLine(player))
end

-- where the others are on average, seen from the monster: x, z, or nil when nobody else is near
function F.others(bot, mp)
    local x, z, n = 0, 0, 0
    for _, member in pairs(bot:getParty() or {}) do
        if member:getID() ~= bot:getID() and member:isAlive() and member:getZoneID() == bot:getZoneID() then
            local p = member:getPos()
            if (p.x - mp.x) ^ 2 + (p.z - mp.z) ^ 2 <= F.GROUP * F.GROUP then
                x, z, n = x + p.x, z + p.z, n + 1
            end
        end
    end

    if n == 0 then
        return nil
    end

    return x / n, z / n
end

-- the far side of the monster from the others (or from the middle of the camp): a unit vector, or nil when none can be told
function F.side(bot, camp, mp)
    local gx, gz = F.others(bot, mp)
    if gx == nil then
        return nil
    end

    local dx, dz = mp.x - gx, mp.z - gz
    local d = math.sqrt(dx * dx + dz * dz)
    if d < F.MIN and camp ~= nil then
        dx, dz = mp.x - camp.x, mp.z - camp.z
        d = math.sqrt(dx * dx + dz * dz)
    end

    if d < F.MIN then
        return nil
    end

    return dx / d, dz / d
end

-- the angle between two unit vectors (0 .. pi)
function F.off(ax, az, bx, bz)
    return math.acos(math.max(-1, math.min(1, ax * bx + az * bz)))
end

-- true: this turn the tank walks round the monster to its far side, nothing else moves it
function F.turn(bot, st, leader, camp, target)
    if
        camp == nil or target == nil or leader == nil or
        st.markCamp ~= nil or
        not xi.bots.campTank(bot) or
        not F.on(leader)
    then
        st.campFace = nil

        return false
    end

    local on = target:isAlive() and target:getTarget() or nil
    if on == nil or on:getID() ~= bot:getID() then
        st.campFace = nil

        return false
    end

    local id, now = bot:getID(), os.time()
    local f = st.campFace
    if f == nil or f.mob ~= target:getID() then
        f = { mob = target:getID() }
        st.campFace = f
    end

    -- the monster must stand still (a monster on its way to the tank is not walked round)
    local mp, me = target:getPos(), bot:getPos()
    local still = f.mx ~= nil and (f.mx - mp.x) ^ 2 + (f.mz - mp.z) ^ 2 <= F.MOVED * F.MOVED
    if not still then
        f.mx, f.mz = mp.x, mp.z
    end

    if not still and not f.walking then
        return false
    end

    local reach = bot:getMeleeRange(target)
    local dx, dz = me.x - mp.x, me.z - mp.z
    local dist = math.sqrt(dx * dx + dz * dz)
    if dist > reach + F.REACH and not f.walking then
        return false -- (not at the monster yet: it goes in as usual)
    end

    if xi.bots.isCasting(bot) then
        return f.walking == true -- (a step would break the spell)
    end

    local ux, uz = F.side(bot, camp, mp)
    if ux == nil then
        f.walking = nil

        return false
    end

    local wrong = dist < 0.1 and math.pi or F.off(dx / dist, dz / dist, ux, uz)
    if f.walking then
        -- on its way: there, the side is right, or the walk took too long
        if wrong <= F.OK or now >= (f.until_ or 0) then
            f.walking, f.again = nil, now + F.AGAIN
            if BotIsMoving(id) then
                BotStop(id)
            end

            return false
        end

        if not BotIsMoving(id) and now >= (f.moveAt or 0) then
            f.walking, f.again = nil, now + F.AGAIN -- (it stopped short: as far as it gets)

            return false
        end

        return true
    end

    if wrong <= F.WRONG or now < (f.again or 0) then
        return false
    end

    -- the spot: at its fighting distance on that side, on ground it can stand on
    local r = math.max(1.8, math.min(target:getHitboxSize() + 0.8, reach - 0.4))
    local spot = { x = mp.x + ux * r, y = me.y, z = mp.z + uz * r }
    local zone = bot:getZone()
    if zone ~= nil and zone.isNavigablePoint and not zone:isNavigablePoint(spot) then
        f.again = now + F.NO_WAY

        return false
    end

    local walk = type(BotCombatMoveTo) == 'function' and BotCombatMoveTo or BotMoveTo
    if not walk(id, spot.x, spot.y, spot.z) and not BotMoveTo(id, spot.x, spot.y, spot.z) then
        f.again = now + F.NO_WAY

        return false
    end

    f.walking, f.until_, f.moveAt = true, now + F.AGAIN, now + 2

    return true
end

-- (bots.lua's hook: an error here never stops the tank's turn)
xi.bots.campFace = function(bot, st, leader, camp, target)
    local ok, busy = pcall(F.turn, bot, st, leader, camp, target)
    if not ok then
        st.campFace = nil
        if os.time() >= (F.saidAt or 0) then
            F.saidAt = os.time() + 30
            print('[squad-camp-face] ' .. tostring(busy))
        end

        return false
    end

    return busy == true
end

xi.bots.campFaceMod = F

return F
