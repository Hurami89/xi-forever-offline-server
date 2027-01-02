-----------------------------------
-- XI: Forever Offline: era elemental magic damage (main.ERA_ELEMENTAL_MAGIC_DAMAGE; 2027-01-02)
--
-- Base damage of the elemental nukes as it was before the 2013 rework, for player characters (bot players included)
-- and squad mates: the spell's base value plus the INT difference times the spell's multiplier, at half rate past
-- the spell's threshold and no further past three times the threshold. Against a target with more INT each point
-- takes off (multiplier - 0.5), rounded down; for the lower tiers that loss stops at a fifth of the threshold.
-- Monsters, trusts, pets and every other spell keep the server's own calculation.
--
-- The values are the server's old-formula values with three corrections from era measurements: the six Ancient
-- Magic base values, Thundaga II's multiplier and eleven -ga thresholds.
-- Sources: the printed damage tables in Enterbrain's Hunter's Bible 2nd (2007, p. 392), which this formula matches in
-- all 150 cells; retail tests of 2006 (FFXIclopedia, User talk:Suiram) and of 2013 before the rework (BG-wiki,
-- User:Mougurijin: thresholds, caps and the loss against a higher INT); Square Enix's July 2013 update notes.
--
-- Switched off (0, or the key missing), no override is installed and the server's function runs untouched.
-- The setting is read when the map server starts.
-----------------------------------
require('modules/module_utils')
-----------------------------------
xi = xi or {}
xi.eraMagic = xi.eraMagic or {}

local setting = xi.settings.main.ERA_ELEMENTAL_MAGIC_DAMAGE -- the launcher writes 1 or 0; anything but 1 or true is off
local m       = Module:new('era_elemental_magic_damage', setting == 1 or setting == true)

local spell = xi.magic.spell

-- [spell] = { base value (V), multiplier (M), threshold (I), the loss to a higher INT stops at floor(I / 5) }
local era =
{
    -- Tier I
    [spell.STONE       ] = {  10,   1,  16, true  },
    [spell.WATER       ] = {  16,   1,  25, true  },
    [spell.AERO        ] = {  25,   1,  35, true  },
    [spell.FIRE        ] = {  35,   1,  46, true  },
    [spell.BLIZZARD    ] = {  46,   1,  60, true  },
    [spell.THUNDER     ] = {  60,   1,  78, true  },

    -- Tier II
    [spell.STONE_II    ] = {  78,   1,  95, true  },
    [spell.WATER_II    ] = {  95,   1, 113, true  },
    [spell.AERO_II     ] = { 113,   1, 133, true  },
    [spell.FIRE_II     ] = { 133,   1, 155, true  },
    [spell.BLIZZARD_II ] = { 155,   1, 178, true  },
    [spell.THUNDER_II  ] = { 178,   1, 210, true  },

    -- Tier III
    [spell.STONE_III   ] = { 210, 1.5, 236, false },
    [spell.WATER_III   ] = { 236, 1.5, 265, false },
    [spell.AERO_III    ] = { 265, 1.5, 295, false },
    [spell.FIRE_III    ] = { 295, 1.5, 320, false },
    [spell.BLIZZARD_III] = { 320, 1.5, 345, false },
    [spell.THUNDER_III ] = { 345, 1.5, 381, false },

    -- Tier IV
    [spell.STONE_IV    ] = { 381,   2, 410, false },
    [spell.WATER_IV    ] = { 410,   2, 440, false },
    [spell.AERO_IV     ] = { 440,   2, 472, false },
    [spell.FIRE_IV     ] = { 472,   2, 506, false },
    [spell.BLIZZARD_IV ] = { 506,   2, 541, false },
    [spell.THUNDER_IV  ] = { 541,   2, 626, false },

    -- -ga (thresholds as measured; the server's table has 74, 96, 120, 145, 172, 201)
    [spell.STONEGA     ] = {  56,   1,  35, true  },
    [spell.WATERGA     ] = {  74,   1,  46, true  },
    [spell.AEROGA      ] = {  93,   1,  60, true  },
    [spell.FIRAGA      ] = { 120,   1,  78, true  },
    [spell.BLIZZAGA    ] = { 145,   1,  95, true  },
    [spell.THUNDAGA    ] = { 172,   1, 113, true  },

    -- -ga II (thresholds as measured; the server's table has 232, 266, 312, 350, 392). Thundaga II: multiplier 1.5, not 1
    [spell.STONEGA_II  ] = { 201,   1, 113, true  },
    [spell.WATERGA_II  ] = { 232,   1, 133, true  },
    [spell.AEROGA_II   ] = { 266,   1, 155, true  },
    [spell.FIRAGA_II   ] = { 312,   1, 178, true  },
    [spell.BLIZZAGA_II ] = { 350,   1, 210, true  },
    [spell.THUNDAGA_II ] = { 392, 1.5, 434, false },

    -- -ga III
    [spell.STONEGA_III ] = { 434, 1.5, 480, false },
    [spell.WATERGA_III ] = { 480, 1.5, 527, false },
    [spell.AEROGA_III  ] = { 527, 1.5, 642, false },
    [spell.FIRAGA_III  ] = { 589, 1.5, 642, false },
    [spell.BLIZZAGA_III] = { 642, 1.5, 697, false },
    [spell.THUNDAGA_III] = { 697, 1.5, 719, false },

    -- Ancient Magic (base values as measured; the server's table has 552 for all six)
    [spell.FREEZE      ] = { 526,   2, 552, false },
    [spell.TORNADO     ] = { 552,   2, 577, false },
    [spell.QUAKE       ] = { 577,   2, 603, false },
    [spell.BURST       ] = { 603,   2, 630, false },
    [spell.FLOOD       ] = { 630,   2, 657, false },
    [spell.FLARE       ] = { 657,   2, 684, false },

    -- Ancient Magic II
    [spell.FREEZE_II   ] = { 710,   2, 780, false },
    [spell.TORNADO_II  ] = { 710,   2, 780, false },
    [spell.QUAKE_II    ] = { 710,   2, 780, false },
    [spell.BURST_II    ] = { 710,   2, 780, false },
    [spell.FLOOD_II    ] = { 710,   2, 780, false },
    [spell.FLARE_II    ] = { 710,   2, 780, false },
}

-- The era base damage of a spell for a stat difference (caster minus target), before gear and status additions.
-- nil for a spell this file does not cover. Also what the repository tests check.
xi.eraMagic.baseDamage = function(spellId, statDiff)
    local row = era[spellId]
    if row == nil then
        return nil
    end

    local base, multiplier, threshold, lossStops = row[1], row[2], row[3], row[4]
    local statPart = 0

    if statDiff > 0 then
        local counted = math.min(statDiff, 3 * threshold)

        if counted <= threshold then
            statPart = math.floor(counted * multiplier)
        else
            statPart = math.floor(threshold * multiplier) + math.floor((counted - threshold) * multiplier / 2)
        end
    elseif statDiff < 0 then
        statPart = math.floor(statDiff * (multiplier - 0.5))

        if lossStops then
            statPart = math.max(statPart, -math.floor(threshold / 5))
        end
    end

    return base + statPart
end

m:addOverride('xi.spells.damage.calculateBaseDamage', function(caster, target, spellId, spellGroup, skillType, statUsed)
    if
        era[spellId] == nil or
        not (caster:isPC() or caster:isSquadMate())
    then
        return super(caster, target, spellId, spellGroup, skillType, statUsed)
    end

    -- What gear, job points and status effects add to base damage stays the server's own: asked of the server's
    -- function with the caster as its own target (a stat difference of 0, so it answers "its base value + those
    -- additions") and its base value taken off again. The server picks that base value as below (its columns are
    -- local there: 4 = NPC_POWER, 6 = PC_POWER, 8 = MULTIPLIER_0; this caster is a player or a squad mate).
    local stockRow  = xi.spells.damage.pTable[spellId]
    local stockBase = stockRow[4]
    if
        stockRow[8] > 0 and
        not xi.settings.main.USE_OLD_MAGIC_DAMAGE
    then
        stockBase = stockRow[6]
    end

    local additions = super(caster, caster, spellId, spellGroup, skillType, statUsed) - stockBase
    local statDiff  = caster:getStat(statUsed) - target:getStat(statUsed)

    return utils.clamp(xi.eraMagic.baseDamage(spellId, statDiff) + additions, 0, 99999)
end)

return m
