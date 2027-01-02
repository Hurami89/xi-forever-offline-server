-----------------------------------
-- squad_gearwhen_ui.lua (2027-01-01): "!squad gearwhen", the list "When to wear" of a mate's job (squad_gearwhen.lua).
--
-- For the Squads menu, answered with panel lines:
--   !squad gearwhen <mate> list
--   !squad gearwhen <mate> save <i> <n> <row>[/<row> ...] [JOB]
--                                                the whole list, one or more rows a command, i = the first one's place, in
--                                                order; nothing is changed until all n are in and every row can be read.
--                                                "save 0 0 - [JOB]" empties the list. JOB (RDM): the job the list is for;
--                                                refused when the mate has changed jobs since
--   !squad gearwhen <mate> names                 what its job can choose for "When", and the status effects for a condition
--     squadpanel:gwn|<mate slot>|<code>=<name>~<code>=<name> ...      as many lines as it takes
--     squadpanel:gwne|<mate slot>|<JOB>|<names said>|<1: it is out, its weapon skills are in>
--     squadpanel:gw|<mate slot>|<no>|<row>                            one row
--     squadpanel:gwm|<mate slot>|<card id>                            (2027-01-02) before the end: what a row only for this mate ends with
--     squadpanel:gwe|<mate slot>|<rows>|<the most>|<JOB>|<note>       the end; note: what went wrong ("-" for nothing)
--
-- For people, answered in words:
--   !squad gearwhen <mate> show
--   !squad gearwhen <mate> add <when> <precast set | -> <midcast set | -> [condition | -] [only]      only: for this mate alone
--   !squad gearwhen <mate> remove <no>
--   !squad gearwhen <mate> clear
--   when: a name with "_" for a space (healing_magic, cure_iv, waltzes, in_a_fight) or the row's own code; a set by its
--   number or its name with "_"; a condition as squad_gearwhen.lua writes it (mpb50, night, and(night,nm)).
--
-- Offered with the capability word gearwhen1. deps = xi.squad.gearSave (squad.lua's helpers).
-----------------------------------
local U = {}

U.CAP = 'gearwhen1'
U.LINE_MAX = 140 -- bytes in a panel line (the game's chat line holds 150)

local staged = {} -- [charid .. ':' .. job] = { n = rows to come, rows = { row ... } }

local function lib(name)
    local ok, M = pcall(require, 'modules/custom/lua/' .. name)
    return (ok and type(M) == 'table') and M or nil
end

function U.ready()
    local W = lib('squad_gearwhen')
    return W ~= nil and W.engine()
end

local function sentence(why)
    return (string.gsub(tostring(why), '^%l', string.upper)) .. '.'
end

local function setBy(sets, word)
    word = string.lower(string.gsub(tostring(word or ''), '_', ' '))
    for _, set in ipairs(sets) do
        if tostring(set.no) == word or string.lower(set.name) == word then
            return set
        end
    end

    return nil
end

-- every set a row names is there? -> nil, or why not
local function missingSet(sets, row)
    for _, no in ipairs({ row.pre, row.mid }) do
        if no > 0 and setBy(sets, no) == nil then
            return 'there is no gear set number ' .. no
        end
    end

    return nil
end

-- the mates of that job that are out look at their gear again at their next think, and get the pieces they now need
local function tell(player, job)
    local v2 = rawget(xi, 'v2')
    local S = type(v2) == 'table' and rawget(v2, 'gearswap') or nil
    if type(S) == 'table' and type(S.changed) == 'function' then
        pcall(S.changed, player, function(_, activeJob)
            return activeJob == job
        end)
    end
end

-- the list, as panel lines
function U.list(player, mate, deps, note)
    local W = lib('squad_gearwhen')
    local rows = W.list(player, mate.mjob)
    for no, row in ipairs(rows or {}) do
        deps.say(player, string.format('squadpanel:gw|%d|%d|%s', mate.slot, no, row.text or W.writeRow(row)))
    end

    if rows == nil then
        note = 'The list could not be read.'
    end

    note = string.gsub(tostring(note or '-'), '[|%c]', ' ')
    deps.say(player, string.format('squadpanel:gwm|%d|%.0f', mate.slot, mate.id))
    deps.say(player, string.format('squadpanel:gwe|%d|%d|%d|%s|%s', mate.slot, #(rows or {}), W.MAX, deps.jobNames[mate.mjob] or '?', string.sub(note, 1, 90)))
end

-- the names for the menu's lists
function U.names(player, mate, deps)
    local W = lib('squad_gearwhen')
    local E = rawget(xi, 'gambitsEditor') -- (gambits_squad.lua: the same lists the Gambits editor offers)
    local sub = mate.sjob or 0
    local names = { spells = {}, abilities = {}, pacts = {}, weaponSkills = {} }
    local function take(into, list)
        for _, entry in ipairs(type(list) == 'table' and list or {}) do
            into[#into + 1] = string.match(entry, '^([^:]+)')
        end
    end

    if type(E) == 'table' then
        local ok, known, others = pcall(E.mateSpells, player, mate.mjob, W.JOB_LEVEL, sub, W.SUB_LEVEL)
        if ok then
            take(names.spells, known)
            take(names.spells, others)
        end

        local okA, abilities = pcall(E.mateAbilities, player, mate.mjob, W.JOB_LEVEL, sub, W.SUB_LEVEL)
        if okA then
            take(names.abilities, abilities)
        end
    end

    if mate.mjob == 15 or sub == 15 then
        local S = lib('squad_summoner')
        for name, pact in pairs(S and S.PACTS or {}) do
            if (tonumber(pact[3]) or 0) <= (mate.mjob == 15 and W.JOB_LEVEL or W.SUB_LEVEL) then
                names.pacts[#names.pacts + 1] = name
            end
        end
    end

    -- (which weapon skills it has depends on what it holds: only for a mate that is out)
    local okB, body = pcall(deps.mateBody or function() end, player, mate.id)
    local out = okB and body ~= nil
    local ids = rawget(_G, 'GetSquadWeaponSkillIds')
    local okW, list = pcall(ids or function() end, out and body or nil)
    for _, e in ipairs(out and okW and type(list) == 'table' and list or {}) do
        names.weaponSkills[#names.weaponSkills + 1] = tonumber(e.id)
    end

    local rows = W.list(player, mate.mjob) or {}
    local head = string.format('squadpanel:gwn|%d|', mate.slot)
    local line, count = '', 0
    for _, entries in ipairs({ W.choices(names, rows), W.statuses(rows) }) do
        for _, e in ipairs(entries) do
            local entry = e[1] .. '=' .. (string.gsub(e[2], '[|~=%c]', ' '))
            if line ~= '' and #head + #line + 1 + #entry > U.LINE_MAX then
                deps.say(player, head .. line)
                line = ''
            end

            line = line .. (line ~= '' and '~' or '') .. entry
            count = count + 1
        end
    end

    if line ~= '' then
        deps.say(player, head .. line)
    end

    deps.say(player, string.format('squadpanel:gwne|%d|%s|%d|%d', mate.slot, deps.jobNames[mate.mjob] or '?', count, out and 1 or 0))
end

-- some rows of the whole list. -> true when nothing more is to be said yet; else false, the note (nil: saved)
local function stage(player, mate, args, W, sets, jobName)
    local job = mate.mjob
    local key = player:getID() .. ':' .. job
    local i, n = tonumber(args[2]), tonumber(args[3])
    if args[5] ~= nil and string.upper(args[5]) ~= jobName then
        staged[key] = nil
        return false, string.format('%s is %s now: the list for %s was not saved.', mate.name or 'The mate', jobName, string.upper(args[5]))
    end

    if i == 0 and n == 0 then
        staged[key] = nil
        local ok, why = W.save(player, job, {})
        return false, not ok and sentence(why) or nil
    end

    if i == 1 then
        staged[key] = { n = n, rows = {} }
    end

    local s = staged[key]
    local texts = {}
    for text in string.gmatch(tostring(args[4] or ''), '[^/]+') do
        texts[#texts + 1] = text
    end

    if s == nil or n == nil or i ~= #s.rows + 1 or n ~= s.n or n < 1 or n > W.MAX or #texts == 0 or #s.rows + #texts > n then
        staged[key] = nil
        return false, 'The list did not arrive whole: nothing was changed. Save again.'
    end

    for _, text in ipairs(texts) do
        local row, why = W.readRow(text)
        why = row ~= nil and missingSet(sets, row) or why
        if row == nil or why then
            staged[key] = nil
            return false, string.format('Row %d: %s. Nothing was changed.', #s.rows + 1, tostring(why))
        end

        s.rows[#s.rows + 1] = row
    end

    if #s.rows < n then
        return true
    end

    staged[key] = nil
    local ok, whyS = W.save(player, job, s.rows)
    return false, not ok and sentence(whyS) or nil
end

local function show(player, mate, deps, W, sets, head, squad)
    local rows = W.list(player, mate.mjob)
    local job = deps.jobNames[mate.mjob] or '?'
    deps.say(player, head or string.format('When to wear, %s:', job))
    if rows == nil then
        deps.say(player, '  The list could not be read.')
    elseif #rows == 0 then
        deps.say(player, '  (empty)')
    end

    for no, row in ipairs(rows or {}) do
        deps.say(player, string.sub(string.format('  %d. %s', no, W.say(row, function(n)
            local set = setBy(sets, n)
            return set and set.name or nil
        end, function(id)
            for _, other in ipairs(squad or { mate }) do
                if other.id == id then
                    return other.name
                end
            end

            return nil
        end)), 1, 145))
    end
end

-- !squad gearwhen <mate> <args[1]> ...   (squad: all the player's mates, for their names)
function U.command(player, mate, args, deps, squad)
    local W, G = lib('squad_gearwhen'), lib('squad_gearsets')
    local what = string.lower(tostring(args[1] or 'show'))
    local panel = what == 'list' or what == 'save' or what == 'names'
    local job = mate.mjob
    local sets = (W ~= nil and W.engine() and G ~= nil) and G.list(player, job) or nil
    if sets == nil then
        local why = 'This server does not keep this list yet (it needs the updated map server).'
        deps.say(player, panel and string.format('squadpanel:gwe|%d|0|0|%s|%s', mate.slot, deps.jobNames[job] or '?', why) or why)
        return
    end

    if what == 'list' then
        U.list(player, mate, deps)
        return
    elseif what == 'save' then
        local more, note = stage(player, mate, args, W, sets, deps.jobNames[job] or '?')
        if not more then
            if note == nil then
                tell(player, job)
            end

            U.list(player, mate, deps, note)
        end

        return
    elseif what == 'names' then
        U.names(player, mate, deps)
        return
    elseif what == 'show' then
        show(player, mate, deps, W, sets, nil, squad)
        return
    end

    local rows, why = {}, nil
    local now = W.list(player, job)
    for i, row in ipairs(now or {}) do
        rows[i] = row
    end

    if now == nil then
        why = 'the list could not be read'
    elseif what == 'add' then
        local row = W.findWhen(args[2])
        local picked = {}
        for i, word in ipairs({ args[3] or '-', args[4] or '-' }) do
            if word == '-' or word == '0' then
                picked[i] = 0
            else
                local set = setBy(sets, word)
                picked[i] = set and set.no or nil
                why = why or (set == nil and string.format('there is no gear set "%s" for this job', word) or nil)
            end
        end

        if row == nil then
            why = string.format('"%s" is no spell, ability, weapon skill, group or mode', tostring(args[2] or ''))
        elseif why == nil then
            -- (written and read again: the same checks as a row from the menu)
            local cond = string.lower(args[5] or '')
            local only = cond == 'only' or string.lower(args[6] or '') == 'only'
            cond = (cond == '-' or cond == 'only') and '' or cond
            row, why = W.readRow(string.format('%s;%d;%d;%s%s', W.writeWhen(row), picked[1], picked[2], cond, only and string.format(';%.0f', mate.id) or ''))
            rows[#rows + 1] = row
        end
    elseif what == 'remove' then
        local no = tonumber(args[2])
        if no == nil or rows[no] == nil then
            why = 'there is no such row'
        else
            table.remove(rows, no)
        end
    elseif what == 'clear' then
        rows = {}
    else
        why = 'use: !squad gearwhen <slot> show | add <when> <precast set or -> <midcast set or -> [condition or -] [only] | remove <no> | clear'
    end

    if why == nil then
        local ok, whyS = W.save(player, job, rows)
        why = not ok and whyS or nil
    end

    if why ~= nil then
        deps.say(player, sentence(why))
        return
    end

    tell(player, job)
    show(player, mate, deps, W, sets, string.format('When to wear, %s, saved:', deps.jobNames[job] or '?'), squad)
end

return U
