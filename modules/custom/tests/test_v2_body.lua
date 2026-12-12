-- (Squadmates V2 step 3, 2026-12-11) the body: built from the record, exp paid into it, no copying back and forth,
-- control and perks asked by name, perks laid over in memory. The real v2/member.lua, v2/body.lua,
-- squad_recruits.lua and squad_recruit_kit.lua are loaded with stand-ins for the map server: the squad tables in
-- memory, an owner with char vars and a bot body with jobs, levels, exp and skills.
-- Ends with the design's test for step 3 (section 10): twenty switches Classic <-> New, with a fight in Classic now
-- and then, and exp, a fall and a Raise in New, lose nothing.
--   luajit test_v2_body.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_body.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_v2_body_state.lua'
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end

local NEEDED = 1000 -- exp for every next level, to keep the sums simple

-- the squad tables
local mates, jobs = {}, {}
function GetSquad(charid)
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            local j = {}
            for job, info in pairs(jobs[id] or {}) do j[job] = { level = info.level, exp = info.exp } end
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob, sjob = m.sjob, jobs = j }
        end
    end
    return out
end
local rowWrites = 0
function SetSquadJob(id, job, level, exp)
    rowWrites = rowWrites + 1
    jobs[id] = jobs[id] or {}
    jobs[id][job] = { level = level, exp = exp }
end
function GetSquadExpNeeded() return NEEDED end
-- squad.cpp AddSquadExp: exp into the row's job, levels at NEEDED, held at the cap
function AddSquadExp(id, job, gain, cap)
    local j = jobs[id][job]
    local gained = 0
    j.exp = j.exp + gain
    while j.exp >= NEEDED do
        if j.level >= cap then j.exp = NEEDED - 1; break end
        j.exp = j.exp - NEEDED
        j.level = j.level + 1
        gained = gained + 1
    end
    return { level = j.level, exp = j.exp, gained = gained }
end

local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
BotIsBot = function() return true end
BotList = function() return {} end
BotJoinParty = function() return true end
BotLogin = function() return true end
BotLogout = function() return true end

-- what a perk gives, laid over in memory (v2_body.cpp)
local memCap, memSkill = {}, {}
V2BodyEngine = function() return 1 end
V2BodyLevelCap = function(id, cap) memCap[id] = cap; return true end
V2BodySkill = function(id, skill, amount) memSkill[id .. ':' .. skill] = amount; return true end

-- the owner
local players = {}
local function newOwner(id, name)
    local vars = {}
    local o = {
        vars = vars,
        getID = function() return id end,
        getName = function() return name end,
        getCharVar = function(_, k) return vars[k] or 0 end,
        setCharVar = function(_, k, v) vars[k] = (v ~= 0) and v or nil end,
        getCharVarsWithPrefix = function(_, prefix)
            local out = {}
            for k, v in pairs(vars) do
                if k:sub(1, #prefix) == prefix then out[k] = v end
            end
            return out
        end,
        getLevelCap = function() return 75 end,
        getPartyWithTrusts = function() return {} end,
        printToPlayer = function() end,
        getLocalVar = function() return 0 end,
        setLocalVar = function() end,
    }
    players[id] = o
    return o
end

-- a bot body: its character's jobs in memory; setLevel as the GM command (exp one short of the next level)
local dbWrites = { levelCap = 0, skill = 0 }
local function newBody(id, name, main, sub, levels)
    local b = { jobs = {}, vars = {}, locals = {}, main = main, sub = sub, engaged = false, dead = false }
    for job, level in pairs(levels) do b.jobs[job] = { level = level, exp = 0 } end
    b.getID = function() return id end
    b.getName = function() return name end
    b.getPacketName = function() return name end
    b.getObjType = function() return 1 end
    b.getMainJob = function() return b.main end
    b.getSubJob = function() return b.sub end
    b.getMainLvl = function() return b.played or (b.jobs[b.main] or { level = 1 }).level end
    b.getSubLvl = function() return b.sub ~= 0 and math.floor(((b.jobs[b.sub] or { level = 1 }).level) / 2) or 0 end
    b.getJobLevel = function(_, job) return (b.jobs[job] or { level = 0 }).level end
    b.unlockJob = function(_, job) if job ~= 0 then b.jobs[job] = b.jobs[job] or { level = 1, exp = 0 } end end
    b.changeJob = function(_, job) b.main = job end
    b.changesJob = function(_, job) b.sub = job end
    b.setLevel = function(_, level) b.jobs[b.main].level = level; b.played = nil; b.jobs[b.main].exp = NEEDED - 1 end
    -- as the binding: no argument reads the limit; a limit under its own level is the level it plays at
    b.levelRestriction = function(_, n)
        if n == nil then return b.restrict or 0 end
        local own = (b.jobs[b.main] or { level = 1 }).level
        b.restrict = (n ~= 0) and n or nil
        b.played = (n ~= 0 and n < own) and n or nil
        return n
    end
    b.delExp = function(_, n) b.jobs[b.main].exp = math.max(0, b.jobs[b.main].exp - n) end
    b.getCharVar = function(_, k) return b.vars[k] or 0 end
    b.setCharVar = function(_, k, v) b.vars[k] = (v ~= 0) and v or nil end
    b.getLocalVar = function(_, k) return b.locals[k] or 0 end
    b.setLocalVar = function(_, k, v) b.locals[k] = v end
    b.isEngaged = function() return b.engaged end
    b.isDead = function() return b.dead end
    b.isAlive = function() return not b.dead end
    b.getZoneID = function() return 100 end
    b.getPos = function() return { x = 0, y = 0, z = 0 } end
    b.hasSpell = function() return true end
    b.getLevelCap = function() return 50 end
    b.setLevelCap = function() dbWrites.levelCap = dbWrites.levelCap + 1 end
    b.setSkillLevel = function() dbWrites.skill = dbWrites.skill + 1 end
    b.getCharSkillLevel = function() return 0 end
    b.getMaxSkillLevel = function(_, level) return level * 3 end
    b.hasLearnedWeaponskill = function() return true end
    return b
end
BotJobExp = nil -- set per case

package.preload['modules/module_utils'] = function()
    local overrides = {}
    Module = { new = function(_, name)
        return setmetatable({ name = name, overrides = overrides }, { __index = function(_, k)
            if k == 'addOverride' then
                return function(self, path, fn) overrides[path] = fn end
            end
            return function() end
        end })
    end }
    return true
end

xi = { recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18 }, settings = { map = { EXP_RATE = 1 } }, objType = { TRUST = 4 }, skill = { HANDBELL = 3 } }
local function load(rel)
    local chunk = assert(loadfile(SERVER .. '/' .. rel))
    return chunk()
end
load('modules/custom/lua/squad_recruits.lua')
load('modules/custom/lua/squad_recruit_kit.lua')
package.path = SERVER .. '/?.lua;' .. package.path -- (require('modules/custom/v2/...') from the V2 files)
local bodyModule = load('modules/custom/v2/body.lua')
local R, K, M, B = xi.recruits, xi.recruits.kit, xi.v2.member, xi.v2.body
check(type(M) == 'table' and type(B) == 'table' and type(R.rebuild) == 'function' and type(K.settingsHome) == 'function',
    'the V2 pieces are there: xi.v2.member, xi.v2.body, R.rebuild, K.settingsHome')

-- the world: an owner, a squad mate (id 7, slot 2) and its body (bot 16000020), a bot that is nobody's (16000030)
local owner = newOwner(21, 'Wildthing')
GetPlayerByID = function(id) return players[id] end
mates[7] = { charid = 21, slot = 2, name = 'Zelda', race = 6, face = 3, mjob = 5, sjob = 3 }
jobs[7] = { [5] = { level = 30, exp = 250 }, [3] = { level = 15, exp = 0 } }
local body = newBody(16000020, 'Zelda', 5, 3, { [5] = 30, [3] = 15 })
local stranger = newBody(16000030, 'Ayame', 1, 0, { [1] = 40 })
local st = R.loadState()
local e = { owner = 21, at = 1, out = 1, name = 'Zelda', mj = 5, ml = 30, sj = 3, sl = 7, ws = {}, mate = 7, built = 1, off = 0,
    snap = '', rec = 1, mn = 'Zelda', lk = 6 * 256 + 3 }
st[16000020] = e

-- ------------------------------------------------------------ 1. control and perks (xi.v2.member)
local mateId, ownerId = M.cardOf(body)
check(mateId == 7 and ownerId == 21, 'a squad mate\'s body: its card (7) and owner (21)')
check(M.cardOf(stranger) == nil, 'a bot of nobody\'s: no card')
check(M.settingsId(body, owner) == 7, 'a body reads its card\'s settings (the card\'s id)')
check(M.settingsId(stranger, owner) == 16000030, 'another bot: its character id, as before')
local other = newOwner(22, 'Other')
check(M.settingsId(body, other) ~= 7, 'in another player\'s party: not the card (its settings are its owner\'s)')
check(M.control(body, 'gear') == 'owner' and M.control(body, 'away') == 'owner', 'a squad mate: its owner decides gear and where it is')
check(M.control(stranger, 'gear') == 'self' and M.control(stranger, 'away') == 'self', 'an invited bot decides for itself')
owner.vars['SQUAD_AUTOG_7'] = 1
check(M.control(body, 'gear') == 'self' and M.control(body, 'away') == 'owner', 'autonomy is a setting per squad mate (SQUAD_AUTOG_<id>)')
owner.vars['SQUAD_AUTOG_7'] = nil
for name in pairs(M.PERKS) do
    check(M.perk(body, name) == true and M.perk(stranger, name) == false, 'perk ' .. name .. ': on for a squad mate, off for an invited bot')
end
local nLogs = #logs
check(M.perk(body, 'flying') == false and M.control(body, 'pets') == 'self', 'a name not on a list: off / itself')
check(#logs == nLogs + 2 and M.perk(body, 'flying') == false and #logs == nLogs + 2, 'a name not on a list is told once in the log')
local count = 0
for _ in pairs(M.PERKS) do count = count + 1 end
check(count == 14, 'the perk list is the design\'s 3.3 table (13 rows) and "Monsters don\'t notice it" (2026-12-11)')

-- ------------------------------------------------------------ 2. settings: read from the card, leftovers go home once
owner.vars['SQUAD_RANGE_7'] = 2
owner.vars['SQUAD_RANGE_16000020'] = 5  -- (an older server's copy: the card wins)
owner.vars['SQUAD_POS_16000020'] = 3    -- (only on the character: moved to the card)
owner.vars['SQUAD_FOODU_4512'] = 1      -- (not a mate's)
local n = K.settingsHome(owner, 16000020, 7)
check(owner.vars['SQUAD_RANGE_7'] == 2 and owner.vars['SQUAD_POS_7'] == 3, 'leftovers: the card keeps its own, gets what it lacked')
check(owner.vars['SQUAD_RANGE_16000020'] == nil and owner.vars['SQUAD_POS_16000020'] == nil, 'nothing stays under the character id')
check(owner.vars['SQUAD_FOODU_4512'] == 1 and n == 3, 'other squad variables are left alone (' .. tostring(n) .. ' written)')
check(K.settingsHome(owner, 16000020, 7) == 0, 'a second time: nothing to do')
check(K.syncVars ~= nil, '(K.syncVars stays for an older caller, but the pass no longer calls it)')
local kitSrc = io.open(SERVER .. '/modules/custom/lua/squad_recruit_kit.lua'):read('*a')
local passBody = kitSrc:match('K%.pass = function.-\nend\n') or ''
check(passBody ~= '' and not passBody:find('syncVars', 1, true), 'the kit\'s pass copies no settings any more')

-- ------------------------------------------------------------ 3. exp into the record
local grants = {}
xi.squad.grantExp = function(master, mate, squadId, gain)
    grants[#grants + 1] = gain
    AddSquadExp(squadId, mate:getMainJob(), gain, 75)
end
local calc = bodyModule.overrides['xi.experiencePoints.calculate']
check(type(calc) == 'function', 'v2/body.lua overrides xi.experiencePoints.calculate')
super = function(_, _, _) return { exp = 300, chainActive = true, chainWindow = 40 } end
local mob = { getLocalVar = function() return 0 end }
rowWrites = 0
local result = calc(body, mob, {})
check(result.exp == 0 and result.chainWindow == 40, 'the body gets 0 for the kill; the chain goes on')
check(grants[1] == 300 and jobs[7][5].exp == 550 and jobs[7][5].level == 30, 'the share is paid into the record (250 + 300)')
check(body.jobs[5].exp == 0, 'the character\'s exp is not touched')
result = calc(stranger, mob, {})
check(result.exp == 300 and #grants == 1, 'an invited bot keeps its share, by the game\'s rules')
xi.hardcore = { rateFor = function() return 2 end }
calc(body, { getLocalVar = function(_, k) return k == 'EXP_SHARE_PCT' and 50 or 0 end }, {})
check(grants[2] == 300 and jobs[7][5].exp == 850, 'the owner\'s rate (x2) and a module\'s cut (50%) as for a Classic mate')
xi.hardcore = nil
body.engaged = true
calc(body, mob, {})
check(jobs[7][5].level == 31 and jobs[7][5].exp == 150 and body.jobs[5].level == 30, 'a level in the record; the body waits while it fights')
body.engaged = false
check(R.rebuild(body) == true and body.jobs[5].level == 31 and body.main == 5, 'after the fight the body is built from the record (31)')
check(R.rebuild(body) == false, 'built already: nothing to do')
-- (Discord bug report) a body that levels under Level Sync stays at the synced level: setLevel alone put it at its new
-- level, above the sync, and the party's exp stopped until the sync was set again
body:levelRestriction(25)
check(body:getMainLvl() == 25, 'synced: it plays at 25')
jobs[7][5] = { level = 32, exp = 0 }
check(R.rebuild(body) == true and body.jobs[5].level == 32 and body:getMainLvl() == 25,
    'a level in the record while synced: its own level is 32, it still plays at 25')
check(R.rebuild(body) == false, 'synced and built: nothing more to do at the next pass')
body:levelRestriction(0)
check(body:getMainLvl() == 32, 'the sync ends: it plays at its own level (32)')
jobs[7][5] = { level = 31, exp = 150 }
R.rebuild(body)
body.jobs[5].level = 75
local atTop = calc(body, mob, {})
check(atTop.exp == 300 and #grants == 3, 'at the top (the cap): the game\'s rules, for its own limit points')
body.jobs[5].level = 31

-- ------------------------------------------------------------ 4. a fall: charged to the record, never a level; a Raise gives back
BotJobExp = function(id, job) return id == 16000020 and body.jobs[job].exp or -1 end
jobs[7][5] = { level = 31, exp = 150 }
body.jobs[5].exp = 150
local r = {}
-- the game takes 200 at the fall: the character goes down to 30 (exp 950); the record pays 150 and keeps its level
body.dead = true
body.vars.expLost = 200
body.jobs[5] = { level = 30, exp = 950 }
r.fell = { zone = 100, x = 0, z = 0 }
R.chargeFall(body, e, r)
check(jobs[7][5].level == 31 and jobs[7][5].exp == 0, 'the fall costs the record its exp (150), never a level')
check(R.rebuild(body) == false and body.jobs[5].level == 30, 'not built while it lies fallen')
-- a Raise gives back 100 of the 200 on the character (950 -> 1050: level 31, exp 50)
body.dead = false
body.vars.expLost = 0
body.jobs[5] = { level = 31, exp = 50 }
R.returnFall(body, e, r.fell.charge)
check(jobs[7][5].level == 31 and jobs[7][5].exp == 100, 'the Raise gives the record back what came back (100), at most what was taken')
body.jobs[5] = { level = 30, exp = 0 }
check(R.rebuild(body) == true and body.jobs[5].level == 31, 'up again: the body is the record\'s level again')

-- ------------------------------------------------------------ 5. perks in memory, never written
dbWrites.levelCap, dbWrites.skill = 0, 0
serverVars[R.SKILLS_VAR] = 1
owner.getLevelCap = function() return 75 end
R.sync(body, owner, e)
R.maxSkills(body)
check(memCap[16000020] == 75 and dbWrites.levelCap == 0, 'the owner\'s level cap is laid over in memory, not written')
check(memSkill['16000020:1'] == 31 * 3 * 10 and dbWrites.skill == 0, 'max skills in memory, not written')
V2BodyEngine = nil
R.sync(body, owner, e)
R.maxSkills(body)
check(dbWrites.levelCap == 1 and dbWrites.skill > 0, 'an older map server (no v2_body.cpp): written, as before')
V2BodyEngine = function() return 1 end
serverVars[R.SKILLS_VAR] = nil

-- ------------------------------------------------------------ 6. twenty switches lose nothing (design 10, step 3)
-- Each round: switch (everyone home), then a stay. Classic: a fight pays the Trust into the same row (squad.lua).
-- New: the body is built from the row, earns a kill, falls now and then and is raised. Every gain and loss is kept in
-- a ledger; at the end the row must be the ledger, the settings untouched and nothing copied under the character id.
local function total(level, exp) return level * NEEDED + exp end
local ledger = total(jobs[7][5].level, jobs[7][5].exp)
owner.vars['SQUAD_RS_7_5'] = 4
owner.vars['SQUAD_POS_7'] = 3
local settingsBefore = {}
for k, v in pairs(owner.vars) do settingsBefore[k] = v end
settingsBefore[R.BODY_VAR] = nil
e.out = 0
local switched = 0
for round = 1, 20 do
    local want = (round % 2 == 1) and 'classic' or 'new'
    if R.setBodyMode(owner, want) then switched = switched + 1 end
    if want == 'classic' then
        if round % 3 == 1 then -- a fight in Classic now and then: the Trust's exp into the row
            AddSquadExp(7, 5, 400, 75)
            ledger = ledger + 400
        end
    else
        e.out = 1
        body.jobs[5] = { level = 20, exp = 0 } -- (whatever the character held: the row decides)
        R.rebuild(body)
        check(body.jobs[5].level == jobs[7][5].level, 'round ' .. round .. ': the body is built at the record\'s level')
        calc(body, mob, {})
        ledger = ledger + 300
        if round % 4 == 0 then -- a fall, then a Raise that gives back half
            local j = jobs[7][5]
            local lost = math.min(120, j.exp)
            body.dead, body.vars.expLost = true, 120
            body.jobs[5] = { level = j.level, exp = 500 }
            local rr = { fell = { zone = 100, x = 0, z = 0 } }
            R.chargeFall(body, e, rr)
            body.dead, body.vars.expLost = false, 0
            body.jobs[5] = { level = j.level, exp = 560 }
            R.returnFall(body, e, rr.fell.charge)
            ledger = ledger - lost + math.min(60, lost)
        end
        e.out = 0
    end
end
check(switched == 20, 'twenty switches, everyone home each time (' .. switched .. ')')
check(total(jobs[7][5].level, jobs[7][5].exp) == ledger, 'the record is the ledger after twenty switches: ' ..
    total(jobs[7][5].level, jobs[7][5].exp) .. ' = ' .. ledger)
check(jobs[7][3].level == 15 and jobs[7][3].exp == 0, 'the support job\'s row is untouched')
local same = true
for k, v in pairs(settingsBefore) do if owner.vars[k] ~= v then same = false end end
for k in pairs(owner.vars) do if k ~= R.BODY_VAR and settingsBefore[k] == nil then same = false end end
check(same, 'every setting is as it was')
local underBody = false
for k in pairs(owner.vars) do if k:find('16000020', 1, true) then underBody = true end end
check(not underBody, 'nothing was copied under the character id')
check(dbWrites.levelCap == 1, 'no level cap written during the rounds (the one write was the older-server case)')

for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end
io.write(string.format('test_v2_body: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
