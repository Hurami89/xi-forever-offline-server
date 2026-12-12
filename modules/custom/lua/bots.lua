-----------------------------------
-- FFXI Offline: bot players (step 4.1 + 4.2 roster). The C++ side is modules/custom/cpp/bots.cpp; the roster and
-- town life are in bots_life.lua, hunting in bots_hunt.lua, personalities + crafting + HELM + auction house in bots_craft.lua,
-- quests + nation missions in bots_quests.lua (launcher: CONFIG > Rates > "Bot players", "Bot roster", "Bots online").
--
-- Bots are real characters (own accounts, accounts from 21000000, characters from 16000000; your squad mates are not touched). A bot plays
-- through the same packets a game client sends, so to the server - and to your game - it is a real player:
-- white name, /check, /sea, party list, real exp and claims.
--
-- In game (any of your characters):
--   !bots                         roster status (how many, how many online, in this area)
--   !bots list                    every bot and who is online
--   !bots online <0-1500>           how many are on at a time, right now (the launcher value is used again at the next PLAY)
--   !bots on / off                the roster logs in / everyone logs out (until the next PLAY)
--   !bots hunt <Name>             send a bot out hunting now (to watch it: !bots where <Name>)
--   !bots where <Name>            which area a bot is in, its level, what it is doing, its personality and gil
--   !bots craft|gather|market|fish <Name>   send a bot to craft / gather (HELM) / visit the auction house / fish now
--   !bots quest <Name> [mission]  send a bot on a quest (or its next nation mission) now
--   !bots news                    what the bots did while you were away (levels, ranks, crafts, new jobs)
--   !bots growth off|realistic|fast   how fast they grow while you are away (until the next PLAY)
--   !bots create <Name> [race] [job]   a new bot standing next to you
--                                 race: humem humef elvm elvf tarum taruf mithra galka   job: WAR MNK WHM BLM RDM THF
--   !bots login <Name|all>        log a bot in where it was last     !bots logout <Name|all>
--   !bots come <Name>             the bot comes to you (same area: it runs; other area: it teleports)
--   !bots say <Name> <text>       the bot says something
--   !bots invite <Name>           the bot sends YOU a party invite (answer with /join); it then makes you the leader
--   !bots party                   the bot players in your party and the Rule Set each one uses
--   !bots gambit <Name> <num|off> a Rule Set (Gambits) of the bot's job while it is in your party (the Squads menu's Bots tab)
--   !bots set <Name> role auto|tank|melee|mage|ranged   /   range job|melee|mid|far   (while it is in your party)
-- When you change area, a following bot comes after you about 5 seconds later.
-- Party: invite a bot as you invite anyone (/pcmd add Name), or !bots invite Name. Trusts (your squad) and players
-- cannot share a party: dismiss the squad first. It accepts, follows you, and attacks what you attack.
-- In party chat: "follow" / "stay" / "attack" (your target) / "stop".
-----------------------------------
require('modules/module_utils')
require('modules/custom/v2/party') -- (Squadmates V2) xi.v2.party: the squad's shared party services, the only way in
pcall(require, 'modules/custom/lua/nav_guard') -- (xi.navguard: keeps units out of walls, nav_guard.lua)
-----------------------------------
local m = Module:new('bot_players') -- (module names need 5+ letters)

xi.bots = xi.bots or {}

-- an attack (or stand-up) packet while casting cancels the spell, so a casting bot is left alone until it is out
xi.bots.isCasting = function(bot)
    -- a synthesis (bots_craft.lua) is a state getCurrentAction does not know: asked then, it logs
    -- "getCurrentAction: Unhandled State". A bot that is synthesizing is not casting.
    local synthUntil = xi.bots.synthUntil and xi.bots.synthUntil[bot:getID()]
    if synthUntil and os.time() < synthUntil then
        return false
    end

    local ok, action = pcall(function()
        return bot:getCurrentAction()
    end)
    -- the number is xi.action.category.MAGIC_CASTING (30): xi.action.MAGIC_CASTING does not exist, so this was never
    -- true and a healer standing up to cure was sat down again mid-cast ("casting is interrupted")
    local casting = (xi.action and xi.action.category and xi.action.category.MAGIC_CASTING) or 30
    return ok and action == casting
end

-- Thief bots (THF main or sub, like squad mates): Sneak Attack from behind the monster (THF 15), Trick Attack from
-- right behind whoever the monster is fighting (THF 30). Called in place of the plain melee follow; returns true
-- when it moved the bot itself (the caller then skips its BotFollow).
local thiefSpots = {}

-- where a thief stands: 1 = right behind the target (Sneak Attack), 2 = behind the one the target fights (Trick Attack:
-- that one between it and the target), 3 = your Trick Attack partner (between the target and you). nil when there is none.
local function thiefSpot(bot, target, kind, leader)
    local tp = target:getPos()
    if kind == 1 then
        local rad = (tp.rot / 256) * 2 * math.pi + math.pi
        return { x = tp.x + math.cos(2 * math.pi - rad) * 1.2, y = tp.y, z = tp.z + math.sin(2 * math.pi - rad) * 1.2 }
    end

    local anchor = kind == 2 and target:getTarget() or leader
    if
        anchor == nil or not anchor:isAlive() or anchor:getID() == bot:getID() or anchor:getZoneID() ~= bot:getZoneID()
    then
        return nil
    end

    local kp    = anchor:getPos()
    local apart = math.sqrt((kp.x - tp.x) ^ 2 + (kp.z - tp.z) ^ 2)
    if apart < 0.5 or apart > 25 then
        return nil
    end

    if kind == 2 then
        if apart > 3.5 then
            return nil -- (the tank is not next to it)
        end

        return { x = kp.x + (kp.x - tp.x) * 0.7 / apart, y = kp.y, z = kp.z + (kp.z - tp.z) * 0.7 / apart }
    end

    -- (!squad position <bot> ta) your partner: 1.2 yalms from the target towards you, so you stand behind it
    return { x = tp.x + (kp.x - tp.x) * 1.2 / apart, y = tp.y, z = tp.z + (kp.z - tp.z) * 1.2 / apart }
end

local function thiefMove(bot, spot)
    local id = bot:getID()
    local last = thiefSpots[id]
    local moved = not last or not last.x or (last.x - spot.x) ^ 2 + (last.z - spot.z) ^ 2 > 1
    if moved or not BotIsMoving(id) then
        thiefSpots[id] = { x = spot.x, z = spot.z, ja = last and last.ja }
        if type(BotCombatMoveTo) == 'function' then
            BotCombatMoveTo(id, spot.x, spot.y, spot.z)
        else
            BotMoveTo(id, spot.x, spot.y, spot.z)
        end
    end
end

-- (2026-12-10, Discord Frost; the owner: bots too) !squad position <bot> tank: as a squad mate (squad_position.h
-- BehindTankSpot), the bot stands on the line from the monster through the one it attacks, beyond it: a caster at its
-- distance (at least 1.5 yalms past the tank), a melee bot at its swing's distance on the tank's side. False (its usual
-- place) when the monster is on this bot, on nobody, or on someone over 18 yalms away.
xi.bots.behindTankSpot = function(tp, kp, radius, melee)
    local dx, dz = kp.x - tp.x, kp.z - tp.z
    local d = math.sqrt(dx * dx + dz * dz)
    if d < 0.1 or d > 18 then
        return nil
    end

    local r = melee and radius or math.max(radius, d + 1.5)
    return { x = tp.x + dx * r / d, y = kp.y, z = tp.z + dz * r / d }
end

xi.bots.behindTankTurn = function(bot, target, radius, melee)
    if bot:getLocalVar('SQUAD_POSITION') ~= 4 or not bot:getGambitsEnabled() or type(BotMoveTo) ~= 'function' then
        return false
    end

    local tank = target:getTarget()
    if tank == nil or tank:getID() == bot:getID() or not tank:isAlive() or tank:getZoneID() ~= bot:getZoneID() then
        return false
    end

    local spot = xi.bots.behindTankSpot(target:getPos(), tank:getPos(), radius, melee)
    if spot == nil then
        return false
    end

    if xi.bots.isCasting(bot) then
        return true -- (it keeps its spot while it casts)
    end

    thiefMove(bot, spot)
    return true
end

xi.bots.thiefTurn = function(bot, target, leader)
    if type(BotMoveTo) ~= 'function' or type(BotAbility) ~= 'function' or target == nil or not target:isAlive() then
        return false
    end

    local lvl = 0
    if bot:getMainJob() == xi.job.THF then
        lvl = bot:getMainLvl()
    elseif bot:getSubJob() == xi.job.THF then
        lvl = bot:getSubLvl()
    end

    if xi.bots.isCasting(bot) then
        return false
    end

    local id   = bot:getID()
    local tank = target:getTarget()
    -- (the server's own test, battleutils::IsSquadPositionFree: the setting, and the bot plays by the squad's rules)
    local free = (xi.settings and xi.settings.main and xi.settings.main.SQUAD_POSITION_FREE_ABILITIES) == 1 and bot:playsBySquadRules()

    -- (2026-12-06, parity audit gap 2) a Rule Set that uses Sneak / Trick Attack: the squad's managed thief (squad_jobs.lua
    -- J.thiefManaged, as for a squad mate thief): the engine asks for the ability, this moves the bot and says when it stands
    -- right (SQUAD_SATA_READY), and the weapon skill waits for it (the engine's HoldWeaponSkill). The bot module uses no
    -- Sneak / Trick Attack of its own then.
    if bot:getLocalVar('SQUAD_SATA_MANAGED') ~= 0 and bot:getGambitsEnabled() then
        local req = bot:getLocalVar('SQUAD_SATA_REQ')
        if req ~= 0 then
            -- (a character's recasts are kept by recast id, a trust's by ability id: an ability on recast ends the request)
            local okR, onRecast = pcall(function()
                return bot:hasRecast(xi.recast.ABILITY, GetAbility(req):getRecastID())
            end)

            if okR and onRecast then
                bot:setLocalVar('SQUAD_SATA_REQ', 0)
            end
        end

        local okJ, J = pcall(require, 'modules/custom/lua/squad_jobs')
        local okF, flank = false, 0
        if okJ and type(J) == 'table' and type(J.thiefManaged) == 'function' then
            okF, flank = pcall(J.thiefManaged, bot, lvl, target, os.time())
        end

        local spot = okF and flank ~= 0 and thiefSpot(bot, target, flank, leader) or nil
        if spot == nil then
            thiefSpots[id] = nil
            return false
        end

        thiefMove(bot, spot)
        return true
    end

    -- (2026-12-06, parity audit gap 4) !squad position <bot> behind | ta, as for a squad mate: always behind the target, or
    -- your Trick Attack partner spot
    local pos = bot:getLocalVar('SQUAD_POSITION')
    if pos == 1 or pos == 2 then
        local spot = thiefSpot(bot, target, pos == 1 and 1 or 3, leader)
        if spot and not (tank ~= nil and tank:getID() == id) then
            thiefMove(bot, spot)
            if lvl < 15 then
                return true
            end
        end
    end

    if lvl < 15 then
        return false
    end

    local tanking = tank ~= nil and tank:getID() == id -- (it faces us: no getting behind it)
    local other   = tank ~= nil and not tanking and tank:isAlive() and tank:getZoneID() == bot:getZoneID()
    local spot, use

    local saReady = not bot:hasRecast(xi.recast.ABILITY, 64)
    local taReady = lvl >= 30 and not bot:hasRecast(xi.recast.ABILITY, 66)
    if not tanking and (bot:hasStatusEffect(xi.effect.SNEAK_ATTACK) or saReady) then
        -- (the position-free setting: Sneak Attack works from any side, so no walking behind it)
        if free or (bot:isBehind(target) and bot:checkDistance(target) < 3.5) then
            if bot:checkDistance(target) < 4 then
                use = (saReady and not bot:hasStatusEffect(xi.effect.SNEAK_ATTACK)) and xi.jobAbility.SNEAK_ATTACK or nil
            end
        else
            spot = thiefSpot(bot, target, 1, leader)
        end
    elseif other and (bot:hasStatusEffect(xi.effect.TRICK_ATTACK) or taReady) then
        local want = (not free) and thiefSpot(bot, target, 2, leader) or nil
        local bp   = bot:getPos()
        if want == nil and not free then
            return false -- (the tank is not next to it: just fight)
        end

        if want and (bp.x - want.x) ^ 2 + (bp.z - want.z) ^ 2 > 0.6 * 0.6 then
            spot = want
        elseif
            taReady and not bot:hasStatusEffect(xi.effect.TRICK_ATTACK) and bot:checkDistance(target) < 4
        then
            use = xi.jobAbility.TRICK_ATTACK
        end
    else
        thiefSpots[id] = nil
        return pos == 1 or pos == 2
    end

    if use then
        local last = thiefSpots[id]
        if not last or os.time() - (last.ja or 0) >= 3 then
            thiefSpots[id] = { ja = os.time() }
            BotAbility(id, use, bot)
        end

        return true -- (standing where it should: stay put)
    end

    if spot then
        thiefMove(bot, spot)
        return true
    end

    return not free -- (behind it with Sneak Attack up, or holding the Trick Attack spot; position-free: just fight)
end

local FLANK_ANGLES = { 110, -110, 150, -150, 180, 80, -80 } -- degrees from the monster's front, per party slot
xi.bots.flankTurn = function(bot, target, stop)
    if type(BotCombatFollow) == 'function' and target ~= nil and target:isAlive() then
        if not xi.bots.isCasting(bot) then
            BotCombatFollow(bot:getID(), target, stop or 1.5)
        end
        return true
    end

    if type(BotMoveTo) ~= 'function' or target == nil or not target:isAlive() or xi.bots.isCasting(bot) then
        return false
    end

    local id   = bot:getID()
    local tank = target:getTarget()
    if tank == nil or tank:getID() == id then
        return false -- (it is the one being hit: it stays in front)
    end

    local tp = target:getPos()
    if bot:checkDistance(target) > 6 then
        return false -- (still running to it: just follow)
    end

    -- its slot: its place among the party's melee members (by id), the tank left out; (2026-12-06, parity audit) squad mates
    -- count too, so a bot does not take the spot a mate stands on
    local slot, n = 1, 0
    local ids = {}
    for _, m in pairs(bot:getPartyWithTrusts() or {}) do
        if m:isAlive() and m:getID() ~= tank:getID() then
            ids[#ids + 1] = m:getID()
        end
    end
    table.sort(ids)
    for i, mid in ipairs(ids) do
        if mid == id then
            slot = i
        end
        n = i
    end

    local kp = tank:getPos()
    local front = math.atan2(kp.z - tp.z, kp.x - tp.x)
    if (kp.x - tp.x) ^ 2 + (kp.z - tp.z) ^ 2 < 0.01 then
        front = 2 * math.pi - (tp.rot / 256) * 2 * math.pi
    end

    local a = front + math.rad(FLANK_ANGLES[((slot - 1) % #FLANK_ANGLES) + 1])
    local r = stop or 1.5
    local spot = { x = tp.x + math.cos(a) * r, y = tp.y, z = tp.z + math.sin(a) * r }
    local bp = bot:getPos()
    if (bp.x - spot.x) ^ 2 + (bp.z - spot.z) ^ 2 > 0.9 * 0.9 then
        BotMoveTo(id, spot.x, spot.y, spot.z)
    end

    return true
end

-- (2026-11-30, Discord SprinklesAK "Caster bots stand too far away"; the owner: "the same rules for bots as for the squad")
-- A bot that stays back (a caster, or set to mid / far range) places itself the way a squad mate does
-- (trust_controller.cpp PathOutToDistance + squad_space.lua). Since v0.4.0 it followed a reserved spot 14 yalms from the
-- monster that moved with the monster: when the monster came for it, it ran again, further, into more monsters.
--  * a monster attacking it (BotFoesOn, bots.cpp): it stands still, faces the monster and casts;
--  * its distance from the monster: its job's squad range (SQUAD_SPACE: WHM / BLM 15, RDM 9, SCH / GEO 14 ...), or the
--    mid / far distance set in the Bots tab (`keep`); it moves only when that drifts more than 4 yalms, at most every 3 s,
--    to the spot on its own line to the monster (it keeps its side, never a random angle);
--  * a White Mage stays within cure reach (17 yalms) of whoever the monster is attacking (the range comes in 2 at a time);
--  * cramped: walking in and getting nowhere for 4 s steps the range down 3 yalms (to the job's lowest); the full range is
--    tried again 3 yalms at a time after 40 s.
-- st.space holds its range for this monster.
xi.bots.CASTER = { tolerance = 4, every = 3, cure = 17, stuck = 4, step = 3, retry = 40,
                   rows = { [3] = { 15, 8 }, [4] = { 15, 8 }, [5] = { 9, 6 }, [11] = { 12, 7 }, [15] = { 15, 9 }, [17] = { 10, 6 },
                            [20] = { 14, 8 }, [21] = { 14, 8 } }, default = { 14, 8 } }
-- (unified gambits, 2026-12-05) a squad mate's engage delay (!squad delay) and Rest in fights (!squad restfight) for a bot the
-- gambit engine runs, from the player's squad settings for it (SQUAD_ENGAGE_DELAY in ms and SQUAD_RESTFIGHT in % MP, put on it
-- by the squad's rule build). True while it holds back from the fight:
--  * the delay: the monster is new to it and it is not engaged yet; it waits where it is;
--  * resting: below its MP setting, nothing attacking it, not casting, near you: it sits down (a real /heal). It gets up
--    when hit, when you go AWAY yalms off, at the setting + BAND % MP, or when the fight ends; after an interruption it sits
--    again only after COOLDOWN s. Its gambit engine runs only its "Wake to act" rules then (the wake pass, which stands it
--    up for that action); it sits down again RESIT s after (squad.lua SQUAD_F18 for squad mates).
xi.bots.REST_FIGHT = { band = 20, cooldown = 15, resit = 3, away = 10, reach = 25 }
xi.bots.fightPause = function(bot, st, leader, target)
    if not bot:getGambitsEnabled() then
        return false
    end

    local id, now = bot:getID(), os.time()
    local delay = bot:getLocalVar('SQUAD_ENGAGE_DELAY') / 1000
    if delay > 0 and not bot:isEngaged() and not st.restFight then
        if st.delayFoe ~= target:getID() then
            st.delayFoe, st.delaySince = target:getID(), now
        end

        if now - st.delaySince < delay then
            return true
        end
    end

    local RF = xi.bots.REST_FIGHT
    local threshold = bot:getLocalVar('SQUAD_RESTFIGHT')
    local maxMp = bot:getMaxMP()
    local mpp = maxMp > 0 and math.floor(bot:getMP() * 100 / maxMp) or 100
    local healing = bot:getAnimation() == xi.animation.HEALING
    local lp = leader:getPos()
    local rf = st.restFight
    if rf then
        local why = nil
        if threshold <= 0 then
            why = 'off'
        elseif bot:getHP() < rf.hp then
            why = 'hit'
        elseif (lp.x - rf.lx) ^ 2 + (lp.z - rf.lz) ^ 2 > RF.away ^ 2 then
            why = 'away'
        elseif mpp >= math.min(100, threshold + RF.band) then
            why = 'mp'
        end

        if why then
            st.restFight = nil
            print(string.format('[bots] %s stops resting in the fight: %s', bot:getName(), why))
            if why ~= 'mp' then
                st.restFightNext = now + RF.cooldown
            end

            if healing then
                BotHeal(id, false)
            end

            return false
        end

        rf.hp = bot:getHP()
        -- stood up by its engine for a Wake to act action: down again RESIT s after, once the action is over
        if not healing and not xi.bots.isCasting(bot) then
            if not rf.resitAt then
                rf.resitAt = now + RF.resit
            elseif now >= rf.resitAt then
                rf.resitAt = nil
                BotHeal(id, true)
            end
        end

        return true
    end

    if
        threshold <= 0 or
        mpp >= threshold or
        now < (st.restFightNext or 0) or
        xi.bots.isCasting(bot) or
        bot:checkDistance(leader) > RF.reach or
        (type(BotFoesOn) == 'function' and BotFoesOn(id) > 0)
    then
        return false
    end

    if bot:isEngaged() then
        BotAttackOff(id)
        st.attacking = nil
    end

    if BotIsMoving(id) then
        BotStop(id)
    end

    BotHeal(id, true)
    st.restFight = { hp = bot:getHP(), lx = lp.x, lz = lp.z }
    return true
end

xi.bots.casterTurn = function(bot, st, target, keep)
    local C, id = xi.bots.CASTER, bot:getID()
    if target == nil or not target:isAlive() then
        return
    end

    local now = os.time()
    local fp = target:getPos()
    local function face()
        pcall(function()
            bot:lookAt(fp)
        end)
    end

    -- a monster on it: stand and cast (the squad mates' rule since 2026-11-18 / 2026-11-28); (2026-12-06) and while it
    -- casts it stays where it is: an area spell lands around the caster where it stands at the end (Protectra after a step-in)
    if
        (type(BotFoesOn) == 'function' and BotFoesOn(id) > 0) or xi.bots.isCasting(bot)
    then
        if BotIsMoving(id) then
            BotStop(id)
        end

        face()
        return
    end

    local job = bot:getMainJob()
    local space = rawget(_G, 'SQUAD_SPACE')
    local row = (space and space.rowFor and space.rowFor(job)) or C.rows[job] or C.default
    if keep then
        row = { keep, math.max(6, keep - 6) }
    end

    local sp = st.space
    if not sp or sp.foe ~= target:getID() or sp.top ~= row[1] then
        sp = { foe = target:getID(), top = row[1], low = row[2], want = row[1], at = now, stuck = 0 }
        st.space = sp
    end

    local me = bot:getPos()
    local dist = math.sqrt((me.x - fp.x) ^ 2 + (me.z - fp.z) ^ 2)

    -- a White Mage in cure reach of the one the monster is on
    if job == 3 then
        local tgt = target:getTarget()
        if tgt ~= nil and tgt:isAlive() and tgt:getID() ~= id and sp.want > sp.low then
            local tp = tgt:getPos()
            if math.sqrt((me.x - tp.x) ^ 2 + (me.z - tp.z) ^ 2) > C.cure then
                sp.want, sp.at = math.max(sp.low, sp.want - 2), now
            end
        end
    end

    -- cramped: it was walking in and got nowhere
    local moved = sp.last and math.sqrt((me.x - sp.last.x) ^ 2 + (me.z - sp.last.z) ^ 2) or 1
    sp.last = { x = me.x, z = me.z }
    if dist < sp.want - C.tolerance and sp.walking and moved < 0.5 then
        sp.stuck = sp.stuck + 1
    else
        sp.stuck = 0
    end

    if sp.stuck >= C.stuck and sp.want > sp.low then
        sp.want, sp.at, sp.stuck = math.max(sp.low, sp.want - C.step), now, 0
    elseif sp.want < sp.top and now - sp.at >= C.retry then
        sp.want, sp.at = math.min(sp.top, sp.want + C.step), now
    end

    sp.walking = false
    if (dist < sp.want - C.tolerance or dist > sp.want + C.tolerance) and now >= (st.casterMoveAt or 0) and not xi.bots.isCasting(bot) then
        st.casterMoveAt = now + C.every
        local dx, dz = me.x - fp.x, me.z - fp.z
        local len = math.sqrt(dx * dx + dz * dz)
        if len < 0.1 then
            dx, dz, len = 1, 0, 1
        end

        sp.walking = true
        local x, z = fp.x + dx / len * sp.want, fp.z + dz / len * sp.want;
        (BotCombatMoveTo or BotMoveTo)(id, x, me.y, z)
    elseif not BotIsMoving(id) then
        face()
    end
end

-- (2026-11-30, Discord SprinklesAK) a bot that died with you and went to its Home Point waits there for the squad call
-- timer (the launcher's "Squad call timer", squad_config.lua call_cooldown_min, 0-30 minutes, default 5) before it
-- follows you again, as a dead squad mate cannot be called again at once. 0 minutes: it comes back as before.
xi.bots.backWaitSec = function()
    local ok, c = pcall(function()
        package.loaded['modules/custom/lua/squad_config'] = nil
        return require('modules/custom/lua/squad_config')
    end)
    local minutes = ok and type(c) == 'table' and tonumber(c.call_cooldown_min) or 5
    return math.max(0, math.min(30, minutes)) * 60
end

xi.bots.backReady = function(bot)
    local ok, at = pcall(function() return bot:getCharVar('[Bot]BackAt') end)
    if not ok or type(at) ~= 'number' or at <= 0 then
        return true
    end

    if os.time() >= at or at - os.time() > 1800 then -- (done, or a clock that went back: never stuck)
        pcall(function() bot:setCharVar('[Bot]BackAt', 0) end)
        return true
    end

    return false
end

-- (bots.cpp registers BotList & co. AFTER the Lua modules load, so this is checked when a command is used)
local function moduleBuilt()
    return type(BotList) == 'function'
end

local THINK_MS = 1000
local ZONE_FOLLOW_S = 5 -- seconds after you change area before a following bot comes after you
local MELEE_STOP = 1.5 -- yalms: how close a bot stands to a mob it is hitting
local RACES = { humem = 1, humef = 2, elvm = 3, elvf = 4, tarum = 5, taruf = 6, mithra = 7, galka = 8 }
local JOBS = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6 }

local lifeOk, life = pcall(require, 'modules/custom/lua/bots_life')
if not lifeOk or type(life) ~= 'table' then
    print('[bots] roster and town life are off: bots_life.lua could not be loaded: ' .. tostring(life))
    life = nil
end

local huntOk, hunt = pcall(require, 'modules/custom/lua/bots_hunt')
if not huntOk or type(hunt) ~= 'table' then
    print('[bots] hunting is off: bots_hunt.lua could not be loaded: ' .. tostring(hunt))
    hunt = nil
end

local craftOk, craft = pcall(require, 'modules/custom/lua/bots_craft')
if not craftOk or type(craft) ~= 'table' then
    print('[bots] crafting, gathering and the auction house are off: bots_craft.lua could not be loaded: ' .. tostring(craft))
    craft = nil
end

if craft then
    craft.setup(hunt)
end

local chatOk, talk = pcall(require, 'modules/custom/lua/bots_chat')
if not chatOk or type(talk) ~= 'table' then
    print('[bots] bot conversations are off: bots_chat.lua could not be loaded: ' .. tostring(talk))
    talk = nil
end

local partyOk, partyPlay = pcall(require, 'modules/custom/lua/bots_party')
if not partyOk or type(partyPlay) ~= 'table' then
    print('[bots] party roles are off: bots_party.lua could not be loaded: ' .. tostring(partyPlay))
    partyPlay = nil
end

local jobsOk, jobs = pcall(require, 'modules/custom/lua/bots_jobs')
if not jobsOk or type(jobs) ~= 'table' then
    print('[bots] subjobs and job changes are off: bots_jobs.lua could not be loaded: ' .. tostring(jobs))
    jobs = nil
end

local lsOk, linkshells = pcall(require, 'modules/custom/lua/bots_ls')
if not lsOk or type(linkshells) ~= 'table' then
    print('[bots] linkshells are off: bots_ls.lua could not be loaded: ' .. tostring(linkshells))
    linkshells = nil
end

local inviteOk, invites = pcall(require, 'modules/custom/lua/bots_invite')
if not inviteOk or type(invites) ~= 'table' then
    print('[bots] bot invites are off: bots_invite.lua could not be loaded: ' .. tostring(invites))
    invites = nil
end

local bcnmOk, bcnm = pcall(require, 'modules/custom/lua/bots_bcnm')
if not bcnmOk or type(bcnm) ~= 'table' then
    print('[bots] battlefields are off: bots_bcnm.lua could not be loaded: ' .. tostring(bcnm))
    bcnm = nil
end

local gearOk, gear = pcall(require, 'modules/custom/lua/bots_gear')
if not gearOk or type(gear) ~= 'table' then
    print('[bots] bot gear is off: bots_gear.lua could not be loaded: ' .. tostring(gear))
    gear = nil
end

local stackOk, stacking = pcall(require, 'modules/custom/lua/bots_stack')
if not stackOk or type(stacking) ~= 'table' then
    print('[bots] bag stacking is off: bots_stack.lua could not be loaded: ' .. tostring(stacking))
    stacking = nil
end

local petsOk, petsMod = pcall(require, 'modules/custom/lua/bots_pets')
if not petsOk or type(petsMod) ~= 'table' then
    print('[bots] pets are off: bots_pets.lua could not be loaded: ' .. tostring(petsMod))
    petsMod = nil
end

local growthOk, growth = pcall(require, 'modules/custom/lua/bots_growth')
if not growthOk or type(growth) ~= 'table' then
    print('[bots] growing while away is off: bots_growth.lua could not be loaded: ' .. tostring(growth))
    growth = nil
end

local questsOk, quests = pcall(require, 'modules/custom/lua/bots_quests')
if not questsOk or type(quests) ~= 'table' then
    print('[bots] quests and missions are off: bots_quests.lua could not be loaded: ' .. tostring(quests))
    quests = nil
end

-- teleport shouts: bots who want a Teleport, and a bot white mage who answers yours (bots_tele.lua)
local teleOk, tele = pcall(require, 'modules/custom/lua/bots_tele')
if not teleOk or type(tele) ~= 'table' then
    print('[bots] teleport shouts are off: bots_tele.lua could not be loaded: ' .. tostring(tele))
    tele = nil
end

-- written dialogue: linkshell chatter, hellos, reactions to what really happened, answers without the AI
-- (bots_dialogue.lua, lines from C:\FFXISOLO\dialogue)
local dialogueOk, dialogue = pcall(require, 'modules/custom/lua/bots_dialogue')
if not dialogueOk or type(dialogue) ~= 'table' then
    print('[bots] written dialogue is off: bots_dialogue.lua could not be loaded: ' .. tostring(dialogue))
    dialogue = nil
end

-- bot players on your friend list: how they feel about you, hellos, cheers, help offers (bots_friends.lua)
local friendsOk, friends = pcall(require, 'modules/custom/lua/bots_friends')
if not friendsOk or type(friends) ~= 'table' then
    print('[bots] bot friendships are off: bots_friends.lua could not be loaded: ' .. tostring(friends))
    friends = nil
end

-- (2026-11-21) emotes at the right moments, a memory for where it died, a life story, the town gates
-- (bots_extras.lua and the four files it loads; each has its own switch: !extras)
local botExtrasOk, botExtras = pcall(require, 'modules/custom/lua/bots_extras')
if not botExtrasOk or type(botExtras) ~= 'table' then
    print('[bots] the 2026-11-21 additions are off: bots_extras.lua could not be loaded: ' .. tostring(botExtras))
    botExtras = nil
end

xi.bots.extras = botExtras -- (bots_hunt.lua and bots_life.lua ask it where to go and how to leave)

local HUNT_CHECK = { 5 * 60, 15 * 60 } -- seconds in town between two "go hunting?" thoughts
local DEAD_ALONE = { 15, 40 }          -- seconds dead (not with you) before it returns to its Home Point
local DEAD_WITH_YOU = 180              -- with you: it waits this long for a Raise (when someone in the party can cast one)
local DEAD_NO_RAISE = 30               -- with you, but nobody in the party can Raise: it goes home after this
local REST_STILL_S = 8                 -- you stood still this long, out of a fight: a bot low on HP/MP sits down to rest

-- someone alive in the bot's party who can cast Raise (WHM 25+, RDM 35+)
local function partyCanRaise(bot)
    for _, m in pairs(bot:getParty() or {}) do
        if m:getID() ~= bot:getID() and m:isAlive() then
            local job, lvl = m:getMainJob(), m:getMainLvl()
            if (job == 3 and lvl >= 25) or (job == 5 and lvl >= 35) then
                return true
            end
        end
    end

    return false
end

local function tell(player, text)
    player:printToPlayer('[Bots] ' .. text, (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 29)
end

-- id, entity (nil when offline), row
local function botByName(name)
    if not name then
        return nil
    end

    name = string.lower(name)
    for id, row in pairs(BotList()) do
        if row.name and string.lower(row.name) == name then
            return id, (row.online and GetPlayerByID(id) or nil), row
        end
    end

    return nil
end

local function allBotIds()
    local out = {}
    for id in pairs(BotList()) do
        out[#out + 1] = id
    end

    return out
end

-- a line a bot says in your party reaches your squad mates too (squad.lua: they hear it, may answer, remember it)
local function toSquad(bot, text)
    if not (xi.v2.party and xi.v2.party.onBotSay) then
        return
    end

    for _, member in pairs(bot:getParty() or {}) do
        if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
            pcall(xi.v2.party.onBotSay, member, bot:getName(), text)
        end
    end
end

xi.bots.toSquad = toSquad

local function chat(bot, kind, text)
    BotChat(bot:getID(), kind, text)
    if kind == 4 then
        toSquad(bot, text)
    end
end

-----------------------------------
-- the brain: one decision per second per bot
-----------------------------------
local state = {} -- [bot id] = { mode = 'follow'|'stay', attacking = target id, life = town plan, hunt = field plan }

-- a bot that leaves a party on purpose (a teleport job done, its own plans) forgets who it played with, so the
-- zone-change rejoin in think() never pulls it back in. (Wrapped at the first brain start: the C++ side registers
-- BotLeaveParty after this file is loaded.)
local leaveWrapped = false
local function wrapLeaveParty()
    if leaveWrapped or type(BotLeaveParty) ~= 'function' then
        return
    end

    leaveWrapped = true
    local rawLeaveParty = BotLeaveParty
    BotLeaveParty = function(id, ...)
        local s = state[id]
        if s then
            s.withName, s.withLostAt = nil, nil
        end

        return rawLeaveParty(id, ...)
    end
end
if bcnm then
    bcnm.setup(state, hunt, craft)
end

if invites then
    invites.setup(state)
end

if craft and gear and craft.setGear then
    craft.setGear(gear)
end

if hunt then
    hunt.setup(state)
    if partyPlay and hunt.setParty then
        hunt.setParty(partyPlay)
    end

    if craft and hunt.setCraft then
        hunt.setCraft(craft) -- (2026-12-03: a full bag on a hunt is a market errand, bots_hunt.lua)
    end
end

if botExtras then
    pcall(botExtras.setup, state)
end

if quests then
    quests.setup(state, hunt, life)
end

-- (tele.setup runs after joinAskedParty exists: see below)

if growth then
    growth.setup(craft, quests, jobs, life and life.config(), gear)
end

local function realLeader(bot)
    local leader = bot:getPartyLeader()
    -- a bot leading its own exp party or battlefield run (bots_invite.lua asked you along): the bots keep to their
    -- plan and you are a guest in it, not the one they follow
    if leader and BotIsBot(leader:getID()) then
        local lst = state[leader:getID()]
        if lst and ((lst.hunt and lst.hunt.leaderOf) or (lst.bf and lst.bf.role == 'leader')) then
            return nil
        end
    end
    if leader and leader:getID() ~= bot:getID() and leader:getObjType() == xi.objType.PC and not BotIsBot(leader:getID()) then
        return leader
    end

    -- the party leader may be another bot: then follow the first real player in the party
    for _, member in pairs(bot:getParty() or {}) do
        if member:getObjType() == xi.objType.PC and not BotIsBot(member:getID()) then
            return member
        end
    end

    return nil
end

-----------------------------------
-- Camps (2026-11-17): your squad camp (!squad camp, the Squad menu's Camp row) holds the bot players in your party
-- too. They stand around the camp spot instead of following you, fight whatever anyone in the party fights within
-- CAMP_FIGHT yalms of it, and rest there when low (the camp rest switch). One of them can pull (!squad pull <name>,
-- or the menu's Puller list): it picks a monster the way the squad puller does (your pull levels and monster
-- picks), shoots it if it has a ranged weapon or tags it, and runs it back to camp.
-----------------------------------
local CAMP_FIGHT = 20
local CAMP_PULL_GIVE_UP = 120  -- seconds before a pull that went nowhere is dropped
local CAMP_PULL_FLEE_HP = 40

local function campOf(leader)
    if not (xi.v2.party and xi.v2.party.campInfo) then
        return nil
    end

    local ok, c = pcall(xi.v2.party.campInfo, leader)
    return ok and c or nil
end

local function nearCamp(c, ent, range)
    local p = ent:getPos()
    return (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 <= range * range
end

-- what to fight at camp: anything someone in your party (squad mates included) fights near camp, or the monster
-- this bot brought back
-- (2026-12-06, parity audit gap 1) the monster of your !squad attack order (squad.lua writes SQUAD_ATTACK_TARGET / _ZONE /
-- _SEEN on you), with the squad mates' rules (CTrustController::OrderedTarget): alive, a monster, in your zone, within 60
-- yalms of you, and looked at in the last 15 s (each look renews it); otherwise the order is over. nil when there is none.
xi.bots.ORDER_LEASH, xi.bots.ORDER_STALE = 60, 15
xi.bots.orderedTarget = function(leader)
    local targid = leader:getLocalVar('SQUAD_ATTACK_TARGET')
    if targid == 0 then
        return nil
    end

    local mob = GetMobByID(0x1000000 + leader:getZoneID() * 4096 + targid)
    local fresh = os.time() <= leader:getLocalVar('SQUAD_ATTACK_SEEN') + xi.bots.ORDER_STALE
    if
        mob == nil or not mob:isAlive() or mob:getObjType() ~= xi.objType.MOB or not leader:isAlive() or
        leader:getLocalVar('SQUAD_ATTACK_ZONE') ~= leader:getZoneID() or not fresh or
        leader:checkDistance(mob) > xi.bots.ORDER_LEASH
    then
        leader:setLocalVar('SQUAD_ATTACK_TARGET', 0)
        return nil
    end

    leader:setLocalVar('SQUAD_ATTACK_SEEN', os.time())
    return mob
end

-- (2026-12-06, parity audit gap 6) !squad fighton (your char var SQUAD_FIGHT_ON): you sheathed or never drew, and a monster
-- is fighting the party within 25 yalms of you (SquadPartyFoes, the squad's list): the bot fights on, as a squad mate does
-- (CTrustController::FightOnTarget). Not after !squad stop (SQUAD_FIGHT_ON_HOLD), and not at a camp (its own rules).
xi.bots.FIGHT_ON_RADIUS = 25
xi.bots.fightOnTarget = function(bot, leader)
    local f = rawget(_G, 'SquadPartyFoes')
    if
        type(f) ~= 'function' or
        leader:isEngaged() or
        leader:getCharVar('SQUAD_FIGHT_ON') == 0 or
        leader:getLocalVar('SQUAD_FIGHT_ON_HOLD') > os.time() or
        not leader:isAlive()
    then
        return nil
    end

    -- (it keeps the one it fights while that one is still on the party)
    local now = bot:isEngaged() and bot:getTarget() or nil
    local pos = leader:getPos()
    local ok, n, _, targ = pcall(f, leader, pos.x, pos.y, pos.z, xi.bots.FIGHT_ON_RADIUS)
    if not ok or type(n) ~= 'number' or n == 0 then
        return nil
    end

    if
        now and
        now:isAlive() and
        now:getObjType() == xi.objType.MOB and
        leader:checkDistance(now) <= xi.bots.FIGHT_ON_RADIUS
    then
        return now
    end

    local mob = type(targ) == 'number' and targ > 0 and GetMobByID(0x1000000 + leader:getZoneID() * 4096 + targ) or nil
    return (mob and mob:isAlive()) and mob or nil
end

-- (2026-12-06, parity audit gap 5) its gambit engine holds an area spell (Protectra, Shellra ...) until it stands close enough
-- to you (gambit_char_controller.cpp StepInHolds writes GAMBIT_STEPIN while it waits): it walks to you meanwhile
xi.bots.steppingIn = function(bot)
    return bot:getLocalVar('GAMBIT_STEPIN') ~= 0 and os.time() - bot:getLocalVar('GAMBIT_STEPIN_AT') <= 6
end

-- the walk itself: up to you, then it stands still (a character cannot start a spell while it moves)
xi.bots.stepIn = function(bot, leader)
    local id = bot:getID()
    if bot:checkDistance(leader) > 4 then
        BotFollow(id, leader, 2.5)
    elseif BotIsMoving(id) then
        BotStop(id)
    end
end

-- (2026-12-06, the user: "are bots dying a lot, and why?") one line per bot death, to count causes: level, job, zone, the
-- monster and its level, alone / bot party / with a player, party size, whether the gambit engine ran it, the party's HP
xi.bots.deathLine = function(bot, st)
    local ok, err = pcall(function()
        local foe = st.lastFoe and GetMobByID(st.lastFoe) or nil
        local party = bot:getParty() or {}
        local withPlayer, hp, n = false, 0, 0
        for _, m in pairs(party) do
            if not BotIsBot(m:getID()) then
                withPlayer = true
            end

            if m:getID() ~= bot:getID() then
                hp, n = hp + m:getHPP(), n + 1
            end
        end

        local kind = (#party <= 1 and 'solo') or (withPlayer and 'player party') or 'bot party'
        print(string.format('[bots] death: %s %s%d in %s by %s (Lv%d) | %s of %d | engine %s | party HP avg %d pct | %s',
            bot:getName(), ({ 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU',
                'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' })[bot:getMainJob()] or '?', bot:getMainLvl(),
            bot:getZone() and bot:getZone():getName() or '?', foe and foe:getName() or '?', foe and foe:getMainLvl() or 0, kind,
            math.max(1, #party), tostring(bot:getGambitsEnabled()), n > 0 and math.floor(hp / n) or 0,
            st.hunt and 'hunting' or (st.task and 'task' or 'other')))
    end)

    if not ok then
        print(string.format('[bots] death line for %s failed: %s', bot:getName(), tostring(err)))
    end
end

xi.bots.rideAlong = function(bot, leader)
    local riding = leader:hasStatusEffect(xi.effect.MOUNTED)
    local on = bot:hasStatusEffect(xi.effect.MOUNTED)
    if
        riding and not on and bot:isAlive() and not bot:isEngaged() and bot:getAnimation() == xi.animation.NONE
    then
        bot:addStatusEffect(xi.effect.MOUNTED, { power = xi.mount.CHOCOBO, duration = 1800, origin = bot, silent = true })
    elseif on and (not riding or bot:isEngaged() or leader:isEngaged()) then
        bot:delStatusEffect(xi.effect.MOUNTED)
    end
end

-- a member of the player's party (a character or a squad mate) by id, looked up now; nil when gone
xi.bots.partyMember = function(playerId, memberId)
    local player = GetPlayerByID(playerId)
    if player == nil then
        return nil
    end

    for _, m in pairs(player:getPartyWithTrusts() or {}) do
        if m:getID() == memberId then
            return m
        end
    end

    return nil
end

local function campTarget(leader, c, st)
    -- (2026-12-06, parity audit gap 8) the monster the puller brought first (SQUAD_CAMP_FOCUS on you, as the mates' campFocus)
    local focus = leader:getLocalVar('SQUAD_CAMP_FOCUS')
    if focus ~= 0 then
        local f = GetMobByID(0x1000000 + leader:getZoneID() * 4096 + focus)
        if f and f:isAlive() and f:isEngaged() and nearCamp(c, f, CAMP_FIGHT) then
            return f
        end
    end

    for _, m in pairs(leader:getPartyWithTrusts() or {}) do
        if m:isEngaged() then
            local t = m:getTarget()
            if t and t:isAlive() and t:getObjType() == xi.objType.MOB and nearCamp(c, t, CAMP_FIGHT) then
                return t
            end
        end
    end

    if st.pullMob then
        local t = GetMobByID(st.pullMob)
        if t and t:isAlive() and t:isEngaged() then
            if nearCamp(c, t, CAMP_FIGHT) then
                return t
            end
        else
            st.pullMob = nil
        end
    end

    -- (2026-11-30, Discord SprinklesAK "camp ignores monsters attacking the party") a monster on someone in the party
    -- near camp counts too, also before anyone has engaged it (the squad camp's rule: SquadPartyFoes, squad_threat.h)
    local f = rawget(_G, 'SquadPartyFoes')
    if type(f) == 'function' then
        local ok, n, _, targ = pcall(f, leader, c.x, c.y or leader:getYPos(), c.z, CAMP_FIGHT)
        if ok and type(n) == 'number' and n > 0 and type(targ) == 'number' and targ > 0 then
            local t = GetMobByID(0x1000000 + leader:getZoneID() * 4096 + targ)
            if t and t:isAlive() and t:getObjType() == xi.objType.MOB and nearCamp(c, t, CAMP_FIGHT) then
                return t
            end
        end
    end

    return nil
end

-- its own spot around the camp (so a few bots don't stand inside each other)
local function campSpot(bot, st, c)
    if not st.campSpot or st.campSpot.zone ~= c.zone or st.campSpot.cx ~= c.x or st.campSpot.cz ~= c.z then
        -- (2026-11-19, Impending Descent: still no rest at camp) a random spot could be inside a rock or off the
        -- navmesh; the bot then walked at it for ever and never counted as there, so it never sat. Only walkable spots
        -- now (else the camp spot itself), and campStuck() below settles a bot that can't get any closer.
        local zone = bot:getZone()
        local spot = nil
        for _ = 1, 8 do
            local a, r = math.random() * 2 * math.pi, 2 + math.random() * 2
            local p = { x = c.x + math.cos(a) * r, y = c.y, z = c.z + math.sin(a) * r }
            if not zone or not zone.isNavigablePoint or zone:isNavigablePoint(p) then
                spot = p
                break
            end
        end

        spot = spot or { x = c.x, y = c.y, z = c.z }
        st.campSpot = { zone = c.zone, cx = c.x, cz = c.z, x = spot.x, y = spot.y, z = spot.z }
        st.campNear, st.campStuck = nil, 0
    end

    return st.campSpot
end

-- true once a bot walking to its camp spot stops getting closer (a few checks in a row): it takes where it stands
local function campStuck(bot, st, d2)
    if st.campNear and d2 >= st.campNear - 0.25 then
        st.campStuck = (st.campStuck or 0) + 1
    else
        st.campStuck = 0
    end

    st.campNear = d2
    if (st.campStuck or 0) >= 4 and d2 < 10 * 10 then
        local bp = bot:getPos()
        st.campSpot.x, st.campSpot.y, st.campSpot.z = bp.x, bp.y, bp.z
        st.campNear, st.campStuck = nil, 0
        return true
    end

    return false
end

-- the bot puller, once a second; true while it is busy with a pull
local function campPullTurn(bot, st, leader, c)
    local id = bot:getID()
    if c.pullerBot ~= id or c.paused then
        st.pull = nil
        return false
    end

    local t = os.time()
    local p = st.pull
    if p == nil then
        if campTarget(leader, c, st) or t < (st.pullNext or 0) or bot:getHPP() < 70 or bot:isEngaged() then
            return false
        end

        local mob = xi.v2.party.campPickFor and xi.v2.party.campPickFor(leader)
        if not mob then
            st.pullNext = t + 5
            return false
        end

        st.pull = { mob = mob:getID(), since = t, phase = 'go' }
        if xi.v2.party.campCountPull then
            pcall(xi.v2.party.campCountPull, leader)
        end

        chat(bot, 4, ({ 'pulling ' .. mob:getName(), 'getting one', 'brb with a ' .. mob:getName(), 'pull incoming soon' })[math.random(1, 4)])
        return true
    end

    local mob = GetMobByID(p.mob)
    if not mob or not mob:isAlive() or t - p.since > CAMP_PULL_GIVE_UP then
        if mob and mob:isAlive() and p.phase == 'go' then
            chat(bot, 4, 'cant get to it, coming back')
        end

        st.pull, st.pullNext = nil, t + 10
        BotMoveTo(id, c.x, c.y, c.z)
        return false
    end

    if p.phase == 'go' then
        if
            mob:isEngaged() and not (mob:getTarget() and mob:getTarget():getID() == id)
        then
            st.pull, st.pullNext = nil, t + 5 -- (someone else got it)
            return false
        end

        local d = bot:checkDistance(mob)
        local ranged = false
        pcall(function()
            ranged = bot:getEquipID(xi.slot.RANGED) ~= 0
        end)

        if mob:isEngaged() then
            BotAttackOff(id)
            p.phase = 'back'
        elseif partyPlay and partyPlay.pullOpen then
            -- (unified AI, B10) it opens as a squad mate puller: your opener for it, Provoke, a pull spell, a real ranged weapon
            if not partyPlay.pullOpen(bot, leader, mob, p) then
                if d <= 3 then
                    BotAttack(id, mob)
                else
                    BotFollow(id, mob, 2)
                end
            end
        elseif ranged and BotShoot and d <= 18 then
            BotStop(id)
            pcall(function()
                bot:lookAt(mob:getPos())
            end)

            if t >= (p.shotAt or 0) then
                p.shotAt = t + 4
                BotShoot(id, mob)
            end
        elseif d <= 3 then
            BotAttack(id, mob)
        else
            BotFollow(id, mob, 2)
        end

        return true
    end

    -- back to camp with it on its tail (or too hurt: it drops the pull and runs)
    if bot:getHPP() < CAMP_PULL_FLEE_HP then
        chat(bot, 4, 'too hurt, help!')
    end

    if nearCamp(c, bot, 4) then
        st.pullMob, st.pull, st.pullNext = p.mob, nil, t + 8 -- (the camp fight takes over)
        return false
    end

    -- (B10: sent every tick while already disengaged, the server refused it each time: "Character is not engaged")
    if bot:isEngaged() then
        BotAttackOff(id)
    end

    BotMoveTo(id, c.x, c.y, c.z)
    return true
end

local think

-- its own story: a few things that happened to it lately (it brings them up when you chat: bots_chat_ai.py keeps them)
local function diary(bot, text, public)
    local st = state[bot:getID()]
    if not st or not text or text == '' then
        return
    end

    st.events = st.events or {}
    table.insert(st.events, { t = os.time(), text = text })
    while #st.events > 5 do
        table.remove(st.events, 1)
    end

    -- (2026-11-21) the ones worth remembering go into its life story (bots_story.lua)
    if botExtras then
        pcall(botExtras.onDiary, bot, text, public)
    end

    -- the bigger news gets around the server (other bots may talk about it)
    if public and growth and growth.addNews then
        pcall(growth.addNews, bot:getName() .. ' ' .. text)
    end

    -- in a linkshell you are in, it may mention it and the others react (bots_dialogue.lua)
    if linkshells and linkshells.onBotEvent then
        pcall(linkshells.onBotEvent, bot, text)
    end
end

xi.bots.diary = function(bot, text, public)
    pcall(diary, bot, text, public)
end

-- what changed since its last look: a level up, a new job, a death, the people in its party
local DIARY_JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
local function noticeChanges(bot, st)
    local lvl, job = bot:getMainLvl(), bot:getMainJob()
    if st.lastLvl and lvl > st.lastLvl then
        diary(bot, string.format('hit level %d on %s', lvl, DIARY_JOBS[job] or '?'), lvl % 5 == 0)
    end

    if st.lastJob and job ~= st.lastJob then
        diary(bot, 'switched to ' .. (DIARY_JOBS[job] or '?'))
    end

    -- (2026-11-21) a real level up, one level more on the same job (not a job change, not the end of a level sync)
    if botExtras and st.lastLvl and st.lastJob == job and lvl == st.lastLvl + 1 then
        pcall(botExtras.onLevel, bot, st)
    end

    st.lastLvl, st.lastJob = lvl, job
    -- (the monster it fights, for the death line below: the target is gone once it is dead)
    local foeNow = bot:getTarget()
    if foeNow and foeNow:getObjType() == xi.objType.MOB then
        st.lastFoe = foeNow:getID()
    end

    if bot:isDead() and not st.diedNoted then
        st.diedNoted = true
        xi.bots.deathLine(bot, st)
        if botExtras then
            pcall(botExtras.onDeath, bot, st) -- (out hunting: it stays away from there for a while, bots_memory.lua)
        end

        local zone = bot:getZone()
        diary(bot, 'got killed' .. (zone and (' in ' .. zone:getName():gsub('_', ' ')) or ''))
    elseif not bot:isDead() then
        st.diedNoted = nil
    end

    if bot:getPartySize() > 1 and os.time() >= (st.partyNoted or 0) then
        st.partyNoted = os.time() + 60
        local names = {}
        for _, m in pairs(bot:getParty() or {}) do
            if m:getID() ~= bot:getID() and m:getObjType() == xi.objType.PC and #names < 3 then
                names[#names + 1] = m:getName()
            end
        end

        if #names > 0 then
            st.lastParty = table.concat(names, ', ')
        end
    end
end

local WAIT_FOR_LEADER = 45 -- (2026-11-30) seconds a bot in a party waits for its player to come back from a zone change

local function schedule(bot, token)
    bot:timer(THINK_MS, function(b)
        think(b, token)
    end)
end

think = function(bot, token)
    local id = bot:getID()
    if not BotIsBot(id) then
        return
    end

    local st = state[id]
    local online
    if BotIsOnline then
        online = BotIsOnline(id)
    else
        local list = BotList()
        online = list[id] and list[id].online
    end

    if not online or not st or st.token ~= token then
        return -- logged out, or logged in again (a newer brain runs): this one stops
    end

    pcall(noticeChanges, bot, st)
    if stacking and not st.stackErr then
        local okS, err = pcall(stacking.check, bot) -- (loose items into stacks: bots_stack.lua)
        if not okS then
            st.stackErr = true
            print('[bots] bag stacking failed: ' .. tostring(err))
        end
    end

    if friends then
        pcall(friends.notice, bot, st) -- (time with you, being raised with you, its level ups for its friends)
    end

    if botExtras then
        pcall(botExtras.tick, bot, st) -- (2026-11-21: emotes at the right moments, bots_social.lua)
    end

    -- a Blue Mage bot: learns blue magic from what it defeats (spells from scrolls) and keeps its set spells up to
    -- date (bots_party.lua)
    if partyPlay and (bot:getMainJob() == 16 or bot:getSubJob() == 16) then
        if partyPlay.hookBlue and bot:getMainJob() == 16 then
            pcall(partyPlay.hookBlue, bot, st)
        end

        if partyPlay.learn then
            pcall(partyPlay.learn, bot)
        end

        if partyPlay.setBlue then
            pcall(partyPlay.setBlue, bot, st)
        end
    end

    -- (2026-12-11, Gambits on bot bodies B) a squad mate's body: a WS gear set still on after an interrupted weapon skill
    -- comes off (modules/custom/v2/wsset.lua)
    if xi.v2 and xi.v2.wsset and xi.v2.wsset.tick then
        pcall(xi.v2.wsset.tick, bot)
    end

    -- asleep, petrified, stunned, terrorised, charmed: it can do nothing, and it must not walk either. (It kept
    -- trying to attack, cast and stand up every few seconds - the server refused each one - and its movement was
    -- still being sent, so a sleeping bot could slide along after its target.)
    if not bot:isDead() then
        local okHeld, held = pcall(function()
            return bot:hasPreventActionEffect()
        end)
        if okHeld and held then
            BotStop(id)
            schedule(bot, token)
            return
        end
    end
    local leader = realLeader(bot)
    -- (2026-11-30, Discord SprinklesAK B15 / B18) while you change areas your character is not in the party for a moment,
    -- so the bot found no player: it dropped the Rule Set, role and range you gave it, and ran a tick of its own life
    -- (it started its subjob quest, then dropped it when you came back). A bot still in a party whose player it saw
    -- within WAIT_FOR_LEADER seconds now just waits for that player.
    if not leader and st.leaderSeenAt and os.time() - st.leaderSeenAt < WAIT_FOR_LEADER and bot:getPartySize() > 1 then
        schedule(bot, token)
        return
    end
    if not leader and partyPlay and partyPlay.dropIfLeft then
        pcall(partyPlay.dropIfLeft, bot) -- (the settings and Rule Set you gave it end with your party)
    end

    -- you are a different character object once you zone, and a party entry can still name the old one for a
    -- moment. Look the name up in the live world every time: GetPlayerByName finds nothing between zones, so
    -- the bot waits a tick instead of using a dead handle (that is what crashed the map server).
    if leader then
        leader = GetPlayerByName(leader:getName()) or nil
        -- (2026-11-19, Impending Descent: a WHM came back from a party death as a BLM) between zones the lookup
        -- finds nothing, and with no leader the bot ran its town life for that tick: subjob levelling, back to its
        -- main job, job quests. A bot in your party just waits for you instead.
        if leader == nil then
            schedule(bot, token)
            return
        end
    end

    -- (2026-11-21, Sunie: a bot that joined by tell while her squad mate was out dropped out of the party when she
    -- zoned, and never followed) remember who it plays with; if the party is gone right after either of them changed
    -- area (not a kick or a leave: those happen in one area, and BotLeaveParty below forgets the player first), join
    -- that player again and keep following.
    if leader then
        st.withName, st.withZone, st.myZone, st.withLostAt = leader:getName(), leader:getZoneID(), bot:getZoneID(), nil
        st.leaderSeenAt = os.time()
        -- (2026-11-30, SprinklesAK B15) the Rule Set, role and range you gave this bot before come back when it plays
        -- with you again (saved on your character, per bot)
        if partyPlay and partyPlay.restore then
            pcall(partyPlay.restore, bot, leader)
        end
    elseif st.withName and st.mode == 'follow' then
        st.withLostAt = st.withLostAt or os.time()
        local p = GetPlayerByName(st.withName)
        if p then
            local zoned = p:getZoneID() ~= st.withZone or bot:getZoneID() ~= st.myZone
            local name = st.withName
            st.withName, st.withLostAt = nil, nil
            if zoned and bot:getPartySize() <= 1 and BotJoinParty and BotJoinParty(id, p:getID()) then
                print(string.format('[bots] %s lost %s\'s party on a zone change and joined again', bot:getName(), name))
                st.awaySince, st.attacking = nil, nil
                if p:getZoneID() == bot:getZoneID() then
                    BotFollow(id, p, 3)
                end

                schedule(bot, token)
                return
            end
        elseif os.time() - st.withLostAt > 60 then
            st.withName, st.withLostAt = nil, nil
        end
    end

    -- walls: inside one, behind one from its leader, or cut off from a leader it follows: walked back (then put back)
    if xi.navguard and not bot:isDead() then
        -- (2026-11-30, Discord SprinklesAK) at camp it holds the camp spot, not the leader: being far from a leader who
        -- walked off is not "cut off" (it was put back next to the leader, away from camp)
        local atCamp = leader ~= nil and campOf(leader) ~= nil
        xi.navguard.watch(bot, { kind = 'bot', owner = leader, follow = leader ~= nil and not atCamp and st.mode == 'follow' and not st.hunt and not bot:isEngaged() })
    end

    -- when it was last seen playing (bots_growth.lua: what it does while you are away is counted from here).
    -- (This sat inside the "dead" branch below by mistake, so it only ran for a bot that had just died.)
    if growth and os.time() >= (st.seenAt or 0) then
        st.seenAt = os.time() + 300
        pcall(growth.seen, bot)
    end

    -- Level Sync stays on for 30 s after a synced party ends, and the server refuses every invite to someone
    -- who has it: a bot that is not in a party any more drops it at once, so you (or a bot leader) can invite it
    local synced = xi.effect and xi.effect.LEVEL_SYNC and bot:hasStatusEffect(xi.effect.LEVEL_SYNC) or false
    if synced and bot:getPartySize() <= 1 then
        pcall(function()
            bot:delStatusEffectSilent(xi.effect.LEVEL_SYNC)
        end)
        synced = false
    end

    -- (2026-12-04) gear under Level Sync. The server takes off every piece above the synced level (gear is not
    -- scaled here, as on Phoenix) and nothing went on in its place: a bot fought with empty slots, and kept them for up
    -- to an hour after the sync, until its next look at its gear in town. Now, when the sync takes hold (or moves to a
    -- lower member), it wears the best pieces it still has in its bag for the synced level, the way players kept old
    -- gear for syncing; when the sync ends it puts its own gear back on at once.
    local syncLvl = synced and bot:getMainLvl() or nil
    if syncLvl ~= st.syncLvl then
        st.syncLvl = syncLvl
        if gear then
            pcall(gear.equipOwned, bot)
        end
    end

    if bot:isDead() and not (st.hunt and hunt) then
        st.deadAt = st.deadAt or os.time()
        -- (2026-11-28, Discord "Telling a Squad member to raise is not working") a Raise (or its own Reraise) offered: accept it
        -- after a short pause, as a player does. Nothing accepted it before: the bot stayed down, and every later Raise on it
        -- was refused while that menu stood open.
        local okR, offered = pcall(function() return bot:hasRaiseTractorMenu() end)
        if okR and offered and BotAcceptRaise then
            st.raiseSeen = st.raiseSeen or (os.time() + math.random(3, 8))
            if os.time() >= st.raiseSeen then
                st.raiseSeen = nil
                if BotAcceptRaise(id) then
                    -- (2026-12-08) it is up again: the next tick goes on as alive. Falling through reached the Home Point
                    -- timer below with deadAt cleared, the arithmetic failed and the bot's brain stopped for good
                    st.deadAt, st.deadWait = nil, nil
                    schedule(bot, token)
                    return
                end
            end
        else
            st.raiseSeen = nil
        end

        local wait = leader and (partyCanRaise(bot) and DEAD_WITH_YOU or DEAD_NO_RAISE) or (st.deadWait or math.random(DEAD_ALONE[1], DEAD_ALONE[2]))
        if st.releaseNow then
            wait, st.releaseNow = 0, nil -- (you said "release" in party chat)
        end
        st.deadWait = wait
        if os.time() - st.deadAt >= wait and BotHomepoint then
            st.deadAt, st.deadWait = nil, nil
            -- (2026-11-30, Discord SprinklesAK "dead bots come back at full HP after 30 s") with a leader it waits at its Home
            -- Point for the squad call timer (as a squad mate does) before it comes back to you
            if leader then
                pcall(function() bot:setCharVar('[Bot]BackAt', os.time() + xi.bots.backWaitSec()) end)
            end
            BotHomepoint(id)
            return -- it zones to its Home Point: a new brain starts there
        end

        schedule(bot, token)
        return
    end

    st.deadAt, st.deadWait = nil, nil
    if xi.bots.caskets then
        local okCasket, busy = pcall(xi.bots.caskets.tick, bot, state)
        if okCasket and busy then
            schedule(bot, token)
            return
        elseif not okCasket and os.time() >= (st.casketErrorAt or 0) then
            st.casketErrorAt = os.time() + 30
            print('[bots-caskets] ' .. bot:getName() .. ': ' .. tostring(busy))
        end
    end
    -- the bot invited you, so it leads: hand the leader role to you (tried at most every 10 s)
    if leader and bot:getPartyLeader() and bot:getPartyLeader():getID() == id and (st.leadAt or 0) <= os.time() then
        st.leadAt = os.time() + 10
        BotMakeLeader(id, leader:getName())
    end

    if leader and life then
        life.leaveTown(bot, st)
    end

    if leader and st.trip then
        st.trip = nil -- (2026-11-21: you invited it on its way to the gate; the hunt it had planned is off)
    end

    if leader and st.hunt then
        st.hunt = nil -- it joined you: its own hunt is over
    end

    if leader then
        st.errand = nil -- (2026-12-03: nor a market errand from that hunt)
        st.seek = nil -- (2026-12-04: nor is it looking for a bot party any more)
    end

    if leader and st.task and craft then
        craft.drop(bot, st)
    end

    if leader and st.quest and quests then
        quests.drop(bot, st)
    end

    if leader and st.bf and bcnm then
        bcnm.drop(bot, st)
    end

    local camp = (leader and leader:getZoneID() == bot:getZoneID() and st.mode ~= 'stay') and campOf(leader) or nil
    if camp and campPullTurn(bot, st, leader, camp) then
        schedule(bot, token)
        return -- (out pulling for the camp)
    end

    if
        leader and leader:getZoneID() == bot:getZoneID() and bot:getGambitsEnabled()
    then
        -- (2026-12-06, parity audit gap 8) the camp (or none) on the bot, as squad.lua campApply puts it on a mate: the
        -- engine's camp reach (InCampOrRoaming) reads it
        if type(xi.v2.party.campApply) == 'function' then
            pcall(xi.v2.party.campApply, leader, bot)
        end

        -- (2026-12-06, parity audit gap 9) Actions OFF for this bot (every switch off: SQUAD_IDLE, squad_actions.lua): it stops
        -- following, engaging and keeping its range, as a mate does; it lets go of a fight you are not in
        -- (the switch value is the truth, as squad_actions.lua reads it for a mate: SQUAD_SW_<its id> = 1 is "all off")
        -- (Gambits-only plan, N4) the switches are gone: only SQUAD_IDLE (the idle rest) stops it now
        if bot:getLocalVar('SQUAD_IDLE') == 1 then
            if bot:isEngaged() and not leader:isEngaged() then
                BotAttackOff(id)
            end

            if BotIsMoving(id) then
                BotStop(id)
            end

            schedule(bot, token)
            return
        end
    end

    if leader and leader:getZoneID() == bot:getZoneID() then
        -- (2026-12-06, parity audit: mounts) you ride: it rides along on a chocobo (the real Mounted effect, so it keeps your
        -- pace: bots.cpp moves it by its own speed), as squad mates do; off when you get off or it fights (checked first:
        -- a mounted character cannot act)
        xi.bots.rideAlong(bot, leader)
        -- (2026-12-11, Discord: petrified, the squad ignored !squad attack) your !squad attack order comes first and holds
        -- until its monster is dead or you say !squad stop, also while you fight something else yourself: picking a target
        -- and engaging it is not an order to the squad. Then your own target again. At a camp, within the camp's reach.
        local target = xi.bots.orderedTarget(leader)
        if target and camp and not nearCamp(camp, target, CAMP_FIGHT) then
            target = nil
        end

        if target == nil and camp then
            target = campTarget(leader, camp, st)
        elseif target == nil then
            target = leader:isEngaged() and leader:getTarget() or nil
            -- (2026-12-06, parity audit gap 9) !squad engage normal (TrustEngageType 2): it joins after your first action on
            -- the monster (its enmity on you), as the mates wait for your first swing
            if
                target and bot:getGambitsEnabled() and leader:getCharVar('TrustEngageType') == 2 and not bot:isEngaged()
            then
                local okE, acted = pcall(function()
                    return target:getCE(leader) + target:getVE(leader) > 0
                end)

                if okE and not acted then
                    target = nil
                end
            end

            -- (2026-12-06, parity audit gap 6) you are not fighting: (!squad fighton) a monster fighting the party near you, as
            -- a squad mate takes them (CTrustController FightOnTarget)
            if target == nil and bot:getGambitsEnabled() then
                target = xi.bots.fightOnTarget(bot, leader)
            end
        end

        -- (2026-12-06, parity audit) the squad's skillchain wait (squad_chain.lua): a bot that opens holds its weapon skill
        -- until a closer (a mate or a bot) has the TP, as a mate opener does
        -- (a thief opener is left out: the chain wait's Thief step, squadThfPrime, is a trust's; its managed Sneak / Trick
        -- Attack holds its weapon skill already)
        local thief = bot:getMainJob() == xi.job.THF or bot:getSubJob() == xi.job.THF
        if
            not thief and
            bot:getGambitsEnabled() and
            type(SQUAD_CHAIN) == 'table' and
            type(SQUAD_CHAIN.tick) == 'function'
        then
            pcall(SQUAD_CHAIN.tick, bot, leader, target, target ~= nil and target:isAlive() and bot:isEngaged(), os.time())
        end

        if st.restFight and not (target and target:isAlive()) then
            st.restFight = nil -- (the fight is over: resting with you is decided below)
        end

        -- (unified gambits) the squad's engage delay and Rest in fights for this bot: it holds back from the fight, and its
        -- gambit engine runs only what it may then (its "Wake to act" rules while it rests)
        local held = target and target:isAlive() and st.mode ~= 'stay' and xi.bots.fightPause(bot, st, leader, target)
        if held then
            if partyPlay then
                partyPlay.act(bot, st, leader, target)
            end
        elseif target and target:isAlive() and st.mode ~= 'stay' then
            st.resting = nil -- (BotHeal(id, false) below stands it up)
            -- assist: attack what the leader attacks, and stand next to it (a mage that does not melee stays behind you)
            local back = partyPlay and partyPlay.stayBack(bot)
            if back then
                -- (unified gambits) a mage that does not melee engages too, as a squad mate does (it keeps its distance and
                -- casts): the gambit engine runs its fight rules, with the monster as its target, only while it is engaged
                if partyPlay.ENGINE and bot:getGambitsEnabled() and not xi.bots.isCasting(bot) and
                    (st.attacking ~= target:getID() or (not bot:isEngaged() and os.time() >= (st.attackAt or 0))) then
                    st.attackAt = os.time() + 3
                    st.attacking = BotAttack(id, target) and target:getID() or nil
                end

                if camp then
                    local spot = campSpot(bot, st, camp) -- (at camp: casts from its spot, not next to you)
                    local bp = bot:getPos()
                    if type(BotFoesOn) == 'function' and BotFoesOn(id) > 0 then
                        -- (2026-11-30) a monster on it: it stands and casts, as a squad mate does
                        if BotIsMoving(id) then
                            BotStop(id)
                        end
                    elseif type(BotCombatMoveTo) == 'function' then
                        if not xi.bots.isCasting(bot) then
                            BotCombatMoveTo(id, spot.x, spot.y, spot.z)
                        end
                    elseif (bp.x - spot.x) ^ 2 + (bp.z - spot.z) ^ 2 > 2.5 * 2.5 and not BotIsMoving(id) then
                        BotMoveTo(id, spot.x, spot.y, spot.z)
                    end
                else
                    -- (2026-11-30) the squad mates' rules (xi.bots.casterTurn above): its job's squad range, or the mid / far
                    -- distance set in the Bots tab (2026-11-27); it stands still while a monster is on it
                    if xi.bots.steppingIn(bot) and not xi.bots.isCasting(bot) then
                        xi.bots.stepIn(bot, leader) -- (stepping in for an area spell of its own: Protectra ...)
                    elseif bot:getLocalVar('SQUAD_POSITION') == 3 and bot:getGambitsEnabled() then
                        BotFollow(id, leader, 2.5) -- (unified gambits: !squad position <bot> withyou)
                    elseif xi.bots.behindTankTurn(bot, target, (partyPlay.standOff and partyPlay.standOff(bot)) or
                        (xi.bots.CASTER.rows[bot:getMainJob()] or xi.bots.CASTER.default)[1], false) then
                        -- (2026-12-10) !squad position <bot> tank: behind the tank, on the line from the monster
                    else
                        xi.bots.casterTurn(bot, st, target, partyPlay.standOff and partyPlay.standOff(bot))
                    end
                end
            else
                -- (the attack is sent again until the server really has it engaged: a refused packet used to
                --  leave the bot standing next to the monster, sure it was already fighting)
                if not xi.bots.isCasting(bot) and (st.attacking ~= target:getID() or (not bot:isEngaged() and os.time() >= (st.attackAt or 0))) then
                    st.attackAt = os.time() + 3
                    BotHeal(id, false)
                    st.attacking = BotAttack(id, target) and target:getID() or nil
                end

                -- (unified gambits) !squad position <bot> withyou: it fights from your side, not by the monster (as a squad mate)
                if bot:getLocalVar('SQUAD_POSITION') == 3 and bot:getGambitsEnabled() then
                    BotFollow(id, leader, 2.5)
                elseif xi.bots.behindTankTurn(bot, target, MELEE_STOP, true) then
                    -- (2026-12-10) !squad position <bot> tank: at the tank's side, so the monster does not turn for it
                elseif
                    not xi.bots.thiefTurn(bot, target, leader) and not xi.bots.flankTurn(bot, target, MELEE_STOP)
                then
                    BotFollow(id, target, MELEE_STOP)
                end
                -- the server only lets a character swing at (or weapon skill) something it faces
                if not BotIsMoving(id) then
                    pcall(function()
                        bot:lookAt(target:getPos())
                    end)
                end
            end

            -- a pet job in your party: its pet fights what you fight
            if petsMod then
                pcall(petsMod.fight, bot, st, target)
            end

            -- its job: the squad mates' job profile (cures, buffs, provoke, nukes ...), else a weapon skill at 100% TP
            local acted = partyPlay and partyPlay.act(bot, st, leader, target)
            if not acted and not back and hunt and hunt.weaponSkillTurn then
                hunt.weaponSkillTurn(bot, st, target)
            end
        else
            if st.attacking and bot:isEngaged() then
                BotAttackOff(id)
            end

            st.attacking = nil

            -- (2026-12-11, Gambits on bot bodies A) a Summoner: its Summoner section between fights (between pulls, the
            -- chosen avatar back)
            if petsMod and petsMod.idle then
                pcall(petsMod.idle, bot, st)
            end

            -- resting with you: when you /heal, or when it is low and you have stood still for a few seconds;
            -- up again when you move off or a fight starts
            local lp = leader:getPos()
            local moved = st.lpos ~= nil and ((lp.x - st.lpos.x) ^ 2 + (lp.z - st.lpos.z) ^ 2) > 1
            st.lpos = lp
            if moved or not st.stillSince then
                st.stillSince = os.time()
            end

            -- (casters sit for MP too, and stay down until full: 2026-11-17)
            -- (2026-12-11, A after v0.4.22) a Summoner keeping its avatar out does not sit for MP while its MP is above its
            -- "Between pulls" line, nor with you, as a squad-mate trust (bots_pets.lua Pets.keepsAvatarUp)
            local okKeep, keepUp = false, false
            if petsMod and petsMod.keepsAvatarUp then
                okKeep, keepUp = pcall(petsMod.keepsAvatarUp, bot)
                keepUp = okKeep and keepUp == true
            end

            local hurt = bot:getHPP() < 70 or (not keepUp and bot:getMaxMP() > 0 and bot:getMPP() < 75)
            local full = bot:getHPP() >= 100 and (keepUp or bot:getMaxMP() == 0 or bot:getMPP() >= 100)
            local leaderRests = xi.animation and leader:getAnimation() == xi.animation.HEALING and not keepUp
            -- (2026-11-22, K-Andy: "when you sit down your group should also") when you /heal the bot sits with you even
            -- at full HP and MP, and gets up when you do; on its own it still only sits when it is low
            -- (2026-12-06, parity audit gap 9) !squad idlerest off (SQUAD_IDLEREST_OFF): it sits only when you /heal, as the mates
            local idleRest = leader:getCharVar('SQUAD_IDLEREST_OFF') ~= 1
            -- (2026-12-07 request matrix) not while it works on a party chat request: each cast took MP, it sat down for it,
            -- and the next cast of the request was refused while it stood up again
            local onRequest = (st.requestUntil or 0) > os.time()
            local wantRest = not camp and not onRequest and (leaderRests or (idleRest and not full and hurt and os.time() - st.stillSince >= REST_STILL_S))
                and bot:checkDistance(leader) < 10
            -- (2026-12-08, items like mates) a juice first when its MP is low, as a mate drinks one; it sits once the drink is down
            if
                wantRest and
                not st.resting and
                partyPlay and
                partyPlay.engineDrives(bot, leader) and
                (partyPlay.juice(bot, st) or os.time() - bot:getLocalVar('GAMBIT_ITEM_AT') < 3)
            then
                wantRest = false
            end

            if wantRest and not st.resting then
                st.resting = true
                BotStop(id)
                -- (A) a Summoner lets its avatar go before it sits (its upkeep costs MP), as a squad Summoner does
                if petsMod and petsMod.rest then
                    pcall(petsMod.rest, bot, st)
                end

                BotHeal(id, true)
            elseif st.resting and not camp and (moved or (full and not leaderRests)) then
                st.resting = nil
                BotHeal(id, false)
            end

            if camp then
                -- holding camp: back to its spot, then rest there when low (the camp rest switch)
                local spot = campSpot(bot, st, camp)
                local bp = bot:getPos()
                local d2 = (bp.x - spot.x) ^ 2 + (bp.z - spot.z) ^ 2
                if d2 > 2.5 * 2.5 and not campStuck(bot, st, d2) then
                    if st.resting then
                        st.resting = nil
                        BotHeal(id, false)
                    end

                    -- (a new plan every think made the walk restart each second: now when it stands, or every 3 s)
                    if not BotIsMoving(id) or os.time() >= (st.campMoveAt or 0) then
                        st.campMoveAt = os.time() + 3
                        BotMoveTo(id, spot.x, spot.y, spot.z)
                    end
                else
                    -- (2026-11-18, Impending Descent: at camp they never sat) they also sit when you /heal, and when a
                    -- little low (the same as away from camp); a last step towards the spot no longer keeps them up
                    local restOn = not (xi.v2.party and xi.v2.party.campRestOn) or xi.v2.party.campRestOn(leader)
                    local low = bot:getHPP() < 80 or (not keepUp and bot:getMaxMP() > 0 and bot:getMPP() < 75)
                    -- (2026-11-22, K-Andy) with you at camp too: full or not, it sits while you /heal
                    if
                        restOn and
                        (leaderRests or (low and not full)) and
                        not st.resting and
                        (st.requestUntil or 0) <= os.time()
                    then
                        st.resting = true
                        BotStop(id)
                        -- (A) a Summoner lets its avatar go before it sits at camp too
                        if petsMod and petsMod.rest then
                            pcall(petsMod.rest, bot, st)
                        end

                        BotHeal(id, true)
                    elseif st.resting and full and not leaderRests then
                        st.resting = nil
                        BotHeal(id, false)
                    end
                end
            elseif st.resting then
                -- (sitting: it stays put)
            elseif st.mode == 'follow' and leaderRests and bot:checkDistance(leader) >= 10 then
                -- (2026-11-30, Discord SprinklesAK) you /heal and it is too far to sit with you (it only sits within 10 yalms;
                -- the follow formation can hold it further back): it walks up to 3 yalms from you, then sits above
                if not BotIsMoving(id) or os.time() >= (st.restWalkAt or 0) then
                    st.restWalkAt = os.time() + 3
                    local bp = bot:getPos()
                    local dx, dz = bp.x - lp.x, bp.z - lp.z
                    local len = math.sqrt(dx * dx + dz * dz)
                    if len < 0.1 then
                        dx, dz, len = 1, 0, 1
                    end

                    BotMoveTo(id, lp.x + dx / len * 3, lp.y, lp.z + dz / len * 3)
                end
            elseif st.mode == 'follow' then
                -- (2026-12-06, parity audit gap 5) close up: this bot steps in for its own area spell, or another caster asked
                -- the party to gather around you for one (SQUAD_GATHER, as squad mates do)
                if xi.bots.isCasting(bot) then
                    -- (it stays put until the spell is out: an area spell lands around it where it stands)
                elseif (st.requestUntil or 0) > os.time() then
                    -- (a party chat request walks it: requestRun / requestArea)
                elseif xi.bots.steppingIn(bot) then
                    xi.bots.stepIn(bot, leader)
                else
                    -- (2026-12-06, parity audit gap 9) !squad follow close | far (SQUAD_FOLLOW 1 / 2), as the mates: 0.7x / 1.8x
                    local style = leader:getCharVar('SQUAD_FOLLOW')
                    local dist = (style == 1 and 2.1) or (style == 2 and 5.4) or 3
                    BotFollow(id, leader, leader:getLocalVar('SQUAD_GATHER') > os.time() and 1.5 or dist)
                end
            else
                BotStop(id)
            end

            -- between fights: cures and buffs. While resting only a real emergency (someone under 50% HP) gets it up;
            -- a buff or top-up cure used to stand it up for good, so a white mage healed once and then stood
            -- there with no MP (Impending Descent, 2026-11-17)
            local emergency = false
            if st.resting then
                for _, m in pairs(bot:getParty() or {}) do
                    if m:isAlive() and m:getZoneID() == bot:getZoneID() and m:getHPP() < 50 and bot:checkDistance(m) < 20 then
                        emergency = true
                    end
                end
            end

            -- (2026-11-22) a bot that sits only to keep you company (you /heal, it is full) still does its job: before it
            -- sat with you it stood there and cured you, and it must not stop now. Once a cure has cost it MP it is no
            -- longer full, so from then on it rests for itself and only an emergency gets it up.
            if partyPlay and (not st.resting or emergency or (leaderRests and full)) then
                partyPlay.act(bot, st, leader, nil)
            end

            -- still meant to be resting but standing (a cast stood it up): sit back down once the spell is done
            if st.resting and not xi.bots.isCasting(bot) and os.time() >= (st.partyWait or 0)
                and xi.animation and bot:getAnimation() ~= xi.animation.HEALING and not BotIsMoving(id) then
                BotHeal(id, true)
            end
        end
    elseif st.attacking then
        if bot:isEngaged() then
            BotAttackOff(id)
        end

        st.attacking = nil
    end

    -- the leader went to another area: follow a few seconds later (as if it ran after you)
    -- (after a Home Point it first waits out [Bot]BackAt: the squad call timer)
    if leader and leader:getZoneID() ~= bot:getZoneID() and st.mode == 'follow' then
        st.awaySince = st.awaySince or os.time()
        if os.time() - st.awaySince >= ZONE_FOLLOW_S and xi.bots.backReady(bot) then
            st.awaySince = nil
            local pos = leader:getPos()
            if xi.navguard then xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, leader:getZoneID(), pos) else bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot, leader:getZoneID()) end
            return -- it zones now: a new brain starts in the new area (xi.bots.onZoneIn)
        end
    else
        st.awaySince = nil
    end

    -- not with you: crafting / gathering / at the auction house (bots_craft.lua), out hunting (bots_hunt.lua),
    -- or its own life in town (bots_life.lua)
    if not leader and st.trip then
        -- (2026-11-21) on its way to the town gate (bots_gates.lua); it leaves for its hunting area from there
        local okTrip, r = false, nil
        if botExtras then
            okTrip, r = pcall(botExtras.tripThink, bot, st)
        end

        if not okTrip then
            if st.trip and st.trip.hunt ~= nil and st.hunt == st.trip.hunt then
                st.hunt = nil
            end

            st.trip = nil
        elseif r == 'zoning' then
            return -- a new brain starts in the new area
        end
    elseif not leader and craft and st.task then
        local r = craft.think(bot, st)
        if r == 'zoning' then
            return
        elseif r == 'home' and life and life.goHome(bot) then
            return
        end
    elseif not leader and bcnm and st.bf then
        if bcnm.think(bot, st) == 'zoning' then
            return -- a new brain starts in the battlefield's zone
        end
    elseif not leader and hunt and st.hunt then
        local r = hunt.think(bot, st)
        if r == 'zoning' then
            return -- a new brain starts in the new area
        elseif r == 'home' and quests and st.quest and quests.afterHunt(bot, st) == 'zoning' then
            return -- a quest errand is done: back to the questgiver
        elseif r == 'home' and not st.quest and life and life.goHome(bot) then
            return
        end
    elseif not leader and hunt and st.errand and hunt.resume then
        -- (2026-12-03) back from a market errand in the middle of a hunt: back to that hunt (bots_hunt.lua)
        local okR, r = pcall(hunt.resume, bot, st)
        if not okR then
            st.errand = nil
            print('[bots] back to the hunt failed: ' .. tostring(r))
        elseif r == 'zoning' then
            return
        end
    elseif not leader and quests and st.quest then
        if quests.think(bot, st) == 'zoning' then
            return
        end
    elseif not leader and life then
        -- (2026-12-03, Capt. Destro) left in a battlefield area without a run of its own (bots_bcnm.lua BF.stray):
        -- home it goes, instead of sitting in the arena of the next fight there
        if not st.goHome and bcnm and bcnm.stray then
            local okStray, stray = pcall(bcnm.stray, bot, st)
            if okStray and stray == true then
                if not st.strayNoted then -- (once: a bot with no way home would say it at every turn)
                    st.strayNoted = true
                    print(string.format('[bots] %s stood in a battlefield area without a run: going home', bot:getName()))
                end

                st.goHome = true
            end
        end

        if st.goHome then
            st.goHome = nil
            if life.goHome(bot) then
                return
            end
        end

        -- now and then: time to go out and get some exp
        local t = os.time()
        st.huntCheck = st.huntCheck or (t + math.random(5, 40))
        if t >= st.huntCheck and not bot:isEngaged() then
            st.huntCheck = t + math.random(HUNT_CHECK[1], HUNT_CHECK[2])
            -- new gear now and then (a level up, a job change, or a while since it last looked; bots_gear.lua)
            if gear then
                local okGear, bought = pcall(gear.check, bot)
                if okGear and bought then
                    diary(bot, 'bought some new gear at the ah')
                end
            end

            -- a Summoner (spells from scrolls on): an avatar fight for a pact it doesn't have yet (bots_pets.lua)
            if petsMod and petsMod.avatarFights then
                local okF, won = pcall(petsMod.avatarFights, bot)
                if okF and won then
                    diary(bot, 'won the pact with ' .. won .. '!', true)
                end
            end

            -- a Puppetmaster: automaton attachments it doesn't own yet (bots_pets.lua)
            if petsMod and petsMod.buyAttachments then
                local okA, n = pcall(petsMod.buyAttachments, bot)
                if okA and n and n > 0 then
                    diary(bot, 'bought new attachments for its automaton')
                end
            end

            -- (spells from scrolls) and the spell scrolls it is missing, when it can spare the gil (bots_party.lua)
            if partyPlay and partyPlay.buyScrolls then
                local okS, n = pcall(partyPlay.buyScrolls, bot)
                if okS and n and n > 0 then
                    diary(bot, n > 1 and 'bought a couple of spell scrolls' or 'bought a spell scroll')
                end
            end

            -- its jobs first: subjob quest at 18, levelling the subjob, back to the main job, advanced job quests (bots_jobs.lua)
            local jobPlan = jobs and jobs.next(bot)
            if jobPlan == 'backtomain' then
                jobs.backToMain(bot)
                if gear then
                    pcall(gear.check, bot, true) -- (its own gear back on, and what it needs now)
                end
            elseif jobPlan == 'limitbreak' and quests and math.random() < 0.4 then
                if quests.startSpecial(bot, st, 'a limit break quest', function(b) jobs.limitBreak(b) end) == 'zoning' then
                    return
                end
            elseif jobPlan == 'subquest' and quests and math.random() < 0.6 then
                if quests.startSpecial(bot, st, 'the subjob quest', function(b) jobs.unlockSub(b) end) == 'zoning' then
                    return
                end
            elseif jobPlan == 'levelsub' and hunt and math.random() < 0.5 and not (hunt.warmingUp and hunt.warmingUp()) then
                jobs.startLevelling(bot)
                if gear then
                    pcall(gear.check, bot, true) -- (gear for the job it now plays)
                end
                if hunt.start(bot, st) then
                    return
                end
            elseif jobPlan == 'jobquest' and quests and math.random() < 0.25 then
                local style = craft and craft.styleName(bot) or 'allround'
                if quests.startSpecial(bot, st, 'a job quest', function(b) jobs.unlockAdvanced(b, style); if gear then pcall(gear.check, b, true) end end) == 'zoning' then
                    return
                end
            end

            -- what next? its personality decides (bots_craft.lua); without it: hunting now and then
            -- (a bot seeking a party does its own things meanwhile: the party that forms invites it, bots_hunt.lua)
            local plan = st.quest and 'busy' or (craft and craft.choose(bot)) or ((hunt and hunt.wantsToHunt(bot)) and 'hunt' or 'town')
            if plan == 'busy' then
                plan = 'town'
            end
            -- (a subjob being levelled: mostly hunting)
            if jobs and bot:getCharVar('[Bot]Main') ~= 0 and math.random() < 0.7 then
                plan = 'hunt'
            end
            -- (2026-12-05) the first 5 minutes after the server came up: shops, crafting, gathering, fishing; no
            -- hunting yet (bots_hunt.lua warmingUp)
            if plan == 'hunt' and hunt and hunt.warmingUp and hunt.warmingUp() then
                plan = 'town'
            end
            if plan == 'hunt' and hunt then
                -- (2026-12-04) from level 10 it also looks for a party (more and more with its level); it hunts
                -- alone meanwhile, never idle in town, and a party that forms invites it from where it is
                if hunt.lookForParty then
                    hunt.lookForParty(bot, st)
                end

                if hunt.start(bot, st) then
                    return -- it zones to its hunting area
                end
            elseif plan == 'quest' then
                local r = quests and quests.start(bot, st, craft and craft.goalName(bot) == 'rank')
                if r == 'zoning' then
                    return
                end
            elseif plan ~= 'town' and craft then
                local r = craft.start(bot, st, plan)
                if r == 'zoning' then
                    return
                end

                if r and life.leaveTown then
                    life.leaveTown(bot, st) -- (stops resting, frees its town spot)
                end
            end
        end

        if not st.hunt and not st.task and not st.quest and life.idle(bot, st) == 'zoning' then
            return -- a new brain starts in the new area
        end
    end

    schedule(bot, token)
end

-----------------------------------
-- callbacks from bots.cpp
-----------------------------------
local loginCount = 0

-- a new brain (after a login or a zone change: the old character object and its timers are gone)
local function startBrain(bot, delay, hello)
    wrapLeaveParty()
    loginCount = loginCount + 1
    local token = loginCount
    local st = state[bot:getID()] or { mode = 'follow' }
    st.token, st.attacking, st.awaySince = token, nil, nil
    state[bot:getID()] = st
    if botExtras then
        pcall(botExtras.onBrain, bot, st) -- (2026-11-21: after a restart its diary is filled from its life story)
    end

    bot:timer(delay, function(b)
        if hello and math.random() < 0.5 then
            chat(b, 0, ({ 'o/', 'hi all', 'hello', 'back :)' })[math.random(1, 4)])
        end

        think(b, token)
    end)
end

xi.bots.onLogin = function(bot)
    state[bot:getID()] = { mode = 'follow' }

    -- the first time: the starting gear a new character gets (race gear, job weapon, nation map and ring)
    if bot:getCharVar('[Bot]Started') == 0 then
        bot:setCharVar('[Bot]Started', 1)
        local ok, err = pcall(xi.player.charCreate, bot)
        if not ok then
            print('[bots] starting gear for ' .. bot:getName() .. ' failed: ' .. tostring(err))
        end
    end

    if craft then
        pcall(craft.personality, bot) -- its personality (and starting gil) on its first day
    end

    if jobs and jobs.fixSub then
        pcall(jobs.fixSub, bot) -- (never WHM/WHM: older versions could leave a bot like that)
    end

    if growth and growth.headStart then
        local ok, err = pcall(growth.headStart, bot) -- (once: the history of a server that has run for months)
        if not ok then
            print('[bots] head start for ' .. bot:getName() .. ' failed: ' .. tostring(err))
        end
    end

    if linkshells then
        pcall(linkshells.onLogin, bot) -- it may join a linkshell
        if linkshells.onBotLogin then
            pcall(linkshells.onBotLogin, bot) -- (and say hi in it, if you are on)
        end
    end

    if growth then
        local ok, err = pcall(growth.catchUp, bot) -- what it did while you were away
        if not ok then
            print('[bots] catching up ' .. bot:getName() .. ' failed: ' .. tostring(err))
        end
    end

    if gear then
        pcall(gear.equipOwned, bot) -- (after a job change the server may have taken pieces off)
    end

    if craft and craft.collectSales then
        pcall(craft.collectSales, bot) -- (what sold while it was away)
    end

    if friends then
        pcall(friends.onLogin, bot) -- (a friend of yours may say hi)
    end

    startBrain(bot, 3000, true)
end

xi.bots.onZoneIn = function(bot)
    startBrain(bot, 1500, false)
end

-- once a second while you play (bots.cpp): the roster and the log in / log out schedule
-- real players who logged in (for linkshell chat and invites); declared here, before xi.bots.onTick uses it
local realPlayers = {}

-- How fast the bots run (bots.cpp moves them itself). RUN_SPEED is yalms per second at normal speed. To check it
-- against you: while you run in a straight line, the map log gets "[bots] your run speed: ..." every 30 seconds.
-- 5.0, not 4.0: your game draws another player running at 5 yalms a second (speed 50). A bot that really covers
-- only 4 reaches each spot late, so its figure ran, waited, ran, waited - the stop-start look. (The log line
-- below reads about 10% high: it counts a 'second' that is really 1.0-1.2 s. Your 5.3-5.7 is a true 5.0.)
local RUN_SPEED = 5.0
local runSpeedSet = false
local runCheck = {}

local function measureRunSpeed(player)
    local id = player:getID()
    local r = runCheck[id] or { dist = 0, secs = 0, logAt = os.time() + 30 }
    runCheck[id] = r
    local pos = player:getPos()
    if r.last and r.lastZone == player:getZoneID() then
        local d = math.sqrt((pos.x - r.last.x) ^ 2 + (pos.z - r.last.z) ^ 2)
        if d > 1.5 and d < 15 and player:getSpeed() == 50 then -- (running, normal speed, not zoning or warping)
            r.dist, r.secs = r.dist + d, r.secs + 1
        end
    end

    r.last, r.lastZone = pos, player:getZoneID()
    if os.time() >= r.logAt then
        r.logAt = os.time() + 30
        if r.secs >= 5 then
            print(string.format('[bots] your run speed: %.2f yalms/s over %d s (bots run at %.2f)', r.dist / r.secs, r.secs, RUN_SPEED))
        end

        r.dist, r.secs = 0, 0
    end
end

xi.bots.onTick = function()
    if not runSpeedSet and BotSetRunSpeed then
        runSpeedSet = true
        pcall(BotSetRunSpeed, RUN_SPEED)
    end

    for id in pairs(realPlayers) do
        local p = GetPlayerByID(id)
        if p then
            pcall(measureRunSpeed, p)
        end
    end

    if talk then
        talk.tick()
    end

    if friends then
        local list = {}
        for id in pairs(realPlayers) do
            local p = GetPlayerByID(id)
            if p then
                list[#list + 1] = p
            end
        end

        local okF, errF = pcall(friends.tick, list)
        if not okF then
            print('[bots] friends: ' .. tostring(errF))
        end
    end

    if linkshells then
        local list = {}
        for id in pairs(realPlayers) do
            local p = GetPlayerByID(id)
            if p then
                list[#list + 1] = p
            else
                realPlayers[id] = nil
            end
        end

        pcall(linkshells.tick, list)
    end

    if tele then
        local list = {}
        for pid in pairs(realPlayers) do
            local p = GetPlayerByID(pid)
            if p then
                list[#list + 1] = p
            end
        end

        local okTele, errTele = pcall(tele.tick, list)
        if not okTele then
            print('[bots] tele: ' .. tostring(errTele))
        end
    end

    if life then
        life.tick()
        if hunt and life.online then
            hunt.tick(life.online)
        end

        if bcnm and life.online then
            pcall(bcnm.tick, life.online)
        end

        if invites then
            local list = {}
            for pid in pairs(realPlayers) do
                local p = GetPlayerByID(pid)
                if p then
                    list[#list + 1] = p
                end
            end

            local ok, err = pcall(invites.tick, list)
            if not ok then
                print('[bots] invites: ' .. tostring(err))
            end
        end
    end
end

-- online bots in an area (crowds.lua makes room for them)
xi.bots.countInZone = function(zoneId)
    return life and life.countInZone(zoneId) or 0
end

-- what a bot knows about itself (for conversations)
local RACE_NAMES = { 'hume', 'hume', 'elvaan', 'elvaan', 'tarutaru', 'tarutaru', 'mithra', 'galka' }
local NATION_NAMES = { [0] = "San d'Oria", [1] = 'Bastok', [2] = 'Windurst' }
local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }

local function facts(bot)
    local st = state[bot:getID()] or {}
    local f = { level = bot:getMainLvl(), job = JOB_NAMES[bot:getMainJob()] or 'WAR', gil = bot:getGil() }
    pcall(function()
        f.race = RACE_NAMES[bot:getRace()]
        f.nation = NATION_NAMES[bot:getNation()]
        local zone = bot:getZone()
        f.zone = zone and zone:getName():gsub('_', ' ') or nil
    end)
    local doing = (bcnm and bcnm.describe(st)) or (quests and quests.describe(st)) or (craft and craft.describe(st)) or (st.hunt and 'hunting monsters') or (st.seek and 'looking for a party') or (st.life and 'hanging around town') or nil
    if realLeader(bot) then
        doing = 'in a party with ' .. realLeader(bot):getName()
        f.party = realLeader(bot):getName()
    end

    f.doing = (doing or 'hanging around') .. (f.zone and (' in ' .. f.zone) or '')
    f.busy = (st.hunt or st.quest or st.task) and true or false
    if linkshells then
        f.ls = linkshells.of(bot)
        f.lsKind = linkshells.kindOf and linkshells.kindOf(bot) or nil
    end
    if craft then
        pcall(function()
            local style, craftName, helm, craftLvl, goal = craft.styleName(bot)
            f.style, f.craft, f.craftLevel, f.goal, f.helm = style, craftName, craftLvl, goal, helm
        end)
    end

    if quests then
        pcall(function()
            f.rank, f.quests = quests.summary(bot)
            f.story = quests.story and quests.story(bot) or nil
            f.friend = bot:getCharVar('[Bot]Friend') == 1 or nil
            f.gear = gear and gear.describe(bot) or nil
        end)
    end

    -- its recent days, the people it knows, what goes around the server (bots_chat_ai.py: livelier chat)
    pcall(function()
        local ev = {}
        for _, e in ipairs(st.events or {}) do
            ev[#ev + 1] = e.text
        end

        if #ev > 0 then
            f.recent = table.concat(ev, ' | ')
        end

        if st.lastParty then
            f.lastParty = st.lastParty
        end

        if linkshells and linkshells.slotOf and linkshells.onlineMembers then
            local i = linkshells.slotOf(bot)
            if i then
                local mates = {}
                for _, m in ipairs(linkshells.onlineMembers(i)) do
                    if m:getID() ~= bot:getID() and #mates < 3 then
                        mates[#mates + 1] = m:getName()
                    end
                end

                if #mates > 0 then
                    f.lsMates = table.concat(mates, ', ')
                end
            end
        end

        if growth and growth.news then
            local heard = {}
            for _, line in ipairs(growth.news(15)) do
                if not line:find(bot:getName(), 1, true) then
                    heard[#heard + 1] = (line:gsub(' while you were away', ''))
                end
            end

            local pickN = {}
            for _ = 1, math.min(2, #heard) do
                pickN[#pickN + 1] = table.remove(heard, math.random(1, #heard))
            end

            if #pickN > 0 then
                f.gossip = table.concat(pickN, ' | ')
            end
        end
    end)

    -- its personality from the dialogue pack (the AI helper uses it too)
    if dialogue then
        pcall(function()
            local p = dialogue.persona(bot)
            if p then
                f.persona = p.id
            end
        end)
    end

    return f
end

if talk then
    talk.setup(facts)
end

if linkshells then
    linkshells.setup(talk)
end

if dialogue then
    dialogue.setup({ facts = facts })
end

-- (realPlayers, the real players who logged in, is declared before xi.bots.onTick, which uses it)
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if not (BotIsBot and BotIsBot(player:getID())) then
        realPlayers[player:getID()] = true
        if not zoning and linkshells and linkshells.onPlayerLogin then
            pcall(linkshells.onPlayerLogin, player) -- (your linkshell says hi)
        end

        if not zoning and friends then
            pcall(friends.onPlayerLogin, player) -- (a bot friend online may say hi)
        end
    end

    return result
end)

-- a bot is about to log out (bots_life.lua): it may say bye in its linkshell
xi.bots.beforeLogout = function(id)
    local bot = GetPlayerByID(id)
    if bot and linkshells and linkshells.onBotLogout then
        pcall(linkshells.onBotLogout, bot)
    end
end

xi.bots.lsName = function(bot)
    return linkshells and linkshells.of(bot) or nil
end

-- you shouted or yelled (bots.cpp): a bot white mage may answer a teleport request (bots_tele.lua)
xi.bots.playerShout = function(player, text)
    if tele and not BotIsBot(player:getID()) then
        realPlayers[player:getID()] = true
        local ok, err = pcall(tele.playerShout, player, text or '')
        if not ok then
            print('[bots] tele: ' .. tostring(err))
        end
    end
end

-- you talked in linkshell chat (bots.cpp)
xi.bots.lsChat = function(player, text)
    if linkshells and not BotIsBot(player:getID()) then
        realPlayers[player:getID()] = true
        linkshells.onPlayerChat(player, text or '')
    end

    -- (2026-11-22) your squad mates on the linkshell hear it too (squad_shell.lua)
    if not BotIsBot(player:getID()) and type(xi.v2.party) == 'table' and type(xi.v2.party.shell) == 'table' then
        local okShell, err = pcall(xi.v2.party.shell.onPlayerChat, player, text or '')
        if not okShell then
            print('[squad] linkshell chat: ' .. tostring(err))
        end
    end
end

-- you sent a bot a /tell (bots.cpp)
-- "do u want a party?" in a tell: the bot joins you instead of waiting for an invite. An invite cannot be
-- used for this - the client cannot target anyone in another area, and the server refuses an invite when you
-- are already in a party (you and Kurami normally are) - so the tell itself does the work. It joins, then the
-- follow brain sends it to you a few seconds later.
local function partyAsk(text)
    local lower = string.lower(text or '')
    local mentions = lower:find('party', 1, true)
        or lower:find('%f[%a]pt%f[%A]')
        or lower:find('invite', 1, true)
        or lower:find('%f[%a]inv%f[%A]')

    if not mentions then
        return false
    end

    return lower:find('?', 1, true) ~= nil
        or lower:find('want', 1, true) ~= nil
        or lower:find('need', 1, true) ~= nil
        or lower:find('join', 1, true) ~= nil
        or lower:find('invite', 1, true) ~= nil
end

local function joinAskedParty(bot, from)
    local id = bot:getID()
    local player = GetPlayerByName(from)

    if not player then
        return false
    end

    local playerId = player:getID()
    local party = player:getParty() or {}
    local withTrusts = 0
    local okTrusts, total = pcall(function()
        return #player:getPartyWithTrusts()
    end)

    if okTrusts and type(total) == 'number' then
        withTrusts = math.max(0, total - #party)
    end

    -- (squad mates take party places too; since 2026-11-11 a bot can join while they are out)
    if #party + withTrusts >= 6 then
        BotTell(id, from, 'your party is full, sorry')
        return true
    end

    local function joined()
        local st = state[id] or { mode = 'follow' }
        st.mode, st.awaySince, st.attacking = 'follow', nil, nil
        st.hunt, st.bf, st.task, st.errand = nil, nil, nil, nil
        state[id] = st

        local leader = GetPlayerByName(from)
        if leader then
            if bot:getPartyLeader() and bot:getPartyLeader():getID() == id then
                BotMakeLeader(id, from)
            end
            BotFollow(id, leader, 3)
        end

        BotTell(id, from, ({ 'ok, joining you - on my way', 'sure! coming to you', 'yes! otw' })[math.random(1, 3)])
    end

    local function tryJoin(attempt)
        if BotJoinParty(id, playerId) then
            joined()
            return
        end

        -- the leave, or a party update, can still be in flight: try again before giving up
        if attempt < 3 then
            bot:timer(1200, function()
                tryJoin(attempt + 1)
            end)
            return
        end

        BotTell(id, from, 'could not join you, sorry')
    end

    -- (2026-12-05 play test: Yotri never joined) any party that is not yours, also one where it is the last member left
    -- (its bot party's other members went to you first): getPartySize says 1 for that and for no party at all
    local lead = bot:getPartyLeader()
    local yours = player:getPartyLeader()
    local yoursId = yours ~= nil and yours:getID() or playerId
    if lead ~= nil and lead:getID() ~= yoursId then
        -- it is in its own bot party: leaving is a packet, so join a moment after it lands
        BotLeaveParty(id)
        bot:timer(1800, function()
            tryJoin(1)
        end)
        return true
    end

    tryJoin(1)
    return true
end

if tele then
    tele.setup(state, { join = joinAskedParty })
end

if friends then
    friends.setup({ state = state, join = joinAskedParty, dialogue = dialogue, linkshells = linkshells, life = life })
end

xi.bots.onTell = function(bot, t)
    -- (in the log, so a tell that "did nothing" can be told apart from a tell that never arrived)
    if type(t) == 'table' then
        print(string.format('[bots] tell from %s to %s: %s', tostring(t.from), bot:getName(), tostring(t.text):sub(1, 80)))
    end

    if tele and type(t) == 'table' then
        local okTele, handled = pcall(tele.onTell, bot, t.from, t.text or '')
        if okTele and handled then
            return -- (it wanted a teleport, and you answered)
        end
    end

    -- (2026-11-23) about its selling / buying offer (bots_trade.lua): it answers about the real item and price
    if type(t) == 'table' then
        local okT, trade = pcall(require, 'modules/custom/lua/bots_trade')
        if okT and type(trade) == 'table' then
            local okH, handled = pcall(trade.onTell, bot, t.from, t.text or '')
            if okH and handled then
                return
            end
        end
    end

    if linkshells and type(t) == 'table' and linkshells.askedPearl(bot, t.from, t.text) then
        return -- (it sent you a pearl, and said so)
    end

    if friends and type(t) == 'table' then
        local okF, handled = pcall(friends.onTell, bot, t.from, t.text or '')
        if okF and handled then
            return -- ("can I add you?", or your answer to its offer to come and help)
        end
    end

    if type(t) == 'table' and type(t.text) == 'string' and partyAsk(t.text) and joinAskedParty(bot, t.from) then
        return -- the bot answered for itself (joining, or saying why it cannot)
    end

    if talk and type(t) == 'table' then
        talk.onTell(bot, t.from, t.text or '')
    end
end

-- you sent a bot a friend request (the friend list; bots.cpp sweeps the requests): true = accept, nil = not yet
-- (bots_friends.lua: it accepts when it knows you well enough); without bots_friends.lua it always accepts
xi.bots.onFriendRequest = function(bot, t)
    local from = type(t) == 'table' and t.from or nil
    if friends then
        local okF, answer = pcall(friends.onRequest, bot, from)
        if okF then
            return answer
        end

        print('[bots] friends: ' .. tostring(answer))
    end

    bot:setCharVar('[Bot]Friend', 1)
    print(string.format('[bots] %s accepts a friend request from %s', bot:getName(), tostring(from)))
    if from and from ~= '' then
        local lines = { 'accepted your friend request :)', 'added you back!', 'hey, accepted! hit me up anytime', 'friend request accepted o/', 'sure, added :)' }
        bot:timer(math.random(4, 15) * 1000, function(b)
            BotTell(b:getID(), from, lines[math.random(1, #lines)])
        end)
    end

    return true
end

-- a message you sent a bot (the friend list's mail; bots.cpp reads its mailbox while it is on): you are on, so it
-- answers by tell like any tell; you are off, it writes back (bots_friends.lua)
xi.bots.onMessage = function(bot, t)
    if type(t) ~= 'table' or not t.from or t.from == '' then
        return
    end

    local p = GetPlayerByName(t.from)
    if p and not BotIsBot(p:getID()) then
        xi.bots.onTell(bot, { from = t.from, text = t.text or '' })
    elseif friends then
        pcall(friends.onMessage, bot, t.from, t.text or '')
    end
end

-- your answer to a bot's friend request (accepted = true / false)
-- (2026-11-21) a player gave the bot something by trade (bots.cpp)
xi.bots.onGift = function(bot, t)
    if friends and type(t) == 'table' and friends.onGift then
        pcall(friends.onGift, bot, t.from)
    end
end

xi.bots.onFriendReply = function(bot, t)
    if friends and type(t) == 'table' then
        pcall(friends.onReply, bot, t.from, t.accepted == true)
    end
end

-- for squad.lua (squad chat): the bot players around you, your bot friends online, your bot linkshell, and the
-- bots in your party. { near = { {name, job, level}... }, friends = {...}, party = {...}, ls = name or nil }
local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
xi.bots.worldFor = function(player)
    local out = { near = {}, friends = {}, party = {} }
    local function row(e)
        return { name = e:getName(), job = JOB_NAMES[e:getMainJob()] or 'WAR', level = e:getMainLvl() }
    end

    local mine = {}
    for _, member in pairs(player:getParty() or {}) do
        if member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) then
            out.party[#out.party + 1] = row(member)
            mine[member:getID()] = true
        end
    end

    local zone, pos = player:getZoneID(), player:getPos()
    for id, r in pairs(BotList()) do
        if r.online then
            local e = GetPlayerByID(id)
            if e then
                if e:getCharVar('[Bot]Friend') == 1 and #out.friends < 10 then
                    out.friends[#out.friends + 1] = row(e)
                end

                if e:getZoneID() == zone and #out.near < 6 then
                    local p = e:getPos()
                    local dx, dz = p.x - pos.x, p.z - pos.z
                    if dx * dx + dz * dz < 25 * 25 and not mine[id] then
                        out.near[#out.near + 1] = row(e)
                    end
                end
            end
        end
    end

    local i = player:getCharVar('[Bots]LS')
    if i > 0 and linkshells then
        out.ls = linkshells.names()[i]
    end

    return out
end

xi.bots.onInvite = function(bot, inviterName)
    local id = bot:getID()
    BotAnswerInvite(id, true)
    if tele then
        pcall(tele.onInvite, bot, inviterName)
    end

    bot:timer(2500, function(b)
        if b:getPartySize() <= 1 then
            return
        end

        local leader = b:getPartyLeader()
        if leader and leader:getObjType() == xi.objType.PC and not BotIsBot(leader:getID()) then
            -- joined a real player: follow them, and drop any bot-party plan it had
            local st = state[id] or { mode = 'follow' }
            st.mode, st.awaySince, st.attacking = 'follow', nil, nil
            st.hunt, st.bf, st.task, st.errand = nil, nil, nil, nil
            state[id] = st

            -- look the leader up by name again: the character object changes when they zone
            leader = GetPlayerByName(leader:getName())
            if leader then
                BotFollow(id, leader, 3)
            end
        end

        chat(b, 4, ({ 'o/ thanks for the invite!', 'hi! ty for inv', 'o/', 'hey, ready when you are' })[math.random(1, 4)])
    end)
end

-----------------------------------
-- !bots
-----------------------------------
local cmd = {}
cmd.cmdprops = { permission = 0, parameters = 'sssss' }

cmd.onTrigger = function(player, action, a1, a2, a3, a4)
    -- co-op: a visitor from a friend's world cannot use the owner's commands (modules/custom/late/coop.lua)
    if xi.coop and xi.coop.blockGuest and xi.coop.blockGuest(player, 'bots', action) then
        return
    end

    if not moduleBuilt() then
        tell(player, 'The bot module is not built yet: run the rebuild (rebuild.ps1 -Reconfigure), then STOP and PLAY.')
        return
    end

    action = string.lower(action or '')

    if action == '' and life then
        local c = life.config()
        local total, online = life.status()
        tell(player, string.format('Roster %s: %d of %d characters, %d of %d online (%d in this area, %d out hunting). !bots list | online <n> | on | off',
            c.enabled and 'ON' or 'OFF', total, life.target and life.target() or c.roster, online, math.min(c.online, total), life.countInZone(player:getZoneID()), hunt and hunt.count() or 0))
    elseif action == 'friends' then
        if not friends then
            tell(player, 'Bot friendships are off (bots_friends.lua did not load: see the map server log).')
            return
        end

        for _, text in ipairs(friends.report(player)) do
            tell(player, text)
        end
    elseif action == 'dialogue' then
        if not dialogue then
            tell(player, 'Written dialogue is off (bots_dialogue.lua did not load: see the map server log).')
            return
        end

        tell(player, dialogue.stats())
        if string.lower(a1 or '') == 'test' and linkshells and linkshells.dialogueTest then
            tell(player, linkshells.dialogueTest(player))
        else
            tell(player, '!bots dialogue test - a member of your bot linkshell says something now')
        end
    elseif action == 'online' and life then
        local n = tonumber(a1)
        if not n then
            tell(player, 'Usage: !bots online <0-1500>')
            return
        end

        life.config().online = math.max(0, math.min(1500, math.floor(n)))
        tell(player, 'Bots online at a time: ' .. life.config().online .. ' (they log in or out over the next minutes)')
    elseif (action == 'on' or action == 'off') and life then
        life.config().enabled = action == 'on'
        tell(player, action == 'on' and 'Roster ON: bots log in over the next minutes.' or 'Roster OFF: the bots log out (not the ones in your party).')
    elseif action == 'hunt' and hunt then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots hunt <Name>  (the bot must be online)')
            return
        end

        local st = state[id]
        if not st or bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is busy (in a party).')
            return
        end

        if hunt.start(bot, st) or st.hunt then
            -- (2026-11-21: st.trip = it runs to the town gate first, bots_gates.lua)
            tell(player, string.format('%s (Lv%d) goes hunting in area %d%s.', bot:getName(), bot:getMainLvl(), st.hunt and st.hunt.zone or bot:getZoneID(),
                st.trip and ' (it runs to the town gate first)' or ''))
        else
            tell(player, bot:getName() .. ' found no camp for its level right now (try again in a minute).')
        end
    elseif (action == 'craft' or action == 'gather' or action == 'market' or action == 'fish') and craft then
        local id, bot = botByName(a1)
        if not id or not bot or not state[id] then
            tell(player, 'Usage: !bots ' .. action .. ' <Name>  (the bot must be online)')
            return
        end

        local st = state[id]
        if bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is busy (in a party).')
            return
        end

        if not craft.ready() then
            tell(player, 'Crafting, gathering and the auction house need the rebuild (rebuild.ps1 -Reconfigure), then STOP and PLAY.')
            return
        end

        st.hunt = nil
        local r = craft.start(bot, st, action)
        tell(player, r and (bot:getName() .. ': ' .. (craft.describe(st) or action)) or (bot:getName() .. ' cannot do that right now (gil, materials, tools or no place for its level).'))
    elseif action == 'quest' and quests then
        local id, bot = botByName(a1)
        if not id or not bot or not state[id] then
            tell(player, 'Usage: !bots quest <Name>  (the bot must be online)')
            return
        end

        if bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is busy (in a party).')
            return
        end

        local st = state[id]
        st.hunt = nil
        local r = quests.start(bot, st, a2 == 'mission')
        tell(player, r and (bot:getName() .. ': ' .. (quests.describe(st) or 'quest')) or (bot:getName() .. ' has no quest or mission for its level right now.'))
    elseif action == 'invites' and invites then
        local w = a1 and string.lower(a1) or ''
        if w == 'on' or w == 'off' then
            invites.setEnabled(player, w == 'on')
        end

        tell(player, 'Bot parties may invite you: ' .. (invites.enabled(player) and 'ON' or 'OFF') ..
            ' (only while your Seek Party flag is on, no trusts out, not in a party).  !bots invites on|off')
    elseif action == 'parties' then
        -- every bot party right now: where it is and who is in it (the leader first)
        local shown = 0
        for id in pairs(state) do
            local b = BotIsBot(id) and GetPlayerByID(id) or nil
            local leader = b and b:getPartySize() > 1 and b:getPartyLeader() or nil
            if leader and leader:getID() == id and shown < 15 then
                local names = { string.format('%s (%s%d)', b:getName(), DIARY_JOBS[b:getMainJob()] or '?', b:getMainLvl()) }
                for _, mbr in pairs(b:getParty() or {}) do
                    if mbr:getID() ~= id then
                        names[#names + 1] = string.format('%s (%s%d)', mbr:getName(), DIARY_JOBS[mbr:getMainJob()] or '?', mbr:getMainLvl())
                    end
                end

                local zone = b:getZone()
                local where = zone and zone:getName():gsub('_', ' ') or '?'
                tell(player, string.format('%s: %s', where, table.concat(names, ', ')))
                shown = shown + 1
            end
        end

        tell(player, shown == 0 and 'No bot parties right now (one forms every minute or so from level 10+ bots idling in town).' or (shown .. ' bot part' .. (shown == 1 and 'y' or 'ies') .. ' (leader first).'))
    elseif action == 'story' then
        -- (2026-11-21) a bot's life story (bots_story.lua): !bots story <Name>
        local lines = a1 and botExtras and botExtras.storyLines and botExtras.storyLines(a1, 12) or nil
        if not a1 then
            tell(player, 'Usage: !bots story <Name>')
        elseif not lines then
            tell(player, 'Life stories are not loaded (bots_story.lua).')
        elseif #lines == 0 then
            tell(player, a1 .. ' has no story yet (it starts with the next thing worth remembering; names are case sensitive).')
        else
            tell(player, a1 .. ', newest first:')
            for _, line in ipairs(lines) do
                tell(player, '  ' .. line)
            end
        end
    elseif action == 'news' and growth then
        local list = growth.news(10)
        tell(player, #list == 0 and 'No news yet (the bots catch up at their next log in).' or ('News (pace: ' .. growth.pace() .. '):'))
        for _, line in ipairs(list) do
            tell(player, '  ' .. line)
        end
    elseif action == 'growth' and growth then
        if a1 and growth.setPace(string.lower(a1)) then
            tell(player, 'Bots grow while you are away: ' .. growth.pace() .. ' (until the next PLAY; the launcher setting is used then)')
        else
            tell(player, 'Usage: !bots growth off|realistic|fast   (now: ' .. growth.pace() .. ')')
        end
    elseif action == 'where' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots where <Name>  (the bot must be online)')
            return
        end

        local st = state[id] or {}
        local doing = (bcnm and bcnm.describe(st)) or (quests and quests.describe(st)) or (craft and craft.describe(st)) or (st.hunt and ('hunting (' .. (st.hunt.phase or '?') .. ')')) or (st.seek and ('looking for a party (' .. math.floor((os.time() - st.seek.since) / 60) .. ' min)')) or (st.life and ('in town (' .. (st.life.kind or st.life.phase or '?') .. ')')) or 'with you'
        local pos = bot:getPos()
        tell(player, string.format('%s Lv%d: area %d at (%.0f, %.0f), %s, HP %d%%.', bot:getName(), bot:getMainLvl(), bot:getZoneID(), pos.x, pos.z, doing, bot:getHPP()))
        if craft then
            local style, craftName, helm, craftLvl, goal = craft.styleName(bot)
            tell(player, string.format('  %s: %s, %s %d, likes %s, %d gil. Goal: %s.', bot:getName(), style, craftName, craftLvl, helm, bot:getGil(), goal or '?'))
            if jobs then
                local sub = bot:getSubJob()
                tell(player, string.format('  %s: %s%d%s%s.', bot:getName(), jobs.jobName(bot:getMainJob()), bot:getMainLvl(),
                    (sub and sub ~= 0) and ('/' .. jobs.jobName(sub) .. bot:getSubLvl()) or '',
                    bot:getCharVar('[Bot]Main') ~= 0 and (', levelling it as a subjob for ' .. jobs.jobName(bot:getCharVar('[Bot]Main'))) or ''))
            end
            if quests then
                local rank, done = quests.summary(bot)
                tell(player, string.format('  %s: nation rank %d, %d quests and missions done.', bot:getName(), rank, done))
            end
        end
    elseif action == '' or action == 'list' then
        local rows = {}
        for id, row in pairs(BotList()) do
            rows[#rows + 1] = string.format('%s%s', row.name or ('#' .. id), row.online and ' (online)' or '')
        end

        if #rows == 0 then
            tell(player, 'No bots yet. Make one: !bots create <Name>')
            return
        end

        table.sort(rows)
        tell(player, #rows .. ' bot(s):')
        for i = 1, #rows, 10 do
            tell(player, table.concat(rows, ', ', i, math.min(#rows, i + 9)))
        end
    elseif action == 'create' then
        local name = a1 and (string.upper(a1:sub(1, 1)) .. string.lower(a1:sub(2))) or nil
        if not name then
            tell(player, 'Usage: !bots create <Name> [race] [job]')
            return
        end

        local race = RACES[string.lower(a2 or '')] or math.random(1, 8)
        local job = JOBS[string.upper(a3 or '')] or math.random(1, 6)
        local pos = player:getPos()
        local id, msg = BotCreate(name, race, math.random(0, 15), job, player:getNation(), player:getZoneID(), pos.x + 1.5, pos.y, pos.z + 1.5)
        if id == 0 then
            tell(player, 'Could not create ' .. name .. ': ' .. tostring(msg))
            return
        end

        local ok, lmsg = BotLogin(id)
        tell(player, string.format('%s created (%s). %s', name, msg, ok and 'Logged in next to you.' or ('Log in failed: ' .. tostring(lmsg))))
    elseif action == 'login' or action == 'logout' then
        local ids = {}
        if string.lower(a1 or '') == 'all' then
            ids = allBotIds()
        else
            local id = botByName(a1)
            if id then
                ids = { id }
            end
        end

        if #ids == 0 then
            tell(player, 'Usage: !bots ' .. action .. ' <Name|all>  (name not found)')
            return
        end

        local done = 0
        for _, id in ipairs(ids) do
            if action == 'login' then
                local ok, msg = BotLogin(id)
                if ok then
                    done = done + 1
                else
                    tell(player, 'Bot #' .. id .. ': ' .. tostring(msg))
                end
            else
                BotLogout(id)
                done = done + 1
            end
        end

        tell(player, string.format('%s: %d', action == 'login' and 'Logged in' or 'Logged out', done))
    elseif action == 'set' and partyPlay and partyPlay.setOpt then
        -- (2026-11-27) !bots set <Name> role auto|tank|melee|mage|ranged  /  !bots set <Name> range job|melee|mid|far
        local id, bot = botByName(a1)
        local key = string.lower(a2 or '')
        local names = key == 'role' and partyPlay.ROLE_NAMES or (key == 'range' and partyPlay.RANGE_NAMES) or {}
        local value = nil
        for n, word in pairs(names) do
            if word == string.lower(a3 or '') or (word == 'mage' and string.lower(a3 or '') == 'caster') then
                value = n
            end
        end
        if not id or not bot or value == nil then
            tell(player, 'Usage: !bots set <Name> role auto|tank|melee|mage|ranged   or   !bots set <Name> range job|melee|mid|far  (a bot in your party)')
            return
        end

        local _, text = partyPlay.setOpt(player, bot, key, value)
        tell(player, text)
        if a4 == 'panel' then
            cmd.onTrigger(player, 'party', 'panel')
        end
    elseif (action == 'gambit' or action == 'party') and partyPlay and partyPlay.setTemp then
        -- (2026-11-27) Rule Sets for the bot players in your party (bots_party.lua P.setTemp; the Squads menu's Bots tab)
        --   !bots party [panel]              the bots in your party and the set each one uses (panel: lines for the menu)
        --   !bots gambit <Name> <num|off>    a Rule Set of the bot's main job while it stays in your party
        local jobName = function(id)
            return (jobs and jobs.jobName and jobs.jobName(id)) or tostring(id)
        end
        if action == 'gambit' then
            local id, bot = botByName(a1)
            local choice = string.lower(a2 or '')
            local num = tonumber(choice)
            if not id or not bot or (choice ~= 'off' and not num) then
                tell(player, 'Usage: !bots gambit <Name> <Rule Set number|off>  (a bot in your party)')
                return
            end

            local _, text = partyPlay.setTemp(player, bot, choice ~= 'off' and num or nil)
            tell(player, text)
            if a3 ~= 'panel' then
                return
            end
            a1 = 'panel'
        end

        local panel = a1 == 'panel'
        local okParty, party = pcall(function()
            return player:getParty()
        end)
        local count, jobsSeen = 0, {}
        for _, m in pairs((okParty and type(party) == 'table') and party or {}) do
            if BotIsBot and BotIsBot(m:getID()) then
                count = count + 1
                local num, name = partyPlay.tempOf(m)
                local main, sub = jobName(m:getMainJob()), m:getSubJob() ~= 0 and jobName(m:getSubJob()) or '-'
                jobsSeen[main] = true
                local role, range = 0, 0
                if partyPlay.optOf then
                    role, range = partyPlay.optOf(m)
                end

                if panel then
                    player:printToPlayer(string.format('squadpanel:botopt|%s|%d|%d', m:getName(), role, range))
                    player:printToPlayer(string.format('squadpanel:botp|%s|%s|%d|%s|%d|%d|%s', m:getName(), main, m:getMainLvl(), sub,
                        m:getSubLvl(), num or 0, string.sub(tostring(name or ''), 1, 40)))
                else
                    tell(player, string.format('%s %s%d/%s%d: %s, role %s, range %s', m:getName(), main, m:getMainLvl(), sub, m:getSubLvl(),
                        num and string.format('Rule Set %d (%s)', num, tostring(name)) or 'its own job rules',
                        partyPlay.ROLE_NAMES and partyPlay.ROLE_NAMES[role] or '?', partyPlay.RANGE_NAMES and partyPlay.RANGE_NAMES[range] or '?'))
                end
            end
        end

        if panel then
            for main in pairs(jobsSeen) do
                for _, set in ipairs(partyPlay.setsFor(main)) do
                    player:printToPlayer(string.format('squadpanel:bots|%s|%d|%s', main, set.num, string.sub(tostring(set.name), 1, 40)))
                end
            end

            player:printToPlayer(string.format('squadpanel:botend|%d', count))
        elseif count == 0 then
            tell(player, 'No bot players in your party. Invite one (/tell <Name> join my party), then !bots party.')
        end
    elseif action == 'come' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots come <Name>  (the bot must be online)')
            return
        end

        local pos = player:getPos()
        if bot:getZoneID() == player:getZoneID() then
            BotMoveTo(id, pos.x, pos.y, pos.z)
            tell(player, bot:getName() .. ' is coming.')
        else
            if xi.navguard then xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, player:getZoneID(), pos) else bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot, player:getZoneID()) end
            tell(player, bot:getName() .. ' is on the way (zoning).')
        end
    elseif action == 'invite' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots invite <Name>  (the bot must be online)')
            return
        end

        local ok, withTrusts = pcall(function()
            return #player:getPartyWithTrusts() > #player:getParty()
        end)

        if bot:getPartySize() > 1 then
            tell(player, bot:getName() .. ' is already in a party.')
            return
        end

        -- (2026-12-05) the last member left of a bot party (its others joined you): that empty party goes first
        local lead = bot:getPartyLeader()
        if lead ~= nil and lead:getID() == id then
            BotLeaveParty(id) -- (a packet: the join has to wait for it)
            tell(player, string.format('%s leaves its old, empty party first. Invite it again in a moment.', bot:getName()))
            return
        end

        -- you already have a party (your squad is out, or Kurami is with you): an invite to you would be refused,
        -- so the bot joins yours directly
        if (ok and withTrusts) or player:getPartySize() > 1 then
            if BotJoinParty(id, player:getID()) then
                tell(player, bot:getName() .. ' joined your party.')
            else
                tell(player, bot:getName() .. ' could not join: your party is full (squad mates count), or you are not its leader.')
            end

            return
        end

        if BotInvite(id, player) then
            tell(player, bot:getName() .. ' sent you a party invite: type /join')
        else
            tell(player, bot:getName() .. ' could not send the invite.')
        end
    elseif action == 'say' then
        local id, bot = botByName(a1)
        if not id or not bot then
            tell(player, 'Usage: !bots say <Name> <text>')
            return
        end

        chat(bot, 0, table.concat({ a2 or '', a3 or '' }, ' '))
    elseif
        action == 'supplies' and xi.botsLive and type(xi.botsLive.suppliesCommand) == 'function'
    then
        -- (2026-12-05) free or bought job consumables for the bots in your party (bots_live_fixes.lua)
        xi.botsLive.suppliesCommand(player, a1, a2)
    else
        tell(player, 'Usage: !bots [list|create <Name> [race] [job]|login <Name|all>|logout <Name|all>|come <Name>|invite <Name>|say <Name> <text>|online <n>|on|off|hunt|craft|gather|market|fish|quest <Name>|where <Name>|parties|news|growth <pace>|supplies [job free|stocked]]')
    end
end

xi.module.registerCommand('bots', cmd)

-- co-op: the launcher's CO-OP page lowers (or raises) how many bots are online while friends are visiting, without a
-- restart (modules/custom/late/coop.lua reads its request). The same as !bots online <n>.
xi.bots.setOnline = function(n)
    n = tonumber(n)
    if not (life and n) then
        return false
    end

    life.config().online = math.max(0, math.min(1500, math.floor(n)))
    return true
end

-----------------------------------
-- party chat orders: "follow", "stay", "attack", "stop" (from a real player in the bot's party)
-----------------------------------
-- (2026-11-21, Sunie: "ask a bot to take an action") a bot player in your party casts a spell you ask for in party
-- chat, the way squad mates do: "/p protect", "/p cure ii sunie", "/p haste me", "/p Belan protect". The bot has to
-- know the spell, be able to use it on its current main or support job at its level, have the MP, and the spell must
-- be off recast. Returns true when the line was a spell request (handled or answered).
local REQUEST_FILLER = { please = true, pls = true, plz = true, can = true, could = true, you = true, someone = true,
    cast = true, give = true, some = true, a = true, on = true, to = true, ['for'] = true }

local function requestCanCast(bot, spellId)
    if not bot:hasSpell(spellId) then
        return false, 'unknown'
    end

    local okS, sp = pcall(GetSpell, spellId)
    if not okS or sp == nil then
        return false, 'unknown'
    end

    local okL, mainLvl = pcall(function()
        return sp:getLevel(bot:getMainJob())
    end)

    local okS2, subLvl = pcall(function()
        return sp:getLevel(bot:getSubJob())
    end)

    local usable = (okL and mainLvl and mainLvl > 0 and mainLvl <= bot:getMainLvl()) or
        (okS2 and subLvl and subLvl > 0 and subLvl <= bot:getSubLvl())
    if not usable then
        return false, 'job'
    end

    if bot:getMP() < (sp:getMPCost() or 0) then
        return false, 'mp'
    end

    -- (2026-12-07 request matrix: "shellra" right after "protectra" got no answer at all) a recast is waited out by the
    -- request runner, so it no longer makes the bot unable to answer
    return true
end


-- (2026-12-07, manual test: "protect all" answered by a bot while the player's own Protect rule cast on the members it had
-- not reached yet) the spell a request has a bot cast is claimed on each target until the bot gets there: the gambit engine
-- of every other character leaves that spell (its family) on that target to the bot (gambit_char_controller.cpp
-- ClaimedByRequest)
local function claimForRequest(caster, spellId, targets, seconds)
    local okS, spell = pcall(GetSpell, spellId)
    local family = 0
    if okS and spell then
        family = spell:getSpellFamily()
    end

    for _, t in ipairs(targets) do
        t:setLocalVar('GAMBIT_CLAIM_SPELL', spellId)
        t:setLocalVar('GAMBIT_CLAIM_FAMILY', family)
        t:setLocalVar('GAMBIT_CLAIM_BY', caster:getID())
        t:setLocalVar('GAMBIT_CLAIM_UNTIL', os.time() + seconds)
    end
end

-- (2026-12-07, round-2 manual test) one line per request and per cast in map-server.log, so a request can be followed
local function requestLog(fmt, ...)
    print(string.format('[bots] request: ' .. fmt, ...))
end

-- (2026-12-07, round-2 manual test: "protect all" under !squad follow far reached 3 of 6) a group request is worked down
-- one member at a time: the bot walks into reach of a member that is too far (its follow formation waits meanwhile,
-- st.requestUntil), stands still, casts, and tries again when the cast did not start (it was still moving or busy); a
-- member it cannot reach is reported, never dropped without a word.

-- one request at a time per bot (2026-12-07 matrix: "protect all" then "shell all" right away interleaved, and each cut the
-- other's casts short): a request asked while the bot works on another waits in line; a line that never finished (the bot
-- zoned, died) is dropped after 3 minutes
local function requestBegin(casterId, start)
    local st = state[casterId]
    if st == nil then
        return
    end

    if st.requestBusy and os.time() - st.requestBusy < 180 then
        st.requestNext = st.requestNext or {}
        st.requestNext[#st.requestNext + 1] = start
        requestLog('bot %d is busy with a request: this one waits (%d in line)', casterId, #st.requestNext)
        return
    end

    st.requestBusy, st.requestNext = os.time(), st.requestNext or {}
    start()
end

local function requestEnd(casterId)
    local st = state[casterId]
    if st == nil then
        return
    end

    st.requestBusy = nil
    local nextOne = st.requestNext and table.remove(st.requestNext, 1)
    if nextOne then
        st.requestBusy = os.time()
        nextOne()
    end
end

local REQUEST_REACH = 18
-- the buff a spell family leaves, to see that a cast really landed (spell.h SPELLFAMILY_*; there is no Lua enum for
-- spell families): a cast cut short (the bot was moved, the target ran off) is tried again
local REQUEST_FAMILY_EFFECT = { [10] = 'PROTECT', [11] = 'SHELL', [13] = 'HASTE', [28] = 'REGEN', [29] = 'REFRESH', [39] = 'PROTECT',
    [40] = 'SHELL' }

-- run = { casterId, playerId, spellId, spellName, queue = { member ids }, index, tries, check = the member to verify,
--         dead = the members it goes on are knocked out (a Raise) }
local function requestRun(run)
    local caster = GetPlayerByID(run.casterId)
    local st = caster and state[run.casterId]
    if caster == nil or st == nil or not caster:isAlive() then
        requestLog('%s: the caster is gone, %d member(s) left without it', run.spellName, #run.queue - run.index + 1)
        requestEnd(run.casterId)
        return
    end

    local stepTo = function(delay, nextIndex, nextTries)
        run.index, run.tries = nextIndex, nextTries
        caster:timer(delay, function()
            requestRun(run)
        end)
    end

    if run.index > #run.queue then
        -- a second pass for every member here still without the buff: one that came back from another area or was out of
        -- reach meanwhile (the matrix: a member back from another area was never covered)
        if run.effect ~= nil and not run.rescanned then
            run.rescanned = true
            local again, names = {}, {}
            for _, m in pairs(caster:getPartyWithTrusts() or {}) do
                if
                    m:isAlive() and m:getZoneID() == caster:getZoneID() and not m:hasStatusEffect(run.effect)
                then
                    again[#again + 1] = m:getID()
                    names[#names + 1] = m:getName()
                end
            end

            if #again > 0 then
                requestLog('%s by %s: a second pass for %s', run.spellName, caster:getName(), table.concat(names, ', '))
                run.queue = again
                stepTo(200, 1, 0)
                return
            end
        end

        st.requestUntil = nil
        caster:setLocalVar('GAMBIT_REQUEST_UNTIL', 0)
        requestLog('%s by %s: done', run.spellName, caster:getName())
        requestEnd(run.casterId)
        return
    end

    st.requestUntil = os.time() + 12
    caster:setLocalVar('GAMBIT_REQUEST_UNTIL', st.requestUntil) -- (its own gambit rules wait meanwhile)
    local m = xi.bots.partyMember(run.playerId, run.queue[run.index])
    if run.dead and m ~= nil and not m:isDead() then
        requestLog('%s by %s on %s: up again', run.spellName, caster:getName(), m:getName()) -- (raised: done with this one)
        stepTo(200, run.index + 1, 0)
        return
    end

    local wantDead = run.dead and m ~= nil and m:isDead()
    if
        m == nil or
        (not wantDead and not m:isAlive()) or
        m:getZoneID() ~= caster:getZoneID()
    then
        requestLog('%s by %s: skips member %d (gone, knocked out or in another area)', run.spellName, caster:getName(), run.queue[run.index])
        stepTo(200, run.index + 1, 0)
        return
    end

    -- (a bot that sat down to rest stands up for the request; the spell's recast is waited out: Protect's 5 s recast
    -- refused every other cast of "protect all", which reached 3 of 6)
    if st.resting or caster:getAnimation() == xi.animation.HEALING then
        st.resting = nil
        BotHeal(run.casterId, false)
        stepTo(1500, run.index, run.tries) -- (standing up takes a moment: a cast sent at once is refused)
        return
    end

    if
        xi.bots.isCasting(caster) or caster:hasRecast(xi.recast.MAGIC, run.spellId)
    then
        stepTo(500, run.index, run.tries)
        return
    end

    -- the cast before this one: did it land?
    if run.check == m:getID() then
        run.check = nil
        if run.effect == nil or m:hasStatusEffect(run.effect) then
            stepTo(200, run.index + 1, 0)
            return
        end

        requestLog('%s by %s on %s did not land: again', run.spellName, caster:getName(), m:getName())
    end

    local d = caster:checkDistance(m)
    if d > REQUEST_REACH then
        if run.tries >= 10 then
            requestLog('%s by %s: %s stays out of reach (%.0f yalms), skipped', run.spellName, caster:getName(), m:getName(), d)
            stepTo(200, run.index + 1, 0)
            return
        end

        BotFollow(run.casterId, m, 8)
        stepTo(1000, run.index, run.tries + 1)
        return
    end

    if run.tries >= 6 then
        requestLog('%s by %s on %s: no cast after %d tries, skipped', run.spellName, caster:getName(), m:getName(), run.tries)
        stepTo(200, run.index + 1, 0)
        return
    end

    -- (a cast the server refuses for MP still "starts" here and never lands: the bot says so and stops)
    local okS, spell = pcall(GetSpell, run.spellId)
    if okS and spell and caster:getMP() < spell:getMPCost() then
        requestLog('%s by %s: out of MP (%d), %d member(s) left', run.spellName, caster:getName(), caster:getMP(), #run.queue - run.index + 1)
        chat(caster, 4, 'out of mp, sorry')
        st.requestUntil = nil
        caster:setLocalVar('GAMBIT_REQUEST_UNTIL', 0)
        requestEnd(run.casterId)
        return
    end

    BotStop(run.casterId)
    local started = BotCast(run.casterId, run.spellId, m)
    requestLog('%s by %s on %s (%.0f yalms): %s', run.spellName, caster:getName(), m:getName(), d, started and 'cast' or 'not started')
    run.check = started and m:getID() or nil
    stepTo(started and 1500 or 1200, run.index, run.tries + 1)
end

-- (2026-12-07, round-2 manual test: "protectra" under !squad follow far could not get close, then reached 3 members) a
-- spell that spreads from its caster: out of a fight the party gathers on you (SQUAD_GATHER, as squad mates close up for
-- such a spell) and the bot walks up to you; it casts once everyone it can see is inside the area, or after 8 s. In a fight
-- it casts from where it stands (as squad mates since the 2026-12-06 positioning change).
local function requestArea(casterId, playerId, spellId, spellName, started, attempt)
    local caster = GetPlayerByID(casterId)
    local player = GetPlayerByID(playerId)
    local st = caster and state[casterId]
    if caster == nil or player == nil or st == nil or not caster:isAlive() then
        requestEnd(casterId)
        return
    end

    if st.resting or caster:getAnimation() == xi.animation.HEALING then
        st.resting = nil
        BotHeal(casterId, false)
        caster:timer(1500, function()
            requestArea(casterId, playerId, spellId, spellName, started, attempt)
        end)

        return
    end

    local okS, spell = pcall(GetSpell, spellId)
    local radius = (okS and spell and spell:getRadius() or 10) - 1
    local fighting = player:isEngaged() or caster:isEngaged()
    local outside = {}
    for _, m in pairs(player:getPartyWithTrusts() or {}) do
        if
            m:isAlive() and m:getZoneID() == caster:getZoneID() and caster:checkDistance(m) > radius
        then
            outside[#outside + 1] = string.format('%s %.0f', m:getName(), caster:checkDistance(m))
            -- (a bot of the party that sat down stays put in its formation: it stands up to gather)
            local mst = state[m:getID()]
            if not fighting and mst and mst.resting then
                mst.resting = nil
                BotHeal(m:getID(), false)
            end
        end
    end

    local waited = os.time() - started
    caster:setLocalVar('GAMBIT_REQUEST_UNTIL', os.time() + 4) -- (its own gambit rules wait meanwhile)
    if not fighting and #outside > 0 and waited < 8 then
        st.requestUntil = os.time() + 3
        player:setLocalVar('SQUAD_GATHER', os.time() + 3)
        if caster:checkDistance(player) > 1.5 then
            BotFollow(casterId, player, 1)
        end

        caster:timer(1000, function()
            requestArea(casterId, playerId, spellId, spellName, started, attempt)
        end)

        return
    end

    -- (a cast or the spell's recast still running: waited out; "shellra" right after "protectra" was sent into its recast)
    if xi.bots.isCasting(caster) or caster:hasRecast(xi.recast.MAGIC, spellId) then
        player:setLocalVar('SQUAD_GATHER', os.time() + 3)
        st.requestUntil = os.time() + 3
        caster:timer(500, function()
            requestArea(casterId, playerId, spellId, spellName, started, attempt)
        end)

        return
    end

    -- (everyone holds the spot through the cast: the matrix's far member walked back out while it was cast)
    st.requestUntil = os.time() + 4
    if not fighting then
        player:setLocalVar('SQUAD_GATHER', os.time() + 4)
    end

    BotStop(casterId)
    local ok = BotCast(casterId, spellId, caster)
    requestLog('%s by %s on itself%s after %d s: %s; outside the area: %s', spellName, caster:getName(), fighting and ' (in a fight)' or '',
        waited, ok and 'cast' or 'not started', #outside > 0 and table.concat(outside, ', ') or 'nobody')
    -- (in a fight it casts where it stands, as a player would, and says who it could not reach)
    if fighting and #outside > 0 then
        chat(caster, 4, string.format('%s here, out of reach: %s', spellName, table.concat(outside, ', ')))
    end

    local effect = okS and spell and xi.effect[REQUEST_FAMILY_EFFECT[spell:getSpellFamily()] or ''] or nil
    caster:timer(3500, function(b)
        -- (it landed on the caster at least, or it is tried again, twice at most)
        if effect ~= nil and not b:hasStatusEffect(effect) and (attempt or 0) < 2 then
            requestLog('%s by %s did not land: again', spellName, b:getName())
            requestArea(casterId, playerId, spellId, spellName, os.time(), (attempt or 0) + 1)
            return
        end

        local cst = state[casterId]
        if cst then
            cst.requestUntil = nil
        end

        requestEnd(casterId)
    end)
end

local function spellRequest(player, text)
    local words = {}
    -- (v0.3.3, G10) apostrophes disappear, the way the squad mates read a line ("Mage's Ballad" is MAGES_BALLAD; before it was the key MAGE'S_BALLAD)
    local lowered, wordPattern = string.lower(text or ''), "[%a']+"
    if
        xi.v2.party ~= nil and xi.v2.party.requestsOn ~= nil and xi.v2.party.requestsOn(player)
    then
        lowered, wordPattern = lowered:gsub("'", ''), '%a+'
    end

    for w in string.gmatch(lowered, wordPattern) do
        if not REQUEST_FILLER[w] then
            words[#words + 1] = w
        end
    end

    if #words == 0 or #words > 6 then
        return false
    end

    local bots, people = {}, {}
    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if member:getZoneID() == player:getZoneID() then
            people[string.lower(member:getName())] = member
            if member:getObjType() == xi.objType.TRUST then
                people[string.lower(member:getPacketName())] = member -- (a squad mate goes by its own name)
            end
            if member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) and member:isAlive() then
                bots[#bots + 1] = member
            end
        end
    end

    if #bots == 0 then
        return false
    end

    -- an optional bot name first ("Belan protect")
    local first, asked = 1, nil
    local named = people[words[1]]
    if named and named:getObjType() == xi.objType.PC and BotIsBot(named:getID()) then
        asked, first = named, 2
    end

    -- the longest spell name from there (cure ii, protect, haste...)
    local spellId, last = nil, nil
    for n = math.min(3, #words - first + 1), 1, -1 do
        local key = string.upper(table.concat(words, '_', first, first + n - 1))
        if xi.magic.spell[key] then
            spellId, last = xi.magic.spell[key], first + n - 1
            break
        end
    end

    if not spellId then
        return false
    end

    -- who it is for: a party member's name after the spell, or you; (2026-12-06, parity audit: group targets, as the mates'
    -- "haste all") "all", "us", "everyone", "party": every party member here in turn
    local target = player
    local rest = words[last + 1]
    if rest and rest ~= 'me' and rest ~= 'myself' and people[rest] then
        target = people[rest]
    end

    local group = rest == 'all' or rest == 'us' or rest == 'everyone' or rest == 'everybody' or rest == 'party' or rest == 'group'

    -- (v0.3.3, G1/G16) a squad mate took this request (or the same one is on its way): one answerer, one cast
    local squad = xi.v2.party
    if
        squad ~= nil and
        squad.requestTaken ~= nil and
        squad.requestTaken(player, spellId, target)
    then
        return true
    end

    local spellName = table.concat(words, ' ', first, last)

    -- (v0.3.3, G9) a Raise goes on someone who is knocked out. "raise" with nobody named means the first fallen member of your party; a standing
    -- target is no Raise. Before the bot said "sure, raise coming" and cast it at you standing there.
    local kind = type(SquadSpellKind) == 'function' and SquadSpellKind(spellId) or ''
    if
        kind == 'dead' and squad ~= nil and squad.requestsOn ~= nil and squad.requestsOn(player)
    then
        if target == player and player:isAlive() then
            for _, member in pairs(player:getParty() or {}) do
                if
                    target == player and
                    member:getObjType() == xi.objType.PC and
                    member:isDead() and
                    member:getZoneID() == player:getZoneID()
                then
                    target = member
                end
            end
        end

        if target:isAlive() then
            if asked then
                asked:timer(math.random(800, 1600), function(b)
                    chat(b, 4, target:getID() == player:getID() and 'you are standing, nobody needs a raise' or (target:getName() .. ' is standing'))
                end)
            end

            return true
        end
    end

    -- (v0.3.3, G6) a spell that only works on its caster (Warp, Escape, Reraise, Utsusemi) cannot be put on you: no "sure, warp coming" and a cast the
    -- server refuses. A bot you named says so; a general request stays quiet like any request nobody can do.
    if
        kind == 'self' and squad ~= nil and squad.requestsOn ~= nil and squad.requestsOn(player)
    then
        if asked then
            asked:timer(math.random(800, 1600), function(b)
                chat(b, 4, spellName .. ' only works on myself')
            end)
        end

        return true
    end

    local caster, why, far = nil, nil, nil
    for _, bot in ipairs(asked and { asked } or bots) do
        local ok, reason = requestCanCast(bot, spellId)
        if ok and bot:checkDistance(target) <= 20 then
            caster = bot
            break
        elseif ok and far == nil and bot:checkDistance(target) <= 50 then
            far = bot -- (2026-12-06, parity audit B9: a mate walks in to a target out of reach; a bot does too)
        end

        why = why or reason
    end

    if not caster and far then
        local st = state[far:getID()] or {}
        state[far:getID()] = st
        st.partyWait = os.time() + 10
        BotFollow(far:getID(), target, 8)
        claimForRequest(far, spellId, { target }, 10)
        far:timer(math.random(700, 1500), function(b)
            chat(b, 4, 'on my way, ' .. spellName .. ' in a moment')
        end)

        local playerId, targetId, targetName = player:getID(), target:getID(), target:getID() == player:getID() and 'you' or target:getName()
        far:timer(5000, function(b)
            -- (2026-12-06 review) looked up again: a handle kept in a timer can outlive its entity (a zone, a dismissed mate)
            local t = xi.bots.partyMember(playerId, targetId)
            if t and b:isAlive() and t:isAlive() and b:checkDistance(t) <= 20 then
                BotCast(b:getID(), spellId, t)
            else
                chat(b, 4, "can't get to " .. targetName)
            end
        end)

        return true
    end

    if not caster then
        -- only a bot you named answers "can't"; a general request nobody can do stays quiet
        if asked then
            local line = ({ job = "can't cast " .. spellName .. ' on this job', mp = 'not enough mp for that',
                            recast = 'not ready yet, gimme a sec', unknown = "don't have " .. spellName })[why or 'unknown']
            asked:timer(math.random(800, 1600), function(b)
                chat(b, 4, line)
            end)
        end

        return true
    end

    -- (v0.3.3, G11; extras: !sqreq more on) one price for a Teleport: a bot white mage that you shout for asks for gil, and the same Teleport asked in
    -- party chat was free. Asked in party chat it now costs what the shout would have, paid when it casts.
    if
        squad ~= nil and
        squad.requestsMore ~= nil and
        squad.requestsMore(player) and
        teleOk and
        tele ~= nil and
        tele.priceForSpell ~= nil
    then
        local fee, crag = tele.priceForSpell(spellId)
        if fee ~= nil then
            if player:getGil() < fee then
                caster:timer(math.random(800, 1600), function(b)
                    chat(b, 4, 'Teleport-' .. crag .. ' is ' .. fee .. ' gil from me, you need that first')
                end)

                return true
            end

            player:delGil(fee)
            caster:addGil(fee)
            spellName = spellName .. ' (' .. fee .. ' gil)'
        end
    end

    if squad ~= nil and squad.requestClaim ~= nil then
        squad.requestClaim(player, spellId, target)
    end

    local st = state[caster:getID()] or {}
    state[caster:getID()] = st
    st.partyWait = os.time() + 6 -- (its own party play waits for this cast)
    local forYou = target:getID() == player:getID()
    -- (2026-12-07, manual test: "protectra" was answered and never cast) a spell that only goes on its caster and reaches the
    -- party around it (Protectra, Shellra, the Bar-ra spells, a song) is cast on the bot itself, next to you (requestArea)
    if type(SquadSpellOnCaster) == 'function' and SquadSpellOnCaster(spellId) then
        st.requestUntil = os.time() + 3
        claimForRequest(caster, spellId, { caster }, 10)
        requestLog('%s asks %s, %s: an area spell from %s (%.0f yalms from you)', player:getName(), spellName, caster:getName(),
            caster:getName(), caster:checkDistance(player))
        caster:timer(math.random(700, 1500), function(b)
            chat(b, 4, string.format('sure, %s for everyone near me', spellName))
        end)

        local casterId, playerId = caster:getID(), player:getID()
        requestBegin(casterId, function()
            local c = GetPlayerByID(casterId)
            local now = os.time()
            if c then
                c:timer(1500, function()
                    requestArea(casterId, playerId, spellId, spellName, now)
                end)
            end
        end)

        return true
    end

    if group then
        -- one cast per member, the asker first, worked down one at a time (requestRun)
        local list = { player }
        for _, member in pairs(player:getPartyWithTrusts() or {}) do
            if
                member:getID() ~= player:getID() and member:isAlive() and member:getZoneID() == player:getZoneID()
            then
                list[#list + 1] = member
            end
        end

        local queue, names = {}, {}
        for _, member in ipairs(list) do
            queue[#queue + 1] = member:getID()
            names[#names + 1] = member:getName()
        end

        st.partyWait = os.time() + 6 * #list + 4
        st.requestUntil = os.time() + 12
        claimForRequest(caster, spellId, list, 6 * #list + 10)
        requestLog('%s asks %s for everyone, %s: %s', player:getName(), spellName, caster:getName(), table.concat(names, ', '))
        caster:timer(math.random(700, 1500), function(b)
            chat(b, 4, 'sure, ' .. spellName .. ' on everyone')
        end)

        local okS, spell = pcall(GetSpell, spellId)
        local run =
        {
            casterId = caster:getID(), playerId = player:getID(), spellId = spellId, spellName = spellName, queue = queue,
            index = 1, tries = 0, effect = okS and spell and xi.effect[REQUEST_FAMILY_EFFECT[spell:getSpellFamily()] or ''] or nil,
        }
        requestBegin(run.casterId, function()
            local c = GetPlayerByID(run.casterId)
            if c then
                c:timer(1500, function()
                    requestRun(run)
                end)
            end
        end)

        return true
    end

    -- (one target: the same runner, so it waits its turn behind another request, stands up and waits out the recast)
    claimForRequest(caster, spellId, { target }, 20)
    requestLog('%s asks %s on %s, %s (%.0f yalms)', player:getName(), spellName, target:getName(), caster:getName(), caster:checkDistance(target))
    caster:timer(math.random(700, 1500), function(b)
        chat(b, 4, forYou and ('sure, ' .. spellName .. ' coming') or (spellName .. ' on ' .. target:getName()))
    end)

    local okS, spell = pcall(GetSpell, spellId)
    local run =
    {
        casterId = caster:getID(), playerId = player:getID(), spellId = spellId, spellName = spellName, queue = { target:getID() },
        index = 1, tries = 0, rescanned = true,
        effect = okS and spell and xi.effect[REQUEST_FAMILY_EFFECT[spell:getSpellFamily()] or ''] or nil,
        -- (2026-12-09 test: "raise Mayaya" was taken, then Mayaya skipped as knocked out) a Raise goes on a fallen member
        dead = target:isDead(),
    }
    requestBegin(run.casterId, function()
        local c = GetPlayerByID(run.casterId)
        if c then
            c:timer(800, function()
                requestRun(run)
            end)
        end
    end)

    return true
end

-- (2026-12-06, parity audit: ability requests, as the mates' "provoke", "2hr") a job ability by name ("provoke", "berserk",
-- "sneak attack"), or "2hr" / "sp" for the main job's one-hour ability: a bot you named, else the first bot that can use it now.
-- An ability for the enemy goes on what you fight.
local ONE_HOUR = { 'MIGHTY_STRIKES', 'HUNDRED_FISTS', 'BENEDICTION', 'MANAFONT', 'CHAINSPELL', 'PERFECT_DODGE', 'INVINCIBLE',
    'BLOOD_WEAPON', 'FAMILIAR', 'SOUL_VOICE', 'EAGLE_EYE_SHOT', 'MEIKYO_SHISUI', 'MIJIN_GAKURE', 'SPIRIT_SURGE', 'ASTRAL_FLOW',
    'AZURE_LORE', 'WILD_CARD', 'OVERDRIVE' }
local function abilityRequest(player, text)
    local words = {}
    for w in string.gmatch(string.lower(text or ''):gsub("'", ''), '%a+') do
        if not REQUEST_FILLER[w] then
            words[#words + 1] = w
        end
    end

    if #words == 0 or #words > 4 then
        return false
    end

    local bots, named = {}, nil
    for _, member in pairs(player:getParty() or {}) do
        if
            member:getObjType() == xi.objType.PC and
            BotIsBot(member:getID()) and
            member:isAlive() and
            member:getZoneID() == player:getZoneID()
        then
            bots[#bots + 1] = member
            if string.lower(member:getName()) == words[1] then
                named = member
            end
        end
    end

    local first = named and 2 or 1
    if #bots == 0 or first > #words then
        return false
    end

    local key = string.upper(table.concat(words, '_', first))
    local oneHour = key == '2HR' or key == 'SP' or key == 'ONE_HOUR' or key == 'TWOHOUR' or key == 'HR'
    if not oneHour and (xi.jobAbility == nil or xi.jobAbility[key] == nil) then
        return false
    end

    -- (2026-12-06 review) which job and level each ability needs (squad_ja_jobs_data.lua, from abilities.sql): only a bot whose
    -- main job (or support job, where allowed) has it is asked; BotAbility only says the request was sent
    local okD, jaData = pcall(require, 'modules/custom/lua/squad_ja_jobs_data')
    local function canUse(bot, id)
        local e = okD and type(jaData) == 'table' and jaData.abilities and jaData.abilities[id] or nil
        if e == nil then
            return false
        end

        if bot:getMainJob() == e[1] and bot:getMainLvl() >= math.max(1, e[2]) then
            return true
        end

        return not e.sp and not e.main and bot:getSubJob() == e[1] and e[2] > 0 and bot:getSubLvl() >= e[2]
    end

    for _, bot in ipairs(named and { named } or bots) do
        local id = oneHour and xi.jobAbility[ONE_HOUR[bot:getMainJob()] or ''] or xi.jobAbility[key]
        local ability = id and canUse(bot, id) and GetAbility(id) or nil
        if ability then
            local okR, onRecast = pcall(function()
                return bot:hasRecast(xi.recast.ABILITY, ability:getRecastID())
            end)

            -- (BotAbility aims an enemy-only ability at the monster the bot fights; anything else goes on the bot itself)
            local ready = not (okR and onRecast)
            if ready and BotAbility(bot:getID(), id, bot) then
                bot:timer(math.random(600, 1200), function(b)
                    chat(b, 4, 'ok')
                end)

                return true
            end
        end
    end

    if named then
        named:timer(math.random(800, 1600), function(b)
            chat(b, 4, "can't do that right now")
        end)

        return true
    end

    return false
end

xi.bots.partyOrder = function(player, text)
    -- (v0.3.3, G1) a line a squad mate already took is not answered a second time, by a spell request or by chatter
    if xi.v2.party ~= nil and xi.v2.party.lineTaken ~= nil and xi.v2.party.lineTaken(player, text) then
        return
    end

    -- (Squadmates V2, 2026-12-12, the owner) "/p X <item> [Y]": a bot of your party uses an item (custom/v2/items.lua). An
    -- item named with two words or more goes before the spells: "sleep bolt" was answered as the spell Sleep
    local function itemRequest(least)
        local v2items = xi.v2 ~= nil and rawget(xi.v2, 'items') or nil
        if v2items == nil or type(v2items.partyRequest) ~= 'function' then
            return false
        end

        local okI, took = pcall(v2items.partyRequest, player, text, least)
        if not okI then
            print('[bots] item request: ' .. tostring(took))
        end

        return okI and took == true
    end

    if itemRequest(2) or spellRequest(player, text) or itemRequest() then
        return
    end

    local word = string.lower((text or ''):match('^%s*(%a+)') or '')
    -- (2026-12-06 review) the orders first: "stay" and "release" are also job ability names (pet commands)
    local isOrder = word == 'follow' or word == 'stay' or word == 'attack' or word == 'stop' or word == 'release'
    if not isOrder and abilityRequest(player, text) then
        return
    end

    if word ~= 'follow' and word ~= 'stay' and word ~= 'attack' and word ~= 'stop' and word ~= 'release' then
        -- not an order: party talk (a bot may answer)
        if talk then
            local list = {}
            for _, member in pairs(player:getParty() or {}) do
                if member:getObjType() == xi.objType.PC and BotIsBot(member:getID()) and member:getZoneID() == player:getZoneID() then
                    list[#list + 1] = member
                end
            end

            talk.onParty(player, text or '', list)
        end

        return
    end

    -- (v0.3.3, G18) every bot obeys, one of them answers: five "k, following" for one "follow" was five lines for one order
    local answered = false
    local oneVoice = xi.v2.party ~= nil and xi.v2.party.requestsOn ~= nil and xi.v2.party.requestsOn(player)
    for _, member in pairs(player:getParty() or {}) do
        local id = member:getID()
        if member:getObjType() == xi.objType.PC and BotIsBot(id) then
            local st = state[id] or {}
            state[id] = st
            if word == 'follow' then
                st.mode = 'follow'
            elseif word == 'stay' then
                st.mode = 'stay'
                BotStop(id)
            elseif word == 'release' then
                if member:isDead() then
                    st.releaseNow = true -- (the dead branch of its brain sends it to its Home Point)
                end
            elseif word == 'stop' then
                st.attacking = nil
                BotAttackOff(id)
                BotStop(id)
            elseif word == 'attack' then
                local t = player:getCursorTarget() or player:getTarget()
                if t and t:isAlive() and t:getObjType() == xi.objType.MOB then
                    st.attacking = t:getID()
                    BotAttack(id, t)
                    BotFollow(id, t, MELEE_STOP)
                end
            end

            member:timer(math.random(500, 1500), function(b)
                local line = ({ follow = 'k, following', stay = 'k, staying here', stop = 'stopping', attack = 'on it',
                                release = b:isDead() and 'ok, see you back in town' or nil })[word]
                if line and not (oneVoice and answered) then
                    answered = true
                    chat(b, 4, line)
                end
            end)
        end
    end
end

-- (2026-11-23, Yenkei) !squad attack / !squad stop (squad.lua) order the bot players in your party too, as "attack" /
-- "stop" in party chat do. Returns how many bots took the order.
-- (2026-11-27, SprinklesAK: "bots in my party never reply to party chat") This was a second xi.bots.partyOrder, and it
-- replaced the one above: since 2026-11-23 your party chat reached this function instead, so bot players in your
-- party did not talk back, did not take "follow" / "stay" / "release", and did not cast what you asked for. It has
-- its own name now; party chat goes to the handler above again.
xi.bots.squadOrder = function(player, word, mob)
    local n = 0
    for _, member in pairs(player:getParty() or {}) do
        local id = member:getID()
        if member:getObjType() == xi.objType.PC and BotIsBot and BotIsBot(id) and member:getZoneID() == player:getZoneID() and member:isAlive() then
            local st = state[id] or {}
            state[id] = st
            if word == 'attack' and mob ~= nil then
                st.attacking = mob:getID()
                BotAttack(id, mob)
                BotFollow(id, mob, MELEE_STOP)
            elseif word == 'stop' then
                st.attacking = nil
                BotAttackOff(id)
                BotStop(id)
            end

            n = n + 1
        end
    end

    return n
end

return m
