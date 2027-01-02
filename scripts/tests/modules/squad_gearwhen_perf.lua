-----------------------------------
-- (2027-01-01) MEASUREMENT, no pass or fail of speed: what Gear > "When to wear" costs the map server. Five New squad mates of five
-- jobs fight one monster for 45 seconds: no list, a common list (10 rows), the largest one (60 rows, many with
-- conditions). Written per case to log/gearwhen_perf.txt (XI_TEST_GEARWHEN_OUT): the time in the gear swap code (modules/custom/v2/gearswap.lua) and its share of the whole.
-- Only with XI_TEST_GEARWHEN_PERF=1, on an isolated, disposable database. Run it with nothing else busy on the computer.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' or os.getenv('XI_TEST_GEARWHEN_PERF') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')
local okF, ffi = pcall(require, 'ffi')
assert(okF, 'no ffi: no clock that is fine enough')
pcall(ffi.cdef, 'int QueryPerformanceCounter(int64_t *c); int QueryPerformanceFrequency(int64_t *f);')
local out = ffi.new('int64_t[1]')
ffi.C.QueryPerformanceFrequency(out)
local FREQ = tonumber(out[0])
local function clock() -- microseconds
    ffi.C.QueryPerformanceCounter(out)
    return tonumber(out[0]) * 1e6 / FREQ
end

local SECONDS = 45
local function say(text)
    local file = assert(io.open(os.getenv('XI_TEST_GEARWHEN_OUT') or 'log/gearwhen_perf.txt', 'a'))
    file:write(text, '\n')
    file:close()
end

local RING, CAP = xi.item.COPPER_RING, 12496
local JOBS = { xi.job.WAR, xi.job.WHM, xi.job.BLM, xi.job.RDM, xi.job.BRD }
local COMMON = { 'mfight;0;2;', 'midle;0;1;', 'ma;1;0;', 'sk33;0;2;', 'sk34;0;2;', 'sk36;0;2;', 'sk40;0;2;', 'ws;0;2;', 'ja;0;1;', 'ma;0;1;mpb50' }

local function largest()
    local rows = { 'mfight;0;2;', 'midle;0;1;', 'mrest;0;1;', 'ma;1;0;', 'ja;0;1;', 'ws;0;2;', 'ra;1;2;' }
    local conds = { 'mpb50', 'hpb75', 'night', 'day', 'nm', 'tpa1000', 'st43', 'and(night,or(mpb50,hpb30))' }
    for i = 1, 20 do
        rows[#rows + 1] = 'mfight;0;' .. (i % 2 + 1) .. ';' .. conds[i % #conds + 1]
    end

    for i = 1, 20 do
        rows[#rows + 1] = 'ma;0;' .. (i % 2 + 1) .. ';' .. (i % 4 == 0 and 'wd' or conds[i % #conds + 1])
    end

    while #rows < 60 do
        rows[#rows + 1] = 'sp' .. (100 + #rows) .. ';0;1;'
    end

    return rows
end

describe('MEASURE: what "When to wear" costs', function()
    local player, mob
    local G = require('modules/custom/lua/squad_gearsets')
    local W = require('modules/custom/lua/squad_gearwhen')

    before_each(function()
        F.startClock(true)
        player = F.player()
    end)

    after_each(function()
        F.cleanUp(player)
        if mob then
            pcall(function() mob:despawn() end)
            mob = nil
            F.advance(1)
        end

        F.stopClock()
    end)

    local function measure(name, rows)
        for _, job in ipairs(JOBS) do
            assert(W.save(player, job, {}))
            assert(G.save(player, job, 'One', { [xi.slot.RING1] = RING }) and G.save(player, job, 'Two', { [xi.slot.HEAD] = CAP }))
            local list = {}
            for i, text in ipairs(rows) do
                list[i] = assert(W.readRow(text), text)
            end

            assert(W.save(player, job, list))
        end

        G.forget()
        W.forget()
        mob = F.monster(player, 'Wild_Rabbit')
        mob:setMobAbilityEnabled(false)
        mob:setAutoAttackEnabled(false)
        mob:setMaxHP(600000)
        mob:setHP(600000)
        local mates = {}
        for i, job in ipairs(JOBS) do
            mates[i] = F.mate(player, { job = job })
            for _, id in ipairs({ RING, CAP }) do
                if not mates[i].body():hasItem(id) then
                    mates[i].body():addItem(id)
                end
            end
        end

        player.actions:engage(mob)
        F.advance(15) -- (the first dressing and the walk are not counted)

        local swap, real, depth = xi.v2.gearswap, {}, 0
        local used, count, worst = {}, {}, {}
        for _, f in ipairs({ 'tick', 'before', 'started', 'after' }) do
            real[f], used[f], count[f], worst[f] = swap[f], 0, 0, 0
            swap[f] = function(...)
                depth = depth + 1
                local t = clock()
                local a, b = real[f](...)
                t = clock() - t
                depth = depth - 1
                if depth == 0 then -- (after inside tick counts as tick)
                    used[f], count[f], worst[f] = used[f] + t, count[f] + 1, math.max(worst[f], t)
                end

                return a, b
            end
        end

        -- (as F.advance with the real clock, and the server's own part of each turn timed)
        local whole, turns, longest = 0, 0, 0
        while turns * F.TICK < SECONDS do
            local till = os.clock() + F.TICK
            while os.clock() < till do
            end

            local t = clock()
            xi.test.world:tick()
            t = clock() - t
            whole, turns, longest = whole + t, turns + 1, math.max(longest, t)
            F.now = F.now + F.TICK
            for _, m in ipairs(mates) do
                m.body():setMP(m.body():getMaxMP())
                m.body():setHP(m.body():getMaxHP())
            end
        end

        local total = 0
        for f, g in pairs(real) do
            swap[f] = g
            total = total + used[f]
        end

        say(string.format('[gearwhen perf] %-9s rows %2d | gear code %.3f ms a second for 5 mates = %.2f %% of one core | the whole server %.2f ms a turn (longest %.1f), gear %.2f %% of it', name,
            #rows, total / 1000 / SECONDS, total / 1000 / SECONDS / 10, whole / 1000 / turns, longest / 1000, total / whole * 100))
        for _, f in ipairs({ 'tick', 'before', 'started', 'after' }) do
            say(string.format('[gearwhen perf]    %-8s %6d calls, average %7.1f us, longest %8.1f us', f, count[f], count[f] > 0 and used[f] / count[f] or 0, worst[f]))
        end
        assert(count.tick > 0 and count.before > 0, 'nothing was measured' .. F.story())
    end

    it('no list', function() measure('no list', {}) end)
    it('a common list', function() measure('common', COMMON) end)
    it('the largest list', function() measure('largest', largest()) end)
end)
