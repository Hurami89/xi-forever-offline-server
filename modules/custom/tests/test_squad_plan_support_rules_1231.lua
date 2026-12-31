-- (2026-12-31, Discord blitz) the rules that ask the plan (Plan > Support): the target ACTIVE_TANK, the conditions PLAN_HP_LT and
-- PLAN_REGEN, the actions "plansongs" (m) and "planrolls" (o); capability word plansup1. How a rule is checked, sent and put in.
-- The real squad.lua, squad_rulesets.lua and gambits_squad.lua on the stand-ins of test_squad_rule_notes.lua (its first section).
--   luajit test_squad_plan_support_rules_1231.lua <server folder>      (LUA_PATH=<server folder>/?.lua;; when run from elsewhere)
local here = (arg[0] or ''):match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_rule_notes.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ 1%. a Stock set') or base:find('\n%-%- %-+ 1%. a Stock set'), 'test_squad_rule_notes.lua: the first section was not found')
local body = [==[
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

local cure  = { id = 'r1', on = true, target = 'ACTIVE_TANK', cond = { 'PLAN_HP_LT', 70 }, action = { 'family', 'CURE' } }
local regen = { id = 'r2', on = true, target = 'ACTIVE_TANK', cond = { 'PLAN_REGEN' }, cond2 = { 'NOT_STATUS', 'REGEN' }, action = { 'family', 'REGEN' } }
local songs = { id = 'r3', on = true, target = 'SELF', cond = { 'ALWAYS' }, action = { 'plansongs' } }
local rolls = { id = 'r4', on = true, target = 'SELF', cond = { 'MPP_LT', 90 }, action = { 'planrolls' } }
local all = { cure = cure, regen = regen, songs = songs, rolls = rolls }

-- ---------------------------------------------------------------- 1. the numbers, and a server without them
check(ai.t.ACTIVE_TANK == 42 and ai.c.PLAN_HP_LT == 163 and ai.c.PLAN_REGEN == 164, 'the numbers of gambits_container.h')
do
    local seen = {}
    for name, n in pairs(ai.c) do
        check(seen[n] == nil or n < 160, name .. ' shares its number with ' .. tostring(seen[n]))
        seen[n] = name
    end
end

SquadTierCondEngine = SquadTierCondEngine or function() return 1 end
local ally = rawget(xi, 'alliance')
local savedAlly, savedReady, savedTier, savedOn = ally, R.allianceReady, R.tierReady, R.alliancesOn
R.alliancesOn = function() return true end
R.allianceReady, R.tierReady = function() return true end, function() return true end
xi.alliance = { support = { expand = function(kind, mob)
    return kind == 'plansongs' and { { { 'NOT_STATUS', { effect = 'MARCH', tier = 2 } }, { 'spell', 'VICTORY_MARCH' } }, { { 'NOT_STATUS', { effect = 'MINUET', tier = 4 } }, { 'spell', 'VALOR_MINUET_IV' } } } or
        { { { 'NOT_STATUS', 'CHAOS_ROLL' }, { 'ja', 'CHAOS_ROLL' } } }
end } }
check(not R.planReady(), 'no marker: an older map server')
for name, rule in pairs(all) do
    check(problemsOf(rule, 'BRD') ~= '', name .. ' is refused there - ' .. problemsOf(rule, 'BRD'))
end

check(#installed(601, xi.job.WHM, { cure, regen }).gambits == 0, 'and nothing goes in')
SquadPlanSupportEngine = function() return 1 end
check(R.planReady(), 'the marker is seen')

-- ---------------------------------------------------------------- 2. what a set takes and refuses
for name, rule in pairs(all) do
    check(problemsOf(rule, 'BRD') == '', name .. ' is good - ' .. problemsOf(rule, 'BRD'))
    check(R.allianceRow(rule) == true, name .. ' waits while alliances are switched off')
end

local function changed(rule, key, value)
    local copy = {}
    for k, v in pairs(rule) do copy[k] = v end
    copy[key] = value
    return copy
end

for _, target in ipairs({ 'PARTY', 'SELF', 'MAIN_TANK', 'TARGET' }) do
    check(problemsOf(changed(cure, 'target', target)):find('goes with the target ACTIVE_TANK', 1, true) ~= nil, 'the plan\'s HP on ' .. target .. ' is refused')
end

check(problemsOf(changed(cure, 'cond', { 'PLAN_HP_LT', 70, of = 'SELF' })):find('goes with the target ACTIVE_TANK', 1, true) ~= nil, 'or about someone else')
check(problemsOf(changed(cure, 'cond', { 'PLAN_HP_LT', 0 })) ~= '' and problemsOf(changed(cure, 'cond', { 'PLAN_HP_LT' })) ~= '', 'it needs a number of its own, for a plan without one')
check(problemsOf(changed(songs, 'target', 'PARTY'), 'BRD'):find('target SELF', 1, true) ~= nil, 'songs from the plan: the target is Self')
check(problemsOf(changed(cure, 'cond', { 'HPP_LT', 70 })) == '', 'the active tank with an ordinary condition')

-- ---------------------------------------------------------------- 3. into the engine
do
    local t = installed(602, xi.job.WHM, { cure, regen })
    local seen = condsOf(t)
    check(#t.gambits == 2 and t.gambits[1].target == ai.t.ACTIVE_TANK, 'both go in, on the active tank - ' .. #t.gambits)
    check(seen[ai.c.PLAN_HP_LT .. '=70'], 'with the rule\'s own number beside the plan\'s')
    t = installed(603, xi.job.BRD, { songs })
    check(#t.gambits == 2 and t.gambits[1].target == ai.t.PARTY and t.gambits[2].target == ai.t.PARTY, 'songs: one rule for each, for the member that lacks it - ' .. #t.gambits)
    t = installed(604, xi.job.COR, { rolls })
    check(#t.gambits == 1 and t.gambits[1].target == ai.t.PARTY, 'rolls: the same - ' .. #t.gambits)
    check(#installed(605, xi.job.WHM, { songs, rolls }).gambits == 0, 'on a White Mage: neither')
    check(#installed(606, xi.job.BRD, { changed(songs, 'on', false) }).gambits == 0, 'switched off: nothing')
end

do
    local rows = R.expandRules({ cure, rolls, songs }, {})
    check(#rows == 4 and rows[1] == cure, 'the other rules stay as they are, in their places')
    check(rows[2]._row == rolls and rows[2].target == 'PARTY' and rows[2].action[2] == 'CHAOS_ROLL', 'a roll')
    check(rows[2].conds[1][1] == 'MPP_LT' and rows[2].conds[1].of == 'SELF' and rows[2].conds[2][1] == 'NOT_STATUS' and rows[2].conds[2].of == nil,
        'the rule\'s own condition is still about the Corsair, the added one about the member')
    check(rolls.target == 'SELF' and rolls.conds == nil and rolls.cond.of == nil, 'the saved rule is not touched')
    xi.alliance.support.expand = function() return {} end
    check(#R.expandRules({ songs, cure }, {}) == 1, 'a plan without songs: nothing')
    xi.alliance.support.expand = function() error('x') end
    check(#R.expandRules({ songs, cure }, {}) == 1, 'an error there costs that rule alone')
end

-- ---------------------------------------------------------------- 4. the rule line and the capability word
local G = dofile(SERVER .. '/modules/custom/lua/gambits_squad.lua')
local St = dofile(SERVER .. '/modules/custom/lua/squad_rulesets_store.lua')
for name, want in pairs({ cure = '1,ACTIVE_TANK,PLAN_HP_LT,70,', regen = ',PLAN_REGEN,', songs = ',m,', rolls = ',o,' }) do
    local line = G.encodeRule(all[name], 1)
    check(line ~= nil and line:find(want, 1, true) ~= nil and #line <= 120, name .. ': ' .. tostring(line))
    local back, why = G.decodeRule(line or '', 1)
    check(back ~= nil and St.valueText(back) == St.valueText(all[name]), name .. ' comes back as it was - ' .. tostring(why) .. ' ' .. St.valueText(back) .. ' / ' .. St.valueText(all[name]))
end

check(tostring(G.capsMore2()):find('plansup1', 1, true) ~= nil, 'the word plansup1 - ' .. tostring(G.capsMore2()))
SquadPlanSupportEngine = nil
check(tostring(G.capsMore2()):find('plansup1', 1, true) == nil, 'not on an older map server')
xi.alliance, R.allianceReady, R.tierReady, R.alliancesOn = savedAlly, savedReady, savedTier, savedOn

realPrint(string.format('%d checks passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
local chunk = assert((loadstring or load)(base:sub(1, cut) .. '\n' .. body, '@test_squad_plan_support_rules_1231.lua'))
chunk(...)