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

#include <catch2/catch_test_macros.hpp>

#include "map/ai/helpers/squad_enemy_name.h"

namespace en = squad::enemyname;

TEST_CASE("squad enemy name: every way the game writes a name is the same name", "[squad][gambits]")
{
    REQUIRE(en::HashName("Goblin_Thug") == en::HashName("GOBLIN_THUG"));
    REQUIRE(en::HashName("Goblin Thug") == en::HashName("GOBLIN_THUG"));
    REQUIRE(en::HashName("Selh'teus") == en::HashName("SELHTEUS"));
    REQUIRE(en::HashName("self-destruct_cluster_2") == en::HashName("SELF_DESTRUCT_CLUSTER_2"));
    REQUIRE(en::HashName("_Maat_ ") == en::HashName("MAAT"));
}

TEST_CASE("squad enemy name: other names are other names, and no name matches nothing", "[squad][gambits]")
{
    REQUIRE(en::HashName("Goblin_Thug") != en::HashName("Goblin_Thugs"));
    REQUIRE(en::HashName("GOBLINTHUG") != en::HashName("GOBLIN_THUG"));
    REQUIRE(en::HashName("") == 0);
    REQUIRE(en::HashName("--'") == 0);
    REQUIRE_FALSE(en::IsNamed("", 0));
    REQUIRE_FALSE(en::IsNamed("Maat", 0));
    REQUIRE(en::IsNamed("Maat", en::HashName("MAAT")));
}

TEST_CASE("squad enemy name: the number the server's Lua makes (R.nameHash, test_squad_hate_name.lua)", "[squad][gambits]")
{
    // M A = (7 * 31 + 77) * 31 + 65
    REQUIRE(en::HashName("MA") == 9179);
    REQUIRE(en::HashName("HUNDRED_FISTS") < en::HashModulus);
}

TEST_CASE("squad enemy name: the skillchain partner a rule names (2026-12-30)", "[squad][gambits]")
{
    const auto volker = en::HashName("VOLKER");
    REQUIRE(en::PartnerAnyone == 0);
    REQUIRE(en::PartnerYou == 1);
    REQUIRE(volker > en::PartnerYou);
    REQUIRE(en::HashName("YOU") > en::PartnerYou);
    // anyone: every member; you: only the player the member answers to
    REQUIRE(en::IsPartner(en::PartnerAnyone, false, "Volker", ""));
    REQUIRE(en::IsPartner(en::PartnerYou, true, "Wildthing", ""));
    REQUIRE_FALSE(en::IsPartner(en::PartnerYou, false, "Volker", ""));
    // a name: the member's own name or the one players see, however it is written
    REQUIRE(en::IsPartner(volker, false, "Volker", ""));
    REQUIRE(en::IsPartner(volker, false, "trust_17", "Volker"));
    REQUIRE_FALSE(en::IsPartner(volker, false, "Volker", "Bob")); // (a mate named Bob on the Volker template is not Volker)
    REQUIRE_FALSE(en::IsPartner(volker, true, "Wildthing", ""));
    REQUIRE_FALSE(en::IsPartner(volker, false, "Volkers", ""));
}

TEST_CASE("squad enemy name: the named member a condition is about (2026-12-31)", "[squad][gambits]")
{
    const auto kupipi = en::HashName("KUPIPI");
    REQUIRE(kupipi > en::PartnerYou);
    // no name names nobody (a partner's 0 means anyone; a condition about one member is never read on somebody else)
    REQUIRE_FALSE(en::IsNamedMember(0, false, "Kupipi", ""));
    REQUIRE_FALSE(en::IsNamedMember(0, true, "Wildthing", ""));
    // you: only the player the member answers to
    REQUIRE(en::IsNamedMember(en::PartnerYou, true, "Wildthing", ""));
    REQUIRE_FALSE(en::IsNamedMember(en::PartnerYou, false, "Kupipi", ""));
    REQUIRE_FALSE(en::IsNamedMember(en::PartnerYou, false, "You", ""));
    // a name: a character by its own name, a called squad mate (a trust) by its packet name
    REQUIRE(en::IsNamedMember(kupipi, false, "Kupipi", ""));
    REQUIRE(en::IsNamedMember(kupipi, false, "trust_12", "Kupipi"));
    REQUIRE_FALSE(en::IsNamedMember(kupipi, true, "Wildthing", ""));
    REQUIRE_FALSE(en::IsNamedMember(kupipi, false, "Kupipo", ""));
    // two mates of one job share the template's name: only the packet name decides
    REQUIRE(en::IsNamedMember(en::HashName("BOB"), false, "Kupipi", "Bob"));
    REQUIRE_FALSE(en::IsNamedMember(kupipi, false, "Kupipi", "Bob"));
    REQUIRE_FALSE(en::IsNamedMember(en::HashName("BOB"), false, "Kupipi", "Kupipi"));
}

TEST_CASE("squad enemy name: who you is for a member that is a character (2026-12-31)", "[squad][gambits]")
{
    // the player it answers to is found: that player, whatever the ids
    REQUIRE(en::WhoIsYou(true, 21, 34) == en::YouIs::Player);
    REQUIRE(en::WhoIsYou(true, 0, 34) == en::YouIs::Player);
    // it answers to nobody (the player's own character): itself
    REQUIRE(en::WhoIsYou(false, 0, 34) == en::YouIs::Self);
    REQUIRE(en::WhoIsYou(false, 34, 34) == en::YouIs::Self);
    // it answers to a player who is not there now (another zone, zoning): nobody, never the member itself
    REQUIRE(en::WhoIsYou(false, 21, 34) == en::YouIs::Nobody);
    // and with nobody as "you", a condition about You matches no member, the owner included
    REQUIRE_FALSE(en::IsNamedMember(en::PartnerYou, false, "Kupipi", ""));
}

TEST_CASE("squad enemy name: enmity in percent of the highest", "[squad][gambits]")
{
    REQUIRE(en::HatePercent(8500, 10000) == 85);
    REQUIRE(en::HatePercent(7999, 10000) == 79);
    REQUIRE(en::HatePercent(10000, 10000) == 100);
    REQUIRE(en::HatePercent(0, 10000) == 0);
    REQUIRE(en::HatePercent(0, 0) == 0);
    REQUIRE(en::HatePercent(60000, 60000) == 100);
}
