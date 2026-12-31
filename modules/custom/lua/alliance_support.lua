-----------------------------------
-- Support in the plan (XI: Forever Offline; 2026-12-31, Discord blitz "Alliance Planner - Configurable Strategy Settings", the
-- owner's yes to the mockup). xi.alliance.support
--
-- What the plan in use says about healing the tank and about each party's songs and rolls (Plan > Support):
--
--   plan.support =
--   {
--     heal  = { { job = 'PLD', sub = 'NIN', whm = 55, rdm = 60, other = 50, regen = true }, ... }   (job, sub nil: any; a number nil:
--                                                    "Gambit", the healer's own rule decides). The first row that fits the tank counts
--     music = { [party 1-3] = { song1 = 'VICTORY_MARCH', song2 = .., roll1 = 'CHAOS_ROLL', roll2 = .., song3, song4, roll3, roll4 } }
--                                                   (3 and 4: the party's second Bard / Corsair. V.performers says who is which)
--   }
--
-- It names nobody, so it travels with a shared plan as it is, and it stays when the Bard or the Corsair is replaced.
--
-- The Gambits decide: the plan only answers a rule that asks it. Without such a rule nothing here does anything.
--   target ACTIVE_TANK        the tank the monster is really on (V.tankFor); nobody told: the main tank
--   condition PLAN_HP_LT n    its HP is below the plan's number for this healer; the rule's own n when the plan has none
--   condition PLAN_REGEN      the plan's row for the active tank says Regen
--   actions plansongs, planrolls   the member's two songs / rolls in its party (V.expand writes them out as ordinary rules)
--
-- The engine reads the first three from local vars on the member that acts (gambits_container.cpp, squad_alliance.h): V.publish
-- writes them once a second (alliance_stand.lua S.publish). For a player with plans only; else all are 0.
--
--   !squad plan heal                                        the rows, as text
--   !squad plan heal add [<job|any> <job|any> <white mage> <red mage> <others> <on|off>]
--   !squad plan heal <n> <job|any> <job|any> <white mage> <red mage> <others> <on|off>     (a number 1-99, or "gambit")
--   !squad plan heal up|down|remove <n>
--   !squad plan music                                       the songs and rolls, as text
--   !squad plan music pt1 song1-4|roll1-4 <name | off>
--   !squad plan music pt1 swap songs|rolls                  the first and the second Bard / Corsair change songs / rolls
-----------------------------------
xi = xi or {}
-- (alliances switched off: alliance.lua set nothing up, and this file loads nothing)
if rawget(xi, 'alliance') == nil then
    return {}
end

local A = xi.alliance
local V = type(rawget(A, 'support')) == 'table' and A.support or {}

V.MAX_ROWS = 12
V.FIELDS   = { 'song1', 'song2', 'roll1', 'roll2', 'song3', 'song4', 'roll3', 'roll4' }
V.ROWS     = { song = { { 'song1', 'song2' }, { 'song3', 'song4' } }, roll = { { 'roll1', 'roll2' }, { 'roll3', 'roll4' } } } -- (first, second)
V.ANY      = 'any'
V.CAP      = 'allysupport1' -- (squad.lua's panel answer: Plan > Support)
V.VAR      = { tank = 'ALLY_HEAL_TANK', hpp = 'ALLY_HEAL_HPP', regen = 'ALLY_HEAL_REGEN' } -- (squad_alliance.h VarHeal...)

-- the songs a plan can name: { spell, effect, tier } (scripts/globals/spells/enhancing_song.lua songPTable; the test compares)
V.SONGS =
{
    { 'ADVANCING_MARCH', 'MARCH', 1 }, { 'VICTORY_MARCH', 'MARCH', 2 },
    { 'VALOR_MINUET', 'MINUET', 1 }, { 'VALOR_MINUET_II', 'MINUET', 2 }, { 'VALOR_MINUET_III', 'MINUET', 3 }, { 'VALOR_MINUET_IV', 'MINUET', 4 },
    { 'SWORD_MADRIGAL', 'MADRIGAL', 1 }, { 'BLADE_MADRIGAL', 'MADRIGAL', 2 },
    { 'HUNTERS_PRELUDE', 'PRELUDE', 1 }, { 'ARCHERS_PRELUDE', 'PRELUDE', 2 },
    { 'MAGES_BALLAD', 'BALLAD', 1 }, { 'MAGES_BALLAD_II', 'BALLAD', 2 },
    { 'ARMYS_PAEON', 'PAEON', 1 }, { 'ARMYS_PAEON_II', 'PAEON', 2 }, { 'ARMYS_PAEON_III', 'PAEON', 3 }, { 'ARMYS_PAEON_IV', 'PAEON', 4 },
    { 'ARMYS_PAEON_V', 'PAEON', 5 },
    { 'KNIGHTS_MINNE', 'MINNE', 1 }, { 'KNIGHTS_MINNE_II', 'MINNE', 2 }, { 'KNIGHTS_MINNE_III', 'MINNE', 3 }, { 'KNIGHTS_MINNE_IV', 'MINNE', 4 },
    { 'SHEEPFOE_MAMBO', 'MAMBO', 1 }, { 'DRAGONFOE_MAMBO', 'MAMBO', 2 },
    { 'FIRE_CAROL', 'CAROL', 1 }, { 'ICE_CAROL', 'CAROL', 1 }, { 'WIND_CAROL', 'CAROL', 1 }, { 'EARTH_CAROL', 'CAROL', 1 },
    { 'LIGHTNING_CAROL', 'CAROL', 1 }, { 'WATER_CAROL', 'CAROL', 1 }, { 'LIGHT_CAROL', 'CAROL', 1 }, { 'DARK_CAROL', 'CAROL', 1 },
    { 'HERCULEAN_ETUDE', 'ETUDE', 2 }, { 'UNCANNY_ETUDE', 'ETUDE', 2 }, { 'VITAL_ETUDE', 'ETUDE', 2 }, { 'SWIFT_ETUDE', 'ETUDE', 2 },
    { 'SAGE_ETUDE', 'ETUDE', 2 }, { 'LOGICAL_ETUDE', 'ETUDE', 2 }, { 'BEWITCHING_ETUDE', 'ETUDE', 2 },
    { 'SINEWY_ETUDE', 'ETUDE', 1 }, { 'DEXTROUS_ETUDE', 'ETUDE', 1 }, { 'VIVACIOUS_ETUDE', 'ETUDE', 1 }, { 'QUICK_ETUDE', 'ETUDE', 1 },
    { 'LEARNED_ETUDE', 'ETUDE', 1 }, { 'SPIRITED_ETUDE', 'ETUDE', 1 }, { 'ENCHANTING_ETUDE', 'ETUDE', 1 },
    { 'GODDESSS_HYMNUS', 'HYMNUS', 1 },
}

-- the rolls: the ability and the effect it gives have one name
V.ROLLS =
{
    'CHAOS_ROLL', 'FIGHTERS_ROLL', 'SAMURAI_ROLL', 'HUNTERS_ROLL', 'ROGUES_ROLL', 'MONKS_ROLL', 'NINJA_ROLL', 'GALLANTS_ROLL',
    'EVOKERS_ROLL', 'WARLOCKS_ROLL', 'WIZARDS_ROLL', 'HEALERS_ROLL', 'MAGUSS_ROLL', 'CHORAL_ROLL', 'BEAST_ROLL', 'DRACHEN_ROLL',
    'PUPPET_ROLL', 'DANCERS_ROLL', 'SCHOLARS_ROLL', 'CORSAIRS_ROLL',
}

local songOf, rollOf = {}, {}
for _, song in ipairs(V.SONGS) do
    songOf[song[1]] = { spell = song[1], effect = song[2], tier = song[3] }
end

for _, roll in ipairs(V.ROLLS) do
    rollOf[roll] = true
end

local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR',
               'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local isJob = {}
for _, job in ipairs(JOBS) do
    isJob[job] = true
end

local WHM, RDM, BRD, COR = 3, 5, 10, 17

-----------------------------------
-- The plan's field
-----------------------------------
local function percent(v)
    return (type(v) == 'number' and v == math.floor(v) and v >= 1 and v <= 99) and v or nil
end

-- two songs the engine cannot tell apart on a member (the same effect of the same tier: two Carols, two Etudes): it would count
-- the second as there once the first is, so a party cannot have both
function V.sameSong(a, b)
    local one, two = songOf[a or ''], songOf[b or '']
    return one ~= nil and two ~= nil and one.effect == two.effect and one.tier == two.tier
end

-- a song or roll of the party that this one cannot stand beside (the two Bards' too: the second would add nothing), or nil
function V.clash(music, field, name)
    for _, other in ipairs(V.FIELDS) do
        if other ~= field and string.sub(other, 1, 4) == string.sub(field, 1, 4) and music[other] ~= nil and (music[other] == name or V.sameSong(music[other], name)) then
            return music[other]
        end
    end

    return nil
end

local function cleanMusic(raw)
    if type(raw) ~= 'table' then
        return nil
    end

    local out = {}
    for _, field in ipairs(V.FIELDS) do
        local name = raw[field]
        if type(name) == 'string' and (string.sub(field, 1, 4) == 'song' and songOf[name] or string.sub(field, 1, 4) == 'roll' and rollOf[name]) then
            out[field] = V.clash(out, field, name) == nil and name or nil
        end
    end

    return next(out) ~= nil and out or nil
end

-- anything a file, a share or the plan in use gives -> a new table, or nil when there is nothing in it (alliance_plans.lua
-- plans.clean)
function V.clean(raw)
    if type(raw) ~= 'table' then
        return nil
    end

    local heal, music = {}, {}
    for _, row in ipairs(type(raw.heal) == 'table' and raw.heal or {}) do
        if type(row) == 'table' and #heal < V.MAX_ROWS then
            heal[#heal + 1] =
            {
                job   = isJob[row.job] and row.job or nil,
                sub   = isJob[row.sub] and row.sub or nil,
                whm   = percent(row.whm),
                rdm   = percent(row.rdm),
                other = percent(row.other),
                regen = row.regen == true, -- (always there: a row of nothing else is still a row)
            }
        end
    end

    for party = 1, 3 do
        music[party] = type(raw.music) == 'table' and cleanMusic(raw.music[party]) or nil
    end

    if #heal == 0 and next(music) == nil then
        return nil
    end

    return { heal = heal, music = music }
end

-- the plan in use of this player, only read: nil without plans, or before it has one
local function planOf(controller)
    if controller == nil or type(A.record) ~= 'function' then
        return nil
    end

    local plans = rawget(A, 'plans')
    if type(plans) ~= 'table' or type(plans.on) ~= 'function' or not plans.on(controller) then
        return nil
    end

    local c = A.record(controller)
    return c ~= nil and c.plan or nil
end

local function supportOf(controller)
    local plan = planOf(controller)
    return plan ~= nil and type(plan.support) == 'table' and plan.support or nil
end

-- the first row that fits a tank with these jobs -> the row and its number, or nil
function V.rowFor(support, job, sub)
    for n, row in ipairs(type(support) == 'table' and support.heal or {}) do
        if (row.job == nil or row.job == job) and (row.sub == nil or row.sub == sub) then
            return row, n
        end
    end

    return nil, 0
end

-- the number of a row for a healer of this main job, 0: its Gambit decides
function V.valueFor(row, jobId)
    if row == nil then
        return 0
    end

    return (jobId == WHM and row.whm or jobId == RDM and row.rdm or (jobId ~= WHM and jobId ~= RDM) and row.other) or 0
end

-----------------------------------
-- The active tank, told to the engine
-----------------------------------
-- who the active tank is for a member that fights this monster (nil: it fights none): the tank that has had the monster for a few
-- seconds, else the main tank. The player himself when he holds it with the role Tank (as the target Main tank reads it: without
-- the role his tanks go on taking it off him). alliance_stand.lua decides which tank has which monster
function V.tankFor(controller, target)
    local stand = A.stand
    local now = stand.now(controller)
    if target == nil or target:getID() == now.mob then
        local held = stand.held[controller:getID()]
        if held ~= nil and held.player == true and held.ticked then
            return controller:getID()
        end

        return V.standing(now.tank, now.main, target)
    end

    return V.standing(stand.tankOn(controller, target), now.main, target)
end

-- the tank, or the main tank when there is none or it was just raised: weakened it only counts while the monster is on it
function V.standing(id, main, target)
    local tank = id ~= 0 and GetPlayerByID(id) or nil
    if tank == nil or not tank:isAlive() then
        return main
    end

    local hated = target ~= nil and target:getTarget() or nil
    if main ~= 0 and tank:hasStatusEffect(xi.effect.WEAKNESS) and (hated == nil or hated:getID() ~= id) then
        return main
    end

    return id
end

local function tell(member, name, value)
    if member:getLocalVar(name) ~= value then
        member:setLocalVar(name, value)
    end
end

local function monsterOf(member)
    if not member:isAlive() or not member:isEngaged() then
        return nil
    end

    local target = member:getTarget()
    return target ~= nil and target:getObjType() == xi.objType.MOB and target:isAlive() and target or nil
end

-- once a second for each player with members (alliance_stand.lua S.publish); planned: it uses plans now
function V.publish(controller, planned)
    local members = A.all(controller) or {}
    members[#members + 1] = controller -- (his own character may run Gambits too)
    if not planned then
        for _, member in ipairs(members) do
            for _, name in pairs(V.VAR) do
                tell(member, name, 0)
            end
        end

        return
    end

    -- (one that is not in the fight itself, a White Mage that only heals: the monster the player fights, else a tank's, else anyone's)
    local shared = monsterOf(controller)
    for _, member in ipairs(shared == nil and A.role(controller, 'tanks') or {}) do
        shared = shared or monsterOf(member)
    end

    for _, member in ipairs(members) do
        shared = shared or monsterOf(member)
    end

    local support = supportOf(controller)
    for _, member in ipairs(members) do
        local id = V.tankFor(controller, monsterOf(member) or shared)
        local tank = id ~= 0 and GetPlayerByID(id) or nil
        local row = tank ~= nil and V.rowFor(support, JOBS[tank:getMainJob()], JOBS[tank:getSubJob()]) or nil
        tell(member, V.VAR.tank, tank ~= nil and id or 0)
        tell(member, V.VAR.hpp, V.valueFor(row, member:getMainJob()))
        tell(member, V.VAR.regen, row ~= nil and row.regen and 1 or 0)
    end
end

-----------------------------------
-- Songs and rolls: the plan's, as ordinary rules
-----------------------------------
-- the character behind what the rule build works on: a stand-in carries it (gambits_member.lua M.proxy), a recorder has none
local function characterOf(mob)
    if type(mob) == 'table' then
        return rawget(mob, 'entity')
    end

    return mob
end

local function isPlayer(member)
    return not (type(BotIsBot) == 'function' and BotIsBot(member:getID()))
end

-- the songs and rolls of this member's party in the plan of the player it follows, or nil. leader: that player, when known
function V.musicOf(member, leader)
    -- (a trust is in nobody's plan)
    if member == nil or member:getObjType() ~= xi.objType.PC then
        return nil
    end

    local controller = leader or (isPlayer(member) and member) or A.controllerOf(member)
    local support = supportOf(controller)
    return support ~= nil and support.music[A.partyOf(member)] or nil
end

-- the Bards or Corsairs (kind 'song' / 'roll') of a party, the first one first: by their place in the party, the player after his
-- squad, those with the job as support job last (and only with a rule for it: a White Mage / Bard is no second Bard by itself).
-- A dead one keeps its place, so nobody changes songs in a fight. who = the player's members, when known
function V.performers(controller, party, kind, who)
    local job, action = kind == 'song' and BRD or COR, kind == 'song' and 'plansongs' or 'planrolls'
    local main, sub, idle = {}, {}, nil
    local members = {}
    for _, member in ipairs(who or A.all(controller) or {}) do
        members[#members + 1] = member
    end

    members[#members + 1] = controller
    for _, member in ipairs(members) do
        if A.partyOf(member) == party then
            if member:getMainJob() == job then
                main[#main + 1] = member
            elseif member:getSubJob() == job then
                if V.hasRule(member, action) then
                    sub[#sub + 1] = member
                else
                    idle = idle or member
                end
            end
        end
    end

    for _, member in ipairs(sub) do
        main[#main + 1] = member
    end

    if #main == 0 then
        main[1] = idle
    end

    return main
end

-- the row (1, 2) that the n-th one does: its own; an own one with nothing in it, or a third one: helps with the other
function V.rowOf(music, kind, n)
    local function any(row)
        return music[V.ROWS[kind][row][1]] ~= nil or music[V.ROWS[kind][row][2]] ~= nil
    end

    local own = n == 2 and 2 or 1
    return not any(own) and any(3 - own) and 3 - own or own
end

-- the names of the songs / rolls this member does now
function V.namesFor(member, kind, leader)
    local music = V.musicOf(member, leader)
    if music == nil then
        return {}
    end

    local id, n = member:getID(), 1
    for i, performer in ipairs(V.performers(leader or (isPlayer(member) and member) or A.controllerOf(member), A.partyOf(member), kind)) do
        n = performer:getID() == id and i or n
    end

    local names = {}
    for _, field in ipairs(V.ROWS[kind][V.rowOf(music, kind, n)]) do
        names[#names + 1] = music[field]
    end

    return names
end

-- what the member's rules depend on here: a change puts them in again (gambits_member.lua M.settingsKey)
function V.key(leader, member)
    local main, sub = member:getMainJob(), member:getSubJob()
    if main ~= BRD and sub ~= BRD and main ~= COR and sub ~= COR then
        return ''
    end

    local out = {}
    for i, what in ipairs({ { 'song', BRD }, { 'roll', COR } }) do
        out[i] = (main == what[2] or sub == what[2]) and table.concat(V.namesFor(member, what[1], leader), ',') or ''
    end

    return table.concat(out, ';')
end

-- the actions a "Songs from the plan" / "Rolls from the plan" rule stands for: { { condition, action }, ... }. Each one is used while
-- a member of the party lacks it
function V.expand(kind, mob)
    local out = {}
    for _, name in ipairs(V.namesFor(characterOf(mob), kind == 'plansongs' and 'song' or 'roll')) do
        local song = songOf[name]
        if song ~= nil then
            out[#out + 1] = { { 'NOT_STATUS', { effect = song.effect, tier = song.tier } }, { 'spell', name } }
        else
            out[#out + 1] = { { 'NOT_STATUS', name }, { 'ja', name } }
        end
    end

    return out
end

-----------------------------------
-- What does not work yet, for the tab and "!squad plan check"
-----------------------------------
local function title(name)
    local out = {}
    for word in string.gmatch(string.lower(name), '[^_]+') do
        out[#out + 1] = string.match(word, '^[iv]+$') and string.upper(word) or string.format('%s%s', string.upper(string.sub(word, 1, 1)), string.sub(word, 2))
    end

    return (string.gsub(table.concat(out, ' '), '^(%a+)s (%a)', function(first, next)
        -- (Hunter's Prelude, Mage's Ballad; Chaos Roll, Dextrous and Vivacious Etude stay)
        return first ~= 'Chao' and not string.find(first, 'ou$') and string.format("%s's %s", first, next) or nil
    end))
end
V.title = title

-- does this member have a rule of that action (plansongs, planrolls) or on that target (ACTIVE_TANK) now? nil: its rules are not known
function V.hasRule(member, kind)
    local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
    local rows = okR and type(R) == 'table' and type(R.memberRules) == 'table' and R.memberRules[member:getID()] or nil
    if rows == nil then
        return nil
    end

    for _, rule in ipairs(rows) do
        local action = type(rule) == 'table' and rule.on ~= false and type(rule.action) == 'table' and rule.action[1] or nil
        if action == kind or (action ~= nil and rule.target == kind) then
            return true
        end
    end

    return false
end

local hasRule = V.hasRule

-- can it sing the song at its level? (as alliance.lua A.ableTo asks)
local function sings(member, name)
    local id = xi.magic.spell[name]
    local spell = id ~= nil and member:hasSpell(id) and GetSpell(id) or nil
    if spell == nil then
        return false
    end

    local main, sub = spell:getLevel(member:getMainJob()), spell:getLevel(member:getSubJob())
    return (main > 0 and main <= member:getMainLvl()) or (sub > 0 and sub <= member:getSubLvl())
end

-- { { party, text, who }, ... }: a party whose songs or rolls nobody will do (only parties with members out); party 0: tank healing
function V.notes(controller)
    local support, out = supportOf(controller), {}
    if support == nil then
        return out
    end

    -- (party 0: the tank healing rows. They do nothing until a healer has a rule for the active tank)
    local healer, reads = nil, false
    for _, member in ipairs(#support.heal > 0 and A.role(controller, 'healers') or {}) do
        healer = healer or member
        reads = reads or hasRule(member, 'ACTIVE_TANK') ~= false
    end

    if healer ~= nil and not reads then
        out[#out + 1] = { 0, 'no healer has a rule for the target Active tank', '-' }
    end

    local parties = { {}, {}, {} }
    for _, member in ipairs(A.all(controller) or {}) do
        local party = parties[A.partyOf(member)]
        if party ~= nil then
            party[#party + 1] = member
        end
    end

    for party = 1, 3 do
        local music = support.music[party]
        for _, what in ipairs((music ~= nil and #parties[party] > 0) and { { 'song', BRD, 'plansongs', 'Bard', 'Songs' }, { 'roll', COR, 'planrolls', 'Corsair', 'Rolls' } } or {}) do
            local performers = V.performers(controller, party, what[1], parties[party])
            for row = 1, 2 do
                local wanted, first, ready = {}, nil, nil
                for _, field in ipairs(V.ROWS[what[1]][row]) do
                    wanted[#wanted + 1] = music[field]
                end

                for n, member in ipairs(#wanted > 0 and performers or {}) do
                    if V.rowOf(music, what[1], n) == row then
                        first = first or member
                        ready = ready or (hasRule(member, what[3]) ~= false and member or nil)
                    end
                end

                if #wanted > 0 and first == nil then
                    -- (both rows without one: said once)
                    if #performers > 0 or row == 1 or (music[V.ROWS[what[1]][1][1]] == nil and music[V.ROWS[what[1]][1][2]] == nil) then
                        out[#out + 1] = { party, string.format('no %s%s in this party', #performers > 0 and 'second ' or '', what[4]), '-' }
                    end
                elseif #wanted > 0 and ready == nil then
                    out[#out + 1] = { party, string.format('%s has no rule "%s from the plan"', first:getName(), what[5]), first:getName() }
                elseif ready ~= nil and what[1] == 'song' then
                    for _, name in ipairs(wanted) do
                        if not sings(ready, name) then
                            out[#out + 1] = { party, string.format("%s can't sing %s", ready:getName(), title(name)), ready:getName() }
                        end
                    end
                end
            end
        end
    end

    return out
end

-----------------------------------
-- The menu's lines and the commands
-----------------------------------
local function number(v)
    return v ~= nil and string.format('%d', v) or 'gambit'
end

local function rowWords(row)
    return string.format('%s %s %s %s %s %s', row.job or V.ANY, row.sub or V.ANY, number(row.whm), number(row.rdm), number(row.other), row.regen and 'on' or 'off')
end

-- the part "support" of the plan's answer (alliance_plans.lua plans.UI['']):
--   alhl|<n>|<job, - any>|<support job, - any>|<white mage, 0 Gambit>|<red mage>|<others>|<regen 1/0>
--   alhn|<the active tank>|<job>|<support job>|<its row, 0 none>          (only when there is a tank)
--   almu|<party>|<song 1, - none>|<song 2>|<roll 1>|<roll 2>              (a party with one at least)
--   almx|<party>|<song 3>|<song 4>|<roll 3>|<roll 4>                      (the second Bard's / Corsair's; with one at least)
--   almp|<party>|<song | roll>|<the first one>|<the second one, - none>    (its Bards / Corsairs; * after one that is not out)
--   alsw|<party, 0 the tank healing>|<what does not work yet>
-- who does what in a party, as the tab shows it: those that are out, then the plan's line-up that is not
function V.shownNames(player, plan, party, kind, members)
    local names, out = {}, {}
    for _, member in ipairs(V.performers(player, party, kind, members)) do
        names[#names + 1] = member:getName()
    end

    for _, member in ipairs(members) do
        out[string.lower(member:getName())] = true
    end

    local slots = type(plan.slots) == 'table' and plan.slots[party] or {}
    for place = 1, 6 do
        local slot = slots[place]
        if type(slot) == 'table' and type(slot.name) == 'string' and not out[string.lower(slot.name)] and slot.job == (kind == 'song' and 'BRD' or 'COR') then
            names[#names + 1] = string.format('%s%s*', string.upper(string.sub(slot.name, 1, 1)), string.sub(slot.name, 2))
        end
    end

    return names
end

function V.say(player, plan, send)
    local support = type(plan.support) == 'table' and plan.support or { heal = {}, music = {} }
    for n, row in ipairs(support.heal) do
        send(string.format('squadpanel:alhl|%d|%s|%s|%d|%d|%d|%d', n, row.job or '-', row.sub or '-', row.whm or 0, row.rdm or 0, row.other or 0,
            row.regen and 1 or 0))
    end

    -- (as it was told to the engine a moment ago, for the monster the player fights)
    local id = player:getLocalVar(V.VAR.tank)
    local tank = id ~= 0 and GetPlayerByID(id) or nil
    if tank ~= nil then
        local job, sub = JOBS[tank:getMainJob()] or '-', JOBS[tank:getSubJob()] or '-'
        local _, n = V.rowFor(support, job, sub)
        send(string.format('squadpanel:alhn|%s|%s|%s|%d', tank:getName(), job, sub, n))
    end

    for party = 1, 3 do
        local music = support.music[party]
        if music ~= nil then
            send(string.format('squadpanel:almu|%d|%s|%s|%s|%s', party, music.song1 or '-', music.song2 or '-', music.roll1 or '-', music.roll2 or '-'))
            if music.song3 or music.song4 or music.roll3 or music.roll4 then
                send(string.format('squadpanel:almx|%d|%s|%s|%s|%s', party, music.song3 or '-', music.song4 or '-', music.roll3 or '-', music.roll4 or '-'))
            end
        end
    end

    local members = A.all(player) or {}
    for party = 1, 3 do
        for _, kind in ipairs({ 'song', 'roll' }) do
            local names = V.shownNames(player, plan, party, kind, members)
            if #names > 0 then
                send(string.format('squadpanel:almp|%d|%s|%s|%s', party, kind, names[1], names[2] or '-'))
            end
        end
    end

    for _, note in ipairs(V.notes(player)) do
        send(string.sub(string.format('squadpanel:alsw|%d|%s', note[1], (string.gsub(note[2], '|', '/'))), 1, 140))
    end
end

-- "PLD", "any" -> the job, or false (any); nil: no job
local function jobWord(word)
    word = string.upper(tostring(word or ''))
    if word == 'ANY' or word == '-' then
        return false
    end

    return isJob[word] and word or nil
end

-- "55", "55%", "gambit" -> the number, or false (Gambit); nil: neither
local function percentWord(word)
    word = string.lower(tostring(word or ''))
    if word == 'gambit' or word == '0' then
        return false
    end

    return percent(tonumber(string.match(word, '^(%d+)%%?$')))
end

V.HEAL_USAGE  = '!squad plan heal add | up <n> | down <n> | remove <n> | <n> <tank job|any> <support job|any> <White Mage> <Red Mage> <others> <on|off>'
V.MUSIC_USAGE = '!squad plan music pt1|pt2|pt3 song1-4|roll1-4 <name|off>, or pt1 swap songs|rolls'

-- the words from `at` on -> a row, or nil and why
local function rowFrom(words, at)
    local job, sub = jobWord(words[at]), jobWord(words[at + 1])
    if job == nil or sub == nil then
        return nil, string.format('%s is no job. A job is PLD, NIN ... or any', tostring(words[job == nil and at or at + 1] or 'nothing'))
    end

    local values = {}
    for i = 1, 3 do
        values[i] = percentWord(words[at + 1 + i])
        if values[i] == nil then
            return nil, string.format('%s is no HP percent. It is 1 to 99, or gambit', tostring(words[at + 1 + i] or 'nothing'))
        end
    end

    local regen = string.lower(tostring(words[at + 5] or ''))
    if regen ~= 'on' and regen ~= 'off' then
        return nil, 'Regen is on or off'
    end

    return { job = job or nil, sub = sub or nil, whm = values[1] or nil, rdm = values[2] or nil, other = values[3] or nil, regen = regen == 'on' }
end

-- the plan's support table to change (made when it has none)
local function editable(plan)
    if type(plan.support) ~= 'table' then
        plan.support = { heal = {}, music = {} }
    end

    return plan.support
end

-- done: kept in the plan (its store entry a few seconds later) and the menu gets the new lines
local function done(player, plans, plan)
    plan.support = V.clean(plan.support)
    A.touch(player)
    V.say(player, plan, function(line) plans.tell(player, line) end)
    plans.ok(player, 'support', 1)
end

function V.healCommand(player, words)
    local plans = A.plans
    local plan = plans.working(player)
    local what = string.lower(tostring(words[2] or ''))
    if what == '' or what == 'show' then
        local rows = type(plan.support) == 'table' and plan.support.heal or {}
        plans.tell(player, #rows > 0 and 'Tank healing (tank job, support job, White Mage, Red Mage, others, Regen; the first row that fits counts):' or
            'The plan has no tank healing rows: every healer uses its own Gambit.')
        for n, row in ipairs(rows) do
            plans.tell(player, string.format('  %d %s', n, rowWords(row)))
        end

        plans.tell(player, V.HEAL_USAGE)
        return
    end

    local function no(why)
        plans.no(player, 'support', '-', 'heal', why)
    end

    if what == 'add' then
        local row, why = { regen = false }, nil
        if words[3] ~= nil then
            row, why = rowFrom(words, 3)
        end

        if row == nil then
            return no(why)
        elseif type(plan.support) == 'table' and #plan.support.heal >= V.MAX_ROWS then
            return no(string.format('The plan has %d tank healing rows: that is the most it can have.', V.MAX_ROWS))
        end

        table.insert(editable(plan).heal, row)
        return done(player, plans, plan)
    end

    local rows = type(plan.support) == 'table' and plan.support.heal or {}
    local move = (what == 'up' or what == 'down' or what == 'remove') and what or nil
    local n = tonumber(string.match(tostring(move and words[3] or what), '^%d+$'))
    if n == nil then
        return no(V.HEAL_USAGE)
    elseif rows[n] == nil then
        return no(string.format('There is no tank healing row %d.', n))
    elseif move == 'remove' then
        table.remove(rows, n)
    elseif move ~= nil then
        local to = n + (move == 'up' and -1 or 1)
        if rows[to] ~= nil then
            rows[n], rows[to] = rows[to], rows[n]
        end
    else
        local row, why = rowFrom(words, 3)
        if row == nil then
            return no(why)
        end

        rows[n] = row
    end

    return done(player, plans, plan)
end

function V.musicCommand(player, words)
    local plans = A.plans
    local plan = plans.working(player)
    if words[2] == nil then
        local music = type(plan.support) == 'table' and plan.support.music or {}
        plans.tell(player, next(music) ~= nil and 'Songs and rolls of the plan:' or 'The plan names no songs or rolls.')
        for party = 1, 3 do
            local names = {}
            for _, field in ipairs(V.FIELDS) do
                names[#names + 1] = music[party] ~= nil and music[party][field] ~= nil and title(music[party][field]) or nil
            end

            if #names > 0 then
                plans.tell(player, string.format('  pt%d: %s', party, table.concat(names, ', ')))
            end
        end

        plans.tell(player, V.MUSIC_USAGE)
        return
    end

    local function no(why)
        plans.no(player, 'support', '-', 'music', why)
    end

    local party = A.partyWord(player, words[2])
    local field = string.lower(tostring(words[3] or ''))
    if party ~= nil and field == 'swap' and (words[4] == 'songs' or words[4] == 'rolls') then
        local music = type(plan.support) == 'table' and plan.support.music[party] or {}
        local rows = V.ROWS[string.sub(words[4], 1, 4)]
        for i, one in ipairs(rows[1]) do
            music[one], music[rows[2][i]] = music[rows[2][i]], music[one]
        end

        return done(player, plans, plan)
    end

    local isSong, isRoll = string.match(field, '^song[1-4]$') ~= nil, string.match(field, '^roll[1-4]$') ~= nil
    if party == nil or not (isSong or isRoll) or words[4] == nil then
        return no(V.MUSIC_USAGE)
    end

    -- ("Mage's Ballad II", "mages ballad ii", MAGES_BALLAD_II)
    local parts = {}
    for i = 4, #words do
        parts[#parts + 1] = tostring(words[i])
    end

    local name = string.gsub(string.upper(string.gsub(table.concat(parts, '_'), "'", '')), '[%-%s]+', '_')
    local off = name == 'OFF' or name == 'NONE' or name == '-' or name == '_'
    if not off and not (isSong and songOf[name] or isRoll and rollOf[name]) then
        return no(string.format('%s is no %s the plan can name.', title(name), isSong and 'song' or 'roll'))
    end

    local music = type(plan.support) == 'table' and plan.support.music[party] or {}
    local other = not off and V.clash(music, field, name) or nil
    if other ~= nil then
        return no(other == name and string.format('Party %d has %s already.', party, title(name)) or
            string.format('%s and %s cannot be told apart on a member: choose one of them.', title(other), title(name)))
    end

    local support = editable(plan)
    support.music[party] = support.music[party] or {}
    support.music[party][field] = not off and name or nil
    return done(player, plans, plan)
end

if type(A.plans) == 'table' and type(A.plans.COMMANDS) == 'table' then
    A.plans.COMMANDS.heal  = V.healCommand
    A.plans.COMMANDS.music = V.musicCommand
end

xi.alliance.support = V

return V
