-- Gambits-only plan, phase 2: the Stock Rule Sets as the default behaviour (squad_default_sets.lua, squad_rulesets.lua
-- R.stockSet / R.stockFor / R.forMob, squad.lua squadSpawn / xi.squad.profileFor), and N4 / N9 (Role, Mode and the switches
-- are gone; the party roles decide the camp's healers and the second weapon).
--
--   luajit test_squad_stock_sets.lua <server folder> [<report.md>]
--
-- With a second argument it also writes the COMPARISON of every Stock set with the built-in job lists (jobs[...].ja /
-- magic) for each job at levels 1 / 30 / 50 / 75 with the common sub jobs: a list of differences for the owner to approve,
-- not a pass / fail ("identical" is not the goal: the Stock sets were reviewed job by job). The real squad.lua,
-- squad_rulesets.lua, squad_jobs.lua and gambits.lua run on stand-ins; the engine (C++) does not.
local SERVER, REPORT = assert(arg[1], 'usage: test_squad_stock_sets.lua <server folder> [<report.md>]'), arg[2]
local LUA = SERVER .. '/modules/custom/lua'
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end
local function has(text, needle) return text:find(needle, 1, true) ~= nil end

local realPrint, LOG = print, {}
print = function(...)
    local parts = {}
    for i = 1, select('#', ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    LOG[#LOG + 1] = table.concat(parts, '\t')
end

-- ---------------------------------------------------------------- the server bits squad.lua needs, with its real names
dofile(SERVER .. '/scripts/globals/gambits.lua')
xi = { module = { registerCommand = function() end }, objType = { PC = 1, TRUST = 2, MOB = 3 },
       animation = { NONE = 0, ATTACK = 1, HEALING = 33 }, settings = { map = { EXP_RATE = 1 }, main = {} } }
setmetatable(xi, { __index = function(t, k) local v = setmetatable({}, { __index = function() return 0 end }) rawset(t, k, v) return v end })
dofile(SERVER .. '/scripts/enum/effect.codegen.lua')
dofile(SERVER .. '/scripts/enum/mob_mod.codegen.lua')
dofile(SERVER .. '/scripts/enum/magic.lua')
dofile(SERVER .. '/scripts/enum/job_ability.lua')
-- (2026-12-11) the Phoenix update moved enums into generated files (xi.magic.spellFamily, xi.magic.spell ...): every
-- scripts/enum/*.codegen.lua is loaded, so the rule build finds them (before, squadSpawn stopped at squad.lua's spellFamily)
do
    local dir = (SERVER .. '/scripts/enum'):gsub('/', package.config:sub(1, 1))
    local listing = io.popen(package.config:sub(1, 1) == '\\' and ('dir /b "' .. dir .. '\\*.codegen.lua" 2>nul') or ('ls -1 "' .. dir .. '" 2>/dev/null'))
    for name in listing:lines() do
        if name:match('%.codegen%.lua$') then
            local chunk = loadfile(SERVER .. '/scripts/enum/' .. name)
            if chunk then
                pcall(chunk)
            end
        end
    end

    listing:close()
end
xi.trust = { movementType = { NO_MOVE = -1, NON_COMBAT = -2, MELEE = 0, MID_RANGE = 6, LONG_RANGE = 12 } }
xi.ecosystem = { DRAGON = 9, UNDEAD = 18, ARCANA = 3 }
xi.immunity = setmetatable({}, { __index = function(_, k) return type(k) == 'string' and 1 or nil end })
xi.job = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12, NIN = 13,
           DRG = 14, SMN = 15, BLU = 16, COR = 17, PUP = 18 }
for _, e in ipairs({ 'SquadCondSubjectEngine', 'SquadEcosystemEngine', 'SquadNotEcoEngine', 'SquadHealerEngine', 'SquadRoleCondEngine',
                     'SquadRoleNotEngine', 'SquadLogicEngine', 'SquadRoleFilterEngine', 'SquadCorEngine', 'SquadPactEngine',
                     'SquadItemEngine', 'SquadAlsoOocEngine', 'SquadStatusTierEngine', 'SquadJobExpansionEngine',
                     'SquadDmgTakeEngine', 'SquadFeedbackEngine', 'SquadPartyCountHp', 'SquadGambitsBatchEngine',
                     'SquadWsRuleEngine', 'SquadPetRuleEngine', 'SquadWsOnlyRulesEngine' }) do
    _G[e] = function() return 1 end
end
SquadOwnerMerit = function() return 0 end
GetSystemTime = os.time
GetAbility = function(id) return { id = id } end
Module = { new = function() return { addOverride = function() end } end }
package.preload['modules/module_utils'] = function() return true end
for _, name in ipairs({ 'squad_starter_gear', 'squad_rulesets', 'squad_ability_rules', 'squad_ja_jobs_data', 'squad_jobs',
                        'squad_default_sets', 'squad_summoner' }) do
    package.preload['modules/custom/lua/' .. name] = function() return dofile(LUA .. '/' .. name .. '.lua') end
end
package.preload['modules/custom/lua/squad_rulesets_data'] = function() error("module 'modules/custom/lua/squad_rulesets_data' not found") end
GetSquad = function() return {} end
SetSquadEquip, UnlockSquadItem = function() end, function() end
GetSquadItemInfo = function() return { valid = false } end
BuildStarterGear = function() return {} end
GetSquadUnlocks = function() return {} end

__SQUAD_TEST = {}
assert(loadfile(LUA .. '/squad.lua'))()
local H = assert(__SQUAD_TEST.hooks, 'squad.lua without test hooks')
local R = require('modules/custom/lua/squad_rulesets')
local J = require('modules/custom/lua/squad_jobs')
local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }

-- ---------------------------------------------------------------- 1. the data file
local data = dofile(LUA .. '/squad_default_sets.lua')
check(type(data) == 'table' and data.format == 'xifo-default-sets' and data.version == 1, 'squad_default_sets.lua: format and version')
for id, job in ipairs(JOBS) do
    local entry = data.sets[job]
    check(type(entry) == 'table' and type(entry.name) == 'string' and entry.name:find('^Stock ') and #entry.rules >= 1 and #entry.rules <= R.MAX_RULES,
          job .. ': a Stock set with 1-' .. R.MAX_RULES .. ' rules')
    local set = R.stockSet(id)
    check(set ~= nil and set.stock == true and set.num == 0 and set.id == 'stock.' .. job and set.job == job, job .. ': R.stockSet gives the set (num 0, id stock.' .. job .. ')')
    check(set ~= nil and #set.rules == #entry.rules, job .. ': every rule passes the Rule Set checks of today\'s map server ('
          .. tostring(set and #set.rules) .. ' of ' .. #entry.rules .. ')')
    local seen = {}
    for i, rule in ipairs(entry.rules) do
        check(rule.id == 'r' .. i and not seen[rule.id], job .. ' rule ' .. i .. ': id r' .. i)
        seen[rule.id] = true
    end
end

check(R.stockSet(19) == nil and R.stockSet('SCH') == nil, 'no Stock set for a job a squad mate cannot have')
do
    -- an older map server (no ecosystem conditions): only the rules it cannot read are left out, never the whole set
    local saved = SquadNotEcoEngine
    SquadNotEcoEngine = nil
    local drk = R.stockSet('DRK')
    check(drk ~= nil and #drk.rules == #data.sets.DRK.rules - 1, 'an older map server: Stock Dark Knight loses only its Drain row (not undead)')
    SquadNotEcoEngine = saved
end

-- ---------------------------------------------------------------- 2. what a member can use
local function m(job, level, sub, subLevel) return { job = xi.job[job], level = level, subJob = sub and xi.job[sub] or 0, subLevel = subLevel or 0 } end
local function names(set) local out = {} for _, r in ipairs(set.rules) do out[#out + 1] = r.action[2] or r.action[1] end return table.concat(out, ' ') end
do
    local war1 = R.stockFor(m('WAR', 1))
    check(war1 ~= nil and names(war1) == 'BEST BEST BEST UTSUSEMI', 'a level 1 WAR: the weapon skill rows, no ability yet (the Utsusemi row stays: spells are the engine\'s check) - ' .. names(war1))
    local war75 = R.stockFor(m('WAR', 75))
    check(names(war75) == 'BEST BEST BEST PROVOKE PROVOKE BERSERK WARCRY AGGRESSOR UTSUSEMI', 'a level 75 WAR: the weapon skill rows and every Warrior row - ' .. names(war75))
    local thf = R.stockFor(m('THF', 40, 'WAR', 20))
    check(names(thf) == 'SNEAK_ATTACK TRICK_ATTACK BEST BEST BEST STEAL MUG BERSERK UTSUSEMI', 'THF 40 / WAR 20: Sneak and Trick Attack before the weapon skill rows, then Steal, Mug, Berserk (Warcry needs 35) - ' .. names(thf))
    local bst, dropped = R.stockFor(m('BST', 30))
    -- (2026-12-08) three rows left out: the /WAR abilities and the /THF Sneak Attack row
    check(bst ~= nil and dropped == 3 and names(bst) == 'CALL FIGHT REWARD BEST BEST BEST CURE UTSUSEMI',
          'a BST without a sub job: its pet and weapon skill rows; the /WAR abilities are left out - ' .. names(bst))
    local whm = R.stockFor(m('WHM', 30))
    check(whm.rules[1].action[1] == 'ws' and whm.rules[2].action[1] ~= 'ws', 'a White Mage: one weapon skill row (1000 TP), then its own rules')
    local pup = R.stockFor(m('PUP', 30))
    check(names(pup):find('^CALL FIGHT REPAIR MANEUVER BEST BEST BEST') ~= nil and pup.rules[1].ooc == true,
          'a Puppetmaster: call (also out of combat), deploy, repair, maneuver, then weapon skills - ' .. names(pup))
    local drg = R.stockFor(m('DRG', 30))
    check(names(drg):find('^CALL SPIRIT_LINK BEST BEST BEST') ~= nil, 'a Dragoon 30: call the wyvern, Spirit Link, then weapon skills - ' .. names(drg))
    check(not names(R.stockFor(m('DRG', 20))):find('SPIRIT_LINK'), 'a Dragoon 20: no Spirit Link yet (level 25)')
    -- an older map server (no pet / weapon skill rows): those rows are left out, the rest of the set stays
    local savedPet, savedWs, savedOnly = SquadPetRuleEngine, SquadWsRuleEngine, SquadWsOnlyRulesEngine
    SquadPetRuleEngine, SquadWsRuleEngine, SquadWsOnlyRulesEngine = nil, nil, nil
    check(names(R.stockFor(m('BST', 30))) == 'CURE UTSUSEMI' and names(R.stockFor(m('WAR', 75))) == 'PROVOKE PROVOKE BERSERK WARCRY AGGRESSOR UTSUSEMI',
          'an older map server: the pet and weapon skill rows are left out (the squad then keeps doing both itself)')
    SquadPetRuleEngine, SquadWsRuleEngine, SquadWsOnlyRulesEngine = savedPet, savedWs, savedOnly
    -- (owner, 2026-12-07, second round) no Stock set holds a "ranged attack out of melee reach" row (r79 had one): the
    -- condition stays for a player's own rules
    for _, job in ipairs(JOBS) do
        local n = 0
        for _, rule in ipairs(data.sets[job].rules) do
            if type(rule.cond) == 'table' and rule.cond[1] == 'NOT_IN_MELEE_REACH' then n = n + 1 end
        end
        check(n == 0, job .. ': no ranged attack row out of melee reach in its Stock set')
    end
    local reachRule = { target = 'TARGET', cond = { 'NOT_IN_MELEE_REACH' }, action = { 'ranged' }, retry = 3 }
    check(#R.ruleProblems(reachRule) == 0, 'a rule of your own may use the melee reach condition')
    SquadWsOnlyRulesEngine = nil
    check(has(table.concat(R.ruleProblems(reachRule), ';'), 'updated map server'), 'a map server without the condition refuses it, with the reason')
    SquadWsOnlyRulesEngine = savedOnly
    check(has(table.concat(R.setProblems({ format = R.SET_FORMAT, version = R.VERSION, num = 1, id = 'x.y', name = 'x', job = 'WAR',
              rules = { { target = 'TARGET', cond = { 'IN_MELEE_REACH', of = 'SELF' }, action = { 'ranged' } } } }), ';'), 'does not read a subject'),
          'the melee reach conditions take no subject')
    -- (owner, 2026-12-07, second round) auto-attack is the mate's own setting (!squad autoattack), not a set's
    check(SQUAD_SWITCHES.autoAttack(0, xi.job.WAR) == true and SQUAD_SWITCHES.autoAttack(0, xi.job.BLM) == false and SQUAD_SWITCHES.autoAttack(0, xi.job.RNG) == false
          and SQUAD_SWITCHES.autoAttack(1, xi.job.BLM) == true and SQUAD_SWITCHES.autoAttack(2, xi.job.WAR) == false,
          'auto-attack: by its job a Black Mage and a Ranger do not attack; On and Off decide for any job')
    check(R.autoAttack == nil and R.stockSet('BLM').attack == nil and #R.setProblems({ format = R.SET_FORMAT, version = R.VERSION, num = 1, id = 'x.y', name = 'x',
              job = 'WAR', attack = false, rules = { { target = 'SELF', cond = { 'ALWAYS' }, action = { 'ja', 'BERSERK' } } } }) == 0,
          'a Rule Set has no attack setting any more; one saved on r79 is still read (the key is ignored)')
    check(R.stockFor(m('SCH', 30)) == nil, 'no Stock set: nil (the caller keeps the built-in path)')
end

-- ---------------------------------------------------------------- 3. the call: R.forMob and squadSpawn
local function entity(kind, opts)
    local e = { kind = kind, vars = {}, cv = {}, level = opts.level or 1, id = opts.id or 100, printed = {}, mobMods = {}, gambits = {}, mods = {} }
    function e:getObjType() return self.kind end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.cv[k] or 0 end
    function e:setCharVar(k, v) self.cv[k] = v end
    function e:getMainLvl() return self.level end
    function e:getMainJob() return opts.job or 1 end
    function e:getSubJob() return opts.sub or 0 end
    function e:getSubLvl() return opts.subLevel or 0 end
    function e:getID() return self.id end
    function e:getName() return opts.name or 'Tester' end
    function e:getPacketName() return opts.name or 'Tester' end
    function e:getMaster() return self.master end
    function e:printToPlayer(text) self.printed[#self.printed + 1] = text end
    function e:isAlive() return true end
    function e:getMobMod(id) return self.mobMods[id] or 0 end
    function e:setMobMod(id, v) if id ~= nil then self.mobMods[id] = v end end
    function e:addMod(id, v) self.mods[#self.mods + 1] = { id, v } end
    function e:addGambit(target, condition, action, retry)
        self.gambits[#self.gambits + 1] = { target = target, condition = condition, action = action, retry = retry }
    end
    function e:setAutoAttackEnabled(on) self.autoAttack = on end
    function e:getPartyWithTrusts() return {} end
    return setmetatable(e, { __index = function() return function() return 0 end end })
end
local owner = entity(xi.objType.PC, { level = 75, id = 4, name = 'Owner' })
local function call(job, level, sub, subLevel, mateId)
    local t = entity(xi.objType.TRUST, { level = level, job = xi.job[job], sub = sub and xi.job[sub] or 0, subLevel = subLevel or 0, name = 'Mate' })
    t.master = owner
    t:setLocalVar('SQUAD_ID', mateId or 7)
    local okSpawn, err = pcall(H.squadSpawn, t)
    check(okSpawn, job .. ' ' .. level .. ': squadSpawn runs - ' .. tostring(err))
    return t
end
local function jaCount(t, name)
    local n = 0
    for _, g in ipairs(t.gambits) do
        if g.action[1] == ai.r.JA and g.action[3] == xi.ja[name] then n = n + 1 end
    end

    return n
end

do
    local war = call('WAR', 75)
    check(war:getLocalVar('SQUAD_RS_STOCK') == 1 and war:getLocalVar('SQUAD_RS_LIVE') == 0 and war:getLocalVar('SQUAD_RS_MARK') == 1,
          'a mate with no Rule Set: marked as running the Stock set')
    local wsRows = 0
    for _, g in ipairs(war.gambits) do wsRows = wsRows + (g.action[1] == ai.r.WS and 1 or 0) end
    check(jaCount(war, 'PROVOKE') == 2 and jaCount(war, 'BERSERK') == 1 and jaCount(war, 'AGGRESSOR') == 1 and #war.gambits == 9,
          'a WAR 75 gets the nine Stock Warrior rules (' .. #war.gambits .. ')')
    local shots = 0
    for _, g in ipairs(war.gambits) do shots = shots + (g.action[1] == ai.r.RATTACK and 1 or 0) end
    check(shots == 0, 'no ranged attack rule is added for a mate with a set (its Rule Set decides)')
    check(war:getLocalVar('SQUAD_WS_BYRULES') == 1 and war:getLocalVar('SQUAD_HAS_SET') == 1 and rawget(war, 'autoAttack') == nil,
          'a mate with a set: weapon skills only by its rules (SQUAD_WS_BYRULES), marked as having a set; a Warrior keeps its normal attacks')
    check(wsRows == 3 and war.gambits[1].action[1] == ai.r.WS and war.gambits[1].action[2] == ai.s.HIGHEST and war:getLocalVar('SQUAD_WS_RULES') == 3
          and war:getLocalVar('SQUAD_PET_RULES') == 0, '2b: three weapon skill rows come first (best), counted on the mate (SQUAD_WS_RULES)')
    -- 2c: a Beastmaster's pet rows
    local bstMate = call('BST', 40, nil, nil, 11)
    local petRows = {}
    for _, g in ipairs(bstMate.gambits) do if g.action[1] == ai.r.PET then petRows[#petRows + 1] = g.action[3] end end
    check(table.concat(petRows, ',') == '1,2,4' and bstMate:getLocalVar('SQUAD_PET_RULES') == 3,
          '2c: a Beastmaster gets Call, Fight and Reward as rules (' .. table.concat(petRows, ',') .. '), counted on the mate (SQUAD_PET_RULES)')
    local reward = nil
    for _, g in ipairs(bstMate.gambits) do if g.action[1] == ai.r.PET and g.action[3] == ai.pet.REWARD then reward = g end end
    check(reward ~= nil and reward.retry == 90 and reward.condition[1] == ai.c.HPP_LT + ai.subject.PET * ai.SUBJECT_STEP and reward.condition[2] == 50,
          '2c: Reward reads the pet\'s HP (the subject PET), below 50 %, at most every 90 s')
    local status = R.liveStatus(owner, { id = 7, mjob = 1, slot = 1 }, war, { byNum = {}, byId = {}, list = {}, problems = {} })
    check(status.state == 'job' and status.stock == true and status.liveName == 'Stock Warrior', 'the live status names the Stock set (state stays "job" for an older menu) - '
          .. tostring(status.state) .. ' / ' .. tostring(status.liveName))
    local line = R.panelLine(owner, { id = 7, mjob = 1, slot = 1 }, war, { byNum = {}, byId = {}, list = {}, problems = {} })
    check(line == 'rs|1|job|-|0|Stock Warrior|0|-|0|0|WAR', 'the menu line carries the name: ' .. tostring(line))

    -- the Black Mage: no hidden bonus, and still no auto-attack and no moving (its stance)
    local blm = call('BLM', 75)
    check(#blm.mods == 0 and blm.autoAttack == false and blm.mobMods[xi.mobMod.TRUST_DISTANCE] == xi.trust.movementType.NO_MOVE,
          'a Black Mage: the stance stays (no auto-attack, no moving), the magic bonus is gone')

    -- the Thief: its set holds Sneak / Trick Attack, so the set decides when (the squad's own tick does not)
    local thf = call('THF', 40)
    check(jaCount(thf, 'SNEAK_ATTACK') == 1 and jaCount(thf, 'TRICK_ATTACK') == 1 and thf:getLocalVar('SQUAD_SATA_MANAGED') == 1,
          'a Thief: Sneak / Trick Attack are rules of its Stock set (managed by the set)')
    -- (owner, 2026-12-07: SATA with the weapon skill) they ask for 1000 TP, so the weapon skill is paired with them
    check(thf:getLocalVar('SQUAD_SATA_WSHOLD') == 1 and thf.gambits[1].action[1] == ai.r.JA and thf.gambits[1].action[3] == xi.ja.SNEAK_ATTACK
          and thf.gambits[3].action[1] == ai.r.WS, 'a Thief: Sneak Attack first, paired with the weapon skill (SQUAD_SATA_WSHOLD), then the weapon skill rows')
    local pairSrc = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    check(has(pairSrc, 'if (WeaponSkillsByRules() ? RuleWeaponSkillNow(true) : TryTrustSkill())') and has(pairSrc, 'return POwner->health.tp >= 1000 && RuleWeaponSkillNow(false);')
          and has(pairSrc, '(!WeaponSkillsByRules() || AbilityRuleHolds(static_cast<uint16>(id)))'),
          'gambits_container.cpp: the SA/TA pairing asks the weapon skill rules (would it go, use it after the ability, wait only for an ability a rule can use)')

    -- a Rule Set chosen but gone: the Stock set, and the player is told
    owner.cv[R.varName(8, 3)] = 42
    owner.printed = {}
    local whm = call('WHM', 50, nil, nil, 8)
    check(whm:getLocalVar('SQUAD_RS_STOCK') == 1 and whm:getLocalVar('SQUAD_RS_FB') == R.LIVE_FB.GONE and #whm.gambits > 5
          and has(table.concat(owner.printed, '\n'), 'so it uses the Stock set'), 'a chosen set that is gone: the Stock set, said so')
    owner.cv[R.varName(8, 3)] = nil
end

-- pets wholly in Gambits (owner, 2026-12-07): with a set, only its pet commands move the pet
do
    local bst = call('BST', 40, nil, nil, 21)
    check(bst:getLocalVar('SQUAD_PET_BYRULES') == 1, 'a mate with a set (the Stock set): its pet follows the set\'s pet commands only')
    local savedPet = SquadPetRuleEngine
    SquadPetRuleEngine = nil
    local old = call('BST', 40, nil, nil, 22)
    check(old:getLocalVar('SQUAD_PET_BYRULES') == 0 and old:getLocalVar('SQUAD_PET_RULES') == 0,
          'an older map server (no pet commands): the squad\'s own pet loop keeps the pet, as before')
    SquadPetRuleEngine = savedPet
    -- a Rule Set of the player's own without a pet command: no pet, and the player is told why
    package.preload['modules/custom/lua/squad_rulesets_data'] = function()
        return { format = 'xifo-ruleset-store', version = 1, sets = { { format = 'xifo-ruleset', version = 1, num = 7, id = 'user.bst.plain', name = 'Plain BST',
            job = 'BST', rules = { { id = 'r1', on = true, target = 'SELF', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } } } } } }
    end
    owner.cv[R.varName(23, 9)] = 7
    owner.printed = {}
    local plain = call('BST', 40, 'WHM', 20, 23)
    check(plain:getLocalVar('SQUAD_RS_LIVE') == 7 and plain:getLocalVar('SQUAD_PET_BYRULES') == 1 and plain:getLocalVar('SQUAD_PET_RULES') == 0
          and has(table.concat(owner.printed, '\n'), 'has no pet command, so it calls no pet'),
          'a set of the player\'s own with no pet command: no pet, said once at the call')
    -- (weapon skills only by rules) the same set has no weapon skill rule either
    check(plain:getLocalVar('SQUAD_WS_BYRULES') == 1 and plain:getLocalVar('SQUAD_WS_RULES') == 0
          and has(table.concat(owner.printed, '\n'), 'has no weapon skill rule, so it uses no weapon skills'),
          'a set with no weapon skill rule: no weapon skills (SQUAD_WS_BYRULES), said once at the call')
    local savedOnly = SquadWsOnlyRulesEngine
    SquadWsOnlyRulesEngine = nil
    owner.printed = {}
    local oldWs = call('BST', 40, 'WHM', 20, 23)
    check(oldWs:getLocalVar('SQUAD_WS_BYRULES') == 0 and not has(table.concat(owner.printed, '\n'), 'no weapon skill rule'),
          'a map server without it: the automatic weapon skills stay for a set without a weapon skill rule')
    SquadWsOnlyRulesEngine = savedOnly
    -- (second round) auto-attack is the mate's setting: it only decides the swings and never moves the mate
    owner.cv['SQUAD_AUTOATK_24'] = 2
    owner.cv['SQUAD_AUTOATK_25'] = 1
    local back = call('WAR', 40, nil, nil, 24)
    check(back.autoAttack == false and (back.mobMods[xi.mobMod.TRUST_DISTANCE] or 0) == 0,
          'a Warrior with Auto-attack off: no swings, and it is not moved (still melee distance: Range alone decides that)')
    local meleeBlm = call('BLM', 40, nil, nil, 25)
    check(rawget(meleeBlm, 'autoAttack') == nil and meleeBlm.mobMods[xi.mobMod.TRUST_DISTANCE] == xi.trust.movementType.NO_MOVE,
          'a Black Mage with Auto-attack on: it swings; its distance is still its job\'s (Range auto)')
    owner.cv['SQUAD_AUTOATK_24'], owner.cv['SQUAD_AUTOATK_25'] = nil, nil
    local atkSrc = readAll(LUA .. '/squad.lua')
    check(has(atkSrc, "elseif action == 'autoattack' or action == 'aa' then") and has(atkSrc, "squadpanel:atk|%d|%d") and has(atkSrc, ".. ',autoattack'") and has(atkSrc, "and ',wsrules' or ''")
          and not has(atkSrc, 'if not usesAttack or not hasBit(switches, SW_BIT.melee) then'),
          'squad.lua: !squad autoattack, the atk line and the cap word; the stand-back for attacks off is gone')
    owner.cv[R.varName(23, 9)] = nil
    package.preload['modules/custom/lua/squad_rulesets_data'] = function() error("module 'modules/custom/lua/squad_rulesets_data' not found") end
    local src = readAll(LUA .. '/squad.lua')
    local tick = src:sub(assert(src:find('petTick = function(mob)', 1, true)), assert(src:find('xi.squad.petRule.call = function(mob, opts)', 1, true)))
    check(has(tick, "if mob:getLocalVar('SQUAD_PET_BYRULES') == 1 then\n            return") , 'squad.lua: the pet loop decides nothing for a mate whose set decides')
    local pup = readAll(LUA .. '/squad_puppet.lua')
    check(has(pup, "if trust:getLocalVar('SQUAD_PET_BYRULES') ~= 1 then\n            PU.ruleCall(player, trust)")
          and has(pup, "if trust:getLocalVar('SQUAD_PET_BYRULES') == 1 then\n        return"), 'squad_puppet.lua: the same for the automaton')
    local smn = readAll(LUA .. '/squad_summoner.lua')
    check(has(smn, 'not noneChoice and not byRules and now >=') and has(smn, 'if fighting and settings.engage and not byRules then'),
          'squad_summoner.lua: with pet commands in its set the settings no longer call or send the avatar by themselves')
end

-- roles only in Gambits (owner, 2026-12-07)
do
    local src = readAll(LUA .. '/squad.lua')
    check(has(src, "say(player, 'Party roles are set in Gambits now:") and not has(src, 'J.partyRoleCommand(player, squad, arg1, arg2'),
          '!squad partyrole only points to Gambits (the roles are set with the editor\'s Party roles, !gsq prs)')
    local bots = readAll(LUA .. '/bots_party.lua')
    check(has(bots, "return false, 'A bot\\'s role is set in Gambits now: SQUAD tab, Party roles.'") and not has(bots, "said[#said + 1] = 'the ' .. P.ROLE_NAMES[role] .. ' role'"),
          '!bots set <Name> role sets nothing, and a role saved by it is not put back')
    local member = readAll(LUA .. '/gambits_member.lua')
    check(not has(member, "(key == 'SQUAD_ROLE' and value == 0)"), 'a bot takes the party role chosen in Gambits, "by job" too')
end

-- N4: Role, Mode and the switches are not read any more
do
    owner.cv['SQUAD_AI_7'] = 31 -- (was: role healer, mode aggressive)
    owner.cv['SQUAD_SW_7'] = 1  -- (was: every switch off, the pause)
    local rdm = call('RDM', 75)
    local plain = call('RDM', 75, nil, nil, 9)
    check(#rdm.gambits == #plain.gambits and #rdm.gambits >= 10 and rdm.autoAttack ~= false,
          'N4: a stored Role healer / all switches off changes nothing: the same rules, and it still attacks')
    check(H.decodeBehavior(31) == 'auto' and select(2, H.decodeBehavior(31)) == 'balanced' and H.switchesOf(owner, 7) == H.SW_ALL,
          'N4: every member is auto / balanced with every kind of action allowed')
    local src = readAll(LUA .. '/squad.lua')
    check(has(src, "say(player, action == 'role'") and has(src, "'The action switches are gone:"), 'N4: !squad role / mode / sw say where they went')
    check(not has(readAll(LUA .. '/squad_actions.lua'), "getCharVar('SQUAD_SW_' .. e:getLocalVar('SQUAD_ID'))) == 1"),
          'N4: the "all off" pause is not read from SQUAD_SW_ any more')
    owner.cv['SQUAD_AI_7'], owner.cv['SQUAD_SW_7'] = nil, nil
end

-- N9: the camp's healers and the second weapon follow the party role
do
    local function mate(job, role) local t = entity(xi.objType.TRUST, { job = xi.job[job] }); t:setLocalVar('SQUAD_ROLE', role or 0); return t end
    local whm, rdm, war = mate('WHM'), mate('RDM', 5), mate('WAR')
    local healers = SQUAD_CAMPX.healers(owner, { whm, rdm, war })
    check(#healers == 2 and healers[1] == whm and healers[2] == rdm, 'N9: the camp\'s healers are the party role Healer (a WHM by job, a RDM set as Healer)')
    local whmMelee = mate('WHM', 2)
    check(#SQUAD_CAMPX.healers(owner, { whmMelee, war }) == 0, 'N9: a White Mage set as Melee is no healer; none at all changes nothing')
    owner.cv['SQUAD_PROLE_7'] = 1
    check(SQUAD_SWITCHES.partyTank(owner, 7, xi.job.WAR) == true and SQUAD_SWITCHES.partyTank(owner, 9, xi.job.WAR) == false
          and SQUAD_SWITCHES.partyTank(owner, 9, xi.job.PLD) == true, 'N9: a tank is the party role Tank (set, or a Paladin by its job)')
    owner.cv['SQUAD_PROLE_7'] = nil
    check(J.behaviourRoleValue(0, (H.decodeBehavior(10)), 1) == 0, 'N9: the Squads menu Role no longer adds a party role (R5 is gone)')
end

-- bots (the old Lua evaluator): the same Stock set through profileFor
do
    local list = xi.squad.profileFor(xi.job.WAR, 75, 0, 0)
    local built = xi.squad.builtinProfileFor(xi.job.WAR, 75, 0, 0)
    -- (the sweep, 2026-12-07) the built-in job lists are gone from squad.lua: nothing but the Stock set gives a member rules
    check(#list == 9 and #built == 0, 'profileFor gives a bot the Stock Warrior rules (' .. #list .. '); there is no built-in list any more (' .. #built .. ')')
end

-- ---------------------------------------------------------------- 2c: the pet commands are carried out (squad_pet_rule.lua)
do
    local P = dofile(LUA .. '/squad_pet_rule.lua')
    local calls = {}
    local function petMate(job, hasPet)
        local t = entity(xi.objType.TRUST, { level = 40, job = xi.job[job] })
        t.master = owner
        t.petOut = hasPet and entity(xi.objType.MOB, { id = 900 }) or nil
        function t:getPet() return rawget(self, 'petOut') end
        function t:getTarget() return rawget(self, 'enemy') end
        function t:petAttack(target) calls[#calls + 1] = 'petAttack' .. target:getID() end
        function t:petRetreat() calls[#calls + 1] = 'petRetreat' end
        function t:despawnPet() calls[#calls + 1] = 'despawnPet'; self.petOut = nil end
        return t
    end
    local savedHas, savedAttack, savedSteps, savedPuppet = rawget(_G, 'SquadHasPet'), rawget(_G, 'SquadPetAttack'), xi.squad.petRule, rawget(_G, 'SQUAD_PUPPET')
    SquadHasPet = function(t) return rawget(t, 'petOut') ~= nil end
    SquadPetAttack = function(t, target) calls[#calls + 1] = 'send' .. target:getID() end
    xi.squad.petRule = { call = function(t) calls[#calls + 1] = 'call'; return true end,
                         tend = function(t, any) calls[#calls + 1] = 'tend' .. tostring(any); return true end }
    SQUAD_PUPPET = { ruleCall = function() calls[#calls + 1] = 'activate'; return true end,
                     ruleRepair = function(_, _, below) calls[#calls + 1] = 'repair' .. tostring(below); return true end,
                     ruleManeuver = function() calls[#calls + 1] = 'maneuver'; return false end,
                     recall = function() calls[#calls + 1] = 'deactivate' end }
    local function run(t, name)
        calls = {}
        P.onRequest(t, ai.pet[name])
        return t:getLocalVar('SQUAD_PET_DONE'), table.concat(calls, ',')
    end
    local enemy = entity(xi.objType.MOB, { id = 500 })
    local bst = petMate('BST', false)
    local done, what = run(bst, 'CALL')
    check(done == 1 and what == 'call', 'Call: a Beastmaster without a pet calls one (the squad\'s own step) - ' .. what)
    bst.petOut = entity(xi.objType.MOB, { id = 900 })
    done, what = run(bst, 'CALL')
    check(done == 0 and what == '', 'Call with a pet out: nothing')
    done, what = run(bst, 'FIGHT')
    check(done == 0, 'Fight without an enemy: nothing')
    bst.enemy = enemy
    function bst.petOut:getTarget() return nil end
    done, what = run(bst, 'FIGHT')
    check(done == 1 and what == 'send500', 'Fight: an idle pet is sent at the mate\'s enemy - ' .. what)
    local other = entity(xi.objType.MOB, { id = 501 })
    function bst.petOut:getTarget() return other end
    done, what = run(bst, 'FIGHT')
    check(done == 1 and what == 'petAttack500', 'Fight: a pet on another enemy is sent over - ' .. what)
    function bst.petOut:getTarget() return enemy end
    done, what = run(bst, 'FIGHT')
    check(done == 0 and what == '', 'Fight: already on it, nothing')
    done, what = run(bst, 'HEEL')
    check(done == 1 and what == 'petRetreat', 'Heel: a fighting pet comes back')
    done, what = run(bst, 'REWARD')
    check(done == 1 and what == 'tendtrue', 'Reward: tended at any missing HP (the rule said when)')
    done, what = run(bst, 'REPAIR')
    check(done == 0 and what == '', 'Repair is not a Beastmaster\'s: nothing')
    done, what = run(bst, 'RELEASE')
    check(done == 1 and what == 'despawnPet' and rawget(bst, 'petOut') == nil, 'Release: the pet goes')
    local pup = petMate('PUP', false)
    done, what = run(pup, 'CALL')
    check(done == 1 and what == 'activate', 'Call: a Puppetmaster activates the automaton of her setup')
    pup.petOut = entity(xi.objType.MOB, { id = 901 })
    done, what = run(pup, 'REPAIR')
    check(done == 1 and what == 'repairnil', 'Repair: at any missing HP (the rule said when)')
    done, what = run(pup, 'MANEUVER')
    check(done == 0 and what == 'maneuver', 'Maneuver: asked; nothing missing, so not done (the rule does not start its wait)')
    done, what = run(pup, 'RELEASE')
    check(done == 1 and what == 'deactivate', 'Release: the automaton is put away')
    -- a Summoner's avatar: Call asks squad_summoner.lua (the avatar of its Summoner settings), Release goes through it too
    local smn = petMate('SMN', false)
    local savedSmn = rawget(xi.squad, 'summoner')
    xi.squad.summoner = { ruleCall = function(_, _, target) calls[#calls + 1] = 'summon' .. tostring(target and target:getID()); return true end,
                          release = function(_, why) calls[#calls + 1] = 'release'; end }
    xi.squad.avatarHas = function() return nil end
    done, what = run(smn, 'CALL')
    check(done == 1 and what == 'summonnil', 'a Summoner: Call brings the avatar of its Summoner settings - ' .. what)
    smn.enemy = enemy
    done, what = run(smn, 'CALL')
    check(done == 1 and what == 'summon500', 'a Summoner in a fight: Call knows the enemy (Auto picks by its weakness)')
    smn.petOut = entity(xi.objType.MOB, { id = 902 })
    function smn.petOut:getTarget() return nil end
    done, what = run(smn, 'FIGHT')
    check(done == 1 and what == 'send500', 'a Summoner: Fight sends the avatar at its enemy')
    done, what = run(smn, 'RELEASE')
    check(done == 1 and what == 'release', 'a Summoner: Release goes through the Summoner code (its own bookkeeping)')
    done, what = run(smn, 'REWARD')
    check(done == 0 and what == '', 'a Summoner: Reward is not its command')
    xi.squad.summoner = savedSmn
    SquadHasPet, SquadPetAttack, xi.squad.petRule, SQUAD_PUPPET = savedHas, savedAttack, savedSteps, savedPuppet

    -- the rules refuse what a job does not have
    local function problems(job, name, target)
        local set = { format = R.SET_FORMAT, version = R.VERSION, num = 1, id = 't.x', name = 'X', job = job,
                      rules = { { target = target or 'SELF', cond = { 'ALWAYS' }, action = { 'pet', name } } } }
        return table.concat(R.setProblems(set), '; ')
    end
    check(problems('BST', 'REWARD') == '' and problems('PUP', 'MANEUVER') == '' and problems('DRG', 'CALL') == '', 'pet commands of a job pass the checks')
    check(has(problems('BST', 'REPAIR'), 'has no pet command') and has(problems('WAR', 'CALL'), 'needs a Beastmaster, Dragoon, Summoner or Puppetmaster') and problems('SMN', 'CALL') == '' and has(problems('SMN', 'REPAIR'), 'has no pet command')
          and has(problems('BST', 'CALL', 'TARGET'), 'must be SELF') and has(problems('BST', 'DANCE'), 'unknown pet command'),
          'a command of another job, a job without a pet, another target and an unknown command are refused')
    local wsSet = { format = R.SET_FORMAT, version = R.VERSION, num = 1, id = 't.w', name = 'W', job = 'WAR',
                    rules = { { target = 'SELF', conds = { { 'TP_GTE', 1000 }, { 'SC_AVAILABLE', of = 'ENEMY' }, { 'SC_PARTNER_READY' } }, action = { 'ws', 'BEST' } } } }
    check(#R.setProblems(wsSet) == 0, 'a weapon skill rule with TP, an open skillchain and a ready partner passes the checks')
    wsSet.rules[1].target = 'PARTY'
    check(has(table.concat(R.setProblems(wsSet), ';'), 'SELF or TARGET'), 'a weapon skill rule on a party member is refused')
    wsSet.rules[1].target = 'SELF'
    wsSet.rules[1].conds[3].of = 'SELF'
    check(has(table.concat(R.setProblems(wsSet), ';'), 'does not read a subject'), 'SC_PARTNER_READY takes no subject')
end

-- ---------------------------------------------------------------- 4. the comparison with the built-in lists
local function rev(t) local out = {} for k, v in pairs(t) do if type(v) == 'number' and out[v] == nil then out[v] = k end end return out end
local TN, CN, EFF, JAN, SPN, FAMN = rev(ai.t), rev(ai.c), rev(xi.effect), rev(xi.ja), rev(xi.magic.spell), rev(xi.magic.spellFamily)
local SUBJECT = { [0] = '', ' of itself', ' of its enemy', ' of its enemy\'s target' }
local function condText(c)
    if type(c) ~= 'table' then return '?' end
    if c.logic ~= nil then
        local parts = {}
        for _, x in ipairs(c.conditions) do parts[#parts + 1] = condText(x) end
        return '(' .. table.concat(parts, ' or ') .. ')'
    end

    if type(c[1]) == 'table' then
        local parts = {}
        for _, x in ipairs(c) do parts[#parts + 1] = condText(x) end
        table.sort(parts)
        return table.concat(parts, ' and ')
    end

    local base, subject = c[1] % ai.SUBJECT_STEP, math.floor(c[1] / ai.SUBJECT_STEP)
    local name, arg = CN[base] or tostring(base), c[2]
    if name == 'STATUS' or name == 'NOT_STATUS' then
        arg = EFF[arg] or arg
    elseif arg == 0 or arg == nil then
        arg = nil
    end

    return name .. (arg ~= nil and (' ' .. tostring(arg)) or '') .. (SUBJECT[subject] or '')
end
local function targetText(t)
    local base = t % 256
    return (TN[base] or tostring(base)) .. (t >= 256 and string.format(' (roles %X)', math.floor(t / 256)) or '')
end
local function actionText(a)
    if a[1] == ai.r.JA then
        return 'ability ' .. (JAN[a[3]] or tostring(a[3]))
    elseif a[1] == ai.r.RATTACK then
        return 'ranged attack'
    elseif a[1] == ai.r.PACT then
        return 'Blood Pact ' .. tostring(a[3])
    elseif a[1] == ai.r.WS then
        return a[3] == 0 and 'weapon skill (best)' or ('weapon skill ' .. tostring(a[3]))
    elseif a[1] == ai.r.PET then
        local names = {}
        for k, v in pairs(ai.pet) do names[v] = k end
        return 'pet command ' .. (names[a[3]] or tostring(a[3]))
    elseif a[1] == ai.r.MA then
        if a[2] == ai.s.SPECIFIC then return 'spell ' .. (SPN[a[3]] or tostring(a[3])) end
        if a[2] == ai.s.HIGHEST then return 'best ' .. (FAMN[a[3]] or tostring(a[3])) end
        if a[2] == ai.s.MB_ELEMENT then return 'magic burst' end
        if a[2] == ai.s.BEST_AGAINST_TARGET then return 'nuke (enemy weakness)' end
        if a[2] == ai.s.EN_MOB_WEAKNESS then return 'Enspell (enemy weakness)' end
    end

    return string.format('reaction %s / %s / %s', tostring(a[1]), tostring(a[2]), tostring(a[3]))
end
local function recorder()
    local r = { list = {} }
    function r:addGambit(target, condition, action, retry)
        self.list[#self.list + 1] = { action = actionText(action), how = string.format('%s: %s%s', targetText(target), condText(condition),
            retry and retry ~= 0 and string.format(' [wait %ds]', retry) or '') }
    end
    return setmetatable(r, { __index = function() return function() return 0 end end })
end
local function byAction(list)
    local out = {}
    for _, g in ipairs(list) do
        out[g.action] = out[g.action] or {}
        table.insert(out[g.action], g.how)
    end

    for _, hows in pairs(out) do table.sort(hows) end
    return out
end

local LEVELS = { 1, 30, 50, 75 }
local SUBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'NIN', 'SAM' }
local report = {}
local totals = { same = 0, onlyBuilt = 0, onlyStock = 0, changed = 0 }
local function lists(job, level, sub)
    local subLevel = sub and math.floor(level / 2) or 0
    local built, stock = recorder(), recorder()
    local okB, errB = pcall(xi.squad.builtinProfileFor, xi.job[job], level, sub and xi.job[sub] or 0, subLevel, built)
    local okS, errS = pcall(xi.squad.profileFor, xi.job[job], level, sub and xi.job[sub] or 0, subLevel, stock)
    check(okB and okS, string.format('%s %d/%s: both lists build - %s %s', job, level, tostring(sub), tostring(errB), tostring(errS)))
    return byAction(built.list), byAction(stock.list)
end
local function levelsText(seen)
    local out = {}
    for _, level in ipairs(LEVELS) do if seen[level] then out[#out + 1] = tostring(level) end end
    return #out == #LEVELS and 'every level' or ('level ' .. table.concat(out, ', '))
end
for _, job in ipairs(JOBS) do
    report[#report + 1] = string.format('### %s (%s)\n', job, data.sets[job].name)
    -- a) the main job alone (no sub job): every difference, with the levels it shows at
    local diffs, order, mainActions = {}, {}, {}
    local function note(kind, text, level)
        local key = kind .. '|' .. text
        if diffs[key] == nil then
            diffs[key] = { kind = kind, text = text, levels = {} }
            order[#order + 1] = key
        end

        diffs[key].levels[level] = true
    end

    for _, level in ipairs(LEVELS) do
        local b, s = lists(job, level, nil)
        for action, hows in pairs(b) do
            mainActions[action] = true
            if s[action] == nil then
                note('1only built-in', action .. ' -- ' .. table.concat(hows, ' ; '), level)
            elseif table.concat(hows, ' ; ') ~= table.concat(s[action], ' ; ') then
                note('2changed', action .. ' -- built-in: ' .. table.concat(hows, ' ; ') .. ' -- Stock: ' .. table.concat(s[action], ' ; '), level)
            else
                totals.same = totals.same + 1
            end
        end

        for action, hows in pairs(s) do
            mainActions[action] = true
            if b[action] == nil then
                note('3only Stock', action .. ' -- ' .. table.concat(hows, ' ; '), level)
            end
        end
    end

    table.sort(order)
    local TITLE = { ['1only built-in'] = 'Only in the built-in list (the Stock set does not do it)', ['2changed'] = 'Changed',
                    ['3only Stock'] = 'Only in the Stock set (new)' }
    local COUNT = { ['1only built-in'] = 'onlyBuilt', ['2changed'] = 'changed', ['3only Stock'] = 'onlyStock' }
    report[#report + 1] = '**The main job, with no sub job**\n'
    if #order == 0 then
        report[#report + 1] = '- No difference.\n'
    end

    local lastKind = nil
    for _, key in ipairs(order) do
        local d = diffs[key]
        if d.kind ~= lastKind then
            report[#report + 1] = TITLE[d.kind] .. ':\n'
            lastKind = d.kind
        end

        totals[COUNT[d.kind]] = totals[COUNT[d.kind]] + 1
        report[#report + 1] = string.format('- %s\n  - At %s\n', (d.text:gsub(' %-%- ', '\n  - ')), levelsText(d.levels))
    end

    -- b) each common sub job: what the sub job's built-in rules did that the Stock set leaves out, and what its rows add
    report[#report + 1] = '**With a sub job** (actions of the sub job only; levels 30, 50, 75 with the sub job at half)\n'
    report[#report + 1] = '| Sub | The built-in rules did, the Stock set does not | The Stock set does, the built-in rules did not | Done differently |'
    report[#report + 1] = '|---|---|---|---|'
    for _, sub in ipairs(SUBS) do
        if sub ~= job then
            local lost, gained, differs = {}, {}, {}
            for _, level in ipairs(LEVELS) do
                if level > 1 then
                    local b, s = lists(job, level, sub)
                    local b0, s0 = lists(job, level, nil)
                    for action, hows in pairs(b) do
                        if b0[action] == nil or table.concat(b0[action], ' ; ') ~= table.concat(hows, ' ; ') then
                            if s[action] == nil then
                                lost[action] = true
                            elseif table.concat(hows, ' ; ') ~= table.concat(s[action], ' ; ') and b0[action] == nil then
                                differs[action] = true
                            end
                        end
                    end

                    for action in pairs(s) do
                        if b[action] == nil and s0[action] == nil then
                            gained[action] = true
                        end
                    end
                end
            end

            local function cell(t)
                local out = {}
                for action in pairs(t) do out[#out + 1] = action end
                table.sort(out)
                return #out > 0 and table.concat(out, ', ') or '-'
            end

            for _ in pairs(lost) do totals.onlyBuilt = totals.onlyBuilt + 1 end
            for _ in pairs(gained) do totals.onlyStock = totals.onlyStock + 1 end
            for _ in pairs(differs) do totals.changed = totals.changed + 1 end
            report[#report + 1] = string.format('| /%s | %s | %s | %s |', sub, cell(lost), cell(gained), cell(differs))
        end
    end

    report[#report + 1] = ''
end
-- (the sweep, 2026-12-07) the built-in lists are gone, so there is nothing left to compare the Stock sets with: every rule is "only in
-- a Stock set". (The comparison of 2026-12-07 is kept in reports\stock-sets-vs-builtin-comparison-2026-12-07.md.)
check(totals.same == 0 and totals.onlyBuilt == 0 and totals.onlyStock > 0, 'no built-in list is left to compare with: ' .. totals.same .. ' rules are the same in both, ' .. totals.changed .. ' changed, '
      .. totals.onlyStock .. ' only in a Stock set, ' .. totals.onlyBuilt .. ' only in a built-in list (distinct differences)')
-- (owner, 2026-12-07) a Summoner with a set: no built-in Rage / Ward choice (only rules use a Blood Pact)
do
    local smn = readAll(LUA .. '/squad_summoner.lua')
    local gate = smn:find("if mob:getLocalVar('SQUAD_HAS_SET') == 1 then", 1, true)
    local ward = smn:find('-- built-in wards (Ward mode Auto and no Ward rules)', 1, true)
    check(gate ~= nil and ward ~= nil and gate < ward, 'squad_summoner.lua: the built-in wards and Rage are not reached for a mate with a set')
    local cpp = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    check(has(cpp, '!WeaponSkillsByRules() &&') and has(cpp, 'POwner->GetLocalVar("SQUAD_WS_BYRULES") != 0')
          and has(cpp, 'case G_CONDITION::NOT_IN_MELEE_REACH:'),
          'gambits_container.cpp: no automatic weapon skill for a member whose weapon skills come by rules; the melee reach conditions')
end
-- (owner, 2026-12-07, the sweep) a pet command may name its jug pet / avatar / maneuver; the waits are the rule's own
do
    check(R.petArg('CALL') == 1 and R.petArg('CALL__COURIER_CARRIE') == 1 + 16 * 1 and R.petArg('CALL__TIGER_FAMILIAR') == 1 + 16 * 5
          and R.petArg('CALL__GARUDA') == 1 + 16 * 105 and R.petArg('MANEUVER__LIGHT') == 7 + 16 * 7 and R.petArg('CALL__NOBODY') == nil
          and R.petArg('FIGHT__GARUDA') == nil, 'R.petArg: the command, plus 16 x the index of a named jug pet (1..), avatar (101..) or maneuver (1-8)')
    local cmd, which = R.petSplit('CALL__TIGER_FAMILIAR')
    check(cmd == 'CALL' and which == 'TIGER_FAMILIAR' and select(2, R.petSplit('CALL')) == nil, 'R.petSplit')
    local function setOf(job, name)
        return { format = R.SET_FORMAT, version = R.VERSION, num = 1, id = 'x.y', name = 'x', job = job,
                 rules = { { target = 'SELF', cond = { 'NOT_HAS_PET' }, action = { 'pet', name } } } }
    end
    check(#R.setProblems(setOf('BST', 'CALL__TIGER_FAMILIAR')) == 0 and #R.setProblems(setOf('SMN', 'CALL__GARUDA')) == 0
          and #R.setProblems(setOf('PUP', 'MANEUVER__LIGHT')) == 0, 'a Beastmaster may name a jug pet, a Summoner an avatar, a Puppetmaster a maneuver')
    check(has(table.concat(R.setProblems(setOf('BST', 'CALL__GARUDA')), ';'), 'not a choice for a BST')
          and has(table.concat(R.setProblems(setOf('DRG', 'CALL__TIGER_FAMILIAR')), ';'), 'not a choice for a DRG')
          and has(table.concat(R.setProblems(setOf('BST', 'CALL__NOBODY')), ';'), 'takes no'), 'a name of another job, or an unknown one, is refused with the reason')
    local pd = dofile(LUA .. '/pets_data.lua')
    local listed = {}
    for _, j in ipairs(pd.jugList()) do listed[#listed + 1] = j.name end
    check(table.concat(listed, ',') == table.concat(R.PET_JUG_NAMES, ','), 'the jug pet names are the ones of pets_data.lua, in the same order')
    local PR = dofile(LUA .. '/squad_pet_rule.lua')
    check(table.concat(PR.JUGS, ',') == table.concat(R.PET_JUG_NAMES, ',') and table.concat(PR.AVATARS, ',') == table.concat(R.PET_AVATAR_NAMES, ','),
          'squad_pet_rule.lua reads the same lists')
    local c1, w1 = PR.split(R.petArg('CALL__TIGER_FAMILIAR'))
    local c2, w2 = PR.split(R.petArg('CALL__GARUDA'))
    local c3, w3 = PR.split(R.petArg('MANEUVER__LIGHT'))
    local c4, w4 = PR.split(R.petArg('REWARD'))
    check(c1 == 1 and w1 == 'TIGER_FAMILIAR' and c2 == 1 and w2 == 'GARUDA' and c3 == 7 and w3 == 7 and c4 == 4 and w4 == nil,
          'the engine\'s number comes back as the command and the name (a maneuver: its element 1-8)')
    for _, job in ipairs({ 'BST', 'DRG', 'PUP' }) do
        local callRule
        for _, rule in ipairs(data.sets[job].rules) do
            if rule.action[1] == 'pet' and rule.action[2] == 'CALL' then callRule = rule end
        end
        check(callRule ~= nil and callRule.retry == 120, job .. ': its Call rule waits 120 s (the squad\'s hidden wait is the rule\'s own now)')
    end
    local callSrc = readAll(LUA .. '/squad.lua')
    check(has(callSrc, "(opts.byRule or now >= mob:getLocalVar('SQUAD_PET_NEXT'))") and has(callSrc, "(byRule or now >= mob:getLocalVar('SQUAD_TEND_NEXT'))"),
          'squad.lua: a pet command of a rule is not held by the squad\'s own waits')
end

-- ---------------------------------------------------------------- (Squadmates V2, 2026-12-12) a ranged attack with chosen ammunition
do
    dofile(SERVER .. '/scripts/enum/item.lua')
    package.path = SERVER .. '/?.lua;' .. package.path
    GetReadOnlyItem = function() return nil end
    SquadAmmoEngine = function() return 1 end
    xi.v2 = {}
    dofile(SERVER .. '/modules/custom/v2/items.lua')
    local rule = { id = 'r1', on = true, target = 'TARGET', cond = { 'NOT_STATUS', 'SLEEP_I' }, action = { 'shot', 'SLEEP_BOLT' }, retry = 10 }
    check(#R.ruleProblems(rule) == 0, 'shot: a rule with Sleep Bolt is accepted: ' .. table.concat(R.ruleProblems(rule), ';'))
    check(#R.ruleProblems({ target = 'SELF', cond = { 'ALWAYS' }, action = { 'shot', 'SLEEP_BOLT' } }) > 0, 'shot: not on itself')
    check(#R.ruleProblems({ target = 'TARGET', cond = { 'ALWAYS' }, action = { 'shot', 'ECHO_DROPS' } }) > 0, 'shot: ammunition only')
    local G = dofile(LUA .. '/gambits_squad.lua')
    local wire = G.encodeRule(rule, 1)
    local back, why = G.decodeRule(wire or '', 1)
    check(back ~= nil and back.action[1] == 'shot' and back.action[2] == 'SLEEP_BOLT' and back.retry == 10, 'shot: there and back on the wire: ' .. tostring(wire) .. ' ' .. tostring(why))
    -- squad.lua's own builder (a local function: found through the functions that use it)
    local seen, build = {}, nil
    local function walk(fn)
        if seen[fn] or build then return end
        seen[fn] = true
        for i = 1, 60 do
            local n, v = debug.getupvalue(fn, i)
            if n == nil then break end
            if n == 'ruleAction' then build = v return end
            if type(v) == 'function' then walk(v) end
        end
    end
    walk(H.squadSpawn)
    check(build ~= nil, 'the rule builder is found')
    local a = build and build({ 'shot', 'SLEEP_BOLT' }) or {}
    check(a[1] == ai.r.RATTACK and a[3] == 18149, 'shot: a ranged attack that carries the item id')
    local plain = build and build({ 'ranged' }) or {}
    check(plain[1] == ai.r.RATTACK and plain[3] == 0, 'a plain ranged attack: no ammunition named')
    SquadAmmoEngine = nil
    check(build and build({ 'shot', 'SLEEP_BOLT' }) == nil, 'shot: an older map server leaves the rule out')
end

if REPORT then
    local f = assert(io.open(REPORT, 'wb'))
    f:write(table.concat(report, '\n'))
    f:close()
end

print = realPrint
for _, l in ipairs(LOG) do if l:find('pet command failed', 1, true) then io.write(l, '\n') end end
io.write(string.format('test_squad_stock_sets: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
