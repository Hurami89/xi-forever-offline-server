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

#include <common/scheduler/scheduler.h>

#include <map/entities/char_entity.h>
#include <map/map_session.h>
#include <map/map_session_container.h>
#include <map/utils/hardcoreutils.h>

#include <catch2/catch_test_macros.hpp>

namespace
{

// Above every real and test char id
constexpr auto kCharId = 4000000000U;

} // namespace

TEST_CASE("Releasing a char closes its pending session", "[map][session]")
{
    auto scheduler = Scheduler(1);
    auto sessions  = MapSessionContainer(scheduler);

    REQUIRE(sessions.createPendingSession(kCharId) != nullptr);

    sessions.releaseCharacter(kCharId);

    CHECK(sessions.getPendingSessionByCharId(kCharId) == nullptr);
}

TEST_CASE("Releasing a char closes only a session that is zoning out", "[map][session]")
{
    auto scheduler = Scheduler(1);
    auto sessions  = MapSessionContainer(scheduler);

    auto* session   = sessions.createSession(IPP(kCharId, 1));
    session->charID = kCharId;

    session->blowfish.status = BLOWFISH_ACCEPTED;
    sessions.releaseCharacter(kCharId);
    CHECK(sessions.getSessionByCharId(kCharId) == session);

    session->blowfish.status = BLOWFISH_PENDING_ZONE;
    sessions.releaseCharacter(kCharId);
    CHECK(sessions.getSessionByCharId(kCharId) == nullptr);
}

TEST_CASE("Client sync wraps from 65535 to 1", "[map][session]")
{
    CHECK(isNewerSync(1, 65535));
    CHECK(isNewerSync(2, 65535));
    CHECK_FALSE(isNewerSync(65535, 1));
    CHECK_FALSE(isNewerSync(65535, 65535));
}

TEST_CASE("Solo pause requires a settled human network session", "[map][session][pause]")
{
    auto scheduler = Scheduler(1);
    auto sessions  = MapSessionContainer(scheduler);
    CHECK(sessions.soloPauseSession() == nullptr);

    auto* session            = sessions.createSession(IPP(str2ip("127.0.0.1"), 12345));
    session->PChar           = std::make_unique<CCharEntity>();
    session->PChar->PSession = session;
    session->PChar->id = session->charID = kCharId;
    session->PChar->accid = session->accountID = 20000000;
    session->blowfish.status                   = BLOWFISH_ACCEPTED;
    CHECK(sessions.soloPauseSession() == nullptr);
    session->hasSentGameOk = true;
    REQUIRE(sessions.soloPauseSession() == session);

    SECTION("a pending login")
    {
        REQUIRE(sessions.createPendingSession(kCharId - 1));
        CHECK(sessions.soloPauseSession() == nullptr);
    }
    SECTION("a second network peer")
    {
        sessions.createSession(IPP(str2ip("127.0.0.1"), 12346));
        CHECK(sessions.soloPauseSession() == nullptr);
    }
    SECTION("the same human is zoning out")
    {
        session->blowfish.status = BLOWFISH_PENDING_ZONE;
        CHECK(sessions.soloPauseSession() == nullptr);
    }
    SECTION("a bot account in the network container")
    {
        session->PChar->accid = session->accountID = hardcoreutils::BotAccountBase;
        CHECK(sessions.soloPauseSession() == nullptr);
    }
    SECTION("a pending session cannot open during the drain")
    {
        scheduler.beginSimulationPause();
        CHECK(sessions.createPendingSession(kCharId - 1) == nullptr);
        scheduler.setSimulationPaused(false);
        REQUIRE(sessions.createPendingSession(kCharId - 1));
    }
}
