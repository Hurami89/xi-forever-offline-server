-----------------------------------
-- Drive the actual zone and ejection timers without a live reservation.
-----------------------------------
describe('Dynamis-Beaucedine expiration', function()
    local area = xi.zone.DYNAMIS_BEAUCEDINE
    local text = zones[area].text
    local function run()
        local p = { vars = {}, messages = {}, timers = {}, zone = area }
        local zone = { vars = {} }
        local dyna =
        {
            getZoneMessageID = xi.dynamis.getZoneMessageID,
            dynaIDLookup = { [area] = { entryZone = xi.zone.BEAUCEDINE_GLACIER } },
            dynaInfoEra  = { [area] = { ejectPos = { 0, 0, 0, 0, xi.zone.BEAUCEDINE_GLACIER } } },
        }
        local expiration = string.format('[DYNA]ExpirationTime_%s', area)
        local vars = { [expiration] = 1000 }
        local env = { xi = { dynamis = dyna, region = xi.region, zone = xi.zone }, now = 1000 }
        setmetatable(env, { __index = _G })
        function env.require()
            return true
        end

        function env.GetSystemTime()
            return env.now
        end

        function env.GetServerVariable(key)
            return vars[key] or 0
        end

        function env.SetServerVariable(key, value)
            vars[key] = value
        end

        function env.GetZone()
            return zone
        end

        function zone:getID()
            return area
        end

        function zone:getPlayers()
            return { p }
        end

        function zone:resetLocalVars()
            self.vars = {}
        end

        function p:getLocalVar(key)
            return self.vars[key] or 0
        end

        function p:setLocalVar(key, value)
            self.vars[key] = value
        end

        zone.setLocalVar = p.setLocalVar
        zone.getLocalVar = p.getLocalVar
        p.setCharVar = p.setLocalVar
        function p:getName()
            return 'Tester'
        end

        function p:getZoneID()
            return self.zone
        end

        function p:getCurrentRegion()
            return xi.region.DYNAMIS
        end

        function p:timer(ms, fn)
            table.insert(self.timers, { ms = ms, fn = fn })
        end

        function p:messageSpecial(id, amount, minutes)
            table.insert(self.messages, { id, amount, minutes })
        end

        function p:disengage()
            self.stopped = true
        end

        function p:startCutscene(id)
            assert(not self.cutscene, 'duplicate ejection')
            self.cutscene = id
        end

        function p:setPos(x, y, z, rot, zoneId)
            self.zone = zoneId
        end

        function dyna.isGM()
            return false
        end

        function dyna.hasHourglass()
            assert(env.now < 1000, 'checked a spent hourglass')
            return true
        end

        for _, path in ipairs({ 'scripts/globals/dynamis/dynamis_system.lua', 'scripts/globals/dynamis/ejection.lua' }) do
            setfenv(assert(loadfile(path)), env)()
        end

        function dyna.clearParticipants()
        end

        function dyna.despawnAll()
        end

        return dyna, zone, p, env
    end

    it('displays the final 30 seconds and uses singular and plural units', function()
        local dyna, zone, p = run()
        assert(text.DYNAMIS_TIME_UPDATE_1 == 7341 and text.DYNAMIS_TIME_UPDATE_2 == 7342)
        for _, row in ipairs({
            { 30, text.DYNAMIS_TIME_UPDATE_2, 30, 0 },
            { 1, text.DYNAMIS_TIME_UPDATE_1, 1, 0 },
            { 60, text.DYNAMIS_TIME_UPDATE_1, 1, 1 },
            { 120, text.DYNAMIS_TIME_UPDATE_2, 2, 1 },
            { 180, text.DYNAMIS_TIME_UPDATE_2, 3, 1 },
            { 600, text.DYNAMIS_TIME_UPDATE_2, 10, 1 },
        }) do
            dyna.dynamisTimeWarning(zone, 1000 + row[1])
            local msg = table.remove(p.messages)
            assert(msg[1] == row[2] and msg[2] == row[3] and msg[3] == row[4], tostring(row[1]))
        end

        dyna.dynamisTimeWarning(zone, 1000)
        assert(#p.messages == 0)
    end)

    it('warns about lost clearance instead of fishing during the 30 second grace period', function()
        local dyna, _, p = run()
        dyna.ejectPlayer(p)
        assert(#p.timers == 2 and p.timers[1].ms == 2000 and p.timers[2].ms == 30000)
        p.timers[1].fn(p)
        local warning = p.messages[1]
        assert(#p.messages == 1 and warning[1] == 7178 and warning[2] == 0 and warning[3] == 30)
        assert(not p.stopped)
        p.timers[2].fn(p)
        assert(p.stopped and p.timers[3].ms == 2000 and p.timers[4].ms == 12000)
        p.timers[3].fn(p)
        assert(p.cutscene == 100 and #p.messages == 1)
    end)

    it('uses the same clearance warning with no grace on forced removal', function()
        local dyna, _, p = run()
        dyna.ejectPlayer(p, true)
        assert(#p.timers == 2 and p.timers[1].ms == 2000 and p.timers[2].ms == 2000)
        p.timers[1].fn(p)
        local warning = p.messages[1]
        assert(#p.messages == 1 and warning[1] == 7178 and warning[2] == 0 and warning[3] == 0)
        p.timers[2].fn(p)
        assert(p.stopped and p.timers[3].ms == 4000 and p.timers[4].ms == 14000)
    end)

    it('ends the run once at the deadline without starting a missing-glass timer', function()
        local dyna, zone, p, env = run()
        env.now = 999
        dyna.dynamisTick(zone)
        assert(not p.stopped and #p.timers == 0)
        env.now = 1000
        dyna.dynamisTick(zone)
        assert(p.stopped and #p.messages == 1 and p.messages[1][1] == 7344)
        assert(#p.timers == 2 and p.timers[1].ms == 2000 and p.timers[2].ms == 12000)
        p.timers[1].fn(p)
        assert(p.cutscene == 100)
        p.timers[2].fn(p)
        assert(p.zone == xi.zone.BEAUCEDINE_GLACIER)
    end)

    it('supersedes pending grace at expiry and invalidates old callbacks on re-entry', function()
        local dyna, zone, p = run()
        dyna.ejectPlayer(p)
        assert(#p.timers == 2 and p.timers[2].ms == 30000 and not p.stopped)
        dyna.dynamisTick(zone)
        p.timers[1].fn(p)
        p.timers[2].fn(p)
        assert(#p.messages == 1 and #p.timers == 4)
        dyna.resetEjectState(p)
        p.timers[3].fn(p)
        p.timers[4].fn(p)
        assert(not p.cutscene and p.zone == area)
    end)
end)
