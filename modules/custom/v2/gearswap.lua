-----------------------------------
-- Gear swaps for squads, stage 3 (2026-12-14): what a squad mate's body wears right now.
--
-- Three layers; the one on top counts, and a slot a layer does not name shows the layer under it:
--   3. the action's sets  what the list "When to wear" says for the action that runs now (a Cure, a weapon skill ...)
--   2. the mode's sets    what the list says for Fighting, Idle or Resting
--   1. its outfit         what the Gear view's Equipment shows (squad_recruit_kit.lua K.wearing)
-- (2026-12-29, Discord Hasuko: gear for level-capped battlefields) A set its player put on by hand ("!squad gearset all
-- wear <name>", S.wear) takes the place of layers 2 and 3 until it is taken off: no action and no mode changes its gear.
-- The sets are the player's named ones for the body's main job (modules/custom/lua/squad_gearsets.lua).
--
-- The list (modules/custom/lua/squad_gearwhen.lua) is the player's own, one per job (a row may be for one mate only). An action has a stack of sets for its
-- start (precast) and one for its landing (midcast), laid over each other in the list's order; a mode has a stack too.
-- Rows with a condition on a mode are looked at once a second and right after an action (S.look); such a set stays for
-- HOLD_MODE seconds before a condition may change it again, so MP going up and down around a limit does not make it blink.
--
-- (2027-01-02, the owner) Gear is no longer chosen in Gambits. The sets older Rule Sets name (on a rule: gs, gss; for its
-- modes: gear) are not worn any more: a job without rows wears its outfit. Their player is told once (S.MOVED).
--
-- Who does what:
--   * squad_recruit_kit.lua stays the one that dresses the body out of a fight and hands out the pieces: it asks
--     S.layer for the outfit with the mode's set laid over it, and S.setsFor for the sets whose pieces the body must
--     carry. While an action's set is on it leaves the body alone (S.acting).
--   * right before a body's spell, ability, ranged attack or weapon skill the map server calls S.before with what it is,
--     and S.after at once when the action was refused (gambit_char_controller.cpp).
--   * an action Lua sends itself (a request in party chat, a Ranger's shot, a maneuver ...) does not pass the map server's
--     call above: S.sending, around BotCast, BotAbility, BotWeaponSkill and BotShoot, does the same for those.
--   * S.tick (every think of a bot) takes an action's set off once the action is over. It does not wait for a signal
--     that may never come (an interrupted cast): it asks the map server whether the body is still in an action
--     (SquadActionBusy). It also puts the mode's set on when the mode changes: a fight begins or ends, it sits down.
--
-- Rules of the swap itself:
--   * Main, Sub and the ranged slot go first, in that order (a two-handed Main takes the Sub off, as the game does).
--   * A weapon skill's set never changes a weapon: the TP would be gone before the weapon skill starts.
--   * "Lock weapons" on a mate (SQUAD_GSLOCK_<card id> = 1): no set ever changes its Main, Sub or ranged slot.
--   * A piece it cannot wear now (job, level) or does not carry is left out: that slot shows the layer under it. A
--     piece it does not carry at all is named to its player once per stay.
--   * Never ammunition (a set cannot hold it), never the player's own character, never an invited bot, never a Classic
--     mate: only a squad mate's body.
--
-- On an older xi_map that never calls S.before the modes' sets still work, an action's do nothing.
-----------------------------------
require('modules/custom/v2/member')

xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.gearswap = xi.v2.gearswap or {}
local S = xi.v2.gearswap

S.ORDER = { 0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
S.WEAPON = { [0] = true, [1] = true, [2] = true }
S.HOLD_SECONDS = 45   -- an action's set comes off after this at the latest, whatever the map server says
S.SETTLE_SECONDS = 1  -- an action is not looked at before this (it has only just been asked for)
S.HOLD_MODE = 5       -- (2027-01-01) a condition changes a mode's sets at most this often
S.LOCK_VAR = 'SQUAD_GSLOCK_'
S.WEAR_VAR = 'SQUAD_GSWEAR_' -- .. card id: the set put on by hand, job * 100 + the set's number (0: none)
S.MOVED_VAR = 'SQUAD_GEAR_MOVED' -- 1: its player was told where gear is chosen now
S.MOVED = 'Gear is no longer chosen in Gambits. Choose what your mates wear in Squads > Gear > When to wear. Your gear sets are still there.'

local st = {}   -- [bot id] = { job, act, mode, over, held }
local told = {} -- [bot id .. ':' .. item id] = true

local function sets()
    local ok, G = pcall(require, 'modules/custom/lua/squad_gearsets')
    return (ok and type(G) == 'table') and G or nil
end

-- (2027-01-01) the list "When to wear" of this player and job, when it has rows; else nil
local function whenList(owner, job)
    local ok, W = pcall(require, 'modules/custom/lua/squad_gearwhen')
    if not ok or type(W) ~= 'table' or owner == nil then
        return nil
    end

    local okL, rows = pcall(W.list, owner, job)
    return (okL and type(rows) == 'table' and #rows > 0) and W or nil
end

local function state(bot)
    local id, job = bot:getID(), bot:getMainJob()
    local s = st[id]
    if s == nil or s.job ~= job then
        s = { job = job, held = {} }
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
-- a stay begins, or something changed
-----------------------------------

-- does this Rule Set still name gear sets, as Gambits saved them before 2027-01-02?
local function namesGear(set)
    if type(set) ~= 'table' then
        return false
    end

    if type(set.gear) == 'table' and next(set.gear) ~= nil then
        return true
    end

    for _, rule in ipairs(type(set.rules) == 'table' and set.rules or {}) do
        if type(rule) == 'table' and (rule.gs ~= nil or rule.gss ~= nil) then
            return true
        end
    end

    return false
end

-- squad.lua, when the body's rules are put in. ruleSet: the player's Rule Set it runs, nil for a Stock set. Its gear is not
-- worn: it is only looked at to tell the player, once per character, where gear is chosen now.
function S.rules(bot, ruleSet)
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

    if namesGear(ruleSet) and owner:getCharVar(S.MOVED_VAR) == 0 then
        owner:setCharVar(S.MOVED_VAR, 1)
        pcall(owner.printToPlayer, owner, S.MOVED, xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3 or 0)
    end

    S.wrap()
    local s = state(bot)
    -- (2026-12-15) the start of a cast and of a shot, told by the map server right after it has worked out the cast time
    -- and the aim time (magic_state.cpp, range_state.cpp): the start set comes off there (S.started)
    pcall(function()
        bot:removeListener('SQUAD_GS_MAGIC')
        bot:removeListener('SQUAD_GS_RANGE')
        bot:addListener('MAGIC_START', 'SQUAD_GS_MAGIC', function(caster, target)
            S.started(caster, target)
        end)
        bot:addListener('RANGE_START', 'SQUAD_GS_RANGE', function(shooter)
            S.started(shooter)
        end)
    end)
    s.mode, s.over, s.looked = nil, nil, nil -- (looked at again at its next think)
    -- (2027-01-02, the owner: a whole chat log of "does not carry" at login) the kit dresses a body as it arrives, before its rules
    -- are in, so without its sets' pieces; its next look came half a minute later. They are handed out at its first think now.
    if not s.ruled then
        s.ruled, s.fresh = true, true
    end

    s.songs = nil
    S.songs(bot, s) -- (the engine may ask before that)
end

-- (2026-12-15, the owner: "I never see it change to the Vermillion Cloak") a change made while the mate is out reaches it
-- at its next think, not at its next call: a set saved or deleted (squad_gearset_ui.lua), a changed list "When to wear"
-- (squad_gearwhen_ui.lua).
--   runs:  function(mateId, jobId) -> true for a body the change is for (nil: every body of the owner)
-- -> the number of bodies told
function S.changed(owner, runs)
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
                s.fresh = true
                told = told + 1
            end
        end
    end

    return told
end

-- the names of every set its list uses (the kit hands their pieces out): { modes = { name ... }, rules = { name ... } } (rules: for actions),
-- and when = { [name] = { [moment] = true } } (squad_gearwhen.lua W.setsUsed; a set without an entry may be on at any time)
function S.setsFor(bot)
    local s = st[bot:getID()]
    local out = { modes = {}, rules = {}, when = {} }
    local seen = {}
    local worn = wornBy(bot)
    if worn ~= nil then
        seen[key(worn)] = true
        out.modes[1] = worn
        out.when[worn] = {} -- (put on by hand: no other set is on with it)
    end

    if s == nil or s.job ~= bot:getMainJob() then
        return out
    end

    local owner = card(bot)
    local W = whenList(owner, s.job)
    if W ~= nil then
        -- (2027-01-01) every set of the list: any of them can be wanted at the next action
        local _, mateId = card(bot)
        local used = W.setsUsed(owner, s.job, mateId)
        for _, set in ipairs(sets().list(owner, s.job) or {}) do
            out.when[set.name] = used.when and used.when[set.no] or out.when[set.name]
            if used.modes[set.no] and not seen[key(set.name)] then
                seen[key(set.name)] = true
                out.modes[#out.modes + 1] = set.name
            end

            if used.actions[set.no] then
                out.rules[#out.rules + 1] = set.name
            end
        end
    end

    if s.extra ~= nil then -- (a set tried on from the Gear sets tab)
        out.rules[#out.rules + 1] = s.extra
        out.when[s.extra] = nil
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
    local s = st[bot:getID()]
    if okH and resting then
        return s and s.finishingRest and 'idle' or 'rest'
    elseif s then
        s.finishingRest = nil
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

-- A full Resting set can hold less HP or MP than Idle. Put Idle on before
-- standing so the same /heal can fill the difference without starting over.
function S.finishRest(bot)
    local s = st[bot:getID()]
    if
        not s or s.job ~= bot:getMainJob() or s.mode ~= 'rest' or s.act or
        not bot:hasStatusEffect(xi.effect.HEALING) or wornBy(bot) ~= nil
    then
        return false
    end

    -- (2027-01-02) by the list "When to wear": S.modeOf says idle from here until it stands
    s.finishingRest = true
    return S.look(bot, card(bot), s) and (S.apply(bot) or 0) > 0
end

-- the pieces of one named set that count for this body now: { [slot] = item id }. noWeapons: Main, Sub and the
-- ranged slot are left out (a weapon skill's set; a mate with Lock weapons). name: or its number ("When to wear")
local function piecesOf(owner, job, name, noWeapons)
    local G = sets()
    local set = nil
    if G and type(name) == 'number' then
        set = G.byNo(owner, job, name)
    elseif G and name then
        set = G.find(owner, job, name)
    end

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

-- (2027-01-02, the measurement with 17 mates) asked once per piece: GetSquadItemInfo is three database queries, the data never
-- changes while the server runs, and every change of gear looks at every piece of every set laid on (up to 71 ms for one change)
local infos, infosOf = {}, nil -- [item id] = its info, false: no gear
local function itemInfo(id)
    local get = rawget(_G, 'GetSquadItemInfo')
    if type(get) ~= 'function' or id == nil then
        return nil
    end

    if infosOf ~= get then
        infos, infosOf = {}, get
    end

    if infos[id] == nil then
        local ok, info = pcall(get, id)
        if not ok or type(info) ~= 'table' then
            return nil
        end

        infos[id] = info.valid and info or false
    end

    return infos[id] or nil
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

    if whenList(owner, s.job) == nil then
        return out
    end

    if s.over == nil then
        S.look(bot, owner, s)
    end

    local lock = locked(owner, mateId)
    for _, no in ipairs(s.over) do
        out = overlay(out, wearable(bot, piecesOf(owner, s.job, no, lock)))
    end

    return out
end

-- (2027-01-02) The accuracy that the mode's sets with a condition give it now, beside what it would wear in their place: the
-- condition "hit rate below" is asked without it. Gear only: what its pieces say, and half of their DEX.
local accOf = {} -- [item id] = accuracy (fixed data)
local function accuracy(id)
    if id == nil or id == 0 then
        return 0
    end

    if accOf[id] == nil then
        local ok, n = pcall(function()
            local item = GetReadOnlyItem(id)
            return item:getMod(xi.mod.ACC) + item:getMod(xi.mod.DEX) / 2
        end)
        if not ok then
            return 0
        end

        accOf[id] = n
    end

    return accOf[id]
end

-- layered: what the body was just dressed in (no action's set), base: its outfit
function S.gainOf(bot, owner, mateId, s, base, layered)
    if s.over == nil or s.bare == nil or #s.over == #s.bare or S.wornSet(owner, mateId, s.job) ~= nil then
        return 0
    end

    local bare, lock = {}, locked(owner, mateId)
    for slot, id in pairs(base) do
        bare[slot] = id
    end

    for _, no in ipairs(s.bare) do
        bare = overlay(bare, wearable(bot, piecesOf(owner, s.job, no, lock)))
    end

    local gain = 0
    for _, slot in ipairs(S.ORDER) do
        local now = bot:getEquipID(slot)
        if layered[slot] ~= bare[slot] and now == (layered[slot] or 0) then
            gain = gain + accuracy(now) - accuracy(bare[slot] or (s.under and s.under[slot]))
        end
    end

    return gain
end

-- (2027-01-02, Discord blitz and Hasuko) A Resting set that gives HP made a mate at full HP look hurt to its rules: it cast Regen,
-- sat down for that MP in the same set, and so on for ever. So the max HP and MP of its usual gear are remembered as the set goes
-- on, and the rules go by them until it comes off (gambits_container.cpp RuleHpp). 0: they go by what it has.
local function restMax(bot, s, resting)
    if resting == ((s.restHp or 0) > 0) then
        return
    end

    local ok, hp, mp = pcall(function()
        return bot:getMaxHP(), bot:getMaxMP()
    end)
    if resting and not ok then
        return
    end

    s.restHp, s.restMp = resting and hp or 0, resting and mp or 0
    pcall(bot.setLocalVar, bot, 'SQUAD_REST_HP', s.restHp)
    pcall(bot.setLocalVar, bot, 'SQUAD_REST_MP', s.restMp)
end

-- (2027-01-01) The mode and its sets by the list "When to wear": s.mode, s.over = { set no ... }. A new mode counts at once;
-- a condition that turns while the mode stays changes the sets only HOLD_MODE seconds after the last such change.
-- -> true when they are other than before
function S.look(bot, owner, s)
    local W = whenList(owner, s.job)
    if W == nil then
        return false
    end

    local mode = S.modeOf(bot)
    local _, mateId = card(bot)
    local over, byCondition, bare = W.resolveMode(owner, s.job, bot, mode, { mate = mateId, gain = mode == s.mode and s.gain or 0 })
    local sig = mode .. ':' .. table.concat(over, ',')
    local now = os.time()
    if s.over ~= nil and sig == s.overSig then
        return false
    end

    local turned = s.over ~= nil and mode == s.mode
    if turned and s.overAt ~= nil and now - s.overAt < S.HOLD_MODE then
        return false
    end

    restMax(bot, s, mode == 'rest' and #over > 0)
    s.mode, s.over, s.overSig, s.bare = mode, over, sig, bare
    s.overAt = (turned or byCondition) and now or nil
    return true
end

-- ... and with the sets of the action that runs now on top
local function withAction(bot, owner, mateId, layered)
    local s = st[bot:getID()]
    if s == nil or s.act == nil then
        return layered
    end

    -- (2026-12-15) until the action has begun: its start sets (Fast Cast for the cast time, Snapshot for the aim), then the
    -- ones it lands in
    local noWeapons = s.act.kind == 'ws' or locked(owner, mateId)
    for _, name in ipairs(s.act.phase == 'start' and s.act.pre or s.act.mid) do
        layered = overlay(layered, wearable(bot, piecesOf(owner, s.job, name, noWeapons)))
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

local function itemName(itemId)
    local ok, name = pcall(function()
        return GetReadOnlyItem(itemId):getName()
    end)

    return (ok and name) and string.gsub(tostring(name), '_', ' ') or tostring(itemId)
end

-- are there pieces the kit has still to hand out to this body?
local function onTheWay(bot)
    local s = st[bot:getID()]
    local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
    return (s ~= nil and s.fresh == true) or (type(kit) == 'table' and type(kit.more) == 'table' and kit.more[bot:getID()] == true)
end

local function missing(bot, owner, itemId)
    if onTheWay(bot) then
        return
    end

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
            -- (2026-12-29) on already (the kit put it on when it was called): a set's piece all the same
            -- (2027-01-01) but not when it was on before the action whose set names it too (a mate without an outfit): that
            -- piece is its own and stays on afterwards, else the slot was left empty
            if s.act == nil or s.held[slot] ~= nil then
                s.held[slot] = want
            end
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
    local layered = S.layer(bot, owner, mateId, base)
    local s = state(bot)
    if s.act ~= nil then
        return S.put(bot, owner, base, withAction(bot, owner, mateId, layered))
    end

    local changed = S.put(bot, owner, base, layered)
    s.gain = S.gainOf(bot, owner, mateId, s, base, layered)
    return changed
end

-----------------------------------
-- the engine's calls and the think
-----------------------------------

-- is it in the middle of an action? nil: a map server that cannot say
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

-- The sets of an action: those for its start (nil: it has no start of its own) and those it lands in, each in the order they
-- are laid on. nil, nil when there is nothing to wear for it. foe: the target of a cast that has begun. Third: true when a row
-- waits for that target.
function S.setsOf(bot, s, kind, id, foe)
    local owner, mateId = card(bot)
    local W = whenList(owner, s.job)
    if W == nil then
        return nil, nil
    end

    id = tonumber(id) or 0
    local ctx = { mate = mateId, gain = s.gain, spell = id, foe = foe }
    local ok, pre, mid = pcall(W.resolve, owner, s.job, bot, kind, id, ctx)
    local starts = kind == 'ma' or kind == 'ra' -- (nothing else has a start of its own)
    if not ok or (#mid == 0 and not (starts and #pre > 0) and not ctx.asks) then
        return nil, nil
    end

    return starts and pre or nil, mid, ctx.asks == true
end

-- does the list "When to wear" have a set for this action? (bots_pets.lua asks for a Blood Pact)
function S.wants(bot, kind, id)
    local s = st[bot:getID()]
    if s == nil or s.job ~= bot:getMainJob() or whenList(card(bot), s.job) == nil then
        return false
    end

    local _, mid = S.setsOf(bot, s, kind, id)
    return mid ~= nil
end

-- gambit_char_controller.cpp, right before a body's action. kind: 'ma' spell, 'ja' ability, 'ra' ranged attack,
-- 'ws' weapon skill
-- (2026-12-30) kind 'pact': a Blood Pact, from bots_pets.lua Pets.usePact (S.PACT_KIND below)
-- (2026-12-31) the third argument is the spell's (ability's, weapon skill's) id, 0 for a ranged attack
-- (the map server gives a fourth, the number of a gear set on the rule: none has one since 2027-01-02)
function S.before(bot, kind, id)
    local s = st[bot:getID()]
    if s == nil or s.job ~= bot:getMainJob() or wornBy(bot) ~= nil then
        return false
    end

    local pre, mid, asks = S.setsOf(bot, s, kind, id)
    if mid == nil then
        -- (2027-01-01) the set of the action before this one may still be on (S.tick has not looked since): not for this one.
        -- A Blood Pact's stays while the avatar is in the pact, "Try on" has its own seconds
        if kind ~= S.PACT_KIND and s.act ~= nil and s.act.kind ~= S.PACT_KIND and s.act.kind ~= 'try' then
            S.after(bot)
        end

        return false
    end

    -- (2026-12-31, review) a Blood Pact is not asked for by the engine but by bots_pets.lua, also while the body is in
    -- another action (a pact that waited for its avatar): the set of a cast, a weapon skill or "Try on" that is on is never
    -- replaced by a pact's. The pact waits (Pets.usePact) and asks again.
    if kind == S.PACT_KIND and s.act ~= nil and s.act.kind ~= S.PACT_KIND then
        return false
    end

    s.act = { pre = pre, mid = mid, kind = kind, at = os.time(), phase = pre and 'start' or 'run', asks = asks and id or nil }
    S.apply(bot)
    return true
end

-----------------------------------
-- (2027-01-02, stage 6) actions Lua sends itself
-----------------------------------
-- BotCast, BotAbility, BotWeaponSkill and BotShoot (bots.cpp) act as the client's own packet does, past the rules' engine and
-- its S.before. The map server takes such an action during the call or not at all, so the set goes on right before it and
-- comes off right after when nothing began. Any bot that is no squad mate's body passes straight through.
S.SENDS   = { BotCast = 'ma', BotAbility = 'ja', BotWeaponSkill = 'ws', BotShoot = 'ra' }
S.CHARGED = { [102] = true, [195] = true, [231] = true } -- (recasts with charges: "has a recast" does not say "cannot be used")
S.raw     = S.raw or {}                                  -- [name] = the function as it was

-- bots.cpp registers them after the modules load: wrapped when the first body gets its rules (S.rules), once
function S.wrap()
    for name, kind in pairs(S.SENDS) do
        local now = rawget(_G, name)
        if S.raw[name] == nil and type(now) == 'function' then
            S.raw[name] = now
            _G[name] = function(botId, ...)
                return S.sending(name, kind, botId, ...)
            end
        end
    end
end

-- The set for an action that is about to be sent. -> the action's kind when one went on, else nil. Nothing is put on for an
-- action that is refused anyway (a weapon that goes on for nothing empties the TP).
local function dressFor(botId, kind, id)
    local bot = GetPlayerByID(botId)
    local s = st[botId]
    if bot == nil or s.job ~= bot:getMainJob() or busy(bot) == true then
        return nil
    end

    if kind == 'ja' then
        local ok, W = pcall(require, 'modules/custom/lua/squad_gearwhen')
        if ok and type(W) == 'table' and type(W.isPact) == 'function' and W.isPact(id) then
            kind = S.PACT_KIND
        end
    end

    if kind == S.PACT_KIND and s.act ~= nil then
        return nil -- (bots_pets.lua Pets.usePact has put the pact's set on already)
    end

    if kind == 'ma' and bot:hasRecast(xi.recast.MAGIC, id) then
        return nil
    elseif kind == 'ja' or kind == S.PACT_KIND then
        local recast = GetAbility(id):getRecastID()
        if not S.CHARGED[recast] and bot:hasRecast(xi.recast.ABILITY, recast) then
            return nil
        end
    elseif kind == 'ws' and bot:getTP() < 1000 then
        return nil
    end

    -- (the pause after a spell. One that rests cannot act yet either, but stands up during the call)
    local can = rawget(_G, 'BotCanAct')
    if type(can) == 'function' and not can(botId) and S.modeOf(bot) ~= 'rest' then
        return nil
    end

    return S.before(bot, kind, id) and kind or nil
end

function S.sending(name, kind, botId, ...)
    local send = S.raw[name]
    if st[botId] == nil then
        return send(botId, ...)
    end

    local ok, on = pcall(dressFor, botId, kind, kind ~= 'ra' and tonumber((...)) or 0)
    if not ok then
        print('[gearswap] ' .. name .. ': ' .. tostring(on))
        on = nil
    end

    local sent = send(botId, ...)
    if on ~= nil then
        pcall(function()
            local bot = GetPlayerByID(botId)
            -- (true only says that the request was valid; a map server that cannot say whether it began: S.tick looks later)
            if bot ~= nil and (sent ~= true or busy(bot) == false) then
                S.after(bot, on)
            end
        end)
    end

    return sent
end

-- The map server has begun the cast or the shot: the cast time and the aim time are worked out, so the start set has done
-- its work. It comes off, and the rule's own set (or the mode's, or the outfit) is what the body wears when it lands.
-- Called from the MAGIC_START / RANGE_START listeners S.rules puts on the body; S.tick does the same a moment later should
-- a listener ever be missing. -> true when a start set came off
-- (2027-01-02) target: whom the cast is for (S.tick cannot say). A row with the magic hit rate is asked now, in the gear the other
-- rows have just put on, so its own set never counts for the answer.
function S.started(bot, target)
    local s = st[bot:getID()]
    if s == nil or s.act == nil or s.act.phase ~= 'start' then
        return false
    end

    s.act.phase = 'run'
    S.apply(bot)
    if s.act.asks ~= nil and target ~= nil then
        local _, mid = S.setsOf(bot, s, s.act.kind, s.act.asks, target)
        if mid ~= nil and table.concat(mid, ',') ~= table.concat(s.act.mid, ',') then
            s.act.mid = mid
            S.apply(bot)
        end
    end

    return true
end

-- the action is over or was refused: the mode's set and the outfit again. true when an action's set was on
-- (2026-12-31, review) only: the kind whose set may be taken off (bots_pets.lua gives 'pact' for a refused Blood Pact: the
-- set of another action that is on stays). The engine gives none: whatever is on comes off, as before.
function S.after(bot, only)
    local s = st[bot:getID()]
    if s == nil or s.act == nil or (only ~= nil and s.act.kind ~= only) then
        return false
    end

    s.act = nil
    S.look(bot, card(bot), s) -- (a condition may have turned too: the cast took its MP; the fight may have ended)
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

    s.act = { mid = { name }, kind = 'try', at = os.time(), till = os.time() + (tonumber(seconds) or 10) }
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

-- true while an action's set is on (the kit leaves the body alone)
function S.acting(bot)
    local s = st[bot:getID()]
    return s ~= nil and s.act ~= nil
end

-- (2026-12-31, review) the kind of the action whose set is on now ('ma', 'ja', 'ra', 'ws', 'try', 'pact'), or nil
function S.actKind(bot)
    local s = st[bot:getID()]
    return s ~= nil and s.act ~= nil and s.act.kind or nil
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

-- (2027-01-01) A Bard's area sleep spreads further with a string instrument, and the engine keeps it off a fight it would reach
-- (gambits_container.cpp mayChangeInstrument). It is told here whether the list may put another instrument on for it:
-- 2 yes, 1 no, 0 no list.
S.SONGS_VAR = 'SQUAD_GEAR_SONGS'
local BARD, RANGED_SLOT = 10, 2

function S.songs(bot, s)
    local owner, mateId = card(bot)
    local W = whenList(owner, s.job)
    local answer = 0
    if W ~= nil and s.job == BARD then
        answer = 1
        if not locked(owner, mateId) and S.wornSet(owner, mateId, s.job) == nil then
            for _, spell in ipairs({ 376, 377 }) do -- (Horde Lullaby, Horde Lullaby II)
                for no in pairs(W.possible(owner, s.job, 'ma', spell, mateId)) do
                    local set = sets().byNo(owner, s.job, no)
                    if set ~= nil and (set.items[RANGED_SLOT] or 0) > 0 then
                        answer = 2
                    end
                end
            end
        end
    end

    if s.songs ~= answer then
        s.songs = answer
        bot:setLocalVar(S.SONGS_VAR, answer)
    end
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

    if onTheWay(bot) then
        -- its sets changed while it is out (S.changed), or the kit had more pieces than it hands out at a time: the kit hands
        -- out the pieces it now needs and dresses it, then every layer is put on. In a fight the kit waits.
        local kit = rawget(xi, 'recruits') and xi.recruits.kit or nil
        local okN, done = true, true
        if type(kit) == 'table' and type(kit.now) == 'function' then
            local more = type(kit.more) == 'table' and kit.more or {}
            local had = more[bot:getID()]
            more[bot:getID()] = nil -- (K.outfit sets it again while there are more)
            okN, done = pcall(kit.now, bot)
            if okN and done == false then
                more[bot:getID()] = had
            end
        end

        if not okN or done ~= false then
            s.fresh = nil
            s.mode, s.over, s.looked = S.modeOf(bot), nil, nil
            S.apply(bot)
            return
        end
        -- (2027-01-02) until the fight is over the list is followed with the pieces it carries (was: nothing changed until then)
    end

    -- (2027-01-01) the list "When to wear": a new mode at once, its conditions once a second
    local due = s.looked ~= os.time()
    if due then
        s.looked = os.time()
        s.listed = whenList(card(bot), s.job) ~= nil
        S.songs(bot, s)
    end

    if s.listed then
        if due or S.modeOf(bot) ~= s.mode then
            local first, had = s.over == nil, next(s.over or {}) ~= nil
            if S.look(bot, card(bot), s) and (had or next(s.over) ~= nil or next(s.held) ~= nil or (first and wornBy(bot) ~= nil)) then
                S.apply(bot)
            end
        end

        return
    end

    restMax(bot, s, false)

    -- (a set put on by hand is looked at once in a new stay, so its pieces are known when it comes off)
    if next(s.held) == nil and (s.mode ~= nil or wornBy(bot) == nil) then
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
