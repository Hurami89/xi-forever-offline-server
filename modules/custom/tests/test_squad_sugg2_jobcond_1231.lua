-- (2026-12-31, Discord blitz) the conditions "Main job is ..." and "Support job is ...", each with one or more jobs:
--   stored   { 'MAIN_JOB_IN', { jobs = { 'PLD', 'NIN' } } } (each job once, by job id),
--   the rule line's value "J" and the jobs' bits in hexadecimal ("J2080"), capability word jobcond1,
--   the engine's argument a bit per job (1 << job id).
-- The real squad.lua and squad_rulesets.lua on the stand-ins of test_squad_rule_notes.lua (its first section), the real
-- gambits_squad.lua for the rule line and squad_rulesets_store.lua for the file.
--   luajit test_squad_sugg2_jobcond_1231.lua <server folder>      (LUA_PATH=<server folder>/?.lua;; when run from elsewhere)
local here = (arg[0] or ''):match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_rule_notes.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ 1%. a Stock set') or base:find('\n%-%- %-+ 1%. a Stock set'), 'test_squad_rule_notes.lua: the first section was not found')
local body = [==[
local ALL = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local function problemsOf(rule, job)
    local list = R.setProblems({ format = R.SET_FORMAT, version = R.VERSION, id = 'x', name = 'X', job = job or 'WHM', num = 1, rules = { rule } })
    return table.concat(list or {}, ' / ')
end

local function installed(id, job, rules)
    local set = { name = 'x', job = 'WHM', num = 3, rules = rules }
    local t = entity(xi.objType.TRUST, { id = id, level = 75, job = job, name = 'Mate' })
    t.master = owner
    t:setLocalVar('SQUAD_ID', 7)
    local saved = R.forMob
    R.forMob = function()
        return { num = 3, name = set.name, job = set.job, total = #set.rules, rules = R.usableRules(set, { job = job, level = 75, subJob = 0, subLevel = 0, owner = owner }) }
    end
    local ok, err = pcall(H.squadSpawn, t)
    R.forMob = saved
    check(ok, 'squadSpawn runs - ' .. tostring(err))
    return t
end

local function condsOf(t)
    local seen = {}
    local function walk(v)
        if type(v) == 'table' then
            if type(v[1]) == 'number' and type(v[2]) == 'number' then
                seen[string.format('%d=%d', v[1], v[2])] = true
            end

            for _, x in pairs(v) do
                walk(x)
            end
        end
    end

    for _, g in ipairs(t.gambits or {}) do
        walk(g.condition)
    end

    return seen
end

local function jobRule(name, jobs, of)
    return { id = 'r1', on = true, target = 'PARTY', conds = { { 'HPP_LT', 70 }, { name, { jobs = jobs }, of = of } }, action = { 'family', 'CURE' } }
end

local main, sub = 'MAIN_JOB_IN', 'SUB_JOB_IN'

-- ---------------------------------------------------------------- 1. the numbers, and an older map server
check(ai.c.MAIN_JOB_IN == 92 and ai.c.SUB_JOB_IN == 93, 'the numbers of gambits_container.h')
for id, job in ipairs(ALL) do
    check(xi.job == nil or xi.job[job] == nil or xi.job[job] == id, job .. ' is job ' .. id)
    check(R.JOB_ORDER[id] == job, job .. ' stands at its id in R.JOB_ORDER')
end

check(R.CONDITIONS[main] == 'jobs' and R.CONDITIONS[sub] == 'jobs' and not R.SUBJECTLESS[main] and not R.SUBJECTLESS[sub], 'two conditions about a subject')
check(not R.jobCondReady(), 'no marker: an older map server')
for _, name in ipairs({ main, sub }) do
    local text = problemsOf(jobRule(name, { 'NIN' }))
    check(text:find(name .. ' needs the updated map server (xi_map, 2026-12-31)', 1, true) ~= nil, 'refused there with the reason - ' .. text)
end

do
    local t = installed(501, xi.job.WHM, { jobRule(main, { 'NIN' }), { target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } } })
    check(#t.gambits == 1 and condsOf(t)[ai.c.HPP_LT .. '=50'], 'and left out of the engine; the other rule goes in - ' .. #t.gambits)
end

SquadJobCondEngine = function() return 1 end
check(R.jobCondReady(), 'the marker is seen')

-- ---------------------------------------------------------------- 2. what a set takes and what it refuses
check(problemsOf(jobRule(main, { 'NIN' })) == '', 'one job - ' .. problemsOf(jobRule(main, { 'NIN' })))
check(problemsOf(jobRule(sub, { 'PLD', 'NIN', 'DRG' })) == '', 'three jobs in their order')
check(problemsOf(jobRule(main, ALL)) == '' and problemsOf(jobRule(sub, ALL)) == '', 'all 22')
SquadRoleSubjectEngine = function() return 1 end
SquadPetRuleEngine = SquadPetRuleEngine or function() return 1 end
SquadRoleCondEngine = SquadRoleCondEngine or function() return 1 end
for of in pairs(R.SUBJECTS) do
    local rule = jobRule(main, { 'NIN' }, of ~= 'TARGET' and of or nil)
    check(problemsOf(rule) == '', 'about ' .. of .. ' - ' .. problemsOf(rule))
end

local function refused(jobs, part, label)
    local text = problemsOf(jobRule(main, jobs))
    check(text:find(part, 1, true) ~= nil, label .. ' - ' .. text)
end

refused({}, 'needs at least one job', 'no job')
refused({ 'NIN', 'NIN' }, 'has the job NIN twice', 'a job twice')
refused({ 'PLD', 'NIN', 'PLD' }, 'has the job PLD twice', 'a job twice, not side by side')
refused({ 'NIN', 'PLD' }, 'another order', 'another order than by job id')
refused({ 'NINJA' }, 'unknown job NINJA', 'an unknown job')
refused({ 'nin' }, 'unknown job nin', 'lower case')
refused({ 13 }, 'unknown job 13', 'a number')
refused({ 'NIN', x = 'PLD' }, 'needs { jobs', 'a list with something else in it')
for _, bad in ipairs({ { 'nothing', nil }, { 'a name', 'NIN' }, { 'a mask', 8192 }, { 'an extra field', { jobs = { 'NIN' }, level = 3 } }, { 'no list', { jobs = 'NIN' } }, { 'an empty table', {} } }) do
    local text = problemsOf({ target = 'PARTY', cond = { main, bad[2] }, action = { 'family', 'CURE' } })
    check(text:find(main .. ' needs { jobs', 1, true) ~= nil, bad[1] .. ' is refused - ' .. text)
end

-- ---------------------------------------------------------------- 3. the engine's argument
check(R.jobsMask({ jobs = { 'WAR' } }) == 2 and R.jobsMask({ jobs = { 'NIN' } }) == 8192 and R.jobsMask({ jobs = { 'RUN' } }) == 4194304, '1 << job id')
check(R.jobsMask({ jobs = ALL }) == 8388606, 'all 22: 0x7FFFFE')
for _, bad in ipairs({ 0, 1, 3, 8388608, 2.5, -2 }) do
    check(R.jobsOfMask(bad) == nil, 'no jobs for the number ' .. bad)
end

do
    local t = installed(502, xi.job.WHM, { jobRule(main, { 'PLD', 'NIN' }) })
    check(#t.gambits == 1 and condsOf(t)[ai.c.MAIN_JOB_IN .. '=8320'], 'into the engine: MAIN_JOB_IN with the bits of PLD and NIN')
    check(t.gambits[1] and t.gambits[1].target == ai.t.PARTY, 'the action stays on the rule\'s own target')
    t = installed(503, xi.job.WHM, { jobRule(sub, ALL, 'ROLE_TANK') })
    check(#t.gambits == 1 and condsOf(t)[(ai.c.SUB_JOB_IN + 5 * 0x1000) .. '=8388606'], 'SUB_JOB_IN about Any Tank, all 22')
    t = installed(504, xi.job.WHM, { jobRule(main, { 'NIN', 'PLD' }) })
    check(#t.gambits == 0, 'a wrong value never goes in as something else')
    -- the example of the suggestion
    t = installed(505, xi.job.WHM, { { target = 'PARTY', conds = { { main, { jobs = { 'PLD', 'NIN' } } }, { sub, { jobs = { 'DRK' } } }, { 'HPP_LT', 70 } }, action = { 'family', 'CURE' } } })
    local seen = condsOf(t)
    check(#t.gambits == 1 and seen[ai.c.MAIN_JOB_IN .. '=8320'] and seen[ai.c.SUB_JOB_IN .. '=256'] and seen[ai.c.HPP_LT .. '=70'], 'main job PLD or NIN, support job DRK, HP below 70 %')
end

-- ---------------------------------------------------------------- 4. the rule line (gambits_squad.lua)
local G = dofile(SERVER .. '/modules/custom/lua/gambits_squad.lua')
local St = dofile(SERVER .. '/modules/custom/lua/squad_rulesets_store.lua')
local function round(rule, want, label)
    local line = G.encodeRule(rule, 1)
    check(line ~= nil and line:find(want, 1, true) ~= nil, label .. ': ' .. tostring(line))
    local back, why = G.decodeRule(line or '', 1)
    check(back ~= nil and St.valueText(back) == St.valueText(rule), label .. ': back exactly as it was - ' .. tostring(why))
    return line
end

round({ id = 'r1', on = true, target = 'PARTY', cond = { main, { jobs = { 'NIN' } } }, action = { 'family', 'CURE' } }, ',MAIN_JOB_IN,J2000,', 'one job, the short form')
round({ id = 'r1', on = true, target = 'PARTY', cond = { 'HPP_LT', 70 }, cond2 = { sub, { jobs = { 'PLD', 'NIN' } } }, action = { 'family', 'CURE' } }, ',SUB_JOB_IN,J2080,', 'the second condition')
round(jobRule(main, { 'WAR', 'RUN' }, 'ENEMY_TARGET'), ',MAIN_JOB_IN.T,J400002,', 'with a subject')
round(jobRule(sub, { 'DRK' }, 'ROLE_TANK'), ',SUB_JOB_IN.K,J100,', 'about a party role')
for id, job in ipairs(ALL) do
    check(St.valueText(G.decodeCount(main, string.format('J%X', 2 ^ id))) == St.valueText({ jobs = { job } }), job .. ' alone')
end

do -- the longest there can be: 22 jobs in two conditions, about roles, joined by "or"
    local rule = { id = 'r1', on = true, target = 'PARTY_LOWEST_HPP', conds = { { 'HPP_LT', 70 }, { main, { jobs = ALL }, of = 'ROLE_HEALER' }, { sub, { jobs = ALL }, of = 'ROLE_HEALER', orPrev = true } }, action = { 'family', 'CURE' } }
    local line = round(rule, ',MAIN_JOB_IN.H,J7FFFFE,', 'all 22 twice')
    check(line and #line <= 120, 'and the rule still fits one line - ' .. #line .. ' bytes')
end

for _, raw in ipairs({ '', 'J', 'J0', 'J1', 'J02000', 'j2000', 'J2000g', 'J800000', 'JFFFFFFFFF', 'J2001', 'NIN', '8192' }) do
    local rule = G.decodeRule('1,PARTY,MAIN_JOB_IN,' .. raw .. ',,,f,CURE,', 1)
    check(rule == nil or problemsOf(rule) ~= '', 'the value "' .. raw .. '" is refused - ' .. (rule and problemsOf(rule) or 'no rule'))
end

check(G.encodeRule(jobRule(main, { 'NIN', 'PLD' }), 1) == nil, 'a hand-written set in another order is not sent as something else ("?", read-only)')
check(G.encodeRule({ on = true, target = 'PARTY', cond = { main, { jobs = { 'NIN' }, x = 1 } }, action = { 'family', 'CURE' } }, 1) == nil, 'nor one with an unknown field')

-- ---------------------------------------------------------------- 5. the saved file
do
    local rules = { jobRule(main, { 'NIN' }), jobRule(sub, ALL, 'ENEMY_TARGET') }
    local text = St.serialize({ format = 'xifo-ruleset-store', version = 1, sets = { { num = 1, job = 'WHM', name = 'X', rules = rules } } })
    local read = assert((loadstring or load)(text))()
    check(St.valueText(read.sets[1].rules) == St.valueText(rules), 'written and read again: the same rules')
    check(St.rev(read.sets[1]) == St.rev({ num = 1, job = 'WHM', name = 'X', rules = rules }), 'and the same revision')
end

-- ---------------------------------------------------------------- 6. the capability word and the lists of an older editor
check(tostring(G.capsMore2()):find('jobcond1', 1, true) ~= nil, 'the word jobcond1 - ' .. tostring(G.capsMore2()))
do
    local source = assert(io.open(SERVER .. '/modules/custom/lua/gambits_squad.lua', 'rb'))
    local text = source:read('*a')
    source:close()
    check(text:find("spec == 'jobs'", 1, true) == nil, 'the conditions are in no catalog list (cat / catm)')
end

SquadJobCondEngine = nil
check(tostring(G.capsMore2()):find('jobcond1', 1, true) == nil, 'not on an older map server')
do
    local saved = ai.c.MAIN_JOB_IN
    SquadJobCondEngine = function() return 1 end
    ai.c.MAIN_JOB_IN, ai.c.SUB_JOB_IN = nil, nil
    check(tostring(G.capsMore2()):find('jobcond1', 1, true) == nil, 'nor with an older scripts folder')
    check(problemsOf(jobRule(main, { 'NIN' })) ~= '', 'which refuses the condition - ' .. problemsOf(jobRule(main, { 'NIN' })))
    local t = installed(506, xi.job.WHM, { jobRule(main, { 'NIN' }) })
    check(#t.gambits == 0, 'and puts nothing in')
    ai.c.MAIN_JOB_IN, ai.c.SUB_JOB_IN = saved, saved + 1
end

-- ---------------------------------------------------------------- 7. a bot on the older Lua rules (bots_party.lua)
do
    local source = assert(io.open(SERVER .. '/modules/custom/lua/bots_party.lua', 'rb'))
    local text = source:read('*a'):gsub('\r\n', '\n')
    source:close()
    local at = assert(text:find('\nlocal function one%('))
    local stop = assert(text:find('\nend\n', at))
    local one = assert((loadstring or load)('local subjectOf, hasTop = ...\n' .. text:sub(at, stop + 4) .. 'return one'))(function(kind, who) return kind, who, false end)
    local function member(kind, mjob, sjob)
        return { getObjType = function() return kind end, getMainJob = function() return mjob end, getSubJob = function() return sjob end }
    end
    local function holds(cond, jobs, who) return one({ cond, R.jobsMask({ jobs = jobs }) }, who, {}) end
    check(holds(ai.c.MAIN_JOB_IN, { 'PLD', 'NIN' }, member(xi.objType.PC, 13, 8)) and not holds(ai.c.MAIN_JOB_IN, { 'PLD', 'DRK' }, member(xi.objType.PC, 13, 8)), 'the main job')
    check(holds(ai.c.SUB_JOB_IN, { 'DRK' }, member(xi.objType.TRUST, 13, 8)) and not holds(ai.c.SUB_JOB_IN, { 'NIN' }, member(xi.objType.TRUST, 13, 8)), 'the support job')
    check(not holds(ai.c.SUB_JOB_IN, ALL, member(xi.objType.PC, 13, 0)), 'no support job: false')
    for _, kind in ipairs({ 'MOB', 'PET', 'NPC' }) do
        xi.objType[kind] = xi.objType[kind] or -#kind - string.byte(kind)
        check(not holds(ai.c.MAIN_JOB_IN, ALL, member(xi.objType[kind], 13, 8)), 'a monster, a pet and an NPC: false')
    end
end

realPrint(string.format('%d checks passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
local chunk = assert((loadstring or load)(base:sub(1, cut) .. '\n' .. body, '@test_squad_sugg2_jobcond_1231.lua'))
chunk(...)
