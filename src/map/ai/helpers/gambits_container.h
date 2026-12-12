/*
===========================================================================

  Copyright (c) 2025 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#pragma once

#include "common/cbasetypes.h"
#include "common/macros.h"

#include <common/types/hash_map.h>

#include "gambits_backoff.h"
#include "gambits_host.h"
#include "squad_add_target.h"

#include "ai/ai_container.h"
#include "ai/controllers/trust_controller.h"
#include "entities/char_entity.h"
#include "entities/trust_entity.h"
#include "mob_spell_container.h"
#include "status_effect.h"
#include "status_effect_container.h"

#include "data/enums/target_type.h"
#include <optional>
#include <set>
#include <utility>

class CWeaponSkill;

namespace gambits
{

enum class G_TARGET : uint16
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
    CURILLA                    = 9, // Special case for Rainemard
    PARTY_DEAD                 = 10,
    PARTY_MULTI                = 11,
    TRIGGER_SELF_ACTION_TARGET = 12,
    TRIGGER_TARGET_ACTION_SELF = 13,
    PARTY_LOWEST_HPP           = 14, // XI: Forever Offline: the living party member in range with the lowest HP% that matches
    // XI: Forever Offline (F21, 2026-11-27): the nearest awake add: a monster fighting the party that is not the party's
    // combat target, within the rule's spell reach, not reserved by another mate (squad_add_target.h)
    ENEMY_ADD                  = 15,
    // XI: Forever Offline (2026-12-03, Discord Zariyah): the party members with the role Healer (!squad partyrole, else White Mage)
    HEALER                     = 16,
};

enum class G_LOGIC : uint16
{
    AND = 0,
    OR  = 1,
};

enum class G_CONDITION : uint16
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
    TIMER              = 39, // condition_arg in seconds
    // XI: Forever Offline: MP conditions that are false for a target without an MP pool (max MP 0)
    HAS_MP             = 40,
    HAS_MP_MPP_LT      = 41,
    HAS_MP_MPP_GTE     = 42,
    // XI: Forever Offline (job expansion): a modifier of the target below a number. condition_arg = modifier id
    // (low 16 bits) | number << 16. E.g. Utsusemi shadows left (Mod::UTSUSEMI) below 2. Rule Sets may only name the
    // modifiers squad_rulesets.lua R.MODS lists (UTSUSEMI, BLINK).
    MOD_LT             = 43,
    // XI: Forever Offline (F1, 2026-11-25): the enemy is a monster of this family (condition_arg = family id, data/ecosystems.yaml,
    // xi.mobFamily: Goblin 58). The enemy is the rule's target when that is a monster, else the mate's battle target, so a rule
    // for yourself or the party can ask about the enemy ("Goblin -> Barfira"). False with no enemy.
    ENEMY_FAMILY       = 44,
    // XI: Forever Offline (F2, 2026-11-25): counts. condition_arg = filter (low 16 bits) | number << 16 (8 bits) | comparison << 24
    // (0 at least, 1 exactly, 2 at most, 3 more than, 4 fewer than: squad_threat.h CountMatches).
    // PARTY_COUNT filter: a status effect id the member has (0 = every member, 0xFFFE = asleep: Sleep, Sleep II or Lullaby).
    //   Counted: living party members (you, the party, the mates) in this zone within PartyCountReach of the mate, the mate included.
    // ENEMY_COUNT filter: HP% the monster must be above (low 8 bits, 0 = any) | radius in yalms (bits 8-15, 0 = 10) around the
    //   mate's battle target. Counted: the monsters fighting the party (squad_threat.h, CTrustController::PartyFoes), the target
    //   included; monsters that are only standing nearby are not. 0 with no enemy.
    PARTY_COUNT        = 45,
    ENEMY_COUNT        = 46,
    // XI: Forever Offline (F20, 2026-11-27): the target has an effect Erase can remove now (CStatusEffectContainer::
    // HasErasableEffect: the Erasable flag and a duration, so a permanent effect never triggers it). No argument.
    ERASABLE           = 47,
    // XI: Forever Offline (F18, 2026-11-27): always true; marks a rule "Wake to act": a mate resting in a fight runs only
    // these rules (squad.lua adds it to a Rule Set rule with wake = true). An older xi_map makes it false: the rule never runs.
    WAKE               = 48,
    // XI: Forever Offline (2026-11-29, Discord "Gambit Condition to check Ecosystem"): the enemy belongs to this ecosystem
    // (condition_arg = xi::Ecosystem, xi.ecosystem: AQUAN, UNDEAD ...). The enemy as for ENEMY_FAMILY: the rule's target when it
    // is a monster, else the mate's battle target ("Undead -> Holy Circle", "Aquan -> Barwatera"). False with no enemy.
    ENEMY_ECOSYSTEM    = 49,
    OUT_OF_COMBAT      = 50, // XI: Forever Offline (2026-11-29): the mate is not engaged; such a rule also runs in the out-of-combat pass
    // XI: Forever Offline (2026-11-30, squad Corsair Gambits): the target (the Corsair itself: Self) has a Double-Up chance and the
    // roll it is for (squad_roll_pick.h) is below a number (condition_arg 2-11), below its lucky number, or on its unlucky number.
    // "Self: Roll below 9 -> Double-Up" Double-Ups until 9 or more. False with no Double-Up chance.
    ROLL_BELOW         = 51,
    ROLL_BELOW_LUCKY   = 52,
    ROLL_UNLUCKY       = 53,
    // XI: Forever Offline (2026-12-01, Discord Syfin): the roll is / is not its lucky number ("Double-Up below 6 but stop on 4")
    ROLL_LUCKY         = 54,
    ROLL_NOT_LUCKY     = 55,
    // XI: Forever Offline (2026-12-01, Discord Neet / Jaymz): the subject has a party role (the role targets' roles: a
    // !squad partyrole setting, else the main job). With the subject "its enemy's target" (squad_cond_subject.h):
    // "Enemy | Its enemy's target: is a Mage -> Provoke".
    IN_ROLE_TANK       = 56,
    IN_ROLE_MELEE      = 57,
    IN_ROLE_MAGE       = 58,
    IN_ROLE_RANGED     = 59,
    // XI: Forever Offline (2026-12-01, the owner) the subject is a party member WITHOUT that role ("Its enemy's target is not a
    // Tank -> Provoke"). False on a monster, as the roles above.
    NOT_IN_ROLE_TANK   = 60,
    NOT_IN_ROLE_MELEE  = 61,
    NOT_IN_ROLE_MAGE   = 62,
    NOT_IN_ROLE_RANGED = 63,
    // XI: Forever Offline (2026-12-01, the owner) the target has an effect Dispel / Finale can remove now (HasDispelableEffect:
    // the Dispelable flag and a duration), the counterpart of ERASABLE. No argument. "Its enemy: has a dispellable buff".
    DISPELLABLE        = 64,
    // XI: Forever Offline (2026-12-03) the role Healer, as IN_ROLE_* / NOT_IN_ROLE_* above
    IN_ROLE_HEALER     = 65,
    NOT_IN_ROLE_HEALER = 66,
    // XI: Forever Offline (2026-12-03, Discord Jaymz; S4) the subject (a monster) cannot be given this effect: argument = the
    // effect id (xi::StatusEffect), read from its immunities (the IMMUNITY flags) and resistance-to-effect mods. "Its enemy:
    // is immune to Slow". NOT_IMMUNE_TO is the opposite. PHYSICAL_IMMUNE / MAGIC_IMMUNE: it takes no physical / magic damage.
    IMMUNE_TO          = 67,
    NOT_IMMUNE_TO      = 68,
    PHYSICAL_IMMUNE    = 69,
    MAGIC_IMMUNE       = 70,
    // XI: Forever Offline (2026-12-05, Discord Jaymz: "I expected takes magic dmg / is magic immune") the opposites: the subject
    // (a monster) takes physical / magic damage (it is not fully immune to it; a party member: always)
    PHYSICAL_TAKES     = 71,
    MAGIC_TAKES        = 72,
    // XI: Forever Offline (2026-12-05, Discord Tetsu / Akiraheaven) the mark of an "Also out of combat" rule (the editor's
    // checkbox, Rule Set ooc = true): the rule runs in fights as before and also in the out-of-combat pass, as an
    // OUT_OF_COMBAT rule does there. True in a fight; between fights false only while the squad is still coming out.
    ALSO_OUT_OF_COMBAT = 73,
    // XI: Forever Offline (2026-12-06, the owner: Stock DRK "Drain, not on undead") the enemy is NOT of this ecosystem, the
    // opposite of ENEMY_ECOSYSTEM (the same enemy). False with no enemy, as ENEMY_ECOSYSTEM.
    NOT_ENEMY_ECOSYSTEM = 74,
    // XI: Forever Offline (Gambits-only plan, phase 2c: pets as Rule Set rows) the target (the mate itself: Self) has / has no
    // living pet out (jug pet, wyvern, avatar, automaton). "Self: has no pet -> Call".
    HAS_PET     = 75,
    NOT_HAS_PET = 76,
    // ... its pet is / is not fighting the enemy the target fights. NOT_ is true only with a pet out and an enemy to send it
    // at ("Self: its pet is not on its enemy -> Fight"); both are false without a pet or without an enemy.
    PET_FIGHTS_ENEMY     = 77,
    NOT_PET_FIGHTS_ENEMY = 78,
    // XI: Forever Offline (Gambits-only plan, phase 2b: weapon skills as Rule Set rows) another party member is ready to close
    // a skillchain this member opens now (PotentialCloserReady: alive, near the enemy, 1000 TP, and weapon skill rules or a
    // setting that closes; a player counts with the TP). "Self: TP >= 1000 + a partner can close -> Weapon skill".
    SC_PARTNER_READY = 79,
    // XI: Forever Offline (Gambits-only plan: ranged attacks as a Stock row) this member stands farther from its enemy than
    // its melee reach / within it. Both false without an enemy. "Enemy: I am out of melee reach -> Ranged attack" (a mate set
    // to a range with a bow shoots; one that fights up close does not).
    NOT_IN_MELEE_REACH = 80,
    IN_MELEE_REACH     = 81,
    // XI: Forever Offline (2026-12-08, Discord blitz: "refresh a buff before it wears off") always true: it marks a "Refresh
    // early" rule (Rule Set early = true). On such a rule a NOT_STATUS condition is also true when the effect is on but runs
    // out within the cast time of the rule's spell + 2 s, so a song, roll or Haste is renewed before it drops.
    REFRESH_EARLY = 82,
    // XI: Forever Offline (2026-12-10, Discord Phenomffxi "Gambit - Enemy 2hr") the subject has the effect of a 2-hour ability on
    // (Mighty Strikes, Hundred Fists, Manafont, Chainspell, Perfect Dodge, Invincible, Blood Weapon, Soul Voice, Eagle Eye
    // Shot, Meikyo Shisui, Astral Flow, Spirit Surge, Azure Lore, Overdrive, Trance): "Enemy: is under a 2-hour -> Stun".
    UNDER_TWO_HOUR = 83,
    // XI: Forever Offline (2026-12-10, Discord arioch "Gambits for weakness types") the subject (a monster) takes more / less
    // of a damage type than normal; argument = squad::weakness::Type (1 slashing ... 13 dark). From its family's data (the
    // *_SDT mods, UDMGMAGIC, and the elemental resistance rank). Not a monster: both false.
    WEAK_TO    = 84,
    RESISTS_TO = 85,
};

enum class G_REACTION : uint16
{
    ATTACK      = 0,
    RATTACK     = 1,
    MA          = 2,
    JA          = 3,
    WS          = 4,
    MS          = 5,
    ANIM_STRING = 6,
    // XI: Forever Offline (2026-11-30, Rule Set pact rules): a Blood Pact. The squad Summoner's avatar uses it, not the mate: the
    // engine asks squad_summoner.lua (listener SQUAD_PACT_REQUEST), which summons / switches / waits as needed (squad_pact_rule.h)
    PACT = 7,
    // XI: Forever Offline (2026-12-03, squad bags step 5, D14): "Use item" - a squad mate uses an item on itself (a medicine,
    // a juice). argument = the item id. The engine asks squad_item_rule.lua (listener SQUAD_ITEM_REQUEST), which takes it out
    // of the mate's bag (level 3) or what was traded to it (levels 1-2) and answers in SQUAD_ITEM_USED.
    ITEM = 8,
    // XI: Forever Offline (Gambits-only plan, phase 2c): a pet command of a squad mate (argument: 1 call, 2 fight, 3 heel,
    // 4 reward, 5 repair, 6 release, 7 maneuver). Squad pets are the squad's own (SquadSpawnPet), not the job abilities, so the
    // engine asks squad_pet_rule.lua (listener SQUAD_PET_REQUEST), which carries it out by the game's rules (a jug from the
    // bag, the automaton's build, recasts) and answers in SQUAD_PET_DONE.
    PET = 9,
};

enum class G_SELECT : uint16
{
    HIGHEST             = 0,
    LOWEST              = 1,
    SPECIFIC            = 2,
    RANDOM              = 3,
    MB_ELEMENT          = 4,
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
    BEST_AOE_WEAKNESS   = 20, // XI: Forever Offline (2026-11-29): the best -ga nuke of the enemy's weakest element (BestAoeAgainstWeakness)
    SQUAD_PICK          = 21, // XI: Forever Offline (2026-12-09): Lua picks the spell when the rule fires (SquadPickSpell; squad_smart.lua)
};

enum class G_TP_TRIGGER : uint16
{
    ASAP            = 0,
    RANDOM          = 1,
    OPENER          = 2,
    CLOSER          = 3, // Will Hold TP Indefinitely to close a SC
    CLOSER_UNTIL_TP = 4, // Will Hold TP to close a SC until a certain threshold
    // XI: Forever Offline (Gambits weapon skill settings). tp_value = the threshold (1000-3000). At 3000 TP each of these
    // always uses a weapon skill (the engine's forced release), falling back to the opening pick when nothing closes.
    OPEN_AT_TP       = 5, // Opens only: own TP >= value, no skillchain effect on the target, another party member ready to close
    CLOSE_ONLY       = 6, // Closes only: an open skillchain window, from 1000 TP (value not used); otherwise waits
    OPEN_CLOSE_AT_TP = 7, // Closes a window from 1000 TP; otherwise opens like OPEN_AT_TP
    AT_TP            = 8, // Own TP >= value, whatever the others do: closes a window if it can, otherwise still uses its skill
};

struct Predicate_t
{
    G_CONDITION condition{};
    uint32      condition_arg;

    Predicate_t()
    : condition_arg(0)
    {
    }

    Predicate_t(G_CONDITION _condition, uint32 _condition_arg)
    : condition(_condition)
    , condition_arg(_condition_arg)
    {
    }

    auto parseInput(const std::string& key, uint32 value) -> bool
    {
        if (key.compare("condition") == 0)
        {
            condition = static_cast<G_CONDITION>(value);
        }
        else if (key.compare("argument") == 0)
        {
            condition_arg = value;
        }
        else
        {
            // TODO: Log error
            return false;
        }
        return true;
    }
};

struct PredicateGroup_t
{
    G_LOGIC                  logic;
    std::vector<Predicate_t> predicates;

    PredicateGroup_t(G_LOGIC _logic, std::vector<Predicate_t> _predicates)
    : logic(_logic)
    , predicates(std::move(_predicates))
    {
    }
};

struct Action_t
{
    G_REACTION reaction;
    G_SELECT   select;
    uint32     select_arg = 0;

    Action_t(G_REACTION reaction, G_SELECT select, uint32 select_arg)
    : reaction(reaction)
    , select(select)
    , select_arg(select_arg)
    {
    }

    auto parseInput(const std::string& key, uint32 value) -> bool
    {
        if (key.compare("reaction") == 0)
        {
            reaction = static_cast<G_REACTION>(value);
        }
        else if (key.compare("select") == 0)
        {
            select = static_cast<G_SELECT>(value);
        }
        else if (key.compare("argument") == 0)
        {
            select_arg = value;
        }
        else
        {
            // TODO: Log error
            return false;
        }
        return true;
    }
};

struct Gambit_t
{
    std::vector<PredicateGroup_t> predicate_groups;
    std::vector<Action_t>         actions;
    G_TARGET                      target_selector{};
    uint16                        retry_delay;
    timer::time_point             last_used;
    std::string                   identifier;
    // XI: Forever Offline (Gambits 0.3.3, Bard role targeting): for a TANK / MELEE / CASTER / RANGED target, more roles
    // that also qualify (OR) and roles that never do (any of them excludes; exclusion wins). Bits: 1 tank, 2 melee,
    // 4 caster, 8 ranged. 0 / 0 = the target's own role only, as before. Set by AddGambit from the target argument's
    // high byte (squad Rule Sets: target | include << 8 | exclude << 12).
    uint8                         role_include{ 0 };
    uint8                         role_exclude{ 0 };

    Gambit_t()
    : retry_delay(0)
    {
    }
};

// TODO
struct Chain_t
{
    std::vector<Gambit_t> gambits;

    Chain_t() = default;
};

// TODO: smaller types, make less bad.
struct TrustSkill_t
{
    G_REACTION     skill_type{};
    uint32         skill_id;
    uint8          primary;
    uint8          secondary;
    uint8          tertiary;
    xi::TargetType valid_targets{};

    TrustSkill_t()
    : skill_id(0)
    , primary(0)
    , secondary(0)
    , tertiary(0)
    {
    }

    TrustSkill_t(G_REACTION _skill_type, uint32 _skill_id, uint8 _primary, uint8 _secondary, uint8 _tertiary, xi::TargetType _valid_targets)
    : skill_type(_skill_type)
    , skill_id(_skill_id)
    , primary(_primary)
    , secondary(_secondary)
    , tertiary(_tertiary)
    , valid_targets(_valid_targets)
    {
    }
};

class CGambitsContainer
{
public:
    CGambitsContainer(CTrustEntity* trust)
    : POwner(trust)
    , m_Host(MakeTrustHost(trust))
    {
    }

    // XI: Forever Offline (unified gambits): the same engine for another kind of owner (a character, gambits_host.h)
    CGambitsContainer(CBattleEntity* owner, std::unique_ptr<IGambitsHost> host)
    : POwner(owner)
    , m_Host(std::move(host))
    {
    }

    ~CGambitsContainer() = default;

    DISALLOW_COPY_AND_MOVE(CGambitsContainer);

    auto NewGambitIdentifier(const Gambit_t& gambit) const -> std::string;
    auto AddGambit(const Gambit_t& gambit) -> std::string;
    void RemoveGambit(const std::string& id);
    void RemoveAllGambits();
    // supportOnly (XI: Forever Offline, B3b): out of combat, only the support rules (gambits_support.h)
    // wakeOnly (F18): resting in a fight, only the rules marked "Wake to act" (G_CONDITION::WAKE); one that acts stands the mate up for that action only
    auto Tick(timer::time_point tick, bool supportOnly = false, bool wakeOnly = false) -> Task<void>;

    // XI: Forever Offline (unified gambits): the host's start of a tick (a character reads its spells and weapon skills again)
    void BeginHostTick()
    {
        m_Host->BeginTick(*this);
    }

    // XI: Forever Offline (unified gambits): the real player the owner answers to (a trust's master)
    auto Master() const -> CCharEntity*
    {
        return m_Host->Master();
    }
    // XI: Forever Offline (2026-12-09, Discord Jaymz): the owner's side is in a fight: the owner, the player, a party member
    // or one of the player's mates is engaged (OUT_OF_COMBAT / ALSO_OUT_OF_COMBAT read it; before, only owner and player)
    auto PartyFighting() const -> bool;
    // XI: Forever Offline (2026-12-10, Discord Jaymz "out of combat gambits fire in town"): the owner stands in a town (a zone
    // whose type has City: no fights there), so OUT_OF_COMBAT and ALSO_OUT_OF_COMBAT are false between fights
    auto InTown() const -> bool;
    // XI: Forever Offline (2026-12-09, Discord Jaymz): the target's skillchain effect is under 3 s old, so a squad mate's weapon
    // skill now would open anew instead of closing or continuing it (it waits)
    auto SkillchainTooFresh(const CBattleEntity* PTarget) const -> bool;
    // XI: Forever Offline (2026-12-03, Discord Kupo Nut): a mate resting in a fight is disengaged, so it has no battle target and a
    // "Wake to act" rule against the enemy (a nuke) never found one. The controller puts the fight's monster here for the wake pass.
    CBattleEntity* WakeTarget = nullptr;
    // XI: Forever Offline (2026-12-03): the player has not stood still long enough: "Out of combat" rules wait (set by the controller)
    bool MasterMoving = false;
    // XI: Forever Offline (2026-12-05, Discord Art-Machine: "check position, adjust" between actions): a squad mate that keeps a
    // distance (or a chosen position) is still walking to its spot in this fight; until it is there only the support rules
    // (cures, -na, Raise, status fixes) act. Set by the controller every combat tick.
    bool OutOfPlace = false;

    // XI: Forever Offline (Gambits-only plan, phase 2b): the rules hold a weapon skill row (G_REACTION::WS). Then the rules
    // decide when a weapon skill is used: the automatic one before the rules (tp_trigger) is not tried.
    auto HasWeaponSkillRules() const -> bool;
    // (2026-12-08, the owner: "Y having TP must not make X open") one of those rows closes: it asks for an open skillchain
    // (SC_AVAILABLE). Only such a member is a partner for another member's opening (PotentialCloserReady).
    auto HasClosingWeaponSkillRule() const -> bool;
    // (2026-12-08, audit P2) both answers are worked out once per rule list (they were a walk through the list at every
    // call, several times a rules pass and once per party member for "a partner is ready"): bit 0 a weapon skill row,
    // bit 1 one that closes; -1 = not worked out since the list last changed (AddGambit, RemoveGambit, RemoveAllGambits)
    auto WsRuleFlags() const -> int8;
    mutable int8 m_wsRuleFlags{ -1 };
    // XI: Forever Offline (owner, 2026-12-07: weapon skills only by rules) true when this member's weapon skills come only from
    // its rules: it has weapon skill rows, or its Rule Set was applied as "rules only" (local var SQUAD_WS_BYRULES, squad.lua)
    auto WeaponSkillsByRules() const -> bool;

    // TODO: make private
    std::vector<TrustSkill_t> tp_skills;
    G_TP_TRIGGER              tp_trigger{};
    G_SELECT                  tp_select{};
    uint16                    tp_value{};

private:
    auto InRole(const CBattleEntity* PMember, uint8 bit) const -> bool; // XI: Forever Offline: role bit 1 tank, 2 melee, 4 caster, 8 ranged
    auto CheckTrigger(const CBattleEntity* triggerTarget, const Gambit_t& gambit, size_t predicateGroupIndex, PredicateGroup_t& predicateGroup) -> bool;
    auto TryTrustSkill(bool dryRun = false) -> bool;                            // (dryRun: XI: Forever Offline, gambits_sata.h)
    auto TrySettingsTrustSkill(CBattleEntity* target, bool dryRun = false) -> bool; // the OPEN_AT_TP .. AT_TP triggers
    // XI: Forever Offline (Gambits-only plan, phase 2b): a weapon skill as a Rule Set row (G_REACTION::WS)
    auto TryRuleWeaponSkill(const Action_t& action, bool dryRun = false, bool ignoreHold = false) -> bool;
    auto RequestRuleAmmo(uint32 itemId) -> bool; // (Squadmates V2) the ammunition a ranged attack rule names is on (0 = the usual one)
    // XI: Forever Offline (owner, 2026-12-07: a squad Thief's Sneak / Trick Attack with a rule weapon skill) the squad SA/TA
    // pairing (gambits_sata.h) for a member whose weapon skills come by rules:
    //   GambitConditionsHold  the conditions of one rule hold now for its own target (Self, or the member's enemy)
    //   RuleWeaponSkillNow    the first weapon skill rule, in order, whose wait is over and whose conditions hold: would it
    //                         go now (fire = false), or use it (fire = true; the rule's wait starts)
    //   AbilityRuleHolds      a rule that uses this job ability has its conditions met now
    auto GambitConditionsHold(Gambit_t& gambit) -> bool;
    // XI: Forever Offline (2026-12-08, "Refresh early"): how long before a buff runs out a rule marked REFRESH_EARLY may renew
    // it - the cast time of the rule's spell (the one it names, or the best of its family now) + 2 s; nothing for a rule
    // without the mark
    auto RefreshEarlyWindow(const Gambit_t& gambit) -> std::optional<timer::duration>;
    auto RuleWeaponSkillNow(bool fire) -> bool;
    auto AbilityRuleHolds(uint16 abilityId) -> bool;
    auto TpRuleReady(timer::time_point tick) -> bool;                           // XI: Forever Offline (2026-12-04, squad_tp_rule.h)
    auto WeaponSkillWouldFire() -> bool;                                        // XI: Forever Offline: squad SA/TA pairing
    auto CloserOpening(const CBattleEntity* target) const -> std::optional<std::pair<int64, int64>>; // (option B) ms since, duration
    auto PotentialCloserReady(const CBattleEntity* target) const -> bool;
    auto InWeaponSkillRange(const CWeaponSkill* PWeaponSkill, const CBattleEntity* target) const -> bool;
    // (2026-12-05, Discord Jaymz; the owner: option 1) false for an area weapon skill: never chosen by itself (one picked by
    // the player, the only one in the list, is always allowed); (2026-12-06, Discord Rysan) out of melee reach, also false for
    // a melee weapon's weapon skill when the list has ranged ones (bow, gun, throwing)
    auto AreaWeaponSkillOk(const TrustSkill_t& skill, const CBattleEntity* target) const -> bool;
    auto OpeningWeaponSkill(const CBattleEntity* target) const -> Maybe<TrustSkill_t>; // the last allowed one, or none
    auto PartyHasHealer() -> bool;
    // XI: Forever Offline (2026-12-03): another squad mate of the party, alive and near, knows a higher Protectra / Shellra than spellId
    auto HigherAreaBuffElsewhere(xi::Spell spellId) const -> bool;
    // XI: Forever Offline (2026-12-03): no camp, or PEntity is inside the camp's fight reach (IN_CAMP, the add targets)
    auto InCampOrRoaming(const CBattleEntity* PEntity) const -> bool;
    auto PartyHasTank() -> bool;
    auto BestBurstSpell(CBattleEntity* target, uint32 maxTier = 0) -> Maybe<xi::Spell>; // XI: Forever Offline (job expansion): MB_ELEMENT; (F10) tier cap
    auto BestAoeAgainstWeakness(CBattleEntity* target) -> Maybe<xi::Spell>;             // XI: Forever Offline (2026-11-29): G_SELECT::BEST_AOE_WEAKNESS
    // XI: Forever Offline (F21, 2026-11-27): the add for an ENEMY_ADD rule (squad_add_target.h), or nullptr
    auto PickAdds(float reach, bool allowAsleep = false, bool ignoreHolds = false) -> std::vector<CBattleEntity*>; // eligible adds, nearest first
    HashMap<uint32, squad::addtarget::Tries> m_AddTries;        // (F21) this caster's tries per add (the resist backoff)
    auto EstimatedCastTime(CSpell* PSpell) const -> timer::duration;
    // XI: Forever Offline (2026-12-09, Discord blitz): "Cure to fit" and "Remove ailment". Asks Lua (xi.squad.smartSpell,
    // squad_smart.lua) for the candidates in order and returns the first one this member can cast now, or nothing
    auto SquadPickSpell(CBattleEntity* target, uint32 arg) -> Maybe<xi::Spell>;
    auto HoldWeaponSkill(CBattleEntity* target) -> bool; // XI: Forever Offline (job expansion): squad SA/TA before a WS
    // XI: Forever Offline (2026-11-23, final batch, gambits_sata.h)
    auto SataOpeningStart(const CBattleEntity* target) const -> std::optional<timer::time_point>; // a tier-0 opening's start
    auto TryUseSataWhenReady(timer::time_point tick, bool busy) -> bool;                       // I-B
    auto SataAbilityEndsThisTick(timer::time_point tick) const -> bool;                        // I-C
    void WithdrawSataAfterWeaponSkill(const CBattleEntity* target);                            // R
    // (2026-12-08) Sneak Attack + Trick Attack together, and no swing between a paired ability and its weapon skill
    auto TryStackSata(timer::time_point tick) -> bool;
    void PauseAttacksForSata(timer::time_point tick);
    void ResumeAttacksAfterSata(timer::time_point tick);
    // XI: Forever Offline (2026-11-30, squad_reaction.h): the mate's target is casting / readying a move / using an ability
    // and the mate has a rule that reacts to that: run the rules on this tick (every tick until the mate acts), not at the
    // next 2-3 s pass. busy: the mate is in an action state now
    auto ReactionPassDue(bool busy) -> bool;

    // XI: Forever Offline (unified gambits): the owner's spells (a trust's mob spell list, a character's learned spells)
    auto Spells() const -> CMobSpellContainer*
    {
        return m_Host->Spells();
    }

    CBattleEntity*                POwner;
    std::unique_ptr<IGambitsHost> m_Host; // XI: Forever Offline (unified gambits): who the owner answers to, its spells, its actions
    timer::time_point             m_lastAction;
    std::vector<Gambit_t> gambits;
    uintptr_t             m_reactionKey{ 0 }; // (the enemy action an early pass was already run for)

    // XI: Forever Offline (2026-11-23, gambits_sata.h): a paired Sneak/Trick Attack was used; until m_sataFollowUpUntil the
    // weapon skill is tried on every tick
    bool              m_sataFollowUp{ false };
    timer::time_point m_sataFollowUpUntil{};
    // (option B) the opening (its start) for which an open window was already held one pass: never held twice
    timer::time_point m_sataHeldOpening{};
    // (final batch) the request the rule's gate made: its ability, the opening (start) it was made for, and whether it was the
    // first action-taking rule of that pass (no earlier rule acted). I-B completes only such a request, for that opening.
    uint16            m_sataReqAbility{ 0 };
    timer::time_point m_sataReqOpening{};
    bool              m_sataReqClean{ false };
    // (final batch, I-C) the paired ability that was used and when (taken right after the use: at or after the state's entry)
    uint16            m_sataUsedAbility{ 0 };
    timer::time_point m_sataUsedAt{};
    // (2026-12-08) the other of the two was tried for this weapon skill; the normal attacks are paused (what they were
    // before, and the latest moment they come back)
    bool              m_sataStackTried{ false };
    bool              m_sataPaused{ false };
    bool              m_sataPausedWas{ true };
    timer::time_point m_sataPauseUntil{};

    HashMap<std::string, timer::time_point> m_timerConditionLastTrigger;

    // XI: Forever Offline: area rules that keep acting on a member they do not reach rest for a while (gambits_backoff.h)
    backoff::Guard m_AreaGuard;

    std::set<xi::Job> melee_jobs = {
        xi::Job::WAR,
        xi::Job::MNK,
        xi::Job::THF,
        xi::Job::PLD,
        xi::Job::DRK,
        xi::Job::BST,
        xi::Job::SAM,
        xi::Job::NIN,
        xi::Job::DRG,
        xi::Job::BLU,
        xi::Job::PUP,
        xi::Job::DNC,
        xi::Job::RUN,
    };

    std::set<xi::Job> caster_jobs = {
        xi::Job::WHM,
        xi::Job::BLM,
        xi::Job::RDM,
        xi::Job::BRD,
        xi::Job::SMN,
        xi::Job::BLU,
        xi::Job::SCH,
        xi::Job::GEO,
        xi::Job::RUN,
    };
};

} // namespace gambits
