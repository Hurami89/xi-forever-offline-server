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

// XI: Forever Offline (2026-12-30): "Best Threnody for its weakness" (map/ai/helpers/squad_threnody_pick.h).

#include "map/ai/helpers/squad_threnody_pick.h"

#include <catch2/catch_test_macros.hpp>

using squad::threnody::Pick;

namespace
{
constexpr int Fire    = 0;
constexpr int Ice     = 1;
constexpr int Wind    = 2;
constexpr int Earth   = 3;
constexpr int Thunder = 4;
constexpr int Water   = 5;
constexpr int Light   = 6;
constexpr int Dark    = 7;

// a worm (ecosystems.yaml species worm): Fire -2, Ice -2, Wind -3, Earth +2, Thunder -2, Water -2, Light -3, Dark 0
constexpr std::array<int16_t, 8> Worm = { -2, -2, -3, 2, -2, -2, -3, 0 };

auto none = [](int)
{
    return false;
};
auto all = [](int)
{
    return true;
};
} // namespace

TEST_CASE("threnody: the element the enemy resists least", "[squad][threnody]")
{
    CHECK(Pick(Worm, none, all) == Wind); // a worm: Wind Threnody (Wind and Light tie; the game's order)
}

TEST_CASE("threnody: Light and Dark count", "[squad][threnody]")
{
    constexpr std::array<int16_t, 8> undead = { -1, 1, 1, 1, 1, 1, -3, 4 };
    CHECK(Pick(undead, none, all) == Light);
    constexpr std::array<int16_t, 8> darkWeak = { 0, 0, 0, 0, 0, 0, 0, -1 };
    CHECK(Pick(darkWeak, none, all) == Dark);
}

TEST_CASE("threnody: a tie keeps the game's order", "[squad][threnody]")
{
    constexpr std::array<int16_t, 8> neutral = { 0, 0, 0, 0, 0, 0, 0, 0 };
    CHECK(Pick(neutral, none, all) == Fire);
    constexpr std::array<int16_t, 8> iceAndThunder = { 1, -1, 1, 1, -1, 1, 1, 1 };
    CHECK(Pick(iceAndThunder, none, all) == Ice);
}

TEST_CASE("threnody: the best one unknown, the next weakest is sung", "[squad][threnody]")
{
    const auto noWind = [](int e)
    {
        return e != Wind;
    };
    CHECK(Pick(Worm, none, noWind) == Light); // Wind -3 unknown; Light is the other -3

    const auto noWindNoLight = [](int e)
    {
        return e != Wind && e != Light;
    };
    CHECK(Pick(Worm, none, noWindNoLight) == Fire); // then the first of the -2s

    const auto onlyEarth = [](int e)
    {
        return e == Earth;
    };
    CHECK(Pick(Worm, none, onlyEarth) == Earth); // the last in the order, still sung
}

TEST_CASE("threnody: nothing known, nothing sung", "[squad][threnody]")
{
    CHECK(Pick(Worm, none, none) == -1);
}

TEST_CASE("threnody: the best Threnody on, nothing is sung", "[squad][threnody]")
{
    const auto windOn = [](int e)
    {
        return e == Wind;
    };
    CHECK(Pick(Worm, windOn, all) == -1);
}

TEST_CASE("threnody: a worse Threnody on is replaced by a better one", "[squad][threnody]")
{
    const auto earthOn = [](int e)
    {
        return e == Earth;
    };
    CHECK(Pick(Worm, earthOn, all) == Wind);
}

TEST_CASE("threnody: a better Threnody on is kept while the best can not be sung", "[squad][threnody]")
{
    // Wind Threnody best but on recast; Light Threnody already on: keep it, do not drop to Fire
    const auto lightOn = [](int e)
    {
        return e == Light;
    };
    const auto notWind = [](int e)
    {
        return e != Wind;
    };
    CHECK(Pick(Worm, lightOn, notWind) == -1);
    CHECK(Water != Thunder); // (all eight names used)
}
