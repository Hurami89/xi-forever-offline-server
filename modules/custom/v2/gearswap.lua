-----------------------------------
-- Gear swaps for squads, stage 3 (2026-12-14): what a squad mate's body wears right now.
--
-- Three layers; the one on top counts, and a slot a layer does not name shows the layer under it:
--   3. the rule's set     the gear set named on the rule whose action runs now (a Cure, a weapon skill ...)
--   2. the mode's set     the gear set its Rule Set names for Fighting, Idle or Resting
--   1. its outfit         what the Gear view's Equipment shows (squad_recruit_kit.lua K.wearing)
-- (2026-12-29, Discord Hasuko: gear for level-capped battlefields) A set its player put on by hand ("!squad gearset all
-- wear <name>", S.wear) takes the place of layers 2 and 3 until it is taken off: no rule and no mode changes its gear.
-- The sets are the player's named ones for the body's main job (modules/custom/lua/squad_gearsets.lua).
--
-- Who does what:
--   * squad_recruit_kit.lua stays the one that dresses the body out of a fight and hands out the pieces: it asks
--     S.layer for the outfit with the mode's set laid over it, and S.setsFor for the sets whose pieces the body must
--     carry. While a rule's set is on it leaves the body alone (S.acting).
--   * the gambit engine says which rule runs: each rule that names a set gets a number (S.rule -> SetGambitGearSet);
--     right before a body's spell, ability, ranged attack or weapon skill the map server calls S.before with that
--     number, and S.after at once when the action was refused (gambit_char_controller.cpp).
--   * S.tick (every think of a bot) takes a rule's set off once the action is over. It does not wait for a signal
--     that may never come (an interrupted cast): it asks the map server whether the body is still in an action
--     (SquadActionBusy). It also puts the mode's set on when the mode changes: a fight begins or ends, it sits down.
--
-- Rules of the swap itself:
--   * Main, Sub and the ranged slot go first, in that order (a two-handed Main takes the Sub off, as the game does).
--   * A weapon skill's set never changes a weapon: the TP would be gone before the weapon skill starts.
--   * "Lock weapons" on a mate (SQUAD_GSLOCK_<card id> = 1): no set ever changes its Main, Sub or ranged slot.
--   * (2026-12-31) A set with "Use the matching elemental staff" on: for a spell the staff of the spell's element that
--     the body carries goes into Main over the set (the better one first), see "the elemental staff" below.
--   * A piece it cannot wear now (job, level) or does not carry is left out: that slot shows the layer under it. A
--     piece it does not carry at all is named to its player once per stay.
--   * Never ammunition (a set cannot hold it), never the player's own character, never an invited bot, never a Classic
--     mate: only a squad mate's body.
--
-- On a map server without SetGambitGearSet (an older xi_map) no rule gets a number and S.before is never called: the
-- mode's sets still work, a rule's set does nothing.
-----------------------------------
require('modules/custom/v2/member')

xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.gearswap = xi.v2.gearswap or {}
local S = xi.v2.gearswap

S.ORDER = { 0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
S.WEAPON = { [0] = true, [1] = true, [2] = true }
S.HOLD_SECONDS = 45   -- a rule's set comes off after this at the latest, whatever the map server says
S.SETTLE_SECONDS = 1  -- an action is not looked at before this (it has only just been asked for)
S.LOCK_VAR = 'SQUAD_GSLOCK_'
S.WEAR_VAR = 'SQUAD_GSWEAR_' -- .. card id: the set put on by hand, job * 100 + the set's number (0: none)
S.MODES = { 'fight', 'idle', 'rest' }

local st = {}   -- [bot id] = { job, acts = { [n] = { name, start } }, index, modes, act, mode, held }
local told = {} -- [bot id .. ':' .. item id] = true

local function sets()
    local ok, G = pcall(require, 'modules/custom/lua/squad_gearsets')
    return (ok and type(G) == 'table') and G or nil
end

local function state(bot)
    local id, job = bot:getID(), bot:getMainJob()
    local s = st[id]
    if s == nil or s.job ~= job then
        s = { job = job, acts = {}, index = {}, modes = {}, held = {} }
        st[id] = s
    end

    return s
end

-- a squad mate's body: its owner (online), its card id; nil for anyone else
local function card(bot)
    if type(BotIsBot) ~= 'function' or not BotIsBot(bot:getID()) then
        return nil
    end

    local mateId, ownerId = xi.v2.member.cardOf(bot)
    if not mateId or not ownerId or type(GetPlayerByID) ~= 'function' then
        return nil
    end

    local owner = GetPlayerByID(ownerId)
    if owner == nil then
        return nil
    end

    return owner, mateId, ownerId
end

local function mateRow(ownerId, mateId)
    local R = rawget(xi, 'recruits')
    if type(R) ~= 'table' or type(R.mateRow) ~= 'function' then
        return nil
    end

    local ok, mate = pcall(R.mateRow, ownerId, mateId)
    return (ok and type(mate) == 'table') and mate or nil
end

local function key(name)
    return string.lower(tostring(name or ''))
end

-- squad.lua builds a character's rules through a stand-in table (gambits_member.lua M.proxy: it has `tuning`), not the
-- character itself: the character behind it, which is what the map server's functions take
local function real(bot)
    if type(bot) == 'table' and rawget(bot, 'tuning') ~= nil and type(GetPlayerByID) == 'function' then
        local ok, id = pcall(bot.getID, bot)
        return (ok and type(id) == 'number' and id ~= 0) and GetPlayerByID(id) or nil
    end

    return bot
end

-- the name of the set its player put on by hand, for this job; nil for none (or a set that is gone)
function S.wornSet(owner, mateId, job)
    local code = tonumber(owner:getCharVar(S.WEAR_VAR .. mateId)) or 0
    local G = sets()
    if code <= 0 or math.floor(code / 100) ~= job or G == nil or type(G.list) ~= 'function' then
        return nil
    end

    for _, set in ipairs(G.list(owner, job) or {}) do
        if set.no == code % 100 then
            return set.name
        end
    end

    return nil
end

local function wornBy(bot)
    local owner, mateId = card(bot)
    return owner ~= nil and S.wornSet(owner, mateId, bot:getMainJob()) or nil
end
S.wornBy = wornBy

-----------------------------------
-- what the rules say
-----------------------------------

-- squad.lua applyRules: this rule of the body names a gear set. Its number goes to the engine with the rule.
-- (2026-12-15) start: the set for the start of the cast or the shot only (rule.gss), laid over name until the action has
-- begun (S.started). Either may be nil, not both.
function S.rule(bot, gambitId, name, start)
    bot = real(bot)
    name = (type(name) == 'string' and name ~= '') and name or nil
    start = (type(start) == 'string' and start ~= '') and start or nil
    if bot == nil or (name == nil and start == nil) or gambitId == nil or gambitId == '' or card(bot) == nil then
        return false
    end

    local set = rawget(_G, 'SetGambitGearSet')
    if type(set) ~= 'function' then
        return false
    end

    local s = state(bot)
    local k = key(name) .. '|' .. key(start) -- (a set's name never holds a "|")
    local n = s.index[k]
    if n == nil then
        n = #s.acts + 1
        s.acts[n], s.index[k] = { name = name, start = start }, n
    end

    local ok, done = pcall(set, bot, gambitId, n)
    return ok and done == true
end

-- squad.lua, when the body's rules are put in: the Rule Set's sets for Fighting, Idle and Resting ({ fight, idle, rest }
-- by name), nil when it has none (a Stock set). The rules' own names are forgotten: S.rule gives them again.
function S.rules(bot, gear)
    bot = real(bot)
    if bot == nil or card(bot) == nil then
        return
    end

    -- a set put on by hand is for the job it was put on for: another job, and it is forgotten
    local owner, mateId = card(bot)
    local code = tonumber(owner:getCharVar(S.WEAR_VAR .. mateId)) or 0
    if code > 0 and math.floor(code / 100) ~= bot:getMainJob() then
        owner:setCharVar(S.WEAR_VAR .. mateId, 0)
    end

    local s = state(bot)
    s.acts, s.index, s.modes = {}, {}, {}
    -- (2026-12-31, review of the Blood Pact gear set) a Blood Pact that waits for its avatar keeps the NUMBER of its rule's
    -- set (bots_pets.lua BOT_PACT_WAIT_GS), and the numbers start again here: that wait ends, so a set of the rules of before
    -- is never worn for it. Its rule asks again at its next turn, with its new number.
    pcall(function()
        bot:setLocalVar('BOT_PACT_WAIT', 0)
        bot:setLocalVar('BOT_PACT_WAIT_GS', 0)
    end)
    -- (2026-12-15) the start of a cast and of a shot, told by the map server right after it has worked out the cast time
    -- and the aim time (magic_state.cpp, range_state.cpp): the start set comes off there (S.started)
    pcall(function()
        bot:removeListener('SQUAD_GS_MAGIC')
        bot:removeListener('SQUAD_GS_RANGE')
        bot:addListener('MAGIC_START', 'SQUAD_GS_MAGIC', function(caster)
            S.started(caster)
        end)
        bot:addListener('RANGE_START', 'SQUAD_GS_RANGE', function(shooter)
            S.started(shooter)
        end)
    end)
    for _, mode in ipairs(S.MODES) do
        local name = type(gear) == 'table' and gear[mode] or nil
        if type(name) == 'string' and name ~= '' then
            s.modes[mode] = name
        end
    end

    s.mode = nil -- (looked at again at its next think)
end

-- (2026-12-15, the owner: "I never see it change to the Vermillion Cloak") a change made while the mate is out reaches it
-- at its next think, not at its next call: the Gambits editor saves a Rule Set's Fighting / Idle / Resting sets at once
-- (gambits_squad.lua gmodeset), and the Gear sets tab saves, renames and deletes sets (squad_gearset_ui.lua).
--   gear:  the Rule Set's new sets by mode (nil: the modes are left as they are, only looked at again)
--   runs:  function(mateId, jobId) -> true when that body runs the Rule Set that changed (nil: every body of the owner)
--   names: { old = , new = } a set of that job was renamed
-- -> the number of bodies told
function S.changed(owner, gear, runs, names)
    local told = 0
    if owner == nil or type(GetPlayerByID) ~= 'function' then
        return told
    end

    for id, s in pairs(st) do
        local bot = GetPlayerByID(id)
        local o, mateId
        if bot ~= nil then
            o, mateId = card(bot)
        end

        if o ~= nil and o:getID() == owner:getID() and s.job == bot:getMainJob() then
            local mine = true
            if runs ~= nil then
                local ok, yes = pcall(runs, mateId, s.job)
                mine = ok and yes == true
            end

            if mine then
                if type(gear) == 'table' then
                    s.modes = {}
                    for _, mode in ipairs(S.MODES) do
                        local name = gear[mode]
                        if type(name) == 'string' and name ~= '' then
                            s.modes[mode] = name
                        end
                    end
                end

                if type(names) == 'table' and names.old and names.new then
                    for _, mode in ipairs(S.MODES) do
                        if s.modes[mode] and key(s.modes[mode]) == key(names.old) then
                            s.modes[mode] = names.new
                        end
                    end

                    s.index = {}
                    for n, a in ipairs(s.acts) do
                        if a.name and key(a.name) == key(names.old) then
                            a.name = names.new
                        end

                        if a.start and key(a.start) == key(names.old) then
                            a.start = names.new
                        end

                        s.index[key(a.name) .. '|' .. key(a.start)] = n
                    end
                end

                s.fresh = true
                told = told + 1
            end
        end
    end

    return told
end

-- the names of every set its rules and modes use (the kit hands their pieces out): { modes = { name ... }, rules = { name ... } }
function S.setsFor(bot)
    local s = st[bot:getID()]
    local out = { modes = {}, rules = {} }
    local seen = {}
    local worn = wornBy(bot)
    if worn ~= nil then
        seen[key(worn)] = true
        out.modes[1] = worn
    end

    if s == nil or s.job ~= bot:getMainJob() then
        return out
    end

    for _, mode in ipairs(S.MODES) do
        local name = s.modes[mode]
        if name and not seen[key(name)] then
            seen[key(name)] = true
            out.modes[#out.modes + 1] = name
        end
    end

    local listed = {}
    for _, a in ipairs(s.acts) do
        for _, name in ipairs({ a.name or false, a.start or false }) do
            if name and not listed[key(name)] then
                listed[key(name)] = true
                out.rules[#out.rules + 1] = name
            end
        end
    end

    if s.extra ~= nil then -- (a set tried on from the Gear sets tab)
        out.rules[#out.rules + 1] = s.extra
    end

    return out
end

-----------------------------------
-- the layers
-----------------------------------

-- its mode now: 'rest', 'fight' or 'idle'. A mate that stands back while its party fights is fighting too.
function S.modeOf(bot)
    local okH, resting = pcall(function()
        return bot:hasStatusEffect(xi.effect.HEALING)
    end)
    if okH and resting then
        return 'rest'
    end

    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged then
        return 'fight'
    end

    local okP, party = pcall(bot.getParty, bot)
    for _, member in pairs((okP and type(party) == 'table') and party or {}) do
        local okM, fights = pcall(member.isEngaged, member)
        if okM and fights then
            return 'fight'
        end
    end

    return 'idle'
end

-- the pieces of one named set that count for this body now: { [slot] = item id }. noWeapons: Main, Sub and the
-- ranged slot are left out (a weapon skill's set; a mate with Lock weapons)
local function piecesOf(owner, job, name, noWeapons)
    local G = sets()
    local set = (G and name) and G.find(owner, job, name) or nil
    local out = {}
    for slot, id in pairs(set and set.items or {}) do
        if not (noWeapons and S.WEAPON[slot]) then
            out[slot] = id
        end
    end

    return out
end

local function locked(owner, mateId)
    return owner:getCharVar(S.LOCK_VAR .. mateId) == 1
end

local function itemInfo(id)
    local get = rawget(_G, 'GetSquadItemInfo')
    if type(get) ~= 'function' or id == nil then
        return nil
    end

    local ok, info = pcall(get, id)
    return (ok and type(info) == 'table' and info.valid) and info or nil
end

-- May this body wear the piece now: its job, its race, its level? (2026-12-16, Discord blitz: a level 75 White Mage synced
-- to 30 never wore its Cure set.) With the launcher's "Gear scaling under level sync" on (map.DISABLE_GEAR_SCALING false) the
-- game goes by the body's OWN level and scales the piece down (charutils.cpp EquipArmor); canEquipItem's level check only
-- knows the level it plays at, so the own level is compared here. With it off (the default) the level it plays at counts.
local function mayWear(bot, id)
    local map = xi.settings and xi.settings.map
    local scaled = type(map) == 'table' and map.DISABLE_GEAR_SCALING == false
    local ok, may = pcall(bot.canEquipItem, bot, id, not scaled)
    if not ok or not may then
        return false
    end

    if scaled then
        local info = itemInfo(id)
        local okL, own = pcall(function()
            return bot:getJobLevel(bot:getMainJob())
        end)
        if info ~= nil and okL and (tonumber(info.level) or 0) > (tonumber(own) or 0) then
            return false
        end
    end

    return true
end

-- Only the pieces of a set the body may wear now. The others are left out BEFORE the set is laid over the layer under it:
-- a cloak above its level would otherwise empty the head slot, and a staff above it the shield's, for nothing.
local function wearable(bot, pieces)
    local out = {}
    for slot, id in pairs(pieces) do
        if mayWear(bot, id) then
            out[slot] = id
        end
    end

    return out
end

local function covers(info, slot)
    local takes = info and tonumber(info.rslot) or 0
    return math.floor(takes / 2 ^ slot) % 2 == 1
end

-- A layer's pieces laid over what is under them, by the game's own rules for an outfit (2026-12-15, the owner: a
-- Vermillion Cloak in a set over an outfit with a hat). Without this the two layers contradict each other: the kit puts
-- the hat on, the game takes the cloak off for it, the kit puts the cloak on, the game takes the hat off ... at every look.
--   * a piece that takes other slots away (a cloak the head) empties those slots of the layer under it;
--   * a piece that goes into a slot another piece under it covers takes that covering piece away;
--   * a Main that does not go with the Sub under it (a two-handed staff over a shield) empties the Sub, and a Sub that
--     does not go with the Main under it is left out.
-- A set whose own pieces contradict each other is not made: the Gear sets tab resolves that when it is saved.
local function overlay(out, pieces)
    if next(pieces) == nil then
        return out
    end

    local sub = rawget(_G, 'squadSubConflict')
    if pieces[1] ~= nil and pieces[0] == nil and out[0] ~= nil and type(sub) == 'function' then
        local ok, why = pcall(sub, itemInfo(out[0]), itemInfo(pieces[1]), nil)
        if ok and why then
            local kept = {}
            for slot, id in pairs(pieces) do
                if slot ~= 1 then
                    kept[slot] = id
                end
            end

            pieces = kept
        end
    end

    for slot, id in pairs(pieces) do
        local info = itemInfo(id)
        for under, underId in pairs(out) do
            if under ~= slot and pieces[under] == nil then
                if covers(info, under) or covers(itemInfo(underId), slot) then
                    out[under] = nil
                end
            end
        end
    end

    if pieces[0] ~= nil and pieces[1] == nil and out[1] ~= nil and type(sub) == 'function' then
        local ok, why = pcall(sub, itemInfo(pieces[0]), itemInfo(out[1]), nil)
        if ok and why then
            out[1] = nil
        end
    end

    for slot, id in pairs(pieces) do
        out[slot] = id
    end

    return out
end
S.overlay = overlay

-- the outfit with the body's mode set laid over it (squad_recruit_kit.lua K.dress asks; also S.put). want: layer 1.
function S.layer(bot, owner, mateId, want)
    local out = {}
    for slot, id in pairs(want or {}) do
        out[slot] = id
    end

    if owner == nil then
        return out
    end

    local job = bot:getMainJob()
    local worn = S.wornSet(owner, mateId, job)
    if worn ~= nil then
        return overlay(out, wearable(bot, piecesOf(owner, job, worn, locked(owner, mateId))))
    end

    local s = st[bot:getID()]
    if s == nil or s.job ~= job then
        return out
    end

    s.mode = s.mode or S.modeOf(bot)
    local lock = locked(owner, mateId)
    return overlay(out, wearable(bot, piecesOf(owner, s.job, s.modes[s.mode], lock)))
end

-- ... and with the set of the rule that runs now on top
local function withRule(bot, owner, mateId, layered)
    local s = st[bot:getID()]
    if s == nil or s.act == nil then
        return layered
    end

    local noWeapons = s.act.kind == 'ws' or locked(owner, mateId)
    layered = overlay(layered, wearable(bot, piecesOf(owner, s.job, s.act.name, noWeapons)))
    -- (2026-12-15) until the action has begun: its start set on top (Fast Cast for the cast time, Snapshot for the aim)
    if s.act.phase == 'start' and s.act.start ~= nil then
        layered = overlay(layered, wearable(bot, piecesOf(owner, s.job, s.act.start, noWeapons)))
    end

    -- (2026-12-31) the elemental staff of this spell (S.before chose it): a Main of its own on top, from the start of the
    -- cast until the set comes off, so the weapon changes once. The Sub it does not go with comes off (overlay)
    if s.act.staff ~= nil and not noWeapons then
        layered = overlay(layered, wearable(bot, { [0] = s.act.staff }))
    end

    return layered
end

-----------------------------------
-- putting it on
-----------------------------------

-- the container of a copy it carries that is not worn, or nil
local function carried(bot, itemId)
    local ok, items = pcall(bot.findItems, bot, itemId)
    for _, it in ipairs((ok and type(items) == 'table') and items or {}) do
        local okL, loc, worn = pcall(function()
            return it:getLocationID(), it:state()
        end)

        if okL and worn ~= (xi.itemState and xi.itemState.EQUIPPED) then
            return loc
        end
    end

    return nil
end

-----------------------------------
-- the elemental staff (2026-12-31, Discord squad-suggestions; the owner's mockup: one box per gear set)
--
-- A gear set with "Use the matching elemental staff" on (squad_gearsets.lua set.staff): when a rule with that set casts a
-- spell, the body wears the staff of the spell's element in Main, the better one first (Vulcan's before Fire Staff), if it
-- CARRIES one and may wear it now (level 51, its job). The staff is laid over the set as a Main of its own, so the game's
-- rule for a two-handed weapon takes the Sub off (a grip stays); the rest of the set is as it was. No such staff, or a
-- spell without an element: the set's own Main and Sub. Never with Lock weapons, never for anything but a spell (a weapon
-- skill's set changes no weapon at all). After the spell the set comes off as ever, and Main and Sub come back with it.
--
-- The staves are handed out by the kit out of a fight like a set's own pieces (squad_recruit_kit.lua K.swapNeed asks
-- S.staffNeed): of each element the best one the mate has. "Has" is what a set's piece needs too: in its bag at gear
-- level 3, given to the squad below that (or no unlock needed), or simply a staff the body holds already.
-----------------------------------

-- is "Use the matching elemental staff" on for this act (S.rule's { name, start })? The set the spell lands in says so; a
-- rule with only a start set: that one
local function staffSet(owner, job, a)
    local G = sets()
    local name = a and (a.name or a.start) or nil
    local set = (G and name) and G.find(owner, job, name) or nil
    return set ~= nil and set.staff == true
end

local function spellElement(spellId)
    local get = rawget(_G, 'GetSpell')
    if type(get) ~= 'function' or (tonumber(spellId) or 0) <= 0 then
        return 0
    end

    local ok, element = pcall(function()
        return get(spellId):getElement()
    end)

    return ok and tonumber(element) or 0
end

-- The staff this body wears for that spell, or nil: of the spell's element, the better one first, one it carries (worn or
-- in a bag of its own) and may wear now.
function S.staffPick(bot, spellId)
    local G = sets()
    for _, id in ipairs(G and G.stavesFor and G.stavesFor(spellElement(spellId)) or {}) do
        if (tonumber(bot:getItemCount(id)) or 0) > 0 and mayWear(bot, id) and (bot:getEquipID(0) == id or carried(bot, id) ~= nil) then
            return id
        end
    end

    return nil
end

-- does the mate have this staff to be handed out? As a set's piece (squad_gearset_ui.lua U.fit / U.pieceProblem)
local function staffHas(bot, owner, mateId, id)
    if (tonumber(bot:getItemCount(id)) or 0) > 0 then
        return true
    end

    local squad = rawget(xi, 'squad')
    local bags = type(squad) == 'table' and squad.bagGear or nil
    if type(bags) == 'table' and type(bags.on) == 'function' and bags.on(owner) then
        local ok, stock = pcall(bags.stock, owner, mateId)
        return ok and type(stock) == 'table' and (tonumber(stock[id]) or 0) >= 1
    end

    local needs = rawget(_G, 'squadGearNeedsUnlock')
    if type(needs) == 'function' and needs() == false then
        return true
    end

    local unlocks = rawget(_G, 'GetSquadUnlocks')
    local okU, given = pcall(function()
        return unlocks(owner:getID())
    end)
    if okU and type(given) == 'table' and given[id] then
        return true
    end

    local all = rawget(_G, 'squadAllGearAllows')
    local okA, allowed = pcall(function()
        return all(owner, id)
    end)

    return okA and allowed == true
end

-- The staves the kit hands this body: { [item id] = 1 }, of each element the best one the mate has and may wear. Empty
-- when no set its rules use has the box on, or with Lock weapons.
function S.staffNeed(bot, owner, mateId)
    local need = {}
    local s = st[bot:getID()]
    local G = sets()
    if s == nil or s.job ~= bot:getMainJob() or owner == nil or G == nil or type(G.STAVES) ~= 'table' or locked(owner, mateId) then
        return need
    end

    local on = false
    for _, a in ipairs(s.acts) do
        on = on or staffSet(owner, s.job, a)
    end

    if not on then
        return need
    end

    for _, pair in pairs(G.STAVES) do
        for _, id in ipairs(pair) do
            if mayWear(bot, id) and staffHas(bot, owner, mateId, id) then
                need[id] = 1
                break
            end
        end
    end

    return need
end

local function itemName(itemId)
    local ok, name = pcall(function()
        return GetReadOnlyItem(itemId):getName()
    end)

    return (ok and name) and string.gsub(tostring(name), '_', ' ') or tostring(itemId)
end

local function missing(bot, owner, itemId)
    local k = bot:getID() .. ':' .. itemId
    if told[k] or (tonumber(bot:getItemCount(itemId)) or 0) > 0 then
        return
    end

    told[k] = true
    pcall(owner.printToPlayer, owner, string.format('%s does not carry %s of a gear set: that slot keeps what it wears.', bot:getName(), itemName(itemId)),
        xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3 or 0)
end

-- is this slot taken away by a piece it wears now, or would the piece that is to go into it take a worn piece away?
local function coveredNow(bot, slot, id)
    local info = itemInfo(id)
    for _, other in ipairs(S.ORDER) do
        local worn = other ~= slot and bot:getEquipID(other) or 0
        if worn ~= 0 and (covers(itemInfo(worn), slot) or covers(info, other)) then
            return true
        end
    end

    return false
end

-- does this Sub go with the Main it wears now (a shield beside a two-handed weapon does not)?
local function subGoes(bot, subId)
    local sub = rawget(_G, 'squadSubConflict')
    local main = bot:getEquipID(0)
    if type(sub) ~= 'function' or main == 0 then
        return true
    end

    local ok, why = pcall(sub, itemInfo(main), itemInfo(subId), nil)
    return not (ok and why)
end

-- The body is dressed in base (its outfit) with the sets laid over it. base: layer 1 { [slot] = id }; target: all
-- layers. A slot only a set fills is remembered (held), so it is emptied again when no layer wants it. -> pieces changed
function S.put(bot, owner, base, target)
    local s = state(bot)
    local changed = 0
    -- Main and Sub are a pair. A set's Main that takes the Sub off as it goes on (a two-handed staff beside the outfit's
    -- shield: the game takes the shield off) keeps the Sub slot empty for as long as that Main is wanted: the shield of
    -- the layer under it is not put back beside it. It comes back with the Main it belongs to.
    if s.pair ~= nil and target[0] ~= s.pair.main then
        s.pair = nil
    end

    -- Restoring the saved pair can require the exact copy in the other hand.
    -- Use the kit's out-of-combat swap and rollback. Never start one for an action.
    local handled = false
    local kit = rawget(xi, 'recruits') and xi.recruits.kit
    if
        s.act == nil and target[0] and target[1] and
        target[0] == base[0] and target[1] == base[1] and
        kit and type(kit.restoreHands) == 'function'
    then
        local moved
        moved, handled = kit.restoreHands(bot, target)
        if moved then
            changed = changed + 2
            s.held[0], s.held[1], s.pair = nil, nil, nil
        end
    end

    -- (2026-12-31, review) what it wears in every slot before this pass: a piece that goes on can take ANOTHER slot's
    -- piece off (a cloak the cap, a hat a cloak); see the end of this function
    local before, heldWas, went = {}, {}, false
    for _, slot in ipairs(S.ORDER) do
        before[slot], heldWas[slot] = bot:getEquipID(slot), s.held[slot]
    end

    for _, slot in ipairs(S.ORDER) do
        local want, now = target[slot], bot:getEquipID(slot)
        if slot == 1 and s.pair ~= nil and want == s.pair.sub then
            want = nil
        end

        if handled and slot <= 1 then
            -- Both hands succeeded or the original pair was kept. No partial retry.
        elseif slot == 0 and want ~= nil and want ~= now then
            local subWas = bot:getEquipID(1)
            local may = mayWear(bot, want)
            local loc = may and carried(bot, want) or nil
            if loc ~= nil then
                pcall(bot.equipItem, bot, want, loc, slot)
            elseif may and want ~= base[0] then
                missing(bot, owner, want)
            end

            if bot:getEquipID(0) == want then
                changed = changed + 1
                -- (2026-12-31, found by the elemental staff's fight test: after the spell the mate stood with an empty Main) a
                -- body may wear a weapon its outfit does not name (its starting gear, an outfit never saved). A set's Main,
                -- or the staff, over that one: what it wore itself is remembered and put back when the set's piece comes off
                -- (below), instead of the slot being left empty. The same for a Sub the two-handed Main took off.
                s.under = s.under or {}
                if base[0] ~= nil then
                    s.under[0] = nil
                elseif s.held[0] == nil and now ~= 0 then
                    s.under[0] = now
                end

                if subWas ~= 0 and bot:getEquipID(1) == 0 and base[1] == nil and s.held[1] == nil then
                    s.under[1], s.under.by = subWas, want
                end

                s.held[0] = base[0] == nil and want or nil
                if subWas ~= 0 and bot:getEquipID(1) == 0 and target[1] == subWas then
                    s.pair = { main = want, sub = subWas }
                end
            elseif base[0] ~= nil and base[0] ~= bot:getEquipID(0) and want ~= base[0] then
                local back = carried(bot, base[0])
                if back ~= nil then
                    pcall(bot.equipItem, bot, base[0], back, 0)
                end
            end
        elseif want ~= nil and want ~= now then
            local may = mayWear(bot, want)
            local loc = may and carried(bot, want) or nil
            if loc ~= nil then
                pcall(bot.equipItem, bot, want, loc, slot)
            elseif may and want ~= base[slot] then -- (2026-12-19) a piece of the outfit itself is the kit's to hand out: no set's
                missing(bot, owner, want)
            end

            if bot:getEquipID(slot) == want then
                changed = changed + 1
                went = true
                -- (2026-12-31) its own piece under a set's piece, as its own Main above: in every slot (a mate without an
                -- outfit wears what the bots' own rule chose; a set's hat over its cap left the head bare after the spell)
                s.under = s.under or {}
                if base[slot] ~= nil then
                    s.under[slot] = nil
                    if slot == 1 then
                        s.under.by = nil
                    end
                elseif s.held[slot] == nil and now ~= 0 then
                    s.under[slot] = now
                    if slot == 1 then
                        s.under.by = nil
                    end
                end

                s.held[slot] = base[slot] == nil and want or nil
            elseif base[slot] ~= nil and base[slot] ~= bot:getEquipID(slot) and want ~= base[slot] then
                -- (the set's piece did not go on: the outfit's own piece belongs there)
                local back = carried(bot, base[slot])
                if back ~= nil then
                    pcall(bot.equipItem, bot, base[slot], back, slot)
                end
            end
        elseif want ~= nil and base[slot] == nil then
            s.held[slot] = want -- (2026-12-29) on already (the kit put it on when it was called): a set's piece all the same
        elseif want == nil and s.held[slot] ~= nil then
            -- EquipArmor removes covered outfit pieces on success. Only remove an
            -- expired set piece here, so a failed replacement keeps the outfit.
            if now == s.held[slot] and now ~= base[slot] then
                pcall(bot.unequipItem, bot, slot)
                changed = changed + 1
            end

            s.held[slot] = nil
            -- (2026-12-31) its own piece that was under the set's (see above) goes back
            local under = s.under and s.under[slot] or nil
            if under ~= nil then
                local loc = (bot:getEquipID(slot) == 0 and mayWear(bot, under)) and carried(bot, under) or nil
                if slot == 1 and loc ~= nil and not subGoes(bot, under) then
                    -- (review) a two-handed Main is still on: the Sub stays remembered and waits for that Main to go
                    s.under.by = bot:getEquipID(0)
                else
                    s.under[slot] = nil
                    if loc ~= nil then
                        pcall(bot.equipItem, bot, under, loc, slot)
                    end
                end
            end
        elseif slot == 1 and want == nil and now == 0 and s.under ~= nil and s.under[1] ~= nil and bot:getEquipID(0) ~= s.under.by then
            -- (2026-12-31) ... and its own Sub, once the Main that took it off is gone
            local under = s.under[1]
            local loc = mayWear(bot, under) and carried(bot, under) or nil
            if loc ~= nil and not subGoes(bot, under) then
                -- (review) another two-handed Main took the first one's place: the Sub waits for that one to go
                s.under.by = bot:getEquipID(0)
            else
                s.under[1], s.under.by = nil, nil
                if loc ~= nil then
                    pcall(bot.equipItem, bot, under, loc, 1)
                end
            end
        end
    end

    -- (2026-12-31, review: a set's Vermillion Cloak over a mate without an outfit left its head bare after the spell) the
    -- armour slots once more, for what happened in ANOTHER slot than the one a piece went into:
    --   * a slot that held the body's own piece before this pass and is empty now, though nothing here took it off (no
    --     layer names it, no set's piece was there): the piece that went on covers it. Remembered, as under a set's piece.
    --   * a remembered piece whose slot is empty, wanted by no layer, and no longer covered by anything it wears (nor
    --     covering anything itself): it goes back.
    s.under = s.under or {}
    for _, slot in ipairs(S.ORDER) do
        if slot > 2 and bot:getEquipID(slot) == 0 and target[slot] == nil and s.held[slot] == nil then
            local under = s.under[slot]
            if under == nil then
                if went and before[slot] ~= 0 and base[slot] == nil and heldWas[slot] == nil then
                    s.under[slot] = before[slot]
                end
            elseif not coveredNow(bot, slot, under) then
                s.under[slot] = nil
                local loc = mayWear(bot, under) and carried(bot, under) or nil
                if loc ~= nil then
                    pcall(bot.equipItem, bot, under, loc, slot)
                    changed = changed + 1
                end
            end
        end
    end

    return changed
end

-- every layer worked out and put on. -> pieces changed; nil when this is not a squad mate's body (or it is away)
function S.apply(bot)
    local owner, mateId, ownerId = card(bot)
    if owner == nil then
        return nil
    end

    local mate = mateRow(ownerId, mateId)
    local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
    if mate == nil or type(kit) ~= 'table' or type(kit.wearing) ~= 'function' then
        return nil
    end

    local base = kit.wearing(bot, mate, owner)
    local target = withRule(bot, owner, mateId, S.layer(bot, owner, mateId, base))
    return S.put(bot, owner, base, target)
end

-----------------------------------
-- the engine's calls and the think
-----------------------------------

-- gambit_char_controller.cpp, right before a body's action. kind: 'ma' spell, 'ja' ability, 'ra' ranged attack,
-- 'ws' weapon skill; n: the number S.rule gave the set of the rule that runs
-- (2026-12-30) kind 'pact': a Blood Pact, from bots_pets.lua Pets.usePact (S.PACT_KIND below)
-- (2026-12-31) the third argument is the spell's (ability's, weapon skill's) id: for a spell, the elemental staff
function S.before(bot, kind, id, n)
    local s = st[bot:getID()]
    local a = s and s.job == bot:getMainJob() and s.acts[tonumber(n) or 0] or nil
    if a == nil or wornBy(bot) ~= nil then
        return false
    end

    local start = (kind == 'ma' or kind == 'ra') and a.start or nil
    if a.name == nil and start == nil then
        return false -- (a start set on a rule whose action has no start of its own: nothing to wear)
    end

    -- (2026-12-31, review) a Blood Pact is not asked for by the engine but by bots_pets.lua, also while the body is in
    -- another action (a pact that waited for its avatar): the set of a cast, a weapon skill or "Try on" that is on is never
    -- replaced by a pact's. The pact waits (Pets.usePact) and asks again.
    if kind == S.PACT_KIND and s.act ~= nil and s.act.kind ~= S.PACT_KIND then
        return false
    end

    s.act = { name = a.name, start = start, kind = kind, at = os.time(), phase = start and 'start' or 'run' }
    -- (2026-12-31) "Use the matching elemental staff" on the rule's set: a spell only, never with Lock weapons
    if kind == 'ma' then
        local owner, mateId = card(bot)
        if owner ~= nil and not locked(owner, mateId) and staffSet(owner, s.job, a) then
            s.act.staff = S.staffPick(bot, id)
        end
    end

    S.apply(bot)
    return true
end

-- The map server has begun the cast or the shot: the cast time and the aim time are worked out, so the start set has done
-- its work. It comes off, and the rule's own set (or the mode's, or the outfit) is what the body wears when it lands.
-- Called from the MAGIC_START / RANGE_START listeners S.rules puts on the body; S.tick does the same a moment later should
-- a listener ever be missing. -> true when a start set came off
function S.started(bot)
    local s = st[bot:getID()]
    if s == nil or s.act == nil or s.act.phase ~= 'start' then
        return false
    end

    s.act.phase = 'run'
    S.apply(bot)
    return true
end

-- the action is over or was refused: the mode's set and the outfit again. true when a rule's set was on
-- (2026-12-31, review) only: the kind whose set may be taken off (bots_pets.lua gives 'pact' for a refused Blood Pact: the
-- set of another action that is on stays). The engine gives none: whatever is on comes off, as before.
function S.after(bot, only)
    local s = st[bot:getID()]
    if s == nil or s.act == nil or (only ~= nil and s.act.kind ~= only) then
        return false
    end

    s.act = nil
    s.mode = S.modeOf(bot) -- (the fight may have ended while it cast: Idle then, not Fighting)
    S.apply(bot)
    return true
end

-- "Try on" (the Squads menu's Gear sets tab): the body wears this set for some seconds, out of a fight. -> true | false, why
function S.try(bot, name, seconds)
    if card(bot) == nil then
        return false, 'only a squad mate that is out as a character can try a set on'
    end

    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged then
        return false, 'it is in a fight'
    end

    local s = state(bot)
    if s.act ~= nil then
        return false, 'it is in the middle of an action'
    end

    -- its pieces are handed out first (S.setsFor names the set from now on), then it goes on
    s.extra = name
    local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
    if type(kit) == 'table' and type(kit.now) == 'function' then
        pcall(kit.now, bot)
    end

    s.act = { name = name, kind = 'try', at = os.time(), till = os.time() + (tonumber(seconds) or 10) }
    S.apply(bot)
    return true
end

-- "!squad gearset <mate | all> wear <set | off>": the set stays on, in fights too and after the next call, until its player
-- takes it off, puts on another one or changes the mate's job. set: { no, name } of its job, nil: off. Never put on or
-- taken off while its party fights (a weapon change empties the TP). -> true | false, why
function S.wear(bot, set)
    local owner, mateId, ownerId = card(bot)
    if owner == nil then
        return false, 'only a squad mate that is out as a character can wear a set'
    end

    if S.modeOf(bot) == 'fight' then
        return false, 'not in a fight'
    end

    -- the pieces only the old set gave it come off with it, also those the kit put on (S.put knows its own only)
    local s = state(bot)
    local old = S.wornSet(owner, mateId, s.job)
    local mate = mateRow(ownerId, mateId)
    local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
    if old ~= nil and mate ~= nil and type(kit) == 'table' and type(kit.wearing) == 'function' then
        local base = kit.wearing(bot, mate, owner)
        for slot, id in pairs(piecesOf(owner, s.job, old)) do
            if base[slot] == nil and bot:getEquipID(slot) == id then
                s.held[slot] = id
            end
        end
    end

    owner:setCharVar(S.WEAR_VAR .. mateId, set and (s.job * 100 + set.no) or 0)
    s.fresh = true -- (S.tick hands out the pieces and dresses it; now, or once the action it is in is over)
    S.tick(bot)
    return true
end

-- true while a rule's set is on (the kit leaves the body alone)
function S.acting(bot)
    local s = st[bot:getID()]
    return s ~= nil and s.act ~= nil
end

-- (2026-12-31, review) the kind of the action whose set is on now ('ma', 'ja', 'ra', 'ws', 'try', 'pact'), or nil
function S.actKind(bot)
    local s = st[bot:getID()]
    return s ~= nil and s.act ~= nil and s.act.kind or nil
end

local function busy(bot)
    local f = rawget(_G, 'SquadActionBusy')
    if type(f) ~= 'function' then
        return nil
    end

    local ok, yes = pcall(f, bot)
    if not ok then
        return nil
    end

    return yes == true
end

-- (2026-12-30, Discord squad-suggestions: a gear set on a Blood Pact rule) kind 'pact': bots_pets.lua Pets.usePact calls
-- S.before right before the Summoner uses the Blood Pact (not the engine: the avatar may have had to be called first), and
-- S.after when the game refused it. The Summoner's own ability is over at once, but the avatar reads its Summoner's gear
-- (Blood Pact damage, Summoning skill, the avatar's stats from gear) when the pact lands a moment later: the set stays on
-- while the avatar is in the pact, at least PACT_SETTLE seconds (the avatar has not begun before that) and at most
-- PACT_HOLD (an avatar that never got to use it: sent away, asleep, its target gone).
S.PACT_KIND   = 'pact'
S.PACT_SETTLE = 2
S.PACT_HOLD   = 12
S.PET_FREE    = { [0] = true, [1] = true, [16] = true } -- (getCurrentAction: none, attacking, roaming; squad_summoner.lua S.READY_ACTIONS)

local function petBusy(bot)
    local ok, yes = pcall(function()
        local pet = bot:getPet()
        if pet == nil then
            return false
        end

        return not S.PET_FREE[pet:getCurrentAction()]
    end)

    return ok and yes == true
end

-- every think of a bot (bots.lua, through modules/custom/v2/wsset.lua WS.tick)
function S.tick(bot)
    local s = st[bot:getID()]
    if s == nil or s.job ~= bot:getMainJob() then
        return
    end

    if s.act ~= nil and s.act.kind == 'try' then
        -- (Try on: for its seconds, or until a fight begins)
        local okE, engaged = pcall(bot.isEngaged, bot)
        if os.time() >= s.act.till or (okE and engaged) then
            S.after(bot)
        end

        return
    end

    if s.act ~= nil and s.act.kind == S.PACT_KIND then
        -- (2026-12-30) a Blood Pact's set: until the avatar is done with the pact (see S.PACT_KIND above)
        local age = os.time() - s.act.at
        if age >= S.PACT_HOLD or (age >= S.PACT_SETTLE and busy(bot) ~= true and not petBusy(bot)) then
            S.after(bot)
        end

        return
    end

    if s.act ~= nil then
        local age = os.time() - s.act.at
        local stillBusy = busy(bot)
        if s.act.phase == 'start' and stillBusy == true then
            S.started(bot) -- (the listener did not say so)
        end

        -- (a map server that cannot say: after HOLD_SECONDS only)
        if age >= S.HOLD_SECONDS or (stillBusy == false and age >= S.SETTLE_SECONDS) then
            S.after(bot)
        end

        return
    end

    if s.fresh then
        -- its sets changed while it is out (S.changed): the kit hands out the pieces it now needs and dresses it, then
        -- every layer is put on. In a fight the kit waits, and so does this.
        local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
        local okN, done = true, true
        if type(kit) == 'table' and type(kit.now) == 'function' then
            okN, done = pcall(kit.now, bot)
        end

        if not okN or done ~= false then
            s.fresh = nil
            s.mode = S.modeOf(bot)
            S.apply(bot)
        end

        return
    end

    -- (a set put on by hand is looked at once in a new stay, so its pieces are known when it comes off)
    if next(s.modes) == nil and next(s.held) == nil and (s.mode ~= nil or wornBy(bot) == nil) then
        return
    end

    local mode = S.modeOf(bot)
    if mode ~= s.mode then
        s.mode = mode
        S.apply(bot)
    end
end

-- a new stay: nothing is remembered of the one before
function S.forget(botId)
    st[botId] = nil
    for k in pairs(told) do
        if string.match(k, '^(%d+):') == tostring(botId) then
            told[k] = nil
        end
    end
end

return S
