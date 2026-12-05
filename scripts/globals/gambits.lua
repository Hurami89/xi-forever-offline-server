-----------------------------------
-- Gambits decision making system
-----------------------------------

ai = ai or {}

-- Target
ai.target =
{
    SELF                       = 0,
    PARTY                      = 1,
    TARGET                     = 2,
    MASTER                     = 3,
    TANK                       = 4,
    MELEE                      = 5,
    RANGED                     = 6,
    CASTER                     = 7,
    TOP_ENMITY                 = 8,
    CURILLA                    = 9, -- Special case for Rainemard
    PARTY_DEAD                 = 10,
    PARTY_MULTI                = 11,
    TRIGGER_SELF_ACTION_TARGET = 12, -- Triggers get checked on the trust but the action target is the battleTarget
    TRIGGER_TARGET_ACTION_SELF = 13, -- Triggers get checked on the battleTarget but the action target is the trust
    PARTY_LOWEST_HPP           = 14, -- (XI: Forever Offline) like PARTY, tried from the lowest HP% up
    ENEMY_ADD                  = 15, -- (XI: Forever Offline, F21) the nearest awake add fighting the party (not its combat target)
    HEALER                     = 16, -- (XI: Forever Offline, 2026-12-03) the party members with the role Healer (else White Mage)
}
ai.t = ai.target

-- Logic
ai.logic =
{
    AND = 0,
}

ai.logic.OR = setmetatable(
    { value = 1 },
    {
        __call = function(self, ...)
            local args = { ... }
            local conditions = {}

            for _, condition in ipairs(args) do
                if type(condition) == 'table' then
                    table.insert(conditions, condition)
                else
                    error('ai.logic.OR expects only tables as arguments, got ' .. type(condition))
                end
            end

            return {
                logic = self.value,
                conditions = conditions,
            }
        end,
    }
)
ai.l = ai.logic

-- Condition
ai.condition =
{
    ALWAYS             = 0,
    HPP_LT             = 1,
    HPP_GTE            = 2,
    MPP_LT             = 3,
    MPP_GTE            = 4,
    TP_LT              = 5,
    TP_GTE             = 6,
    LVL_LT             = 7,
    LVL_GTE            = 8,
    STATUS             = 9,
    NOT_STATUS         = 10,
    STATUS_FLAG        = 11,
    HAS_TOP_ENMITY     = 12,
    NOT_HAS_TOP_ENMITY = 13,
    SC_AVAILABLE       = 14,
    NOT_SC_AVAILABLE   = 15,
    MB_AVAILABLE       = 16,
    READYING_WS        = 17,
    READYING_MS        = 18,
    READYING_JA        = 19,
    CASTING_MA         = 20,
    CASTING_DEBUFF     = 21,
    RANDOM             = 22,
    NO_SAMBA           = 23,
    NO_STORM           = 24,
    PT_HAS_TANK        = 25,
    NOT_PT_HAS_TANK    = 26,
    IS_ECOSYSTEM       = 27,
    HP_MISSING         = 28,
    CASTING_ELEMENT_MA = 29,
    CAST_ELE_MA_SELF   = 30,
    CASTING_ELE_MA_AOE = 31,
    NEED_ELE_BAREFFECT = 32,
    NO_MAX_RUNE        = 33,
    HAS_RUNES          = 34,
    LUNGE_MB_AVAILABLE = 35,
    SUB_ANIMATION      = 36,
    JA_ON_COOLDOWN     = 37,
    VAL_URIEL_CHECK    = 38,
    TIMER              = 39, -- argument in seconds
    HAS_MP             = 40, -- (XI: Forever Offline) the target has an MP pool
    HAS_MP_MPP_LT      = 41, -- (XI: Forever Offline) like MPP_LT, false without an MP pool
    HAS_MP_MPP_GTE     = 42, -- (XI: Forever Offline) like MPP_GTE, false without an MP pool
    MOD_LT             = 43, -- (XI: Forever Offline) a modifier below a number: argument = mod id + number * 65536 (e.g. Utsusemi shadows)
    ENEMY_FAMILY       = 44, -- (XI: Forever Offline, F1) the enemy is of this monster family (xi.mobFamily, e.g. GOBLIN)
    PARTY_COUNT        = 45, -- (XI: Forever Offline, F2) party members (with a status) counted: filter | number << 16 | comparison << 24
    ENEMY_COUNT        = 46, -- (XI: Forever Offline, F2) monsters fighting the party near the target counted: hp | radius << 8 | number << 16 | comparison << 24
    ERASABLE           = 47, -- (XI: Forever Offline, F20) the target has an effect Erase can remove now (Erasable flag and a duration)
    WAKE               = 48, -- (XI: Forever Offline, F18) always true: marks a "Wake to act" rule (a mate resting in a fight runs only these)
    ENEMY_ECOSYSTEM    = 49, -- (XI: Forever Offline, 2026-11-29) the enemy is of this ecosystem (xi.ecosystem, e.g. UNDEAD, AQUAN)
    OUT_OF_COMBAT      = 50, -- (XI: Forever Offline, 2026-11-29) the mate is not fighting; the rule then also runs out of combat
    ROLL_BELOW         = 51, -- (XI: Forever Offline, 2026-11-30) the roll the target's Double-Up chance is for is below a number (2-11)
    ROLL_BELOW_LUCKY   = 52, -- (XI: Forever Offline, 2026-11-30) ... below its lucky number
    ROLL_UNLUCKY       = 53, -- (XI: Forever Offline, 2026-11-30) ... on its unlucky number
    ROLL_LUCKY         = 54, -- (XI: Forever Offline, 2026-12-01) ... on its lucky number
    ROLL_NOT_LUCKY     = 55, -- (XI: Forever Offline, 2026-12-01) ... a roll that is not on its lucky number
    IN_ROLE_TANK       = 56, -- (XI: Forever Offline, 2026-12-01) the target has the party role Tank (!squad partyrole, else the main job)
    IN_ROLE_MELEE      = 57, -- (XI: Forever Offline, 2026-12-01) ... Melee
    IN_ROLE_MAGE       = 58, -- (XI: Forever Offline, 2026-12-01) ... Mage (caster)
    IN_ROLE_RANGED     = 59, -- (XI: Forever Offline, 2026-12-01) ... Ranged
    NOT_IN_ROLE_TANK   = 60, -- (XI: Forever Offline, 2026-12-01) the target is a party member without the role Tank
    NOT_IN_ROLE_MELEE  = 61, -- (XI: Forever Offline, 2026-12-01) ... without Melee
    NOT_IN_ROLE_MAGE   = 62, -- (XI: Forever Offline, 2026-12-01) ... without Mage
    NOT_IN_ROLE_RANGED = 63, -- (XI: Forever Offline, 2026-12-01) ... without Ranged
    DISPELLABLE        = 64, -- (XI: Forever Offline, 2026-12-01) the target has an effect Dispel / Finale can remove now
    IN_ROLE_HEALER     = 65, -- (XI: Forever Offline, 2026-12-03) the target has the party role Healer
    NOT_IN_ROLE_HEALER = 66, -- (XI: Forever Offline, 2026-12-03) ... without Healer
    IMMUNE_TO          = 67, -- (XI: Forever Offline, 2026-12-03) the target (a monster) is immune to it: argument xi.immunity bits
    NOT_IMMUNE_TO      = 68, -- (XI: Forever Offline, 2026-12-03) ... is not immune to it
    PHYSICAL_IMMUNE    = 69, -- (XI: Forever Offline, 2026-12-03) the target takes no physical damage
    MAGIC_IMMUNE       = 70, -- (XI: Forever Offline, 2026-12-03) the target takes no magic damage
    PHYSICAL_TAKES     = 71, -- (XI: Forever Offline, 2026-12-05) the target takes physical damage (not fully immune)
    MAGIC_TAKES        = 72, -- (XI: Forever Offline, 2026-12-05) the target takes magic damage (not fully immune)
    ALSO_OUT_OF_COMBAT = 73, -- (XI: Forever Offline, 2026-12-05) marks an "Also out of combat" rule (ooc = true): it runs between fights too
}
-- (XI: Forever Offline, F22) a condition about another subject than the rule's target: condition + subject * SUBJECT_STEP
-- (1 = the mate itself, 2 = the mate's combat target, 3 = the one that enemy attacks; squad_cond_subject.h)
ai.SUBJECT_STEP = 0x1000
ai.subject = { TARGET = 0, SELF = 1, ENEMY = 2, ENEMY_TARGET = 3 }
ai.c = ai.condition

-- Reaction
ai.reaction =
{
    ATTACK      = 0,
    RATTACK     = 1,
    MA          = 2,
    JA          = 3,
    WS          = 4,
    MS          = 5,
    ANIM_STRING = 6,
    PACT        = 7, -- (XI: Forever Offline, 2026-11-30) a Blood Pact of a squad Summoner's avatar (squad_pact_rule.h)
    ITEM        = 8, -- (XI: Forever Offline, 2026-12-03) "Use item": a squad mate uses an item on itself (squad_item_rule.lua)
}
ai.r = ai.reaction

-- Select
ai.select =
{
    HIGHEST             = 0,
    LOWEST              = 1,
    SPECIFIC            = 2,
    RANDOM              = 3,
    MB_ELEMENT          = 4, -- (XI: Forever Offline, F10) argument = the highest tier to burst with (0 = the best it has)
    SPECIAL_AYAME       = 5,
    SPECIAL_AUGUST      = 6,
    BEST_AGAINST_TARGET = 7,
    BEST_SAMBA          = 8,
    HIGHEST_WALTZ       = 9,
    ENTRUSTED           = 10,
    BEST_INDI           = 11,
    STORM_DAY           = 12,
    HELIX_DAY           = 13,
    EN_MOB_WEAKNESS     = 14,
    STORM_MOB_WEAKNESS  = 15,
    HELIX_MOB_WEAKNESS  = 16,
    DEF_BAR_ELEMENT     = 17,
    RUNE_DAY            = 18,
    RANDOM_ANIMATION    = 19,
    BEST_AOE_WEAKNESS   = 20, -- (XI: Forever Offline, 2026-11-29) the best -ga nuke of the enemy's weakest element
}
ai.s = ai.select

-- TP Move Trigger
ai.tp =
{
    ASAP            = 0,
    RANDOM          = 1,
    OPENER          = 2,
    CLOSER          = 3,    -- Will Hold TP Indefinitely to close a SC
    CLOSER_UNTIL_TP = 4,    -- Will Hold TP to close a SC until a certain threshold
    -- (XI: Forever Offline, Gambits weapon skill settings; value = the TP threshold; all release at 3000 TP)
    OPEN_AT_TP       = 5,   -- Opens at the threshold when another party member has 1000 TP to close; never closes
    CLOSE_ONLY       = 6,   -- Closes an open skillchain from 1000 TP; otherwise waits
    OPEN_CLOSE_AT_TP = 7,   -- Closes from 1000 TP; otherwise opens like OPEN_AT_TP
    AT_TP            = 8,   -- Uses its weapon skill at the threshold, closing if it can
}
