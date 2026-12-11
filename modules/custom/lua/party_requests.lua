-----------------------------------
-- Party requests (docs/design/PARTY_REQUESTS.md): ONE request system for Squads-owned mates, Gambits-owned mates and (later) bots.
--
-- A player asks in party chat ("sneak please", "invis me", "need raise", "haste?", "tele holla", "sneak and invis everyone") or presses a request
-- button in the Squads or Gambits window (`!ask <the same words>`). The words become an intent (what, who gets it); the mates who can do it
-- NOW are the candidates (job, level, learned, MP, recast, range, alive, not stopped); exactly ONE is chosen (role priority, MP left, distance,
-- party order: deterministic); a short claim holds the request so no second mate acts; if she cannot or is interrupted the next candidate takes over.
-- She says ONE line in her own voice through the Squad Speaker (auto-translate for the spell name) and does it; the others stay silent. A group
-- request ("everyone") is done by that one caster for each member in turn. Nothing needed and nothing possible is said ONCE, by one mate.
--
-- Where it hooks (reversible, tools/party_requests/party_requests.py):
--   * squad_logic.lua L.onChat, first lines: PARTY_REQUESTS.onChat(player, text, hadAutoTranslate) -> true = handled, the Squads spell chat stops there
--   * the chat sidecar and the bots' own spell requests are told about a handled line (xi.squad.onPartyChat, xi.bots.partyOrder are wrapped, once)
--   * Gambits-owned mates run it through visible gambit lines (party_requests_data.lua ROWS, built by gambits_own.lua): condition party_request,
--     action cast_request, target requested. Squads-owned mates run it through the Squads bindings (SquadCastSpell).
--   * `!ask off|on|status|list|<words>`; PR_OFF = 1 on the character turns the router off (the old Squads chat takes over again)
-- Pure parts (parse, rank, voice) have no engine calls and are tested in tests/engine/test_party_requests.py.
-----------------------------------
local PR = rawget(_G, 'PARTY_REQUESTS')
if type(PR) ~= 'table' then
    PR = { claims = {}, reqs = {}, assign = {}, recent = {}, seq = 0 }
end
rawset(_G, 'PARTY_REQUESTS', PR)
PR.VERSION = 1

local okD, D = pcall(require, 'modules/custom/lua/party_requests_data')
if not okD or type(D) ~= 'table' then
    D = rawget(_G, 'PARTY_REQUESTS_DATA')
end
if type(D) ~= 'table' then
    print('[party-req] party_requests_data.lua did not load: the request router is off')
    PR.inert = true
    return PR
end

PR.D = D
PR.CLAIM_SECONDS = 6 -- a claim outlives the cast by this long, so a repeated line or a second path sees "taken"
PR.ASSIGN_SECONDS = 8 -- a Gambits-owned mate has this long to start the cast she was given
PR.BUSY_RETRIES = 6 -- every mate busy: ask again each second, this many times
PR.MAX_ATTEMPTS = 3 -- casts that did not land before the request gives up on one target
PR.MAX_UNITS = 12 -- most targets of one request

local function try(f, ...)
    local ok, v = pcall(f, ...)
    if ok then
        return v
    end
    return nil
end

local function now()
    return os.time()
end
local function idOf(e)
    return e ~= nil and try(function()
        return e:getID()
    end) or nil
end
local function nameOf(e)
    if e == nil then
        return nil
    end
    local n = try(function()
        return e:getPacketName()
    end)
    if n == nil or n == '' then
        n = try(function()
            return e:getName()
        end)
    end
    return n
end

local JOB = {
    'WAR',
    'MNK',
    'WHM',
    'BLM',
    'RDM',
    'THF',
    'PLD',
    'DRK',
    'BST',
    'BRD',
    'RNG',
    'SAM',
    'NIN',
    'DRG',
    'SMN',
    'BLU',
    'COR',
    'PUP',
    'DNC',
    'SCH',
    'GEO',
    'RUN',
}

-- 'CURE_IV' -> 'Cure IV'
local function pretty(spell)
    local out = {}
    for word in tostring(spell):gmatch('[^_]+') do
        if word:match('^[IVX]+$') then
            out[#out + 1] = word
        else
            out[#out + 1] = word:sub(1, 1) .. word:sub(2):lower()
        end
    end

    return table.concat(out, ' ')
end

-----------------------------------
-- parse: the words -> an intent. Pure.
-----------------------------------
function PR.tokens(text)
    if type(text) ~= 'string' then
        return {}
    end
    local t = text:lower():gsub("'", ''):gsub('[^%w]+', ' ')
    local out = {}
    for w in t:gmatch('%S+') do
        out[#out + 1] = w
    end
    return out
end

local INDEX
local function buildIndex()
    INDEX = {}
    local function add(phrase, entry)
        local key = table.concat(PR.tokens(phrase), ' ')
        if key ~= '' and INDEX[key] == nil then
            INDEX[key] = entry
        end
    end

    for _, key in ipairs(D.ORDER) do
        local f = D.FAMILIES[key]
        for _, w in ipairs(f.words or {}) do
            add(w, { keys = { key } })
        end
        for _, w in ipairs(f.phrases or {}) do
            add(w, { keys = { key }, implicit = true })
        end
    end

    for word, keys in pairs(D.BUNDLES or {}) do
        add(word, { keys = keys })
    end
end

function PR.index()
    if INDEX == nil then
        buildIndex()
    end
    return INDEX
end

-- env.member(token) -> a party member entity whose name is that word; env.mate(token) -> a mate of the player with that name (both optional)
PR.SONG_KEEP = 300 -- seconds a requested song stays in her own rotation

function PR.parse(text, env)
    env = env or {}
    if type(text) ~= 'string' or PR.inert then
        return nil
    end
    local trimmed = text:match('^%s*(.-)%s*$')
    local first = trimmed:sub(1, 1)
    if trimmed == '' or first == '!' or first == '/' then
        return nil
    end
    local toks = PR.tokens(trimmed)
    if #toks == 0 or #toks > D.MAX_WORDS then
        return nil
    end
    local intent = { keys = {}, tiers = {}, me = false, group = false, members = {}, asked = nil, implicit = true, text = trimmed }
    local used = {}
    -- a mate's name first: only she is asked ("<name> sneak")
    if #toks > 1 and env.mate ~= nil then
        local m = env.mate(toks[1])
        if m ~= nil then
            intent.asked, used[1] = m, true
        end
    end

    -- the request words, longest phrase first, left to right
    local index = PR.index()
    local i = 1
    while i <= #toks do
        local took = false
        if not used[i] then
            for len = math.min(3, #toks - i + 1), 1, -1 do
                local free = true
                for j = i, i + len - 1 do
                    if used[j] then
                        free = false
                    end
                end
                local entry = free and index[table.concat(toks, ' ', i, i + len - 1)] or nil
                if entry ~= nil then
                    for j = i, i + len - 1 do
                        used[j] = true
                    end
                    i = i + len
                    for _, key in ipairs(entry.keys) do
                        local seen = false
                        for _, k in ipairs(intent.keys) do
                            if k == key then
                                seen = true
                            end
                        end
                        if not seen then
                            intent.keys[#intent.keys + 1] = key
                        end
                    end

                    if not entry.implicit then
                        intent.implicit = false
                    end
                    -- a tier word right after a tiered family: "cure iv", "raise 2"
                    local fam = #entry.keys == 1 and D.FAMILIES[entry.keys[1]] or nil
                    if
                        fam ~= nil
                        and #fam.spells > 1
                        and toks[i] ~= nil
                        and not used[i]
                        and D.TIER[toks[i]] ~= nil
                        and D.TIER[toks[i]] <= #fam.spells
                    then
                        intent.tiers[entry.keys[1]], used[i] = D.TIER[toks[i]], true
                        i = i + 1
                    end

                    took = true
                    break
                end
            end
        end

        if not took then
            i = i + 1
        end
    end

    if #intent.keys == 0 then
        return nil
    end
    -- who gets it, and the fillers; any other word makes the line conversation ("we should sneak past the undead")
    for k, w in ipairs(toks) do
        if not used[k] then
            if D.ME[w] then
                intent.me = true
            elseif D.GROUP[w] then
                intent.group = true
            elseif env.member ~= nil and env.member(w) ~= nil then
                intent.members[#intent.members + 1] = env.member(w)
            elseif not D.FILLER[w] then
                return nil
            end
        end
    end

    if not intent.me and not intent.group and #intent.members == 0 then
        intent.me = true
    end
    return intent
end

-----------------------------------
-- the engine facts (H = gown_common). Everything that touches an entity goes through here, so the tests can fake it.
-----------------------------------
local Hc
local function H_()
    if Hc == nil then
        local ok, h = pcall(require, 'modules/custom/lua/gown_common')
        Hc = (ok and type(h) == 'table') and h or rawget(_G, 'PARTY_REQUESTS_H') or false
    end

    return Hc or nil
end

local hostm
local function host_()
    if hostm == nil then
        local ok, h = pcall(require, 'modules/custom/lua/gown_host')
        hostm = (ok and type(h) == 'table') and h or false
    end

    return hostm or nil
end

local SPm
local function speaker()
    if SPm == nil then
        local ok, s = pcall(require, 'modules/custom/lua/gown_speak')
        SPm = (ok and type(s) == 'table') and s or rawget(_G, 'PARTY_REQUESTS_SPEAK') or false
        if SPm and SPm.TEMPLATES ~= nil then
            for name, t in pairs(D.TEMPLATES) do
                if SPm.TEMPLATES[name] == nil then
                    SPm.TEMPLATES[name] = t
                end
            end
        end
    end

    return SPm or nil
end

local function spellData(name)
    local H = H_()
    return H ~= nil and type(H.SPELL) == 'table' and H.SPELL[name] or nil
end

local function isOff(player)
    return player ~= nil and (try(function()
        return player:getCharVar('PR_OFF')
    end) or 0) == 1
end

-- the party: everyone in the player's party (people, bots and mates)
local function party(player)
    local out = {}
    for _, e in
        pairs(try(function()
            return player:getPartyWithTrusts()
        end) or {})
    do
        out[#out + 1] = e
    end
    return out
end

local TRUST = function()
    return xi ~= nil and xi.objType ~= nil and xi.objType.TRUST or nil
end
local PCT = function()
    return xi ~= nil and xi.objType ~= nil and xi.objType.PC or nil
end

local function isMate(e)
    return e ~= nil and try(function()
        return e:getObjType() == TRUST() and (e:getLocalVar('SQUAD_ID') or 0) > 0
    end) == true
end

-- test seam (tests/realtest/u2_party_requests.lua): PR.lifeOverride(e) answers true (alive), false (dead) or nil (ask the entity). Never set in the game.
local function lifeOverride(e)
    local f = PR.lifeOverride
    if f == nil then
        return nil
    end
    local ok, r = pcall(f, e)
    if ok then
        return r
    end
    return nil
end
local function alive(e)
    local o = lifeOverride(e)
    if o ~= nil then
        return o == true
    end
    return try(function()
        return e:isAlive()
    end) == true
end
local function dead(e)
    local o = lifeOverride(e)
    if o ~= nil then
        return o == false
    end
    return try(function()
        return e:isDead()
    end) == true or try(function()
        return e:isAlive()
    end) == false
end
local function zoneOf(e)
    return try(function()
        return e:getZoneID()
    end)
end

-- the owner of a mate: 'gambits' (a visible gambit line runs it) or 'squads' (the Squads bindings run it); idle = Gambits-owned and stopped
local function ownerKind(player, mate)
    local host = host_()
    local owned = host ~= nil and try(host.isOwnedByGambits, mate) == true
    if not owned and (try(function()
        local n = mate:getLocalVar('ADDON_OWNED')
        if n == 1 then return n end
        return mate:getLocalVar('GAMBITS_OWNED')   -- the old mark (hooks patched in before the rename)
    end) or 0) == 1 then
        owned = true
    end
    if not owned then
        return 'squads', false
    end
    local key = host ~= nil and try(host.keyOf, mate) or mate:getLocalVar('SQUAD_ID')
    local idle = (try(function()
        return player:getCharVar('GOWN_IDLE_' .. tostring(key))
    end) or 0) ~= 0
    return 'gambits', idle, key
end

-- the mates of this player that are out, alive and in the zone, in party order
function PR.mates(player)
    local out = {}
    local zone = zoneOf(player)
    for idx, e in ipairs(party(player)) do
        if
            isMate(e)
            and alive(e)
            and zoneOf(e) == zone
            and (xi == nil or xi.squad == nil or xi.squad.mine == nil or try(xi.squad.mine, player, e) ~= false)
        then
            local kind, idle, key = ownerKind(player, e)
            out[#out + 1] = {
                e = e,
                id = idOf(e),
                name = nameOf(e),
                job = JOB[try(function()
                    return e:getMainJob()
                end) or 0] or '?',
                idx = idx,
                kind = kind,
                idle = idle,
                key = key, -- her slot: the switch of her request line is GOWN_R_<key>_<row> on the owner
                owner = player,
            }
        end
    end

    return out
end

local function memberByName(player)
    local byName = {}
    for _, e in ipairs(party(player)) do
        local n = nameOf(e)
        if n ~= nil then
            byName[table.concat(PR.tokens(n), ' ')] = e
        end
    end

    return function(word)
        return byName[word]
    end
end

local function mateByName(mates)
    return function(word)
        for _, m in ipairs(mates) do
            if table.concat(PR.tokens(m.name or ''), ' ') == word then
                return m
            end
        end
    end
end

-- who a unit is about: the people of the party for a group request
local function groupTargets(player, fam)
    local out, zone = {}, zoneOf(player)
    local pc = PCT()
    for _, e in ipairs(party(player)) do
        local isPc = try(function()
            return e:getObjType() == pc
        end) == true
        if zoneOf(e) == zone and (isPc or (fam.scope == 'all' and isMate(e))) then
            if fam.dead then
                -- a KO'd squad mate stays as a body (the squad mate engine patch): a Raise goes on her like on a player or a bot
                if dead(e) and (isPc or isMate(e)) then
                    out[#out + 1] = e
                end
            elseif alive(e) then
                out[#out + 1] = e
            end
        end
    end

    -- the player first, then the party order (stable: no sort)
    local first, rest = {}, {}
    for _, e in ipairs(out) do
        if idOf(e) == idOf(player) then
            first[#first + 1] = e
        else
            rest[#rest + 1] = e
        end
    end

    for _, e in ipairs(rest) do
        first[#first + 1] = e
    end
    out = first

    return out
end

-----------------------------------
-- capability: can this mate do this spell on this target right now? -> true, spellName, mpLeft | false, reason
-- reasons: level (not learned), mp, range, recast, dead (actor), target (wrong state), idle (stopped), busy
-----------------------------------
local function hasEffect(e, name)
    if name == nil or e == nil then
        return false
    end
    local id = xi ~= nil and xi.effect ~= nil and xi.effect[name] or nil
    if id == nil then
        return false
    end
    return try(function()
        return e:hasStatusEffect(id)
    end) == true
end

local function needed(fam, target)
    if fam.need == 'hp' then
        local pp = try(function()
            return target:getHPP()
        end)
        return pp ~= nil and pp < D.NEED_HP and alive(target)
    elseif fam.need == 'status' then
        for _, eff in ipairs(fam.cures or {}) do
            if hasEffect(target, eff) then
                return true
            end
        end
        return false
    end

    return true
end

-- the tier to cast: an explicit tier is the only one; otherwise the best the mate has and can pay for (Cure: the smallest that covers the missing HP)
local function pickSpell(mate, fam, tier, target, forMp)
    local H = H_()
    local want = {}
    if tier ~= nil then
        want = { fam.spells[tier] }
    elseif fam.need == 'hp' and target ~= nil then
        local missing = (try(function()
            return target:getMaxHP()
        end) or 0) - (try(function()
            return target:getHP()
        end) or 0)
        local first = #fam.spells
        for n = 1, #fam.spells do
            if (D.CURE_HEAL[n] or 0) >= missing then
                first = n
                break
            end
        end

        for n = first, 1, -1 do
            want[#want + 1] = fam.spells[n]
        end
        for n = first + 1, #fam.spells do
            want[#want + 1] = fam.spells[n]
        end
    else
        for n = #fam.spells, 1, -1 do
            want[#want + 1] = fam.spells[n]
        end
    end

    local mp = try(function()
        return mate.e:getMP()
    end) or 0
    local firstWhy
    for _, spell in ipairs(want) do
        local data = spellData(spell)
        if data ~= nil then
            local learned = H ~= nil and H.unlocked ~= nil and H.unlocked(mate.e, 'spell', spell) or false
            if learned then
                if mp >= data[2] then
                    return spell, mp - data[2], data
                end
                firstWhy = firstWhy or 'mp'
            end
        end
    end

    return nil, firstWhy or 'level'
end

-- (fix/party-requests-followups FU3) does the request go to a Gambits-owned mate through her visible request line (the router hands it to her and
-- waits up to ASSIGN_SECONDS for the line to start the cast)? A Raise always does (the line walks her into reach first); any other request is a
-- direct order cast at once through H.castSpell (step), which needs no line.
local function viaLine(fam)
    local H = H_()
    return fam.dead == true or H == nil or H.castSpell == nil
end

-- has this Gambits-owned mate the line that would run the request: her main job is one of the line's jobs and her switch for it is not OFF
-- (GOWN_R_<slot>_<row> = 2)? Without it she was handed the request and the router waited for "expired" before the next one could take it.
local function hasLine(mate, fam)
    local def = fam.row ~= nil and D.ROWS ~= nil and D.ROWS[fam.row] or nil
    if def == nil then
        return false
    end
    local onJob = false
    for _, j in ipairs(def.jobs or {}) do
        if j == mate.job then
            onJob = true
        end
    end
    if not onJob then
        return false
    end
    if mate.owner ~= nil and mate.key ~= nil then
        local v = try(function()
            return mate.owner:getCharVar(string.format('GOWN_R_%s_%s', tostring(mate.key), fam.row))
        end)
        if v == 2 then
            return false
        end
    end

    return true
end

function PR.capable(mate, fam, tier, target, forTarget)
    if mate.idle then
        return false, 'idle'
    end
    if not alive(mate.e) then
        return false, 'dead'
    end
    if mate.kind == 'gambits' and viaLine(fam) and not hasLine(mate, fam) then
        return false, 'off'
    end
    -- (owner 12/08, Mazurka) a spell the zone does not allow (zonemisc: Mazurka, Escape): the real reason, not 'recasting'
    local Hc = H_()
    if Hc ~= nil and Hc.zoneAllows ~= nil and Hc.ZONE_SPELLS ~= nil then
        local any, allowed = false, false
        for _, sp in ipairs(fam.spells or {}) do
            if Hc.ZONE_SPELLS[sp] ~= nil then
                any = true
                if Hc.zoneAllows(mate.e, sp) then allowed = true end
            else
                allowed = true
            end
        end
        if any and not allowed then
            return false, 'zone'
        end
    end
    local spell, left, data = pickSpell(mate, fam, tier, target)
    if spell == nil then
        return false, left
    end
    if fam.kind == 'target' and target ~= nil and idOf(target) ~= mate.id then
        local range = (data[4] or 0) / 10
        if range <= 0 then
            return false, 'selfonly'
        end
        local d = try(function()
            return mate.e:checkDistance(target)
        end)
        -- a Raise: a Gambits mate walks into reach first (cast_request below), only the others are 'too far'
        if (d == nil or d > range - 1) and not (fam.dead and mate.kind == 'gambits' and d ~= nil) then
            return false, 'range'
        end
    end

    -- the engine's own recast for a mate Squads casts for (a Gambits-owned mate has the ledger, read by H.castSpell)
    local id = xi ~= nil and xi.magic ~= nil and xi.magic.spell ~= nil and xi.magic.spell[spell] or nil
    if
        mate.kind == 'squads'
        and id ~= nil
        and xi.recast ~= nil
        and try(function()
            return mate.e:hasRecast(xi.recast.MAGIC, id)
        end) == true
    then
        return false, 'recast'
    end

    if mate.kind == 'gambits' then
        local H = H_()
        local R = H ~= nil and H.R or nil
        if R ~= nil and id ~= nil and try(R.ready, mate.id, 'spell', id) == false then
            return false, 'recast'
        end
    end

    return true, spell, left, data
end

-- the candidates for one unit, best first. Deterministic: role priority, then MP left, then distance, then party order.
function PR.rank(cands, fam)
    local role = {}
    for i, j in ipairs(fam.roles or {}) do
        role[j] = i
    end
    for _, c in ipairs(cands) do
        c.rank = role[c.job] or 9
        if c.sub then
            c.rank = c.rank + 3
        end
    end

    table.sort(cands, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        if a.left ~= b.left then
            return a.left > b.left
        end
        if a.dist ~= b.dist then
            return a.dist < b.dist
        end
        return a.idx < b.idx
    end)

    return cands
end

-- the best speaker when nobody can: the mate whose role fits the request best (the one a player would expect to answer)
local function speakerFor(mates, fam, only)
    local list = {}
    local role = {}
    for i, j in ipairs(fam.roles or {}) do
        role[j] = i
    end
    for _, m in ipairs(mates) do
        if (only == nil or only.id == m.id) and not m.idle then
            list[#list + 1] = m
        end
    end

    table.sort(list, function(a, b)
        local ra, rb = role[a.job] or 9, role[b.job] or 9
        if ra ~= rb then
            return ra < rb
        end
        return a.idx < b.idx
    end)

    return list[1] or mates[1]
end

-----------------------------------
-- the voice: one line, in her words (Squad Speaker templates, auto-translate for the names), printed in party chat as her
-----------------------------------
local function emitLine(player, mate, text, wire)
    local name = mate.name
    local ok = pcall(function()
        player:printToPlayer(wire or text, 4, name)
    end)
    if not ok and wire ~= nil and wire ~= text then
        ok = pcall(function()
            player:printToPlayer(text, 4, name)
        end)
    end
    return ok
end

local function plainFill(line, facts)
    local missing = false
    local out = line:gsub('{(%a+)}', function(k)
        local v = facts[k]
        if v == nil or v == '' then
            missing = true
            return ''
        end
        return tostring(v)
    end)

    if missing then
        return nil
    end
    return (out:gsub('%s+', ' '):gsub('%s+$', ''))
end

local function hashOf(s)
    local n = 5381
    for i = 1, #s do
        n = (n * 33 + s:byte(i)) % 2147483647
    end
    return n
end

-- kind: ack, takeover, already, nobody, refuse, fail, partial. facts: spell, who, why
function PR.voice(player, mate, kind, facts)
    local SP = speaker()
    local group = 'req_' .. kind
    local list = {}
    local T = D.TEMPLATES[group] or {}
    for _, l in ipairs(T[mate.job] or {}) do
        list[#list + 1] = l
    end
    for _, l in ipairs(T.any or {}) do
        list[#list + 1] = l
    end
    local text, wire
    if SP ~= nil and SP.pick ~= nil and SP.stOf ~= nil then
        local st = SP.stOf(idOf(player) or 0, mate.id or 0)
        text = SP.pick(st, group, list, facts, mate.name)
        if text ~= nil and SP.wire ~= nil then
            local w = SP.wire(player, text, { master = facts.who })
            if type(w) == 'string' then
                wire = w
            end
        end
    else
        local n = #list
        if n > 0 then
            local start = (hashOf(tostring(mate.name) .. group) + (PR.said or 0)) % n
            for k = 0, n - 1 do
                text = plainFill(list[(start + k) % n + 1], facts)
                if text ~= nil then
                    break
                end
            end
        end
    end

    if text == nil then
        return nil
    end
    PR.said = (PR.said or 0) + 1
    if not emitLine(player, mate, text, wire) then
        return nil
    end
    print(string.format('[party-req] %s says (%s): %s', tostring(mate.name), kind, text))
    return text
end

-----------------------------------
-- the request: units (one per target and family), the claim, the steps
-----------------------------------
local function ownerKey(player)
    return idOf(player) or 0
end

local function claimKey(unit)
    return unit.fam .. '|' .. tostring(unit.tid)
end

local function claimsOf(player)
    local k = ownerKey(player)
    PR.claims[k] = PR.claims[k] or {}
    return PR.claims[k]
end

local function claimed(player, unit)
    local c = claimsOf(player)[claimKey(unit)]
    return c ~= nil and c.untilT > now() and c.req ~= nil
end

local function setClaim(req, unit, secs)
    claimsOf(req.owner)[claimKey(unit)] = { req = req.id, untilT = now() + secs }
end

local function dropClaims(req)
    local c = claimsOf(req.owner)
    for k, v in pairs(c) do
        if v.req == req.id then
            c[k] = nil
        end
    end
end

local function whoText(req)
    local n = #req.units
    local names, seen = {}, {}
    for _, u in ipairs(req.units) do
        if not seen[u.tid] then
            seen[u.tid] = true
            names[#names + 1] = u.tid == ownerKey(req.owner) and 'you' or u.tname
        end
    end

    if req.intent.group and #names > 2 then
        return 'everyone'
    end
    if n == 0 then
        return 'you'
    end
    return table.concat(names, ' and ')
end

local function spellText(req, unit)
    local fam = D.FAMILIES[unit.fam]
    local names, seen = {}, {}
    for _, u in ipairs(req.units) do
        local f = D.FAMILIES[u.fam]
        if not seen[u.fam] then
            seen[u.fam] = true
            names[#names + 1] = (#f.spells > 1 and u.spell ~= nil) and pretty(u.spell) or f.name
        end
    end

    if #names == 0 then
        return fam.name
    end
    return table.concat(names, ' and ')
end

local finish, step

local function logReq(req, what)
    print(string.format('[party-req] id=%d %s: %s', req.id, table.concat(req.intent.keys, '+'), what))
end

local function later(req, ms, fn)
    local env = PR.env
    if env ~= nil and env.later ~= nil then
        return env.later(req.owner, ms, fn)
    end
    local ok = pcall(function()
        req.owner:timer(ms, function()
            fn()
        end)
    end)
    if not ok then
        pcall(fn)
    end
end

local function pending(req)
    for _, u in ipairs(req.units) do
        if u.state == 'pending' then
            return u
        end
    end
end

-- the refusal word of H.castSpell -> the reply reason (anything else is shown as it is: 'refused by the game here: <word>')
local REFUSAL_KIND = { mp = 'mp', recast = 'recast', busy = 'busy', zone = 'zone', range = 'range', selfonly = 'selfonly', not_learned = 'level', actor_stopped = 'idle', actor_dead = 'dead' }

local function firstWhy(reasons)
    -- "not now" reasons beat "never" ones: say what a wait would fix
    for _, r in ipairs({ 'mp', 'recast', 'range', 'busy', 'off', 'idle', 'selfonly', 'dead', 'zone', 'refused', 'level' }) do
        if reasons[r] then
            return r
        end
    end

    return 'level'
end

local WHY = {
    mp = 'Not enough MP right now.',
    recast = 'It is still recasting.',
    range = 'Too far from them.',
    busy = 'Everyone is busy at the moment.',
    idle = 'Nobody is free to help.',
    off = 'Her gambit line for it is switched off.',
    selfonly = 'That spell only works on the caster.',
    dead = 'Nobody is standing.',
    zone = 'It cannot be cast in this area.',
    refused = 'The game refused it here.',
    level = 'None of us have learned it.',
}

-- the cast through the Squads bindings. 'accepted' | 'busy' | 'refused'
local function castSquads(req, unit, cand)
    local f = rawget(_G, 'SquadCastSpell')
    if type(f) ~= 'function' then
        return 'refused', 'no_binding'
    end
    local id = xi ~= nil and xi.magic ~= nil and xi.magic.spell ~= nil and xi.magic.spell[cand.spell] or nil
    if id == nil then
        return 'refused', 'no_spell_id'
    end
    local fam = D.FAMILIES[unit.fam]
    -- a spell that goes on the player is the default target; a named member, or the caster herself (a party spell), is passed
    local target
    if fam.kind == 'party' then
        target = cand.e
    elseif unit.tid ~= ownerKey(req.owner) then
        target = unit.target
    end

    local ok, result = pcall(f, req.owner, cand.e, id, target)
    if not ok then
        return 'refused', 'error'
    end
    if result == 'cast' then
        return 'accepted'
    end
    if result == 'busy' then
        return 'busy'
    end
    return 'refused', tostring(result)
end

-----------------------------------
-- SPEECH hand-off ("the AI side should know what to cast when I ask"). When Speech is ON for this mate the router has already CHOSEN the cast; it hands the
-- choice to the chat sidecar as ONE line in squad-chat/in.txt:   REQ <TAB> mate <TAB> spell <TAB> who <TAB> what the player typed
-- and the sidecar answers with a line that names exactly that spell (squad_chat.py, handle_req), never a free chat reply (the player's line itself is consumed
-- by this router, so the sidecar never sees it as CHAT: PARTY_REQUESTS_AUDIT.md G19). The sidecar is read from state.json (in_offset): when it has not read
-- the REQ line after PR.AI_WAIT seconds (not running, paused) the router says its own plain line. Speech off: the plain line only, no AI.
-- env hooks for the tests: PR.env.speechOn(player, mate), PR.env.sendReq(line) -> bytes in the file after the write | nil, PR.env.sidecarOffset() -> n | nil.
-----------------------------------
PR.AI_WAIT = 6

local function speechOn(player, mate)
    local env = PR.env
    if env ~= nil and env.speechOn ~= nil then
        return env.speechOn(player, mate) == true
    end
    local SP, host = speaker(), host_()
    if not SP or not SP.enabled or not host or not host.keyOf then
        return false
    end
    local key = try(host.keyOf, mate.e)
    return key ~= nil and SP.enabled(player, key) == true
end

local function chatDir()
    local ok, paths = pcall(require, 'modules/custom/lua/kit_paths')
    if ok and type(paths) == 'table' and type(paths.kit) == 'string' and paths.kit ~= '' then
        return paths.kit .. 'squad-chat/'
    end
    return 'C:/FFXISOLO/squad-chat/'
end

local function clean(s)
    return (tostring(s or ''):gsub('[%c]', ' '))
end

local function sendReq(line)
    local env = PR.env
    if env ~= nil and env.sendReq ~= nil then
        return env.sendReq(line)
    end
    local f = io.open(chatDir() .. 'in.txt', 'a')
    if f == nil then
        return nil
    end
    f:write(line .. '\n')
    local size = f:seek('end')
    f:close()
    return size
end

local function sidecarOffset()
    local env = PR.env
    if env ~= nil and env.sidecarOffset ~= nil then
        return env.sidecarOffset()
    end
    local f = io.open(chatDir() .. 'state.json', 'r')
    if f == nil then
        return nil
    end
    local text = f:read('*a')
    f:close()
    return tonumber(tostring(text):match('"in_offset"%s*:%s*(%d+)'))
end

-- an update can replace the sidecar with one that does not know REQ: it reads past the line, so nobody would say anything
local function sidecarTakesReq()
    local env = PR.env
    if env ~= nil and env.sendReq ~= nil then
        return env.takesReq ~= false
    end
    if PR.reqSupport == nil then
        local f = io.open(chatDir() .. 'squad_chat.py', 'r')
        PR.reqSupport = f ~= nil and f:read('*a'):find('handle_req', 1, true) ~= nil
        if f ~= nil then
            f:close()
        end
    end
    return PR.reqSupport
end

-- true when the sidecar has the line (or the router waits for it); false = say the plain line now
local function aiLine(req, cand, facts, kind)
    if not speechOn(req.owner, cand) or not sidecarTakesReq() then
        return false
    end
    local line = table.concat({ 'REQ', clean(cand.name), clean(facts.spell), clean(facts.who), clean(req.intent.text) }, '	')
    local size = sendReq(line)
    if size == nil then
        return false
    end
    logReq(req, string.format('%s: speech is on, the line for %s goes to the chat sidecar', tostring(cand.name), tostring(facts.spell)))
    later(req, PR.AI_WAIT * 1000, function()
        local off = sidecarOffset()
        if off == nil or off < size then
            PR.voice(req.owner, cand, kind, facts)
        end
    end)
    return true
end

local function ack(req, unit, cand, kind)
    local facts = { spell = spellText(req, unit), who = whoText(req) }
    if (kind == 'ack' or kind == 'takeover') and aiLine(req, cand, facts, kind) then
        return
    end
    PR.voice(req.owner, cand, kind, facts)
end

-- the cast was accepted (Squads: at once, Gambits: when her line started it)
local function accepted(req, unit, cand)
    unit.state, unit.cand, unit.spell = 'casting', cand, cand.spell
    req.caster = cand -- the holder of the request: she keeps the next members while she can (candidatesFor, step)
    local data = spellData(cand.spell)
    local ms = data ~= nil and data[3] or 3000
    setClaim(req, unit, math.floor(ms / 1000) + PR.CLAIM_SECONDS)
    if not req.acked then
        req.acked, req.speaker = true, cand
        ack(req, unit, cand, 'ack')
    elseif unit.takeover and not req.tookOver then
        req.tookOver, req.speaker = true, cand
        ack(req, unit, cand, 'takeover')
    end

    logReq(req, string.format('%s casts %s on %s (%s)', tostring(cand.name), cand.spell, tostring(unit.tname), cand.kind))
    if cand.kind == 'gambits' then
        -- the short line of the engine itself, in the system tab: it does not depend on the mate's chat voice
        pcall(function() req.owner:printToPlayer(string.format('[gown] %s casts %s on %s', tostring(cand.name), tostring(cand.spell), unit.tname == 'you' and 'you' or tostring(unit.tname))) end)
    end
    local token = unit.token
    later(req, ms + 2000, function()
        if unit.token ~= token or unit.state ~= 'casting' or req.finished then
            return
        end
        -- did it land? what cannot be read is taken as landed
        local fam = D.FAMILIES[unit.fam]
        local landed = true
        if fam.dead then
            landed = alive(unit.target)
        elseif fam.effect ~= nil and fam.kind == 'target' then
            landed = hasEffect(unit.target, fam.effect)
        end

        if landed then
            unit.state = 'done'
            logReq(req, string.format('%s landed on %s', unit.spell or cand.spell, tostring(unit.tname)))
        else
            unit.attempts = unit.attempts + 1
            unit.tried[cand.id] = true
            unit.takeover = true
            unit.state = unit.attempts >= PR.MAX_ATTEMPTS and 'failed' or 'pending'
            logReq(req, string.format('%s did not land on %s (try %d)', unit.spell or cand.spell, tostring(unit.tname), unit.attempts))
        end

        step(req)
    end)
end

local function assignGambits(req, unit, cand)
    local token = unit.token
    PR.assign[cand.id] = {
        req = req,
        unit = unit,
        cand = cand,
        key = unit.fam,
        spell = cand.spell,
        target = D.FAMILIES[unit.fam].kind == 'party' and cand.e or unit.target,
        state = 'wait',
        tries = 0,
        expires = now() + PR.ASSIGN_SECONDS,
        token = token,
    }
    unit.state = 'assigned'
    later(req, PR.ASSIGN_SECONDS * 1000 + 500, function()
        local a = PR.assign[cand.id]
        if a ~= nil and a.token == token and a.state == 'wait' then
            PR.assign[cand.id] = nil
            if unit.token == token and unit.state == 'assigned' then
                unit.tried[cand.id], unit.state = true, 'pending'
                unit.reasons.off = true
                logReq(
                    req,
                    string.format(
                        '%s did not start %s in time (her line is off or she is busy), the next one takes it',
                        tostring(cand.name),
                        cand.spell
                    )
                )
                step(req)
            end
        end
    end)
end

-- the one-raiser-per-body latch of gown_mateact.lua for the router, unless the switch SQ_KO_AUTO is explicitly off (char var of the mate's master, default on): returns gown_mateact and the host table, or nil
-- (switch off, or gown_mateact not installed) so that the router behaves exactly as the stock one
function PR.koLatch(mob)
    local ok, SA = pcall(require, 'modules/custom/lua/gown_mateact')
    if not ok or type(SA) ~= 'table' or SA.raise_held == nil or SA.ko_auto_of == nil then return nil end
    local okM, master = pcall(function() return mob:getMaster() end)
    if not okM or SA.ko_auto_of(master) ~= true then return nil end
    return SA, { id = idOf, alive = function(e) return not dead(e) end, now = now, ko_auto = function() return true end }
end

-- a Gambits-owned mate's line reports (gambits_own rows): cast = her cast went out, else it was refused
function PR.rowResult(mate, assignment, castOk, why)
    local req, unit, cand = assignment.req, assignment.unit, assignment.cand
    PR.assign[cand.id] = nil
    if req == nil or req.finished or unit.token ~= assignment.token or unit.state ~= 'assigned' then
        return
    end
    if castOk then
        accepted(req, unit, cand)
    else
        unit.tried[cand.id], unit.state = true, 'pending'
        unit.reasons[why == 'expired' and 'off' or 'mp'] = true
        logReq(req, string.format('%s could not cast %s (%s), the next one takes it', tostring(cand.name), cand.spell, tostring(why)))
        step(req)
    end
end

-- the candidates for a unit, best first, with the reasons the others cannot (for the one line when nobody can)
local function candidatesFor(req, unit)
    local fam = D.FAMILIES[unit.fam]
    local cands, reasons, holderRecast = {}, {}, false
    local holder = req.caster or req.speaker
    for _, m in ipairs(req.mates) do
        if (req.intent.asked == nil or req.intent.asked.id == m.id) and not unit.tried[m.id] then
            local target = unit.target
            local ok, a, b = PR.capable(m, fam, req.intent.tiers[unit.fam], target)
            if ok then
                local c = { e = m.e, id = m.id, name = m.name, job = m.job, idx = m.idx, kind = m.kind, idle = m.idle, spell = a, left = b, sub = false }
                local H = H_()
                if H ~= nil and H.unlocked ~= nil then
                    local _, from = H.unlocked(m.e, 'spell', a)
                    c.sub = from == 'sub'
                end

                c.dist = fam.kind == 'target' and try(function()
                    return m.e:checkDistance(target)
                end) or 0
                c.dist = c.dist or 0
                cands[#cands + 1] = c
            else
                reasons[a] = true
                -- the holder only has to wait out her own recast: she keeps the group request (step waits a second for her)
                if a == 'recast' and holder ~= nil and m.id == holder.id then
                    holderRecast = true
                end
            end
        end
    end

    PR.rank(cands, fam)
    -- nobody can do the spell (Haste, Refresh, Regen): the same request goes to the Bard's song for it (March, Ballad, Paeon), for the player only
    if #cands == 0 and not holderRecast and fam.alt ~= nil and not unit.alt and unit.tid == ownerKey(req.owner) and D.FAMILIES[fam.alt] ~= nil then
        local keep = unit.fam
        unit.alt, unit.fam, unit.tried = true, fam.alt, {}
        local c2, r2, h2 = candidatesFor(req, unit)
        if #c2 > 0 then
            return c2, r2, h2
        end
        unit.alt, unit.fam = nil, keep
    end
    -- the one who is already doing this request keeps it (one voice, one caster for a whole group) until she cannot; the next one who
    -- takes a member becomes the holder (accepted), so a refilled first caster does not come back in turn
    if holder ~= nil then
        for i, c in ipairs(cands) do
            if c.id == holder.id and i > 1 then
                table.remove(cands, i)
                table.insert(cands, 1, c)
                break
            end
        end
    end

    return cands, reasons, holderRecast
end

step = function(req)
    if req.finished then
        return
    end
    local unit = pending(req)
    if unit == nil then
        for _, u in ipairs(req.units) do
            if u.state == 'assigned' or u.state == 'casting' then
                return
            end
        end

        return finish(req)
    end

    -- somebody else's cast on the same person is already in the air: this unit is theirs (a repeated line, a second path)
    unit.token = (unit.token or 0) + 1
    local cands, reasons, holderRecast = candidatesFor(req, unit)
    for r in pairs(unit.reasons) do
        reasons[r] = true
    end
    -- (fix/party-requests-followups) the holder of a group request is busy finishing her last cast, or waits out her own recast: wait a second
    -- for her (at most PR.BUSY_RETRIES times) instead of giving the next member to the next candidate, which made two casters take turns.
    -- Only "she cannot" (MP, range, refused, or the waits used up) hands the request over.
    local holder = req.caster or req.speaker
    local function waitForHolder(cand)
        return holder ~= nil and cand.id == holder.id and (unit.waits or 0) < PR.BUSY_RETRIES
    end
    local sawBusy = holderRecast and (unit.waits or 0) < PR.BUSY_RETRIES
    for _, cand in ipairs(sawBusy and {} or cands) do
        if cand.kind == 'gambits' then
            if (try(function()
                return cand.e:getLocalVar('GOWN_NEXT')
            end) or 0) > now() then
                sawBusy = true
                if waitForHolder(cand) then
                    break
                end
            else
                local fam = D.FAMILIES[unit.fam]
                local H = H_()
                -- ASK = a direct order: a Gambits-owned mate casts it through the engine's own cast path (H.castSpell, the one her rows use), whatever the
                -- Squads action switches say and whatever her gambit line for it says. A stopped mate is not asked (H.stopped: she casts nothing).
                -- A Raise keeps the row: it walks into reach first.
                if H ~= nil and H.castSpell ~= nil and not fam.dead then
                    local target = fam.kind == 'party' and cand.e or unit.target
                    if H.busy ~= nil and try(H.busy, cand.e) == true then
                        sawBusy = true
                        if waitForHolder(cand) then
                            break
                        end
                    else
                        local okP, okCast, whyCast = pcall(H.castSpell, cand.e, cand.spell, target, { explicit = true })      -- an order of the owner: the town quiet rule and the offense hold never apply
                        if okP and okCast then
                            return accepted(req, unit, cand)
                        end
                        unit.tried[cand.id] = true
                        -- the REAL reason (round 19: "None of us have learned it" was printed for a refusal that had nothing to do with it): the cast ladder says why it said no
                        local why = okP and tostring(whyCast or 'refused') or 'error'
                        local kind = REFUSAL_KIND[why]
                        if kind == nil then
                            kind = 'refused'
                            unit.refusal = why
                        end
                        unit.reasons[kind] = true
                        logReq(req, string.format('%s could not cast %s: %s', tostring(cand.name), cand.spell, why))
                    end
                else
                    return assignGambits(req, unit, cand)
                end
            end
        else
            local res, why = castSquads(req, unit, cand)
            if res == 'accepted' then
                return accepted(req, unit, cand)
            elseif res == 'busy' then
                sawBusy = true
                if waitForHolder(cand) then
                    break
                end
            else
                unit.tried[cand.id] = true
                unit.reasons[({ notready = 'mp', notarget = 'range', unknown = 'level' })[why] or 'mp'] = true
                logReq(req, string.format('%s refused %s (%s)', tostring(cand.name), cand.spell, tostring(why)))
            end
        end
    end

    if sawBusy and (unit.waits or 0) < PR.BUSY_RETRIES then
        unit.waits = (unit.waits or 0) + 1
        local token = unit.token
        later(req, 1000, function()
            if unit.token == token and not req.finished then
                step(req)
            end
        end)
        return
    end

    for r in pairs(unit.reasons) do reasons[r] = true end      -- the refusals of THIS step count (they were recorded after the reasons were gathered)
    unit.state = 'failed'
    unit.why = sawBusy and 'busy' or firstWhy(reasons)
    -- every asked mate refused it one after the other: say the likeliest reason
    if next(reasons) == nil and #cands > 0 then
        unit.why = 'mp'
    end
    logReq(req, string.format('nobody can do %s on %s (%s)', unit.fam, tostring(unit.tname), unit.why))
    return step(req)
end

-- the reason line for a failed unit. An idle (Ready) mate is named, with the way out: a KO'd owner is exactly when a Raise matters
function PR.whyText(req, unit)
    local why = unit.why or 'level'
    if why == 'refused' and unit.refusal ~= nil then
        return 'Refused by the game here: ' .. tostring(unit.refusal) .. '.'
    end
    if why ~= 'idle' then
        return WHY[why] or WHY.level
    end
    local names = {}
    for _, m in ipairs(PR.mates(req.owner) or {}) do
        if m.idle and m.kind == 'gambits' then
            names[#names + 1] = tostring(m.name)
        end
    end
    if #names == 0 then
        return WHY.idle
    end
    local who = #names <= 2 and table.concat(names, ' and ') or (tostring(#names) .. ' mates')
    return who .. (#names == 1 and ' is' or ' are') .. ' idle, press Activate all.'   -- (short: the line must fit 80 characters)
end

finish = function(req)
    if req.finished then
        return
    end
    req.finished = true
    local done, failed, already, skipped = {}, {}, {}, {}
    for _, u in ipairs(req.units) do
        if u.state == 'done' then
            done[#done + 1] = u
        elseif u.state == 'failed' then
            failed[#failed + 1] = u
        elseif u.state == 'already' or u.state == 'noneed' then
            already[#already + 1] = u
        else
            skipped[#skipped + 1] = u
        end
    end

    local firstUnit = req.units[1]
    local fam = firstUnit ~= nil and D.FAMILIES[firstUnit.fam] or nil
    if not req.acked and fam ~= nil then
        local speaker = speakerFor(req.mates, fam, req.intent.asked)
        if speaker ~= nil then
            if #already > 0 and #failed == 0 and #skipped == 0 then
                PR.voice(
                    req.owner,
                    speaker,
                    already[1].state == 'noneed' and 'noneed' or 'already',
                    { spell = spellText(req, firstUnit), who = whoText({ intent = req.intent, units = already, owner = req.owner }) }
                )
            elseif #failed > 0 then
                PR.voice(
                    req.owner,
                    speaker,
                    'nobody',
                    { spell = spellText(req, failed[1]), why = PR.whyText(req, failed[1]), who = whoText(req) }
                )
            elseif #skipped > 0 and skipped[1].refuse ~= nil then
                PR.voice(req.owner, speaker, 'refuse', { spell = spellText(req, skipped[1]), why = skipped[1].refuse })
            end
        end
    elseif req.acked and #failed > 0 and req.speaker ~= nil then
        PR.voice(req.owner, req.speaker, #done > 0 and 'partial' or 'fail', {
            spell = spellText(req, failed[1]),
            who = #done > 0 and whoText({ intent = req.intent, units = done, owner = req.owner })
                or whoText({ intent = req.intent, units = failed, owner = req.owner }),
        })
    end

    logReq(req, string.format('finished: done=%d failed=%d already=%d skipped=%d', #done, #failed, #already, #skipped))
    local mine = PR.reqs[ownerKey(req.owner)] or {}
    for i = #mine, 1, -1 do
        if mine[i] == req then
            table.remove(mine, i)
        end
    end
    -- the claim stays for a few seconds: a repeated line right after is "taken", not a second cast
    for _, c in pairs(claimsOf(req.owner)) do
        if c.req == req.id then
            c.untilT = math.min(c.untilT, now() + 2)
        end
    end
end

-- the monster to put to sleep: one that is on the party, is not the one you are fighting and is not asleep already
function PR.extraFoe(player)
    local ids = {}
    for _, e in ipairs(party(player)) do
        ids[idOf(e) or 0] = true
    end
    local main = try(function() return player:getTarget() end)
    local mainId = main ~= nil and idOf(main) or nil
    local list = {}
    for _, m in pairs(try(function() return player:getZone():getMobs() end) or {}) do
        local on = try(function() return m:isAlive() and m:isEngaged() and m:getTarget() end)
        if on and ids[idOf(on) or 0] and (try(function() return player:checkDistance(m) end) or 99) <= 25 then
            list[#list + 1] = m
        end
    end
    -- with nothing selected, the most hurt one is taken to be the one the party is on
    table.sort(list, function(a, b) return (try(function() return a:getHPP() end) or 100) < (try(function() return b:getHPP() end) or 100) end)
    if mainId == nil and list[1] ~= nil then
        mainId = idOf(list[1])
    end
    for i = #list, 1, -1 do
        local m = list[i]
        if idOf(m) ~= mainId and not (hasEffect(m, 'SLEEP_I') or hasEffect(m, 'SLEEP_II') or hasEffect(m, 'LULLABY')) then
            return m
        end
    end
end

-- build the units of a request: one per target and family, in order
local function buildUnits(req, player, intent)
    local H = H_()
    local ownerId = ownerKey(player)
    local zone = zoneOf(player)
    local units = {}
    local function addUnit(key, target, tname)
        local fam = D.FAMILIES[key]
        local u = {
            fam = key,
            target = target,
            tid = idOf(target) or 0,
            tname = tname or nameOf(target) or '?',
            state = 'pending',
            tried = {},
            reasons = {},
            attempts = 0,
            token = 0,
        }
        if fam.kind == 'caster' then
            u.state, u.refuse = 'skipped', fam.refuse
        elseif target ~= nil and zoneOf(target) ~= zone then
            u.state = 'skipped'
        elseif fam.dead and not dead(target) then
            u.state, u.refuse =
                'skipped',
                (idOf(target) == ownerId and 'You are standing, nobody needs a Raise.' or (tname .. ' is standing, no Raise needed.'))
        elseif not fam.dead and fam.kind == 'target' and dead(target) then
            u.state = 'skipped'
        elseif fam.kind == 'target' and not needed(fam, target) then
            u.state = 'noneed'
        elseif fam.effect ~= nil and (fam.kind == 'target' or fam.kind == 'party') and hasEffect(target, fam.effect) then
            u.state = 'already'
        end

        units[#units + 1] = u
    end

    for _, key in ipairs(intent.keys) do
        local fam = D.FAMILIES[key]
        local targets = {}
        local function add(e)
            for _, t in ipairs(targets) do
                if idOf(t) == idOf(e) then
                    return
                end
            end
            targets[#targets + 1] = e
        end
        local foe = fam.kind == 'foe' and PR.extraFoe(player) or nil
        if fam.kind == 'party' or fam.kind == 'caster' then
            add(player)
        elseif fam.kind == 'foe' then
            if foe == nil then
                addUnit(key, player, 'you')
                units[#units].state, units[#units].refuse = 'skipped', 'There is no second monster on us to put to sleep.'
            else
                addUnit(key, foe, 'the other one')
            end
        else
            if intent.group then
                for _, e in ipairs(groupTargets(player, fam)) do
                    add(e)
                end
            end
            if intent.me then
                add(player)
            end
            for _, e in ipairs(intent.members) do
                add(e)
            end
            -- "raise" with nobody named: the one who is down (you, else the first fallen person of the party)
            if fam.dead and not intent.group and intent.me and not dead(player) and #intent.members == 0 then
                targets = {}
                for _, e in ipairs(groupTargets(player, fam)) do
                    add(e)
                end
                if #targets == 0 then
                    add(player)
                end
            end
        end

        for _, t in ipairs(targets) do
            if #units < PR.MAX_UNITS then
                addUnit(key, t, idOf(t) == ownerId and 'you' or nameOf(t))
            end
        end
    end

    -- the player first, then the party order; per person every family in the order asked ("sneak and invis everyone": Sneak then Invisible on
    -- you, then Sneak then Invisible on the next one). Stable: a person stays where the first family put her.
    local order, by = {}, {}
    for _, u in ipairs(units) do
        if by[u.tid] == nil then
            by[u.tid] = {}
            order[#order + 1] = u.tid
        end
        by[u.tid][#by[u.tid] + 1] = u
    end

    local sorted = {}
    for _, tid in ipairs(order) do
        for _, u in ipairs(by[tid]) do
            sorted[#sorted + 1] = u
        end
    end

    return sorted
end

-----------------------------------
-- entry points
-----------------------------------
local function sig(intent, units)
    local ids = {}
    for _, u in ipairs(units) do
        ids[#ids + 1] = u.fam .. ':' .. tostring(u.tid)
    end
    table.sort(ids)
    return table.concat(ids, ',')
end

-- bots (real players run by the server) in the party, other than the player
function PR.botsPresent(player)
    local isBot = rawget(_G, 'BotIsBot')
    if type(isBot) ~= 'function' then
        return false
    end
    local pc = PCT()
    for _, e in ipairs(party(player)) do
        if
            try(function()
                return e:getObjType() == pc
            end) == true
            and idOf(e) ~= idOf(player)
            and try(isBot, idOf(e)) == true
        then
            return true
        end
    end

    return false
end

-- can any mate take at least one unit of this request?
function PR.anyCandidate(req)
    for _, u in ipairs(req.units) do
        if u.state == 'pending' and #candidatesFor(req, u) > 0 then
            return true
        end
    end

    return false
end

-- text: the words; fromButton: they came from the window (answer when they are not a request). Returns true when the line is handled.
function PR.request(player, text, fromButton)
    if PR.inert or player == nil or isOff(player) then
        return false
    end
    pcall(PR.attach)
    local mates = PR.mates(player)
    local intent = PR.parse(text, { member = memberByName(player), mate = mateByName(mates) })
    if intent == nil then
        return false
    end
    local ownerId = ownerKey(player)
    -- implicit words ("poisoned", "i died") only act when there is something to do; they never answer "nobody"
    if #mates == 0 then
        return false
    end
    local req = { id = 0, owner = player, intent = intent, mates = mates, units = {}, started = now(), acked = false }
    req.units = buildUnits(req, player, intent)
    if #req.units == 0 then
        return false
    end
    -- a repeated line while the same request is in the air: taken, silent
    local s = sig(intent, req.units)
    for _, other in ipairs(PR.reqs[ownerId] or {}) do
        if not other.finished and other.sig == s then
            print(string.format('[party-req] id=%d the same request again: taken, no second cast', other.id))
            PR.recent[ownerId] = { text = text, t = now(), consumed = true }
            return true
        end
    end

    for _, u in ipairs(req.units) do
        if u.state == 'pending' and claimed(player, u) then
            u.state = 'skipped'
        end
    end

    -- implicit words ("poisoned", "i died") only act when there is something to do, and never answer "nobody": the line goes back
    local anyPending = false
    for _, u in ipairs(req.units) do
        if u.state == 'pending' then
            anyPending = true
        end
    end
    if intent.implicit and not anyPending then
        return false
    end
    -- bots in the party and none of our mates can: the line is theirs (their own spell request answers; one voice)
    if PR.botsPresent(player) and not PR.anyCandidate(req) then
        return false
    end
    req.sig = s
    PR.seq = PR.seq + 1
    req.id = PR.seq
    PR.reqs[ownerId] = PR.reqs[ownerId] or {}
    PR.reqs[ownerId][#PR.reqs[ownerId] + 1] = req
    PR.recent[ownerId] = { text = text, t = now(), consumed = true }
    logReq(req, string.format('"%s" -> %d unit(s), %d mate(s)%s', tostring(text), #req.units, #mates, fromButton and ' (button)' or ''))
    step(req)
    return true
end

-- the hook in squad_logic.lua L.onChat
function PR.onChat(player, text, hadAutoTranslate)
    local ok, handled = pcall(PR.request, player, text, false)
    if not ok then
        print('[party-req] error: ' .. tostring(handled))
        return false
    end

    return handled == true
end

-- is this line a request the router would handle? (pure look, no cast: the chat sidecar and the bots ask)
function PR.isRequest(player, text)
    if PR.inert or isOff(player) or type(text) ~= 'string' then
        return false
    end
    local mates = PR.mates(player)
    if #mates == 0 then
        return false
    end
    return PR.parse(text, { member = memberByName(player), mate = mateByName(mates) }) ~= nil
end

function PR.consumedLine(player, text)
    local r = PR.recent[ownerKey(player)]
    return r ~= nil and r.consumed == true and r.text == text and now() - r.t <= 3
end

-----------------------------------
-- the plain orders that are not a spell. Only a line that is exactly the order (a mate's name or "all" in front, "please" / "me" after).
-- Attack and Stop run the server's own !squad command, as the two buttons of the Ask window do. The others have no chat order, so one
-- mate says what does the job.
-----------------------------------
local ORDER_TAIL = { please = true, pls = true, plz = true, me = true, us = true, now = true, here = true }
local ORDER_WORDS = { attack = 'attack', stop = 'stop', follow = 'follow', wait = 'wait', stay = 'wait', teleport = 'teleport', tele = 'teleport' }

PR.ORDER_SAYS = {
    follow = 'I follow you already. Type !squad follow close, normal or far to change how close.',
    wait = 'I have no wait order. !idle on holds the whole squad, !idle off lets us go.',
    teleport = 'Which one? Say tele holla, dem, mea, yhoat, altep or vahzl.',
    one = 'That order is for the whole squad. Say it without my name.',
    nocommand = 'This server has no squad orders, so I cannot.',
}

function PR.order(player, text)
    if PR.inert or player == nil or isOff(player) or type(text) ~= 'string' then
        return false
    end
    local first = text:match('^%s*(.)')
    if first == nil or first == '!' or first == '/' then
        return false
    end
    local toks = PR.tokens(text)
    local mates = PR.mates(player)
    if #toks == 0 or #mates == 0 then
        return false
    end
    local named = #toks > 1 and mateByName(mates)(toks[1]) or nil
    if named ~= nil or (#toks > 1 and (toks[1] == 'all' or toks[1] == 'everyone')) then
        table.remove(toks, 1)
    end
    while #toks > 1 and ORDER_TAIL[toks[#toks]] do
        toks[#toks] = nil
    end
    local order = #toks == 1 and ORDER_WORDS[toks[1]] or nil
    if order == nil then
        return false
    end
    local speakerMate = named or mates[1]
    if order == 'attack' or order == 'stop' then
        local command = xi ~= nil and xi.commands ~= nil and xi.commands.squad or nil
        if named ~= nil then
            emitLine(player, speakerMate, PR.ORDER_SAYS.one)
        elseif command == nil or type(command.onTrigger) ~= 'function' then
            emitLine(player, speakerMate, PR.ORDER_SAYS.nocommand)
        else
            local ok, err = pcall(command.onTrigger, player, order)
            if not ok then
                print('[party-req] !squad ' .. order .. ' failed: ' .. tostring(err))
            end
        end
    else
        emitLine(player, speakerMate, PR.ORDER_SAYS[order])
    end
    print(string.format('[party-req] chat order "%s" read as %s', text, order))
    return true
end

-- a typed party line while a Gambits mate is out. The stock chat orders skip a mate another system owns, so without this such a line gets no
-- answer. With no Gambits mate out nothing here runs and the stock Squads chat is untouched.
function PR.chatLine(player, text, hadAutoTranslate)
    if PR.inert or player == nil or isOff(player) then
        return false
    end
    for _, mate in ipairs(PR.mates(player)) do
        if mate.kind == 'gambits' then
            return PR.onChat(player, text, hadAutoTranslate) or PR.order(player, text)
        end
    end

    return false
end

-----------------------------------
-- the other chat paths are told about a handled line (wrapped once, re-wrapped after a hot reload)
-----------------------------------
function PR.attach()
    if xi == nil then
        return
    end
    -- squad.cpp calls this for every party line. An update replaces squad_logic.lua and drops the patched hook in it, so the router hooks here
    if xi.squad ~= nil and type(xi.squad.onChatCommand) == 'function' and xi.squad.onChatCommand ~= PR.chatWrap then
        local orig = xi.squad.onChatCommand
        PR.chatWrap = function(player, text, ...)
            local ok, handled = pcall(PR.chatLine, player, text, ...)
            if ok and handled then
                return
            elseif not ok then
                print('[party-req] chat line failed: ' .. tostring(handled))
            end
            return orig(player, text, ...)
        end

        xi.squad.onChatCommand = PR.chatWrap
    end
    if xi.bots ~= nil and type(xi.bots.partyOrder) == 'function' and xi.bots.partyOrder ~= PR.botWrap then
        local orig = xi.bots.partyOrder
        PR.botWrap = function(player, text, ...)
            -- the bots' own spell request would be a second caster for a line a mate took (audit G1)
            if PR.consumedLine(player, text) then
                return
            end
            return orig(player, text, ...)
        end

        xi.bots.partyOrder = PR.botWrap
    end

    if xi.squad ~= nil and type(xi.squad.onPartyChat) == 'function' and xi.squad.onPartyChat ~= PR.talkWrap then
        local orig = xi.squad.onPartyChat
        PR.talkWrap = function(player, text, ...)
            -- the dev team's chat sidecar logs every party line, a request the router took included: its CHAT line is written as it is stock
            -- (no-break gate finding 3; the router does not hold a line back from it any more)
            return orig(player, text, ...)
        end

        xi.squad.onPartyChat = PR.talkWrap
    end
end

-----------------------------------
-- the visible Gambits lines (core/server/gambits_own.lua builds them; gown_rows.lua is the vocabulary)
-----------------------------------
function PR.rowSpecs()
    local out = {}
    for _, id in ipairs(D.ROW_ORDER) do
        local def = D.ROWS[id]
        local keys, jobs, minLevel = {}, {}, 99
        for _, key in ipairs(D.ORDER) do
            local f = D.FAMILIES[key]
            if f.row == id then
                keys[#keys + 1] = key
                local H = H_()
                for _, s in ipairs(f.spells) do
                    local data = spellData(s)
                    for _, j in ipairs(def.jobs) do
                        local lv = data ~= nil and data.lv ~= nil and data.lv[H ~= nil and H.JOB ~= nil and H.JOB[j] or 0] or nil
                        if lv ~= nil and lv < minLevel then
                            minLevel = lv
                        end
                    end
                end
            end
        end

        for _, j in ipairs(def.jobs) do
            jobs[j] = true
        end
        out[#out + 1] = {
            id = id,
            label = def.label,
            on = true,
            ooc = true,
            town = true,
            minLevel = minLevel < 99 and minLevel or 1,
            jobs = jobs,
            group = 'party',
            shared = true,
            request = true,
            target = { rule = 'requested' },
            when = { { cond = 'party_request', args = { keys = keys } } },
            action = { type = 'cast_request', args = { keys = keys } },
        }
    end

    return out
end

-- registers the words of the lines in gown_rows.lua (R): target requested, condition party_request, action cast_request
function PR.register(R, H)
    if R == nil or H == nil or PR.registeredIn == R then
        return
    end
    PR.registeredIn = R
    R.targets.requested = {
        who = function(mob)
            local a = PR.assign[idOf(mob)]
            return a ~= nil and a.state == 'wait' and a.target or nil
        end,
    }

    R.conditions.party_request = {
        valid = function(a)
            if type(a.keys) ~= 'table' or #a.keys == 0 then
                return 'keys', 'keys must be a list of request names'
            end
            for _, k in ipairs(a.keys) do
                if D.FAMILIES[k] == nil then
                    return 'keys', 'unknown request ' .. tostring(k)
                end
            end
        end,
        fn = function(mob, ctx, a)
            if (ctx ~= nil and ctx.isPlayer) or H.isPC(mob) then
                return false
            end
            local as = PR.assign[idOf(mob)]
            if as == nil or as.state ~= 'wait' then
                return false
            end
            for _, k in ipairs(a.keys) do
                if k == as.key then
                    return true
                end
            end
            return false
        end,
    }

    R.actions.cast_request = {
        targets = { requested = true },
        valid = function(a)
            if type(a.keys) ~= 'table' or #a.keys == 0 then
                return 'keys', 'keys must be a list of request names'
            end
        end,
        build = function(row)
            row.run = function(mob, ctx)
                if (ctx ~= nil and ctx.isPlayer) or H.isPC(mob) then
                    return false
                end
                local as = PR.assign[idOf(mob)]
                if as == nil or as.state ~= 'wait' then
                    return false
                end
                if now() > as.expires then
                    as.state = 'expired'
                    PR.rowResult(mob, as, false, 'expired')
                    return false
                end

                if H.busy ~= nil and H.busy(mob) then
                    return false
                end
                -- a Raise ("raise", "raise me", "raise the bard"): into 18 yalms and line of sight of the body first, one walk at most 30 s
                local RZ = R.RAISE
                if RZ ~= nil and as.spell ~= nil and tostring(as.spell):find('^RAISE') and as.target ~= nil then
                    -- ONE raiser per body, unless the switch SQ_KO_AUTO is explicitly off (default on; off: the router is exactly the stock one): a Raise the Squads rows (sq_rows_heal.lua H.ko) or
                    -- another mate already has on its way latches the body (gown_mateact.lua A.raise_held, the table SQUAD_STATE.raising); this mate waits and her request runs out on
                    -- its own. The router latches the body when it casts.
                    local SA, lh = PR.koLatch(mob)
                    if SA ~= nil and SA.raise_held(lh, as.target, mob) then
                        return false
                    end
                    as.walkT = as.walkT or now()
                    if now() - as.walkT <= 30 and RZ.stepIn(mob, as.target, 'party_raise') then
                        as.expires = math.max(as.expires, now() + 2)
                        return true
                    end
                end

                as.tries = as.tries + 1
                local ok = H.castSpell(mob, as.spell, as.target)
                if ok then
                    local fam = D.FAMILIES[as.key]
                    if fam ~= nil and fam.wish ~= nil and H.wishSong ~= nil then
                        H.wishSong(mob, fam.wish, PR.SONG_KEEP)
                    end
                    if as.spell ~= nil and tostring(as.spell):find('^RAISE') and as.target ~= nil then
                        local SA, lh = PR.koLatch(mob)
                        if SA ~= nil then SA.raise_take(lh, as.target, mob) end
                    end
                    as.state = 'cast'
                    PR.rowResult(mob, as, true)
                    return true
                end

                if as.tries >= 3 then
                    as.state = 'refused'
                    PR.rowResult(mob, as, false, 'refused')
                end

                return false
            end
        end,
    }
end

-----------------------------------
-- !ask: the request buttons of the windows send the same words ( !ask sneak me, !ask raise, !ask sneak everyone )
-----------------------------------
function PR.status(player)
    local lines = {}
    lines[#lines + 1] = string.format('party requests: %s, %d mate(s) out', isOff(player) and 'OFF (!ask on)' or 'on', #PR.mates(player))
    for _, r in ipairs(PR.reqs[ownerKey(player)] or {}) do
        lines[#lines + 1] = string.format('  request %d: %s%s', r.id, table.concat(r.intent.keys, '+'), r.acked and ' (acknowledged)' or '')
    end

    return lines
end

if xi ~= nil and xi.module ~= nil and xi.module.registerCommand ~= nil and not PR.commandRegistered then
    PR.commandRegistered = true
    pcall(function()
        local command = { cmdprops = { permission = 0, parameters = string.rep('s', 12) } }
        command.onTrigger = function(player, ...)
            local words = {}
            for i = 1, select('#', ...) do
                local w = select(i, ...)
                if w ~= nil and tostring(w) ~= '' then
                    words[#words + 1] = tostring(w)
                end
            end

            local first = (words[1] or ''):lower()
            if first == '' or first == 'status' or first == 'list' then
                for _, l in ipairs(PR.status(player)) do
                    player:printToPlayer(l)
                end
                if first == 'list' then
                    local names = {}
                    for _, key in ipairs(D.ORDER) do
                        names[#names + 1] = D.FAMILIES[key].words[1]
                    end
                    player:printToPlayer('ask for: ' .. table.concat(names, ', '))
                end
            elseif first == 'off' or first == 'on' then
                player:setCharVar('PR_OFF', first == 'off' and 1 or 0)
                player:printToPlayer(
                    'party requests ' .. first .. (first == 'off' and ': the Squads chat commands answer as before.' or '.')
                )
            elseif first == 'chat' then
                -- a say or tell to a mate, passed on by the add-on: ordinary talk gets no 'no mate can' line
                table.remove(words, 1)
                local line = table.concat(words, ' ')
                if not PR.request(player, line, true) then PR.order(player, line) end
            elseif not PR.request(player, table.concat(words, ' '), true) and not PR.order(player, table.concat(words, ' ')) then
                player:printToPlayer('no mate can take that request now (!ask list shows what you can ask for).')
            end
        end

        xi.module.registerCommand('ask', command)
    end)
end

pcall(PR.attach)
return PR
