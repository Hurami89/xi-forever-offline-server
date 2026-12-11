-----------------------------------
-- Gambits Revamped: RUN job pack, the vocabulary the Rune Fencer rows need that gown_rows.lua (the Core) does not have.
-- The shared words (targets, hp_below, missing_status, cast_spell, use_ability, weapon_skill ...) come from G3_pack.lua, installed into this job's
-- overlay; the Rune Fencer's own words are below. Every id is registered only where the slot is free (a Core id is never shadowed).
--
-- Conditions runes_below {n}, runes_at_least {n} (the runes she carries: entity:getActiveRuneCount(), the server's own count, up to 3),
--            lacks_ward (she has none of Vallation, Valiance, Liement: the wards overwrite each other, so every ward line asks this)
-----------------------------------
local H = require('modules/custom/lua/gown_common')
local Base = require('modules/custom/lua/gown_jobs/G3_pack')

local V = {}
Base.install(V)
V.forget = Base.forget

local try = Base.try

local function runes(mob)
    return try(function() return H.real(mob):getActiveRuneCount() end) or 0
end
V.runes = runes

local function needN(a)
    if type(a.n) ~= 'number' then return 'n', 'n must be a number' end
end

V.cond('runes_below', function(mob, ctx, a) return runes(mob) < a.n end, nil, needN)
V.cond('runes_at_least', function(mob, ctx, a) return runes(mob) >= a.n end, nil, needN)
V.cond('lacks_ward', function(mob)
    local me = H.real(mob)
    for _, n in ipairs({ 'VALLATION', 'VALIANCE', 'LIEMENT' }) do
        if xi.effect[n] ~= nil and me:hasStatusEffect(xi.effect[n]) then return false end
    end

    return true
end)

return V
