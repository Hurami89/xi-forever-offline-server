-----------------------------------
-- Squadmates V2: control and perks (Squadmates V2 design, sections 3.2 and 3.3; step 3)
--
-- Behaviour code never asks "is this a squad mate?". It asks one of two closed lists instead:
--   * control: who decides over something of this member (3.2). xi.v2.member.control(entity, what) -> 'owner' | 'self'
--       gear   who chooses what it wears             squad mate: its owner (an outfit per job)   invited bot: itself
--       away   what it does when not in your party   squad mate: rests until called              invited bot: lives its life
--     Each is a SETTING per squad mate from the start (design 3.2: autonomy comes later without a rewrite): on its owner,
--     SQUAD_AUTOG_<mate id> (gear) and SQUAD_AUTOL_<mate id> (away), 0 = the owner decides (the default), 1 = itself.
--     Nothing sets them yet (no menu); they are named like every per-mate setting, so backups and co-op visits carry them.
--   * perks: comforts a squad mate gets (3.3). xi.v2.member.perk(entity, name) -> true | false
--     World options (step 5): the preset "Squadmate comforts" (all on) or "Normal rules" (all off), and a GM's setting
--     per perk (M.worldOn). Always OFF for everyone who is not a squad mate's body. A name not on the list is false, with
--     one line in the log.
-- And where its settings live: xi.v2.member.settingsId(entity, leader) -> the id the leader's SQUAD_*_<id> settings for
-- this member are stored under: a squad mate's card (squad_mate.id), so the card and the body read ONE set of
-- settings (no copy between the mate id and the character id any more); otherwise as before (the character id, or the
-- player's own id, xi.squad.memberId).
--
-- This is the ONE file that knows which bodies are squad mates (the recruit record, squad_recruits.lua):
-- modules/custom/tests/test_v2_boundaries.lua refuses the question anywhere else in V2 code.
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.member = xi.v2.member or {}
local M = xi.v2.member

M.CONTROL =
{
    gear = 'SQUAD_AUTOG_',
    away = 'SQUAD_AUTOL_',
}

-- design 3.3, in the order of its table
M.PERKS =
{
    supplies      = true, -- food, juice, medicine, the items its Use item rules ask for, ammunition, ninja tools, cards and jugs are free (world levels 1-2)
    sharedGear    = true, -- one collection, worn by many
    spells        = true, -- all by level, or one scroll teaches the squad
    maxSkills     = true, -- skills at their maximum (laid over its own, never written)
    keepLevel     = true, -- a fall costs exp, never a level
    callBack      = true, -- back after a fall when you call it
    fastRest      = true, -- rests fast
    noShare       = true, -- takes no share of gil and drops
    noPlace       = true, -- takes no place in a battlefield
    ownerMerits   = true, -- yours replace its own (3.4)
    ownerProgress = true, -- your limit breaks, quested weapon skills and open jobs (laid over, never written)
    jobAnywhere   = true, -- changes jobs anywhere
    levelLimit    = true, -- never above your level
    unseen        = true, -- (2026-12-11) monsters don't notice it, as a trust (a fight it is in counts it as before)
}

-- (step 4) every perk off at once, whatever the world says: the twin tests (design 4.5.2, tests/test_v2_twins.lua)
M.allOff = M.allOff or false

-- (step 5) the perks are WORLD options (design 3.3). Two presets; the world's preset comes from the launcher
-- (modules/custom/lua/perks_config.lua, written at every PLAY: { preset = 'comforts' | 'normal' }, read once when the
-- server starts, so a change takes effect at the next PLAY as the other world rules do). A GM may set one perk apart
-- from the preset (!recruit perk <name> on | off | preset): the server variable '[V2]Perk_<name>', 1 on, 2 off, 0 the
-- preset. Without a config file the world is on "Squadmate comforts" (the suggested default).
M.PRESETS =
{
    comforts = 'Squadmate comforts',
    normal   = 'Normal rules',
}
M.CONFIG_PATH = M.CONFIG_PATH or 'modules/custom/lua/perks_config'
M.PERK_VAR = '[V2]Perk_'

local preset = nil
-- (2026-12-11, Hurami) the launcher's switch "Monsters notice squad mates" (perks_config.lua notice = true): the perk
-- "unseen" is then off whatever the preset says; a GM's own setting for the perk still comes first
local notice = false

M.preset = function()
    if preset == nil then
        local ok, cfg = pcall(require, M.CONFIG_PATH)
        local want = ok and type(cfg) == 'table' and cfg.preset or nil
        preset = M.PRESETS[want] and want or 'comforts'
        notice = ok and type(cfg) == 'table' and cfg.notice == true
    end

    return preset
end

-- (tests, and the GM command's "preset" answer) read the config file again
M.reload = function()
    preset = nil
    package.loaded[M.CONFIG_PATH] = nil
    return M.preset()
end

-- (step 5b, performance) a GM's settings are read from the database at most every M.OVERRIDE_KEEP_S seconds per perk:
-- GetServerVariable is one SQL query, and a perk is asked at every pass of every body and at every share of the loot.
-- !recruit perk (R.setPerk) forgets them at once, so a GM's change is never late.
M.OVERRIDE_KEEP_S = M.OVERRIDE_KEEP_S or 10
M.reads = M.reads or 0 -- (!recruit perf: database reads for perks)
local overrides = {} -- [name] = { value, until }

M.forget = function()
    overrides = {}
end

-- what a GM set for one perk: 'on' | 'off' | nil (the preset)
M.override = function(name)
    if type(GetServerVariable) ~= 'function' then
        return nil
    end

    local now = os.time()
    local kept = overrides[name]
    local v = (kept and now < kept[2]) and kept[1] or nil
    if v == nil then
        local ok, read = pcall(GetServerVariable, M.PERK_VAR .. tostring(name))
        v = ok and tonumber(read) or 0
        overrides[name] = { v, now + M.OVERRIDE_KEEP_S }
        M.reads = M.reads + 1
    end

    return (v == 1 and 'on') or (v == 2 and 'off') or nil
end

-- is this perk on in this world (for a squad mate's body)?
M.worldOn = function(name)
    if not M.PERKS[name] then
        return false
    end

    local own = M.override(name)
    if own ~= nil then
        return own == 'on'
    end

    local on = M.preset() == 'comforts'
    if name == 'unseen' and notice then
        return false
    end

    return on
end

local warned = {}

local function recruits()
    local r = rawget(xi, 'recruits')
    return type(r) == 'table' and r or nil
end

-- the card a body is built from: mate id and owner id, or nil (not a squad mate's body). entity: a character in the
-- world, or a character id (a bot that is offline: the roster). Every function below takes either.
M.cardOf = function(entity)
    if entity == nil then
        return nil
    end

    local okI, id = true, entity
    if type(entity) ~= 'number' then
        okI, id = pcall(entity.getID, entity)
    end

    local R = recruits()
    if not okI or not R or type(R.mateOf) ~= 'function' or type(R.ownerOf) ~= 'function' then
        return nil
    end

    local okM, mateId = pcall(R.mateOf, id)
    local okO, ownerId = pcall(R.ownerOf, id)
    mateId = okM and tonumber(mateId) or nil
    ownerId = okO and tonumber(ownerId) or nil
    if not mateId or mateId == 0 or not ownerId or ownerId == 0 then
        return nil
    end

    return mateId, ownerId
end

-- the player who holds this character: a squad mate's body, or one whose card is still to come (a recruit's first
-- pass) or whose release is still being settled (its things going back). -> owner id | nil
M.heldBy = function(entity)
    if entity == nil then
        return nil
    end

    local okI, id = true, entity
    if type(entity) ~= 'number' then
        okI, id = pcall(entity.getID, entity)
    end

    local R = recruits()
    if not okI or not R or type(R.ownerOf) ~= 'function' then
        return nil
    end

    local ok, ownerId = pcall(R.ownerOf, id)
    ownerId = ok and tonumber(ownerId) or nil
    return (ownerId and ownerId ~= 0) and ownerId or nil
end

M.settingsId = function(entity, leader)
    local mateId, ownerId = M.cardOf(entity)
    if mateId and (leader == nil or leader:getID() == ownerId) then
        return mateId
    end

    if type(entity) == 'number' then
        return entity
    end

    local squad = rawget(xi, 'squad')
    if type(squad) == 'table' and type(squad.memberId) == 'function' then
        return squad.memberId(entity, leader)
    end

    return entity:getID()
end

M.control = function(entity, what)
    local prefix = M.CONTROL[what]
    if not prefix then
        if not warned['control ' .. tostring(what)] then
            warned['control ' .. tostring(what)] = true
            print(string.format('[v2] xi.v2.member.control: "%s" is not on the control list (modules/custom/v2/member.lua)', tostring(what)))
        end

        return 'self'
    end

    local ownerId = M.heldBy(entity)
    if not ownerId then
        return 'self'
    end

    local mateId = M.cardOf(entity)
    if not mateId then
        return 'owner' -- (no card yet, or its release is being settled: no setting to read, its owner holds it)
    end

    -- (an owner who is not in the world: its choice cannot be read now, so the default, its owner decides)
    local owner = type(GetPlayerByID) == 'function' and GetPlayerByID(ownerId) or nil
    local ok, own = pcall(function()
        return owner and owner:getCharVar(prefix .. mateId) or 0
    end)

    return (ok and own == 1) and 'self' or 'owner'
end

M.perk = function(entity, name)
    if not M.PERKS[name] then
        if not warned['perk ' .. tostring(name)] then
            warned['perk ' .. tostring(name)] = true
            print(string.format('[v2] xi.v2.member.perk: "%s" is not on the perk list (modules/custom/v2/member.lua)', tostring(name)))
        end

        return false
    end

    if M.allOff or not M.worldOn(name) then
        return false
    end

    return M.heldBy(entity) ~= nil
end

return M
