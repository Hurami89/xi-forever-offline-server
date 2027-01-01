-----------------------------------
-- Squad mates keep their effects through a zone change and a re-call (2026-12-05, the owner: "buffs that vanish when
-- you recall or zone ... will be very annoying when nothing is free"; report squad-buffs-keep-after-recall-2026-12-05.md)
--
-- A player's own effects are saved and loaded again when they zone (status_effect_container.cpp, players only). A squad
-- mate is a Trust: whenever it leaves (you zone, it waits outside town or your Mog House, !squad reapply, dismiss and
-- call) it comes back as a new entity with nothing on. So:
--   * B.tick (from the mate's TICK listener, every B.EVERY_SECS) writes down what the mate has on: every effect with
--     its numbers and the seconds it has left, its meal, and the jug its pet came out of (level 3).
--   * B.restore (from callMate, right after the spawn, before the mate acts) puts it back, minus the time that passed.
-- The same rule as for the player (owner decisions B1-B4, 2026-12-05):
--   * debuffs come back too (only effects with the ON_ZONE flag are left behind, as the game drops those on a zone change);
--   * the meal comes back, so the mate does not eat again (at level 3: no second food out of its bag);
--   * no world setting: always on;
--   * a Beastmaster's pet that was out comes back with it without a new jug (a player's jug pet follows through a zone).
-- A mate that dies, or a player who dies, starts again with nothing (B.forget / B.forgetAll), as a player who dies.
-- Kept in memory only: a server restart forgets it.
-----------------------------------
local B = {}

B.EVERY_SECS     = 3          -- how often one mate's effects are written down
B.MAX_AGE_SECS   = 3 * 3600   -- a snapshot older than this is not used (the longest food lasts 3 hours)
B.PERMANENT_SECS = 300        -- an effect without an end (duration 0) comes back only within this long
B.snaps          = {}         -- [player id] = { [squad id] = snapshot }

-- never carried: the squad sets these itself at each call, or they belong to that moment only
B.SKIP_NAMES = { 'LEVEL_RESTRICTION', 'LEVEL_SYNC', 'HEALING', 'MOUNTED', 'KO', 'BATTLEFIELD', 'CONFRONTATION',
    'CHARM_I', 'CHARM_II' }

local function effectId(name)
    return xi and xi.effect and xi.effect[name] or nil
end

local function skipSet()
    if B.skip == nil then
        B.skip = {}
        for _, name in ipairs(B.SKIP_NAMES) do
            local id = effectId(name)
            if id ~= nil then
                B.skip[id] = true
            end
        end
    end

    return B.skip
end

local function flagValue(name)
    return xi and xi.effectFlag and tonumber(xi.effectFlag[name]) or nil
end

-- does this flags word have that flag's bit (plain arithmetic: no bit library needed)
local function hasBit(flags, bitValue)
    if bitValue == nil or bitValue <= 0 then
        return false
    end

    return math.floor((tonumber(flags) or 0) / bitValue) % 2 == 1
end

-- the clock the squad's food uses (squad.lua eatIfNeeded: SQUAD_FOOD_UNTIL)
local function sysNow()
    local f = GetSimulationTime or GetSystemTime
    return type(f) == 'function' and f() or os.time()
end

local function call(object, method, ...)
    local f = object and object[method]
    if type(f) ~= 'function' then
        return nil
    end

    local ok, value = pcall(f, object, ...)
    return ok and value or nil
end

-- what one mate has on now: { at, effects = { ... }, food = { id, left, fx } or nil, petJug = item's pet id or 0 }
function B.read(mob, now)
    local snap = { at = now, effects = {}, petJug = 0 }
    local skip = skipSet()
    local onZone, aura = flagValue('ON_ZONE'), flagValue('AURA')
    for _, e in ipairs(call(mob, 'getStatusEffects') or {}) do
        local id = call(e, 'getEffectType')
        local flags = call(e, 'getEffectFlags') or 0
        local duration = call(e, 'getDuration') or 0         -- ms; 0 = no end
        local left = call(e, 'getTimeRemaining') or 0        -- ms
        -- left behind: what the game drops on a zone change, auras (their source puts them on again), the squad's own,
        -- and anything that has run out
        if id ~= nil and not skip[id] and not hasBit(flags, onZone) and not hasBit(flags, aura)
            and (duration == 0 or left >= 1000) then
            local rec = {
                id              = id,
                power           = call(e, 'getPower') or 0,
                subType         = call(e, 'getSubType') or 0,
                subPower        = call(e, 'getSubPower') or 0,
                tier            = call(e, 'getTier') or 0,
                tick            = math.floor((call(e, 'getTick') or 0) / 1000),
                left            = duration == 0 and 0 or left / 1000,
                permanent       = duration == 0,
                flags           = flags,
                sourceType      = call(e, 'getSourceType') or 0,
                sourceTypeParam = call(e, 'getSourceTypeParam') or 0,
                icon            = call(e, 'getIcon') or id,
                subIcon         = call(e, 'getSubIcon') or 0,
            }
            -- shadows are counted in a mod, not in the effect (as the player's own save does)
            if id == effectId('COPY_IMAGE') and xi.mod and xi.mod.UTSUSEMI then
                rec.subPower = call(mob, 'getMod', xi.mod.UTSUSEMI) or rec.subPower
            elseif id == effectId('BLINK') and xi.mod and xi.mod.BLINK then
                rec.power = call(mob, 'getMod', xi.mod.BLINK) or rec.power
            end

            snap.effects[#snap.effects + 1] = rec
        end
    end

    local foodId = call(mob, 'getLocalVar', 'SQUAD_FOOD_ID') or 0
    if foodId ~= 0 then
        snap.food = { id = foodId, left = (call(mob, 'getLocalVar', 'SQUAD_FOOD_UNTIL') or 0) - sysNow(),
            fx = call(mob, 'getLocalVar', 'SQUAD_FOOD_FX') or 0 }
    end

    local hasPet = rawget(_G, 'SquadHasPet')
    local jug = call(mob, 'getLocalVar', 'SQUAD_PET_JUG') or 0
    if jug ~= 0 and type(hasPet) == 'function' then
        local ok, out = pcall(hasPet, mob)
        snap.petJug = (ok and out) and jug or 0
    end

    return snap
end

-- From the mate's TICK listener: writes down what it has on, every B.EVERY_SECS
function B.tick(mob)
    local owner = call(mob, 'getMaster')
    local mateId = call(mob, 'getLocalVar', 'SQUAD_ID') or 0
    if owner == nil or mateId == 0 or not call(mob, 'isAlive') then
        return
    end

    local now = (GetSimulationTime or os.time)()
    if now < (call(mob, 'getLocalVar', 'SQUAD_BUFFS_AT') or 0) then
        return
    end

    mob:setLocalVar('SQUAD_BUFFS_AT', now + B.EVERY_SECS)
    local ownerId = owner:getID()
    B.snaps[ownerId] = B.snaps[ownerId] or {}
    B.snaps[ownerId][mateId] = B.read(mob, now)
end

function B.forget(ownerId, mateId)
    if B.snaps[ownerId] then
        B.snaps[ownerId][mateId] = nil
    end
end

function B.forgetAll(ownerId)
    B.snaps[ownerId] = nil
end

-- From callMate, right after the spawn: puts back what the mate had on. Returns how many effects came back.
function B.restore(player, trust, mate)
    local ownerId = player:getID()
    local mateId = mate and mate.id or 0
    local snap = B.snaps[ownerId] and B.snaps[ownerId][mateId] or nil
    -- (a mate that dies now starts again with nothing)
    pcall(function()
        trust:addListener('DEATH', 'SQUAD_BUFFS_DEATH', function()
            B.forget(ownerId, mateId)
        end)
    end)
    if snap == nil then
        return 0
    end

    local now = (GetSimulationTime or os.time)()
    local age = math.max(0, now - (snap.at or now))
    if age > B.MAX_AGE_SECS then
        B.forget(ownerId, mateId)
        return 0
    end

    local back = 0
    for _, rec in ipairs(snap.effects) do
        local duration = rec.permanent and 0 or (rec.left - age)
        local keep = rec.permanent and age <= B.PERMANENT_SECS or (not rec.permanent and duration >= 1)
        if keep and not call(trust, 'hasStatusEffect', rec.id) then
            local ok, added = pcall(trust.addStatusEffect, trust, rec.id, {
                power = rec.power, tick = rec.tick, duration = duration, subType = rec.subType, subPower = rec.subPower,
                subIcon = rec.subIcon, icon = rec.icon, tier = rec.tier, flag = rec.flags, sourceType = rec.sourceType,
                sourceTypeParam = rec.sourceTypeParam, origin = trust, silent = true,
            })
            if ok and added then
                back = back + 1
            end
        end
    end

    -- its meal: eaten as the real Food effect (fx 1), it is one of the effects above, and the squad's food vars say it is
    -- eating, so it does not eat again. A meal whose stats were added directly (fx 0, older way) is not carried: it eats.
    local food = snap.food
    if food and food.fx == 1 and food.left - age >= 1 and call(trust, 'hasStatusEffect', effectId('FOOD')) then
        trust:setLocalVar('SQUAD_FOOD_ID', food.id)
        trust:setLocalVar('SQUAD_FOOD_UNTIL', sysNow() + math.floor(food.left - age))
        trust:setLocalVar('SQUAD_FOOD_FX', 1)
    end

    -- level 3: the pet it had out comes back without a new jug (squad.lua petTick reads SQUAD_PET_FREE once)
    if (snap.petJug or 0) ~= 0 then
        trust:setLocalVar('SQUAD_PET_FREE', snap.petJug)
    end

    if back > 0 then
        print(string.format('[squad_buffs] %s: %d effect(s) back on %s after %d s', tostring(call(player, 'getName')),
            back, tostring(mate and mate.name), age))
    end

    return back
end

return B
