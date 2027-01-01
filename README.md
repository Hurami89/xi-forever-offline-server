<p align="center">
    <img width="256" height="256" src="res/lsb_logo_circle.png">
    <h1 align="center">LandSandBoat</h1>
</p>

<p align="center">
An open-source server emulator for FFXI.
</p>

<p align="center">
<a href="https://github.com/LandSandBoat/server/actions/workflows/build.yml"><img src="https://github.com/LandSandBoat/server/actions/workflows/build.yml/badge.svg?branch=base"/></a>
<a href="https://github.com/LandSandBoat/server/actions/workflows/test.yml"><img src="https://github.com/LandSandBoat/server/actions/workflows/test.yml/badge.svg?branch=base"/></a>
<a href="https://www.gnu.org/licenses/gpl-3.0"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg"/></a>
<a href="https://github.com/LandSandBoat/server/pulls"><img src="https://img.shields.io/badge/Contributions-welcome-brightgreen.svg?style=flat"/></a>
</p>

## Getting Started

A [quick start guide](https://github.com/LandSandBoat/server/wiki/Quick-Start-Guide) and the [frequently asked questions](https://github.com/LandSandBoat/server/wiki/Frequently-Asked-Questions) are on [our wiki](https://github.com/LandSandBoat/server/wiki). The wiki's source is in [docs/wiki](docs/wiki).

## XI: Forever Offline cooperative pause

Cooperative pause is off by default. It requires a compatible local client and a single map server bound to `127.0.0.1`. The local launcher sets `XIFO_PAUSE_CONTROL_SOCKET` for `xi_map` and shares `XIFO_PAUSE_ADMISSION_LOCK` across `xi_map`, `xi_connect`, and `xi_world`. A compatible client can offer Pause after the server advertises `XIFO_SOLO_LEASE_1` and confirms that the session is eligible.

One human player can pause with ambient bots, recruited bots, or New squad mates, including a full 18-character alliance. The server checkpoints the player and active bots before freezing the world. A second human already connected or entering the world prevents pause. The lobby refuses new admissions during the pause. The world resumes when the player chooses Resume or the client's pause connection closes.

Buffs, food, recasts, and squad call and death timers retain their remaining time across a pause. Ventures continue on real-world time, and the map processes completed Ventures after resume.

## Interacting with LandSandBoat

### Crashes, warnings, errors, bugs, gameplay issues, visual issues, questions, documentation issues, build problems, etc.

Please create a new issue in the [issues tab](https://github.com/LandSandBoat/server/issues) after searching to see if your issue is already logged.

*If you are encountering an issue, please open an issue!* It's easier for us to track and you're more likely to get resolution through an issue than any other means.

### AI Agents and their use

If you use an AI agent, or if you are one, read [AI Agents](docs/ai_agents/README.md) for our policy. Agents should also follow [AGENTS.md](AGENTS.md).

## LICENSE

LandSandBoat is licensed under [GNU GPL v3](https://github.com/LandSandBoat/server/blob/base/LICENSE)

## Thanks

Thanks to all contributors past and present, we wouldn't be here without you!

Thanks to GitHub for hosting us, and for all the CI minutes we use!
