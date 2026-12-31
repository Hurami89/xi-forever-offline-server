-- Discord #squad-suggestions round (2026-12-30), the small ones: stand-in tests, no game, no server, no database; nothing
-- is written.
--   2  the food and its mode are kept per main job; a job never used eats Auto; a forgotten food leaves the saved jobs too
--      (squad_jobs.lua J.PER_JOB_VARS, J.swapJobSettings, J.forgetJobValue; squad_meals.lua M.forget)
--   3  a job never used starts on the default for Range, Attack, Position and Rest; the Role and the party role stay
--   5  a New mate at the level cap: its limit points and merit points for the Profile (squad_recruit_merits.lua M.sheetLine)
-- (12, one In force chip for an attack on the primary target: test_alliance_plans_commands.lua)
--   luajit test_squad_suggestions_1230.lua <server root>       (run from the server root: squad_meals.lua reads scripts/items)
local SERVER = assert(arg[1], 'usage: test_squad_suggestions_1230.lua <server root>')
local LUA = SERVER .. '/modules/custom/lua'

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function section(n) io.write('\n== ', n, '\n') end
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

package.path = SERVER .. '/?.lua;' .. package.path

local function player(vars)
    local p = { vars = vars or {}, said = {}, writes = 0 }
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v; self.writes = self.writes + 1 end
    function p:printToPlayer(text) self.said[#self.said + 1] = text end
    function p:getGil() return 0 end
    function p:getID() return 77 end
    return p
end

local WHM, BLM, WAR = 3, 4, 1
local J = dofile(LUA .. '/squad_jobs.lua')

-- ================================================================= 3
section('3: a job never used starts on the default')
do
    local has = {}
    for _, v in ipairs(J.PER_JOB_VARS) do has[v] = true end
    check(has.SQUAD_AI_ and has.SQUAD_PROLE_ and has.SQUAD_RANGE_ and has.SQUAD_POS_ and has.SQUAD_AUTOATK_ and has.SQUAD_RESTFIGHT_,
        'the six settings of before are still kept per job')
    check(J.PER_JOB_KEEP.SQUAD_AI_ and J.PER_JOB_KEEP.SQUAD_PROLE_ and not J.PER_JOB_KEEP.SQUAD_RANGE_ and not J.PER_JOB_KEEP.SQUAD_POS_
        and not J.PER_JOB_KEEP.SQUAD_AUTOATK_ and not J.PER_JOB_KEEP.SQUAD_RESTFIGHT_, 'only the Role and the party role stay on a job never used')

    -- (JustiaTIA) a BLM with Attack off, far back, resting below 40 %, becomes a WAR for the first time
    local p = player({ SQUAD_AUTOATK_7 = 2, SQUAD_RESTFIGHT_7 = 40, SQUAD_RANGE_7 = 3, SQUAD_POS_7 = 1, SQUAD_AI_7 = 5, SQUAD_PROLE_7 = 3 })
    check(J.swapJobSettings(p, 7, BLM, WAR) == false, 'BLM -> WAR, never used: nothing loaded')
    check(p.vars.SQUAD_AUTOATK_7 == 0 and p.vars.SQUAD_RESTFIGHT_7 == 0 and p.vars.SQUAD_RANGE_7 == 0 and p.vars.SQUAD_POS_7 == 0,
        'the WAR starts on the default: Attack by job, no rest in fights, Range auto, Position normal')
    check(p.vars.SQUAD_AI_7 == 5 and p.vars.SQUAD_PROLE_7 == 3, 'the Role and the party role stay with the mate, as before')
    check(p.vars.SQUAD_AUTOATK_7_J4 == 3 and p.vars.SQUAD_RESTFIGHT_7_J4 == 41 and p.vars.SQUAD_RANGE_7_J4 == 4 and p.vars.SQUAD_POS_7_J4 == 2,
        'the BLM\'s own choices are saved (stored + 1)')

    p.vars.SQUAD_RANGE_7 = 2 -- (the WAR's own choice)
    check(J.swapJobSettings(p, 7, WAR, BLM) == true, 'back to BLM: its saved values are loaded')
    check(p.vars.SQUAD_AUTOATK_7 == 2 and p.vars.SQUAD_RESTFIGHT_7 == 40 and p.vars.SQUAD_RANGE_7 == 3 and p.vars.SQUAD_POS_7 == 1,
        'BLM: Attack off, Rest 40, far, behind again')
    check(J.swapJobSettings(p, 7, BLM, WAR) == true and p.vars.SQUAD_RANGE_7 == 2 and p.vars.SQUAD_AUTOATK_7 == 0,
        'WAR again: its own Range, and Attack by job kept as its choice (0 saved)')

    -- (2026-12-31, blitz / puresin) the wait before it joins a fight, with its marker
    check(has.SQUAD_DELAY_ and has.SQUAD_DELAYSET_ and not J.PER_JOB_KEEP.SQUAD_DELAY_, 'the delay is kept per job')
    local w = player({ SQUAD_DELAY_7 = 6, SQUAD_DELAYSET_7 = 1 })
    J.swapJobSettings(w, 7, BLM, WAR)
    check(w.vars.SQUAD_DELAY_7 == 0 and w.vars.SQUAD_DELAYSET_7 == 0, 'a WAR never used waits as its job does, not the BLM\'s 6 s')
    w.vars.SQUAD_DELAYSET_7 = 1 -- (the WAR's own choice: 0 s)
    J.swapJobSettings(w, 7, WAR, BLM)
    check(w.vars.SQUAD_DELAY_7 == 6 and w.vars.SQUAD_DELAYSET_7 == 1, 'back to BLM: 6 s')
    J.swapJobSettings(w, 7, BLM, WAR)
    check(w.vars.SQUAD_DELAY_7 == 0 and w.vars.SQUAD_DELAYSET_7 == 1, 'WAR: its chosen 0 s, still marked as chosen')

    -- a mate on the defaults: the first change writes no value that is already 0
    local q = player({})
    J.swapJobSettings(q, 9, WHM, BLM)
    check(q.vars.SQUAD_RANGE_9 == nil and q.vars.SQUAD_FOOD_9 == nil, 'nothing to reset: the per-mate vars are not written')

    local src = readAll(LUA .. '/squad_jobs.lua')
    check(src:find('A job without saved\n-- values keeps what the mate has', 1, true) == nil, 'the comment of 2026-11-29 no longer says a new job keeps the values')
end

-- ================================================================= 2
section('2: food per job')
do
    local has = {}
    for _, v in ipairs(J.PER_JOB_VARS) do has[v] = true end
    check(has.SQUAD_FOOD_ and has.SQUAD_FOODM_, 'the food and its mode are kept per job')

    local p = player({ SQUAD_FOOD_7 = 5149, SQUAD_FOODM_7 = 1 })
    J.swapJobSettings(p, 7, WHM, WAR)
    check(p.vars.SQUAD_FOOD_7 == 0 and p.vars.SQUAD_FOODM_7 == 0, 'a job with no saved choice eats Auto (its own pick), mode back to the first')
    check(p.vars.SQUAD_FOOD_7_J3 == 5150 and p.vars.SQUAD_FOODM_7_J3 == 2, 'the WHM\'s food and mode are saved')
    p.vars.SQUAD_FOOD_7 = 4271 -- (the WAR is told to eat something else)
    J.swapJobSettings(p, 7, WAR, WHM)
    check(p.vars.SQUAD_FOOD_7 == 5149 and p.vars.SQUAD_FOODM_7 == 1, 'back to WHM: its food and mode')
    J.swapJobSettings(p, 7, WHM, WAR)
    check(p.vars.SQUAD_FOOD_7 == 4271 and p.vars.SQUAD_FOODM_7 == 0, 'WAR: its own food')

    -- a preset changes the job first and sets its food after (squad_presets.lua P.call): the preset's food wins
    local presets = readAll(LUA .. '/squad_presets.lua')
    local jobAt = presets:find("xi.squad.command(player, 'job', slot, deps.jobNames[m.mjob])", 1, true)
    local foodAt = presets:find('meals.set(player, mate, m.food, meal)', 1, true)
    check(jobAt ~= nil and foodAt ~= nil and jobAt < foodAt, 'squad_presets.lua: the job is changed before the preset\'s food is set')
    local q = player({ SQUAD_FOOD_7 = 5149 })
    J.swapJobSettings(q, 7, WHM, WAR)            -- (the job command)
    if q:getCharVar('SQUAD_FOOD_7') ~= 4271 then -- (P.call: only when it differs)
        q:setCharVar('SQUAD_FOOD_7', 4271)
    end
    check(q.vars.SQUAD_FOOD_7 == 4271, 'a preset\'s food is the mate\'s after the job change')

    -- forget: the saved choices of the other jobs go too
    xi = { msg = { channel = { SYSTEM_3 = 1 } } }
    GetReadOnlyItem = function(id)
        local names = { [4271] = 'rice_dumpling', [5149] = 'fish_mithkabob' }
        return { getName = function() return names[id] end }
    end
    package.loaded['modules/custom/lua/squad_bags'] = { mode = function() return false end }
    package.loaded['modules/custom/lua/squad_jobs'] = J
    local M = dofile(LUA .. '/squad_meals.lua')
    local squad = { { id = 11, slot = 1, name = 'Aria' }, { id = 12, slot = 2, name = 'Bram' } }
    local deps = { say = function() end, trusts = {} }
    local f = player({ SQUAD_FOODX_1 = 4271, SQUAD_FOODD_4271 = 1800, SQUAD_FOODX_2 = 5149, SQUAD_FOODD_5149 = 1800,
        SQUAD_FOOD_11 = 4271,                           -- Aria eats the other food now ...
        SQUAD_FOOD_11_J3 = 5150, SQUAD_FOOD_11_J4 = 4272, -- ... her WHM was told Fish Mithkabob, her BLM Rice Dumpling
        SQUAD_FOOD_12 = 5149, SQUAD_FOOD_12_J1 = 5150, SQUAD_FOOD_12_J22 = 5150 })
    local ok, words = M.forget(f, squad, 'fish mithkabob', deps)
    check(ok == true, 'forget: done')
    check(f.vars.SQUAD_FOOD_11 == 4271 and f.vars.SQUAD_FOOD_11_J4 == 4272, 'forget: another food stays, active and saved')
    check(f.vars.SQUAD_FOOD_11_J3 == 0, 'forget: the saved choice of a job that is not the active one is cleared')
    check(f.vars.SQUAD_FOOD_12 == 0 and f.vars.SQUAD_FOOD_12_J1 == 0 and f.vars.SQUAD_FOOD_12_J22 == 0,
        'forget: the active choice and every saved one of the second mate (job 22 too)')
    check(words:find('Bram', 1, true) ~= nil and words:find('Aria', 1, true) == nil, 'forget: only the mate whose active food it was is named')
    J.swapJobSettings(f, 11, BLM, WHM)
    check(f.vars.SQUAD_FOOD_11 == 0, 'the WHM that was told to eat the forgotten food eats Auto')

    -- level 3 (squad bags): the bag decides, nothing is cleared, as for the active choice
    package.loaded['modules/custom/lua/squad_bags'] = { mode = function() return true end }
    local M3 = dofile(LUA .. '/squad_meals.lua')
    local g = player({ SQUAD_FOODX_1 = 5149, SQUAD_FOODD_5149 = 1800, SQUAD_FOOD_11 = 5149, SQUAD_FOOD_11_J4 = 5150 })
    M3.forget(g, squad, '5149', deps)
    check(g.vars.SQUAD_FOOD_11 == 5149 and g.vars.SQUAD_FOOD_11_J4 == 5150, 'level 3: the choices stay, active and saved')
    package.loaded['modules/custom/lua/squad_bags'] = nil
    package.loaded['modules/custom/lua/squad_jobs'] = nil

    -- a deleted mate leaves nothing
    local d = player({ SQUAD_FOOD_7 = 5149, SQUAD_FOODM_7 = 1, SQUAD_FOOD_7_J3 = 5150, SQUAD_FOODM_7_J22 = 2, SQUAD_RANGE_7_J1 = 3,
        SQUAD_FOOD_8 = 4271 })
    J.clearJobSettings(d, 7)
    local left = 0
    for k, v in pairs(d.vars) do
        if k:find('_7', 1, true) and v ~= 0 then left = left + 1 end
    end
    check(left == 0 and d.vars.SQUAD_FOOD_8 == 4271, 'a deleted mate: its food, mode and their per-job values are gone, another mate\'s stay')

    local sq = readAll(LUA .. '/squad.lua')
    check(sq:find("require('modules/custom/lua/squad_jobs').clearJobSettings(player, mate.id)", 1, true) ~= nil, 'squad.lua: delete still clears the per-job values')
    check(readAll(LUA .. '/squad_meals.lua'):find('zz_local_casual_squad_food', 1, true) == nil, 'nothing of the local module is used')
end

-- ================================================================= 5
section('5: limit points and merit points of a New mate at the level cap')
do
    local realRequire, realOpen = require, io.open
    require = function() end
    xi = { merit = { MAX_MERIT = 0x44 }, settings = { map = { MAX_MERIT_POINTS = 30 } }, recruits = {} }
    BotLimitPoints, BotMeritMode = nil, nil
    dofile(LUA .. '/squad_recruit_merits.lua')
    require = realRequire
    local M, R = xi.recruits.merits, xi.recruits
    M.SHEET_PATH = 'no-such-folder/sheet.txt'

    local function body(id, points, extra)
        local b = {}
        function b:getID() return id end
        function b:getMeritCount() return points end
        function b:getMerit() return extra or 0 end
        return b
    end

    local owner, mate = player({}), { id = 4, slot = 2, name = 'Aria' }
    check(M.sheetLine(owner, mate, body(900, 3)) == nil, 'a map server without BotLimitPoints: no line (the menu keeps "max level")')

    BotLimitPoints = function(id) return id == 900 and 6420 or -1 end
    BotMeritMode = function(id) return id == 900 end
    check(M.sheetLine(owner, mate, body(900, 3)) == 'squadsheet:lp|6420|10000|3|30|1', 'out, earning limit points: ' .. tostring(M.sheetLine(owner, mate, body(900, 3))))
    BotMeritMode = function() return false end
    check(M.sheetLine(owner, mate, body(900, 3, 5)) == 'squadsheet:lp|6420|10000|3|35|0', 'out, in EXP mode, 5 upgrades of Max merits: the most is 35')
    BotMeritMode = nil
    check(M.sheetLine(owner, mate, body(900, 3)) == 'squadsheet:lp|6420|10000|3|30|-1', 'no BotMeritMode: mode not known')
    check(M.sheetLine(owner, mate, body(901, 3)) == nil, 'a character that is no bot character (limit points -1): no line')

    -- away: what its sheet last knew (the sheet file, read once), found by its card
    check(M.sheetLine(owner, mate, nil) == nil, 'away, no recruits module answers: no line')
    R.of = function(ownerId) return ownerId == 77 and { 900, 902 } or {} end
    R.mateOf = function(id) return ({ [900] = 9, [902] = 4 })[id] end
    io.open = function(path, mode)
        if path ~= M.SHEET_PATH then return realOpen(path, mode) end
        local text = 'R|902|77|Aria|WHM|75|7|30|1234|1|0|1000\nR|900|77|Bram|WAR|75|1|30|50|0|0|1000\nE|2\n'
        return { read = function() return text end, close = function() end }
    end
    check(M.sheetLine(owner, mate, nil) == 'squadsheet:lp|1234|10000|7|30|1', 'away: the values its sheet last had: ' .. tostring(M.sheetLine(owner, mate, nil)))
    check(M.sheetLine(owner, { id = 5, slot = 3, name = 'Classic' }, nil) == nil, 'away, a mate with no character (Classic): no line')
    io.open = realOpen

    local sq = readAll(LUA .. '/squad.lua')
    local expAt = sq:find("say(player, string.format('squadsheet:exp|%s|%d|%d|%d'", 1, true)
    local lpAt = sq:find('xi.recruits.merits.sheetLine(player, mate, live)', 1, true)
    check(expAt ~= nil and lpAt ~= nil and lpAt > expAt and lpAt - expAt < 900, 'squad.lua: the lp line follows the exp line of !squad sheet')
    check(sq:find('if needed == 0 and ownLevel >= MAX_LEVEL and (live == nil or liveBody) then', 1, true) ~= nil,
        'squad.lua: only at the level cap, and never read from a Classic mate (a Trust)')
    BotLimitPoints, BotMeritMode = nil, nil

    -- the lighter Profile (squad_owned.lua, "!squadown sheet | live"): the lp line moves, so it is no part of the kept sheet
    -- (its stamp), and it is the last word of the live line
    local owned = readAll(LUA .. '/squad_owned.lua')
    local a = assert(owned:find('L.LIVE = {', 1, true))
    local b = assert(owned:find('\nlocal command = {}', a, true))
    local L = {}
    assert((loadstring or load)('local L = ...\n' .. owned:sub(a, b), '=squad_owned sheet'))(L)
    local function lines(lp)
        local out = { 'squadsheet:slot|1', 'squadsheet:hdr|Aria|WHM|75|BLM|37|auto|balanced|Hume|15', 'squadsheet:job|WHM|75',
            'squadsheet:exp|WHM|75|0|0' }
        out[#out + 1] = lp
        for _, l in ipairs({ 'vital|HP|900|1000', 'stat|STR|50', 'combat|Attack|300', 'haste|gear|500', 'eq|0|Main|staff|17', 'end' }) do
            out[#out + 1] = 'squadsheet:' .. l
        end
        return out
    end
    local none, some, more = L.sheetParts(lines(nil)), L.sheetParts(lines('squadsheet:lp|6420|10000|3|30|1')), L.sheetParts(lines('squadsheet:lp|6421|10000|3|30|1'))
    check(none.stamp == some.stamp and some.stamp == more.stamp and #none.kept == #some.kept, 'the kept sheet and its stamp do not change with the limit points')
    check(L.liveLine(some.live) == 'exp=WHM/75/0/0;HP=900/1000;STR=50;Attack=300;haste gear=500;lp=6420/10000/3/30/1',
        'the live line ends with lp=...: ' .. L.liveLine(some.live))
    check(L.liveLine(none.live) == 'exp=WHM/75/0/0;HP=900/1000;STR=50;Attack=300;haste gear=500', 'without the line the live line is as before')
end

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
