-----------------------------------
-- (2027-01-02) MEASUREMENT, no pass or fail of speed: what Gear > "When to wear" costs with a full alliance, the player and 17
-- New squad mates in one fight. Each job has 32 gear sets with a piece in every slot but the weapons, all different pieces, so the
-- mates really carry and change that much. First the handing out of all those pieces (out of a fight), and whether they fit; then
-- no list, a common list (12 rows) and the largest (60 rows), twice, in the same fight.
-- Only with XI_TEST_DISPOSABLE_ALLIANCE=1, XI_MAIN_SQUAD_ALLIANCES=1 (else parties 2 and 3 are free bots) and XI_TEST_GEARWHEN_PERF=1, on a disposable database, with nothing else busy on the
-- computer. Written to XI_TEST_GEARWHEN_OUT (log/gearwhen_perf.txt). XI_TEST_GEARWHEN_SECONDS: seconds per list (20).
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' or os.getenv('XI_TEST_GEARWHEN_PERF') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')
local ffi = require('ffi')
pcall(ffi.cdef, 'int QueryPerformanceCounter(int64_t *c); int QueryPerformanceFrequency(int64_t *f);')
local out = ffi.new('int64_t[1]')
ffi.C.QueryPerformanceFrequency(out)
local FREQ = tonumber(out[0])
local function clock() -- milliseconds
    ffi.C.QueryPerformanceCounter(out)
    return tonumber(out[0]) * 1e3 / FREQ
end

local SECONDS = tonumber(os.getenv('XI_TEST_GEARWHEN_SECONDS')) or 20
local function say(...)
    local file = assert(io.open(os.getenv('XI_TEST_GEARWHEN_OUT') or 'log/gearwhen_perf.txt', 'a'))
    file:write('[alliance perf] ', string.format(...), '\n')
    file:close()
end

local J = xi.job
local JOBS = { J.PLD, J.WHM, J.WAR, J.MNK, J.BRD, J.BLM, J.RDM, J.THF, J.DRK, J.BST, J.RNG, J.SAM, J.NIN, J.DRG, J.SMN, J.WHM, J.BLM }
local SLOTS = { 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
local SETS = 32 -- (2027-01-02: was 16)
local COMMON = { 'mfight;0;2;', 'midle;0;1;', 'ma;3;4;', 'sk33;0;5;', 'sk34;0;6;', 'sk36;0;7;', 'sk40;0;8;', 'ws;0;9;', 'ja;0;10;', 'ma;0;11;mpb50', 'mfight;0;12;hrb85', 'mfight;0;13;hate' }

local function largest()
    local rows = { 'mfight;0;2;', 'midle;0;1;', 'mrest;0;3;', 'ma;4;5;', 'ja;0;6;', 'ws;0;7;', 'ra;8;9;' }
    local conds = { 'mpb50', 'hate', 'hpb75', 'lva3', 'pet', 'nm', 'sj13', 'st43', 'and(night,or(mpb50,hpb30))', 'and(lva1,hate)' }
    for i = 1, 20 do
        rows[#rows + 1] = 'mfight;0;' .. (i % SETS + 1) .. ';' .. (i % 4 == 0 and 'hrb' .. (60 + i) or conds[i % #conds + 1])
    end

    for i = 1, 20 do
        rows[#rows + 1] = 'ma;0;' .. ((i + 16) % SETS + 1) .. ';' .. (i % 4 == 0 and 'wd' or conds[i % #conds + 1])
    end

    while #rows < 60 do
        rows[#rows + 1] = 'sp' .. (100 + #rows) .. ';0;' .. (#rows % SETS + 1) .. ';'
    end

    return rows
end

describe('MEASURE: "When to wear" in a full alliance', function()
    local G = require('modules/custom/lua/squad_gearsets')
    local W = require('modules/custom/lua/squad_gearwhen')
    local player, mob
    local ids, cards = {}, {}

    after_each(function()
        if player:getAllianceSize() > 6 then
            BotAllianceBreakup(player:getID())
        end

        for i = #ids, 1, -1 do
            BotLeaveParty(ids[i])
            xi.recruits.dismiss(player, tostring(ids[i]), true, 'player')
            BotLogout(ids[i])
        end

        F.advance(1)
        for slot in pairs(cards) do
            DeleteSquadMate(player:getID(), slot)
        end

        xi.recruits.forgetState()
        if mob then
            pcall(function() mob:despawn() end)
        end

        F.bodies = {}
        F.stopClock()
    end)

    local function lists(rows)
        local list = {}
        for i, text in ipairs(rows) do
            list[i] = assert(W.readRow(text), text)
        end

        for _, job in ipairs(JOBS) do
            assert(W.save(player, job, list))
        end

        xi.v2.gearswap.changed(player)
    end

    it('17 mates', function()
        assert(xi.squad.alliancesOn(), 'run it with XI_MAIN_SQUAD_ALLIANCES=1')
        F.startClock(true)
        player = F.player({ job = J.WAR })
        player.entities:moveTo('Wild_Rabbit')
        for i, job in ipairs(JOBS) do
            local name = string.format('Perf%c%c%c', 96 + i, 97 + player:getID() % 26, 97 + math.random(0, 25))
            local card = SaveSquadMate(player:getID(), i, { name = name, race = xi.race.HUME_M, face = 0, mjob = job })
            assert(card and card > 0, 'no card ' .. i)
            cards[i] = card
            SetSquadJob(card, job, 75, 0)
            local id, why = BotCreateSquad(name, xi.race.HUME_M, 0, job, xi.nation.SANDORIA, xi.zone.WEST_RONFAURE,
                player:getXPos() + i % 5, player:getYPos(), player:getZPos() + math.ceil(i / 5),
                { owner = player:getID(), mate = card, name = name, mn = name, on = player:getName(), at = os.time(), seen = os.time(),
                    out = 1, mj = job, ml = 75, built = 1 })
            assert(id and id > 0, tostring(why))
            ids[i] = id
            xi.recruits.forgetState()
            assert(BotLogin(id))
            local b = assert(GetPlayerByID(id))
            if b:getMainJob() ~= job then
                b:unlockJob(job)
                b:changeJob(job)
            end

            b:setLevel(75)
            b:setUnkillable(true)
            F.bodies[id] = true
        end

        for i = 1, 5 do
            assert(BotJoinParty(ids[i], player:getID()), 'party 1, place ' .. i)
        end

        for _, head in ipairs({ 6, 12 }) do
            for i = head + 1, head + 5 do
                assert(BotJoinParty(ids[i], ids[head]), 'place ' .. i)
            end

            assert(BotAllianceJoin(ids[head], player:getID()))
        end

        assert(player:getAllianceSize() == 18, 'not 18')
        F.advance(20, function()
            for _, id in ipairs(ids) do
                if not GetPlayerByID(id):getGambitsEnabled() then
                    return false
                end
            end

            return true
        end)
        local on = 0
        for _, id in ipairs(ids) do
            on = on + (GetPlayerByID(id):getGambitsEnabled() and 1 or 0)
        end

        say('%d mates in an alliance of %d, %d with their rules in', #ids, player:getAllianceSize(), on)

        -- every set of a job, no piece twice in a job
        local seenJob, perJob = {}, {}
        for i, job in ipairs(JOBS) do
            if not seenJob[job] then
                seenJob[job] = true
                local body, used, sets = GetPlayerByID(ids[i]), {}, {}
                for n = 1, G.MAX do
                    sets[n] = {}
                end

                for _, slot in ipairs(SLOTS) do
                    local n = 1
                    for _, e in ipairs(GetSquadGearChoices(slot, job, 75, 200)) do
                        if n <= G.MAX and not used[e.id] and body:canEquipItem(e.id, true) and (GetSquadItemInfo(e.id).rslot or 0) == 0 then
                            used[e.id], sets[n][slot], n = true, e.id, n + 1
                        end
                    end
                end

                local pieces = 0
                for n = 1, G.MAX do
                    for _ in pairs(sets[n]) do
                        pieces = pieces + 1
                    end

                    assert(G.save(player, job, 'Set ' .. n, sets[n]))
                end

                perJob[job] = pieces
            end
        end

        -- handing it all out
        local K = xi.recruits.kit
        lists(largest())
        local dress, worst, looks, full, most, least = 0, 0, 0, 0, 0, 999
        for i, id in ipairs(ids) do
            local body = GetPlayerByID(id)
            repeat -- (a portion at a look: K.ISSUE_MAX)
                local t = clock()
                K.now(body)
                t = clock() - t
                dress, worst, looks = dress + t, math.max(worst, t), looks + 1
            until not K.more[id] or looks > 2000
            local has, want = 0, 0
            for item in pairs(K.swapNeed(body, player, xi.recruits.mateRow(player:getID(), cards[i]))) do
                want = want + 1
                has = has + (body:getItemCount(item) > 0 and 1 or 0)
            end

            most, least = math.max(most, want), math.min(least, body:getFreeSlotsCount())
            if has == want then
                full = full + 1
            else
                say('   %s (job %d): %d of %d pieces, %d free in its inventory, %d in its wardrobes', body:getName(), body:getMainJob(), has, want,
                    body:getFreeSlotsCount(), K.wardrobeRoom(body))
            end
        end

        say('handed out: %.0f ms for all in %d portions, the longest portion %.0f ms; %d of %d carry every piece (at most %d pieces; fewest free places in an inventory %d)',
            dress, looks, worst, full, #ids, most, least)
        local t = clock()
        for _, id in ipairs(ids) do
            K.now(GetPlayerByID(id))
        end

        say('looked at again, nothing to hand out: %.1f ms a mate', (clock() - t) / #ids)
        t = clock()
        for i, id in ipairs(ids) do
            K.swapNeed(GetPlayerByID(id), player, xi.recruits.mateRow(player:getID(), cards[i]))
        end

        say('the count of the pieces alone: %.2f ms a mate', (clock() - t) / #ids)

        -- the fight
        mob = F.monster(player, 'Wild_Rabbit')
        mob:setMobAbilityEnabled(false)
        mob:setAutoAttackEnabled(false)
        mob:setMaxHP(6000000)
        mob:setHP(6000000)
        player.actions:engage(mob)
        F.advance(15)

        local swap, real, depth = xi.v2.gearswap, {}, 0
        local used, count, long = 0, {}, 0
        for _, f in ipairs({ 'tick', 'before', 'started', 'after' }) do
            real[f], count[f] = swap[f], 0
            swap[f] = function(...)
                depth = depth + 1
                local t0 = clock()
                local a, b = real[f](...)
                t0 = clock() - t0
                depth = depth - 1
                if depth == 0 then
                    used, count[f], long = used + t0, count[f] + 1, math.max(long, t0)
                end

                return a, b
            end
        end

        -- and inside it: the looks into the database, and the map server's own work of putting pieces on (when it can be wrapped)
        local part, parts = { info = 0, equip = 0 }, { info = 0, equip = 0 }
        local rawInfo = GetSquadItemInfo
        rawset(_G, 'GetSquadItemInfo', function(id)
            local t0 = clock()
            local a = rawInfo(id)
            if depth > 0 then
                part.info, parts.info = part.info + clock() - t0, parts.info + 1
            end

            return a
        end)
        local base = rawget(_G, 'CBaseEntity')
        local okE, rawEquip = pcall(function() return base.equipItem end)
        okE = okE and rawEquip ~= nil and pcall(function()
            base.equipItem = function(b, ...)
                local t0 = clock()
                rawEquip(b, ...)
                if depth > 0 then
                    part.equip, parts.equip = part.equip + clock() - t0, parts.equip + 1
                end
            end
        end)
        say('putting on is %smeasured by itself', okE and '' or 'NOT ')

        for round = 1, 2 do
            for _, case in ipairs({ { 'no list', {} }, { 'common', COMMON }, { 'largest', largest() } }) do
                lists(case[2])
                F.advance(4)
                used, long = 0, 0
                part.info, part.equip, parts.info, parts.equip = 0, 0, 0, 0
                count.tick, count.before, count.started, count.after = 0, 0, 0, 0
                local whole, turns, longest = {}, 0, 0
                local began = clock()
                while turns * F.TICK < SECONDS do
                    local till = began + (turns + 1) * F.TICK * 1000
                    while clock() < till do
                    end

                    local t0 = clock()
                    xi.test.world:tick()
                    t0 = clock() - t0
                    turns = turns + 1
                    whole[turns], longest = t0, math.max(longest, t0)
                    for _, id in ipairs(ids) do
                        local b = GetPlayerByID(id)
                        b:setMP(b:getMaxMP())
                        b:setHP(b:getMaxHP())
                    end
                end

                table.sort(whole)
                local sum, fighting = 0, 0
                for _, t0 in ipairs(whole) do
                    sum = sum + t0
                end

                for _, id in ipairs(ids) do
                    fighting = fighting + (GetPlayerByID(id):isEngaged() and 1 or 0)
                end

                local secs = turns * F.TICK
                say('round %d %-8s rows %2d | gear %.2f ms a second = %.2f %% of one core, longest call %.1f ms | server a turn: average %.1f, middle %.1f, longest %.1f ms | %d actions, %d mates engaged',
                    round, case[1], #case[2], used / secs, used / secs / 10, long, sum / turns, whole[math.ceil(turns / 2)], longest, count.before, fighting)
                say('      of the gear time: %.0f ms in %d looks into the database, %.0f ms in %d pieces put on', part.info, parts.info, part.equip, parts.equip)
            end
        end

        for f, g in pairs(real) do
            swap[f] = g
        end

        rawset(_G, 'GetSquadItemInfo', rawInfo)
        if okE then
            base.equipItem = rawEquip
        end

        assert(on == #ids and full == #ids, 'not every mate took part or carries its pieces: see the figures')
    end)
end)
