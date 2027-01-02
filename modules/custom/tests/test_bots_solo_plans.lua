-- The switch Alliances (SQUAD_ALLIANCES) is for a player's own squad and alliance. A bot that hunts alone (or leads a party of
-- bots) is its own leader in the gambit engine: it must fight the same with the switch on or off, while a player's squadmates and
-- invited bots keep the plans' Attack (by job: no swings for WHM, BLM, BRD, SMN, RNG and COR).
-- Runs the real xi.squad.alliancesOn / plansOn (cut out of squad.lua) and the real gambits_member.lua.
--   luajit test_bots_solo_plans.lua <server root>
local root = assert(arg[1], 'usage: test_bots_solo_plans.lua <server root>')
package.path = string.format('%s/?.lua;%s', root, package.path)
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local f = assert(io.open(string.format('%s/modules/custom/lua/squad.lua', root), 'rb'))
local src = f:read('*a'):gsub('\r\n', '\n')
f:close()
local function cut(first)
    local a = assert(src:find(first, 1, true), first)
    local b = assert(src:find('\nend\n', a, true), first)
    return src:sub(a, b + 4)
end

-- ---------------------------------------------------------------- the game
local MATE = 21000048
xi =
{
    settings = { main = {} },
    squad    = {},
    recruits = { newBodies = function() return true end }, -- (every squadmate is V2 since 2026-12-21)
    slot     = { RANGED = 2, AMMO = 3 },
    skill    = { THROWING = 27, ARCHERY = 25, MARKSMANSHIP = 26 },
    job      = { WHM = 3 },
}
BotIsBot = function(id) return id >= 16000000 end
local swings
BotAutoAttack = function(_, on)
    swings = on
end

assert(loadstring(cut('xi.squad.alliancesOn = function()')))()
assert(loadstring(cut('xi.squad.plansOn = function(player)')))()
xi.squad.settingNow = function() return nil end
xi.squad.memberId = function(member) return member:getID() end
local GM = require('modules/custom/lua/gambits_member')

local function entity(id, job, size)
    local e = { vars = {} }
    function e:getID() return id end
    function e:getMainJob() return job end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:getLocalVar() return 0 end
    function e:getPartySize() return size or 1 end
    function e:getName() return string.format('E%d', id) end
    return e
end

-- what the rule build says of a job ("tuned", squad.lua SQUAD_SWITCHES.autoAttack: by its job a Black Mage and a Ranger do not)
local function tunedOf(job)
    return job ~= 4 and job ~= 11
end

local function swingsWith(on, member, leader)
    xi.settings.main.SQUAD_ALLIANCES = on
    swings = nil
    GM.autoAttack(member, leader, tunedOf(member:getMainJob()))
    return swings
end

-- ---------------------------------------------------------------- bots on their own
for job = 1, 22 do
    local bot = entity(16000001, job)
    check(swingsWith(0, bot, bot) == true, string.format('alone, job %d, alliances off: swings', job))
    check(swingsWith(1, bot, bot) == true, string.format('alone, job %d, alliances on: swings', job))

    local lead, member = entity(16000002, 1, 6), entity(16000003, job, 6)
    check(swingsWith(1, member, lead) == swingsWith(0, member, lead), string.format('bots only party, job %d: on is as off', job))
end

-- ---------------------------------------------------------------- a player's members: untouched
local OFF_BY_JOB = { [3] = true, [4] = true, [10] = true, [15] = true, [11] = true, [17] = true, [20] = true, [21] = true }
for _, id in ipairs({ MATE, 16000009 }) do -- (a squadmate's body, an invited bot)
    for job = 1, 22 do
        local you, member = entity(1, 1, 6), entity(id, job, 6)
        check(swingsWith(1, member, you) == not OFF_BY_JOB[job], string.format('member %d of a player, job %d, alliances on: by its job', id, job))
        check(swingsWith(0, member, you) == true, string.format('member %d of a player, job %d, alliances off: as before', id, job))
        for choice, want in ipairs({ true, false, true, false, false }) do
            you.vars[string.format('SQUAD_AUTOATK_%d', id)] = choice
            if choice == 1 and (job == 11 or job == 17) then
                want = false -- ("on" of before is Ranged for a Ranger and a Corsair: gambits_member.lua M.attackMode)
            end

            check(swingsWith(1, member, you) == want, string.format('member %d, job %d, on: Attack %d', id, job, choice))
            if choice ~= 1 and choice ~= 3 and not tunedOf(job) then
                check(swingsWith(0, member, you) == false, string.format('member %d, job %d, off: Attack %d', id, job, choice))
            end
        end
    end
end

-- ---------------------------------------------------------------- the switch itself
local you, bot = entity(1, 1), entity(16000001, 3)
xi.settings.main.SQUAD_ALLIANCES = 1
check(xi.squad.alliancesOn() == true, 'the switch reads on')
check(xi.squad.plansOn(you) == true, 'on: a player has plans')
check(xi.squad.plansOn(bot) == false, 'on: a bot has none')
check(xi.squad.plansOn(nil) == false, 'on: nobody has none')
xi.settings.main.SQUAD_ALLIANCES = 0
check(xi.squad.alliancesOn() == false, 'the switch reads off')
check(xi.squad.plansOn(you) == false, 'off: a player has none')
check(xi.squad.plansOn(bot) == false, 'off: a bot has none')
xi.settings.main.SQUAD_ALLIANCES = 1
BotIsBot = nil
check(xi.squad.plansOn(you) == true, 'a server without the bots module: a player still has plans')

print(string.format('%d passed, %d failed', passed, failed))
assert(failed == 0, 'test_bots_solo_plans.lua failed')
