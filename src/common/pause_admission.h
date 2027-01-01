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

#ifndef _WIN32
#include <cerrno>
#include <cstdlib>
#include <fcntl.h>
#include <string>
#include <sys/file.h>
#include <unistd.h>

// xi_connect and xi_world hold a shared lock across admission. xi_map holds
// the exclusive lock for the pause lease, including checks and checkpoint.
class PauseAdmission
{
public:
    PauseAdmission()                                         = default;
    PauseAdmission(const PauseAdmission&)                    = delete;
    auto operator=(const PauseAdmission&) -> PauseAdmission& = delete;

    ~PauseAdmission()
    {
        release();
    }

    static auto enabled() -> bool
    {
        const auto* path = std::getenv("XIFO_PAUSE_ADMISSION_LOCK");
        return path && *path;
    }

    auto acquire(int mode) -> bool
    {
        const char* path = std::getenv("XIFO_PAUSE_ADMISSION_LOCK");
        if (!path || !*path)
        {
            return mode == LOCK_SH;
        }
        return lock(path, mode);
    }

    void markLobbyReady(const std::string& marker = ".lobby-v1")
    {
        if (const char* path = std::getenv("XIFO_PAUSE_ADMISSION_LOCK"); path && *path)
        {
            lock(std::string(path) + marker, LOCK_EX);
        }
    }

    static auto lobbyReady(const std::string& suffix = ".lobby-v1") -> bool
    {
        const char* path = std::getenv("XIFO_PAUSE_ADMISSION_LOCK");
        if (!path || !*path)
        {
            return false;
        }
        const std::string marker = std::string(path) + suffix;
        const int         fd     = ::open(marker.c_str(), O_RDWR | O_CLOEXEC | O_NOFOLLOW);
        if (fd < 0)
        {
            return false;
        }
        const bool ready = ::flock(fd, LOCK_EX | LOCK_NB) < 0 && errno == EWOULDBLOCK;
        ::close(fd);
        return ready;
    }

    void release()
    {
        if (fd_ >= 0)
        {
            ::close(fd_);
            fd_ = -1;
        }
    }

private:
    auto lock(const std::string& path, int mode) -> bool
    {
        if (fd_ >= 0)
        {
            return false;
        }

        fd_ = ::open(path.c_str(), O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
        if (fd_ < 0 || ::flock(fd_, mode | LOCK_NB) < 0)
        {
            release();
            return false;
        }
        return true;
    }

    int fd_{ -1 };
};
#endif
