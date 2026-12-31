/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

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

#include <algorithm>
#include <cstdint>
#include <string_view>

// XI: Forever Offline (2026-12-13): the numbers behind the conditions HATE_LT / HATE_GTE, ENEMY_NAMED / NOT_ENEMY_NAMED and
// ENEMY_MOVE (gambits_container.cpp). Free of engine types so it can be unit tested on its own
// (src/test/tests/squad_enemy_name_tests.cpp).
namespace squad::enemyname
{

// A condition's argument is one number, so a name travels as a hash of its plain form: capitals and digits, every run of
// other characters one "_", apostrophes left out. "Selh'teus" = SELHTEUS, "Goblin Thug" = Goblin_Thug = GOBLIN_THUG.
// squad_rulesets.lua R.nameHash makes the same number: change both or neither.
constexpr uint64_t HashModulus = 2147483647; // (2^31 - 1: the number fits a signed 32-bit value and a Lua number)

constexpr auto HashName(const std::string_view name) -> uint32_t
{
    uint64_t hash    = 7;
    bool     any     = false;
    bool     pending = false;
    for (const char raw : name)
    {
        if (raw == '\'')
        {
            continue;
        }

        const char c    = (raw >= 'a' && raw <= 'z') ? static_cast<char>(raw - 'a' + 'A') : raw;
        const bool word = (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
        if (!word)
        {
            pending = any;
            continue;
        }

        if (pending)
        {
            hash    = (hash * 31 + static_cast<uint64_t>('_')) % HashModulus;
            pending = false;
        }

        hash = (hash * 31 + static_cast<uint64_t>(c)) % HashModulus;
        any  = true;
    }

    return any ? static_cast<uint32_t>(hash) : 0;
}

// is this one of the names the rule means (0 = no name: never)
constexpr auto IsNamed(const std::string_view name, const uint32_t wanted) -> bool
{
    return wanted != 0 && HashName(name) == wanted;
}

// XI: Forever Offline (2026-12-30, Discord Yurial: "skillchain with me, not with each other") the partner a rule's condition
// SC_PARTNER_READY names, as its argument: 0 = anyone (as before), PartnerYou = the player the member answers to, any other
// number = the hash of a member's name (a squad mate's). squad_rulesets.lua R.partnerArg makes the same numbers.
inline constexpr uint32_t PartnerAnyone = 0;
inline constexpr uint32_t PartnerYou    = 1;

// is this member the partner the rule names? isMaster: the member is the player the owner answers to
constexpr auto IsPartner(const uint32_t wanted, const bool isMaster, const std::string_view name, const std::string_view packetName) -> bool
{
    if (wanted == PartnerAnyone)
    {
        return true;
    }

    if (wanted == PartnerYou)
    {
        return isMaster;
    }

    // (review) a called squad mate is a trust: its own name is the packet name (renameEntity), while "name" is the template's,
    // which every mate of that job shares. So the packet name decides when there is one
    return IsNamed(packetName.empty() ? name : packetName, wanted);
}

// XI: Forever Offline (2026-12-31, the owner: "Kupipi: MP below 35%") is this member the one a condition names as its
// subject (squad_cond_subject.h Subject::Member)? The same numbers as the partner's, but no name names NOBODY: a rule about
// one member must never be read on somebody else. squad_rulesets.lua R.memberArg makes the numbers.
constexpr auto IsNamedMember(const uint32_t wanted, const bool isMaster, const std::string_view name, const std::string_view packetName) -> bool
{
    return wanted != PartnerAnyone && IsPartner(wanted, isMaster, name, packetName);
}

// XI: Forever Offline (2026-12-31, review) who "you" is for a member that is a character (a New mate's body, a bot, the
// player's own character). Such a member's Master() gives the member ITSELF while its player is not found (the player is in
// another zone, or zoning), which is right for its other callers but would make "You: HP below 50%" read the member.
//   Player - the player it answers to was found (in its party or alliance, in its zone)
//   Self   - it answers to nobody: the player's own character (no leader id, or its own). There "you" is that character
//   Nobody - it answers to a player who is not there now: "you" names nobody, the condition is false
enum class YouIs : uint8_t
{
    Nobody,
    Self,
    Player,
};

constexpr auto WhoIsYou(const bool playerFound, const uint32_t leaderId, const uint32_t ownId) -> YouIs
{
    if (playerFound)
    {
        return YouIs::Player;
    }

    return (leaderId == 0 || leaderId == ownId) ? YouIs::Self : YouIs::Nobody;
}

// a member's enmity in percent of the highest on that monster's list (100 = it has the most; nobody has any: 0)
constexpr auto HatePercent(const int64_t mine, const int64_t highest) -> int32_t
{
    if (highest <= 0 || mine <= 0)
    {
        return 0;
    }

    return static_cast<int32_t>(std::min<int64_t>(100, mine * 100 / highest));
}

} // namespace squad::enemyname
