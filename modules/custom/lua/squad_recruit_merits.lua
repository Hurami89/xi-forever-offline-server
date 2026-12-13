-----------------------------------
-- Recruits, merits (plan: claude/PLAN-recruits-and-bot-alliance-2026-12-10.md, build order step 5).
-- A recruit is a real character, so it earns limit points and merit points as a player does, and its merits are its
-- own (they start at zero). It has no game window of its own, so its owner spends its points for it:
--
--   !recruit merits <Name>                    its merit points and where they are spent
--   !recruit merits <Name> <group>            one group: hp, attributes, combat, magic, others, job1, job2
--   !recruit merit <Name> <merit> [n]         raise a merit (n times, at most 15 in one go)
--   !recruit merit <Name> <merit> down [n]    lower it (the points are not given back, as with the game's own menu)
--   (a last word "panel" also answers with the Squads menu's lines, squadpanel:recm|... recmi|... recmend|...)
--
-- The server's own checks decide every raise (merit points, the merit's maximum, its group's limit): this file only
-- asks player:raiseMerit (lua_base_entity.cpp, 2026-12-07, the same call !merits uses). The recruit must be in the
-- world (called) and not in a fight.
--
-- Exp or limit points (decided 2026-12-10): a recruit follows its owner's switch. While the owner is level 75 or more
-- on its job (so it can use the switch), the recruit is put on the owner's choice at each pass. Needs BotMeritMode
-- (bots.cpp, the recruits rebuild batch); without it a recruit earns limit points once its exp is full, as any player.
--
-- The launcher and the app (the game may be closed, the recruit away):
--   * the SHEET: squad_recruit_merits_sheet.txt, written here whenever something changed. What they show.
--       R|<bot id>|<owner id>|<name>|<JOB>|<level>|<merit points>|<the most>|<limit points or -1>|<mode 0/1/-1>|<last wish>|<time>
--       M|<bot id>|<merit id>|<group>|<NAME>|<upgrades>|<maximum>|<cost of the next>
--       D|<wish id>|<bot id>|<merit id>|<result>|<upgrades after>|<time>          (the last results)
--       E|<how many lines before this one>
--   * the WISHES: squad_recruit_merits_wishes.txt, which only THEY write (they add lines, never change one):
--       <wish id>|<bot id>|<owner id>|<merit id>|<+n or -n>
--     A wish is carried out here the next time the recruit is in the world, in the order of the ids, with the same
--     checks as the command. Wish ids only grow (the launcher uses the time in milliseconds).
-- Both files belong to this world only and are not in git.
--
-- Wiring: one init.txt line after custom/lua/squad_recruits.lua; squad_recruits.lua calls xi.recruits.merits.pass (for
-- each recruit that is in the world) and xi.recruits.merits.command (!recruit merits | merit). Lua only.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- Helper-only: do not register an empty override module.

xi = xi or {}
xi.recruits = xi.recruits or {}
local R = xi.recruits
R.merits = R.merits or {}
local M = R.merits

M.SHEET_PATH  = M.SHEET_PATH or 'modules/custom/lua/squad_recruit_merits_sheet.txt'
M.WISHES_PATH = M.WISHES_PATH or 'modules/custom/lua/squad_recruit_merits_wishes.txt'
M.MAX_STEP    = 15  -- upgrades one command or wish may ask for
M.KEEP_DONE   = 40  -- results kept in the sheet
M.READ_EVERY  = 30  -- seconds between two readings of a recruit's merits for the sheet
M.GROUPS      = { 'hp', 'attributes', 'combat', 'magic', 'others', 'job1', 'job2' }
M.GROUP_NAMES = { hp = 'HP and MP', attributes = 'Attributes', combat = 'Combat skills', magic = 'Magic skills',
    others = 'Others', job1 = 'Job, group 1', job2 = 'Job, group 2' }

-- sheets[botId] = { owner, name, job, level, points, most, limit, mode, last, at, merits = { { id, cat, name, count, max, next } } }
local sheets, done, loaded, readAt = {}, {}, false, {}
local wishSize, wishes = -1, {}

local function tell(player, text)
    if type(R.tell) == 'function' then
        R.tell(player, text)
    else
        pcall(player.printToPlayer, player, '[Recruit] ' .. text)
    end
end

local function pretty(name)
    return (string.gsub(string.lower(tostring(name)), '_', ' '))
end

-----------------------------------
-- the merits this world has, by id (xi.merit), and the groups a job sees
-----------------------------------
local catalog = nil
local function merits()
    if catalog == nil then
        catalog = {}
        for name, id in pairs(type(xi.merit) == 'table' and xi.merit or {}) do
            if type(id) == 'number' and type(name) == 'string' then
                catalog[#catalog + 1] = { id = id, name = name, cat = math.floor(id / 64) }
            end
        end

        table.sort(catalog, function(a, b)
            return a.id < b.id
        end)
    end

    return catalog
end

-- merit ids are grouped in 64s: 1 HP/MP, 2 attributes, 3 combat skills, 4 magic skills, 5 others, then one group per
-- job (Warrior 6 ... Scholar 25; Geomancer 27, Rune Fencer 28), and from 32 on each job's second group (33 past Scholar)
M.groupOf = function(cat, job)
    if cat >= 1 and cat <= 5 then
        return M.GROUPS[cat]
    end

    job = tonumber(job) or 0
    if job >= 1 then
        if cat == (job <= 20 and 5 + job or 6 + job) then
            return 'job1'
        elseif cat == (job <= 20 and 31 + job or 32 + job) then
            return 'job2'
        end
    end

    return nil
end

-- the merit a word names: its id, an exact name, a name with _SKILL / _MAGIC_SKILL, or the only name that holds it
M.find = function(word)
    local id = tonumber(word)
    word = string.upper((string.gsub(tostring(word or ''), '[%s%-]+', '_')))
    if word == '' then
        return nil
    end

    local alias = { HP = 'MAX_HP', MP = 'MAX_MP' }
    word = alias[word] or word
    local hits = {}
    for _, it in ipairs(merits()) do
        if it.id == id or it.name == word or it.name == word .. '_SKILL' or it.name == word .. '_MAGIC_SKILL' then
            return it
        elseif string.find(it.name, word, 1, true) then
            hits[#hits + 1] = it
        end
    end

    if #hits == 1 then
        return hits[1]
    end

    return nil, hits
end

-----------------------------------
-- a recruit's sheet, read from its character
-----------------------------------
local function mostPoints(bot)
    local base = 30
    pcall(function()
        base = tonumber(xi.settings.map.MAX_MERIT_POINTS) or base
    end)

    local ok, extra = pcall(bot.getMerit, bot, xi.merit.MAX_MERIT)
    return base + ((ok and tonumber(extra)) or 0)
end

local function read(id, bot, e)
    local job = bot:getMainJob()
    local s = { owner = e.owner, name = e.name, job = job, level = bot:getMainLvl(), points = tonumber(bot:getMeritCount()) or 0,
        most = mostPoints(bot), limit = -1, mode = -1, merits = {},
        jobName = type(R.jobName) == 'function' and R.jobName(job) or tostring(job) }
    if type(BotLimitPoints) == 'function' then
        s.limit = tonumber(BotLimitPoints(id)) or -1
    end

    if type(BotMeritMode) == 'function' then
        s.mode = BotMeritMode(id) and 1 or 0
    end

    for _, it in ipairs(merits()) do
        local ok, u = pcall(bot.getMeritUpgrade, bot, it.id)
        if ok and type(u) == 'table' then
            local count = tonumber(u.count) or 0
            -- its common groups, its job's two groups, and whatever it has bought on another job
            if count > 0 or M.groupOf(it.cat, job) ~= nil then
                s.merits[#s.merits + 1] = { id = it.id, cat = it.cat, name = it.name, count = count,
                    max = tonumber(u.max) or 0, next = tonumber(u.next) or 0 }
            end
        end
    end

    return s
end

-- its lines without the time: the R line, then its M lines
local function sheetText(id, s)
    local out = { string.format('R|%d|%d|%s|%s|%d|%d|%d|%d|%d|%.0f', id, s.owner, s.name, s.jobName, s.level, s.points, s.most,
        s.limit, s.mode, s.last or 0) }
    for _, it in ipairs(s.merits) do
        out[#out + 1] = string.format('M|%d|%d|%d|%s|%d|%d|%d', id, it.id, it.cat, it.name, it.count, it.max, it.next)
    end

    return out
end

-----------------------------------
-- the two files
-----------------------------------
local function split(line)
    local parts = {}
    for part in string.gmatch(line .. '|', '([^|]*)|') do
        parts[#parts + 1] = part
    end

    return parts
end

-- our own sheet, so that a recruit that is away keeps its lines (and its last wish) over a restart
local function load()
    if loaded then
        return
    end

    loaded = true
    local f = io.open(M.SHEET_PATH, 'r')
    if not f then
        return
    end

    local text = f:read('*a') or ''
    f:close()
    for line in string.gmatch(text, '[^\r\n]+') do
        local p = split(line)
        local id = tonumber(p[2])
        if p[1] == 'R' and id and #p >= 12 then
            sheets[id] = { owner = tonumber(p[3]) or 0, name = p[4], jobName = p[5], level = tonumber(p[6]) or 0,
                points = tonumber(p[7]) or 0, most = tonumber(p[8]) or 0, limit = tonumber(p[9]) or -1,
                mode = tonumber(p[10]) or -1, last = tonumber(p[11]) or 0, at = tonumber(p[12]) or 0, merits = {} }
        elseif p[1] == 'M' and id and sheets[id] and #p >= 8 then
            local ms = sheets[id].merits
            ms[#ms + 1] = { id = tonumber(p[3]) or 0, cat = tonumber(p[4]) or 0, name = p[5], count = tonumber(p[6]) or 0,
                max = tonumber(p[7]) or 0, next = tonumber(p[8]) or 0 }
        elseif p[1] == 'D' and #p >= 7 then
            done[#done + 1] = line
        end
    end
end

local function save()
    local ids = {}
    for id in pairs(sheets) do
        ids[#ids + 1] = id
    end

    table.sort(ids)
    local lines = {}
    for _, id in ipairs(ids) do
        local s = sheets[id]
        local block = sheetText(id, s)
        block[1] = block[1] .. '|' .. string.format('%d', s.at or 0) -- (the time is the last field of the R line)
        for _, line in ipairs(block) do
            lines[#lines + 1] = line
        end
    end

    while #done > M.KEEP_DONE do
        table.remove(done, 1)
    end

    for _, line in ipairs(done) do
        lines[#lines + 1] = line
    end

    lines[#lines + 1] = 'E|' .. #lines
    local f = io.open(M.SHEET_PATH, 'w')
    if not f then
        return false
    end

    f:write(table.concat(lines, '\n') .. '\n')
    f:close()
    return true
end

-- the wishes file is read again only when it grew or shrank
local function readWishes()
    local f = io.open(M.WISHES_PATH, 'r')
    if not f then
        wishSize, wishes = -1, {}
        return wishes
    end

    local size = f:seek('end') or 0
    if size ~= wishSize then
        f:seek('set', 0)
        local text = f:read('*a') or ''
        wishSize, wishes = size, {}
        for line in string.gmatch(text, '[^\r\n]+') do
            local p = split(line)
            local w = { id = tonumber(p[1]), bot = tonumber(p[2]), owner = tonumber(p[3]), merit = tonumber(p[4]), delta = tonumber(p[5]) }
            if #p >= 5 and w.id and w.bot and w.owner and w.merit and w.delta and w.delta ~= 0 and w.delta == math.floor(w.delta) then
                wishes[#wishes + 1] = w
            end
        end

        table.sort(wishes, function(a, b)
            return a.id < b.id
        end)
    end

    f:close()
    return wishes
end

-----------------------------------
-- spending
-----------------------------------
-- -> how many upgrades were made (0-n), the upgrade count afterwards, and why it stopped (nil = all were made)
M.spend = function(bot, meritId, n, lower)
    local okU, before = pcall(bot.getMeritUpgrade, bot, meritId)
    if not okU or type(before) ~= 'table' then
        return 0, 0, 'nomerit'
    end

    if type(bot.raiseMerit) ~= 'function' then
        return 0, tonumber(before.count) or 0, 'nobuild'
    end

    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged then
        return 0, tonumber(before.count) or 0, 'fight'
    end

    local made, count = 0, tonumber(before.count) or 0
    for _ = 1, math.max(1, math.min(tonumber(n) or 1, M.MAX_STEP)) do
        local ok, now = pcall(bot.raiseMerit, bot, meritId, lower and true or nil)
        now = ok and tonumber(now) or nil
        if now == nil or now < 0 or now == count then
            break -- (the server said no: no points, at its maximum or zero, or its group is full)
        end

        made, count = made + 1, now
    end

    local why = nil
    if made < math.max(1, math.min(tonumber(n) or 1, M.MAX_STEP)) then
        why = lower and 'floor' or 'refused'
    end

    return made, count, why
end

-----------------------------------
-- the merits in the record (2026-12-10, the owner: "merits shouldn't change based on the world, those should be
-- attached to the recruit")
-----------------------------------
-- An enlisted squad mate's merits are kept on its OWNER, in variables named for the mate, so they are part of the
-- record: the passport carries a mate's variables to another world and back (launcher_passport.py MATE_VAR), and a
-- squad backup holds them.
--   SQUAD_RMS_<mate id> = 1                       there is a record
--   SQUAD_RMP_<mate id> = merit points not spent
--   SQUAD_RM_<mate id>_<merit id> = upgrades of that merit
-- In each world the mate's character is brought to the record when it logs in. After that, what changes on the
-- character (a point earned, a merit raised or lowered) is ADDED to the record. Added, not copied: a world whose
-- merit limits are lower cannot hold everything, and what it cannot hold stays in the record.
-- Not in the record: limit points (the exp toward the next merit point; the server has no call that sets them), and
-- a recruited bot player's merits (it is a character of one world).
M.IN_VAR     = '[RM]in' -- a recruit's local variable: 1 = it was brought to the record since it logged in
M.CARRY_EVERY = 30      -- seconds between two full looks at a character whose merit points did not change

local base, lookedAt = {}, {} -- [bot id] = its character when the record was last brought in line: { points, m = { [merit id] = n } }

local function snapshot(bot)
    local snap = { points = tonumber(bot:getMeritCount()) or 0, m = {} }
    for _, it in ipairs(merits()) do
        local ok, u = pcall(bot.getMeritUpgrade, bot, it.id)
        if ok and type(u) == 'table' and (tonumber(u.count) or 0) > 0 then
            snap.m[it.id] = tonumber(u.count)
        end
    end

    return snap
end

-- the record: { points, m } | nil (there is none yet) | false (it could not be read: nothing is concluded)
local function recordOf(owner, mate)
    local okS, has = pcall(owner.getCharVar, owner, 'SQUAD_RMS_' .. mate)
    if not okS then
        return false
    end

    if has ~= 1 then
        return nil
    end

    local okV, vars = pcall(owner.getCharVarsWithPrefix, owner, 'SQUAD_RM_' .. mate .. '_')
    if not okV or type(vars) ~= 'table' then
        return false
    end

    local rec = { points = tonumber(owner:getCharVar('SQUAD_RMP_' .. mate)) or 0, m = {} }
    for name, value in pairs(vars) do
        -- (the names are checked whole: a prefix search also finds mate 310 when asked for mate 31)
        local id, merit = string.match(tostring(name), '^SQUAD_RM_(%d+)_(%d+)$')
        if tonumber(id) == mate and (tonumber(value) or 0) > 0 then
            rec.m[tonumber(merit)] = tonumber(value)
        end
    end

    return rec
end

-- its character brought to the record: down first (that gives points back), then up. A merit this world will not
-- raise that far stays where the world allows; the record is not touched.
local function bring(bot, rec)
    local have = snapshot(bot).m
    for merit, n in pairs(have) do
        for _ = 1, n - (rec.m[merit] or 0) do
            pcall(bot.raiseMerit, bot, merit, true)
        end
    end

    for merit, want in pairs(rec.m) do
        local count = math.min(have[merit] or 0, want)
        while count < want do
            pcall(bot.setMerits, bot, 250) -- (a raise costs merit points; what it really has is set below)
            local ok, now = pcall(bot.raiseMerit, bot, merit)
            now = ok and tonumber(now) or nil
            if now == nil or now <= count then
                break
            end

            count = now
        end
    end

    pcall(bot.setMerits, bot, math.max(0, math.min(250, rec.points)))
end

local function add(owner, name, delta)
    if delta ~= 0 then
        owner:setCharVar(name, math.max(0, (tonumber(owner:getCharVar(name)) or 0) + delta))
    end
end

-- each pass. True when its character was changed (its sheet is read again).
M.carry = function(id, bot, owner, e, t)
    local mate = tonumber(e.mate) or 0
    if mate == 0 or e.off == 1 or e.built ~= 1 or type(owner.getCharVarsWithPrefix) ~= 'function' or
        type(bot.getLocalVar) ~= 'function' then
        return false
    end

    t = t or os.time()
    local okL, inNow = pcall(bot.getLocalVar, bot, M.IN_VAR)
    if not okL then
        return false
    end

    if inNow ~= 1 or base[id] == nil then
        local okE, engaged = pcall(bot.isEngaged, bot)
        if okE and engaged then
            return false -- (a raise fills its HP and MP: never in a fight. Nothing is recorded until it is done.)
        end

        local rec = recordOf(owner, mate)
        if rec == false then
            return false
        end

        if rec ~= nil then
            if type(bot.setMerits) ~= 'function' or type(bot.raiseMerit) ~= 'function' then
                return false -- (this map server cannot set merits: the character and the record are both left alone)
            end

            bring(bot, rec)
        end

        base[id], lookedAt[id] = snapshot(bot), t
        if rec == nil then
            -- the first time: the record is what its character has
            owner:setCharVar('SQUAD_RMP_' .. mate, base[id].points)
            for merit, n in pairs(base[id].m) do
                owner:setCharVar(string.format('SQUAD_RM_%d_%d', mate, merit), n)
            end

            owner:setCharVar('SQUAD_RMS_' .. mate, 1)
        end

        pcall(bot.setLocalVar, bot, M.IN_VAR, 1)
        return rec ~= nil
    end

    -- what changed on its character since the last look is added to the record (every change moves its merit points)
    local was = base[id]
    if (tonumber(bot:getMeritCount()) or 0) == was.points and t - (lookedAt[id] or 0) < M.CARRY_EVERY then
        return false
    end

    local now = snapshot(bot)
    add(owner, 'SQUAD_RMP_' .. mate, now.points - was.points)
    for merit, n in pairs(now.m) do
        add(owner, string.format('SQUAD_RM_%d_%d', mate, merit), n - (was.m[merit] or 0))
    end

    for merit, n in pairs(was.m) do
        if now.m[merit] == nil then
            add(owner, string.format('SQUAD_RM_%d_%d', mate, merit), -n)
        end
    end

    base[id], lookedAt[id] = now, t
    return false
end

-- its sheet read again from its character. True when it is not what the file has.
local function refresh(id, bot, e, t)
    t = t or os.time()
    local old = sheets[id]
    local s = read(id, bot, e)
    -- (first seen: wishes made before now are not for this stay as a recruit; wish ids are times in milliseconds)
    s.last = old and old.last or t * 1000
    readAt[id] = t
    local text = table.concat(sheetText(id, s), '\n')
    if old == nil or old.text ~= text then
        s.text, s.at = text, t
        sheets[id] = s
        return true
    end

    return false
end

-- each pass, for a recruit that is in the world with its owner (squad_recruits.lua step). inParty: it is in the party.
M.pass = function(id, bot, owner, e, t, inParty)
    load()
    t = t or os.time()

    -- exp or limit points: the owner's choice, while the owner can make one
    if inParty and type(BotMeritMode) == 'function' and owner:getMainLvl() >= 75 then
        local want = BotMeritMode(owner:getID()) and true or false
        if (BotMeritMode(id) and true or false) ~= want then
            BotMeritMode(id, want)
        end
    end

    -- an enlisted mate's merits are its record's (M.carry): first its character to the record, then the wishes
    local okC, brought = pcall(M.carry, id, bot, owner, e, t)
    if not okC then
        print('[recruits] merits record: ' .. tostring(brought))
    elseif brought then
        readAt[id] = 0 -- (its sheet is read again below)
    end

    -- wishes from the launcher and the app, in the order they were made
    local dirty = false
    if sheets[id] == nil then
        dirty = refresh(id, bot, e, t)
    end

    local last, wished = sheets[id].last or 0, false
    for _, w in ipairs(readWishes()) do
        if w.bot == id and w.id > last then
            local result, count = 'notyours', 0
            if w.owner == e.owner then
                local made, now, why = M.spend(bot, w.merit, math.abs(w.delta), w.delta < 0)
                if why == 'fight' then
                    break -- (it waits for the fight to end; nothing is marked)
                end

                count = now
                result = (made == math.abs(w.delta) and 'ok') or (made > 0 and 'part') or (why or 'refused')
            end

            last, wished = w.id, true
            done[#done + 1] = string.format('D|%.0f|%d|%d|%s|%d|%d', w.id, id, w.merit, result, count, t)
        end
    end

    if wished then
        sheets[id].last = last
        sheets[id].text = nil -- (written again below, with what the wishes changed)
    end

    if wished or t - (readAt[id] or 0) >= M.READ_EVERY then
        if refresh(id, bot, e, t) then
            dirty = true
        end
    end

    if dirty then
        save()
    end

    return dirty
end

-- released for good: its lines go
M.forget = function(id)
    load()
    readAt[id] = nil
    base[id], lookedAt[id] = nil, nil
    if sheets[id] ~= nil then
        sheets[id] = nil
        save()
    end
end

-----------------------------------
-- the commands
-----------------------------------
local function online(player, id, e)
    local bot = GetPlayerByID(id)
    if not bot then
        tell(player, string.format('%s is away: its merits can be set while it is with you (!recruit call %s).', e.name, e.name))
        return nil
    end

    return bot
end

local function summary(player, id, e, bot)
    local s = read(id, bot, e)
    local groups, spent = {}, 0
    for _, it in ipairs(s.merits) do
        if it.count > 0 then
            local g = M.groupOf(it.cat, s.job) or 'other jobs'
            groups[g] = (groups[g] or 0) + it.count
            spent = spent + it.count
        end
    end

    tell(player, string.format('%s: %d merit point%s (the most it can hold: %d)%s%s', e.name, s.points, s.points == 1 and '' or 's', s.most,
        s.limit >= 0 and string.format(', %d of 10000 limit points', s.limit) or '',
        s.mode == 1 and ', earning limit points' or (s.mode == 0 and s.level >= 75 and ', earning exp' or '')))
    if s.level < 75 then
        tell(player, string.format('It earns limit points from level 75 (it is %d).', s.level))
    end

    if spent == 0 then
        tell(player, 'No merits bought yet.')
    else
        local parts = {}
        for _, g in ipairs({ 'hp', 'attributes', 'combat', 'magic', 'others', 'job1', 'job2', 'other jobs' }) do
            if groups[g] then
                parts[#parts + 1] = string.format('%s %d', M.GROUP_NAMES[g] or g, groups[g])
            end
        end

        tell(player, 'Upgrades bought: ' .. table.concat(parts, ', ') .. '.')
    end

    tell(player, string.format('!recruit merits %s <hp|attributes|combat|magic|others|job1|job2>   !recruit merit %s <merit> [n]   ... <merit> down [n]', e.name, e.name))
end

local function group(player, e, bot, id, word)
    local s = read(id, bot, e)
    local shown = 0
    tell(player, string.format('%s, %s (%d merit point%s):', e.name, M.GROUP_NAMES[word], s.points, s.points == 1 and '' or 's'))
    for _, it in ipairs(s.merits) do
        if M.groupOf(it.cat, s.job) == word then
            shown = shown + 1
            tell(player, string.format('  %s %d/%d%s', pretty(it.name), it.count, it.max,
                it.count < it.max and string.format(' (next: %d)', it.next) or ''))
        end
    end

    if shown == 0 then
        tell(player, '  (none in this world for its job)')
    end
end

local REASONS = {
    nomerit = 'this world has no such merit',
    nobuild = 'this map server cannot raise merits from a command (it needs a rebuild)',
    fight   = 'it is in a fight',
    refused = 'not enough merit points, the merit is at its maximum, or its group is full',
    floor   = 'it has no upgrade left to lower',
}

-- the Squads menu's lines for one recruit
M.panel = function(player, id, e, bot)
    if not bot then
        player:printToPlayer(string.format('squadpanel:recm|%d|%s|0|0|-1|-1|-|0|0', id, e.name))
        player:printToPlayer(string.format('squadpanel:recmend|%d|0', id))
        return
    end

    local s = read(id, bot, e)
    player:printToPlayer(string.format('squadpanel:recm|%d|%s|%d|%d|%d|%d|%s|%d|1', id, e.name, s.points, s.most, s.limit, s.mode,
        type(R.jobName) == 'function' and R.jobName(s.job) or tostring(s.job), s.level))
    local n = 0
    for _, it in ipairs(s.merits) do
        local g = M.groupOf(it.cat, s.job)
        if g ~= nil then
            n = n + 1
            player:printToPlayer(string.format('squadpanel:recmi|%d|%d|%s|%s|%d|%d|%d', id, it.id, g, it.name, it.count, it.max, it.next))
        end
    end

    player:printToPlayer(string.format('squadpanel:recmend|%d|%d', id, n))
end

-- !recruit merits <Name> [group] | !recruit merit <Name> <merit> [down] [n]   (words: after the action)
M.command = function(player, action, words)
    load()
    local panel = false
    local args = {}
    for _, w in ipairs(words or {}) do
        if w ~= nil and tostring(w) ~= '' then
            if string.lower(tostring(w)) == 'panel' then
                panel = true
            else
                args[#args + 1] = tostring(w)
            end
        end
    end

    local id, e
    if type(R.find) == 'function' and args[1] ~= nil then
        id, e = R.find(player, args[1])
    end

    if not id then
        tell(player, args[1] == nil and 'Usage: !recruit merits <Name>   !recruit merit <Name> <merit> [n]   !recruit merit <Name> <merit> down [n]'
            or string.format('You have no recruit called %s.', args[1]))
        return false
    end

    local bot
    if panel then
        bot = GetPlayerByID(id) -- (the menu shows "away" itself: no chat line)
    else
        bot = online(player, id, e)
    end

    local changed = false
    if bot and action == 'merit' then
        local it, hits = M.find(args[2])
        local lower = string.lower(args[3] or '') == 'down'
        local n = tonumber(lower and args[4] or args[3]) or 1
        if it == nil then
            if hits and #hits > 1 then
                local names = {}
                for i = 1, math.min(#hits, 8) do
                    names[#names + 1] = pretty(hits[i].name)
                end

                tell(player, string.format('Which merit? %s%s', table.concat(names, ', '), #hits > 8 and ' ...' or ''))
            else
                tell(player, string.format('No merit called %s. !recruit merits %s <group> lists them.', tostring(args[2] or '?'), e.name))
            end
        else
            local made, count, why = M.spend(bot, it.id, n, lower)
            if made > 0 then
                changed = true
                local left = tonumber(bot:getMeritCount()) or 0
                tell(player, string.format('%s: %s is now %d%s. %d merit point%s left.', e.name, pretty(it.name), count,
                    lower and ' (lowered; the points are not given back)' or '', left, left == 1 and '' or 's'))
            end

            if why ~= nil then
                tell(player, string.format('%s: %s %s: %s.', e.name, pretty(it.name),
                    made > 0 and 'stopped there' or (lower and 'was not lowered' or 'was not raised'), REASONS[why] or why))
            end
        end
    elseif bot and not panel then
        local word = string.lower(args[2] or '')
        if M.GROUP_NAMES[word] then
            group(player, e, bot, id, word)
        else
            summary(player, id, e, bot)
        end
    end

    if bot and changed and refresh(id, bot, e, os.time()) then
        save()
    end

    if panel then
        M.panel(player, id, e, bot)
    end

    return changed
end

return m
