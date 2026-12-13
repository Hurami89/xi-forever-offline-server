-----------------------------------
-- Gambits Revamped: MATE GEAR SWAPS. A mate changes gear for what she is casting or using, then goes back to what she was called in.
--   precast   the moment a spell starts (fast cast; NOTE the server has already fixed this cast's time by then, magic_state.cpp)
--   midcast   from her next tick until it lands (what makes that spell stronger; for a song that includes the INSTRUMENT, the ranged slot)
--   ws        while a weapon skill is readied (a mob skill: WEAPONSKILL_STATE_ENTER; her own player kind: the COMBAT_TICK before the hit)
-- STATS ONLY: the look never changes, nothing is written to the saved outfit, weapons are never swapped (TP). GIVEN GEAR ONLY.
--
-- WHAT SHE WEARS, in layers (a later layer wins slot by slot):
--   1. the automatic pick: per slot the given piece that scores best for the action
--   2. your sets, made on her Gear tab (Editor) and saved under her name and job, found BY NAME:
--        precast:  "Precast" or "FastCast"
--        midcast:  "Midcast", then the kind ("Song", "Cure", "Enhancing", "Enfeebling", "Nuke", "Dark", "Ninjutsu"),
--                  then the family ("Ballad", "March", "Minuet", "Madrigal", ... "Cure"), then the spell ("Mage's Ballad II")
--        ws:       "WS", then the weapon skill's own name ("Evisceration")
--        engaged:  "Engaged" (worn between actions while she fights)
--   3. accuracy, when the foe is 3 or more levels above her: the automatic pick leans on accuracy, and your "Acc",
--      "Engaged.Acc" and "WS.Acc" sets go on top.
--   4. (12/10) gear orders, /gambit order <mate|party> gear ...: her own order, else the party's, swaps a set name for another or adds a
--      mode's "<name>.<value>" sets on top (S.parse_orders, S.ordered; docs/design/mate-gear-scopes.md).
-- A weapon skill's automatic pick uses that weapon skill's own stat modifiers, read from the server's script for it.
-- SQUADS DATA is the source: what she wears and what the squad was given are read again (every few seconds) before a swap.
-- Switch off: GOWN_SWAP = false. Log tag: [gown-swap].
-----------------------------------
local unpack = unpack or rawget(table, 'unpack')
local S = { state = {} }

S.SETS = '../Ashita/config/addons/GambitsRevamped/gear/gear_sets.txt'
S.OLD_SETS = '../Ashita/config/addons/GambitsRevamped/gear_sets.txt'      -- where they were before the gear folder
S.SLOTS = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
-- (owner 12/10) healers and casters change weapons for what they cast (WHM, BLM, RDM, BRD, SMN, SCH, GEO); the others keep main and sub
S.CASTERS = { [3] = true, [4] = true, [5] = true, [10] = true, [15] = true, [20] = true, [21] = true }
local function may_swap(mob, slot) return slot > 1 or S.CASTERS[mob:getMainJob()] == true end

S.KIND = { [33] = 'cure', [34] = 'enhancing', [35] = 'enfeebling', [36] = 'nuke', [37] = 'dark', [39] = 'ninjutsu', [40] = 'song', [41] = 'song', [42] = 'song', [43] = 'nuke' }
S.FAMILIES = { 'ballad', 'march', 'minuet', 'madrigal', 'minne', 'paeon', 'prelude', 'mambo', 'carol', 'etude', 'mazurka', 'lullaby', 'elegy', 'threnody',
    'requiem', 'hymnus', 'curaga', 'cure', 'regen', 'refresh', 'haste', 'protect', 'shell', 'bar', 'stoneskin', 'phalanx', 'sleep', 'slow', 'paralyze', 'drain', 'aspir', 'utsusemi' }

-- what the automatic pick wants, by modifier name (a name this server's xi.mod does not have is skipped)
S.W = {
    precast    = { FASTCAST = 12, SONG_SPELLCASTING_TIME = 12 },
    cure       = { CURE_POTENCY = 14, MND = 1.5, HEALING = 2 },
    enhancing  = { ENHANCE = 10, MND = 0.4 },
    enfeebling = { MACC = 6, ENFEEBLE = 6, MND = 0.8, INT = 0.8 },
    nuke       = { MATT = 9, MACC = 3, INT = 1.5, ELEM = 3 },
    dark       = { MACC = 6, DARK = 6, INT = 1 },
    ninjutsu   = { MACC = 3, NINJUTSU = 5, MATT = 2, INT = 1 },
    song       = { ALL_SONGS_EFFECT = 40, SINGING = 10, STRING = 8, WIND = 8, CHR = 1, SONG_DURATION_BONUS = 4 },
    ws         = { STR = 2, DEX = 1, ATT = 1.2, ACC = 1, CRITHITRATE = 2, AGI = 0.5, VIT = 0.5, MND = 0.3, INT = 0.3 },
}
-- the song's own bonus (this server's data decides which instrument and piece carry it)
S.SONG_MOD = { ballad = 'BALLAD_EFFECT', march = 'MARCH_EFFECT', minuet = 'MINUET_EFFECT', madrigal = 'MADRIGAL_EFFECT', minne = 'MINNE_EFFECT', paeon = 'PAEON_EFFECT',
    prelude = 'PRELUDE_EFFECT', mambo = 'MAMBO_EFFECT', carol = 'CAROL_EFFECT', etude = 'ETUDE_EFFECT', mazurka = 'MAZURKA_EFFECT', lullaby = 'LULLABY_EFFECT',
    elegy = 'ELEGY_EFFECT', threnody = 'THRENODY_EFFECT', requiem = 'REQUIEM_EFFECT', hymnus = 'HYMNUS_EFFECT' }

local function norm(s) return (tostring(s or ''):lower():gsub('[^a-z0-9]', '')) end
S.norm = norm

local function mods_of(id)
    if S.mods == nil then
        local ok, data = pcall(require, 'modules/custom/lua/squad_item_mods')
        S.mods = (ok and type(data) == 'table') and data or {}
    end
    return S.mods[id]
end

function S.family(spell)
    local n = norm(spell)
    for _, f in ipairs(S.FAMILIES) do
        if n:find(f, 1, true) then return f end
    end
    return nil
end

-- the saved sets of one mate and job: { [normalised name] = { [slot] = id } }  (lines: set|mate|job|name|slot:id:name;...)
function S.parse_sets(text, mate, job)
    local out = {}
    for line in tostring(text or ''):gmatch('[^\r\n]+') do
        local m, j, name, rest = line:match('^set|([^|]*)|([^|]*)|([^|]*)|(.*)$')
        if m and norm(m) == norm(mate) and norm(j) == norm(job) then
            local box = {}
            for piece in rest:gmatch('[^;]+') do
                local e, id = piece:match('^(%d+):(%d+):')
                if e then box[tonumber(e)] = tonumber(id) end
            end
            out[norm(name)] = box
        end
    end
    return out
end

-- the whole file, read again at most every 5 s (`!gown gear` drops it so a new order is read at once)
function S.text()
    local now = os.time()
    if S.cache == nil or now - S.cache.at >= 5 then
        local f = io.open(S.SETS, 'rb') or (S.OLD_SETS and io.open(S.OLD_SETS, 'rb'))
        S.cache = { at = now, text = f and f:read('*a') or '' }
        if f then f:close() end
    end
    return S.cache.text
end

local function read_sets(mate, job)
    return S.parse_sets(S.text(), mate, job)
end

-- (12/10) GEAR ORDERS (docs/design/mate-gear-scopes.md): `ord|<scope>|<mate or *>|<job or *>|<key>|<value>` lines of the same file, written by
-- /gambit order <mate|party> gear ... (the add-on's gr_mateorders.lua). A key that is the name of a moment her sets are found by (engaged,
-- precast, midcast, ws, cure, ballad ...) names the set worn in its place; any other key is a MODE whose value V puts her "<name>.V" sets on top
-- (Defense PDT -> Engaged.PDT, Midcast.PDT, Cure.PDT ... whichever she has). Most specific wins, per key and per moment: her own order > the
-- party's > her saved sets by name; a scope naming a set she does not have is skipped (the next one down applies). Read with the sets, used only
-- at the events below and by `!gown gear` (no timer). Alliance orders are not built; they would go between the party and her saved sets.
S.SCOPES = { 'mate', 'party' }
S.SCOPE_SAY = { mate = 'hers', party = 'party' }
S.MOMENT_WORDS = { precast = true, fastcast = true, midcast = true, ws = true, engaged = true, acc = true, wsacc = true, engagedacc = true }
for _, k in pairs(S.KIND) do S.MOMENT_WORDS[k] = true end
for _, f in ipairs(S.FAMILIES) do S.MOMENT_WORDS[f] = true end
-- the moments a mode reaches; a mode not named here reaches all of them
S.MODE_MOMENTS = { offense = { engaged = true, ws = true }, casting = { precast = true, midcast = true }, magic = { precast = true, midcast = true } }

-- the orders that reach one mate and job: { mate = { [key] = value }, party = { ... } } (keys normalised, values as given)
function S.parse_orders(text, mate, job)
    local out = { mate = {}, party = {} }
    for line in tostring(text or ''):gmatch('[^\r\n]+') do
        local scope, m, j, key, value = line:match('^ord|(%a+)|([^|]*)|([^|]*)|([^|]+)|([^|]+)$')
        if scope and out[scope] and (j == '*' or norm(j) == norm(job)) and ((scope == 'mate' and norm(m) == norm(mate)) or (scope ~= 'mate' and m == '*')) then
            out[scope][norm(key)] = value
        end
    end
    return out
end

-- the first scope, most specific first, whose value `has` accepts: value, scope
local function pick(orders, key, has)
    for _, sc in ipairs(S.SCOPES) do
        local v = orders[sc] and orders[sc][key]
        if v and has(v) then return v, sc end
    end
    return nil
end

-- the set names of one action with the orders laid in: a moment's name swapped for the ordered set, then each mode's "<name>.V" sets on top
function S.ordered(names, state, sets, orders)
    local out, n = {}, 0
    local function has(v) return sets[norm(v)] ~= nil end
    for i = 1, 6 do
        local name = names[i]
        if name then
            n = n + 1
            out[n] = pick(orders, norm(name), has) or name
        end
    end
    local keys, seen = {}, {}
    for _, sc in ipairs(S.SCOPES) do
        for k in pairs(orders[sc] or {}) do
            if not seen[k] and not S.MOMENT_WORDS[k] then seen[k] = true keys[#keys + 1] = k end
        end
    end
    table.sort(keys)
    local plain = {}
    for i = 1, n do plain[i] = out[i] end
    for _, k in ipairs(keys) do
        local reach = S.MODE_MOMENTS[k]
        if reach == nil or reach[state] then
            for _, name in ipairs(plain) do
                local v = pick(orders, k, function(val) return sets[norm(name .. val)] ~= nil end)
                if v then n = n + 1 out[n] = name .. '.' .. v end
            end
        end
    end
    return out
end

-- what is in force for one mate and job, in words: "engaged Tough (party); defense PDT (hers); skipped: ..." (for `!gown gear`)
function S.explain(text, mate, job)
    local orders = S.parse_orders(text, mate, job)
    local sets = S.parse_sets(text, mate, job)
    local keys, seen = {}, {}
    for _, sc in ipairs(S.SCOPES) do
        for k in pairs(orders[sc]) do if not seen[k] then seen[k] = true keys[#keys + 1] = k end end
    end
    table.sort(keys)
    if #keys == 0 then return 'no gear orders; her saved sets by name' end
    local live, notes = {}, {}
    for _, k in ipairs(keys) do
        local won = false
        for _, sc in ipairs(S.SCOPES) do
            local v = orders[sc][k]
            if v then
                local has
                if S.MOMENT_WORDS[k] then
                    has = sets[norm(v)] ~= nil
                else
                    has = false
                    for name in pairs(sets) do if name:sub(-#norm(v)) == norm(v) and #name > #norm(v) then has = true end end
                end
                if not has then
                    notes[#notes + 1] = string.format('%s %s (%s) skipped: she has no %s set', k, v, S.SCOPE_SAY[sc], S.MOMENT_WORDS[k] and v or ('<moment>.' .. v))
                elseif won then
                    notes[#notes + 1] = string.format('%s %s (%s) under hers', k, v, S.SCOPE_SAY[sc])
                else
                    won = true
                    live[#live + 1] = string.format('%s %s (%s)', k, v, S.SCOPE_SAY[sc])
                end
            end
        end
    end
    local out = #live > 0 and table.concat(live, '; ') or 'no order in force'
    if #notes > 0 then out = out .. '. ' .. table.concat(notes, '; ') end
    return out
end

local function has_bit(mask, n) return math.floor((tonumber(mask) or 0) / (2 ^ n)) % 2 == 1 end

-- a piece she may wear: given to the squad, her job, her level, that slot
local function allowed(st, mob, id, slot)
    if not id or id == 0 or not st.owned[id] then return false end
    local ok, info = pcall(GetSquadItemInfo, id)
    if not ok or type(info) ~= 'table' or info.valid == false then return false end
    return has_bit(info.slot, slot) and (tonumber(info.level) or 0) <= mob:getMainLvl() and has_bit(info.jobs, mob:getMainJob() - 1)
end

local function score(id, weights)
    local list, sum = id and mods_of(id), 0
    if not list then return 0 end
    for i = 1, #list, 2 do sum = sum + (weights[list[i]] or 0) * list[i + 1] end
    return sum
end

-- the stat modifiers of one weapon skill, from the server's own script (str_wsc = 0.3, critVaries, a magical one)
S.WS_DIR = 'scripts/actions/weaponskills/'
S.ws_cache = {}
function S.parse_ws(text)
    local w = { WSACC = 3, ACC = 1, ATT = 1 }
    local found = false
    for stat, v in tostring(text or ''):gmatch('params%.(%a%a%a)_wsc%s*=%s*([%d%.]+)') do
        local k = stat:upper()
        if (tonumber(v) or 0) > 0 then w[k] = math.max(w[k] or 0, tonumber(v) * 12) found = true end
    end
    if tostring(text):find('critVaries', 1, true) then w.CRITHITRATE = 2 end
    if tostring(text):find('doMagicWeaponskill', 1, true) then w.MATT, w.MACC, w.ATT, w.ACC = 6, 3, nil, nil end
    return found and w or nil
end

local function ws_weights(name)
    if not name then return nil end
    if S.ws_cache[name] == nil then
        local f = io.open(S.WS_DIR .. name .. '.lua', 'rb')
        S.ws_cache[name] = (f and S.parse_ws(f:read('*a'))) or false
        if f then f:close() end
    end
    return S.ws_cache[name] or nil
end

local ACC_W = { ACC = 10, RACC = 3, ATT = 2, DEX = 2, STR = 1, DEF = 0.5, HP = 0.05 }

-- 3 or more levels above her: accuracy matters
local function tough(mob)
    local ok, t = pcall(function() return mob:getTarget():getMainLvl() >= mob:getMainLvl() + 3 end)
    return ok and t == true
end

local function weights_for(kind, family, spell, acc)
    local out = {}
    local base = S.W[kind] or {}
    if kind == 'ws' then base = ws_weights(spell) or S.W.ws end
    if kind == 'engaged' then base = acc and ACC_W or {} end
    for name, w in pairs(base) do
        local id = xi.mod[name]
        if id then out[id] = w end
    end
    if acc and kind == 'ws' and xi.mod.ACC then out[xi.mod.ACC] = 6 end
    if kind == 'song' and family and S.SONG_MOD[family] and xi.mod[S.SONG_MOD[family]] then out[xi.mod[S.SONG_MOD[family]]] = 60 end
    return out
end

-- the set for one action: base (what she was called in), the automatic pick, then your named sets in order
function S.build(st, mob, state, kind, spell)
    local set, used, layers = {}, {}, {}
    for _, slot in ipairs(S.SLOTS) do set[slot] = st.base[slot] end
    local family = spell and S.family(spell) or nil
    local acc = (state == 'ws' or state == 'engaged') and tough(mob)
    local weights = weights_for(state == 'midcast' and kind or state, family, spell, acc)
    for _, slot in ipairs(S.SLOTS) do
        -- the ranged slot is picked only for a song (the instrument); ammo only from your own sets
        local weapon = slot == 0 and may_swap(mob, slot) and (state == 'precast' or state == 'midcast')
        if weapon or slot >= 4 or (slot == 2 and state == 'midcast' and kind == 'song') then
            local best, top = set[slot], score(set[slot], weights)
            for id in pairs(st.owned) do
                if not used[id] and allowed(st, mob, id, slot) and score(id, weights) > top then best, top = id, score(id, weights) end
            end
            if best ~= set[slot] then layers.auto = true end
            set[slot] = best
            if best then used[best] = true end
        end
    end
    local names
    if state == 'precast' then names = { 'precast', 'fastcast' }
    elseif state == 'ws' then names = acc and { 'ws', spell, 'acc', 'wsacc' } or { 'ws', spell }
    elseif state == 'engaged' then names = acc and { 'engaged', 'acc', 'engagedacc' } or { 'engaged' }
    else names = { 'midcast', kind, family, spell } end
    local sets = read_sets(st.name, st.job)
    names = S.ordered(names, state, sets, S.parse_orders(S.text(), st.name, st.job))      -- (12/10) her gear orders and the party's
    local order = { 'auto' }
    if not layers.auto then order = {} end
    for _, n in ipairs(names) do
        local box = n and sets[norm(n)]
        if box then
            local any = false
            for _, slot in ipairs(S.SLOTS) do
                if box[slot] and may_swap(mob, slot) and allowed(st, mob, box[slot], slot) then set[slot] = box[slot] any = true end
            end
            if any then order[#order + 1] = n end
        end
    end
    return set, table.concat(order, ' + ')
end

-- (12/10) the pieces she was called in that give her no stats: under level sync an armour piece above her level, and an item the server does not
-- know. The same rule as the [gown-status] gear count (gown_host.mateGearCount). Taking one of them off must not take away stats she never had.
function S.inert(mob, base)
    local out, lvl, own = {}, nil, 0
    pcall(function() lvl, own = mob:getMainLvl(), mob:getLocalVar('SQUAD_OWN') end)
    local synced = lvl ~= nil and (tonumber(own) or 0) > 0 and lvl < own
    for slot, id in pairs(base or {}) do
        local ok, info = pcall(GetSquadItemInfo, id)
        if ok and type(info) == 'table' and (info.valid == false or (synced and slot > 3 and (tonumber(info.level) or 0) > lvl)) then out[slot] = true end
    end
    return out
end

-- the modifiers a piece in a slot gives her (none for a piece she was called in that gives no stats)
local function stats_of(st, slot, id)
    if id == nil or (st.inert and st.inert[slot] and id == st.base[slot]) then return nil end
    return mods_of(id)
end

-- stats only: take the old piece's modifiers off and put the new one's on
function S.apply(st, mob, set)
    local changed = 0
    for _, slot in ipairs(S.SLOTS) do
        local old, want = st.now[slot], set[slot]
        if old ~= want then
            for sign, id in pairs({ [-1] = old, [1] = want }) do
                local list = stats_of(st, slot, id)
                if list then
                    for i = 1, #list, 2 do
                        if sign > 0 then mob:addMod(list[i], list[i + 1]) else mob:delMod(list[i], list[i + 1]) end
                    end
                end
            end
            st.now[slot] = want
            changed = changed + 1
        end
    end
    if changed > 0 then pcall(function() mob:updateHealth() end) end
    return changed
end

local function enabled() return rawget(_G, 'GOWN_SWAP') ~= false end

S.MIDCAST_MS = 1                                                     -- her next tick
S.WS_ACTION = (rawget(_G, 'xi') and xi.action and xi.action.WEAPONSKILL_FINISH) or 3   -- getCurrentAction() of a weapon skill

-- (12/10) a Wear from her Gear tab while she is out (gown_matesheet apply) changes the stats of an armour slot at once: it takes `old`'s modifiers
-- away and gives `new`'s. That becomes what she goes back to. When a swap has another piece on in that slot (a cast, the Engaged set of a
-- fight), the stats she has are the swap piece's, so that take-away and give are undone here and the swap piece stays until the action ends.
function S.rebase(mob, slot, old, new)
    local st = mob and S.state[mob:getID()]
    if not st or slot == nil then return false end
    new = (new ~= nil and new ~= 0) and new or nil
    if st.now[slot] ~= st.base[slot] then
        for sign, id in pairs({ [1] = old, [-1] = new }) do
            local list = id and id ~= 0 and mods_of(id)
            if list then
                for i = 1, #list, 2 do
                    if sign > 0 then mob:addMod(list[i], list[i + 1]) else mob:delMod(list[i], list[i + 1]) end
                end
            end
        end
    else
        st.now[slot] = new
    end
    st.base[slot] = new
    if st.inert then st.inert[slot] = nil end
    return true
end
rawset(_G, 'MATE_GEAR_REBASE', S.rebase)      -- the hook gown_matesheet.lua calls after a live Wear (it may not name this file)

-- Squads' saved record is the truth: what she wears and what was given, read again before a swap (kept 5 s)
function S.refresh(st, mob)
    if not st.player or os.time() - (st.read or 0) < 5 then return end
    for _, slot in ipairs(S.SLOTS) do if st.now[slot] ~= st.base[slot] then return end end   -- never while a swap is on
    local ok = pcall(function()
        local owned = {}
        for id in pairs(GetSquadUnlocks(st.player:getID()) or {}) do owned[id] = true end
        for _, mate in ipairs(GetSquad(st.player:getID()) or {}) do
            if mate.id == st.mateId then
                local job = mob:getMainJob()
                local worn = (mate.equip and (mate.equip[job] or mate.equip[mate.mjob])) or {}
                local base, now = {}, {}
                for _, slot in ipairs(S.SLOTS) do
                    -- (12/10) weapons, ranged and ammo stay what she was called in: a Wear of a weapon changes the record at once but her stats
                    -- only at the next call (gown_matesheet apply), so taking the record's weapon off would take away stats she does not have
                    local id = slot <= 3 and st.base[slot] or worn[slot]
                    if id and id ~= 0 then base[slot], now[slot] = id, id end
                end
                st.base, st.now, st.owned, st.inert = base, now, owned, S.inert(mob, base)
            end
        end
    end)
    if ok then st.read = os.time() end
end

-- between actions: what she was called in, or (fighting) your Engaged set and the accuracy pick
local function home(st, mob)
    local engaged = false
    pcall(function() engaged = mob:isEngaged() end)
    S.apply(st, mob, engaged and (S.build(st, mob, 'engaged', 'engaged', nil)) or st.base)
end

-- (12/10) a new gear order (`!gown gear`): read the file again and, when she is standing or fighting, put on at once what it changes (S.apply
-- swaps only the slots that differ). In a cast or a weapon skill nothing moves: that action's end (her next event) picks the order up.
-- Returns 'applied', 'busy' or 'off'.
function S.reorder(mob)
    local st = mob and S.state[mob:getID()]
    if not st or rawget(_G, 'GOWN_SWAP') == false then return 'off' end
    S.cache = nil
    if st.casting or st.ws then return 'busy' end
    S.refresh(st, mob)
    home(st, mob)
    return 'applied'
end

local function act(mob, state, kind, spell)
    local st = S.state[mob:getID()]
    if not st or not enabled() then return end
    S.refresh(st, mob)
    local set, layers = S.build(st, mob, state, kind, spell)
    local n = S.apply(st, mob, set)
    if n > 0 and state ~= 'precast' then
        print(string.format('[gown-swap] %s %s %s: %d slot(s) [%s]', st.name, state, tostring(spell or kind), n, layers))
    end
end
S.act = act

local function later(mob, ms, fn)
    local st = S.state[mob:getID()]
    if not st then return end
    local token = st.token
    mob:timer(ms, function(e)
        local now = S.state[e:getID()]
        if now == st and st.token == token and e:isAlive() then pcall(fn, e) end
    end)
end

local function bump(mob)
    local st = S.state[mob:getID()]
    if st then st.token = st.token + 1 end
end

local function spell_of(...)
    for _, a in ipairs({ ... }) do
        if type(a) == 'userdata' or type(a) == 'table' then
            local ok, skill = pcall(function() return a:getSkillType() end)
            if ok and type(skill) == 'number' then
                local okN, name = pcall(function() return a:getName() end)
                local okT, ms = pcall(function() return a:getCastTime() end)
                return skill, okN and name or nil, okT and ms or 1500
            end
        end
    end
    return nil
end

function S.attach(mob, player, mate)
    if not mob or not player or not mate then return false end
    local owned = {}
    pcall(function() for id in pairs(GetSquadUnlocks(player:getID()) or {}) do owned[id] = true end end)
    local job = mob:getMainJob()
    local worn = (mate.equip and (mate.equip[job] or mate.equip[mate.mjob])) or {}
    local base = {}
    for _, slot in ipairs(S.SLOTS) do
        local id = worn[slot]
        if id and id ~= 0 then base[slot] = id end
    end
    local code = ({ 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' })[job]
    local now = {}
    for k, v in pairs(base) do now[k] = v end
    S.state[mob:getID()] = { name = mate.name, job = code or '?', owned = owned, base = base, now = now, token = 0, player = player, mateId = mate.id, read = os.time(),
        inert = S.inert(mob, base) }

    mob:addListener('MAGIC_START', 'GOWN_SWAP_MS', function(entity, ...)
        local a = { ... }
        pcall(function()
            local skill, name = spell_of(unpack(a))
            local kind = skill and S.KIND[skill]
            if not kind then return end
            local stC = S.state[entity:getID()]
            if stC then stC.casting = true end
            bump(entity)
            act(entity, 'precast', kind, name)
            -- (12/10) the server has fixed the cast time before MAGIC_START (magic_state.cpp: CalculateSpellCastTime, then the event), so a
            -- fast cast can finish before 70% of the spell's base time: the midcast set goes on at her next tick (timers run before her state)
            later(entity, S.MIDCAST_MS, function(e) act(e, 'midcast', kind, name) end)
        end)
    end)
    local function done(entity)
        pcall(function()
            local st = S.state[entity:getID()]
            if st then st.ws, st.casting = nil, nil end
            bump(entity)
            later(entity, 350, function(e) local st2 = S.state[e:getID()] if st2 then home(st2, e) end end)
        end)
    end
    local function ws_on(entity, skillId)
        local st = S.state[entity:getID()]
        if not st or st.ws then return end
        st.ws = true
        local name
        local ok, data = pcall(require, 'modules/custom/lua/gown_ws_data')
        if ok and type(data) == 'table' and data.skills and data.skills[skillId] then name = data.skills[skillId].name end
        bump(entity)
        act(entity, 'ws', 'ws', name)
    end
    mob:addListener('MAGIC_USE', 'GOWN_SWAP_MU', done)
    mob:addListener('MAGIC_STATE_EXIT', 'GOWN_SWAP_MX', done)
    -- a mob skill (CMobSkillState) says WEAPONSKILL_STATE_ENTER before the hit
    mob:addListener('WEAPONSKILL_STATE_ENTER', 'GOWN_SWAP_WE', function(entity, skillId) pcall(ws_on, entity, skillId) end)
    -- (12/10) a mate's weapon skill is the player kind (CWeaponSkillState), which says no ENTER: the hit is computed at the state's first
    -- update. The trust controller says COMBAT_TICK after its decision and before that update, with her action already the weapon skill.
    -- One action read per combat tick; the set goes on once per weapon skill (the one the Gambits narrowing picked, else the plain WS set).
    mob:addListener('COMBAT_TICK', 'GOWN_SWAP_CT', function(entity)
        pcall(function()
            local st = S.state[entity:getID()]
            if not st then return end
            local current = entity:getCurrentAction()
            if current == S.WS_ACTION then
                if not st.ws then
                    local okH, H = pcall(require, 'modules/custom/lua/gown_common')
                    local narrowed = okH and type(H) == 'table' and H.WSNARROW and H.WSNARROW[entity:getID()] or nil
                    ws_on(entity, narrowed)
                end
            elseif st.ws then
                done(entity)      -- the weapon skill state ended without its EXIT (she fell, or it was cut short)
            end
        end)
    end)
    mob:addListener('WEAPONSKILL_STATE_EXIT', 'GOWN_SWAP_WX', done)
    mob:addListener('ENGAGE', 'GOWN_SWAP_EN', done)
    mob:addListener('DISENGAGE', 'GOWN_SWAP_DI', done)
    return true
end

return S
