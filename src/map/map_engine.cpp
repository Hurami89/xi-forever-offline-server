/*
===========================================================================

  Copyright (c) 2010-2015 Darkstar Dev Teams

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

#include "map_engine.h"

#include "char_recast_container.h"
#include "lua/lua_base_entity.h"
#include "packets/s2c/0x063_miscdata_status_icons.h"
#include "packets/s2c/0x119_abil_recast.h"

#include "common/pause_admission.h"
#include "map_progress.h"
#include "map_session.h"

#include "common/debug.h"
#include "common/huffman.h"
#include "common/ipp.h"
#include "common/logging.h"
#include "common/lua.h"
#include "common/settings.h"
#include "common/timer.h"
#include "common/utils.h"
#include "common/vana_time.h"
#include "common/version.h"

#include "ability.h"
#include "daily_system.h"
#include "grades.h"
#include "ipc_client.h"
#include "job_points.h"
#include "map_networking.h"
#include "map_statistics.h"
#include "mob_spell_list.h"
#include "monstrosity.h"
#include "party.h"
#include "persist_batch.h"
#include "roe.h"
#include "spell.h"
#include "status_effect_container.h"
#include "time_server.h"
#include "transports/elevator_handler.h"
#include "transports/ship_handler.h"
#include "zone.h"
#include "zone_entities.h"

#include "ai/controllers/automaton_controller.h"

#include "items/item_equipment.h"

#include "packets/s2c/0x017_chat_std.h"

#include "utils/battleutils.h"
#include "utils/charutils.h"
#include "utils/conflictutils.h"
#include "utils/fishingutils.h"
#include "utils/gardenutils.h"
#include "utils/guildutils.h"
#include "utils/hardcoreutils.h"
#include "utils/instanceutils.h"
#include "utils/itemutils.h"
#include "utils/mobutils.h"
#include "utils/moduleutils.h"
#include "utils/petutils.h"
#include "utils/serverutils.h"
#include "utils/synergyutils.h"
#include "utils/synthutils.h"
#include "utils/trustutils.h"
#include "utils/zoneutils.h"

#include <magic_enum/magic_enum.hpp>

#include <cstdlib>
#include <filesystem>
#include <thread>
#include <utility>

#ifndef _WIN32
#include <asio/read_until.hpp>
#include <asio/write.hpp>
#include <sys/stat.h>
#endif

#ifdef _WIN32
#include <io.h>
#endif

MapEngine::MapEngine(Application& application, MapConfig& config)
: application_(application)
, scheduler_(application_.scheduler())
, mapStatistics_(std::make_unique<MapStatistics>())
, networking_(std::make_unique<MapNetworking>(scheduler_, *mapStatistics_, config))
, config_(config)
{
}

MapEngine::~MapEngine()
{
#ifndef _WIN32
    if (pauseControlAcceptor_)
    {
        asio::error_code ec;
        pauseControlAcceptor_->close(ec);
        pauseControlAcceptor_.reset();
    }
    if (!pauseControlSocketPath_.empty())
    {
        std::error_code ec;
        std::filesystem::remove(pauseControlSocketPath_, ec);
    }
#endif
    if (worldPaused_)
    {
        resumeSimulation();
    }
    networking_->sessions().shutdown();
    itemutils::FreeItemList();
    battleutils::FreeWeaponSkillsList();
    battleutils::FreeMobSkillList();
    battleutils::FreePetSkillList();
    fishingutils::CleanupFishing();
    guildutils::Cleanup();
    traits::ClearTraitsList();

    petutils::FreePetList();
    zoneutils::FreeZoneList();

    luautils::cleanup();
}

auto MapEngine::init() -> Task<void>
{
    TracyZoneScoped;

#ifdef TRACY_ENABLE
    ShowInfo("*** TRACY IS ENABLED ***");
#endif // TRACY_ENABLE

    ShowInfo(fmt::format("Last Branch: {}", version::GetGitBranch()));
    ShowInfo(fmt::format("SHA: {} ({})", version::GetGitSha(), version::GetGitDate()));

    ShowInfo("do_init: begin server initialization");

    const auto mapIPP = networking_->ipp();

    ShowInfoFmt("map_ip: {}", mapIPP.getIPString());
    ShowInfoFmt("map_port: {}", mapIPP.getPort());

    ShowInfoFmt("Zones assigned to this process: {}", zoneutils::GetZonesAssignedToThisProcess(mapIPP).size());

    ShowInfo(fmt::format("Random samples (integer): {}", utils::getRandomSampleString(0, 255)));
    ShowInfo(fmt::format("Random samples (float): {}", utils::getRandomSampleString(0.0f, 1.0f)));

    ShowInfo("do_init: connecting to database");
    ShowInfo(fmt::format("database name: {}", db::getDatabaseSchema()).c_str());
    ShowInfo(fmt::format("database server version: {}", db::getDatabaseVersion()).c_str());
    ShowInfo(fmt::format("database client version: {}", db::getDriverVersion()).c_str());

    if (!config_.inCI)
    {
        db::checkCharset();
    }

    db::checkTriggers();

    luautils::init(mapIPP, config_.inCI); // Also calls moduleutils::LoadLuaModules();

    // Delete sessions that are associated with this map process, but leave others alone
    db::preparedStmt("DELETE FROM accounts_sessions WHERE IF(? = 0 AND ? = 0, true, server_addr = ? AND server_port = ?)",
                     mapIPP.getIP(),
                     mapIPP.getPort(),
                     mapIPP.getIP(),
                     mapIPP.getPort());

    ShowInfo("do_init: huffman is reading");
    if (huffman_init() != 0)
    {
        std::exit(-1);
    }

    ShowInfo("do_init: starting ZMQ thread");
    ipcClient_ = std::make_unique<IPCClient>(networking(), application_.zmqService());
    message::init(*ipcClient_);

    // NOTE: We're phasing out server usage without ximeshes and navmeshes. For now for ease of use,
    // we're still allowing it in CI, but regular usage will demand them.
    if (!config_.inCI)
    {
        if (!std::filesystem::exists("./ximeshes/") || std::filesystem::is_empty("./ximeshes/"))
        {
            ShowCritical("./ximeshes/ directory isn't present or is empty! Check your setup.");
            std::exit(-1);
        }

        if (!std::filesystem::exists("./navmeshes/") || std::filesystem::is_empty("./navmeshes/"))
        {
            ShowCritical("./navmeshes/ directory isn't present or is empty! Check your setup.");
            std::exit(-1);
        }
    }

    ShowInfo("do_init: loading items");
    itemutils::Initialize();

    ShowInfo("do_init: loading plants");
    gardenutils::Initialize();

    traits::LoadTraitsList();

    ShowInfo("do_init: loading spells");
    spell::LoadSpellList();
    mobSpellList::LoadMobSpellList();
    automaton::LoadAutomatonData();

    guildutils::Initialize();
    charutils::LoadExpTable();
    charutils::CheckCharPointsQueries();
    effects::LoadEffectsParameters();
    grade::LoadGrades();
    mobutils::LoadSpeciesData();
    battleutils::LoadSkillTable();
    meritNameSpace::LoadMeritsList();
    ability::LoadAbilitiesList();
    battleutils::LoadWeaponSkillsList();
    battleutils::LoadMobSkillsList();
    battleutils::LoadPetSkillsList();
    petutils::LoadPetList();
    trustutils::LoadTrustList();
    jobpointutils::LoadGifts();
    daily::LoadDailyItems();
    roeutils::UpdateUnityRankings();
    synthutils::LoadSynthRecipes();
    synergyutils::LoadSynergyRecipes();
    CItemEquipment::LoadAugmentData(); // TODO: Move to itemutils

    co_await zoneutils::Initialize(scheduler_, config_);

    if (!config_.lazyZones)
    {
        ShipHandler::getInstance()->InitializeShips();
    }

    fishingutils::InitializeFishingSystem();

    monstrosity::LoadStaticData();

    if (!config_.controlledWeather)
    {
        zoneutils::InitializeWeather(); // Need VanaTime initialized
    }

    conflictutils::Initialize(); // Needs the zones and VanaTime up

    //
    // Queue up regular tasks for the Scheduler
    //

    if (!config_.isTestServer)
    {
        mapCleanupToken_        = scheduler_.intervalOnMainThread(kSessionCleanupInterval, std::bind(&MapEngine::sessionCleanup, this));
        mapGarbageCollectToken_ = scheduler_.intervalOnMainThread(kGarbageCollectionInterval, std::bind(&MapEngine::garbageCollect, this));

        timeServerToken_ = scheduler_.intervalOnMainThread(
            kTimeServerTickInterval,
            [this]() -> Task<void>
            {
                co_await time_server(scheduler_, config_);
            });

        transportToken_ = scheduler_.intervalOnMainThread(
            kTransportTickInterval,
            []()
            {
                map_progress::mark(map_progress::Step::Ships);
                ShipHandler::getInstance()->tick();
                map_progress::mark(map_progress::Step::Elevators);
                ElevatorHandler::getInstance()->tick();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        persistVolatileServerVarsToken_ = scheduler_.intervalOnMainThread(
            kPersistVolatileServerVarsInterval,
            []()
            {
                map_progress::mark(map_progress::Step::SaveVars);
                serverutils::PersistVolatileServerVars();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        pumpIPCToken_ = scheduler_.intervalOnMainThread(
            kIPCPumpInterval,
            []()
            {
                map_progress::mark(map_progress::Step::IPC);
                message::handle_incoming();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        flushStatisticsToken_ = scheduler_.intervalOnMainThread(
            kTimeServerTickInterval,
            [this]()
            {
                map_progress::mark(map_progress::Step::NetworkStats);
                networking().flushStatistics();
                map_progress::mark(map_progress::Step::ScheduledDone);
            });

        persistSweepToken_ = scheduler_.intervalOnMainThread(
            kPersistSweepInterval,
            [this]() -> Task<void>
            {
                co_await persistSweep();
            });
    }

    zoneutils::TOTDChange(vanadiel_time::get_totd()); // This tells the zones to spawn stuff based on time of day conditions (such as undead at night)

    ShowInfo("do_init: Removing expired database variables");
    uint32 currentTimestamp = earth_time::timestamp();
    db::preparedStmt("DELETE FROM char_vars WHERE expiry > 0 AND expiry <= ?", currentTimestamp);
    db::preparedStmt("DELETE FROM server_variables WHERE expiry > 0 AND expiry <= ?", currentTimestamp);

    moduleutils::OnInit();

    luautils::OnServerStart();

    if (!config_.isTestServer)
    {
        moduleutils::ReportLuaModuleUsage();
    }

    db::enableTimers();

    // Most startup queries never run again, so stop them holding server statement slots for the process lifetime.
    db::clearStatementCache();

    //
    // Set up the watchdog tasks
    //

    if (!config_.isTestServer)
    {
        scheduler_.postToMainThread(watchdogUpdater());
        scheduler_.postToWorkerThread(watchdogWatcher());
        scheduler_.postToWorkerThread(sampleProgress());
    }

#ifndef _WIN32
    startPauseControlServer();
#endif

    // If this was a "--rebuild-navmeshes" run, we're using xi_map more like a tool. So, bail
    // out now.
    if (config_.rebuildNavmeshes)
    {
        ShowInfo("Navmeshes rebuilt, exiting...");
        std::exit(0);
    }

#ifdef TRACY_ENABLE
    ShowInfo("*** TRACY IS ENABLED ***");
#endif // TRACY_ENABLE

    //
    // At this point, the scheduler is loaded up with all the tasks it will need
    // to run everything.
    //

    application_.markLoaded();
}

// Observe independently of the kill timer. The eventual crash stack can show
// normal work that resumed while the watchdog was flushing the log.
auto MapEngine::sampleProgress() -> Task<void>
{
    map_progress::Sampler sampler{ timer::clock::now(), {} };
    while (!scheduler_.closeRequested())
    {
        co_await scheduler_.yieldFor(1s);
        if (scheduler_.closeRequested())
        {
            co_return;
        }

        const auto now       = timer::clock::now();
        const auto heartbeat = watchdogLastUpdate_.load();
        const auto previous  = sampler.previous;
        if (heartbeat != timer::time_point{} && sampler.due(now, heartbeat))
        {
            const auto point = map_progress::read();
            const auto age   = std::chrono::duration_cast<std::chrono::milliseconds>(now - heartbeat).count();
            const auto gap   = std::chrono::duration_cast<std::chrono::milliseconds>(now - previous).count();
            ShowInfoFmt("[map-progress] age={}ms sampleGap={}ms sequence={} last={} zone={} char={}",
                        std::max<int64>(0, age),
                        gap,
                        point.sequence,
                        magic_enum::enum_name(point.step),
                        point.zone,
                        map_progress::subject.load(std::memory_order_relaxed));
        }
    }
}

auto MapEngine::watchdogUpdater() -> Task<void>
{
    // Run "forever"
    while (!scheduler_.closeRequested())
    {
        // If something manages to block the main thread, this task won't be run, and the watcher
        // will kill the server from a worker thread.
        // We do this because if the main thread is blocked severely enough to trigger the watchdog,
        // your server is degraded - likely beyond repair.
        map_progress::mark(map_progress::Step::Heartbeat);
        watchdogLastUpdate_ = timer::clock::now();
        co_await scheduler_.yieldFor(kMainThreadBacklogThreshold);
    }
}

auto MapEngine::watchdogWatcher() -> Task<void>
{
    auto period = settings::get<uint32>("main.INACTIVITY_WATCHDOG_PERIOD");

    if (config_.inCI)
    {
        // Double the timer period, to account for the slower CI environment
        period *= 2;
    }

    const auto periodMs = [period]
    {
        if (period > 0)
        {
            return std::chrono::milliseconds(period);
        }

        return 2000ms;
    }();

    watchdogLastUpdate_ = timer::clock::now();

    // Run "forever"
    while (!scheduler_.closeRequested())
    {
        const auto lastUpdate = watchdogLastUpdate_.load();
        if ((timer::clock::now() - lastUpdate) >= periodMs)
        {
            if (debug::isRunningUnderDebugger())
            {
                ShowCriticalFmt("!!! INACTIVITY WATCHDOG HAS TRIGGERED !!!");
                ShowCriticalFmt("Process main tick has taken {}ms or more.", period);
                ShowCriticalFmt("Detaching watchdog thread, it will not fire again until restart.");
                break;
            }
            else if (!settings::get<bool>("main.DISABLE_INACTIVITY_WATCHDOG"))
            {
                ShowCriticalFmt("!!! INACTIVITY WATCHDOG HAS TRIGGERED !!!");
                ShowCriticalFmt("Process main tick has taken {}ms or more.", period);
                const auto point = map_progress::read();
                ShowCriticalFmt("[map-progress] watchdog sequence={} last={} zone={} char={}", point.sequence, magic_enum::enum_name(point.step), point.zone, map_progress::subject.load(std::memory_order_relaxed));
                ShowCriticalFmt("Killing Process!!!");

                // Allow some time for logging to flush
                std::this_thread::sleep_for(200ms);

                // Terminate directly rather than throwing.
                crash();
            }
        }

        co_await scheduler_.yieldFor(periodMs);
    }
}

void MapEngine::sessionCleanup() const
{
    TracyZoneScoped;

    map_progress::mark(map_progress::Step::Sessions);
    networking().sessions().cleanupSessions(networking().ipp());

    zoneutils::ForEachZone(
        [](CZone* PZone)
        {
            PZone->GetZoneEntities()->EraseStaleDynamicTargIDs();
        });
}

void MapEngine::garbageCollect() const
{
    TracyZoneScoped;

    map_progress::mark(map_progress::Step::Collect);
    luautils::garbageCollectFull();
}

auto MapEngine::persistSweep() -> Task<void>
{
    TracyZoneScoped;

    map_progress::mark(map_progress::Step::Persistence);
    PersistBatch batch;

    zoneutils::ForEachZone(
        [&](CZone* PZone)
        {
            PZone->ForEachChar(
                [&](CCharEntity* PChar)
                {
                    // mid-teardown characters are written by persist::flush instead
                    if (PChar->status == xi::Status::Disappear || PChar->status == xi::Status::Shutdown)
                    {
                        return;
                    }

                    batch.add(PChar);
                });
        });

    co_await scheduler_.spawnOnWorkerThread(
        [batch = std::move(batch)]() mutable
        {
            batch.write();
        });
}

void MapEngine::onStats(std::vector<std::string>& inputs) const
{
    mapStatistics_->print();
}

void MapEngine::onBacktrace(std::vector<std::string>& inputs) const
{
    const auto backtrace = logging::GetBacktrace();
    for (const auto& line : backtrace)
    {
        fmt::print("{}\n", line);
    }
}

void MapEngine::onReloadRecipes(std::vector<std::string>& inputs) const
{
    fmt::print("> Reloading crafting recipes\n");
    synthutils::LoadSynthRecipes();
}

void MapEngine::onGM(const std::vector<std::string>& inputs) const
{
    if (inputs.size() != 3)
    {
        fmt::print("Usage: gm <char_name> <level>. example: gm Testo 1\n");
        return;
    }

    const auto& name  = inputs[1];
    auto*       PChar = zoneutils::GetCharByName(name);
    if (!PChar)
    {
        fmt::print("Couldnt find character: {}\n", name);
        return;
    }

    const auto level = std::clamp<uint8>(static_cast<uint8>(stoi(inputs[2])), 0, 5);

    PChar->m_GMlevel = level;

    charutils::SaveCharGMLevel(PChar);

    fmt::print("> Promoting {} to GM level {}\n", PChar->name, level);
    PChar->pushPacket<GP_SERV_COMMAND_CHAT_STD>(PChar, MESSAGE_SYSTEM_3, fmt::format("You have been set to GM level {}.", level));
}

auto MapEngine::networking() const -> MapNetworking&
{
    return *networking_;
}

auto MapEngine::statistics() const -> MapStatistics&
{
    return *mapStatistics_;
}

auto MapEngine::zones() const -> std::map<xi::ZoneId, CZone*>&
{
    return g_PZoneList;
}

auto MapEngine::scheduler() -> Scheduler&
{
    return scheduler_;
}

auto MapEngine::config() const -> MapConfig&
{
    return config_;
}

namespace
{

auto isActiveCharacter(const CCharEntity* PChar) -> bool
{
    return PChar->status != xi::Status::Disappear && PChar->status != xi::Status::Shutdown;
}

auto isPrivateBotSession(const CCharEntity* PChar) -> bool
{
    return hardcoreutils::isBotPlayer(PChar) && hardcoreutils::isBotPlayerId(PChar->id) &&
           PChar->PSession && PChar->PSession->client_ipp == IPP{};
}

} // namespace

auto MapEngine::saveCheckpointOnMainThread(const CCharEntity* expectedHuman) -> bool
{
    TracyZoneScoped;

    constexpr auto            fields = CharPersist::Position | CharPersist::Effects | CharPersist::Equip | CharPersist::Look;
    PersistBatch              batch;
    std::vector<CCharEntity*> characters;

    zoneutils::ForEachZone(
        [&](CZone* PZone)
        {
            PZone->ForEachChar(
                [&](CCharEntity* PChar)
                {
                    if (isActiveCharacter(PChar))
                    {
                        characters.push_back(PChar);
                    }
                });
        });

    if (std::ranges::count(characters, expectedHuman) != 1 ||
        std::ranges::any_of(characters, [expectedHuman](const CCharEntity* PChar)
                            {
                                return PChar != expectedHuman && !isPrivateBotSession(PChar);
                            }))
    {
        return false;
    }

    if (!serverutils::CheckpointVolatileServerVars())
    {
        return false;
    }

    const auto committed = db::checkedTransaction(
        [&]
        {
            const auto human = db::preparedStmt(
                "SELECT chars.charid FROM chars JOIN char_stats USING (charid) JOIN char_jobs USING (charid) "
                "JOIN char_exp USING (charid) WHERE chars.charid = ? AND chars.accid = ? FOR UPDATE",
                expectedHuman->id,
                expectedHuman->accid);
            if (!human || !human->next() || expectedHuman->GetMJob() == xi::Job::NONE ||
                std::to_underlying(expectedHuman->GetMJob()) >= MAX_JOBTYPE ||
                std::to_underlying(expectedHuman->GetSJob()) >= MAX_JOBTYPE)
            {
                throw std::runtime_error("Missing required character data for pause checkpoint");
            }

            const auto* party = expectedHuman->PParty;
            for (auto* PChar : characters)
            {
                const auto* memberParty = PChar->PParty;
                if (PChar == expectedHuman ||
                    (party && memberParty &&
                     (party == memberParty || (party->m_PAlliance && party->m_PAlliance == memberParty->m_PAlliance))))
                {
                    charutils::SaveCharStats(PChar);
                    charutils::SaveCharExp(PChar, PChar->GetMJob());
                }

                if (PChar == expectedHuman)
                {
                    charutils::SavePlayTime(PChar);
                    charutils::SaveCharJob(PChar, PChar->GetMJob());
                    if (PChar->GetSJob() != xi::Job::NONE)
                    {
                        charutils::SaveCharJob(PChar, PChar->GetSJob());
                    }
                    charutils::SaveEminenceData(PChar);
                }

                static_cast<const CCharRecastContainer&>(*PChar->PRecastContainer).checkpointAbilities();
                PChar->setPersist(fields);
                batch.add(PChar, IsLogout::No);
            }
            batch.writeCheckpoint();
        });

    if (!committed)
    {
        for (auto* PChar : characters)
        {
            PChar->setPersist(fields);
            for (const auto& row : batch.charVars)
            {
                if (row.charid == PChar->id)
                {
                    PChar->setVolatileCharVar(row.name, row.value, row.expiry);
                }
            }
        }
        return false;
    }

    ShowInfoFmt("Checkpoint saved for one human and {} bot character(s)", characters.size() - 1);
    return true;
}

auto MapEngine::hasSoloSession(const std::string& login) -> const MapSession*
{
    const auto* session = networking_->sessions().soloPauseSession();
    if (!session || login.empty() || std::ranges::any_of(login, [](const unsigned char c)
                                                         {
                                                             return c < 32 || c > 126;
                                                         }))
    {
        return nullptr;
    }

    std::size_t humans        = 0;
    bool        foundExpected = false;
    zoneutils::ForEachZone(
        [&](CZone* PZone)
        {
            PZone->ForEachChar(
                [&](CCharEntity* PChar)
                {
                    if (isActiveCharacter(PChar) && !isPrivateBotSession(PChar))
                    {
                        ++humans;
                        foundExpected |= PChar == session->PChar.get();
                    }
                });
        });
    if (humans != 1 || !foundExpected)
    {
        return nullptr;
    }

    const auto account = db::preparedStmt("SELECT id FROM accounts WHERE login = ? LIMIT 1", login);
    if (!account || !account->next() || account->get<uint32>("id") != session->accountID)
    {
        return nullptr;
    }

    const auto admitted = db::preparedStmt(
        "SELECT charid, accid, client_addr, client_port FROM accounts_sessions "
        "WHERE NOT (accid >= ? AND charid >= ? AND charid < ? AND client_addr = 0 AND client_port = 0) LIMIT 2",
        hardcoreutils::BotAccountBase,
        hardcoreutils::BotCharacterBase,
        hardcoreutils::BotCharacterEnd);
    if (!admitted || admitted->rowsCount() != 1 || !admitted->next() ||
        admitted->get<uint32>("accid") != session->accountID ||
        admitted->get<uint32>("charid") != session->charID ||
        admitted->get<uint32>("client_addr") != session->client_ipp.getIP() ||
        admitted->get<uint16>("client_port") != session->client_ipp.getPort())
    {
        return nullptr;
    }

    return session;
}

auto MapEngine::pauseSimulation(CCharEntity* expectedHuman) -> bool
{
    if (!saveCheckpointOnMainThread(expectedHuman))
    {
        return false;
    }

    pauseStartedSteady_ = timer::clock::now();
    pauseStartedEarth_  = earth_time::now();
    pauseOwner_         = expectedHuman;
    worldPaused_        = true;
    timer::freeze(pauseStartedSteady_);
    scheduler_.setSimulationPaused(true);
    return true;
}

auto MapEngine::resumeSimulation() -> bool
{
    if (!worldPaused_)
    {
        return !scheduler_.isSimulationBlocked();
    }

    const auto paused     = timer::clock::now() - pauseStartedSteady_;
    const auto earthNow   = earth_time::now();
    const auto startEpoch = earth_time::timestamp(pauseStartedEarth_);
    const auto endEpoch   = earth_time::timestamp(earthNow);
    const auto wallSeconds = std::max(0s, std::chrono::seconds{ static_cast<int64>(endEpoch) - startEpoch });
    const auto wallPaused  = std::max(earth_time::duration::zero(), earthNow - pauseStartedEarth_);
    const auto available   = wallPaused + pauseTimerRemainder_;
    const auto shift       = std::min(wallSeconds, std::chrono::floor<std::chrono::seconds>(available));
    pauseTimerRemainder_   = std::min(available - shift, earth_time::duration{ 1s });
    const auto resumeEpoch = startEpoch + static_cast<uint32>(shift.count());
    timer::thaw(paused);
    worldPaused_ = false;

    const auto committed = db::checkedTransaction(
        [&]
        {
            zoneutils::ForEachZone(
                [](CZone* PZone)
                {
                    PZone->ForEachChar(
                        [](CCharEntity* PChar)
                        {
                            if (isActiveCharacter(PChar))
                            {
                                static_cast<const CCharRecastContainer&>(*PChar->PRecastContainer).checkpointAbilities();
                            }
                        });
                });

            const sol::optional<sol::table> callTimer = lua["xi"]["callTimer"];
            if (!callTimer)
            {
                return;
            }

            const sol::object callback = (*callTimer)["onSimulationResume"];
            if (callback.is<sol::protected_function>())
            {
                const auto onResume = callback.as<sol::protected_function>();
                const auto result   = onResume(CLuaBaseEntity(pauseOwner_), startEpoch, resumeEpoch);
                if (!result.valid())
                {
                    const sol::error error = result;
                    throw std::runtime_error(error.what());
                }
            }
        });
    if (!committed)
    {
        ShowError("Pause resume persistence failed, stopping the map server");
        if (!scheduler_.closeRequested())
        {
            application_.requestExit();
        }
        return false;
    }

    auto* owner = std::exchange(pauseOwner_, nullptr);
    if (!scheduler_.closeRequested())
    {
        scheduler_.setSimulationPaused(false);
        networking_->sessions().tapAllSessions();
        owner->pushPacket<GP_SERV_COMMAND_MISCDATA::STATUS_ICONS>(owner);
        owner->pushPacket<GP_SERV_COMMAND_ABIL_RECAST>(owner);
    }
    ShowInfoFmt("World simulation resumed (compensated {}ms)", timer::count_milliseconds(paused));
    return true;
}

#ifndef _WIN32
auto MapEngine::pauseTopologyReady() const -> bool
{
    if (!PauseAdmission::lobbyReady() || !PauseAdmission::lobbyReady(".world-lobby-v1"))
    {
        return false;
    }

    const auto ipp   = networking_->ipp();
    const auto zones = db::preparedStmt("SELECT zoneid FROM zone_settings WHERE zoneip <> ? OR zoneport <> ? LIMIT 1",
                                        ipp.getIPString(),
                                        ipp.getPort());
    return zones && zones->rowsCount() == 0;
}

void MapEngine::startPauseControlServer()
{
    const char* ctlPath = std::getenv("XIFO_PAUSE_CONTROL_SOCKET");
    if (ctlPath == nullptr || *ctlPath == '\0' || config_.lazyZones ||
        config_.ipp.getIPString() != "127.0.0.1" ||
        config_.rebuildNavmeshes || config_.isTestServer || !PauseAdmission::enabled())
    {
        return;
    }

    try
    {
        const asio::local::stream_protocol::endpoint endpoint(ctlPath);
        auto                                         acceptor = std::make_unique<asio::local::stream_protocol::acceptor>(scheduler_.mainContext());
        acceptor->open(endpoint.protocol());
        acceptor->bind(endpoint);
        pauseControlSocketPath_ = ctlPath;
        if (::chmod(ctlPath, 0600) != 0)
        {
            throw std::system_error(errno, std::generic_category(), "chmod pause socket");
        }
        acceptor->listen();
        pauseControlAcceptor_ = std::move(acceptor);
        scheduler_.postToMainThread(acceptPauseControlLoop());
        ShowInfoFmt("Pause control socket listening at {}", pauseControlSocketPath_);
    }
    catch (const std::exception& e)
    {
        ShowWarningFmt("Failed to bind pause control socket '{}': {}", pauseControlSocketPath_, e.what());
        if (!pauseControlSocketPath_.empty())
        {
            std::error_code ec;
            std::filesystem::remove(pauseControlSocketPath_, ec);
            pauseControlSocketPath_.clear();
        }
    }
}

auto MapEngine::acceptPauseControlLoop() -> Task<void>
{
    while (pauseControlAcceptor_ && pauseControlAcceptor_->is_open() && !scheduler_.closeRequested())
    {
        auto [ec, socket] = co_await pauseControlAcceptor_->async_accept(asio::as_tuple(detail::recycled(asio::use_awaitable)));
        if (ec)
        {
            if (ec == asio::error::operation_aborted || scheduler_.closeRequested())
            {
                break;
            }
            ShowWarningFmt("Pause control accept error: {}", ec.message());
            co_await scheduler_.yieldFor(100ms);
            continue;
        }
        scheduler_.postToMainThread(handlePauseControlClient(std::move(socket)));
    }
}

auto MapEngine::handlePauseControlClient(asio::local::stream_protocol::socket socket) -> Task<void>
{
    PauseAdmission admission;
    bool           ownsPause = false;
    bool           draining  = false;
    std::string    buffer;
    try
    {
        while (!scheduler_.closeRequested())
        {
            const auto [readEc, bytes] = co_await asio::async_read_until(
                socket, asio::dynamic_buffer(buffer, 128), '\n', asio::as_tuple(detail::recycled(asio::use_awaitable)));
            if (readEc)
            {
                break;
            }

            const auto command = buffer.substr(0, bytes - 1);
            buffer.erase(0, bytes);
            std::string_view reply = "REFUSED\n";
            if (command == "CAPABILITIES" && pauseTopologyReady())
            {
                reply = "XIFO_SOLO_LEASE_1\n";
            }
            else if (command.starts_with("STATUS "))
            {
                reply = "INELIGIBLE\n";
                if (!scheduler_.isSimulationBlocked() && pauseTopologyReady() && hasSoloSession(command.substr(7)))
                {
                    reply = "ELIGIBLE\n";
                }
            }
            else if (command.starts_with("PAUSE ") && !ownsPause &&
                     admission.acquire(LOCK_EX))
            {
                const auto login = command.substr(6);
                if (!scheduler_.isSimulationBlocked() && pauseTopologyReady() && hasSoloSession(login))
                {
                    draining = true;
                    scheduler_.beginSimulationPause();
                    const auto deadline = timer::clock::now() + 2s;
                    while (scheduler_.hasSimulationWorkInFlight() && !scheduler_.closeRequested() &&
                           timer::clock::now() < deadline)
                    {
                        co_await scheduler_.yieldFor(5ms);
                    }
                    if (!scheduler_.closeRequested() && !scheduler_.hasSimulationWorkInFlight() && pauseTopologyReady())
                    {
                        if (const auto* session = hasSoloSession(login))
                        {
                            ownsPause = pauseSimulation(session->PChar.get());
                        }
                    }
                    if (!ownsPause)
                    {
                        scheduler_.setSimulationPaused(false);
                    }
                    draining = false;
                }
                if (ownsPause)
                {
                    ShowInfo("World simulation paused");
                    reply = "PAUSED\n";
                }
                else
                {
                    admission.release();
                }
            }
            else if (command == "RESUME" && ownsPause)
            {
                const auto resumed = resumeSimulation();
                ownsPause          = false;
                if (!resumed)
                {
                    co_return;
                }
                admission.release();
                reply = "RUNNING\n";
            }

            const auto [writeEc, written] = co_await asio::async_write(
                socket, asio::buffer(reply.data(), reply.size()), asio::as_tuple(detail::recycled(asio::use_awaitable)));
            if (writeEc)
            {
                break;
            }
        }
    }
    catch (const std::exception& error)
    {
        ShowWarningFmt("Pause control failed: {}", error.what());
    }
    if (ownsPause)
    {
        resumeSimulation();
    }
    else if (draining)
    {
        scheduler_.setSimulationPaused(false);
    }

    co_return;
}
#endif
