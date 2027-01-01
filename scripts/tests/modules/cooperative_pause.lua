-----------------------------------
-- Cooperative pause timer reconciliation
-----------------------------------
local timer = require('modules/custom/lua/call_timer')

describe('Cooperative pause', function()
    local globals = {}
    local function stub(name, value)
        globals[#globals + 1] = { name, _G[name] }
        _G[name] = value
    end

    after_each(function()
        for i = #globals, 1, -1 do
            _G[globals[i][1]] = globals[i][2]
        end

        globals = {}
    end)

    describe('live checkpoint', function()
        local player
        before_each(function()
            player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR })
        end)

        it('checkpoints one network player and refuses a second', function()
            assert(xi.test.world:checkpointForPause(player))

            player:spawnTrust(xi.magic.spell.SHANTOTTO)
            xi.test.world:skipTime(1)
            local trustCount = 0
            for _, member in ipairs(player:getPartyWithTrusts()) do
                if member:isTrust() then
                    trustCount = trustCount + 1
                end
            end

            assert(trustCount == 1)
            assert(xi.test.world:checkpointForPause(player))

            xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
            assert(not xi.test.world:checkpointForPause(player))
        end)

        it('preserves effects and recasts through repeated pauses and zoning', function()
            player:addStatusEffect(xi.effect.PROTECT, { power = 10, duration = 90, origin = player })
            player:addRecast(xi.recast.ABILITY, xi.recastID.SPECIAL, 90)
            player:addRecast(xi.recast.MAGIC, xi.magic.spell.CURE, 90)
            local remaining = player:getStatusEffect(xi.effect.PROTECT):getTimeRemaining()
            local playtime = player:getPlaytime()
            for _ = 1, 2 do
                assert(xi.test.world:checkpointForPause(player))
            end

            assert(player:getStatusEffect(xi.effect.PROTECT):getTimeRemaining() >= remaining - 1000)
            assert(player:getPlaytime() <= playtime + 1)
            assert(player:hasRecast(xi.recast.MAGIC, xi.magic.spell.CURE))
            assert(player:hasRecast(xi.recast.ABILITY, xi.recastID.SPECIAL))
            player:gotoZone(xi.zone.EAST_RONFAURE)
            assert(player:hasRecast(xi.recast.ABILITY, xi.recastID.SPECIAL))
        end)

        if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') == '1' then
            it('checkpoints a private bot session before and after joining the human party', function()
                local zone = xi.zone.WEST_RONFAURE
                local createBot = rawget(_G, 'BotCreate')
                local botId, errorMessage = createBot('Pauseambient', xi.race.HUME_M, 0, xi.job.WAR, xi.nation.SANDORIA,
                    zone, player:getXPos() + 1, player:getYPos(), player:getZPos())
                assert(botId and botId > 0, errorMessage)
                local ok, problem = pcall(function()
                    assert(rawget(_G, 'BotLogin')(botId))
                    assert(xi.test.world:checkpointForPause(player))
                    assert(rawget(_G, 'BotJoinParty')(botId, player:getID()))
                    assert(xi.test.world:checkpointForPause(player))
                end)

                rawget(_G, 'BotLeaveParty')(botId)
                rawget(_G, 'BotLogout')(botId)
                assert(ok, problem)
            end)
        end
    end)

    it('keeps an active squad fall through repeated pauses and leaves an expired fall alone', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        local active, expired = 'SQUAD_FELL_1', 'SQUAD_FELL_2'
        local before = GetSystemTime() - 3600
        player:setCharVar('[HC]Mode', 1)
        player:setCharVar(active, before - 30)
        player:setCharVar(expired, before - 7200)
        stub('GetSquad', function()
            return { { id = 1 }, { id = 2 } }
        end)

        timer.onSimulationResume(player, before, before + 1800)
        assert(player:getCharVar(active) == before + 1770)
        assert(player:getCharVar(expired) == before - 7200)
        timer.onSimulationResume(player, before + 1810, before + 1840)
        assert(player:getCharVar(active) == before + 1800)
        assert(player:getCharVar(expired) == before - 7200)
    end)

    it('ages a squad meal snapshot only by simulation time', function()
        local simulation = 1000
        stub('GetSimulationTime', function()
            return simulation
        end)

        local buffs = assert(loadfile('modules/custom/lua/squad_buffs.lua'))()
        local player =
        {
            getID = function()
                return 1
            end,
        }
        local vars =
        {
            SQUAD_ID = 1,
            SQUAD_FOOD_ID = xi.item.STRIP_OF_MEAT_JERKY,
            SQUAD_FOOD_UNTIL = simulation + 90,
            SQUAD_FOOD_FX = 1,
        }
        local mate =
        {
            getMaster = function()
                return player
            end,

            isAlive = function()
                return true
            end,

            getLocalVar = function(_, name)
                return vars[name] or 0
            end,

            setLocalVar = function(_, name, value)
                vars[name] = value
            end,

            hasStatusEffect = function()
                return true
            end,
        }

        buffs.tick(mate)
        simulation = simulation + 10
        vars.SQUAD_FOOD_UNTIL = 0
        buffs.restore(player, mate, { id = 1 })
        assert(vars.SQUAD_FOOD_UNTIL - simulation == 80)
    end)

    it('credits an externally completed Venture once when polling resumes', function()
        local wall = 100000
        local finish = wall + 300
        local completion = {}
        local acknowledged = {}
        local function lines(entries)
            return
            {
                lines = function()
                    local i = 0
                    return function()
                        i = i + 1
                        return entries[i]
                    end
                end,

                close = function()
                end,
            }
        end

        local ioStub = {}
        ioStub.open = function(path, mode)
            if path:match('/in%.txt$') then
                return lines(completion)
            elseif path:match('/away%.txt$') then
                return lines({ string.format('pauseuser|1|%d|Camp', finish) })
            elseif path:match('/out%.txt$') then
                if mode == 'r' then
                    return lines({})
                end

                return
                {
                    write = function(_, value)
                        table.insert(acknowledged, value)
                    end,

                    close = function()
                    end,
                }
            end
        end

        local osStub =
        {
            time = function()
                return wall
            end,
        }
        local globalsForVenture = setmetatable({ io = ioStub, os = osStub }, { __index = _G })
        local loadVenture = assert(loadfile('modules/custom/lua/squad_ventures.lua'))
        local venture = setfenv(loadVenture, globalsForVenture)()

        local reward = 0
        local poll
        local vars = {}
        local entity =
        {
            getName = function()
                return 'Pauseuser'
            end,

            getID = function()
                return 0
            end,

            setLocalVar = function(_, name, value)
                vars[name] = value
            end,

            getLocalVar = function(_, name)
                return vars[name] or 0
            end,

            addGil = function(_, amount)
                reward = reward + amount
            end,

            timer = function(_, _, callback)
                poll = callback
            end,
        }
        local mate = { slot = 1, id = 1, name = 'Mira' }
        assert(venture.away(entity, mate))

        local function noop()
        end

        venture.onGameIn(entity, function()
            return { mate }
        end, noop, noop)

        wall = wall + 3600
        completion = { 'pause-venture|Pauseuser|42|Camp|1:0' }
        assert(reward == 0 and #acknowledged == 0)
        assert(venture.away(entity, mate) == nil)

        poll(entity)
        poll(entity)
        assert(reward == 42 and #acknowledged == 1 and acknowledged[1] == 'pause-venture|ok\n')
    end)
end)
