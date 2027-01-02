-- (2026-12-31, Discord blitz) Plan > Support: the plan's tank healing rows, songs and rolls (alliance_support.lua).
--   1 the field in the plan: what is kept, a copy, a share; an older plan   2 the commands and the menu's lines
--   3 the row for a tank, the number for a healer   4 the active tank, and what the members are told once a second
--   5 songs and rolls: which rows a member gets, and when its rules go in again   6 what does not work yet
-- The real alliance_plans.lua, alliance_stand.lua and alliance_support.lua with stand-ins (alliance_plans_prelude.lua).
--   luajit test_alliance_support_1231.lua <server root>      (LUA_PATH=<server root>/?.lua;;)
local root = assert(arg[1], 'usage: test_alliance_support_1231.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check, A = T.plans, T.check, T.A
local realPrint, printed = print, {}
print = function(...) printed[#printed + 1] = table.concat({ ... }, ' ') end

-- (characters with local vars)
local entity = T.entity
T.entity = function(e)
    e.locals = {}
    e.getLocalVar = function(self, k) return self.locals[k] or 0 end
    e.setLocalVar = function(self, k, v) self.locals[k] = v end
    return entity(e)
end

local function same(a, b)
    return plans.text(a) == plans.text(b)
end

-- ---------------------------------------------------------------- 0. an older server file set: the field is kept as it is
do
    local raw = { support = { heal = { { job = 'PLD', whm = 55, regen = true } }, music = {} } }
    local plan = plans.clean(raw, true)
    check(plan.support ~= nil and plan.support.heal[1].whm == 55, 'without alliance_support.lua an own plan keeps the field as it is')
    check(plans.clean(raw, false).support == nil, '... and a share leaves it out')
end

package.preload['modules/custom/lua/bots_party'] = function() return {} end
xi.bots = { planned = function() return T.planned ~= false end }
A.PARTY_ROLES = { tanks = 1 }
local V = assert(loadfile(root .. '/modules/custom/lua/alliance_support.lua'))()
check(A.support == V and plans.COMMANDS.heal ~= nil and plans.COMMANDS.music ~= nil, 'it is published, with its two commands')

-- ---------------------------------------------------------------- 1. the field in the plan
do
    local good = { heal = { { job = 'PLD', sub = 'NIN', whm = 55, rdm = 60, other = 50, regen = true }, { regen = false } },
                   music = { [2] = { song1 = 'MAGES_BALLAD_II', song2 = 'MAGES_BALLAD', roll1 = 'EVOKERS_ROLL' } } }
    local plan = plans.clean({ support = good }, true)
    check(same(plan.support, good), 'a good field is kept - ' .. tostring(plans.text(plan.support)))
    check(plan.support ~= good and plan.support.heal[1] ~= good.heal[1], '... as a copy')
    check(same(plans.toShare(plan).support, good), 'a share carries it: it names nobody')
    check(same(plans.clean(assert(loadstring('return ' .. plans.text(plan)))(), true).support, good), 'and it comes back from the plan\'s text')
    check(plans.clean({}, true).support == nil and plans.clean({ support = { heal = {}, music = {} } }, true).support == nil, 'nothing in it: no field')
    check(plans.clean({ support = 'x' }, true).support == nil and plans.clean({ support = { heal = 3, music = { 'x' } } }, true).support == nil, 'nonsense: no field')

    local bad = V.clean({ heal = { { job = 'XYZ', sub = 7, whm = 0, rdm = 100, other = 55.5, regen = 'on' }, 'x' },
                          music = { { song1 = 'CURE', song2 = 'CHAOS_ROLL', roll1 = 'VICTORY_MARCH', roll2 = 'CHAOS_ROLL' }, [4] = { song1 = 'VICTORY_MARCH' } } })
    check(same(bad, { heal = { { regen = false } }, music = { { roll2 = 'CHAOS_ROLL' } } }), 'wrong values fall away - ' .. tostring(plans.text(bad)))
    local rows = {}
    for i = 1, 20 do
        rows[i] = { whm = i, regen = false }
    end

    check(#V.clean({ heal = rows }).heal == V.MAX_ROWS, 'at most ' .. V.MAX_ROWS .. ' rows')
    check(same(V.clean({ music = { { song1 = 'FIRE_CAROL', song2 = 'ICE_CAROL', roll1 = 'CHAOS_ROLL', roll2 = 'CHAOS_ROLL' } } }).music, { { song1 = 'FIRE_CAROL', roll1 = 'CHAOS_ROLL' } }),
        'two songs that cannot be told apart, or one roll twice: the first')
end

-- the songs against the game's own table (enhancing_song.lua): effect and tier
do
    local f = assert(io.open(root .. '/scripts/globals/spells/enhancing_song.lua', 'rb') or io.open(root .. '/scripts/globals/spells/enhancing/enhancing_song.lua', 'rb'),
        'enhancing_song.lua was not found')
    local text = f:read('*a')
    f:close()
    for _, song in ipairs(V.SONGS) do
        local tier, effect = text:match('%[xi%.magic%.spell%.' .. song[1] .. '%s*%] = { (%d), xi%.effect%.([%u_]+)')
        check(effect == song[2] and tonumber(tier) == song[3], song[1] .. ' gives ' .. song[2] .. ' ' .. song[3])
    end
end

-- ---------------------------------------------------------------- 2. the commands and the menu's lines
local function lines(player, word)
    local out = {}
    for _, line in ipairs(player.lines) do
        if line:find('squadpanel:' .. word .. '|', 1, true) then
            out[#out + 1] = line:sub(#'squadpanel:' + 1)
        end
    end

    return out
end

local function run(player, text)
    player.lines = {}
    local words = {}
    for word in text:gmatch('%S+') do
        words[#words + 1] = word
    end

    plans.command(player, words)
    return player.lines
end

do
    local player, c = T.world({})
    A.plan(player)
    run(player, 'heal')
    check(T.said(player, 'no tank healing rows') ~= nil and T.said(player, 'plan heal add') ~= nil, 'no rows: says so, and how')
    run(player, 'heal add')
    check(same(c.plan.support.heal, { { regen = false } }), 'add alone: a row for any tank that leaves all to the Gambits')
    check(lines(player, 'alhl')[1] == 'alhl|1|-|-|0|0|0|0' and lines(player, 'alok')[1] == 'alok|support|1', 'and the menu is told - ' .. table.concat(player.lines, ' / '))
    run(player, 'heal 1 pld nin 55 60% gambit on')
    check(lines(player, 'alhl')[1] == 'alhl|1|PLD|NIN|55|60|0|1', 'a row changed - ' .. table.concat(player.lines, ' / '))
    run(player, 'heal add NIN any 70 70 60 off')
    run(player, 'heal up 2')
    check(lines(player, 'alhl')[1] == 'alhl|1|NIN|-|70|70|60|0' and lines(player, 'alhl')[2] == 'alhl|2|PLD|NIN|55|60|0|1', 'moved up')
    run(player, 'heal up 1')
    check(lines(player, 'alhl')[1] == 'alhl|1|NIN|-|70|70|60|0', 'the first cannot go higher')
    run(player, 'heal down 1')
    check(lines(player, 'alhl')[1] == 'alhl|1|PLD|NIN|55|60|0|1', 'moved down')
    run(player, 'heal')
    check(T.said(player, '^  1 PLD NIN 55 60 gambit on$') ~= nil, 'as text')
    local before = plans.text(c.plan.support)
    for _, bad in ipairs({ { 'heal 9 pld nin 5 5 5 on', 'no tank healing row 9' }, { 'heal 1 xyz nin 5 5 5 on', 'xyz is no job' }, { 'heal 1 pld xyz 5 5 5 on', 'xyz is no job' },
        { 'heal 1 pld nin 100 5 5 on', '100 is no HP percent' }, { 'heal 1 pld nin 5 5 5', 'Regen is on or off' }, { 'heal fly', 'plan heal add' },
        { 'heal remove', 'plan heal add' }, { 'heal 1 pld', 'nothing is no job' } }) do
        run(player, bad[1])
        check(#lines(player, 'alno') == 1 and T.said(player, bad[2]) ~= nil and plans.text(c.plan.support) == before, bad[1] .. ': refused, nothing changed - ' .. table.concat(player.lines, ' / '))
    end

    run(player, 'heal remove 2')
    check(#c.plan.support.heal == 1, 'removed')
    for _ = 1, 20 do
        run(player, 'heal add')
    end

    check(#c.plan.support.heal == V.MAX_ROWS and T.said(player, 'the most it can have') ~= nil, 'no more than ' .. V.MAX_ROWS)
    for _ = 1, V.MAX_ROWS do
        run(player, 'heal remove 1')
    end

    check(c.plan.support == nil, 'the last row gone: no field')

    run(player, "music pt1 song1 Mage's Ballad II")
    check(lines(player, 'almu')[1] == 'almu|1|MAGES_BALLAD_II|-|-|-', 'a song as it is typed - ' .. table.concat(player.lines, ' / '))
    run(player, 'music pt1 song2 MAGES_BALLAD')
    run(player, 'music pt1 roll1 chaos roll')
    run(player, 'music pt3 roll2 EVOKERS_ROLL')
    check(lines(player, 'almu')[1] == 'almu|1|MAGES_BALLAD_II|MAGES_BALLAD|CHAOS_ROLL|-' and lines(player, 'almu')[2] == 'almu|3|-|-|-|EVOKERS_ROLL', 'songs and rolls by party')
    before = plans.text(c.plan.support)
    for _, bad in ipairs({ { 'music pt1 song2 mages ballad ii', 'has Mage\'s Ballad II already' }, { 'music pt1 roll2 CHAOS_ROLL', 'has Chaos Roll already' }, { 'music pt1 song1 cure', 'is no song' },
        { 'music pt4 song1 VICTORY_MARCH', 'plan music pt1' }, { 'music pt1 song5 VICTORY_MARCH', 'plan music pt1' }, { 'music pt1 swap', 'plan music pt1' }, { 'music pt1 song3 mages ballad', 'has Mage\'s Ballad already' }, { 'music pt1 roll1 VICTORY_MARCH', 'is no roll' }, { 'music pt1 song1', 'plan music pt1' } }) do
        run(player, bad[1])
        check(#lines(player, 'alno') == 1 and T.said(player, bad[2]) ~= nil and plans.text(c.plan.support) == before, bad[1] .. ': refused - ' .. table.concat(player.lines, ' / '))
    end

    run(player, 'music pt2 song1 FIRE_CAROL')
    run(player, 'music pt2 song2 ICE_CAROL')
    check(T.said(player, 'cannot be told apart') ~= nil and c.plan.support.music[2].song2 == nil, 'two Carols: refused, with the reason')
    run(player, 'music')
    check(T.said(player, "^  pt1: Mage's Ballad II, Mage's Ballad, Chaos Roll$") ~= nil, 'as text')
    for _, w in ipairs({ 'pt1 song1', 'pt1 song2', 'pt1 roll1', 'pt2 song1', 'pt3 roll2' }) do
        run(player, 'music ' .. w .. ' off')
    end

    check(c.plan.support == nil, 'all off: no field')
    check(V.title('GODDESSS_HYMNUS') == "Goddess's Hymnus" and V.title('CHAOS_ROLL') == 'Chaos Roll' and V.title('MAGUSS_ROLL') == "Magus's Roll" and V.title('VALOR_MINUET_IV') == 'Valor Minuet IV', 'names as the game writes them')
    -- no line of the menu is longer than a chat line, whatever the plan names
    local longest = 0
    for _, a in ipairs(V.SONGS) do longest = math.max(longest, #a[1]) end
    for _, a in ipairs(V.ROLLS) do longest = math.max(longest, #a) end
    check(#'squadpanel:almu|3|' + 4 * longest + 3 <= plans.LINE, 'an almu line fits')
end

-- the whole answer of the plan has the part
do
    local player, c = T.world({ { name = 'Oriel', job = 'PLD', sub = 'NIN' } })
    A.plan(player)
    run(player, 'heal add PLD any 55 60 50 on')
    for _, e in ipairs({ player, c.out[1] }) do
        e.locals = {}
        e.getLocalVar = function(self, k) return self.locals[k] or 0 end
        e.setLocalVar = function(self, k, v) self.locals[k] = v end
    end

    GetPlayerByID = function(id) return id == c.out[1].id and c.out[1] or (id == player.id and player or nil) end
    player:setLocalVar(V.VAR.tank, c.out[1].id)
    run(player, 'ui')
    check(#lines(player, 'alhl') == 1 and lines(player, 'alhn')[1] == 'alhn|Oriel|PLD|NIN|1' and #lines(player, 'alend') == 1, 'the plan\'s answer has it - ' .. tostring(lines(player, 'alhn')[1]) .. ' ' .. table.concat(printed, ' / '))
    run(player, 'ui same 0')
    check(T.said(player, 'alpart|support') ~= nil, 'as a part of its own')
end

-- ---------------------------------------------------------------- 3. the row for a tank, the number for a healer
do
    local s = V.clean({ heal = { { job = 'PLD', sub = 'NIN', whm = 55, rdm = 60, regen = true }, { job = 'NIN', other = 40 }, { sub = 'WAR', whm = 10 }, { whm = 20 } } })
    local function at(job, sub) local _, n = V.rowFor(s, job, sub) return n end
    check(at('PLD', 'NIN') == 1 and at('NIN', 'DRK') == 2 and at('PLD', 'WAR') == 3 and at('WAR', nil) == 4, 'the first row that fits; any fits a tank without a support job')
    check(select(2, V.rowFor(V.clean({ heal = { { job = 'PLD' } } }), 'NIN', 'WAR')) == 0 and select(2, V.rowFor(nil, 'PLD', 'WAR')) == 0, 'none')
    local row = V.rowFor(s, 'PLD', 'NIN')
    check(V.valueFor(row, 3) == 55 and V.valueFor(row, 5) == 60 and V.valueFor(row, 20) == 0 and V.valueFor(nil, 3) == 0, 'White Mage, Red Mage, others without a number: 0, the Gambit\'s own')
    check(V.valueFor(V.rowFor(s, 'NIN', 'DRK'), 3) == 0 and V.valueFor(V.rowFor(s, 'NIN', 'DRK'), 7) == 40, 'a White Mage does not read "others"')
end

-- ---------------------------------------------------------------- 4. the active tank, told once a second
do
    package.preload['modules/custom/lua/squad_jobs'] = function() return { inRole = function(e) return e.tankRole == true end } end
    A.mainTank = function(controller)
        for _, m in ipairs(A.role(controller, 'tanks')) do
            if m:isAlive() and not m:hasStatusEffect(xi.effect.WEAKNESS) then return m end
        end
    end
    A.hasRole = function(member, role) return role == 'tanks' and member.tankRole == true end
    A.calls = { planValue = function() return nil end }
    A.controllerOf = function() return T.boss end
    assert(loadfile(root .. '/modules/custom/lua/alliance_stand.lua'))()
    local player, c = T.world({ { name = 'Oriel', job = 'PLD', sub = 'NIN', tankRole = true }, { name = 'Rune', job = 'NIN', sub = 'DRK', tankRole = true },
                                { name = 'Mira', job = 'WHM', sub = 'BLM' }, { name = 'Red', job = 'RDM', sub = 'WHM' }, { name = 'Paku', job = 'SCH', sub = 'RDM' } })
    T.boss = player
    A.plan(player).roles = { tanks = { 'oriel', 'rune' } }
    c.plan.support = V.clean({ heal = { { job = 'PLD', sub = 'NIN', whm = 55, rdm = 60, other = 50, regen = true }, { job = 'NIN', whm = 75 }, { job = 'RDM', whm = 90 } } })
    local mob = T.entity({ id = 17000001, name = 'Kirin', mob = true })
    local oriel, rune, mira, red, paku = c.out[1], c.out[2], c.out[3], c.out[4], c.out[5]
    local byId = {}
    for _, e in ipairs({ player, oriel, rune, mira, red, paku, mob }) do
        byId[e.id] = e
        e.locals, e.alive = {}, true
        e.getLocalVar = function(self, k) return self.locals[k] or 0 end
        e.setLocalVar = function(self, k, v) self.locals[k] = v end
        e.isAlive = function(self) return self.alive end
        e.isEngaged = function(self) return self.fights ~= nil end
        e.getTarget = function(self) return self.fights end
        e.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
    end

    GetPlayerByID = function(id) return byId[id] end
    local function second(n)
        for _ = 1, n or 1 do
            T.now = T.now + 1
            A.stand.publish(player)
        end
    end

    local function told(e) return e.locals[V.VAR.tank], e.locals[V.VAR.hpp], e.locals[V.VAR.regen] end
    local function is(e, tank, hpp, regen, label)
        local a, b, r = told(e)
        check(a == tank.id and b == hpp and r == regen, string.format('%s: %s tank %s (%s), HP %s, Regen %s', label, e.name, tostring(a), tank.name, tostring(b), tostring(r)))
    end

    second()
    is(mira, oriel, 55, 1, 'before the fight, the main tank')
    is(red, oriel, 60, 1, 'before the fight')
    is(paku, oriel, 50, 1, 'before the fight')
    player.fights, oriel.fights, rune.fights, mob.fights = mob, mob, mob, oriel
    second(4)
    is(mira, oriel, 55, 1, 'the main tank has it')
    mob.fights = rune
    second(2)
    is(mira, oriel, 55, 1, 'the off tank has it for a moment: no change')
    second(3)
    is(mira, rune, 75, 0, 'the off tank has held it for some seconds: it is the active tank, with its own row')
    is(red, rune, 0, 0, 'no number in that row: the Gambit\'s own')
    mob.fights = paku
    second(6)
    is(mira, rune, 75, 0, 'the monster on a mage: the tank stays')
    mob.fights = oriel
    second(5)
    is(mira, oriel, 55, 1, 'the main tank took it back')
    oriel.alive, oriel.fights, mob.fights = false, nil, rune
    second(1)
    is(mira, rune, 75, 0, 'the main tank died: the next one at once')
    oriel.alive, oriel.effects = true, { [xi.effect.WEAKNESS] = true }
    mob.fights = paku
    second(2)
    is(mira, rune, 75, 0, 'the main tank weakened: still the next one')
    oriel.effects = nil

    -- the player tanks: with the role Tank he is it, without it his tanks are
    player.tankRole, mob.fights, oriel.fights = true, player, mob
    second(6)
    is(mira, player, 90, 0, 'the player holds it with the role Tank')
    player.tankRole = false
    second(6)
    is(mira, oriel, 55, 1, 'the player has it without the role Tank: the main tank')

    -- a healer that fights another monster heals the tank of that one
    local add = T.entity({ id = 17000002, name = 'Seiryu', mob = true })
    add.alive, add.isAlive, add.getPos, add.getTarget = true, mob.isAlive, mob.getPos, function(self) return self.fights end
    rune.fights, red.fights, add.fights, mob.fights = add, add, rune, oriel
    second(5)
    is(red, rune, 0, 0, 'on the second monster its own tank')
    is(mira, oriel, 55, 1, 'the others: the first monster\'s')

    -- the player only heals and fights nothing: the tanks' monster
    player.fights, red.fights, rune.fights, oriel.fights, mob.fights = nil, nil, mob, mob, rune
    second(6)
    is(mira, rune, 75, 0, 'nobody but the tanks fights: their monster')

    T.planned = false
    second()
    check(told(mira) == 0 and mira.locals[V.VAR.hpp] == 0 and player.locals[V.VAR.tank] == 0, 'without plans nothing is told')
    T.planned = nil
    second()
    T.plansOn = false
    second()
    check(mira.locals[V.VAR.hpp] == 0 and mira.locals[V.VAR.tank] ~= 0, 'no plan to read: the tank, but no number')
    T.plansOn = nil
    c.plan.support = nil
    second()
    check(mira.locals[V.VAR.hpp] == 0 and mira.locals[V.VAR.regen] == 0 and mira.locals[V.VAR.tank] == rune.id, 'no rows: the active tank, the Gambits\' numbers')
end

-- ---------------------------------------------------------------- 5. songs and rolls
do
    local player, c = T.world({ { name = 'Bardy', job = 'BRD', sub = 'WHM' }, { name = 'Cory', job = 'COR', sub = 'NIN', pt = 2 }, { name = 'Mira', job = 'WHM', sub = 'BLM' } })
    T.boss = player
    run(player, 'music') -- (the first command reads the plan that was kept)
    A.plan(player).support = V.clean({ music = { { song1 = 'VICTORY_MARCH', song2 = 'VALOR_MINUET_IV', roll1 = 'CHAOS_ROLL' }, { roll1 = 'SAMURAI_ROLL', roll2 = 'CHAOS_ROLL' } } })
    local bard, cor, mira = c.out[1], c.out[2], c.out[3]
    local rows = V.expand('plansongs', { entity = bard })
    check(#rows == 2 and rows[1][2][2] == 'VICTORY_MARCH' and rows[1][1][1] == 'NOT_STATUS' and rows[1][1][2].effect == 'MARCH' and rows[1][1][2].tier == 2 and rows[2][2][2] == 'VALOR_MINUET_IV',
        'a Bard: a row for each song, while a member lacks that very song')
    rows = V.expand('planrolls', { entity = cor })
    check(#rows == 2 and rows[1][2][1] == 'ja' and rows[1][2][2] == 'SAMURAI_ROLL' and rows[1][1][2] == 'SAMURAI_ROLL' and rows[2][2][2] == 'CHAOS_ROLL', 'a Corsair of party 2: that party\'s rolls')
    check(#V.expand('plansongs', { entity = cor }) == 0 and #V.expand('plansongs', { list = {} }) == 0, 'a party without songs, and a list made for nobody: no rows')
    local was = V.key(player, bard)
    check(was == 'VICTORY_MARCH,VALOR_MINUET_IV;' and V.key(player, mira) == '', 'its rules depend on them; those of a White Mage do not - ' .. was)
    xi.magic = { spell = {} }
    run(player, 'music pt1 song2 BLADE_MADRIGAL')
    check(V.key(player, bard) ~= was, 'a change puts them in again')
    was = V.key(player, bard)
    bard.pt = 2
    check(V.key(player, bard) ~= was, 'so does another party')
    bard.pt = 1

    -- ---------------------------------------------------------------- 6. what does not work yet
    local rulesOf = {}
    package.loaded['modules/custom/lua/squad_rulesets'] = { memberRules = rulesOf }
    xi.magic = { spell = { VICTORY_MARCH = 420, BLADE_MADRIGAL = 400 } }
    bard.hasSpell = function(_, id) return id == 420 or bard.knows end
    bard.getSubLvl = function() return 37 end
    GetSpell = function() return { getLevel = function(_, job) return job == 10 and 60 or 0 end } end
    local function notes()
        local out = {}
        for _, n in ipairs(V.notes(player)) do out[#out + 1] = n[1] .. ' ' .. n[2] end
        return table.concat(out, ' / ')
    end

    rulesOf[bard.id], rulesOf[cor.id] = { { action = { 'family', 'MARCH' } } }, { { action = { 'planrolls' } } }
    check(notes() == '1 Bardy has no rule "Songs from the plan" / 1 no Corsair in this party', 'a Bard without the rule, a party without a Corsair - ' .. notes())
    rulesOf[bard.id] = { { action = { 'plansongs' } } }
    check(notes() == "1 Bardy can't sing Blade Madrigal / 1 no Corsair in this party", 'a song it does not know - ' .. notes())
    bard.knows = true
    check(notes() == '1 no Corsair in this party', 'and once it does - ' .. notes())
    rulesOf[bard.id] = { { on = false, action = { 'plansongs' } } }
    check(notes():find('has no rule', 1, true) ~= nil, 'a rule that is switched off is none')
    rulesOf[bard.id] = nil
    check(notes() == '1 no Corsair in this party', 'rules that are not known are not blamed')
    c.plan.roles.healers, c.plan.support.heal = { 'mira' }, { { whm = 50, regen = false } }
    rulesOf[mira.id] = { { target = 'PARTY', action = { 'family', 'CURE' } } }
    check(notes():find('0 no healer has a rule for the target Active tank', 1, true) == 1, 'tank healing rows no healer asks for - ' .. notes())
    rulesOf[mira.id] = { { target = 'ACTIVE_TANK', action = { 'family', 'CURE' } } }
    check(notes():find('Active tank', 1, true) == nil, 'and once one does - ' .. notes())
    run(player, 'check ui')
    check(T.said(player, 'alck|pt1 songs and rolls: no Corsair in this party|support|pt1') ~= nil, 'the plan check says it - ' .. table.concat(player.lines, ' / '))
end

-- ---------------------------------------------------------------- 7. two Bards, two Corsairs in one party (the owner, 2026-12-31)
do
    local player, c = T.world({ { name = 'Dahlia', job = 'BRD', sub = 'WHM' }, { name = 'Orsin', job = 'BRD', sub = 'NIN' }, { name = 'Vex', job = 'COR', sub = 'NIN' },
                                { name = 'Mira', job = 'WHM', sub = 'BRD' } })
    T.boss, xi.magic = player, { spell = {} }
    run(player, 'music')
    local dahlia, orsin, vex, mira = c.out[1], c.out[2], c.out[3], c.out[4]
    local rulesOf = {}
    package.loaded['modules/custom/lua/squad_rulesets'] = { memberRules = rulesOf }
    rulesOf[mira.id] = { { action = { 'family', 'CURE' } } }
    local function does(member, kind) return table.concat(V.namesFor(member, kind or 'song', player), ' ') end
    run(player, 'music pt1 song1 VICTORY_MARCH')
    run(player, 'music pt1 song2 VALOR_MINUET_IV')
    check(does(dahlia) == 'VICTORY_MARCH VALOR_MINUET_IV' and does(orsin) == does(dahlia), 'nothing for the second Bard: it helps with the first two')
    run(player, 'music pt1 song3 BLADE_MADRIGAL')
    run(player, 'music pt1 song4 ADVANCING_MARCH')
    check(does(dahlia) == 'VICTORY_MARCH VALOR_MINUET_IV' and does(orsin) == 'BLADE_MADRIGAL ADVANCING_MARCH', 'a row each - ' .. does(orsin))
    local rows = V.expand('plansongs', { entity = orsin })
    check(#rows == 2 and rows[1][2][2] == 'BLADE_MADRIGAL' and rows[2][2][2] == 'ADVANCING_MARCH', 'its rules are the second row')
    check(lines(player, 'almx')[1] == 'almx|1|BLADE_MADRIGAL|ADVANCING_MARCH|-|-' and lines(player, 'almp')[1] == 'almp|1|song|Dahlia|Orsin' and lines(player, 'almp')[2] == 'almp|1|roll|Vex|-',
        'the menu gets the row and the names - ' .. table.concat(player.lines, ' / '))
    run(player, 'music pt1 song4 VICTORY_MARCH')
    check(T.said(player, 'has Victory March already') ~= nil and c.plan.support.music[1].song4 == 'ADVANCING_MARCH', 'the first Bard\'s song for the second one: refused')
    local was = V.key(player, dahlia)
    run(player, 'music pt1 swap songs')
    check(does(dahlia) == 'BLADE_MADRIGAL ADVANCING_MARCH' and does(orsin) == 'VICTORY_MARCH VALOR_MINUET_IV' and V.key(player, dahlia) ~= was, 'swapped, and their rules go in again')
    run(player, 'music pt1 swap songs')
    dahlia.isAlive = function() return false end
    check(does(orsin) == 'BLADE_MADRIGAL ADVANCING_MARCH', 'the first one dead: the second keeps its own')

    check(does(mira) == 'VICTORY_MARCH VALOR_MINUET_IV' and #V.performers(player, 1, 'song') == 2, 'a White Mage / Bard without the rule is no Bard here')
    rulesOf[mira.id] = { { action = { 'plansongs' } } }
    local who = V.performers(player, 1, 'song')
    check(#who == 3 and who[3] == mira and does(mira) == 'VICTORY_MARCH VALOR_MINUET_IV', 'with the rule it is the third: helps with the first two')

    run(player, 'music pt1 roll3 HUNTERS_ROLL')
    check(does(vex, 'roll') == 'HUNTERS_ROLL', 'one Corsair and only the second row filled: it does that one')
    run(player, 'music pt1 roll1 CHAOS_ROLL')
    local function noted(text) for _, n in ipairs(V.notes(player)) do if n[2] == text then return true end end return false end
    check(does(vex, 'roll') == 'CHAOS_ROLL' and noted('no second Corsair in this party'), 'both rows and one Corsair: said')

    -- the player is a Bard himself: after his squad
    player.getMainJob = function() return 10 end
    who = V.performers(player, 1, 'song')
    check(who[1] == dahlia and who[2] == orsin and who[3] == player, 'the player comes after his Bards')

    -- the line-up names one that is not out
    c.plan.slots[1][6] = { name = 'marlow', job = 'COR' }
    run(player, 'music pt1 roll4 FIGHTERS_ROLL')
    local seen = false
    for _, line in ipairs(lines(player, 'almp')) do seen = seen or line == 'almp|1|roll|Vex|Marlow*' end
    check(seen, 'one of the line-up that is not out: with a star - ' .. table.concat(lines(player, 'almp'), ' / '))
    check(#V.clean({ music = { { song1 = 'VICTORY_MARCH', song3 = 'VICTORY_MARCH', roll1 = 'CHAOS_ROLL', roll4 = 'CHAOS_ROLL', song4 = 'BLADE_MADRIGAL' } } }).music == 1
        and V.clean({ music = { { song1 = 'VICTORY_MARCH', song3 = 'VICTORY_MARCH' } } }).music[1].song3 == nil, 'a share with the same song twice: once')
end

print = realPrint
T.done()
