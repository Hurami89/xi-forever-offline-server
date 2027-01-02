/*
===========================================================================

  XI: Forever Offline (F22, 2026-11-27): who a Gambits condition is about.

  A rule's conditions used to be read on the rule's target only (the enemy for a nuke, the member for a cure). F22 lets
  each condition read another subject:
    Target - the rule's target, as before (the value 0, so every condition written before F22 keeps its meaning);
    Self   - the mate acting ("my MP at least 30%");
    Enemy  - the mate's current combat target ("the enemy's HP below 50%" in a rule for the party).
  The subject travels in the condition id's high bits (Lua: condition + subject * SubjectStep), so the engine's tables,
  the AddGambit call and the saved Rule Sets keep their shape. An older xi_map does not know such an id: its CheckTrigger
  default case makes the condition false, so a rule with one never runs there (it does not run without it).

===========================================================================
*/

#pragma once

#include <cstdint>

namespace squad::condsubject
{

enum class Subject : uint16_t
{
    Target = 0,
    Self   = 1,
    Enemy  = 2,
    // (2026-12-01, Discord Neet / Jaymz) the one the mate's enemy is attacking (the enemy's battle target):
    // "Its enemy's target: is a Mage -> Provoke". An older xi_map treats 3 as unknown: the condition is false.
    EnemyTarget = 3,
    // (Gambits-only plan, phase 2c) the mate's own pet (jug pet, wyvern, avatar, automaton): "Its pet: HP below 50% -> Reward".
    // No pet out: the condition is false. An older xi_map treats 4 as unknown: the condition is false.
    Pet = 4,
    // (2026-12-30, Discord Yurial: "Healer's MP below 35%") a party role: the condition holds when ANY living member of the
    // mate's own party with that role meets it, the mate itself included; nobody with the role: false. The roles are the role
    // targets' (squad_party_role.h: a !squad partyrole setting, else the main job). The action still goes on the rule's own
    // target. An older xi_map treats 5 and up as unknown: the condition is false.
    RoleTank   = 5,
    RoleHealer = 6,
    RoleMelee  = 7,
    RoleMage   = 8,
    RoleRanged = 9,
    // (2026-12-31, the owner: "Kupipi: MP below 35% -> Convert") one named member of the squad: the player ("you") or a member
    // by name. Which one travels beside the condition as its third number (Predicate_t::subject_arg: 1 = the player, else the
    // hash of the member's plain name, squad_enemy_name.h IsNamedMember). The condition is read on that member; nobody of
    // that name in the alliance, or the member dead or in another zone: false (never somebody else). The action still goes
    // on the rule's own target. An older xi_map treats 10 as unknown: the condition is false.
    Member = 10,
};

inline constexpr uint16_t SubjectStep = 0x1000; // condition id + subject * SubjectStep
inline constexpr uint16_t BaseMask    = 0x0FFF;

constexpr auto BaseOf(uint16_t raw) -> uint16_t
{
    return static_cast<uint16_t>(raw & BaseMask);
}

constexpr auto SubjectOf(uint16_t raw) -> Subject
{
    const auto s = static_cast<uint16_t>(raw / SubjectStep);
    return s <= static_cast<uint16_t>(Subject::Member) ? static_cast<Subject>(s) : Subject::Target;
}

// true for a subject bit pattern this engine does not know (11 and up): such a condition is false
constexpr auto UnknownSubject(uint16_t raw) -> bool
{
    return raw / SubjectStep > static_cast<uint16_t>(Subject::Member);
}

// (2026-12-30) the party role bit of a role subject (squad_party_role.h: 1 Tank, 2 Melee, 4 Mage, 8 Ranged, 16 Healer); 0 for
// any other subject
constexpr auto RoleBitOf(Subject subject) -> uint8_t
{
    switch (subject)
    {
        case Subject::RoleTank:
            return 1;
        case Subject::RoleHealer:
            return 16;
        case Subject::RoleMelee:
            return 2;
        case Subject::RoleMage:
            return 4;
        case Subject::RoleRanged:
            return 8;
        default:
            return 0;
    }
}

constexpr auto Encode(uint16_t base, Subject subject) -> uint16_t
{
    return static_cast<uint16_t>(BaseOf(base) + static_cast<uint16_t>(subject) * SubjectStep);
}

inline constexpr int MaxConditions = 4; // conditions per Rule Set rule (all AND)

} // namespace squad::condsubject
