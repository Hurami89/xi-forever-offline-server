-----------------------------------
-- XI: Forever Offline: era monster magic evasion (main.ERA_MOB_MAGIC_EVASION; 2027-01-02)
--
-- Two changes to a magic resist check against a monster, for the length of that one check:
--
-- 1. The monster's magic evasion is raised to the monster rank C curve (the one the server uses for monster defence
--    and physical evasion), where the server gives it the player rank C skill cap. The two are equal up to level 60;
--    the curve is 37 higher at level 75 and 4 higher at level 99. The raise is never more than that difference and
--    never takes the monster above the curve: magic evasion a monster's own script set or raised to the curve or
--    beyond is left as it is, and a magic evasion down effect keeps its full size.
-- 2. The level penalty (4 per level the monster is above the caster, in level corrected zones) is added to the
--    monster's magic evasion, so it counts before the hit rate's slope halves below 50%, as it did until September
--    2026. The server's own subtraction after the halving is skipped for that check.
--
-- Targets: monsters only (object type MOB, which includes a monster's pet and a charmed monster; their magic evasion
-- comes from mobutils::GetMagicEvasion). Players, bot players, squad mates, trusts, fellows and players' pets as the
-- target are untouched. Every caster and every check that uses the two functions below is covered.
-- Closer to era measurements than the server's own rule, but no definitive era data exists.
-- Sources: retail resist tests of 2006 to 2010 on level 66 to 78 monsters (Lodeguy's 2007 series; BlueGartr threads
-- 59742, 78828, 83846 and 88556; the 2ch verification threads) and Enterbrain's Hunter's Bible 2nd (2007, pp. 315 and
-- 388). Monster physical evasion moved to the same curve in December 2023 ("Fixes mob evasion using wrong skill value").
--
-- Switched off (0, or the key missing), no override is installed and the server's functions run untouched.
-- The setting is read when the map server starts.
-- Watch at updates: the level term in scripts/combat/basic/magic_hit_rate.lua (the penalty is counted here only when
-- the zone check that guards it answers "no" during the check; if upstream moves the term away from that zone check,
-- review this file) and mobutils::GetMagicEvasion (if it moves to the curve, the first change has nothing left to do).
-----------------------------------
require('modules/module_utils')
-----------------------------------
xi = xi or {}
xi.eraMagic = xi.eraMagic or {}

local setting = xi.settings.main.ERA_MOB_MAGIC_EVASION -- the launcher writes 1 or 0; anything but 1 or true is off
local m       = Module:new('era_mob_magic_evasion', setting == 1 or setting == true)

local levelPenalty = 4 -- magic evasion per level the monster is above the caster

-- True only while a resist check that carries the level penalty in the monster's magic evasion is running.
local penaltyInside = false

-- The monster rank C curve at a level (as mobutils::GetBaseDefEva, rank C; levels above 99 count as 99), and how
-- far that is above the magic evasion the server gives a monster (the rank C skill cap, as mobutils::GetMagicEvasion).
-- Also what the repository tests check.
xi.eraMagic.mobMagicEvasion = function(level)
    level = math.min(level, 99)

    local curve = math.floor(5 + 2.8 * (level - 1))
    if level > 50 then
        curve = math.floor(142 + 4.8 * (level - 50))
    end

    return curve, curve - xi.data.skillLevel.getSkillCap(level, xi.skillRank.C)
end

-- Runs one of the server's two hit rate functions with the monster's magic evasion raised as described above.
-- For any other target, and without an actor, nothing is raised.
local function checkWithEraEvasion(stockCheck, actor, target, fedData)
    local wasInside = penaltyInside
    local added     = 0

    local ok, result = pcall(function()
        -- The zone check gives its normal answer from here on: to this function, and to the server's own level term
        -- when the penalty is not counted here (also when this check runs inside another one).
        penaltyInside = false

        if
            actor ~= nil and
            target:isMob()
        then
            local curve, aboveTable = xi.eraMagic.mobMagicEvasion(target:getMainLvl())
            local raise             = utils.clamp(curve - target:getMod(xi.mod.MEVA), 0, aboveTable)
            local levelGap          = utils.clamp(target:getMainLvl() - actor:getMainLvl(), 0, 100)

            -- The same condition as the server's own level term.
            if
                levelGap > 0 and
                xi.data.levelCorrection.isLevelCorrectedZone(actor)
            then
                -- Counted here only if the zone check now answers "no" to the server. If it still says "yes" (this
                -- file's override of it is not in place), the server subtracts its own term and nothing is added.
                penaltyInside = true
                if xi.data.levelCorrection.isLevelCorrectedZone(actor) then
                    penaltyInside = false
                else
                    raise = raise + levelPenalty * levelGap
                end
            end

            target:addMod(xi.mod.MEVA, raise)
            added = raise
        end

        return stockCheck(actor, target, fedData)
    end)

    penaltyInside = wasInside
    if added ~= 0 then
        target:delMod(xi.mod.MEVA, added)
    end

    if not ok then
        error(result, 0)
    end

    return result
end

-- The resist roll of every spell, song, ninjutsu, blue magic spell, weapon skill and additional effect.
m:addOverride('xi.combat.magicHitRate.calculateResistRate', function(actor, target, fedData)
    return checkWithEraEvasion(super, actor, target, fedData)
end)

-- The same hit rate without a roll, which a squad mate's gear list asks (modules/custom/lua/squad_gearwhen.lua).
m:addOverride('xi.combat.magicHitRate.getMagicHitRate', function(actor, target, fedData)
    return checkWithEraEvasion(super, actor, target, fedData)
end)

-- The server subtracts its level term only where this says the zone is level corrected. Every other caller
-- (physical hit rate, weapon skills, ...) runs outside such a check and gets the normal answer.
m:addOverride('xi.data.levelCorrection.isLevelCorrectedZone', function(actor)
    if penaltyInside then
        return false
    end

    return super(actor)
end)

return m
