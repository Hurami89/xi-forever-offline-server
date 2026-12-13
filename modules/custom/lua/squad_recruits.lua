-----------------------------------
-- Recruits (plan: claude/PLAN-recruits-and-bot-alliance-2026-12-10.md in the project).
-- A recruit is a bot player that belongs to you. It stays in your Squads menu while it is away, comes when you call it
-- and goes when you dismiss it, and the bot roster (bots_life.lua) leaves it alone. In your party it plays by your
-- squad's rules, as every bot player in a real player's party does (gambits_member.lua, bots_party.lua), with its
-- settings under its character id.
--
--   !recruit                      your recruits
--   !recruit add <Name>           a bot player in your party becomes your recruit
--   !recruit call <Name|all>      it logs in beside you and joins your party
--   !recruit dismiss <Name|all>   it leaves your party and logs out
--   !recruit release <Name>       it is a free bot player again (an enlisted squad mate: a squad mate again)
--   (a last word "panel" also answers with the Squads menu's lines, squadpanel:rec|... and squadpanel:recend|...)
--
-- Stage 2 (2026-12-10), the record: a squad mate can be ENLISTED. A character is made from its squad row (name, race,
-- face, nation, jobs, levels, exp) and the row stays the record: what the row says is put on the character when it logs
-- in, and the levels the character gains are written back to squad_job. Still a trial, so it is switched on per world:
--   !recruit enlistment on|off    (GM) allow !recruit enlist in this world; off by default
--   !recruit enlist <slot|Name>   that squad mate becomes a recruit (it must be dismissed, and not on a venture)
-- While it is enlisted, the squad's Call for that mate calls the recruit (squad.lua callMate asks xi.recruits.callMate).
-- Release undoes it: the mate is a squad mate again with the levels it gained; its character is kept for the next time.
--
-- Borrowed from its owner while it is a recruit (decided in the plan): the level cap (never under the limit breaks of
-- the bot's own level) and the quested weapon skills (given at a sync, taken back at release).
--
-- Stage 3 (2026-12-10), player rules: a recruit takes no loot (it passes on everything in its pool, and the bots' own
-- loot rules leave it out: bots_live_loot.lua readPool), and a world setting gives recruits max skills:
--   !recruit maxskills on|off     (GM) recruits' combat and magic skills are kept at their caps; off by default
--   !recruit allowance on|off     (GM, 2026-12-11) world level 3: an owner pays for a recruit's job supplies when it is
--                                 short (squad_recruit_kit.lua K.allowance); off by default (it uses what is in its bags)
-- Mob gil (2026-12-10): the gil a recruit gains while it is in your party is handed to you at the next pass (handGil).
-- The conversion (2026-12-10): a world switch (!recruit conversion on | off, GM; check; undo). While it is on, every
-- squad mate is enlisted the first time it is called. The squad's own Call, Dismiss and "dismiss all" reach an enlisted
-- mate's recruit (squad.lua asks R.callMate, R.dismissMate, R.dismissAllMates, R.mateOut).
-- The kit of an enlisted mate (2026-12-10): its settings, outfit, ammunition and automaton, squad_recruit_kit.lua.
-- Merits (2026-12-10): squad_recruit_merits.lua (!recruit merits <Name>, !recruit merit <Name> <merit> [down] [n]).
--
-- NOT yet: the big conversion, a recruit's squad settings and gear (an enlisted mate starts on its job's stock rules and
-- the gear a new character gets), skills and merits in the record, co-op travel. (Exp inside a level, and since
-- 2026-12-11 a lost level, are read only on a map server that has BotJobExp.) A recruited bot player has
-- no squad row yet. (Hardcore: bot players party with every mode on a map server built with the recruits batch.)
-- Who is whose is kept in the database, table squad_body (Squadmates V2, 2026-12-11, squad_body.cpp), so a backup or a
-- restore takes it along. The old file squad_recruits_state.lua is read once into the table and renamed *.imported; a
-- map server without SquadBodyEngine still uses the file.
--
-- Wiring: one init.txt line after custom/lua/bots.lua (custom/lua/squad_recruits.lua); bots_life.lua calls
-- xi.recruits.tick and xi.recruits.isRecruit (three marked places); squad.lua's callMate asks xi.recruits.callMate.
-- Lua only: a restart, no rebuild.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- Command-only: do not register an empty override module.

xi = xi or {}
xi.recruits = xi.recruits or {}
local R = xi.recruits
local okMember, MEMBER = pcall(require, 'modules/custom/v2/member')

-- xi.v2.member, or nil on a server without the V2 folder
local function member()
    local v2 = rawget(xi, 'v2')
    local M = type(v2) == 'table' and v2.member or nil
    if type(M) ~= 'table' and okMember and type(MEMBER) == 'table' then
        M = MEMBER
    end

    return type(M) == 'table' and M or nil
end

-- (Squadmates V2 step 5, design 3.3) is this perk on for this body (the world's preset and a GM's setting,
-- xi.v2.member)? A server without the V2 folder: on, as before the perks were options.
local function perkOn(bot, name)
    local M = member()
    if not M or type(M.perk) ~= 'function' then
        return true
    end

    return M.perk(bot, name) == true
end

R.perkOn = perkOn

-- ... and in this world, for a place with no body at hand (a command's answer)
local function perkWorld(name)
    local M = member()
    if not M or type(M.worldOn) ~= 'function' then
        return true
    end

    return M.worldOn(name) == true
end

R.STATE_PATH   = R.STATE_PATH or 'modules/custom/lua/squad_recruits_state.lua'
R.MAX_OWNED    = 18  -- recruits one character may have (your party still has six places); 9 until 2026-12-10, the owner: "we're upping it to 18"
R.TICK_EVERY   = 5   -- seconds between passes
R.TICK_BUSY    = 1   -- ... while a recruit is on its way in or out (2 until step 5b: design 9.1, a call in under 3 seconds)
R.OWNER_GONE_S = 60  -- its owner is not in the world this long: it logs out (a zone change is much shorter)
R.JOIN_TRIES   = 12  -- passes a called recruit keeps trying to join before it gives up and goes home
R.LOGIN_EVERY  = 20  -- seconds between two tries to log a called recruit in
R.MOVE_EVERY   = 15  -- seconds between two tries to bring a called recruit to its owner's area
R.SYNC_EVERY   = 60  -- seconds between two looks at the owner's level cap and weapon skills, and at the record
R.SETTLE_S     = 2   -- seconds a character is in the world before its row is put on it (its log in is finished first;
                     -- 4 until step 5b. BotLogin logs it in at once, so this waits only for what the log in sets off.
                     -- Every call writes its times to the log: "[recruits] <name> called: ...")
R.STRIP_TRIES  = 10  -- (2026-12-11) failed log ins to give back issued gear before it is tried only every R.STRIP_SLOW_S
R.STRIP_SLOW_S = 600
R.RAISED_NEAR  = 10  -- (2026-12-11) yalms: up again this near where it fell is a Raise (no wait), not its Home Point
R.HOLD_STEP_S  = 30  -- (2026-12-11) a fallen recruit's [Bot]BackAt is put this far ahead at each pass while it waits
R.GIVE_EVERY   = 600 -- (2026-12-11, recruits' bags) seconds between two tries to give a released recruit's things back
R.ENLIST_VAR   = '[Recruit]Enlistment' -- server variable: 1 = !recruit enlist is allowed in this world
R.SKILLS_VAR   = '[Recruit]MaxSkills'  -- server variable: 1 = recruits' skills are kept at their caps
R.ALLOW_VAR    = '[Recruit]Allowance'  -- (2026-12-11) server variable: 1 = owners pay for recruits' supplies at level 3
R.CONVERT_VAR  = '[Recruit]Converted'  -- server variable: 1 = the conversion: every squad mate is a recruit in this world
R.GIL_MAX      = 999999999 -- the most gil a character carries (a recruit keeps its share while its owner is there)
R.NAME_LETTERS = { 'a', 'o', 'e', 'i', 'u' } -- a taken name gets "a", then "o" ... (the plan's name rule)
R.GUEST_KEEP_S = 100 * 86400 -- a visitor's recruit character is kept this long after its owner was last seen here
                             -- (an open world keeps a visitor's place 90 days: launcher_passport.py LOCKER_DAYS)

-- [bot character id] = {
--   owner = character id (0: released, its borrowed weapon skills still to take back), at = when it was recruited,
--   out = 1 called / 0 dismissed, name, mj / ml / sj / sl = its jobs and levels when last seen (the menu shows them
--   while it is away), ws = { the weapon skill unlock ids it borrowed },
--   mate = the squad mate it was made from (squad_mate.id; 0 = a recruited bot player), built = 1 once its jobs, levels,
--   skills and spells were put on it and checked, off = 1 a discharged mate's character, kept for the next enlistment,
--   snap = the mate's "job:level:exp" rows when it was enlisted (for a look, should a record ever need repair),
--   travel (2026-12-10): g = 1 its owner is a visitor from another world, seen = when its owner was last in the world,
--   on = its owner's name, mn = its mate's name, lk = its mate's race * 256 + face (who it was made from: a visit
--   numbers a squad anew, so a visitor's recruits are found again by these names),
--   strip (2026-12-11) = 1 a discharged mate's character that was away at its release: it logs in once by itself so
--   that its issued gear and borrowed weapon skills are taken back (step), then logs out,
--   recruits' bags (2026-12-11, world level 3): bag = 1 its character's inventory and wardrobes hold its owner's things
--   (its squad bag went into them: R.fillBag), give = 1 they are still to go back (released or set aside: giveBack, once
--   it is offline), gto = where they go: the mate's squad bag (its id), 0 the trove }
local state    = nil
local run      = {} -- [bot id] = what only matters while the server runs (tries, timers); never saved
local lastTick = 0
local busy     = false
local noted    = false -- an entry was changed outside a pass's own result: the next pass saves
local chatOwners = {}  -- [owner id] = true: an enlisted mate is with it (squad chat is polled for it, R.tick)

-----------------------------------
-- the state file (a map server without SquadBodyEngine; and the one import into the table, below)
-----------------------------------
local function loadFile()
    local out = {}
    local f = io.open(R.STATE_PATH, 'r')
    if not f then
        -- (2026-12-11) save() was stopped between its two renames: the copy before it is the file
        f = io.open(R.STATE_PATH .. '.bak', 'r')
        if f then
            print('[recruits] ' .. tostring(R.STATE_PATH) .. ' is missing: read from its .bak')
        end
    end

    if not f then
        return out
    end

    local text = f:read('*a') or ''
    f:close()
    -- read as text, never run: a damaged file loses entries, it cannot do anything else
    for id, body in text:gmatch('%[(%d+)%]%s*=%s*{(.-)}') do
        local e = { ws = {} }
        for key, value in body:gmatch('(%a+)%s*=%s*(%d+)') do
            e[key] = tonumber(value)
        end

        for key, value in body:gmatch("(%a+)%s*=%s*'([^']*)'") do
            if key == 'name' then
                e.name = value
            elseif key == 'snap' then
                e.snap = value
            elseif key == 'on' then
                e.on = value
            elseif key == 'mn' then
                e.mn = value
            elseif key == 'ws' then
                for n in value:gmatch('%d+') do
                    e.ws[#e.ws + 1] = tonumber(n)
                end
            end
        end

        if e.owner ~= nil then
            e.at, e.out, e.name = e.at or 0, e.out or 0, e.name or '?'
            e.mj, e.ml, e.sj, e.sl = e.mj or 0, e.ml or 0, e.sj or 0, e.sl or 0
            e.mate, e.built, e.off, e.snap = e.mate or 0, e.built or 0, e.off or 0, e.snap or ''
            e.g, e.seen, e.lk, e.on, e.mn = e.g or 0, e.seen or 0, e.lk or 0, e.on or '', e.mn or ''
            e.strip = e.strip or 0
            e.bag, e.give, e.gto = e.bag or 0, e.give or 0, e.gto or 0
            e.rec = e.rec or 0
            out[tonumber(id)] = e
        end
    end

    return out
end

local function saveFile(st)
    local tmp = tostring(R.STATE_PATH) .. '.tmp'
    local f = io.open(tmp, 'w')
    if not f then
        print('[recruits] could not write ' .. tmp)
        return false
    end

    local ids = {}
    for id in pairs(st) do
        ids[#ids + 1] = id
    end

    table.sort(ids)
    f:write('-- The recruits of this world: which bot player belongs to which character (squad_recruits.lua writes this file).\n')
    f:write('return {\n')
    for _, id in ipairs(ids) do
        local e = st[id]
        f:write(string.format(
            "    [%d] = { owner = %d, at = %d, out = %d, name = '%s', mj = %d, ml = %d, sj = %d, sl = %d, ws = '%s', " ..
            "mate = %d, built = %d, off = %d, snap = '%s', g = %d, seen = %d, lk = %d, on = '%s', mn = '%s', strip = %d, " ..
            "bag = %d, give = %d, gto = %d, rec = %d },\n",
            id, e.owner, e.at or 0, e.out or 0, (tostring(e.name or '?'):gsub('[^%a?]', '')), e.mj or 0, e.ml or 0, e.sj or 0,
            e.sl or 0, table.concat(e.ws or {}, ','), e.mate or 0, e.built or 0, e.off or 0,
            (tostring(e.snap or ''):gsub('[^%d:;]', '')), e.g or 0, e.seen or 0, e.lk or 0,
            (tostring(e.on or ''):gsub('[^%a]', '')), (tostring(e.mn or ''):gsub('[^%a]', '')), e.strip or 0,
            e.bag or 0, e.give or 0, e.gto or 0, e.rec or 0))
    end

    f:write('}\n')
    -- (2026-12-11) the whole file or none of it: written to .tmp first, the old file kept as .bak. A file cut short by a
    -- crash lost the entries after the cut, and a lost entry is a bot player again (bots_life.lua), with the mate's name.
    local okW = f:flush()
    f:close()
    if not okW then
        print('[recruits] could not write ' .. tmp)
        os.remove(tmp)
        return false
    end

    local path, bak = R.STATE_PATH, R.STATE_PATH .. '.bak'
    local hadOld = io.open(path, 'r')
    if hadOld then
        hadOld:close()
        os.remove(bak)
        if not os.rename(path, bak) then
            os.remove(path) -- (no .bak this time; the new file still replaces it whole)
        end
    end

    if not os.rename(tmp, path) then
        print('[recruits] could not put ' .. tmp .. ' in place of ' .. tostring(path))
        return false
    end

    return true
end

-----------------------------------
-- who is whose in the database (Squadmates V2, 2026-12-11): the table squad_body (squad_body.cpp)
-- The file was outside every backup, and after a database restore an unrelated bot could become a squad mate. With the
-- table, ownership goes wherever the database goes. The file is read once, into an empty table, and then renamed.
-----------------------------------
R.IMPORTED_VAR = '[Recruit]BodiesImported' -- server variable: 1 = the old file was put into the table (never again)

local function dbReady()
    return type(SquadBodyEngine) == 'function' and type(GetSquadBodies) == 'function' and type(SaveSquadBodies) == 'function'
end

local importPending = false -- the file was read into the state, but the table has not taken it yet
local readFailedSaid = false

-- an entry as the table takes it (the same fields; its borrowed weapon skills as "id,id,...", names as the file had them)
local function rowOf(e)
    return {
        owner = e.owner or 0, at = e.at or 0, out = e.out or 0, name = (tostring(e.name or '?'):gsub('[^%a?]', '')),
        mj = e.mj or 0, ml = e.ml or 0, sj = e.sj or 0, sl = e.sl or 0, ws = table.concat(e.ws or {}, ','),
        mate = e.mate or 0, built = e.built or 0, off = e.off or 0, snap = (tostring(e.snap or ''):gsub('[^%d:;]', '')),
        g = e.g or 0, seen = e.seen or 0, lk = e.lk or 0, on = (tostring(e.on or ''):gsub('[^%a]', '')),
        mn = (tostring(e.mn or ''):gsub('[^%a]', '')), strip = e.strip or 0, bag = e.bag or 0, give = e.give or 0,
        gto = e.gto or 0, rec = e.rec or 0,
    }
end

local function entryOf(row)
    local e = {}
    for key, value in pairs(row) do
        e[key] = value
    end

    e.ws = {}
    for n in tostring(row.ws or ''):gmatch('%d+') do
        e.ws[#e.ws + 1] = tonumber(n)
    end

    e.name, e.snap, e.on, e.mn = e.name ~= '' and e.name or '?', e.snap or '', e.on or '', e.mn or ''
    return e
end

local function saveDb(st)
    local rows = {}
    for id, e in pairs(st) do
        rows[id] = rowOf(e)
    end

    local ok, saved = pcall(SaveSquadBodies, rows)
    if not ok or saved ~= true then
        print('[recruits] who is whose could not be written to the table squad_body: ' .. tostring(ok and 'the database refused it' or saved))
        return false
    end

    return true
end

-- the import is done: the file (and its .bak) is renamed, and the server variable keeps it from ever being read again
local function importDone(count)
    importPending = false
    SetServerVariable(R.IMPORTED_VAR, 1)
    for _, path in ipairs({ R.STATE_PATH, R.STATE_PATH .. '.bak' }) do
        local f = io.open(path, 'r')
        if f then
            f:close()
            os.remove(path .. '.imported')
            if not os.rename(path, path .. '.imported') then
                print('[recruits] could not rename ' .. tostring(path) .. ' (it is not read again: ' .. R.IMPORTED_VAR .. ' is set)')
            end
        end
    end

    print(string.format('[recruits] %d recruit(s) moved from %s into the table squad_body', count, tostring(R.STATE_PATH)))
end

local function load()
    if state then
        return state
    end

    if not dbReady() then
        state = loadFile()
        return state
    end

    local ok, rows = pcall(GetSquadBodies)
    if not ok or type(rows) ~= 'table' then
        -- not kept: the next call reads again, and nothing is saved meanwhile (an empty state saved would free every recruit)
        if not readFailedSaid then
            readFailedSaid = true
            print('[recruits] the table squad_body could not be read: recruits are left as they are until it can')
        end

        return {}
    end

    readFailedSaid = false
    state = {}
    for id, row in pairs(rows) do
        state[tonumber(id)] = entryOf(row)
    end

    if next(state) == nil and GetServerVariable(R.IMPORTED_VAR) ~= 1 then
        local old = loadFile()
        local count = 0
        for _ in pairs(old) do
            count = count + 1
        end

        if count > 0 then
            state = old
            importPending = true
            if saveDb(state) then
                importDone(count)
            end
        else
            SetServerVariable(R.IMPORTED_VAR, 1)
        end
    end

    return state
end

local function save()
    if not dbReady() then
        return saveFile(load())
    end

    if state == nil then
        return false -- the table could not be read: nothing to write over it
    end

    if not saveDb(state) then
        return false
    end

    if importPending then
        local count = 0
        for _ in pairs(state) do
            count = count + 1
        end

        importDone(count)
    end

    return true
end

-- (tests and tools) the state as read, and a save of it; R.forgetState drops the cache so the next read is fresh
R.loadState = load
R.saveState = save
function R.forgetState()
    state, importPending = nil, false
end

-----------------------------------
-- small helpers
-----------------------------------
local function ready()
    return type(BotIsBot) == 'function' and type(BotList) == 'function' and type(BotJoinParty) == 'function' and
        type(BotLogin) == 'function' and type(BotLogout) == 'function'
end

local function tell(player, text)
    pcall(function()
        local channel = xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3
        if channel ~= nil then
            player:printToPlayer('[Recruit] ' .. text, channel)
        else
            player:printToPlayer('[Recruit] ' .. text)
        end
    end)
end

local jobNames = nil
local function jobName(id)
    if jobNames == nil then
        jobNames = {}
        for name, value in pairs(type(xi.job) == 'table' and xi.job or {}) do
            if type(value) == 'number' and type(name) == 'string' and #name == 3 then
                jobNames[value] = name
            end
        end
    end

    return jobNames[id or 0] or '-'
end

local function inParty(bot, owner)
    local ok, party = pcall(function()
        return owner:getParty()
    end)

    for _, member in pairs((ok and type(party) == 'table') and party or {}) do
        if member:getID() == bot:getID() then
            return true
        end
    end

    return false
end

-- a recruit never arrives inside a Mog House
local function canArrive(owner)
    local ok, inside = pcall(function()
        return owner:isInMogHouse()
    end)

    return not (ok and inside)
end

-- (2026-12-12, Discord blitz) its owner is in a battlefield nobody can enter any more (begun, or full). -> why, or nil
local function arenaClosed(owner)
    local arena = type(rawget(xi, 'v2')) == 'table' and rawget(xi.v2, 'arena') or nil
    if type(arena) ~= 'table' then
        return nil
    end

    local ok, why = pcall(arena.closed, owner)
    return ok and why and (arena.WHY[why] or why) or nil
end

local function remember(bot, e)
    local mj, ml, sj, sl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
    if e.mj == mj and e.ml == ml and e.sj == sj and e.sl == sl then
        return false
    end

    e.mj, e.ml, e.sj, e.sl = mj, ml, sj, sl
    return true
end

local function wsMax()
    local top = 0
    for _, value in pairs(type(xi.wsUnlock) == 'table' and xi.wsUnlock or {}) do
        if type(value) == 'number' and value > top then
            top = value
        end
    end

    return top > 0 and top or 64
end

-- what it borrowed goes back (its own quested weapon skills, if it ever earns any, are not in e.ws and stay)
local function unborrow(bot, e)
    for _, w in ipairs(e.ws or {}) do
        pcall(function()
            bot:delLearnedWeaponskill(w)
        end)
    end

    e.ws = {}
end

local function logout(id)
    pcall(function()
        if type(BotHeal) == 'function' then
            BotHeal(id, false)
        end
    end)

    BotLogout(id)
end

-- a spot beside its owner
local function spotBy(owner)
    local pos, zone = owner:getPos(), owner:getZoneID()
    local x, y, z = pos.x + 1, pos.y, pos.z + 1
    if xi.navguard and xi.navguard.spot then
        local ok, nx, ny, nz = pcall(xi.navguard.spot, zone, x, y, z, pos) -- (beside the owner, never in a wall)
        if ok and nx and ny and nz then
            x, y, z = nx, ny, nz
        end
    end

    return zone, x, y, z, pos.rot or 0
end

-- beside its owner, for a recruit that is offline
local function place(id, owner)
    local zone, x, y, z, rot = spotBy(owner)
    return BotPlace(id, zone, x, y, z, rot)
end

-- to its owner's area, for a recruit that is online somewhere else (as !bots come does)
local function bring(bot, owner)
    local pos, zone = owner:getPos(), owner:getZoneID()
    if xi.navguard and xi.navguard.setPos then
        xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, zone, pos)
    else
        bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot, zone)
    end
end

-- (2026-12-11, the owner) an enlisted mate that fell waits as a squad mate that fell (squad.lua xi.squad.fallenWait:
-- not while the fight goes on, not before main.SQUAD_FALLEN_WAIT_MIN minutes; a Raise ends the wait). Its fall is
-- kept in the same char var on the owner, SQUAD_FELL_<mate id>. -> the line to say while it must wait, or nil
local function fallWait(owner, e)
    if (e.mate or 0) == 0 or type(xi.squad) ~= 'table' or type(xi.squad.fallenWait) ~= 'function' then
        return nil
    end

    local ok, line = pcall(xi.squad.fallenWait, owner, { id = e.mate, name = e.name })
    return ok and line or nil
end

-- its fall noted on the owner; up again where it fell (a Raise, its Reraise): no wait, as for a squad mate
local function noteFall(bot, owner, e, r)
    if (e.mate or 0) == 0 then
        return
    end

    local dead = bot:isDead()
    if dead and not r.fell then
        local pos = bot:getPos()
        r.fell = { zone = bot:getZoneID(), x = pos.x, z = pos.z }
        owner:setCharVar('SQUAD_FELL_' .. e.mate, os.time())
        pcall(R.chargeFall, bot, e, r) -- (Squadmates V2 step 3: its fall's exp is taken from its row)
    elseif not dead and r.fell then
        local pos, at = bot:getPos(), r.fell
        r.fell = nil
        if bot:getZoneID() == at.zone and (pos.x - at.x) ^ 2 + (pos.z - at.z) ^ 2 <= R.RAISED_NEAR ^ 2 then
            owner:setCharVar('SQUAD_FELL_' .. e.mate, 0)
            pcall(R.returnFall, bot, e, at.charge) -- (raised: what the Raise gave back goes back to the row)
        end
    end
end

-- after a fall it went to its Home Point: it stays there while it must wait (the bots' own way back, [Bot]BackAt,
-- included), and comes back once the wait is over. -> true while it waits
local function heldAfterFall(bot, owner, e, t)
    if (e.mate or 0) == 0 or bot:isDead() or bot:getZoneID() == owner:getZoneID() then
        return false
    end

    -- (Squadmates V2 step 5) "Back after a fall" off: no squad wait and no call. It comes back as any bot player does,
    -- once the bots' own wait at its Home Point is over ([Bot]BackAt, bots.lua: set when it homepoints), or with a Raise
    -- where it fell.
    if not perkOn(bot, 'callBack') then
        return (tonumber(bot:getCharVar('[Bot]BackAt')) or 0) > t
    end

    if fallWait(owner, e) ~= nil then
        bot:setCharVar('[Bot]BackAt', t + R.HOLD_STEP_S)
        return true
    end

    if bot:getCharVar('[Bot]BackAt') > t then
        bot:setCharVar('[Bot]BackAt', 0) -- (the squad's wait is over: the bots' own longer one is not kept)
    end

    return false
end

R.heldAfterFall = heldAfterFall

-- (2026-12-11, Discord bug report) a fallen mate called when it may be called (its wait is over, or the comfort "Call fallen
-- mates anytime" is on: xi.squad.fallenWait says nothing) comes back up, as a Classic mate is called back fresh: its body
-- goes to its Home Point now (the game's own way up, as for any character) and the call brings it to its owner. While the
-- wait is on (the default) it stays down; a Raise brings it back at once. "Back after a fall" off: the bots' own way, as
-- any bot player. -> true when it was sent up
R.riseOnCall = function(bot, owner, e)
    if
        not bot:isDead() or
        not perkOn(bot, 'callBack') or
        type(BotHomepoint) ~= 'function' or
        fallWait(owner, e) ~= nil
    then
        return false
    end

    bot:setCharVar('[Bot]BackAt', 0) -- (no wait at its Home Point: the call brings it)
    BotHomepoint(bot:getID())
    return true
end

-----------------------------------
-- (2026-12-11, recruits' bags; plan recruit-bags-s1-plan-2026-12-11.md) at world level 3 an enlisted mate's things are
-- its own character's: its inventory (made 80 slots big) and Mog Wardrobes 1-7. The Bag window shows them in the mate's
-- place (xitrove.lua), and the game equips, eats and uses from them as for any character. The C++ module moves them
-- (xitrove.cpp XiTroveRecruit*, only while the character is offline):
--   * before it logs in when called, what lies in the mate's squad bag goes into it (R.fillBag): at its enlistment,
--     and later what was put in the bag meanwhile. What does not fit stays in the bag, shown beside it.
--   * released, or set aside, its things go back once it is offline (giveBack): into the mate's squad bag, then the
--     trove. Nothing is deleted, and a character with things still to give back is never removed (spare).
-----------------------------------
local function levelThree()
    return R.kit ~= nil and type(R.kit.levelThree) == 'function' and R.kit.levelThree() == true
end

local function backend(name)
    local fn = rawget(_G, name)
    return type(fn) == 'function' and fn or nil
end

local function plural(n, one, many)
    return n == 1 and one or many
end

R.fillBag = function(owner, id, e)
    local fn = backend('XiTroveRecruitFill')
    if (e.mate or 0) == 0 or fn == nil or not levelThree() then
        return 0
    end

    local okF, r = pcall(fn, owner, id, e.mate)
    if not okF or type(r) ~= 'table' or r.ok ~= true then
        print(string.format('[recruits] %s: its squad bag could not go into its bags (%s)', tostring(e.name),
            okF and type(r) == 'table' and tostring(r.code) or tostring(r)))
        return 0
    end

    if e.bag ~= 1 then
        e.bag, noted = 1, true
    end

    local moved, left = tonumber(r.moved) or 0, tonumber(r.left) or 0
    if moved > 0 then
        tell(owner, string.format('%s put %d %s from its squad bag into its own bags.', e.name, moved, plural(moved, 'stack', 'stacks')))
    end

    if left > 0 then
        tell(owner, string.format('%d %s stay%s in %s\'s squad bag (no room, or it cannot carry %s): the Bag window shows %s beside it.',
            left, plural(left, 'stack', 'stacks'), left == 1 and 's' or '', e.name, plural(left, 'it', 'them'), plural(left, 'it', 'them')))
    end

    return moved
end

-- its things back to its owner (e.give). -> true when nothing is left to give back
local function giveBack(owner, id, e, r)
    local fn = backend('XiTroveRecruitEmpty')
    if fn == nil then
        return false
    end

    local okF, res = pcall(fn, owner, id, e.gto or 0)
    if okF and type(res) == 'table' and res.ok ~= true and res.code == 'nomate' and (e.gto or 0) ~= 0 then
        e.gto, noted = 0, true -- (its mate is gone: the trove)
        okF, res = pcall(fn, owner, id, 0)
    end

    if not okF or type(res) ~= 'table' or res.ok ~= true then
        if not r.giveTold then
            r.giveTold = true
            print(string.format('[recruits] %s: its things could not go back yet (%s)', tostring(e.name),
                okF and type(res) == 'table' and tostring(res.code) or tostring(res)))
        end

        return false
    end

    local bag, trove, left = tonumber(res.bag) or 0, tonumber(res.trove) or 0, tonumber(res.left) or 0
    if bag + trove > 0 then
        local where = {}
        if bag > 0 then
            where[#where + 1] = string.format('%d into its squad bag', bag)
        end

        if trove > 0 then
            where[#where + 1] = string.format('%d into your trove', trove)
        end

        tell(owner, string.format('%s gave its things back: %s.', e.name, table.concat(where, ', ')))
    end

    if left > 0 then
        if not r.giveTold then
            r.giveTold = true
            tell(owner, string.format('%d %s stay with %s for now (its squad bag and your trove are full, or %s cannot be stored). ' ..
                'It tries again every %d minutes.', left, plural(left, 'stack', 'stacks'), e.name, plural(left, 'it', 'they'), math.floor(R.GIVE_EVERY / 60)))
        end

        return false
    end

    e.give, e.bag, noted, r.giveTold = 0, 0, true, nil
    return true
end

-----------------------------------
-- who is whose
-----------------------------------
-- (a discharged mate's kept character counts: the roster must leave it alone too)
R.isRecruit = function(id)
    local e = load()[id]
    return e ~= nil and e.owner ~= 0
end

R.ownerOf = function(id)
    local e = load()[id]
    return (e ~= nil and e.owner ~= 0) and e.owner or nil
end

-- a character's recruits: bot character ids, oldest first (not the kept characters of discharged mates)
R.of = function(ownerId)
    local st, ids = load(), {}
    for id, e in pairs(st) do
        if e.owner == ownerId and ownerId ~= 0 and e.off ~= 1 then
            ids[#ids + 1] = id
        end
    end

    table.sort(ids, function(a, b)
        if st[a].at ~= st[b].at then
            return st[a].at < st[b].at
        end

        return a < b
    end)

    return ids
end

local function findMine(player, word)
    local key = string.lower(tostring(word or ''))
    local st = load()
    for _, id in ipairs(R.of(player:getID())) do
        if string.lower(st[id].name) == key or tostring(id) == key then
            return id, st[id]
        end
    end

    return nil
end

-- the recruit an owner's squad mate was enlisted as: its bot id and entry (a kept character too when `kept`)
local function ofMate(ownerId, mateId, kept)
    for id, e in pairs(load()) do
        if e.owner == ownerId and e.mate == mateId and mateId ~= 0 and (kept or e.off ~= 1) then
            return id, e
        end
    end

    return nil
end

-- for squad_recruit_merits.lua and squad_recruit_kit.lua
R.tell, R.jobName, R.find = tell, jobName, findMine

R.mateOf = function(id)
    local e = load()[id]
    return (e ~= nil and e.owner ~= 0 and e.off ~= 1 and (e.mate or 0) ~= 0) and e.mate or nil
end

-- (2026-12-11, recruits' bags) the character whose own bags hold this squad mate's things: an enlisted mate at world
-- level 3, or a released one whose things are still to go back. -> bot id, its name | nil (its squad bag holds them)
-- (xitrove.lua: the Bag window; squad_bags.lua: what the Gear view offers it)
R.bagOf = function(ownerId, mateId)
    local id, e = ofMate(ownerId, tonumber(mateId) or 0, true)
    if not id then
        return nil
    end

    if (e.off ~= 1 and levelThree()) or (e.give == 1 and e.bag == 1) then
        return id, e.name
    end

    return nil
end

-----------------------------------
-- the record: the squad rows of an enlisted mate (squad.cpp: GetSquad, SetSquadJob)
-----------------------------------
-- an owner's squad rows, or nil when they could not be read (then nothing is concluded from them)
local function squadOf(ownerId, cache)
    if cache and cache[ownerId] ~= nil then
        return cache[ownerId] or nil
    end

    local squad = nil
    if type(GetSquad) == 'function' then
        local ok, rows = pcall(GetSquad, ownerId)
        if ok and type(rows) == 'table' then
            squad = rows
        end
    end

    if cache then
        cache[ownerId] = squad or false
    end

    return squad
end

-- is this mate away on a venture? (squad_ventures.lua)
local function onVenture(player, mate)
    if type(xi.squad) == 'table' and type(xi.squad.ventures) == 'table' and type(xi.squad.ventures.away) == 'function' then
        local okA, away = pcall(xi.squad.ventures.away, player, mate)
        return okA and away and true or false
    end

    return false
end

-- A visitor from another world (co-op, the hub). Travel (2026-12-10, the owner: "recruits can travel to other worlds
-- too, because we're gonna convert everyone's squad mates"): the squad rows are the record and travel in the passport
-- (launcher_passport.py), so in a converted world a visitor's mates are enlisted here exactly as a resident's are, as
-- characters of THIS world made from the rows. What they gain goes into the rows and home with them. A visit numbers
-- the visitor and its squad anew, so on the next visit its characters are found again by the two names (adopt, below).
local function isGuest(player)
    local ok, yes = pcall(function()
        return xi.coop ~= nil and type(xi.coop.isGuest) == 'function' and xi.coop.isGuest(player)
    end)

    return ok and yes and true or false
end

-- letters only, as names are kept in the state file
local function plainName(text)
    return (tostring(text or ''):gsub('[^%a]', ''))
end

local function lookOf(mate)
    return (tonumber(mate.race) or 0) * 256 + (tonumber(mate.face) or 0)
end

-- Its squad mate is not the mate it was made from: the character is set aside and never called again. (Its name is
-- free for a new character: spare.)
local function unlink(id, e)
    -- (2026-12-11) what it was issued and borrowed as that mate goes back, at a log in of its own (step), as at a release
    -- while it is away
    if e.off ~= 1 and e.built == 1 then
        e.strip = 1
    end

    -- (2026-12-11, recruits' bags) its things go back to its owner's trove (the mate in its place is another one)
    if e.bag == 1 then
        e.give, e.gto = 1, 0
    end

    e.off, e.out, e.mate, e.snap = 1, 0, 0, ''
    noted = true
    if R.merits and R.merits.forget then
        pcall(R.merits.forget, id)
    end
end

-- Is this entry still about THIS mate? A squad that comes back from a visit is put in place slot by slot, so a
-- mate's number can come back as another mate. Renamed (!squad rename: same race and face): the same mate, its new
-- name is noted (the character keeps the name it has). Another name AND another look: another mate.
local function sameMate(e, mate)
    local name, look = plainName(mate.name), lookOf(mate)
    if (e.mn or '') == '' or (e.lk or 0) == 0 then
        if e.mn ~= name or e.lk ~= look then
            e.mn, e.lk, noted = name, look, true -- (an entry from before these were kept)
        end

        return true
    end

    if e.mn == name then
        return true
    end

    if e.lk == look then
        e.mn, noted = name, true
        return true
    end

    return false
end

-- A character nobody will call again: set aside (unlink), or a visitor's whose owner was last seen here longer ago
-- than R.GUEST_KEEP_S. BotCreate removes an offline bot player that has the name it is asked for, so such a
-- character does not keep its name from a new one.
local function spare(e, now)
    if e.owner == 0 or e.give == 1 then
        return false -- (2026-12-11: never while its owner's things are still on it)
    end

    if e.off == 1 and (e.mate or 0) == 0 then
        return true
    end

    return e.g == 1 and GetPlayerByID(e.owner) == nil and now - math.max(e.seen or 0, e.at or 0) > R.GUEST_KEEP_S
end

-- ofMate, checked: the entry is still about this mate. -> id, entry | nil
local function linked(ownerId, mate, kept)
    local id, e = ofMate(ownerId, mate.id, kept)
    if not id then
        return nil
    end

    if not sameMate(e, mate) then
        unlink(id, e)
        save()
        return nil
    end

    return id, e
end

-- the mate's row: mate, true | nil, true (the squad was read and the mate is not in it) | nil, false (not read)
local function mateRow(ownerId, mateId, cache)
    local squad = squadOf(ownerId, cache)
    if not squad then
        return nil, false
    end

    for _, mate in pairs(squad) do
        if type(mate) == 'table' and mate.id == mateId then
            return mate, true
        end
    end

    return nil, true
end

-- (squad_recruit_kit.lua: the mate's row for its automaton). (2026-12-11) Set here, below mateRow: above it, the name
-- was still the global mateRow (nil), so an enlisted Puppetmaster never got the mate's automaton.
R.mateRow = mateRow

local function rowLevel(mate, job)
    local info = mate.jobs and mate.jobs[job]
    return info and tonumber(info.level) or 0, info and tonumber(info.exp) or 0
end

-- the exp a character has on a job, or nil when this map server cannot say (BotJobExp comes with the rebuild batch)
local function jobExp(bot, job)
    if type(BotJobExp) ~= 'function' then
        return nil
    end

    local ok, exp = pcall(BotJobExp, bot:getID(), job)
    exp = ok and tonumber(exp) or nil
    return (exp ~= nil and exp >= 0) and exp or nil
end

local function snapshot(mate)
    local jobs, parts = {}, {}
    for job in pairs(mate.jobs or {}) do
        jobs[#jobs + 1] = job
    end

    table.sort(jobs)
    for _, job in ipairs(jobs) do
        local level, exp = rowLevel(mate, job)
        parts[#parts + 1] = string.format('%d:%d:%d', job, level, exp)
    end

    return table.concat(parts, ';')
end

-- one job on the character as its row says: unlocked, at that level, with that exp
local function putJob(bot, job, level, exp)
    bot:unlockJob(job)
    if bot:getMainJob() ~= job then
        bot:changeJob(job)
    end

    -- setLevel sets the level outright, past any limit on it (Level Sync, a battlefield cap, the "never above yours"
    -- perk): a body that levelled while synced played at its new level and the party lost its exp. The limit it had is
    -- laid over again at once, as the game's own level up does (charutils AddExperiencePoints).
    local cap = tonumber(bot:levelRestriction()) or 0
    bot:setLevel(level)
    if cap > 0 then
        bot:levelRestriction(cap)
    end

    -- setLevel leaves the exp one point under the next level (it is the GM command's): back down to the row's
    local okN, needed = pcall(GetSquadExpNeeded, level)
    needed = okN and tonumber(needed) or 0
    if needed > 1 then
        local del = (needed - 1) - math.max(0, math.min(tonumber(exp) or 0, needed - 1))
        while del > 0 do
            local part = math.min(del, 60000)
            bot:delExp(part)
            del = del - part
        end

        pcall(function()
            bot:setCharVar('expLost', 0) -- (delExp notes it as lost exp, which a Raise would give back)
        end)
    end
end

-- The row's jobs onto the character. all: every job of the row (a build); otherwise only a job whose level on the
-- character is not the row's. Main and support job as the row says.
-- (Squadmates V2 step 3, design 5.1) The row is the one home of levels and exp: the body is BUILT from it and never
-- written back (the old `record`, character -> row once a minute, is gone). Exp is paid straight into the row
-- (modules/custom/v2/body.lua) and a fall is charged to it (noteFall), so a body whose level is not the row's is put
-- back to the row's: up after a payment, a venture or the launcher, up again after a fall cost it a level. Exp inside
-- a level is the row's alone (the body's exp bar is not looked at, so it is not set at every kill).
local function applyJobs(bot, mate, all)
    local main = tonumber(mate.mjob) or 0
    if main == 0 then
        return false
    end

    local todo, mainTodo = {}, false
    for job in pairs(mate.jobs or {}) do
        local level = rowLevel(mate, job)
        local has = tonumber(bot:getJobLevel(job)) or 0
        if level > 0 and (all or level ~= has) then
            if job == main then
                mainTodo = true
            else
                todo[#todo + 1] = job
            end
        end
    end

    table.sort(todo)
    for _, job in ipairs(todo) do
        putJob(bot, job, rowLevel(mate, job))
    end

    -- the main job last, so the character ends on it
    if mainTodo then
        putJob(bot, main, rowLevel(mate, main))
    elseif bot:getMainJob() ~= main then
        bot:unlockJob(main)
        bot:changeJob(main)
    end

    local sub = tonumber(mate.sjob) or 0
    if bot:getSubJob() ~= sub then
        if sub ~= 0 then
            bot:unlockJob(0) -- (job 0: the support job itself)
        end

        bot:changesJob(sub)
    end

    return #todo > 0 or mainTodo
end

-- combat and magic skills at the cap of its jobs and levels (decided: a converted mate starts capped, then skills up)
local function capSkills(bot, mate)
    local last = (type(xi.skill) == 'table' and tonumber(xi.skill.HANDBELL)) or 45
    for skill = 1, last do
        local best = 0
        for job in pairs(mate.jobs or {}) do
            local level = rowLevel(mate, job)
            local ok, cap = pcall(function()
                return bot:getMaxSkillLevel(level, job, skill)
            end)

            if ok and (tonumber(cap) or 0) > best then
                best = tonumber(cap)
            end
        end

        if best > 0 then
            pcall(function()
                bot:setSkillLevel(skill, best * 10)
            end)
        end
    end
end

-- its spells: the ones a bot of its jobs and levels knows (bots_party.lua P.learn: every one, or with "spells from
-- scrolls" on the ones under the scroll level), and the scrolls the squad has learned (squad_unlock 60000 + spell id)
local function learnSpells(bot, owner)
    pcall(function()
        local P = require('modules/custom/lua/bots_party')
        if type(P) == 'table' and type(P.learn) == 'function' then
            P.learn(bot)
        end
    end)

    pcall(function()
        -- (Squadmates V2 step 5) "Spells" off: what a bot player of its jobs and levels learns (above), not the
        -- scrolls its squad learned
        if type(GetSquadUnlocks) ~= 'function' or type(GetSpell) ~= 'function' or not perkOn(bot, 'spells') then
            return
        end

        local key = tonumber(rawget(_G, 'SQUAD_SPELL_KEY')) or 60000
        local main, mlvl, sub, slvl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
        for itemId in pairs(GetSquadUnlocks(owner:getID()) or {}) do
            local spellId = (tonumber(itemId) or 0) - key
            if spellId > 0 and not bot:hasSpell(spellId) then
                local sp = GetSpell(spellId)
                local a = sp and main ~= 0 and sp:getLevel(main) or 0
                local b = sp and sub ~= 0 and sp:getLevel(sub) or 0
                if (a > 0 and a < 255 and a <= mlvl) or (b > 0 and b < 255 and b <= slvl) then
                    bot:addSpell(spellId, { silentLog = true })
                end
            end
        end
    end)
end

-- [bot id] = true while it is in the world (kept for the places that forget a stay: retire, the strip pass)
local seenJobs = {}
R.HOME_VAR = '[V2]Home' -- (on the character: 1 once its row is the one home of its levels, applyRecord)

-- (Squadmates V2 step 3) A fall is charged to the row, not read back from the character later (the old `record`,
-- character -> row once a minute, is gone: design 5.1, one home for each fact). The game takes its fall's exp from the
-- character (charutils DelExperiencePoints, char var expLost); the same exp is taken from the row's main job when the
-- fall is noticed (noteFall). With the "keep its level" perk (xi.v2.member, design 3.3; on for every squad mate in
-- step 3) never below the start of its level, as Classic: the character, put down a level by the game, is put back to
-- the row's level once it is up (syncRecord). A Raise gives back part of it (char_entity.cpp: 50% or 90% of expLost):
-- what came back on the character is given back to the row, never more than was taken. Needs jobExp for the Raise part.
R.chargeFall = function(bot, e, r)
    local mate, read = mateRow(e.owner, e.mate, nil)
    if not read or not mate or type(SetSquadJob) ~= 'function' then
        return
    end

    local job = tonumber(mate.mjob) or 0
    local level, exp = rowLevel(mate, job)
    local lost = tonumber(bot:getCharVar('expLost')) or 0
    if level <= 0 or lost <= 0 then
        return
    end

    local charge = { job = job, level = level, rowExp = exp, bodyLevel = tonumber(bot:getJobLevel(job)) or 0,
        bodyExp = jobExp(bot, job) }
    if perkOn(bot, 'keepLevel') then
        -- "Levels when it falls" on: never below the start of its level (Classic)
        charge.taken = math.min(lost, exp)
        SetSquadJob(mate.id, job, level, exp - charge.taken)
    else
        -- off (step 5): as a player, the whole loss, down a level when its exp in this level does not cover it (the
        -- game's own rule, charutils DelExperiencePoints: never below level 1, and the exp of the level below is that
        -- level's need minus what is still owed)
        local newLevel, newExp, owed = level, exp - lost, 0
        if newExp < 0 and level > 1 then
            local okN, needed = pcall(GetSquadExpNeeded, level - 1)
            needed = okN and tonumber(needed) or 0
            newLevel, owed = level - 1, -newExp
            newExp = math.max(0, needed - owed)
        end

        newExp = math.max(0, newExp)
        charge.taken = lost
        if newLevel == level then
            charge.taken = math.min(lost, exp)
        end

        charge.toLevel, charge.toExp = newLevel, newExp
        SetSquadJob(mate.id, job, newLevel, newExp)
    end

    r.fell.charge = charge
end

-- up again where it fell: the exp the Raise gave back on the character goes back to the row too
R.returnFall = function(bot, e, charge)
    if not charge or charge.taken <= 0 or charge.bodyExp == nil or type(SetSquadJob) ~= 'function' then
        return
    end

    local nowLevel, nowExp = tonumber(bot:getJobLevel(charge.job)) or 0, jobExp(bot, charge.job)
    if nowExp == nil then
        return
    end

    local back = 0
    if nowLevel == charge.bodyLevel then
        back = nowExp - charge.bodyExp
    elseif nowLevel == charge.bodyLevel + 1 then
        local okN, needed = pcall(GetSquadExpNeeded, charge.bodyLevel)
        back = nowExp + math.max(0, (okN and tonumber(needed) or 0) - charge.bodyExp)
    end

    back = math.max(0, math.min(back, charge.taken))
    if back == 0 then
        return
    end

    local mate, read = mateRow(e.owner, e.mate, nil)
    if not read or not mate then
        return
    end

    local level, exp = rowLevel(mate, charge.job)
    if level == charge.level then
        SetSquadJob(mate.id, charge.job, level, math.min(charge.rowExp, exp + back))
    elseif charge.toLevel ~= nil and level == charge.toLevel and level == charge.level - 1 then
        -- (step 5, "Levels when it falls" off) it lost a level: what comes back may take it up again, never past where it was
        local okN, needed = pcall(GetSquadExpNeeded, level)
        needed = okN and tonumber(needed) or 0
        local total = exp + back
        if needed > 0 and total >= needed then
            SetSquadJob(mate.id, charge.job, charge.level, math.min(charge.rowExp, total - needed))
        else
            SetSquadJob(mate.id, charge.job, level, total)
        end
    end
end
-- The row and the character, brought together (at its log in, and when the row's jobs changed while it is out).
-- First time: the build, checked before `built` is set. True when the saved entry changed.
local function applyRecord(bot, owner, e, mate)
    if e.built ~= 1 then
        applyJobs(bot, mate, true)
        if perkOn(bot, 'maxSkills') then
            capSkills(bot, mate) -- (step 5: "Skills" off, it starts with what it has and trains them)
        end

        learnSpells(bot, owner)
        local wantLevel = math.max(1, (rowLevel(mate, mate.mjob)))
        if bot:getMainJob() == mate.mjob and bot:getMainLvl() == wantLevel then
            e.built = 1
            pcall(bot.setCharVar, bot, R.HOME_VAR, 1) -- (built from its row: the row is its one home from the start)
            remember(bot, e)
            tell(owner, string.format('%s is ready: %s%d.', e.name, jobName(mate.mjob), wantLevel))
        else
            print(string.format('[recruits] %s could not be built from squad mate %d: it is %s%d, the row says %s%d',
                tostring(e.name), mate.id, jobName(bot:getMainJob()), bot:getMainLvl(), jobName(mate.mjob), wantLevel))
            tell(owner, string.format('%s could not be made ready (the map server log says why). Its squad row is untouched.', e.name))
        end

        return true
    end

    -- (Squadmates V2 step 3) once per body, the move to one home: a character that is above its row (it earned by the
    -- game's rules on a server from before this, and the minute's record had not caught up) gives its row those levels
    -- once ([V2]Home on the character marks it done). From then on nothing is read back from the character: its exp is
    -- paid into the row (modules/custom/v2/body.lua) and a fall is charged to the row (noteFall).
    local okH, home = pcall(bot.getCharVar, bot, R.HOME_VAR)
    if okH and tonumber(home) == 0 and type(SetSquadJob) == 'function' then
        for job in pairs(mate.jobs or {}) do
            local level = rowLevel(mate, job)
            local now = tonumber(bot:getJobLevel(job)) or 0
            if level > 0 and now > level then
                local nowExp = jobExp(bot, job) or 0
                SetSquadJob(mate.id, job, now, nowExp)
                mate.jobs[job].level, mate.jobs[job].exp = now, nowExp
            end
        end

        pcall(bot.setCharVar, bot, R.HOME_VAR, 1)
    end

    local changed = applyJobs(bot, mate, false)
    if changed then
        learnSpells(bot, owner)
        if perkOn(bot, 'maxSkills') then
            pcall(R.maxSkills, bot) -- (the caps of its new level, laid over in memory: R.maxSkills)
        end
    end

    return remember(bot, e)
end

-- a town: a city zone (the capitals, Jeuno) or one with a Mog House menu (as bots_inventory.lua inTown)
R.inTown = function(bot)
    local okC, city = pcall(function()
        return bit.band(bot:getZone():getTypeMask(), xi.zoneType.CITY) ~= 0
    end)

    if okC and city then
        return true
    end

    local okM, moghouse = pcall(function()
        return bot:canUseMisc(xi.zoneMisc.MOGMENU)
    end)

    return okM and moghouse == true
end

-- (Squadmates V2 step 5) "Changing jobs" off: a job change made on its card while it is out waits until it is in a
-- town, as a player's (at its next log in it comes on the new jobs: it changed at home). Meanwhile the level of the job
-- it is on follows its row. -> true while the change waits, and whether its jobs or levels were changed now
local function jobsWait(bot, owner, e, mate)
    if perkOn(bot, 'jobAnywhere') or R.inTown(bot) then
        local r = run[bot:getID()]
        if r then
            r.jobTold = nil
        end

        return false, false
    end

    local moved = false
    local okD, fallen = pcall(bot.isDead, bot)
    local job = bot:getMainJob()
    local level = rowLevel(mate, job)
    -- (the job's own level: under Level Sync its played level is lower, and is not a reason to build it again)
    if not bot:isEngaged() and not (okD and fallen) and level > 0 and level ~= (tonumber(bot:getJobLevel(job)) or 0) then
        putJob(bot, job, level)
        moved = remember(bot, e)
    end

    local r = run[bot:getID()] or {}
    run[bot:getID()] = r
    if owner and not r.jobTold then
        r.jobTold = true
        tell(owner, string.format('%s changes jobs the next time it is in a town.', e.name))
    end

    return true, moved
end

-- the record of an enlisted recruit that is online: nil when it is not one, else true when the saved entry changed
local function syncRecord(bot, owner, e, cache, why)
    if (e.mate or 0) == 0 or e.off == 1 then
        return nil
    end

    local mate, read = mateRow(e.owner, e.mate, cache)
    if not read then
        return false -- (the squad could not be read now: nothing is concluded)
    end

    if not mate then
        -- its squad mate was deleted: there is no record any more, so it is a plain recruit from here on
        e.mate, e.snap = 0, ''
        if owner and (e.rec or 0) ~= 1 then -- (a recruited bot player is freed at the next pass: step)
            tell(owner, string.format('%s has no squad mate any more (it was deleted): it stays your recruit.', e.name))
        end

        return true
    end

    if not sameMate(e, mate) then
        unlink(bot:getID(), e)
        if owner then
            tell(owner, string.format('%s was made from another squad mate than the one in that place now: it is set aside.', e.name))
        end

        return true
    end

    if why == 'leave' then
        -- (Squadmates V2 step 3) nothing to write back: the row is the home of its levels and exp, and its settings
        return false
    end

    -- at its log in (the build, the first time); later when the row's main or support job was changed, or a job's level
    -- on the character is not the row's (a payment, a venture, the launcher, a fall). A build that failed is tried again
    -- at the next log in, not every minute. Never while it lies fallen: a Raise gives back part of what it lost first.
    local changed = false
    local mainLevel = rowLevel(mate, mate.mjob)
    local newJobs = bot:getMainJob() ~= mate.mjob or bot:getSubJob() ~= (tonumber(mate.sjob) or 0)
    if why ~= 'apply' and e.built == 1 and newJobs then
        local waits, moved = jobsWait(bot, owner, e, mate)
        if waits then
            changed = moved
            newJobs, mainLevel = false, 0
        end
    end

    if why == 'apply' or (e.built == 1 and (newJobs or
        (mainLevel > 0 and (tonumber(bot:getJobLevel(mate.mjob)) or 0) ~= mainLevel)))
    then
        local okD, fallen = pcall(bot.isDead, bot)
        if bot:isEngaged() or (okD and fallen) then
            return false
        end

        changed = applyRecord(bot, owner, e, mate)
        why = 'apply'
    end

    -- a venture began while it is out: it heads off, as a squad mate does (squad_ventures.lua V.look)
    if owner and e.out == 1 and onVenture(owner, mate) then
        tell(owner, string.format('%s heads off on a venture.', e.name))
        R.dismiss(owner, tostring(bot:getID()))
        return true
    end

    -- what an enlisted mate brings to its character: its settings, its outfit, its ammunition (squad_recruit_kit.lua)
    if owner and e.built == 1 and R.kit and R.kit.pass then
        local okK, whyK = pcall(R.kit.pass, bot, owner, e, mate, why)
        if not okK then
            print('[recruits] kit: ' .. tostring(whyK))
        end
    end

    return changed
end

-- (Squadmates V2 step 3) its exp was just paid into its row (modules/custom/v2/body.lua): when its main job's level in
-- the row is no longer the character's, the character is built from the row now. Not while it fights or lies fallen
-- (as a Classic mate that levelled comes back at its new level once the fight is over): then at its next pass.
-- -> true when it was built
R.rebuild = function(bot)
    local id = bot:getID()
    local e = load()[id]
    if not e or (e.mate or 0) == 0 or e.off == 1 or e.built ~= 1 or bot:isEngaged() or bot:isDead() then
        return false
    end

    local owner = GetPlayerByID(e.owner)
    local mate, read = mateRow(e.owner, e.mate, nil)
    if not owner or not read or not mate then
        return false
    end

    -- (step 5) a job change that waits for a town: only the level of the job it is on
    local newJobs = bot:getMainJob() ~= mate.mjob or bot:getSubJob() ~= (tonumber(mate.sjob) or 0)
    if newJobs then
        local waits, moved = jobsWait(bot, owner, e, mate)
        if waits then
            return moved
        end
    end

    if not newJobs and rowLevel(mate, mate.mjob) == (tonumber(bot:getJobLevel(mate.mjob)) or 0) then
        return false
    end

    applyRecord(bot, owner, e, mate)
    return true
end

-- before any log out (the row is the home of what it gained: nothing is written back)
local function retire(id, e, bot, cache)
    if bot and (e.mate or 0) ~= 0 then
        pcall(syncRecord, bot, nil, e, cache, 'leave')
    end

    seenJobs[id] = nil -- (its next stay starts from its log in: record)
    logout(id)
end

-----------------------------------
-- (2026-12-11, Squadmates V2 piece 2) a squad row for every recruited bot player. A bot player you recruit gets a card in
-- your Squads menu like any squad mate: a squad_mate row in a free slot, made FROM the character (its name, race, face,
-- nation, jobs and levels), and its settings move from its character id to the row's id. From then on it is a recruit
-- with a row, as an enlisted mate is (the row is the record: what it gains is written there), except that the row was
-- made from it (rec = 1, nothing to build) and a Release frees it and removes the row (the owner, 2026-12-11: Release as
-- today in step 1). A recruit from before this gets its row at the first pass while its owner is in the world.
-- Deleting the row (!squad delete) is a release.
-----------------------------------
local function maxSlots()
    return tonumber(xi.squad and xi.squad.MAX_SLOTS) or 18
end

-- the first free slot of an owner's squad: slot | nil, true (full) | nil, false (the squad could not be read)
local function freeSlot(ownerId, cache)
    local squad = squadOf(ownerId, cache)
    if not squad then
        return nil, false
    end

    local taken = {}
    for _, mate in pairs(squad) do
        if type(mate) == 'table' and mate.slot then
            taken[tonumber(mate.slot)] = true
        end
    end

    for s = 1, maxSlots() do
        if not taken[s] then
            return s, true
        end
    end

    return nil, true
end

-- the character as a squad row takes it: { race, face, nation, mjob, sjob, jobs = { [job] = { level, exp } } } | nil
local function characterOf(id, bot)
    if type(SquadBodyCharacter) ~= 'function' then
        return nil
    end

    local ok, c = pcall(SquadBodyCharacter, id)
    if not ok or type(c) ~= 'table' or type(c.jobs) ~= 'table' then
        return nil
    end

    -- online: what the character has now (the database may be a little behind)
    if bot then
        pcall(function()
            c.race, c.face, c.nation = bot:getRace(), bot:getFace(), bot:getNation()
            c.mjob, c.sjob = bot:getMainJob(), bot:getSubJob()
            for job = 1, 22 do
                local level = tonumber(bot:getJobLevel(job)) or 0
                if c.jobs[job] ~= nil and level > 0 then
                    c.jobs[job].level = level
                    c.jobs[job].exp = jobExp(bot, job) or c.jobs[job].exp or 0
                end
            end

            if c.jobs[c.mjob] == nil then
                c.jobs[c.mjob] = { level = bot:getMainLvl(), exp = jobExp(bot, c.mjob) or 0 }
            end
        end)
    end

    local race = tonumber(c.race) or 0
    c.race = (race >= 1 and race <= 8) and race or 1
    c.face = math.max(0, math.min(15, tonumber(c.face) or 0))
    return c
end

-- the owner's variables named for one id (SQUAD_<LETTERS>_<id>[_<n>], squad_recruit_kit.lua K.mateVar): { name = value }
local function varsOf(owner, id)
    local out = {}
    if not (R.kit and R.kit.mateVar) then
        return out
    end

    local okV, vars = pcall(owner.getCharVarsWithPrefix, owner, 'SQUAD_')
    for name in pairs((okV and type(vars) == 'table') and vars or {}) do
        local prefix, of, tail = R.kit.mateVar(name)
        if prefix and of == id then
            local value = owner:getCharVar(name)
            if value ~= 0 then
                out[name] = { prefix = prefix, tail = tail, value = value }
            end
        end
    end

    return out
end

-- every variable named for `from` is written under `to` too (its own stay as they are)
local function copyVars(owner, from, to)
    local n = 0
    for _, v in pairs(varsOf(owner, from)) do
        owner:setCharVar(v.prefix .. to .. v.tail, v.value)
        n = n + 1
    end

    return n
end

-- The row for a recruited bot player. owner: the owner (in the world). -> the row's id | nil, why
local function giveRow(owner, id, e, bot, cache)
    if type(SaveSquadMate) ~= 'function' or type(SetSquadJob) ~= 'function' then
        return nil, 'this server cannot make squad rows'
    end

    local slot, read = freeSlot(owner:getID(), cache)
    if not slot then
        return nil, read and 'full' or 'the squad could not be read'
    end

    local c = characterOf(id, bot)
    if not c then
        return nil, 'its character could not be read'
    end

    local name = plainName(e.name)
    local okS, mateId = pcall(SaveSquadMate, owner:getID(), slot, { name = name, race = c.race, face = c.face,
        nation = tonumber(c.nation) or 0, mjob = tonumber(c.mjob) or 1, sjob = tonumber(c.sjob) or 0, template = 0 })
    mateId = okS and tonumber(mateId) or 0
    if mateId == 0 then
        return nil, 'the squad row could not be written'
    end

    if type(SquadMateUid) == 'function' then
        pcall(SquadMateUid, mateId) -- (piece 4: its permanent id, now)
    end

    local mate = { id = mateId, slot = slot, name = name, race = c.race, face = c.face, mjob = c.mjob, sjob = c.sjob, jobs = {} }
    for job, info in pairs(c.jobs) do
        local level, exp = tonumber(info.level) or 0, tonumber(info.exp) or 0
        if level > 0 then
            SetSquadJob(mateId, tonumber(job), level, exp)
            mate.jobs[tonumber(job)] = { level = level, exp = exp }
        end
    end

    -- its settings: what its owner set for it as a bot player (Rule Sets, range, position ...) is the row's now; the kit
    -- keeps the two the same from here on (squad_recruit_kit.lua K.syncVars: the row's side is the record)
    copyVars(owner, id, mateId)

    e.mate, e.rec, e.built, e.off = mateId, 1, 1, 0
    e.snap, e.mn, e.lk = snapshot(mate), name, lookOf(mate)
    e.on = plainName(owner:getName())
    if cache then
        cache[owner:getID()] = nil -- (the squad changed)
    end

    noted = true
    return mateId, slot
end

-- A recruited bot player is free again (a release, or its row was deleted): as a release of one did before rows.
local function freeBot(id, e, bot)
    if bot then
        unborrow(bot, e)
        load()[id] = nil
    elseif BotList()[id] and #(e.ws or {}) > 0 then
        e.owner, e.out, e.mate = 0, 0, 0 -- (what it borrowed goes back the next time it is on: step)
    else
        load()[id] = nil
    end

    run[id] = nil
    noted = true
    if R.merits and R.merits.forget then
        pcall(R.merits.forget, id)
    end
end

-- Release of a recruited bot player with a row: its settings stay with its character (copied back), the row and every
-- variable named for it go. -> true | nil, why (the row is kept then)
local function dropRow(owner, id, e)
    local mate, read = mateRow(owner:getID(), e.mate)
    if not read then
        return nil, 'Your squad could not be read just now. Try again.'
    end

    if mate then
        -- (squad bags: a row with anything in its bag is not removed; the items would have no owner)
        local block = xi.squad and xi.squad.bags and type(xi.squad.bags.deleteBlock) == 'function' and xi.squad.bags.deleteBlock(owner, mate)
        if block then
            return nil, tostring(block)
        end

        if R.kit and R.kit.settle then
            pcall(R.kit.settle, id, owner, mate.id) -- (a change made for it in its last minute)
        end

        copyVars(owner, mate.id, id)
        for name in pairs(varsOf(owner, mate.id)) do
            owner:setCharVar(name, 0)
        end

        if R.kit and R.kit.forget then
            pcall(R.kit.forget, id)
        end

        if type(xi.squad) == 'table' and type(xi.squad.forgetOrder) == 'function' then
            pcall(xi.squad.forgetOrder, owner)
        end

        if type(DeleteSquadMate) == 'function' then
            DeleteSquadMate(owner:getID(), mate.slot)
        end
    end

    return true
end

R.giveRow, R.freeSlot, R.dropRow = giveRow, freeSlot, dropRow -- (tests)

-----------------------------------
-- player rules (stage 3)
-----------------------------------
-- A recruit takes no loot (decided: it goes to the player): it passes on everything in its pool, whatever the bots'
-- own loot rules say. An item it has passed already costs nothing to ask again (bots.cpp BotPass).
-- (2026-12-11, Discord bug report) A party pool waits for every member, so a drop sat there until its timer, where a
-- Classic mate (a Trust, not a pool member) left it to the player at once. Once everyone else in the pool has passed,
-- the owner lots on it (bots.cpp BotOwnerTakes; never over its own choice, a full bag or a Rare it holds) and wins it
-- now. A bot of the party that lotted keeps its fair roll. Asked again at each pass, so a bot that passes later counts.
local function passLoot(id, bot, owner)
    if type(BotPass) ~= 'function' then
        return
    end

    local okP, pool = pcall(bot.getTreasurePool, bot)
    if not okP or not pool then
        return
    end

    local okI, items = pcall(pool.getItems, pool)
    for _, it in ipairs((okI and type(items) == 'table') and items or {}) do
        if it.id and it.id ~= 0 and it.slotId ~= nil then
            pcall(BotPass, id, it.slotId)
            if owner ~= nil and type(BotOwnerTakes) == 'function' then
                pcall(BotOwnerTakes, owner:getID(), it.slotId)
            end
        end
    end
end

-- Mob gil (2026-12-10, Hurami: a recruit hands its share to its owner). The game splits mob gil with a recruit as with
-- any party member (charutils::DistributeGil), where a Trust mate got none. Whatever a recruit has more than at the
-- last look, while it is in its owner's party, goes to the owner; what it had before it joined stays its own.
-- r.gil = what it had at the last look (nil = not in the party at the last look).
local function handGil(bot, owner, r)
    local have = tonumber(bot:getGil()) or 0
    if r.gil == nil or have <= r.gil then
        r.gil = have -- (the first look in this party, or it spent some)
        return 0
    end

    local gained = have - r.gil
    if (tonumber(owner:getGil()) or 0) + gained > R.GIL_MAX then
        return 0 -- (the owner's purse is full: it waits on the recruit)
    end

    if bot:delGil(gained) ~= true then
        return 0
    end

    owner:addGil(gained)
    return gained
end

-- in its owner's party, at each pass: what it found and gained goes to its owner. (Squadmates V2 step 5) "Gil and
-- drops" off: it keeps its share and takes part in the loot as any bot player (the world's loot option,
-- bots_live_loot.lua). -> true when something was handed over
R.handOver = function(id, bot, owner, r, gilSeen)
    if not perkOn(bot, 'noShare') then
        return false
    end

    pcall(passLoot, id, bot, owner)
    r.gil = gilSeen
    local ok, gave = pcall(handGil, bot, owner, r)
    return ok and (tonumber(gave) or 0) > 0
end

R.allowanceOn = function()
    return type(GetServerVariable) == 'function' and GetServerVariable(R.ALLOW_VAR) == 1
end

-- (Squadmates V2 step 5) the "Skills" perk of this world (design 3.3; !recruit perk maxSkills, or the old
-- !recruit maxskills on | off, sets it apart from the preset). R.SKILLS_VAR is no longer read.
R.maxSkillsOn = function()
    return perkWorld('maxSkills')
end

-- (Squadmates V2 step 3, design 3.3: "nothing a perk gives is written to the character") a map server with
-- v2_body.cpp lays the perks over in memory; an older one writes them, as before
local function inMemory()
    return type(V2BodyEngine) == 'function'
end

-- the world's "max skills" setting: its combat and magic skills up to the cap of its main and support job, never down.
-- Laid over in memory (V2BodySkill): its own trained skills stay in the database and are its own again at its next log
-- in, and after its release.
local function maxSkills(bot)
    local main, mlvl, sub, slvl = bot:getMainJob(), bot:getMainLvl(), bot:getSubJob(), bot:getSubLvl()
    local last = (type(xi.skill) == 'table' and tonumber(xi.skill.HANDBELL)) or 45
    local memory, id = inMemory(), bot:getID()
    for skill = 1, last do
        pcall(function()
            local want = tonumber(bot:getMaxSkillLevel(mlvl, main, skill)) or 0
            if sub ~= 0 then
                want = math.max(want, tonumber(bot:getMaxSkillLevel(slvl, sub, skill)) or 0)
            end

            if want > 0 and (tonumber(bot:getCharSkillLevel(skill)) or 0) < want * 10 then
                if memory then
                    V2BodySkill(id, skill, want * 10)
                else
                    bot:setSkillLevel(skill, want * 10)
                end
            end
        end)
    end
end

R.maxSkills = maxSkills

-----------------------------------
-- borrowed from the owner: level cap and quested weapon skills. True when the saved entry changed.
-----------------------------------
R.sync = function(bot, owner, e)
    -- (Squadmates V2 step 5) "Limit breaks, quested weapon skills" off: nothing borrowed. What it borrowed goes back
    -- (its level cap laid over in memory is its own again at its next log in: the database never had the owner's).
    if not perkOn(bot, 'ownerProgress') then
        local had = #(e.ws or {}) > 0
        if had then
            unborrow(bot, e)
        end

        local okSeen, seen = pcall(remember, bot, e)
        return had or (okSeen and seen) or false
    end

    pcall(function()
        local ownerCap, botCap = tonumber(owner:getLevelCap()) or 0, tonumber(bot:getLevelCap()) or 0
        if ownerCap > 0 then
            -- its owner's limit breaks, but never under the ones a character of its own level has done: a level 62 recruit
            -- of an owner still capped at 50 keeps 65 (it cannot be put back to 50)
            local own = math.ceil(bot:getMainLvl() / 5) * 5
            local want = math.max(ownerCap, own)
            if want ~= botCap then
                -- (Squadmates V2 step 3) in memory only (V2BodyLevelCap): the character's own limit stays in the
                -- database, so a released bot no longer keeps its owner's limit breaks
                if inMemory() then
                    V2BodyLevelCap(bot:getID(), want)
                else
                    bot:setLevelCap(want)
                end
            end
        end
    end)

    local changed = false
    pcall(function()
        local listed = {}
        for _, w in ipairs(e.ws) do
            listed[w] = true
        end

        for w = 1, wsMax() do
            if owner:hasLearnedWeaponskill(w) and not bot:hasLearnedWeaponskill(w) then
                bot:addLearnedWeaponskill(w)
                if not listed[w] then
                    e.ws[#e.ws + 1] = w
                    changed = true
                end
            end
        end
    end)

    local okSeen, seen = pcall(remember, bot, e)
    return changed or (okSeen and seen) or false
end

-----------------------------------
-- one recruit, one pass. True when the saved state changed.
-----------------------------------
-----------------------------------
-- (Squadmates V2 step 5b) how long things take: a call (always, one log line), and the pass (!recruit perf, a GM)
-----------------------------------
-- A call: "[recruits] Aldric called: logged in after 0 s, built after 2 s, in your party after 2 s" (design 9.1:
-- Classic is at once, the aim for New is under 3 seconds). Whole seconds: os.time.
R.calls = R.calls or {} -- the last calls, newest last: { name, login, built, joined } (seconds after the call)
R.callDone = function(name, r, t)
    if not r.calledAt then
        return
    end

    local function after(at)
        return at and string.format('%d s', at - r.calledAt) or '-'
    end

    print(string.format('[recruits] %s called: logged in after %s, built after %s, in your party after %d s',
        tostring(name), after(r.loginT), after(r.builtT), t - r.calledAt))
    table.insert(R.calls, { name = name, login = r.loginT and r.loginT - r.calledAt, built = r.builtT and r.builtT - r.calledAt,
        joined = t - r.calledAt })
    while #R.calls > 10 do
        table.remove(R.calls, 1)
    end

    r.calledAt, r.loginT, r.builtT = nil, nil, nil
end

-- The pass (!recruit perf on | off): CPU time of R.tick's work (os.clock), the bot list it reads, how many bodies,
-- and the perks' reads from the database, summed for a minute and written to the log once a minute.
R.PERF_EVERY = 60
R.perf = R.perf or { on = false }
R.perfStart = function(on)
    local M = member()
    R.perf = { on = on and true or false, since = os.time(), passes = 0, cpu = 0, worst = 0, list = 0, bodies = 0,
        reads0 = (M and M.reads) or 0 }
end

R.perfLine = function()
    local p, M = R.perf, member()
    local passes = math.max(1, p.passes or 0)
    local secs = math.max(1, os.time() - (p.since or os.time()))
    return string.format('%d passes in %d s: %.2f ms each on average (the bot list %.2f ms of it), the slowest %.2f ms; '
        .. '%.1f bodies a pass; %d reads of a GM\'s perk settings from the database (%.1f a minute)',
        p.passes or 0, secs, (p.cpu or 0) * 1000 / passes, (p.list or 0) * 1000 / passes, (p.worst or 0) * 1000,
        (p.bodies or 0) / passes, ((M and M.reads) or 0) - (p.reads0 or 0), (((M and M.reads) or 0) - (p.reads0 or 0)) * 60 / secs)
end

-----------------------------------
-- (Squadmates V2 step 5b, design 3.3 and 3.4) two perks laid over in the map server's memory, never written
-----------------------------------
-- "Level: never above yours". With the perk on, a body whose own level is above its owner's plays at its owner's level,
-- as Level Sync does (player:levelRestriction: memory only; a change of area or a log in builds it at its own level
-- again, and the next pass lays the limit over again). A level the game restricts itself (a battlefield's cap, Level
-- Sync: the effects LEVEL_RESTRICTION and LEVEL_SYNC) is the game's: never touched.
-- -> true when its level was changed
R.levelLimit = function(bot, owner, r)
    if type(bot.levelRestriction) ~= 'function' or type(bot.getJobLevel) ~= 'function' then
        return false
    end

    local effect = rawget(xi, 'effect')
    if type(effect) == 'table' and (bot:hasStatusEffect(effect.LEVEL_RESTRICTION) or bot:hasStatusEffect(effect.LEVEL_SYNC)) then
        r.lvlCap = nil -- (the game's limit: ours is gone with it, and is laid again once the game's is over)
        return false
    end

    local want = 0
    if perkOn(bot, 'levelLimit') then
        local own = tonumber(bot:getJobLevel(bot:getMainJob())) or 0
        local ownerLevel = tonumber(owner:getMainLvl()) or 0
        if ownerLevel > 0 and own > ownerLevel then
            want = ownerLevel
        end
    end

    local now = tonumber(bot:getMainLvl()) or 0
    if want > 0 and now == want and r.lvlCap == want then
        return false -- (laid already)
    end

    if want == 0 and r.lvlCap == nil then
        return false -- (nothing of ours to take off)
    end

    bot:levelRestriction(want)
    if want > 0 and r.lvlCap == nil then
        tell(owner, string.format('%s plays at your level (%d) while it is with you.', bot:getName(), want))
    end

    r.lvlCap = (want > 0) and want or nil
    return true
end

-- "Merits: yours replace its own" (3.4). With the perk on, the merits that count for the body are its owner's, read
-- from the owner while both are in one area (V2BodyMerits, v2_body.cpp; merit.cpp asks for them). Its own merits are
-- never changed: !recruit merit, the launcher's wishes and the record (squad_recruit_merits.lua) see and spend its own
-- as before. Off, dismissed, released or offline: its own again.
-- -> true when the merits that count for it changed
R.ownerMerits = function(id, bot, owner, r)
    if type(V2BodyMerits) ~= 'function' then
        return false
    end

    local want = (bot and owner and perkOn(bot, 'ownerMerits')) and owner:getID() or 0
    if want == 0 and r.meritsOf == nil then
        return false
    end

    local ok, changed = pcall(V2BodyMerits, id, want)
    r.meritsOf = (want ~= 0) and want or nil
    return ok and changed == true
end

local function step(id, e, list, t, cache)
    local row = list[id]
    if not row then
        return false -- (its character is not in this world: a restored database, a deleted bot)
    end

    local r = run[id] or {}
    run[id] = r
    -- (step 5b) its owner's merits count for it only while it is called and online: otherwise its own again
    if r.meritsOf ~= nil and (e.owner == 0 or e.off == 1 or e.out ~= 1 or not row.online) then
        R.ownerMerits(id, nil, nil, r)
    end
    local gilSeen = r.gil
    r.gil = nil -- (kept only while it is in its owner's party, below)
    local bot = row.online and GetPlayerByID(id) or nil
    -- (2026-12-11, Discord: players want squad mates that monsters ignore, as trusts were) "Monsters don't notice it":
    -- while it is called and online, the map server's aggro check passes it over (V2BodyUnseen, v2_body.cpp: kept by
    -- id, so a change of area keeps it); dismissed, released, offline or the perk off: noticed again
    local unseen = bot ~= nil and e.owner ~= 0 and e.out == 1 and e.off ~= 1 and perkOn(bot, 'unseen')
    if r.unseen ~= unseen and type(V2BodyUnseen) == 'function' then
        pcall(V2BodyUnseen, id, unseen)
        r.unseen = unseen
    end

    if not row.online then
        r.applied, r.onlineSince = nil, nil -- (the row is looked at again at its next log in)
    else
        r.filled = nil -- (2026-12-11: its squad bag goes into its bags again before its next log in)
    end

    -- (2026-12-11, recruits' bags) released or set aside: its things go back to its owner once it is offline and its
    -- owner is in the world (the C++ side refuses while it is online: "out")
    if e.give == 1 and e.off == 1 and e.owner ~= 0 and not row.online and (e.strip or 0) ~= 1 and t >= (r.giveAt or 0) then
        local owner = GetPlayerByID(e.owner)
        if owner then
            local done = giveBack(owner, id, e, r)
            r.giveAt = (not done) and (t + R.GIVE_EVERY) or nil
            if done then
                return true
            end
        end
    end

    -- (2026-12-11) a discharged mate's character that was away at its release: it logs in where it last was, its
    -- issued gear and borrowed weapon skills are taken back once its log in has settled, and it logs out again. (Never
    -- called after that, so without this they stayed on it.)
    if e.off == 1 and e.strip == 1 and e.owner ~= 0 then
        busy = true
        if not row.online then
            r.onlineSince = nil
            if t >= (r.loginAt or 0) then
                -- (2026-12-11) a log in that keeps failing: tried every R.LOGIN_EVERY, after R.STRIP_TRIES tries every
                -- R.STRIP_SLOW_S, and written to the log the first time and at each slow try only
                r.stripTries = (r.stripTries or 0) + 1
                r.loginAt = t + (r.stripTries >= R.STRIP_TRIES and R.STRIP_SLOW_S or R.LOGIN_EVERY)
                local ok, why = BotLogin(id)
                if not ok and (r.stripTries == 1 or r.stripTries >= R.STRIP_TRIES) then
                    print(string.format('[recruits] %s could not log in to give back its issued gear (try %d): %s',
                        tostring(e.name), r.stripTries, tostring(why)))
                end
            end

            return false
        end

        if not bot then
            return false
        end

        r.onlineSince = r.onlineSince or t
        if t - r.onlineSince < R.SETTLE_S or bot:isEngaged() then
            return false
        end

        unborrow(bot, e)
        if R.kit and R.kit.strip then
            local okK, whyK = pcall(R.kit.strip, bot)
            if not okK then
                print('[recruits] kit: ' .. tostring(whyK))
                return false -- (tried again at the next pass)
            end
        end

        e.strip, r.onlineSince, r.loginAt, r.stripTries = 0, nil, nil, nil
        seenJobs[id] = nil
        logout(id)
        return true
    end

    -- (2026-12-11, Squadmates V2) a recruit with no squad row gets one while its owner is in the world (a recruit from
    -- before rows, or an enlisted mate whose row was deleted); a recruited bot player whose row was deleted is free again
    if e.owner ~= 0 and e.off ~= 1 and (e.g or 0) ~= 1 then
        local rowGone = false
        if (e.rec or 0) == 1 and (e.mate or 0) ~= 0 and GetPlayerByID(e.owner) then
            local mate, read = mateRow(e.owner, e.mate, cache)
            rowGone = read and mate == nil
        end

        if (e.rec or 0) == 1 and (rowGone or (e.mate or 0) == 0) then
            local owner = GetPlayerByID(e.owner)
            if owner then
                tell(owner, string.format('%s has no card in your squad any more: it is a free bot player again.', e.name))
            end

            freeBot(id, e, bot)
            return true
        end

        if (e.mate or 0) == 0 and t >= (r.rowAt or 0) then
            local owner = GetPlayerByID(e.owner)
            if owner then
                local mateId, slot = giveRow(owner, id, e, bot, cache)
                if mateId then
                    tell(owner, string.format('%s has a card in your Squads menu now (slot %d).', e.name, slot))
                    return true
                end

                r.rowAt = t + 600
                if slot == 'full' and not r.rowTold then
                    r.rowTold = true
                    tell(owner, string.format('%s needs a place in your squad for its card: free one (%d at most).', e.name, maxSlots()))
                elseif slot ~= 'full' then
                    print(string.format('[recruits] no squad row for %s yet: %s', tostring(e.name), tostring(slot)))
                end
            end
        end
    end

    -- released while it was away: what it borrowed goes back the next time it is on, then it is forgotten
    if e.owner == 0 then
        if bot then
            unborrow(bot, e)
            load()[id] = nil
            run[id] = nil
            return true
        end

        return false
    end

    local owner = GetPlayerByID(e.owner)
    if not owner then
        if row.online then
            if not r.gone and bot and (e.mate or 0) ~= 0 then
                -- its owner has just left the world: what it gained goes into its row NOW. A visitor's going-home
                -- passport is made from the rows, and that can be within the minute.
                pcall(syncRecord, bot, nil, e, cache, 'leave')
            end

            r.gone = r.gone or t
            if t - r.gone >= R.OWNER_GONE_S and not (bot and bot:isEngaged()) then
                retire(id, e, bot, cache)
                r.gone = nil
            end
        end

        return false
    end

    r.gone = nil
    -- when its owner was last here, and under which name (a visitor's recruits: adopt and spare)
    if (e.on or '') == '' or (e.seen or 0) == 0 or t - e.seen >= 86400 or t < e.seen then
        e.seen, e.on, noted = t, plainName(owner:getName()), true
    end

    if bot then
        pcall(noteFall, bot, owner, e, r) -- (2026-12-11: a fall waits as a squad mate's)
    end

    -- dismissed: out of the party first, then off
    if e.out ~= 1 then
        if not row.online then
            r.leftAt = nil
            return false
        end

        if bot and bot:isEngaged() then
            return false
        end

        busy = true
        if bot and bot:getPartyLeader() ~= nil and not r.leftAt then
            r.leftAt = t
            pcall(syncRecord, bot, owner, e, cache, 'leave')
            BotLeaveParty(id) -- (a packet: the log out waits a pass for it)
        else
            retire(id, e, bot, cache)
            r.leftAt = nil
        end

        return false
    end

    -- called
    if not row.online then
        busy = true
        if t >= (r.loginAt or 0) and canArrive(owner) and not arenaClosed(owner) then
            r.loginAt = t + R.LOGIN_EVERY
            -- (2026-12-11, recruits' bags) world level 3: its squad bag into its own bags first (once per log in)
            if not r.filled then
                r.filled = true
                local okF, whyF = pcall(R.fillBag, owner, id, e)
                if not okF then
                    print('[recruits] bags: ' .. tostring(whyF))
                end
            end

            place(id, owner)
            local ok, why = BotLogin(id)
            if not ok then
                print(string.format('[recruits] %s could not log in: %s', tostring(e.name), tostring(why)))
            elseif r.calledAt then
                r.loginT = t
                lastTick = 0 -- (step 5b: the next pass is at the next second, not after a whole wait)
            end
        end

        return false
    end

    if not bot then
        busy = true -- (between two areas)
        return false
    end

    -- an enlisted mate: its row onto the character, once per log in (the build the first time)
    local changed = false
    if (e.mate or 0) ~= 0 and not r.applied and not bot:isEngaged() then
        r.onlineSince = r.onlineSince or t
        if t - r.onlineSince >= R.SETTLE_S then
            local ok, did = pcall(syncRecord, bot, owner, e, cache, 'apply')
            if not ok then
                print('[recruits] ' .. tostring(did))
            end

            r.applied = true
            r.builtT = r.calledAt and t or nil
            changed = (ok and did) and true or false
        else
            busy = true -- (a few seconds for its log in to finish)
        end
    end

    -- its merits: the owner's exp / limit points switch, wishes from the launcher and the app, its sheet for them
    -- (squad_recruit_merits.lua). An enlisted mate first gets its row.
    local together = inParty(bot, owner)
    if R.merits and R.merits.pass and ((e.mate or 0) == 0 or r.applied) then
        local okM, whyM = pcall(R.merits.pass, id, bot, owner, e, t, together)
        if not okM then
            print('[recruits] merits: ' .. tostring(whyM))
        end
    end

    if together then
        if (e.mate or 0) ~= 0 and e.built == 1 then
            chatOwners[e.owner] = true
        end

        r.tries = 0
        R.handOver(id, bot, owner, r, gilSeen)
        -- (step 5b) never above your level; your merits (both laid over in memory, design 3.3)
        local okL, whyL = pcall(R.levelLimit, bot, owner, r)
        if not okL then
            print('[recruits] level limit: ' .. tostring(whyL))
        end

        local okO, whyO = pcall(R.ownerMerits, id, bot, owner, r)
        if not okO then
            print('[recruits] merits: ' .. tostring(whyO))
        end

        -- (2026-12-11) world level 3: its owner pays for its job supplies (squad_recruit_kit.lua K.allowance); that gil
        -- is not its earnings, so it is not handed back at the next look
        if R.kit and R.kit.allowance then
            local okA, gave = pcall(R.kit.allowance, bot, owner)
            if okA and (tonumber(gave) or 0) > 0 then
                r.gil = tonumber(bot:getGil()) or r.gil
            end
        end

        -- (2026-12-12) its ammunition slot is empty: the next stack it carries goes on, in a fight too (K.reload)
        if R.kit and R.kit.reload then
            local okR, whyR = pcall(R.kit.reload, bot)
            if not okR then
                print('[recruits] reload: ' .. tostring(whyR))
            end
        end

        -- (2026-12-11) at its Home Point after a fall (still in the party): it waits there as a squad mate that fell
        if select(2, pcall(heldAfterFall, bot, owner, e, t)) == true then
            busy = true
        end

        -- (2026-12-12, the owner's DEV test) a new area: the look runs now, not up to a minute later (its free supplies,
        -- a Rare one only in a town: squad_recruit_kit.lua K.supplyIssue; a short stop in a town is enough)
        local zoneNow = tonumber(bot:getZoneID()) or 0
        if r.zoneSeen ~= zoneNow then
            r.zoneSeen = zoneNow
            r.syncAt = 0
        end

        if t >= (r.syncAt or 0) then
            r.syncAt = t + R.SYNC_EVERY
            local borrowed = R.sync(bot, owner, e)
            if perkOn(bot, 'maxSkills') then
                pcall(maxSkills, bot)
            end

            local okRec, rec = pcall(syncRecord, bot, owner, e, cache, 'sync')
            return changed or borrowed or (okRec and rec) or false
        end

        return changed
    end

    busy = true
    -- (2026-12-11) out of the party after a fall: not brought back while it must wait
    local okH, held = pcall(heldAfterFall, bot, owner, e, t)
    if okH and held then
        return changed
    end

    if bot:getZoneID() ~= owner:getZoneID() then
        if canArrive(owner) and t >= (r.moveAt or 0) and not arenaClosed(owner) then
            r.moveAt = t + R.MOVE_EVERY
            bring(bot, owner)
        end

        return changed
    end

    -- still in a party of its own (one it led before): that one goes first, the join waits a pass
    if bot:getPartyLeader() ~= nil then
        BotLeaveParty(id)
        return changed
    end

    -- its owner is in someone else's party (two players together, co-op): it joins that party, through its leader
    -- (bots.cpp BotJoinParty only adds to a party through the leader)
    local head = owner
    local okH, leader = pcall(function()
        return owner:getPartyLeader()
    end)

    if okH and leader ~= nil and type(leader) ~= 'boolean' and leader:getID() ~= owner:getID() then
        head = leader
    end

    if BotJoinParty(id, head:getID()) then
        r.tries = 0
        r.syncAt = t + R.SYNC_EVERY
        tell(owner, string.format('%s joined your party.', e.name))
        R.sync(bot, owner, e)
        R.callDone(e.name, r, t)
        return true
    end

    r.tries = (r.tries or 0) + 1
    if r.tries >= R.JOIN_TRIES then
        e.out = 0
        r.tries = 0
        tell(owner, string.format(
            '%s could not join your party (it is full) and went home. !recruit call %s tries again.',
            e.name, e.name))
        return true
    end

    return changed
end

-- once a second from bots_life.lua (L.tick); it does something every R.TICK_EVERY seconds
R.tick = function(t)
    t = t or os.time()
    local st = load()
    if next(st) == nil then
        return
    end

    -- Squad chat (2026-12-10): a squad mate's own tick polls the chat helper, a recruit has none. So it is polled here
    -- for every player who has a mate out as a recruit, at every call (squad.lua limits it to once a second).
    if next(chatOwners) ~= nil and type(xi.squad) == 'table' and type(xi.squad.chatTickRecruit) == 'function' then
        for ownerId in pairs(chatOwners) do
            local player = GetPlayerByID(ownerId)
            if player then
                pcall(xi.squad.chatTickRecruit, player)
            end
        end
    end

    if t - lastTick < (busy and R.TICK_BUSY or R.TICK_EVERY) or not ready() then
        return
    end

    lastTick = t
    busy = false
    chatOwners = {}
    local perf = R.perf.on and R.perf or nil
    local c0 = perf and os.clock() or 0
    local list, dirty, cache = BotList(), false, {}
    local c1 = perf and os.clock() or 0
    local ids = {}
    for id in pairs(st) do
        ids[#ids + 1] = id
    end

    for _, id in ipairs(ids) do
        local e = st[id]
        if e ~= nil then
            local ok, changed = pcall(step, id, e, list, t, cache)
            if not ok then
                print('[recruits] ' .. tostring(changed))
            elseif changed then
                dirty = true
            end
        end
    end

    if dirty or noted then
        noted = false
        save()
    end

    if perf then
        local took = os.clock() - c0
        perf.passes, perf.cpu, perf.list = perf.passes + 1, perf.cpu + took, perf.list + (c1 - c0)
        perf.worst, perf.bodies = math.max(perf.worst, took), perf.bodies + #ids
        if t - perf.since >= R.PERF_EVERY then
            print('[recruits] perf: ' .. R.perfLine())
            R.perfStart(true)
        end
    end
end

-----------------------------------
-- what the commands do
-----------------------------------
R.add = function(player, name)
    if isGuest(player) then
        -- (as !bots: only the owner of a world changes its bot players, late/coop.lua)
        tell(player, 'This world\'s bot players stay with this world: a visitor cannot recruit them.')
        return false
    end

    local key = string.lower(tostring(name or ''))
    local found = nil
    local ok, party = pcall(function()
        return player:getParty()
    end)

    for _, member in pairs((ok and type(party) == 'table') and party or {}) do
        if member:getID() ~= player:getID() and BotIsBot(member:getID()) and string.lower(member:getName()) == key then
            found = member
        end
    end

    if key == '' or not found then
        tell(player, 'Usage: !recruit add <Name>  (a bot player in your party; invite one with /tell <Name> join my party)')
        return false
    end

    local st, id, pid = load(), found:getID(), player:getID()
    local e = st[id]
    if e and e.owner == pid then
        tell(player, string.format('%s is your recruit already.', found:getName()))
        return false
    end

    if e and e.owner ~= 0 then
        tell(player, string.format('%s is the recruit of another adventurer.', found:getName()))
        return false
    end

    if #R.of(pid) >= R.MAX_OWNED then
        tell(player, string.format('You have %d recruits, which is the most one adventurer may have. Release one first.', R.MAX_OWNED))
        return false
    end

    -- (2026-12-11, Squadmates V2) it gets a card in your squad: a free place first (on a server that makes rows)
    local rows = type(SquadBodyCharacter) == 'function' and type(SaveSquadMate) == 'function'
    if rows then
        local slot, read = freeSlot(pid)
        if not slot then
            tell(player, read and string.format('Your squad is full (%d): free a place first, %s gets a card there.', maxSlots(), found:getName())
                or 'Your squad could not be read just now. Try again.')
            return false
        end
    end

    if e then
        unborrow(found, e) -- (released a moment ago by someone: what it borrowed there goes back first)
    end

    e = { owner = pid, at = os.time(), out = 1, name = found:getName(), mj = 0, ml = 0, sj = 0, sl = 0, ws = {},
        mate = 0, built = 0, off = 0, snap = '', rec = 0 }
    st[id] = e
    run[id] = { tries = 0, syncAt = os.time() + R.SYNC_EVERY }
    R.sync(found, player, e)
    local mateId, slot = nil, nil
    if rows then
        mateId, slot = giveRow(player, id, e, found)
        if not mateId then
            print(string.format('[recruits] no squad row for %s at !recruit add: %s', e.name, tostring(slot)))
        end
    end

    save()
    if mateId then
        tell(player, string.format('%s is your recruit now, with a card in your Squads menu (slot %d): Call and Dismiss there, or !recruit call | dismiss %s.',
            e.name, slot, e.name))
    else
        tell(player, string.format('%s is your recruit now: !recruit dismiss %s sends it home, !recruit call %s brings it back.',
            e.name, e.name, e.name))
    end

    return true
end

-- a recruited bot player: free again. An enlisted squad mate: a squad mate again, with the levels it gained in its
-- row; its character is kept (never called, left alone by the roster) and used again if the mate is enlisted again.
R.release = function(player, word)
    local id, e = findMine(player, word)
    if not id then
        tell(player, 'Usage: !recruit release <Name>  (one of your recruits: !recruit lists them)')
        return false
    end

    local row = ready() and BotList()[id] or nil
    local bot = row and row.online and GetPlayerByID(id) or nil
    -- (2026-12-11, Squadmates V2) a recruited bot player with a card: free again, and the card goes (its settings stay
    -- with its character). The owner, 2026-12-11: Release as today in step 1.
    if (e.rec or 0) == 1 and (e.mate or 0) ~= 0 then
        if bot then
            pcall(syncRecord, bot, player, e, nil, 'leave')
        end

        local done, why = dropRow(player, id, e)
        if not done then
            tell(player, why)
            return false
        end

        freeBot(id, e, bot)
        save()
        tell(player, string.format('%s is a free bot player again and its card is gone%s.', e.name,
            bot and inParty(bot, player) and ' (it stays in your party until it leaves)' or ''))
        return true
    end

    if (e.mate or 0) ~= 0 then
        if bot then
            pcall(syncRecord, bot, player, e, nil, 'leave')
            unborrow(bot, e)
            if bot:getPartyLeader() ~= nil and not bot:isEngaged() then
                run[id] = { leftAt = os.time() }
                BotLeaveParty(id)
            end
        end

        -- its settings go back to the mate and its issued gear is taken back (squad_recruit_kit.lua)
        if R.kit and R.kit.leave then
            local okK, whyK = pcall(R.kit.leave, id, bot, player, e)
            if not okK then
                print('[recruits] kit: ' .. tostring(whyK))
            end
        end

        e.off, e.out = 1, 0
        -- (2026-12-11) away now: its issued gear and borrowed weapon skills are taken back at a log in of its own (step)
        e.strip = (not bot and row ~= nil and e.built == 1) and 1 or 0
        -- (2026-12-11, recruits' bags) its things go back into the mate's squad bag (then the trove) once it is offline
        if e.bag == 1 then
            e.give, e.gto = 1, e.mate
            tell(player, string.format('%s gives its things back into its squad bag once it has logged out.', e.name))
        end

        save()
        if R.merits and R.merits.forget then
            pcall(R.merits.forget, id) -- (its sheet for the launcher and the app; the merits stay on its character)
        end

        busy, lastTick = true, 0
        tell(player, string.format('%s is a squad mate again, with the levels it has now.', e.name))
        return true
    end

    if bot then
        unborrow(bot, e)
        load()[id] = nil
    elseif row and #e.ws > 0 then
        e.owner, e.out = 0, 0 -- (what it borrowed goes back the next time it is on: step)
    else
        load()[id] = nil
    end

    run[id] = nil
    save()
    if R.merits and R.merits.forget then
        pcall(R.merits.forget, id)
    end

    tell(player, string.format('%s is a free bot player again%s.', e.name, bot and inParty(bot, player) and ' (it stays in your party until it leaves)' or ''))
    return true
end

local function each(player, word, what)
    if string.lower(tostring(word or '')) == 'all' then
        local st, n = load(), 0
        for _, id in ipairs(R.of(player:getID())) do
            if what(id, st[id]) then
                n = n + 1
            end
        end

        return n
    end

    local id, e = findMine(player, word)
    if not id then
        return nil
    end

    return what(id, e) and 1 or 0
end

R.call = function(player, word)
    if not canArrive(player) then
        tell(player, 'A recruit cannot be called inside a Mog House.')
        return false
    end

    local shut = arenaClosed(player)
    if shut then
        tell(player, string.format('Nobody can come to you now: %s.', shut))
        return false
    end

    local list = BotList()
    local n = each(player, word, function(id, e)
        local row = list[id]
        if not row then
            tell(player, string.format('%s is not in this world any more: !recruit release %s forgets it.', e.name, e.name))
            return false
        end

        local bot = row.online and GetPlayerByID(id) or nil
        -- (2026-12-11, Discord bug report) a fallen mate that may be called now rises first (R.riseOnCall)
        local rose = bot ~= nil and R.riseOnCall(bot, player, e)
        if bot and inParty(bot, player) and not rose then
            e.out = 1
            tell(player, string.format('%s is with you already.', e.name))
            return false
        end

        -- (2026-12-11) a mate that fell waits, as a Trust mate does
        local wait = fallWait(player, e)
        if wait then
            tell(player, wait)
            return false
        end

        e.out = 1
        run[id] = { tries = 0, applied = run[id] and run[id].applied or nil,
            meritsOf = run[id] and run[id].meritsOf or nil, lvlCap = run[id] and run[id].lvlCap or nil,
            calledAt = os.time() } -- (step 5b: its call is timed, R.callTimes)
        tell(player, string.format('%s is on the way.', e.name))
        return true
    end)

    if n == nil then
        tell(player, 'Usage: !recruit call <Name|all>  (one of your recruits: !recruit lists them)')
        return false
    end

    save()
    busy, lastTick = true, 0 -- (the next pass is now)
    return n > 0
end

R.dismiss = function(player, word)
    local list = BotList()
    local n = each(player, word, function(id, e)
        local row = list[id]
        local wasOut = e.out == 1 or (row and row.online)
        e.out = 0
        run[id] = run[id] or {}
        local bot = row and row.online and GetPlayerByID(id) or nil
        if bot and bot:getPartyLeader() ~= nil and not bot:isEngaged() then
            run[id].leftAt = os.time()
            pcall(syncRecord, bot, player, e, nil, 'leave')
            BotLeaveParty(id)
        end

        if wasOut then
            tell(player, string.format('%s goes home.', e.name))
        end

        return wasOut and true or false
    end)

    if n == nil then
        tell(player, 'Usage: !recruit dismiss <Name|all>  (one of your recruits: !recruit lists them)')
        return false
    end

    save()
    busy, lastTick = true, 0
    return n > 0
end

-----------------------------------
-- enlisting a squad mate
-----------------------------------
local function isGM(player)
    local ok, level = pcall(function()
        return player:getGMLevel()
    end)

    return ok and (tonumber(level) or 0) > 0
end

-- The conversion (plan: "the big conversion"): a world switch. While it is on, every squad mate is a recruit: a mate
-- that is not enlisted yet is enlisted the first time it is called, and comes as a character from then on. Nothing is
-- moved or deleted (the squad rows stay the record), so switching it off and releasing the recruits is the way back.
R.convertedOn = function()
    return type(GetServerVariable) == 'function' and GetServerVariable(R.CONVERT_VAR) == 1
end

R.enlistmentOn = function()
    return type(GetServerVariable) == 'function' and (GetServerVariable(R.ENLIST_VAR) == 1 or GetServerVariable(R.CONVERT_VAR) == 1)
end

-----------------------------------
-- (2026-12-11, Squadmates V2 piece 3) the body switch, per player: Classic or New.
--   Classic: every squad mate comes as a Trust from its squad row, recruits too (their characters sleep).
--   New (test): every squad mate comes as a character: an enlisted or recruited one as its own, and one that is not
--   enlisted yet is enlisted the first time it is called (as the world's conversion did).
-- The player's own choice is SQUAD_BODYMODE (1 Classic, 2 New; not a mate variable: no number at the end). Never chosen:
-- New when the world's conversion is on or the player has recruits, else Classic. (Never chosen, its squad comes as
-- before the switch: recruits as characters, the others as Trusts unless the world's conversion is on.)
-- It changes only while none of the player's squad mates is out, as a Trust or as a character.
-----------------------------------
R.BODY_VAR = 'SQUAD_BODYMODE'

-- (the player's choice: 0 never chosen; read safely, a stand-in entity may lack char vars)
local function bodyVar(player)
    local ok, v = pcall(function() return player:getCharVar(R.BODY_VAR) end)
    return ok and tonumber(v) or 0
end

local function hasRecruits(pid)
    for _, e in pairs(load()) do
        if e.owner == pid and pid ~= 0 and e.off ~= 1 then
            return true
        end
    end

    return false
end

-- -> 'classic' | 'new', true when the player chose it
R.bodyMode = function(player)
    local v = bodyVar(player)
    if v == 1 then
        return 'classic', true
    elseif v == 2 then
        return 'new', true
    end

    return (R.convertedOn() or hasRecruits(player:getID())) and 'new' or 'classic', false
end

R.newBodies = function(player)
    return (R.bodyMode(player)) == 'new'
end

-- the names of the player's squad mates that are out now (Trusts of the squad, recruits that are out)
local function anyoneOut(player)
    local names = {}
    local okP, party = pcall(player.getPartyWithTrusts, player)
    for _, member in pairs((okP and party) or {}) do
        local okT, isTrust = pcall(function()
            return member:getObjType() == xi.objType.TRUST and member:getLocalVar('SQUAD_ID') ~= 0
        end)
        if okT and isTrust then
            names[#names + 1] = member:getName()
        end
    end

    local st = load()
    for _, id in ipairs(R.of(player:getID())) do
        local e = st[id]
        if e and e.out == 1 then
            names[#names + 1] = e.name
        end
    end

    return names
end

R.setBodyMode = function(player, want)
    want = string.lower(tostring(want or ''))
    local mode, chosen = R.bodyMode(player)
    if want ~= 'classic' and want ~= 'new' then
        tell(player, string.format('Your squad comes as %s%s. !recruit body classic: every squad mate as a Trust (recruits too). !recruit body new: every squad mate as a character (a test).',
            mode == 'new' and 'characters (New)' or 'Trusts (Classic)', chosen and '' or ' (not chosen yet: this world\'s default)'))
        return false
    end

    if want == mode and chosen then
        tell(player, string.format('Your squad comes as %s already.', want == 'new' and 'characters (New)' or 'Trusts (Classic)'))
        return true
    end

    local out = anyoneOut(player)
    if #out > 0 then
        tell(player, string.format('Dismiss your squad first (%s %s out): the switch changes how they come, not who is with you now.',
            table.concat(out, ', '), #out == 1 and 'is' or 'are'))
        return false
    end

    player:setCharVar(R.BODY_VAR, want == 'new' and 2 or 1)
    tell(player, want == 'new'
        and 'Your squad comes as characters now (New, a test): a squad mate that is not a recruit yet becomes one the first time you call it. !recruit body classic goes back.'
        or 'Your squad comes as Trusts now (Classic), your recruits too: their characters stay home. !recruit body new goes back.')
    return true
end


-- the squad's Call for a mate (squad.lua callMate): true when the mate is enlisted, and its recruit was called instead
R.callMate = function(player, mate)
    if type(mate) ~= 'table' or not ready() then
        return false
    end

    local id, e = linked(player:getID(), mate, false)
    -- (2026-12-11, Squadmates V2) Classic: the Trust from the row, recruits too. Only a recruit that is out as its
    -- character now (recruited a moment ago, or out before the switch) is not called twice.
    if not R.newBodies(player) then
        if id and e and e.out == 1 then
            tell(player, string.format('%s is out as its character already.', tostring(e.name)))
            return true
        end

        return false
    end

    -- (a player who never chose: its recruits come as characters, the others as Trusts, as before the switch)
    if not id and (bodyVar(player) == 2 or R.convertedOn()) and not onVenture(player, mate) then
        -- the conversion: a mate that is not a recruit yet becomes one now. When that is refused (it says why: a full
        -- list, no name left, a Mog House), it still comes as the squad mate it is.
        if R.enlist(player, tostring(mate.slot)) then
            id, e = linked(player:getID(), mate, false)
        end
    end

    if not id then
        return false
    end

    if onVenture(player, mate) then
        tell(player, string.format('%s is away on a venture.', tostring(mate.name)))
        return true
    end

    -- (2026-12-11) a mate that fell waits, as a Trust mate does (squad.lua callMate asks xi.squad.fallenWait only after
    -- this module had its say)
    local wait = e and fallWait(player, e) or nil
    if wait then
        local bot = GetPlayerByID(id)
        if not (bot and inParty(bot, player)) then
            tell(player, wait)
            return true
        end
    end

    R.call(player, tostring(id))
    return true
end

-- the squad's Dismiss for a mate (squad.lua): true when the mate is enlisted, and its recruit was dismissed instead
R.dismissMate = function(player, mate)
    if type(mate) ~= 'table' or not ready() then
        return false
    end

    local id, e = linked(player:getID(), mate, false)
    if not id then
        return false
    end

    -- (2026-12-11, Squadmates V2) Classic: its Trust is dismissed, unless its character is the one out
    if not R.newBodies(player) and not (e and e.out == 1) then
        return false
    end

    R.dismiss(player, tostring(id))
    return true
end

-- the squad's "dismiss all": every enlisted mate of this player that is out goes too. -> how many
R.dismissAllMates = function(player)
    if not ready() then
        return 0
    end

    local st, n = load(), 0
    for _, id in ipairs(R.of(player:getID())) do
        local e = st[id]
        if e and (e.mate or 0) ~= 0 and e.out == 1 then
            R.dismiss(player, tostring(id))
            n = n + 1
        end
    end

    return n
end

-- For squad chat (squad.lua) and the bots' chat (bots_chat.lua): the squad mates of this player that are with it as
-- recruits now. A mate keeps its personality and its place in the squad's conversation when it is a character.
-- -> their names as the squad knows them, { [the name of the character] = true }
R.matesOut = function(player)
    local names, chars = {}, {}
    if not ready() then
        return names, chars
    end

    local st, list = load(), BotList()
    for _, id in ipairs(R.of(player:getID())) do
        local e = st[id]
        if e and (e.mate or 0) ~= 0 and e.out == 1 and e.built == 1 and list[id] and list[id].online then
            local bot = GetPlayerByID(id)
            if bot and inParty(bot, player) then
                names[#names + 1] = (e.mn or '') ~= '' and e.mn or e.name
                chars[tostring(bot:getName())] = true
            end
        end
    end

    return names, chars
end

-- (2026-12-11, squad chat emotes) the squad's name for a recruit's character (as matesOut names it), or nil
R.mateNameOf = function(botId)
    if not ready() then
        return nil
    end

    local e = load()[botId]
    if e and (e.mate or 0) ~= 0 and e.out == 1 then
        return (e.mn or '') ~= '' and e.mn or e.name
    end

    return nil
end

-- (2026-12-13) its card was changed by a preset (squad_presets.lua): the look at its jobs runs now, not up to a minute later
R.lookNow = function(player, mate)
    local id = linked(player:getID(), mate, false)
    if id then
        run[id] = run[id] or {}
        run[id].syncAt = 0
        busy, lastTick = true, 0
    end
end

-- is this mate out as a recruit (called, on its way or with its owner)? For the Squads menu's mate list.
R.mateOut = function(player, mate)
    if type(mate) ~= 'table' then
        return false
    end

    local id, e = linked(player:getID(), mate, false)
    return id ~= nil and e ~= nil and e.out == 1
end

-- what the conversion would do with each of this player's squad mates: lines for the player
R.conversionCheck = function(player)
    local squad = type(GetSquad) == 'function' and squadOf(player:getID()) or nil
    if not squad then
        tell(player, 'Your squad could not be read.')
        return 0
    end

    local list = ready() and BotList() or {}
    local taken = {}
    for id, row in pairs(list) do
        local e = load()[id]
        if not (e and not row.online and spare(e, os.time())) then
            taken[string.lower(tostring(row.name or ''))] = true -- (a spare character's name is free: nameChoices)
        end
    end

    local mine, n, would = #R.of(player:getID()), 0, 0
    for _, mate in pairs(squad) do
        if type(mate) == 'table' and mate.id then
            n = n + 1
            local name = tostring(mate.name)
            local text
            if linked(player:getID(), mate, false) then
                text = 'is a recruit already'
            elseif mine + would >= R.MAX_OWNED then
                text = string.format('would stay a squad mate: you would have more than %d recruits', R.MAX_OWNED)
            else
                would = would + 1
                local notes = {}
                if not string.match(name, '^%a%a%a+$') or #name > 15 then
                    notes[#notes + 1] = 'its name is not one a character can have: it could not be enlisted'
                elseif taken[string.lower(name)] then
                    notes[#notes + 1] = 'a bot player has its name: it would get a letter added (' .. name .. 'a ...)'
                end

                if (tonumber(mate.race) or 0) == 0 then
                    notes[#notes + 1] = 'it has a story character\'s look: as a recruit it is a Hume'
                end

                if onVenture(player, mate) then
                    notes[#notes + 1] = 'it is on a venture: enlisted when it is back and called'
                end

                text = 'becomes a recruit when you call it' .. (#notes > 0 and (' (' .. table.concat(notes, '; ') .. ')') or '')
            end

            tell(player, string.format('%s: %s.', name, text))
        end
    end

    tell(player, string.format('%d squad mate%s. The conversion is %s in this world.', n, n == 1 and '' or 's', R.convertedOn() and 'ON' or 'off'))
    return n
end

-- The names to try for its character: its own, then with "a", "o" ... (15 letters: the last one replaced). A name a
-- bot player has is never tried. (2026-12-11, Squadmates V2 piece 5: BotCreate never removes an offline bot any more,
-- so a spare character of ours keeps its name too; before, its name was tried and BotCreate removed it.)
-- -> the names, {} (no spare character is replaced)
local function nameChoices(name, list, st, now)
    local taken, free = {}, {}
    for _, row in pairs(list) do
        taken[string.lower(tostring(row.name or ''))] = true
    end

    for key in pairs(taken) do
        free[key] = nil -- (two characters cannot have one name; should they, the name is taken)
    end

    local out, seen = {}, {}
    local function try(candidate)
        local key = string.lower(candidate)
        if not seen[key] and not taken[key] then
            out[#out + 1] = candidate
        end

        seen[key] = true
    end

    try(name)
    for _, letter in ipairs(R.NAME_LETTERS) do
        try(#name >= 15 and (name:sub(1, 14) .. letter) or (name .. letter))
    end

    return out, free
end

R.enlist = function(player, word)
    -- (2026-12-11, Squadmates V2) a player who chose New enlists its squad mates by calling them
    if not (R.enlistmentOn() or isGM(player) or bodyVar(player) == 2) then
        tell(player, 'Enlisting squad mates is switched off in this world (a trial: !recruit enlistment on, GM).')
        return false
    end

    if type(GetSquad) ~= 'function' or type(BotCreate) ~= 'function' or type(SetSquadJob) ~= 'function' then
        tell(player, 'This server cannot enlist squad mates (the squad or the bot module is not built).')
        return false
    end

    local pid = player:getID()
    local squad = squadOf(pid)
    local key, mate = string.lower(tostring(word or '')), nil
    for _, one in pairs(squad or {}) do
        if type(one) == 'table' and (tostring(one.slot) == key or string.lower(tostring(one.name)) == key) then
            mate = mate or one
        end
    end

    if key == '' or not mate then
        tell(player, 'Usage: !recruit enlist <slot|Name>  (one of your squad mates: !squad lists them)')
        return false
    end

    if linked(pid, mate, false) then
        tell(player, string.format('%s is enlisted already.', mate.name))
        return false
    end

    if not canArrive(player) then
        tell(player, 'A squad mate cannot be enlisted inside a Mog House.')
        return false
    end

    -- not while it is out as a squad mate, and not while it is away on a venture
    local okP, party = pcall(function()
        return player:getPartyWithTrusts()
    end)

    for _, member in pairs((okP and type(party) == 'table') and party or {}) do
        local okV, squadId = pcall(function()
            return member:getLocalVar('SQUAD_ID')
        end)

        if okV and squadId == mate.id and member:getID() ~= pid then
            tell(player, string.format('Dismiss %s first (!squad dismiss), then enlist it.', mate.name))
            return false
        end
    end

    if type(xi.squad) == 'table' and type(xi.squad.ventures) == 'table' and type(xi.squad.ventures.away) == 'function' then
        local okA, away = pcall(xi.squad.ventures.away, player, mate)
        if okA and away then
            tell(player, tostring(away))
            return false
        end
    end

    if #R.of(pid) >= R.MAX_OWNED then
        tell(player, string.format('You have %d recruits, which is the most one adventurer may have. Release one first.', R.MAX_OWNED))
        return false
    end

    local st, now, guest = load(), os.time(), isGuest(player)
    local ownerName, mateName = plainName(player:getName()), plainName(mate.name)
    -- enlisted before: its kept character serves again (and is built again from the row as it is now)
    local keptId, kept = linked(pid, mate, true)
    if not keptId and guest then
        -- A visitor: this visit gave it and its squad new numbers. The character made for this mate on an earlier
        -- visit is found by the two names and serves again (the newest, should there be several). Never one whose
        -- owner is in the world now, and never one that is online.
        local list = BotList()
        for oldId, old in pairs(st) do
            if old.g == 1 and old.owner ~= 0 and old.on == ownerName and old.mn == mateName and list[oldId] and
                not list[oldId].online and (old.owner == pid or GetPlayerByID(old.owner) == nil) and
                (keptId == nil or (old.at or 0) > (kept.at or 0)) then
                keptId, kept = oldId, old
            end
        end

        if keptId then
            kept.owner, kept.mate = pid, mate.id
        end
    end

    if keptId and BotList()[keptId] then
        kept.off, kept.out, kept.built, kept.at, kept.snap = 0, 1, 0, now, snapshot(mate)
        kept.strip = 0 -- (2026-12-11: serving again; its kit puts right what it carries, squad_recruit_kit.lua K.outfit)
        kept.give = 0  -- (2026-12-11, recruits' bags: what it still carries of its owner's serves it again)
        kept.g, kept.seen, kept.on, kept.mn, kept.lk = guest and 1 or 0, now, ownerName, mateName, lookOf(mate)
        run[keptId] = { tries = 0 }
        save()
        busy, lastTick = true, 0
        tell(player, string.format('%s is enlisted again and on the way.', kept.name))
        return true
    elseif keptId then
        st[keptId] = nil -- (its kept character is gone from this world)
    end

    local zone, x, y, z = spotBy(player)
    local race = (tonumber(mate.race) or 0) > 0 and mate.race or 1 -- (race 0 is drawn as race 1 for a squad mate too)
    local id, name, why = 0, nil, 'every name was taken'
    local names, free = nameChoices(tostring(mate.name), BotList(), st, now)
    for _, candidate in ipairs(names) do
        local newId, message = BotCreate(candidate, race, tonumber(mate.face) or 0, tonumber(mate.mjob) or 1,
            tonumber(mate.nation) or 0, zone, x, y, z)
        if (tonumber(newId) or 0) ~= 0 then
            id, name = newId, candidate
            -- (a spare character had this name: BotCreate removed it, and its entry goes with it)
            local gone = free[string.lower(candidate)]
            if gone and gone ~= newId then
                st[gone], run[gone] = nil, nil
            end

            break
        end

        why = tostring(message)
        if why ~= 'that name is taken' then
            break
        end
    end

    if id == 0 then
        tell(player, string.format('%s could not be enlisted: %s.', mate.name, why))
        return false
    end

    st[id] = { owner = pid, at = os.time(), out = 1, name = name, mj = tonumber(mate.mjob) or 0,
        ml = (rowLevel(mate, mate.mjob)), sj = tonumber(mate.sjob) or 0, sl = 0, ws = {},
        mate = mate.id, built = 0, off = 0, snap = snapshot(mate),
        g = guest and 1 or 0, seen = now, on = ownerName, mn = mateName, lk = lookOf(mate) }
    run[id] = { tries = 0 }
    save()
    busy, lastTick = true, 0
    tell(player, string.format('%s is enlisted%s and on the way. !recruit release %s makes it a squad mate again.',
        mate.name, name ~= mate.name and string.format(' (as %s: the name %s is taken)', name, mate.name) or '', name))
    return true
end

-- 0 away, 1 with you, 2 on its way, 3 not in this world any more
local function status(player, id, e, list)
    local row = list[id]
    if not row then
        return 3
    end

    local bot = row.online and GetPlayerByID(id) or nil
    if bot then
        pcall(remember, bot, e)
        if inParty(bot, player) then
            return 1
        end
    end

    return e.out == 1 and 2 or 0
end

R.STATUS_WORDS = { [0] = 'away', [1] = 'with you', [2] = 'on its way', [3] = 'not in this world any more' }

R.list = function(player)
    local st, list = load(), ready() and BotList() or {}
    local ids = R.of(player:getID())
    if #ids == 0 then
        tell(player, 'You have no recruits. A bot player in your party becomes one with !recruit add <Name>.')
        return
    end

    for _, id in ipairs(ids) do
        local e = st[id]
        local s = status(player, id, e, list)
        tell(player, string.format('%s %s%d%s: %s%s', e.name, jobName(e.mj), e.ml,
            e.sj ~= 0 and string.format('/%s%d', jobName(e.sj), e.sl) or '', R.STATUS_WORDS[s],
            (e.mate or 0) ~= 0 and ' (an enlisted squad mate)' or ''))
    end

    tell(player, string.format('%d of %d. !recruit call | dismiss | release <Name>', #ids, R.MAX_OWNED))
end

-- the Squads menu's lines: squadpanel:rec|<id>|<name>|<JOB>|<level>|<SUB or ->|<sub level>|<status 0-3>, then
-- squadpanel:recend|<how many>|<the most allowed>
-- (2026-12-11, Squadmates V2; servermenu 1.71, cap3 recrow) and for a recruit with a squad card:
-- squadpanel:recslot|<id>|<slot>|<r: a recruited bot player | e: an enlisted squad mate> (an older menu ignores it)
R.panel = function(player)
    local st, list = load(), ready() and BotList() or {}
    local ids = R.of(player:getID())
    local slots = {}
    for _, mate in pairs(squadOf(player:getID()) or {}) do
        if type(mate) == 'table' and mate.id then
            slots[mate.id] = mate.slot
        end
    end

    for _, id in ipairs(ids) do
        local e = st[id]
        local s = status(player, id, e, list)
        player:printToPlayer(string.format('squadpanel:rec|%d|%s|%s|%d|%s|%d|%d', id, e.name, jobName(e.mj), e.ml,
            e.sj ~= 0 and jobName(e.sj) or '-', e.sl, s))
        local slot = (e.mate or 0) ~= 0 and slots[e.mate] or nil
        if slot then
            player:printToPlayer(string.format('squadpanel:recslot|%d|%d|%s', id, slot, (e.rec or 0) == 1 and 'r' or 'e'))
        end
    end

    -- (Squadmates V2 step 5) the world's perks: squadpanel:recperks|<comforts | normal | mixed>|<the perks that are on,
    -- comma separated, or ->  (sent before recend; an older menu ignores it)
    local perks = R.perksLine()
    player:printToPlayer(string.format('squadpanel:recperks|%s|%s', perks.preset, perks.on))
    player:printToPlayer(string.format('squadpanel:recend|%d|%d', #ids, R.MAX_OWNED))
end

-- the world's perks for the menu and !recruit perks: { preset = 'comforts' | 'normal' | 'mixed', on = 'a,b' | '-',
-- list = { { name, on, own } } in the order of the design's table }
R.PERK_ORDER = { 'supplies', 'sharedGear', 'spells', 'maxSkills', 'keepLevel', 'callBack', 'fastRest', 'noShare',
    'ownerMerits', 'ownerProgress', 'jobAnywhere', 'levelLimit', 'unseen' }
R.perksLine = function()
    local M = member()
    local base = (type(M) == 'table' and type(M.preset) == 'function') and M.preset() or 'comforts'
    local on, list, mixed = {}, {}, false
    for _, name in ipairs(R.PERK_ORDER) do
        local yes = perkWorld(name)
        local own = (type(M) == 'table' and type(M.override) == 'function') and M.override(name) or nil
        mixed = mixed or own ~= nil
        list[#list + 1] = { name = name, on = yes, own = own }
        if yes then
            on[#on + 1] = name
        end
    end

    return { preset = mixed and 'mixed' or base, base = base, on = #on > 0 and table.concat(on, ',') or '-', list = list }
end

-- (GM) one perk apart from the preset: 'on' | 'off' | 'preset'
R.setPerk = function(name, want)
    local M = member()
    if type(M) ~= 'table' or not M.PERKS or not M.PERKS[name] or type(SetServerVariable) ~= 'function' then
        return false
    end

    SetServerVariable(M.PERK_VAR .. name, (want == 'on' and 1) or (want == 'off' and 2) or 0)
    if type(M.forget) == 'function' then
        M.forget() -- (step 5b: the kept answers go, so the change counts at once)
    end

    return true
end

-----------------------------------
-- a recruit does not live a bot's own life: no head start, no "what it did while you were away" (bots_growth.lua)
-----------------------------------
R.wrapGrowth = function()
    local ok, G = pcall(require, 'modules/custom/lua/bots_growth')
    if not ok or type(G) ~= 'table' or G.recruitsWrapped then
        return
    end

    G.recruitsWrapped = true
    for _, name in ipairs({ 'headStart', 'catchUp', 'seen' }) do
        local before = G[name]
        if type(before) == 'function' then
            G[name] = function(bot, ...)
                local okId, id = pcall(function()
                    return bot:getID()
                end)

                if okId and xi.recruits.isRecruit(id) then
                    return
                end

                return before(bot, ...)
            end
        end
    end
end

pcall(R.wrapGrowth)

-----------------------------------
-- !recruit
-----------------------------------
R.command = function(player, action, a1, a2, a3, a4)
    -- co-op: a visitor cannot use the host's bot commands (modules/custom/late/coop.lua); recruits travel in a later stage
    if xi.coop and xi.coop.blockGuest and xi.coop.blockGuest(player, 'bots', action) then
        return
    end

    if not ready() then
        tell(player, 'Bot players are not available on this server (the bot module is not built).')
        return
    end

    action = string.lower(tostring(action or ''))
    if action == 'merits' or action == 'merit' then
        if R.merits and R.merits.command then
            R.merits.command(player, action, { a1, a2, a3, a4 })
        else
            tell(player, 'Merits for recruits are not loaded in this world.')
        end

        return
    end

    local panel = action == 'panel' or string.lower(tostring(a1 or '')) == 'panel' or string.lower(tostring(a2 or '')) == 'panel'
    if action == 'add' then
        R.add(player, a1)
    elseif action == 'call' then
        R.call(player, a1)
    elseif action == 'dismiss' then
        R.dismiss(player, a1)
    elseif action == 'release' or action == 'discharge' then
        R.release(player, a1)
    elseif action == 'enlist' then
        R.enlist(player, a1)
    elseif action == 'body' then
        R.setBodyMode(player, a1)
    elseif action == 'enlistment' then
        local want = string.lower(tostring(a1 or ''))
        if (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can switch enlisting on or off.')
        elseif (want == 'on' or want == 'off') and type(SetServerVariable) == 'function' then
            SetServerVariable(R.ENLIST_VAR, want == 'on' and 1 or 0)
            tell(player, 'Enlisting squad mates is ' .. (want == 'on' and 'ON' or 'off') .. ' in this world.')
        else
            tell(player, 'Enlisting squad mates is ' .. (R.enlistmentOn() and 'ON' or 'off') .. ' in this world (!recruit enlistment on | off, GM).')
        end
    elseif action == 'perks' or action == 'perk' then
        -- (Squadmates V2 step 5) the world's perks (design 3.3): the preset from the launcher, and a GM's own setting
        local names = {}
        for _, name in ipairs(R.PERK_ORDER) do
            names[string.lower(name)] = name
        end

        local name = names[string.lower(tostring(a1 or ''))]
        local want = string.lower(tostring(a2 or ''))
        if name and (want == 'on' or want == 'off' or want == 'preset') then
            if not isGM(player) then
                tell(player, 'Only a GM can set a perk apart from the world\'s preset (the launcher chooses the preset).')
            elseif R.setPerk(name, want) then
                tell(player, string.format('The perk %s is %s in this world.', name,
                    want == 'preset' and ('back to the preset: ' .. (perkWorld(name) and 'ON' or 'off')) or (want == 'on' and 'ON' or 'off')))
            end
        else
            local p = R.perksLine()
            local titles = { comforts = 'Squadmate comforts', normal = 'Normal rules', mixed = 'set by a GM' }
            tell(player, string.format('Perks in this world: %s (preset from the launcher: %s).', titles[p.preset], titles[p.base]))
            local parts = {}
            for _, row in ipairs(p.list) do
                parts[#parts + 1] = string.format('%s %s%s', row.name, row.on and 'ON' or 'off', row.own and '*' or '')
            end

            tell(player, table.concat(parts, ', ') .. '. (* set by a GM: !recruit perk <name> on | off | preset)')
        end
    elseif action == 'perf' then
        -- (step 5b) how long things take: the last calls, and the recruits' pass measured for a minute (GM)
        local want = string.lower(tostring(a1 or ''))
        if (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can measure the recruits\' pass.')
        elseif want == 'on' or want == 'off' then
            R.perfStart(want == 'on')
            tell(player, want == 'on' and 'Measuring the recruits\' pass: a line in the map server\'s log every minute ([recruits] perf), and !recruit perf.'
                or 'The recruits\' pass is not measured any more.')
        else
            if #R.calls == 0 then
                tell(player, 'No call timed since the server started (!recruit call <Name>).')
            end

            for _, c in ipairs(R.calls) do
                tell(player, string.format('%s: logged in after %s, built after %s, in your party after %d s.', c.name,
                    c.login and (c.login .. ' s') or '-', c.built and (c.built .. ' s') or '-', c.joined))
            end

            tell(player, R.perf.on and ('The pass: ' .. R.perfLine() .. '.') or 'The pass is not measured (!recruit perf on, GM).')
        end
    elseif action == 'maxskills' then
        -- (step 5) the "Skills" perk, as !recruit perk maxSkills on | off
        local want = string.lower(tostring(a1 or ''))
        if (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can switch max skills for recruits on or off.')
        elseif (want == 'on' or want == 'off') and R.setPerk('maxSkills', want) then
            tell(player, want == 'on' and 'Max skills for recruits is ON in this world: their skills are raised to their caps within a minute.'
                or 'Max skills for recruits is off in this world: they skill up as players do (what they have, they keep).')
        else
            tell(player, 'Max skills for recruits is ' .. (R.maxSkillsOn() and 'ON' or 'off') .. ' in this world (the perk maxSkills: !recruit perks).')
        end
    elseif action == 'allowance' then
        -- (2026-12-11, the owner: D3) off by default: at level 3 a recruit uses what you put in its bags
        local want = string.lower(tostring(a1 or ''))
        if (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can switch the supplies allowance for recruits on or off.')
        elseif (want == 'on' or want == 'off') and type(SetServerVariable) == 'function' then
            SetServerVariable(R.ALLOW_VAR, want == 'on' and 1 or 0)
            tell(player, want == 'on' and 'Supplies allowance is ON in this world: at gear level 3 a recruit short of gil for its ammunition or tools gets it from its owner.'
                or 'Supplies allowance is off in this world: at gear level 3 a recruit uses the supplies in its bags.')
        else
            tell(player, 'Supplies allowance for recruits is ' .. (R.allowanceOn() and 'ON' or 'off') .. ' in this world (!recruit allowance on | off, GM).')
        end
    elseif action == 'conversion' then
        local want = string.lower(tostring(a1 or ''))
        if want == 'check' then
            R.conversionCheck(player)
        elseif want == 'undo' then
            -- every enlisted mate of this player is a squad mate again (the world's switch is a GM's)
            local st, names = load(), {}
            for _, id in ipairs(R.of(player:getID())) do
                if st[id] and (st[id].mate or 0) ~= 0 then
                    names[#names + 1] = st[id].name
                end
            end

            for _, name in ipairs(names) do
                R.release(player, name)
            end

            tell(player, #names == 0 and 'None of your squad mates is a recruit.'
                or (R.convertedOn() and 'The conversion is still ON in this world: a squad mate becomes a recruit again when it is called (!recruit conversion off, GM).'
                    or string.format('%d squad mate%s back as squad mates.', #names, #names == 1 and '' or 's')))
        elseif (want == 'on' or want == 'off') and not isGM(player) then
            tell(player, 'Only a GM can switch the conversion on or off.')
        elseif (want == 'on' or want == 'off') and type(SetServerVariable) == 'function' then
            SetServerVariable(R.CONVERT_VAR, want == 'on' and 1 or 0)
            tell(player, want == 'on'
                and 'The conversion is ON in this world: every squad mate becomes a recruit (a real character) the first time it is called. Back up the database first if you have not. !recruit conversion off stops it; !recruit conversion undo makes your recruits squad mates again.'
                or 'The conversion is off in this world: squad mates that are recruits stay recruits until they are released (!recruit conversion undo, or !recruit release <Name>); the others come as squad mates.')
        else
            tell(player, 'The conversion is ' .. (R.convertedOn() and 'ON' or 'off') .. ' in this world. !recruit conversion check: what it would do with your squad. !recruit conversion undo: your recruits back as squad mates. !recruit conversion on | off (GM).')
        end
    elseif action == '' or action == 'list' then
        R.list(player)
    elseif action ~= 'panel' then
        tell(player, '!recruit | !recruit add <Name> | !recruit call <Name|all> | !recruit dismiss <Name|all> | !recruit release <Name> | !recruit merits <Name>')
    end

    if panel then
        R.panel(player)
    end
end

if xi.module ~= nil and xi.module.registerCommand ~= nil then
    pcall(function()
        local command = { cmdprops = { permission = 0, parameters = 'sssss' } }
        command.onTrigger = function(player, action, a1, a2, a3, a4)
            R.command(player, action, a1, a2, a3, a4)
        end

        xi.module.registerCommand('recruit', command)
    end)
end

return m
