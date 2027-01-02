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
#include <array>
#include <cstddef>
#include <cstdint>

// XI: Forever Offline (2026-12-30, Discord: "Best Threnody for its weakness"): which Threnody element a Bard's rule takes.
// Free of engine types so it can be unit tested on its own (squad_threnody_pick_tests.cpp). The same choice as "Best
// Enspell for its weakness" (squad_enspell_pick.h), over all eight elements: every element has a Threnody.
//
// A Threnody lowers the enemy's resistance to its element, so the song goes on the element the enemy already resists
// least (least first; a tie keeps the game's order Fire, Ice, Wind, Earth, Thunder, Water, Light, Dark), and the first one
// the Bard can sing is taken.
namespace squad::threnody
{

inline constexpr std::size_t Elements = 8; // Fire, Ice, Wind, Earth, Thunder, Water, Light, Dark

// The element to sing (0 = Fire ... 7 = Dark), or -1 for nothing.
// ranks:    the enemy's resistance rank of each element (lower = takes more).
// isOn:     that element's Threnody is on the enemy.
// castable: the Bard can sing that element's Threnody now (knows it, not on recast).
// Going down the order, an element whose Threnody is already on ends the search: nothing is sung, so a better Threnody
// is never replaced by a worse one (the better one on recast right after singing it). A worse one that is on is replaced.
template <typename IsOn, typename Castable>
auto Pick(const std::array<int16_t, Elements>& ranks, IsOn&& isOn, Castable&& castable) -> int
{
    std::array<int, Elements> order{};
    for (std::size_t i = 0; i < Elements; ++i)
    {
        order[i] = static_cast<int>(i);
    }

    std::stable_sort(order.begin(), order.end(), [&ranks](const int a, const int b)
                     {
                         return ranks[static_cast<std::size_t>(a)] < ranks[static_cast<std::size_t>(b)];
                     });

    for (const int element : order)
    {
        if (isOn(element))
        {
            return -1;
        }

        if (castable(element))
        {
            return element;
        }
    }

    return -1;
}

} // namespace squad::threnody
