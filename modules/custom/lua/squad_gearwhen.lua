-----------------------------------
-- squad_gearwhen.lua (2027-01-01, "When to wear"): which gear sets a player's squad mates of one job wear, and when.
--
-- One list per player and job, shared by every mate of that job, like the gear sets themselves (squad_gearsets.lua).
-- A row says WHEN (a mode or an action), which set as a cast or a shot begins (precast), which set when it lands
-- (midcast; for everything without a cast time the only one), and, if need be, a CONDITION. Every row that fits is laid
-- over the ones before it, the widest first and the most exact last; rows with a condition come after all of those, in the
-- list's order. No row replaces another one: a set only fills the slots it names (modules/custom/v2/gearswap.lua wears it).
--
-- A row as it is kept and sent (no spaces, no "|", no "<" or ">": it travels in a chat line):
--   <when>;<precast set>;<midcast set>;<condition>          the sets by their NUMBER (0 = no change), e.g.  sk33;0;5;
--   <when>;<precast set>;<midcast set>;<condition>;<mate>   (2027-01-02) only for the mate with that card id. Its own rows are
--                                                           laid over every row the whole job shares, those with a condition too
--   when:  mfight midle mrest                               in a fight, out of a fight, resting
--          ma  sk<skill>  el<element>  fa<family>  sp<spell>       spells, widest first
--          ja  jg<group>  ja<ability>                              job abilities
--          ws  ws<weapon skill>      ra (ranged attack)      pa  pg<rage|ward>  pa<pact>   (Blood Pacts)
--   condition: one word, or and(..,..) / or(..,..) of them, nested:
--          wd           the weather or the day is of the spell's element (spells only)
--          night day    18:00-6:00, 6:00-18:00 (as the game's own "Nighttime" gear counts)
--          hpb50 hpa50  its HP below 50 %, 50 % or more; mpb / mpa its MP; tpb1000 / tpa1000 its TP
--          st<effect>   it has that status effect
--          nm           its target is a notorious monster
--          hrb85        (2027-01-02) it would hit its target less than 85 % of the time, in its gear WITHOUT the rows that have a
--                       condition (else the accuracy set switches itself off again). Not for spells, shots and Blood Pacts
--          mrb70        (2027-01-02) this spell would land unresisted on its target less than 70 % of the time, as the server works
--                       it out from magic accuracy, magic evasion and level, in the gear the other rows give it. Spells only, and
--                       only the Midcast: it is asked as the cast begins, when the target is known. Never true for a spell on
--                       a friend, a target that is immune, blue magic and geomancy
--          lva3         its target is 3 levels or more above it
--          hate         an enemy has it as its target
--          pet          its pet is out         sj13   its support job (the job's number)
--
-- The sets are named by number, so a renamed set is followed by itself. A deleted set's number goes to the next new set:
-- W.dropSet takes it out of the rows first (squad_gearset_ui.lua, delete).
--
-- The database is the map server's (modules/custom/cpp/squad_gearsets.h GetSquadGearWhen, SaveSquadGearWhen), looked up
-- when used. A library: registers nothing.
-----------------------------------
local W = {}

W.MAX = 60       -- rows per job, those for one mate too
W.SET_MAX = 32   -- a set's number (squad_gearsets.lua G.MAX)
W.HIT_MARGIN = 3 -- (hrb) while sets with a condition are on, it must hit this much better before they come off
W.TEXT_MAX = 80  -- bytes in a row (a menu command holds 120)
W.LEAVES_MAX = 8 -- words in one condition
W.DEPTH_MAX = 4

W.MODES = { fight = 'In a fight', idle = 'Out of a fight', rest = 'Resting' }
W.SKILLS =
{
    [32] = 'Divine magic', [33] = 'Healing magic', [34] = 'Enhancing magic', [35] = 'Enfeebling magic', [36] = 'Elemental magic',
    [37] = 'Dark magic', [38] = 'Summoning magic', [39] = 'Ninjutsu', [40] = 'Songs', [43] = 'Blue magic', [44] = 'Geomancy',
}
W.ELEMENTS = { 'Fire spells', 'Ice spells', 'Wind spells', 'Earth spells', 'Thunder spells', 'Water spells', 'Light spells', 'Dark spells' }

-- The game has no kind for a job ability: these groups are ours (ability ids, modules/custom/lua/squad_ja_jobs_data.lua)
W.GROUPS =
{
    waltz    = { name = 'Waltzes', 190, 191, 192, 193, 194, 195, 262, 311 },
    samba    = { name = 'Sambas', 184, 185, 186, 187, 188, 189 },
    step     = { name = 'Steps', 201, 202, 203, 312 },
    flourish = { name = 'Flourishes', 204, 205, 206, 207, 208, 209, 264, 313, 314 },
    jig      = { name = 'Jigs', 196, 197, 381 },
    roll     = { name = 'Phantom Rolls', 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117,
        118, 119, 120, 121, 122, 302, 303, 304, 305, 390, 391 },
    shot     = { name = 'Quick Draw', 125, 126, 127, 128, 129, 130, 131, 132 },
    jump     = { name = 'Jumps', 66, 67, 68, 260, 293 },
    rune     = { name = 'Runes', 358, 359, 360, 361, 362, 363, 364, 365 },
}
W.PACT_GROUPS = { rage = 'Blood Pacts: Rage', ward = 'Blood Pacts: Ward' }

local groupOf = {} -- [ability id] = { [group] = true }
for group, ids in pairs(W.GROUPS) do
    for _, id in ipairs(ids) do
        groupOf[id] = groupOf[id] or {}
        groupOf[id][group] = true
    end
end

-- how wide a row is: 1 the widest
local WIDTH = { all = 1, skill = 2, element = 3, family = 4, group = 2, one = 5 }

-- the kinds with a cast or an aim of their own: only these have a precast
W.STARTS = { ma = true, ra = true }

local function num(text, low, high)
    local n = string.match(text or '', '^%d+$') and tonumber(text) or nil
    return (n and n >= low and n <= high) and n or nil
end

-----------------------------------
-- when
-----------------------------------

-- a "when" word -> { kind, by, id } | nil
function W.readWhen(text)
    text = tostring(text or '')
    local mode = string.match(text, '^m(%l+)$')
    if mode and W.MODES[mode] then
        return { kind = 'mode', by = 'all', id = mode }
    elseif text == 'ma' or text == 'ja' or text == 'ws' or text == 'ra' then
        return { kind = text, by = 'all' }
    elseif text == 'pa' then
        return { kind = 'pact', by = 'all' }
    end

    local head, rest = string.sub(text, 1, 2), string.sub(text, 3)
    if head == 'sk' then
        local id = num(rest, 1, 255)
        return (id and W.SKILLS[id]) and { kind = 'ma', by = 'skill', id = id } or nil
    elseif head == 'el' then
        local id = num(rest, 1, 8)
        return id and { kind = 'ma', by = 'element', id = id } or nil
    elseif head == 'jg' then
        return W.GROUPS[rest] and { kind = 'ja', by = 'group', id = rest } or nil
    elseif head == 'pg' then
        return W.PACT_GROUPS[rest] and { kind = 'pact', by = 'group', id = rest } or nil
    end

    local one = { fa = { 'ma', 'family' }, sp = { 'ma', 'one' }, ja = { 'ja', 'one' }, ws = { 'ws', 'one' }, pa = { 'pact', 'one' } }
    local id = one[head] and num(rest, 1, 65535) or nil
    return id and { kind = one[head][1], by = one[head][2], id = id } or nil
end

function W.writeWhen(row)
    if row.kind == 'mode' then
        return 'm' .. row.id
    elseif row.by == 'all' then
        return row.kind == 'pact' and 'pa' or row.kind
    elseif row.by == 'skill' then
        return 'sk' .. row.id
    elseif row.by == 'element' then
        return 'el' .. row.id
    elseif row.by == 'family' then
        return 'fa' .. row.id
    elseif row.by == 'group' then
        return (row.kind == 'pact' and 'pg' or 'jg') .. row.id
    end

    return ({ ma = 'sp', ja = 'ja', ws = 'ws', pact = 'pa' })[row.kind] .. row.id
end

-----------------------------------
-- conditions: a tree, though the menu shows one word a row at first
-----------------------------------

-- word = { lowest, highest } for the ones with a number
W.CONDITIONS =
{
    wd = {}, night = {}, day = {}, nm = {},
    hpb = { 1, 100 }, hpa = { 1, 100 }, mpb = { 1, 100 }, mpa = { 1, 100 }, tpb = { 1, 3000 }, tpa = { 1, 3000 }, st = { 1, 65535 },
    hrb = { 1, 99 }, mrb = { 1, 99 }, lva = { 1, 99 }, hate = {}, pet = {}, sj = { 1, 22 },
}

-- -> the tree | nil, why
function W.readCondition(text)
    local at, leaves = 1, 0
    local read

    read = function(depth)
        if depth > W.DEPTH_MAX then
            return nil, 'the condition has too many levels'
        end

        local word = string.match(text, '^%l+', at)
        if word == nil then
            return nil, 'the condition could not be read'
        end

        at = at + #word
        if word == 'and' or word == 'or' then
            if string.sub(text, at, at) ~= '(' then
                return nil, 'the condition could not be read'
            end

            at = at + 1
            local node = { op = word, items = {} }
            while true do
                local item, why = read(depth + 1)
                if item == nil then
                    return nil, why
                end

                node.items[#node.items + 1] = item
                local mark = string.sub(text, at, at)
                at = at + 1
                if mark == ')' then
                    return node
                elseif mark ~= ',' then
                    return nil, 'the condition could not be read'
                end
            end
        end

        local range = W.CONDITIONS[word]
        if range == nil then
            return nil, string.format('"%s" is no condition', word)
        end

        leaves = leaves + 1
        if leaves > W.LEAVES_MAX then
            return nil, string.format('a condition has at most %d parts', W.LEAVES_MAX)
        end

        local digits = string.match(text, '^%d+', at)
        if range[1] == nil then
            return digits == nil and { c = word } or nil, 'the condition could not be read'
        end

        local v = num(digits, range[1], range[2])
        if v == nil then
            return nil, string.format('"%s" needs a number from %d to %d', word, range[1], range[2])
        end

        at = at + #digits
        return { c = word, v = v }
    end

    local tree, why = read(1)
    if tree == nil then
        return nil, why
    elseif at <= #text then
        return nil, 'the condition could not be read'
    end

    return tree
end

function W.writeCondition(node)
    if node == nil then
        return ''
    elseif node.op then
        local out = {}
        for i, item in ipairs(node.items) do
            out[i] = W.writeCondition(item)
        end

        return node.op .. '(' .. table.concat(out, ',') .. ')'
    end

    return node.c .. (node.v or '')
end

local function uses(node, word)
    if node == nil then
        return false
    elseif node.op then
        for _, item in ipairs(node.items) do
            if uses(item, word) then
                return true
            end
        end

        return false
    end

    return node.c == word
end

local function ask(f)
    local ok, out = pcall(f)
    if ok then
        return out
    end

    return nil
end

-- the element of the weather where it stands and of the day
local function skyIs(bot, element)
    if (element or 0) == 0 then
        return false
    end

    if ask(function() return VanadielDayElement() end) == element then
        return true
    end

    return ask(function() return xi.data.element.getWeatherElement(bot:getWeather()) end) == element
end

local function isNight()
    local hour = tonumber(ask(function() return VanadielHour() end))
    if hour == nil then
        return nil
    end

    return hour < 6 or hour >= 18
end

-- the enemy it fights: its own target, or, while it stands back, the one a member of its party fights
local function enemyOf(bot)
    local function of(e)
        return ask(function()
            return e:isEngaged() and e:getTarget() or nil
        end)
    end

    local foe = of(bot)
    if foe ~= nil then
        return foe
    end

    for _, member in pairs(ask(function() return bot:getParty() end) or {}) do
        foe = of(member)
        if foe ~= nil then
            return foe
        end
    end

    return ask(function() return bot:getTarget() end)
end

-- how often it would hit what it fights, in percent, without the gear its conditions put on (ctx.gain: the accuracy of that
-- gear, gearswap.lua S.gainOf); nil: it strikes nothing
local function hitRate(bot, ctx)
    return ask(function()
        local foe = bot:isEngaged() and bot:getTarget() or nil
        return foe and 100 * xi.combat.physicalHitRate.getPhysicalHitRate(bot, foe, -(ctx and ctx.gain or 0), 0, false) or nil
    end)
end

-- how often this spell would land unresisted on that enemy, in percent, in what the caster wears now; nil: it cannot be resisted, or
-- the gear makes no difference (immune), or this spell's numbers are not known here
function W.magicRate(bot, foe, id)
    return ask(function()
        if not foe:isMob() then
            return nil
        end

        local spell = GetSpell(id)
        local p = { magicalElement = spell:getElement(), skillType = spell:getSkillType(), spellGroup = spell:getSpellGroup() }
        local nuke, curse = xi.spells.damage.pTable[id], xi.spells.enfeebling
        local effect, stat, bonus = curse.getAccuracyData(id)
        if nuke ~= nil then
            p.actorStat, p.bonusMacc = nuke[1], nuke[2]
        elseif effect ~= nil then
            p.effectId, p.actorStat, p.bonusMacc = effect, stat, bonus
        elseif p.skillType == xi.skill.SINGING then
            p.effectId, p.bonusMacc = curse.getSongAccuracyData(bot, id)
            p.actorStat = xi.mod.CHR
            if p.effectId == nil then
                return nil
            end
        elseif p.skillType == xi.skill.DARK_MAGIC then -- (Drain, Aspir, the Absorb spells)
            local row = xi.spells.absorb.absorbStatData[id]
            p.effectId, p.actorStat = row and row.downEffect or nil, xi.mod.INT
        else
            return nil
        end

        if (p.effectId or 0) > 0 and xi.data.statusEffect.isTargetImmune(foe, p.effectId, p.magicalElement) then
            return nil
        end

        p.magicBurstTier = xi.combat.magicBurst.getMagicBurstTier(foe, p.magicalElement)
        return 100 * xi.combat.magicHitRate.getMagicHitRate(bot, foe, p)
    end)
end

local function attacked(bot)
    return ask(function()
        for _, foe in pairs(bot:getNotorietyList()) do
            local at = foe:isAlive() and foe:getTarget() or nil
            if at ~= nil and at:getID() == bot:getID() then
                return true
            end
        end

        return false
    end) == true
end

local TEST =
{
    hrb   = function(bot, v, _, ctx)
        local rate = hitRate(bot, ctx)
        return rate ~= nil and rate < v + ((ctx and ctx.gain or 0) > 0 and W.HIT_MARGIN or 0)
    end,
    -- (before the cast begins nobody can say whom the spell is for: ctx.asks, and gearswap.lua S.started asks again)
    mrb   = function(bot, v, _, ctx)
        if ctx == nil then
            return false
        elseif ctx.foe == nil then
            ctx.asks = true
            return false
        end

        local rate = W.magicRate(bot, ctx.foe, ctx.spell)
        return rate ~= nil and rate < v
    end,
    lva   = function(bot, v)
        return ask(function() return enemyOf(bot):getMainLvl() - bot:getMainLvl() >= v end) == true
    end,
    hate  = attacked,
    pet   = function(bot) return ask(function() return bot:getPet():isAlive() end) == true end,
    sj    = function(bot, v) return ask(function() return bot:getSubJob() end) == v end,
    wd    = function(bot, _, element) return skyIs(bot, element) end,
    night = function() return isNight() == true end,
    day   = function() return isNight() == false end,
    nm    = function(bot) return ask(function() return enemyOf(bot):isNM() end) == true end,
    hpb   = function(bot, v) return (ask(function() return bot:getHPP() end) or 100) < v end,
    hpa   = function(bot, v) return (ask(function() return bot:getHPP() end) or 0) >= v end,
    mpb   = function(bot, v) return (ask(function() return bot:getMPP() end) or 100) < v end,
    mpa   = function(bot, v) return (ask(function() return bot:getMPP() end) or 0) >= v end,
    tpb   = function(bot, v) return (ask(function() return bot:getTP() end) or 3000) < v end,
    tpa   = function(bot, v) return (ask(function() return bot:getTP() end) or 0) >= v end,
    st    = function(bot, v) return ask(function() return bot:hasStatusEffect(v) end) == true end,
}

-- is the condition true for this body now? element: of the spell it casts (nil for anything else); ctx: W.resolve
function W.holds(node, bot, element, ctx)
    if node == nil then
        return true
    elseif node.op then
        for _, item in ipairs(node.items) do
            local yes = W.holds(item, bot, element, ctx)
            if node.op == 'or' and yes then
                return true
            elseif node.op == 'and' and not yes then
                return false
            end
        end

        return node.op == 'and'
    end

    local test = TEST[node.c]
    return test ~= nil and test(bot, node.v, element, ctx) == true
end

-----------------------------------
-- rows
-----------------------------------

-- -> the row { kind, by, id, pre, mid, cond, who } | nil, why. who: the card id of the one mate it is for (nil: every mate)
function W.readRow(text)
    text = tostring(text or '')
    if #text > W.TEXT_MAX then
        return nil, string.format('a row has at most %d letters', W.TEXT_MAX)
    end

    local when, pre, mid, cond = string.match(text, '^(%w+);(%d+);(%d+);([%w%(%),]*)$')
    local who = nil
    if when == nil then
        when, pre, mid, cond, who = string.match(text, '^(%w+);(%d+);(%d+);([%w%(%),]*);(%d+)$')
    end

    local row = when and W.readWhen(when) or nil
    if row == nil then
        return nil, 'the row could not be read'
    end

    if who ~= nil then
        row.who = num(who, 1, 4294967295)
        if row.who == nil then
            return nil, 'there is no such mate'
        end
    end

    row.pre, row.mid = num(pre, 0, W.SET_MAX), num(mid, 0, W.SET_MAX)
    if row.pre == nil or row.mid == nil then
        return nil, 'there is no such gear set'
    end

    if row.pre > 0 and not W.STARTS[row.kind] then
        return nil, 'only spells and ranged attacks have a Precast'
    end

    if cond ~= '' then
        local why
        row.cond, why = W.readCondition(cond)
        if row.cond == nil then
            return nil, why
        elseif row.kind ~= 'ma' and uses(row.cond, 'wd') then
            return nil, 'only a spell has an element for the weather or the day to match'
        elseif (row.kind == 'ma' or row.kind == 'ra' or row.kind == 'pact') and uses(row.cond, 'hrb') then
            return nil, 'the hit rate is only for a fight, a weapon skill or an ability (for a spell: the magic hit rate)'
        elseif row.kind ~= 'ma' and uses(row.cond, 'mrb') then
            return nil, 'the magic hit rate is only for spells'
        elseif row.pre > 0 and uses(row.cond, 'mrb') then
            return nil, 'the magic hit rate is asked as the cast begins: only for the Midcast'
        end
    end

    return row
end

function W.writeRow(row)
    return string.format('%s;%d;%d;%s%s', W.writeWhen(row), row.pre or 0, row.mid or 0, W.writeCondition(row.cond),
        row.who and string.format(';%.0f', row.who) or '')
end

-----------------------------------
-- the list
-----------------------------------

local cache = {} -- [charid .. ':' .. job] = { row ... }

local function fn(name)
    local f = rawget(_G, name)
    return type(f) == 'function' and f or nil
end

local function idOf(owner)
    return type(owner) == 'number' and owner or owner:getID()
end

function W.engine()
    return fn('GetSquadGearWhen') ~= nil and fn('SaveSquadGearWhen') ~= nil
end

-- (tests, and after something else wrote the table)
function W.forget(owner, job)
    if owner == nil then
        cache = {}
    else
        cache[idOf(owner) .. ':' .. job] = nil
    end
end

-- the rows of a job in list order, or nil when they cannot be read (never {} then: nobody may write over them).
-- A row this version does not know is kept as { text = } so that saving something else never loses it; it does nothing.
function W.list(owner, job)
    local key = idOf(owner) .. ':' .. job
    if cache[key] ~= nil then
        return cache[key]
    end

    local get = fn('GetSquadGearWhen')
    if get == nil then
        return nil
    end

    local ok, texts = pcall(get, idOf(owner), job)
    if not ok or type(texts) ~= 'table' then
        return nil
    end

    local nos = {}
    for no in pairs(texts) do
        nos[#nos + 1] = no
    end

    table.sort(nos)
    local rows = {}
    for _, no in ipairs(nos) do
        rows[#rows + 1] = W.readRow(texts[no]) or { kind = 'unknown', text = tostring(texts[no]) }
    end

    cache[key] = rows
    return rows
end

-- the whole list at once: { row ... } -> true | false, why
function W.save(owner, job, rows)
    local put = fn('SaveSquadGearWhen')
    if put == nil then
        return false, 'this server does not keep this list yet (it needs the updated map server)'
    elseif #rows > W.MAX then
        return false, string.format('a job has at most %d rows', W.MAX)
    end

    local texts = {}
    for i, row in ipairs(rows) do
        texts[i] = row.text or W.writeRow(row)
    end

    local ok, done = pcall(put, idOf(owner), job, texts)
    W.forget(owner, job)
    if not ok or done ~= true then
        return false, 'the list could not be saved'
    end

    return true
end

-- (2027-01-02) a mate is deleted (to: nil), or its card gets another id (squad_recruits.lua): its own rows go, or go along, in
-- the list of every job
function W.moveMate(owner, from, to)
    if not W.engine() then
        return
    end

    for job = 1, 22 do
        local out, hit = {}, false
        for _, row in ipairs(W.list(owner, job) or {}) do
            if row.who ~= from then
                out[#out + 1] = row
            else
                hit = true
                if to ~= nil then
                    local copy = {}
                    for k, v in pairs(row) do
                        copy[k] = v
                    end

                    copy.who = to
                    out[#out + 1] = copy
                end
            end
        end

        if hit then
            W.save(owner, job, out)
        end
    end
end

-- a set is about to be deleted: no row is left pointing at its number. The rows stay, as "No change". -> true | false, why
function W.dropSet(owner, job, no)
    if not W.engine() then
        return true -- (no list on this map server)
    end

    local rows = W.list(owner, job)
    if rows == nil then
        return false, 'the list "When to wear" could not be read'
    end

    local out, hit = {}, false
    for i, row in ipairs(rows) do
        local copy = {}
        for k, v in pairs(row) do
            copy[k] = v
        end

        for _, field in ipairs({ 'pre', 'mid' }) do
            if copy[field] == no then
                copy[field], hit = 0, true
            end
        end

        out[i] = copy
    end

    if not hit then
        return true
    end

    return W.save(owner, job, out)
end

-----------------------------------
-- what fits
-----------------------------------

local spells = {} -- [spell id] = { skill, element, family } (fixed data)

local function spellInfo(id)
    if spells[id] ~= nil then
        return spells[id]
    end

    local info = ask(function()
        local spell = GetSpell(id)
        return { skill = spell:getSkillType(), element = spell:getElement(), family = spell:getSpellFamily() }
    end)

    if info == nil then
        return {}
    end

    spells[id] = info
    return info
end

local pactKind = nil -- [ability id] = 'rage' | 'ward' | 'astral'

local function pactGroup(id)
    if pactKind == nil then
        local found = ask(function()
            local out = {}
            for name, pact in pairs(require('modules/custom/lua/squad_summoner').PACTS) do
                if xi.jobAbility[name] then
                    out[xi.jobAbility[name]] = pact[2]
                end
            end

            return out
        end)

        if found == nil then
            return nil
        end

        pactKind = found
    end

    return pactKind[id]
end

-- is this ability a Blood Pact (kind 'pact', not 'ja')?
function W.isPact(id)
    return pactGroup(id) ~= nil
end

local function fits(row, kind, id, info)
    if row.kind ~= kind then
        return false
    elseif row.by == 'all' then
        return true
    elseif row.by == 'one' then
        return row.id == id
    elseif row.by == 'group' then
        if kind == 'pact' then
            return pactGroup(id) == row.id
        end

        return groupOf[id] ~= nil and groupOf[id][row.id] == true
    end

    return info[row.by] == row.id
end

-- is the row for this mate? (mate: its card id; nil: nobody's own rows)
local function isFor(row, mate)
    return row.who == nil or row.who == mate
end

-- The sets for an action, in the order they are laid on: precast { set no ... }, midcast { set no ... }.
-- kind, id: as gambit_char_controller.cpp says them (ma, ja, ws, ra; pact from bots_pets.lua)
-- ctx: { mate = its card id, gain = the accuracy of what its conditions put on now, spell, foe = the spell and its target, known
-- once the cast has begun } | nil. Comes back with asks = true when a row asks for the target and none was given
function W.resolve(owner, job, bot, kind, id, ctx)
    local pre, mid = {}, {}
    local plain, extra = { {}, {} }, { {}, {} } -- (1: the rows of the whole job, 2: its own, over all of those)
    local info = nil
    for i, row in ipairs(W.list(owner, job) or {}) do
        if row.kind == kind and isFor(row, ctx and ctx.mate) then
            info = info or (kind == 'ma' and spellInfo(id) or {})
            if fits(row, kind, id, info) then
                local own = row.who and 2 or 1
                if row.cond == nil then
                    table.insert(plain[own], { row = row, at = i, width = WIDTH[row.by] })
                elseif W.holds(row.cond, bot, info.element, ctx) then
                    table.insert(extra[own], { row = row })
                end
            end
        end
    end

    for own = 1, 2 do
        table.sort(plain[own], function(a, b)
            if a.width ~= b.width then
                return a.width < b.width
            end

            return a.at < b.at
        end)

        for _, list in ipairs({ plain[own], extra[own] }) do
            for _, e in ipairs(list) do
                if e.row.pre > 0 then
                    pre[#pre + 1] = e.row.pre
                end

                if e.row.mid > 0 then
                    mid[#mid + 1] = e.row.mid
                end
            end
        end
    end

    return pre, mid
end

-- The sets an action may land in, whatever the conditions say now: { [set no] = true }
function W.possible(owner, job, kind, id, mate)
    local out = {}
    local info = kind == 'ma' and spellInfo(id) or {}
    for _, row in ipairs(W.list(owner, job) or {}) do
        if isFor(row, mate) and fits(row, kind, id, info) and row.mid > 0 then
            out[row.mid] = true
        end
    end

    return out
end

-- The sets for a mode ('fight', 'idle', 'rest'), in the order they are laid on; whether a row with a condition is in it; and the
-- sets without those rows
function W.resolveMode(owner, job, bot, mode, ctx)
    local plain, extra = { {}, {} }, { {}, {} }
    for _, row in ipairs(W.list(owner, job) or {}) do
        if row.kind == 'mode' and row.id == mode and row.mid > 0 and isFor(row, ctx and ctx.mate) then
            local own = row.who and 2 or 1
            if row.cond == nil then
                table.insert(plain[own], row.mid)
            elseif W.holds(row.cond, bot, nil, ctx) then
                table.insert(extra[own], row.mid)
            end
        end
    end

    local all, bare = {}, {}
    for own = 1, 2 do
        for _, no in ipairs(plain[own]) do
            all[#all + 1], bare[#bare + 1] = no, no
        end

        for _, no in ipairs(extra[own]) do
            all[#all + 1] = no
        end
    end

    return all, #all > #bare, bare
end

-- every set the list uses for this mate: { modes = { [set no] = true }, actions = { [set no] = true }, when = { [set no] = { ... } } }
-- when: the moments a set can be on, { ['mode fight'] = true, ['ma pre'] = true, ['ws mid'] = true ... }. Two sets lie over each
-- other when they share a moment, or when one is a mode's and the other an action's (squad_recruit_kit.lua K.swapNeed).
function W.setsUsed(owner, job, mate)
    local out = { modes = {}, actions = {}, when = {} }
    local function use(row, no, stage)
        if no == nil or no <= 0 then
            return
        end

        local mode = row.kind == 'mode'
        local into = mode and out.modes or out.actions
        into[no] = true
        out.when[no] = out.when[no] or {}
        out.when[no][mode and 'mode ' .. tostring(row.id) or row.kind .. ' ' .. stage] = true
    end

    for _, row in ipairs(W.list(owner, job) or {}) do
        if isFor(row, mate) then
            use(row, row.pre, 'pre')
            use(row, row.mid, 'mid')
        end
    end

    return out
end

-----------------------------------
-- words for people
-----------------------------------

local ROMAN = { ii = true, iii = true, iv = true, v = true, vi = true, vii = true, viii = true, ix = true, x = true }
local SMALL = { of = true, the = true }

-- CURE_IV -> Cure IV, MAGES_BALLAD_II -> Mages Ballad II
local function pretty(name)
    local out = {}
    for word in string.gmatch(string.lower(tostring(name)), '[^_]+') do
        if ROMAN[word] and #out > 0 then
            word = string.upper(word)
        elseif not (SMALL[word] and #out > 0) then
            word = string.gsub(word, '^%l', string.upper)
        end

        out[#out + 1] = word
    end

    return table.concat(out, ' ')
end

local function plainWord(name)
    return (string.gsub(string.gsub(string.lower(tostring(name or '')), '[%s:]+', '_'), "['%.]", ''))
end

local function enum(...)
    local at = xi
    for _, k in ipairs({ ... }) do
        at = type(at) == 'table' and at[k] or nil
    end

    return type(at) == 'table' and at or {}
end

local function nameIn(list, id)
    local best = nil
    for name, v in pairs(list) do
        if v == id and (best == nil or name < best) then
            best = name
        end
    end

    return best and pretty(best) or ('#' .. tostring(id))
end

function W.whenName(row)
    if row.kind == 'mode' then
        return W.MODES[row.id]
    elseif row.by == 'all' then
        return ({ ma = 'All spells', ja = 'All abilities', ws = 'All weapon skills', ra = 'Ranged attack', pact = 'All Blood Pacts' })[row.kind] or '?'
    elseif row.by == 'skill' then
        return W.SKILLS[row.id]
    elseif row.by == 'element' then
        return W.ELEMENTS[row.id]
    elseif row.by == 'family' then
        return nameIn(enum('magic', 'spellFamily'), row.id) .. ' (all tiers)'
    elseif row.by == 'group' then
        return row.kind == 'pact' and W.PACT_GROUPS[row.id] or W.GROUPS[row.id].name
    elseif row.kind == 'ma' then
        return nameIn(enum('magic', 'spell'), row.id)
    elseif row.kind == 'ws' then
        return nameIn(enum('weaponskill'), row.id)
    end

    return nameIn(enum('jobAbility'), row.id)
end

-- what a person types for "when": the short code, or a name with "_" for a space (healing_magic, fire_spells, cure_iv,
-- cure_all_tiers, waltzes, provoke, savage_blade, in_a_fight). -> { kind, by, id } | nil
function W.findWhen(text)
    local row = W.readWhen(text)
    if row ~= nil then
        return row
    end

    local word = plainWord(text)
    local fixed = { 'mfight', 'midle', 'mrest', 'ma', 'ja', 'ws', 'ra', 'pa', 'pgrage', 'pgward' }
    for id in pairs(W.SKILLS) do
        fixed[#fixed + 1] = 'sk' .. id
    end

    for id in pairs(W.ELEMENTS) do
        fixed[#fixed + 1] = 'el' .. id
    end

    for id in pairs(W.GROUPS) do
        fixed[#fixed + 1] = 'jg' .. id
    end

    for _, code in ipairs(fixed) do
        local r = W.readWhen(code)
        if plainWord(W.whenName(r)) == word then
            return r
        end
    end

    local upper = string.upper(word)
    local family = string.match(upper, '^(.+)_ALL_TIERS$')
    if family then
        local id = enum('magic', 'spellFamily')[family]
        return id and { kind = 'ma', by = 'family', id = id } or nil
    end

    local id = enum('magic', 'spell')[upper]
    if id then
        return { kind = 'ma', by = 'one', id = id }
    end

    id = enum('jobAbility')[upper]
    if id then
        return { kind = pactGroup(id) ~= nil and 'pact' or 'ja', by = 'one', id = id }
    end

    id = enum('weaponskill')[upper]
    return id and { kind = 'ws', by = 'one', id = id } or nil
end

-----------------------------------
-- what a job can choose from (the menu's "When" list)
-----------------------------------

W.JOB_LEVEL, W.SUB_LEVEL = 75, 37

-- the status effects the menu offers for "has the status" (xi.effect)
W.STATUSES =
{
    'REFRESH', 'REGEN', 'HASTE', 'STONESKIN', 'BLINK', 'AQUAVEIL', 'PHALANX', 'INVISIBLE', 'SNEAK',
    'SNEAK_ATTACK', 'TRICK_ATTACK', 'BERSERK', 'DEFENDER', 'AGGRESSOR', 'SENTINEL', 'RAMPART', 'SOULEATER', 'LAST_RESORT',
    'HASSO', 'SEIGAN', 'THIRD_EYE', 'MEIKYO_SHISUI', 'HUNDRED_FISTS', 'CHAINSPELL', 'MANAFONT', 'NIGHTINGALE', 'TROUBADOUR',
    'ELEMENTAL_SEAL', 'DIVINE_SEAL', 'COMPOSURE', 'SABER_DANCE', 'FAN_DANCE', 'LIGHT_ARTS', 'DARK_ARTS',
    'FOOD', 'WEAKNESS', 'SLEEP_I', 'POISON', 'PARALYSIS', 'BLINDNESS', 'SILENCE', 'PETRIFICATION', 'CURSE_I', 'DOOM', 'BIND', 'WEIGHT', 'SLOW',
}
W.STATUS_NAMES = { SLEEP_I = 'Sleep', CURSE_I = 'Curse' }

-- names: { spells = { NAME ... }, abilities = { NAME ... } } (of the job and its sub job), weaponSkills = { id ... }
-- rows: the list as it is: whatever it names is in the answer too. -> { { code, name } ... }, the widest first
function W.choices(names, rows)
    local out, seen = {}, {}
    local function add(code)
        local row = not seen[code] and W.readWhen(code) or nil
        if row ~= nil then
            seen[code] = true
            out[#out + 1] = { code, W.whenName(row) }
        end
    end

    local function addAll(prefix, set)
        local list = {}
        for id in pairs(set) do
            local row = W.readWhen(prefix .. id)
            if row ~= nil then
                list[#list + 1] = { prefix .. id, W.whenName(row) }
            end
        end

        table.sort(list, function(a, b)
            return a[2] < b[2]
        end)
        for _, e in ipairs(list) do
            add(e[1])
        end
    end

    local spellIds, skills, elements, families, count = {}, {}, {}, {}, {}
    for _, name in ipairs(names.spells or {}) do
        local id = enum('magic', 'spell')[name]
        if id then
            local info = spellInfo(id)
            spellIds[id] = true
            skills[info.skill or 0] = true
            elements[info.element or 0] = true
            count[info.family or 0] = (count[info.family or 0] or 0) + 1
        end
    end

    for family, n in pairs(count) do
        if n > 1 and family ~= 0 and string.sub(W.whenName({ kind = 'ma', by = 'family', id = family }), 1, 1) ~= '#' then
            families[family] = true
        end
    end

    if next(spellIds) ~= nil then
        add('ma')
        addAll('sk', skills)
        addAll('el', elements)
        addAll('fa', families)
        addAll('sp', spellIds)
    end

    local abilities, groups, pacts, kinds = {}, {}, {}, {}
    for _, name in ipairs(names.abilities or {}) do
        local id = enum('jobAbility')[name]
        if id and pactGroup(id) == nil then
            abilities[id] = true
            for group in pairs(groupOf[id] or {}) do
                groups[group] = true
            end
        end
    end

    for _, name in ipairs(names.pacts or {}) do
        local id = enum('jobAbility')[name]
        if id then
            pacts[id] = true
            kinds[pactGroup(id) or ''] = true
        end
    end

    if next(abilities) ~= nil then
        add('ja')
        addAll('jg', groups)
        addAll('ja', abilities)
    end

    local skillsOut = {}
    for _, id in ipairs(names.weaponSkills or {}) do
        skillsOut[id] = true
    end

    add('ws')
    addAll('ws', skillsOut)
    add('ra')
    if next(pacts) ~= nil then
        add('pa')
        addAll('pg', kinds)
        addAll('pa', pacts)
    end

    for _, row in ipairs(rows or {}) do
        if row.kind ~= 'unknown' and row.kind ~= 'mode' then
            add(W.writeWhen(row))
        end
    end

    return out
end

-- -> { { 'st43', 'Refresh' } ... } by name; the ones the rows use are in it too
function W.statuses(rows)
    local ids, list = {}, {}
    for _, name in ipairs(W.STATUSES) do
        local id = enum('effect')[name]
        if id then
            ids[id] = W.STATUS_NAMES[name] or pretty(name)
        end
    end

    local function look(node)
        if node == nil then
            return
        elseif node.op then
            for _, item in ipairs(node.items) do
                look(item)
            end
        elseif node.c == 'st' and ids[node.v] == nil then
            ids[node.v] = nameIn(enum('effect'), node.v)
        end
    end

    for _, row in ipairs(rows or {}) do
        look(row.cond)
    end

    for id, name in pairs(ids) do
        list[#list + 1] = { 'st' .. id, name }
    end

    table.sort(list, function(a, b)
        return a[2] < b[2]
    end)
    return list
end

local function conditionName(node)
    if node.op then
        local out = {}
        for i, item in ipairs(node.items) do
            out[i] = conditionName(item)
        end

        return '(' .. table.concat(out, ' ' .. node.op .. ' ') .. ')'
    end

    local fixed = { wd = 'weather or day matches the spell', night = 'it is night', day = 'it is day', nm = 'the target is a notorious monster',
        hate = 'an enemy is attacking it', pet = 'its pet is out' }
    if fixed[node.c] then
        return fixed[node.c]
    elseif node.c == 'st' then
        return 'it has ' .. nameIn(enum('effect'), node.v)
    elseif node.c == 'hrb' then
        return string.format('it hits less than %d%%', node.v)
    elseif node.c == 'mrb' then
        return string.format('the spell lands less than %d%%', node.v)
    elseif node.c == 'lva' then
        return string.format('the target is %d levels or more above it', node.v)
    elseif node.c == 'sj' then
        return 'its support job is ' .. string.upper(nameIn(enum('job'), node.v))
    end

    local what = string.upper(string.sub(node.c, 1, 2))
    return string.format('its %s is %s%d%s', what, string.sub(node.c, 3) == 'b' and 'below ' or 'at least ', node.v, what == 'TP' and '' or '%')
end

-- one row in words; setName: function(set no) -> name; mateName: function(card id) -> name
function W.say(row, setName, mateName)
    if row.kind == 'unknown' then
        return 'a row this server does not know'
    end

    local function set(no)
        return no > 0 and (setName(no) or '?') or 'no change'
    end

    local text = (row.who and 'only ' .. (mateName and mateName(row.who) or 'one mate') .. ', ' or '') .. W.whenName(row) .. ': '
    if W.STARTS[row.kind] then
        text = text .. 'Precast ' .. set(row.pre) .. ', Midcast ' .. set(row.mid)
    else
        text = text .. set(row.mid)
    end

    return row.cond and (text .. ', if ' .. conditionName(row.cond)) or text
end

return W
