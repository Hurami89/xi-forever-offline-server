-- (2026-12-30, the squad suggestions) three things a Rule Set takes and what squad.lua hands the engine for them:
--   "Best Threnody for its weakness" (action threnweak, wire kind v),
--   a party role as a condition's subject (of = ROLE_HEALER ..., wire suffix .K .H .M .G .R),
--   the partner a SC_PARTNER_READY condition names (YOU, or a squad mate's plain name).
-- The real squad.lua and squad_rulesets.lua on the stand-ins of test_squad_rule_notes.lua (its first section), and the real
-- gambits_squad.lua for the rule line.
--   luajit test_squad_sugg_gambits_1230.lua <server folder>      (LUA_PATH=<server folder>/?.lua;; when run from elsewhere)
local here = (arg[0] or ''):match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_rule_notes.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ 1%. a Stock set') or base:find('\n%-%- %-+ 1%. a Stock set'), 'test_squad_rule_notes.lua: the first section was not found')
local body = [==[
local function problemsOf(rule, job)
    local list = R.setProblems({ format = R.SET_FORMAT, version = R.VERSION, id = 'x', name = 'X', job = job or 'BRD', num = 1, rules = { rule } })
    return table.concat(list or {}, ' / ')
end

local function installed(id, job, rules)
    local set = { name = 'x', job = 'BRD', num = 3, rules = rules }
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
                seen[v[1] .. '=' .. v[2]] = true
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

-- ---------------------------------------------------------------- 1. Best Threnody for its weakness
local thren = { target = 'TARGET', cond = { 'ALWAYS' }, action = { 'threnweak' } }
check(R.ACTION_KINDS.threnweak == false, 'the action threnweak (no name)')
check(problemsOf(thren):find('needs the updated map server (xi_map, 2026-12-30)', 1, true) ~= nil, 'an older map server: refused with the reason - ' .. problemsOf(thren))
SquadThrenodyEngine = function() return 1 end
check(R.threnodyReady(), 'the marker is seen')
check(problemsOf(thren) == '', 'Enemy: Always -> Best Threnody is taken - ' .. problemsOf(thren))
check(problemsOf({ target = 'ENEMY_ADD', cond = { 'ALWAYS' }, action = { 'threnweak' } }) == '', 'on an add too')
check(problemsOf({ target = 'SELF', cond = { 'ALWAYS' }, action = { 'threnweak' } }):find('is for the enemy or an add', 1, true) ~= nil, 'not on the mate itself')
check(problemsOf({ target = 'PARTY', cond = { 'ALWAYS' }, action = { 'threnweak' } }) ~= '', 'not on the party')
check(R.GEAR_SET_ACTIONS.threnweak and R.GEAR_START_ACTIONS.threnweak, 'a song: a gear set and a start set go with it')
check(ai.s.THRENODY_MOB_WEAKNESS == 22, 'the number of G_SELECT (gambits_container.h) - ' .. tostring(ai.s.THRENODY_MOB_WEAKNESS))
check(R.unusableReason({ target = 'TARGET', cond = { 'ALWAYS' }, action = { 'threnweak' } }, { job = xi.job.WHM, level = 75, subJob = 0, subLevel = 0, owner = owner }) == nil,
    'another job: the rule stays in (the engine finds no Threnody to sing and goes on)')
do
    local t = installed(401, xi.job.BRD, { thren })
    check(#t.gambits == 1, 'the rule went in - ' .. #t.gambits)
    local a = t.gambits[1] and t.gambits[1].action or {}
    check(a[1] == ai.r.MA and a[2] == ai.s.THRENODY_MOB_WEAKNESS and a[3] == 0, 'as { MA, THRENODY_MOB_WEAKNESS, 0 }')
    check(t.gambits[1] and t.gambits[1].target == ai.t.TARGET, 'on the enemy')
end

do
    local savedSelect = ai.s.THRENODY_MOB_WEAKNESS
    ai.s.THRENODY_MOB_WEAKNESS = nil
    local t = installed(402, xi.job.BRD, { thren })
    check(#t.gambits == 0, 'a scripts folder without the select: the rule is left out, nothing else is cast in its place')
    ai.s.THRENODY_MOB_WEAKNESS = savedSelect
end

-- ---------------------------------------------------------------- 2. a party role as the subject
local healerMp = { target = 'PARTY', conds = { { 'HPP_LT', 50 }, { 'MPP_LT', 35, of = 'ROLE_HEALER' } }, action = { 'family', 'CURE' } }
check(R.SUBJECTS.ROLE_TANK == 5 and R.SUBJECTS.ROLE_HEALER == 6 and R.SUBJECTS.ROLE_MELEE == 7 and R.SUBJECTS.ROLE_MAGE == 8 and R.SUBJECTS.ROLE_RANGED == 9,
    'the numbers of squad_cond_subject.h')
check(ai.subject.ROLE_TANK == 5 and ai.subject.ROLE_HEALER == 6 and ai.subject.ROLE_MELEE == 7 and ai.subject.ROLE_MAGE == 8 and ai.subject.ROLE_RANGED == 9,
    'and of scripts/globals/gambits.lua')
check(R.SUBJECTS.TARGET == 0 and R.SUBJECTS.SELF == 1 and R.SUBJECTS.ENEMY == 2 and R.SUBJECTS.ENEMY_TARGET == 3 and R.SUBJECTS.PET == 4, 'the old subjects keep their numbers')
check(problemsOf(healerMp, 'WHM'):find('a condition about a party role (ROLE_HEALER) needs the updated map server', 1, true) ~= nil,
    'an older map server: refused with the reason - ' .. problemsOf(healerMp, 'WHM'))
SquadRoleSubjectEngine = function() return 1 end
check(R.roleSubjectReady(), 'the marker is seen')
check(problemsOf(healerMp, 'WHM') == '', '"Party: HP < 50% and Healer: MP < 35% -> Cure" is taken - ' .. problemsOf(healerMp, 'WHM'))
for role in pairs(R.ROLE_SUBJECTS) do
    local rule = { target = 'SELF', conds = { { 'HPP_LT', 60, of = role } }, action = { 'family', 'CURE' } }
    check(problemsOf(rule, 'WHM') == '', role .. ' is taken - ' .. problemsOf(rule, 'WHM'))
end

check(problemsOf({ target = 'SELF', conds = { { 'HPP_LT', 60, of = 'ROLE_BARD' } }, action = { 'family', 'CURE' } }, 'WHM') ~= '', 'a role that does not exist is refused')
check(problemsOf({ target = 'SELF', conds = { { 'SC_PARTNER_READY', of = 'ROLE_TANK' } }, action = { 'family', 'CURE' } }, 'WHM'):find('does not read a subject', 1, true) ~= nil,
    'a condition that reads no subject takes no role either')
check(problemsOf({ target = 'SELF', cond = { 'HPP_LT', 60, of = 'ROLE_TANK' }, action = { 'family', 'CURE' } }, 'WHM'):find('goes in conds', 1, true) ~= nil,
    'a role needs the conds shape, as every subject')
check(R.needsConds({ { 'MPP_LT', 35, of = 'ROLE_HEALER' } }) == true, 'R.needsConds: a role subject is the new shape')
check(R.subjectId(ai.c.MPP_LT, 'ROLE_HEALER') == ai.c.MPP_LT + 6 * 0x1000, 'the engine id: condition + 6 * 0x1000')
do
    local t = installed(403, xi.job.WHM, { healerMp })
    check(#t.gambits == 1, 'the rule went in - ' .. #t.gambits)
    local seen = condsOf(t)
    check(seen[(ai.c.MPP_LT + 6 * 0x1000) .. '=35'], 'the Healer\'s MP as MPP_LT + ROLE_HEALER')
    check(seen[ai.c.HPP_LT .. '=50'], 'the target\'s HP as it was')
    check(t.gambits[1] and t.gambits[1].target == ai.t.PARTY, 'the action stays on the rule\'s own target')
end

-- ---------------------------------------------------------------- 3. the skillchain partner a rule names
local function partnerRule(value)
    return { on = true, target = 'SELF', cond = { 'TP_GTE', 1000 }, cond2 = { 'SC_PARTNER_READY', value }, action = { 'ws', 'BEST' } }
end

check(problemsOf(partnerRule(nil), 'WAR') == '', 'no partner: as before - ' .. problemsOf(partnerRule(nil), 'WAR'))
check(problemsOf(partnerRule('YOU'), 'WAR'):find('with a partner needs the updated map server (xi_map, 2026-12-30)', 1, true) ~= nil,
    'an older map server: a partner is refused with the reason - ' .. problemsOf(partnerRule('YOU'), 'WAR'))
SquadScPartnerEngine = function() return 1 end
check(R.scPartnerReady(), 'the marker is seen')
check(problemsOf(partnerRule('YOU'), 'WAR') == '', 'YOU is taken - ' .. problemsOf(partnerRule('YOU'), 'WAR'))
check(problemsOf(partnerRule('VOLKER'), 'WAR') == '', 'a mate\'s plain name is taken - ' .. problemsOf(partnerRule('VOLKER'), 'WAR'))
check(problemsOf(partnerRule('Volker'), 'WAR') ~= '', 'a name that is not plain is refused')
check(problemsOf(partnerRule(12), 'WAR') ~= '', 'a number is refused')
check(problemsOf(partnerRule({ name = 'VOLKER' }), 'WAR') ~= '', 'a table is refused')
check(R.CONDITIONS.SC_PARTNER_READY == 'none' and R.SUBJECTLESS.SC_PARTNER_READY == true, 'the catalog still lists it without a value (older editors)')
check(R.partnerArg(nil) == 0 and R.partnerArg('') == 0 and R.partnerArg(0) == 0, 'nobody named: 0 = anyone')
check(R.partnerArg('YOU') == 1, 'YOU: 1 (squad_enemy_name.h PartnerYou)')
check(R.partnerArg('VOLKER') == R.nameHash('VOLKER') and R.partnerArg('VOLKER') > 1, 'a name: its hash (squad_enemy_name.h HashName)')
check(R.partnerArg('Volker') == nil and R.partnerArg(7) == nil, 'anything else: no partner')
check(R.nameHash(R.plainName('Chain 2')) == R.nameHash('CHAIN_2'), 'a mate\'s name is written plainly first')
do
    local t = installed(404, xi.job.WAR, { partnerRule(nil) })
    check(#t.gambits == 1 and condsOf(t)[ai.c.SC_PARTNER_READY .. '=0'], 'into the engine with nobody named: 0')
    t = installed(405, xi.job.WAR, { partnerRule('YOU') })
    check(#t.gambits == 1 and condsOf(t)[ai.c.SC_PARTNER_READY .. '=1'], 'YOU: 1')
    t = installed(406, xi.job.WAR, { partnerRule('VOLKER') })
    check(#t.gambits == 1 and condsOf(t)[ai.c.SC_PARTNER_READY .. '=' .. R.nameHash('VOLKER')], 'a name: its hash')
    SquadScPartnerEngine = nil
    t = installed(407, xi.job.WAR, { partnerRule('VOLKER') })
    check(#t.gambits == 0, 'an older map server: a rule with a partner is left out, not run as "anyone"')
    t = installed(408, xi.job.WAR, { partnerRule(nil) })
    check(#t.gambits == 1, 'and one without a partner still runs there')
    SquadScPartnerEngine = function() return 1 end
end

-- ---------------------------------------------------------------- 4. the rule line (gambits_squad.lua)
local G = dofile(SERVER .. '/modules/custom/lua/gambits_squad.lua')
local function round(rule, label)
    local line = G.encodeRule(rule, 1)
    local back, why = G.decodeRule(line or '', 1)
    check(line ~= nil and back ~= nil, label .. ': carried and read back - ' .. tostring(line) .. ' ' .. tostring(why))
    check(back ~= nil and G.encodeRule(back, 1) == line, label .. ': the same line again')
    return line, back
end

local line, back = round({ id = 'r1', on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'threnweak' } }, 'threnweak')
check(line == '1,TARGET,ALWAYS,,,,v,,', 'kind v, no name - ' .. tostring(line))
check(back and back.action[1] == 'threnweak' and #back.action == 1, 'back as { threnweak }')
check(G.decodeRule('1,TARGET,ALWAYS,,,,v,FIRE,', 1) == nil, 'kind v takes no name')

line, back = round({ id = 'r1', on = true, target = 'PARTY', conds = { { 'HPP_LT', 50 }, { 'MPP_LT', 35, of = 'ROLE_HEALER' } }, action = { 'family', 'CURE' } }, 'a role subject')
check(line and line:find(',MPP_LT.H,35,', 1, true) ~= nil, 'the Healer as ".H" - ' .. tostring(line))
check(back and back.conds and back.conds[2].of == 'ROLE_HEALER' and back.conds[2][2] == 35 and back.conds[1].of == nil, 'back as of = ROLE_HEALER')
for letter, role in pairs({ K = 'ROLE_TANK', H = 'ROLE_HEALER', M = 'ROLE_MELEE', G = 'ROLE_MAGE', R = 'ROLE_RANGED' }) do
    local l, b = round({ id = 'r1', on = true, target = 'SELF', conds = { { 'TP_LT', 500 }, { 'HPP_LT', 40, of = role, orPrev = true } }, action = { 'family', 'CURE' } }, role)
    check(l and l:find(',HPP_LT.' .. letter .. 'O,40,', 1, true) ~= nil and b and b.conds[2].of == role and b.conds[2].orPrev == true, role .. ' as ".' .. letter .. '", with "or" too - ' .. tostring(l))
end

for _, old in ipairs({ { 'S', 'SELF' }, { 'E', 'ENEMY' }, { 'T', 'ENEMY_TARGET' }, { 'P', 'PET' } }) do
    local b = G.decodeRule('1,SELF,HPP_LT.' .. old[1] .. ',40,,,f,CURE,,,,,,,,', 1)
    check(b ~= nil and b.conds ~= nil and b.conds[1].of == old[2], 'the old subject .' .. old[1] .. ' reads as before')
end

do
    local b = G.decodeRule('1,SELF,HPP_LT.Z,40,,,f,CURE,,,,,,,,', 1)
    check(b == nil or (b.cond and b.cond[1] == 'HPP_LT.Z') or (b.conds and b.conds[1][1] == 'HPP_LT.Z'), 'an unknown letter is no subject (the name is then refused as unknown)')
end

line, back = round(partnerRule('YOU'), 'a partner: you')
check(line and line:find(',SC_PARTNER_READY,YOU,', 1, true) ~= nil, 'the partner in the value field - ' .. tostring(line))
check(back and back.cond2 and back.cond2[1] == 'SC_PARTNER_READY' and back.cond2[2] == 'YOU', 'back as { SC_PARTNER_READY, YOU }')
line, back = round(partnerRule('CHAIN_2'), 'a partner: a mate')
check(back and back.cond2 and back.cond2[2] == 'CHAIN_2', 'back with the mate\'s name')
line, back = round(partnerRule(nil), 'no partner')
check(line and line:find(',SC_PARTNER_READY,,', 1, true) ~= nil and back and back.cond2 and back.cond2[2] == nil, 'no partner: the line of before - ' .. tostring(line))

-- ---------------------------------------------------------------- 5. one named member as the subject (2026-12-31)
local function memberRule(of, orPrev)
    return { id = 'r1', on = true, target = 'SELF', conds = { { 'TP_GTE', 100 }, { 'MPP_LT', 35, of = of, orPrev = orPrev } }, action = { 'ja', 'CONVERT' } }
end

-- the conditions handed to the engine with three numbers: "id=arg=who"
local function whoOf(t)
    local seen = {}
    local function walk(v)
        if type(v) == 'table' then
            if type(v[1]) == 'number' and type(v[2]) == 'number' and v[3] ~= nil then
                seen[v[1] .. '=' .. v[2] .. '=' .. tostring(v[3])] = true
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

check(R.MEMBER_SUBJECT == 10 and ai.subject.MEMBER == 10 and R.SUBJECTS.MEMBER == nil, 'the number of squad_cond_subject.h Member; not a plain subject word')
check(R.memberOf('NAME_KUPIPI') == 'KUPIPI' and R.memberOf('NAME_YOU') == 'YOU' and R.memberOf('NAME_CHAIN_2') == 'CHAIN_2', 'of = NAME_ and the plain name')
check(R.memberOf('NAME_') == nil and R.memberOf('NAME_Kupipi') == nil and R.memberOf('NAME_12') == nil and R.memberOf('SELF') == nil and R.memberOf('ROLE_HEALER') == nil
    and R.memberOf(nil) == nil and R.memberOf(7) == nil and R.memberOf('KUPIPI') == nil, 'anything else names no member')
check(R.memberArg('NAME_YOU') == 1, 'you: 1 (squad_enemy_name.h PartnerYou)')
check(R.memberArg('NAME_KUPIPI') == R.nameHash('KUPIPI') and R.memberArg('NAME_KUPIPI') > 1, 'a name: its hash')
check(R.memberArg('SELF') == nil and R.memberArg('NAME_') == nil, 'no member: no number')
check(R.subjectId(ai.c.MPP_LT, 'NAME_KUPIPI') == ai.c.MPP_LT + 10 * 0x1000 and R.subjectId(ai.c.MPP_LT, 'NAME_YOU') == ai.c.MPP_LT + 10 * 0x1000, 'the engine id: condition + 10 * 0x1000')
check(R.subjectId(ai.c.MPP_LT, 'SELF') == ai.c.MPP_LT + 0x1000 and R.subjectId(ai.c.MPP_LT, nil) == ai.c.MPP_LT, 'the other subjects as before')
check(R.needsConds({ { 'MPP_LT', 35, of = 'NAME_KUPIPI' } }) == true, 'R.needsConds: a named member is the new shape')
check(problemsOf(memberRule('NAME_KUPIPI'), 'RDM'):find('a condition about a named member (NAME_KUPIPI) needs the updated map server (xi_map, 2026-12-31)', 1, true) ~= nil,
    'an older map server: refused with the reason - ' .. problemsOf(memberRule('NAME_KUPIPI'), 'RDM'))
do
    -- an older map server and a set that was saved before: the rule is left out, never run on somebody else
    local t = installed(409, xi.job.RDM, { memberRule('NAME_KUPIPI') })
    check(#t.gambits == 0, 'an older map server: the rule is left out - ' .. #t.gambits)
end

SquadMemberSubjectEngine = function() return 1 end
check(R.memberSubjectReady(), 'the marker is seen')
check(problemsOf(memberRule('NAME_KUPIPI'), 'RDM') == '', '"Kupipi: MP < 35% -> Convert" is taken - ' .. problemsOf(memberRule('NAME_KUPIPI'), 'RDM'))
check(problemsOf(memberRule('NAME_YOU'), 'RDM') == '', 'you is taken - ' .. problemsOf(memberRule('NAME_YOU'), 'RDM'))
check(problemsOf(memberRule('NAME_KUPIPI', true), 'RDM') == '', 'joined by "or" too')
check(problemsOf(memberRule('NAME_Kupipi'), 'RDM') ~= '' and problemsOf(memberRule('NAME_'), 'RDM') ~= '' and problemsOf(memberRule('KUPIPI'), 'RDM') ~= '',
    'a name that is not plain, no name and a bare name are refused')
check(problemsOf({ target = 'SELF', conds = { { 'SC_PARTNER_READY', of = 'NAME_KUPIPI' } }, action = { 'ja', 'CONVERT' } }, 'RDM'):find('does not read a subject', 1, true) ~= nil,
    'a condition that reads no subject takes no member either')
check(problemsOf({ target = 'SELF', cond = { 'MPP_LT', 35, of = 'NAME_KUPIPI' }, action = { 'ja', 'CONVERT' } }, 'RDM'):find('goes in conds', 1, true) ~= nil,
    'a named member needs the conds shape, as every subject')
check(problemsOf({ target = 'SELF', conds = { { 'MPP_LT', 35, of = 'NAME_KUPIPI', who = 'VOLKER' } }, action = { 'ja', 'CONVERT' } }, 'RDM') ~= '', 'no other key beside it')
do
    local t = installed(410, xi.job.RDM, { memberRule('NAME_KUPIPI') })
    check(#t.gambits == 1, 'the rule went in - ' .. #t.gambits)
    check(whoOf(t)[(ai.c.MPP_LT + 10 * 0x1000) .. '=35=' .. R.nameHash('KUPIPI')], 'Kupipi\'s MP as { MPP_LT + 10 * 0x1000, 35, the name\'s hash }')
    check(condsOf(t)[ai.c.TP_GTE .. '=100'], 'the other condition as it was')
    check(t.gambits[1] and t.gambits[1].target == ai.t.SELF, 'the action stays on the rule\'s own target')
    t = installed(411, xi.job.RDM, { memberRule('NAME_YOU') })
    check(#t.gambits == 1 and whoOf(t)[(ai.c.MPP_LT + 10 * 0x1000) .. '=35=1'], 'you: the third number is 1')
    -- alone in its rule it still goes in a list: a bare condition is read with two numbers only (lua_base_entity.cpp addGambit)
    t = installed(412, xi.job.RDM, { { on = true, target = 'SELF', conds = { { 'MPP_LT', 35, of = 'NAME_KUPIPI' } }, action = { 'ja', 'CONVERT' } } })
    local only = t.gambits[1] and t.gambits[1].condition or {}
    check(#t.gambits == 1 and type(only[1]) == 'table' and only[1][3] == R.nameHash('KUPIPI') and only[1][1] == ai.c.MPP_LT + 10 * 0x1000,
        'a rule with only that condition: a list of one, the three numbers inside')
    t = installed(413, xi.job.RDM, { memberRule('NAME_KUPIPI', true) })
    check(#t.gambits == 1 and whoOf(t)[(ai.c.MPP_LT + 10 * 0x1000) .. '=35=' .. R.nameHash('KUPIPI')], 'in an "or" group the third number goes along')
    t = installed(414, xi.job.RDM, { { on = true, target = 'SELF', conds = { { 'MPP_LT', 35, of = 'SELF' } }, action = { 'ja', 'CONVERT' } } })
    check(#t.gambits == 1 and next(whoOf(t)) == nil, 'another subject gets no third number')
end

line, back = round(memberRule('NAME_KUPIPI'), 'a named member')
check(line and line:find(',MPP_LT.N-KUPIPI,35,', 1, true) ~= nil, 'the member as ".N-KUPIPI" - ' .. tostring(line))
check(back and back.conds and back.conds[2].of == 'NAME_KUPIPI' and back.conds[2][2] == 35 and back.conds[1].of == nil, 'back as of = NAME_KUPIPI')
line, back = round(memberRule('NAME_YOU'), 'a named member: you')
check(line and line:find(',MPP_LT.N-YOU,35,', 1, true) ~= nil and back and back.conds[2].of == 'NAME_YOU', 'you as ".N-YOU" - ' .. tostring(line))
line, back = round(memberRule('NAME_CHAIN_2', true), 'a named member with "or"')
check(line and line:find(',MPP_LT.NO-CHAIN_2,35,', 1, true) ~= nil and back and back.conds[2].of == 'NAME_CHAIN_2' and back.conds[2].orPrev == true,
    'with "or": ".NO-CHAIN_2" - ' .. tostring(line))
check(G.encodeRule(memberRule('NAME_Kupipi'), 1) == nil and G.encodeRule(memberRule('NAME_'), 1) == nil, 'a name that is not plain is not carried')
do
    local b = G.decodeRule('1,SELF,MPP_LT.N,35,,,j,CONVERT,,,,,,,,', 1)
    check(b == nil or (b.cond and b.cond.of == nil and b.cond[1] == 'MPP_LT.N'), '".N" without a name is no subject (the name is then refused as unknown)')
    b = G.decodeRule('1,SELF,MPP_LT.N-,35,,,j,CONVERT,,,,,,,,', 1)
    check(b == nil or (b.cond and b.cond.of == nil and b.cond[1] == 'MPP_LT.N-'), '".N-" without a name neither')
    b = G.decodeRule('1,SELF,MPP_LT.H-KUPIPI,35,,,j,CONVERT,,,,,,,,', 1)
    check(b == nil or (b.cond and b.cond.of == nil and b.cond[1] == 'MPP_LT.H-KUPIPI'), 'a name after another letter neither')
end

check(tostring(G.capsMore2()):find('namesubj1', 1, true) ~= nil, 'the capability word namesubj1 - ' .. tostring(G.capsMore2()))
SquadMemberSubjectEngine = nil
check(tostring(G.capsMore2()):find('namesubj1', 1, true) == nil, 'not on an older map server')
check(G.decodeRule('1,SELF,MPP_LT.N-KUPIPI,35,,,j,CONVERT,,,,,,,,', 1) ~= nil
    and problemsOf(G.decodeRule('1,SELF,MPP_LT.N-KUPIPI,35,,,j,CONVERT,,,,,,,,', 1), 'RDM'):find('needs the updated map server', 1, true) ~= nil,
    'an older map server: the line is read, the save is refused with the reason')

local caps = tostring(G.capsMore2())
check(caps:find('thren1', 1, true) ~= nil and caps:find('rolesubj1', 1, true) ~= nil and caps:find('scpartner1', 1, true) ~= nil, 'the three capability words - ' .. caps)
SquadThrenodyEngine, SquadRoleSubjectEngine, SquadScPartnerEngine = nil, nil, nil
caps = tostring(G.capsMore2())
check(caps:find('thren1', 1, true) == nil and caps:find('rolesubj1', 1, true) == nil and caps:find('scpartner1', 1, true) == nil, 'none of them on an older map server - ' .. caps)

realPrint(string.format('%d checks passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
local chunk = assert((loadstring or load)(base:sub(1, cut) .. '\n' .. body, '@test_squad_sugg_gambits_1230.lua'))
chunk(...)
