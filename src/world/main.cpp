/*
===========================================================================

  Copyright (c) 2022 LandSandBoat Dev Teams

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

#include "world_application.h"

#include "common/pause_admission.h"

auto main(int argc, char** argv) -> int
{
    const auto worldApp = std::make_unique<WorldApplication>(argc, argv);

#ifndef _WIN32
    PauseAdmission lobby;
    lobby.markLobbyReady(".world-lobby-v1");
#endif
    worldApp->run();

    return 0;
}
