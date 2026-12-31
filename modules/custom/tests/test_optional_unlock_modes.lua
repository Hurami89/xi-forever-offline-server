-- Who Guslam makes a Dancer, Scholar, Geomancer or Rune Fencer (late/optional_jobs_unlock.lua): Era+ characters like
-- anyone else, plain Era characters never, nobody with the switch off (2026-12-27, Hurami).
--   luajit test_optional_unlock_modes.lua <server root>
local ROOT = assert(arg[1], 'usage: test_optional_unlock_modes.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. l)
    end
end

local ids, nextId = {}, 1000
xi =
{
    settings = { main = { ENABLE_SCH_DNC = 1, ENABLE_GEO_RUN = 1 } },
    job      = { DNC = 19, SCH = 20, GEO = 21, RUN = 22 },
    item     = setmetatable({}, { __index = function(_, k)
        if ids[k] == nil then
            nextId = nextId + 2
            ids[k] = nextId
        end

        return ids[k]
    end }),
    msg      = { channel = { SYSTEM_3 = 1 } },
    player   = {},
}
Module = { new = function() return { addOverride = function() end } end }
package.preload['modules/module_utils'] = function() return true end
npcUtil =
{
    tradeHasExactly = function(trade, want)
        return type(want[1]) == 'table' and trade.id == want[1][1] and trade.n == want[1][2]
    end,
    giveItem = function(player, id)
        player.items[id] = true
        return true
    end,
}
dofile(ROOT .. '/modules/custom/late/optional_jobs_unlock.lua')
local U = xi.optionalUnlock

-- the modes as late/hardcore.lua answers them
local modes = { ERA = 6, mode = function(p) return p.hc end, eraPlus = function(p) return p.hc == 6 and p.plus end }
local function player(mode, plus)
    local p = { hc = mode, plus = plus == true, jobs = {}, items = {}, said = {}, taken = false }
    p.hasJob            = function(self, job) return self.jobs[job] == true end
    p.unlockJob         = function(self, job) self.jobs[job] = true end
    p.getMainLvl        = function() return 30 end
    p.getFreeSlotsCount = function() return 5 end
    p.confirmTrade      = function(self) self.taken = true end
    p.printToPlayer     = function(self, text) self.said[#self.said + 1] = text end
    p.vars              = {}
    p.getCharVar        = function(self, name) return self.vars[name] or 0 end
    p.setCharVar        = function(self, name, value) self.vars[name] = value end
    p.hasItem           = function(self, id) return self.items[id] == true end
    p.addItem           = function(self, id)
        self.items[id] = true
        return true
    end
    return p
end

local function hand(row)
    return { id = row.trade[1][1], n = row.trade[1][2], getItemCount = function() return row.trade[1][2] end }
end

local cases = { { 0, false, 'a regular character', true }, { 1, false, 'Iron', true }, { 4, false, 'Randomized', true },
                { 6, true, 'Era+', true }, { 6, false, 'Era', false } }
for _, withModes in ipairs({ true, false }) do
    xi.hardcore = withModes and modes or nil
    for _, c in ipairs(cases) do
        local may = c[4] or not withModes
        for _, row in ipairs(U.JOBS) do
            local p = player(c[1], c[2])
            check(#U.lines(p) == (may and 4 or 0), c[3] .. ': the lines of !af')
            check((U.onTrade(p, nil, hand(row)) == true) == may, c[3] .. ': Guslam and ' .. row.title)
            check(p:hasJob(row.job) == may and p.taken == may, c[3] .. ': becomes a ' .. row.title .. ', and pays only then')
            -- what Guslam adds: the bell a Geomancer needs, the great sword of the Rune Fencer's own quest (2026-12-29)
            local gift = ({ [21] = xi.item.MATRE_BELL, [22] = xi.item.SOWILO_CLAYMORE })[row.job]
            check(row.gift == gift, row.title .. ': the gift in the table')
            check((next(p.items) ~= nil) == (may and gift ~= nil) and (gift == nil or p:hasItem(gift) == may), c[3] .. ': the gift with ' .. row.title)
            if row.job == 22 then
                check((p:getCharVar(U.CLAYMORE_VAR) == 1) == may, c[3] .. ': the claymore is noted as given')
                check(U.claymoreOnce(p) == false, c[3] .. ': no second claymore at the next login')
            end
        end
    end
end

-- A Rune Fencer from before the gift gets the claymore at a login, once
xi.hardcore = modes
do
    local CLAYMORE = xi.item.SOWILO_CLAYMORE
    local old = player(0)
    old.jobs[22] = true
    check(U.claymoreOnce(old) == true and old:hasItem(CLAYMORE), 'an earlier Rune Fencer gets the claymore')
    check(#old.said == 1 and old.said[1]:find('Sowilo Claymore', 1, true) ~= nil, 'and is told so')
    old.items[CLAYMORE] = nil
    check(U.claymoreOnce(old) == false and not old:hasItem(CLAYMORE), 'thrown away: it stays gone')

    local full = player(0)
    full.jobs[22] = true
    full.getFreeSlotsCount = function() return 0 end
    check(U.claymoreOnce(full) == false and not full:hasItem(CLAYMORE) and full:getCharVar(U.CLAYMORE_VAR) == 0, 'full bags: nothing yet')
    full.getFreeSlotsCount = function() return 1 end
    check(U.claymoreOnce(full) == true and full:hasItem(CLAYMORE), 'room made: the claymore at the next login')

    local has = player(0)
    has.jobs[22], has.items[CLAYMORE] = true, true
    check(U.claymoreOnce(has) == false and has:getCharVar(U.CLAYMORE_VAR) == 1 and #has.said == 0, 'already holds one: noted, no second')

    check(U.claymoreOnce(player(0)) == false, 'not a Rune Fencer: no claymore')
    local era = player(6, false)
    era.jobs[22] = true
    check(U.claymoreOnce(era) == false and next(era.items) == nil, 'a plain Era character: no claymore')
    xi.settings.main.ENABLE_GEO_RUN = 0
    local off = player(0)
    off.jobs[22] = true
    check(U.claymoreOnce(off) == false and next(off.items) == nil, 'switch off: no claymore')
    xi.settings.main.ENABLE_GEO_RUN = 1
end

xi.hardcore = modes
xi.settings.main.ENABLE_SCH_DNC, xi.settings.main.ENABLE_GEO_RUN = 0, 0
for _, row in ipairs(U.JOBS) do
    local p = player(6, true)
    check(not U.onTrade(p, nil, hand(row)) and not p:hasJob(row.job), 'switch off: no ' .. row.title .. ' for Era+')
end

print(string.format('optional unlock modes: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
