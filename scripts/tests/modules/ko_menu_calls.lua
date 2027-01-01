-----------------------------------
-- Replay the squad panel chat packet up to the V2 handler. Use a private card.
-----------------------------------
local ffi = require('ffi')

describe('Squad panel Call while knocked out', function()
    local roster, call
    before_each(function()
        roster, call = rawget(_G, 'GetSquad'), xi.recruits.callMate
    end)

    after_each(function()
        rawset(_G, 'GetSquad', roster)
        xi.recruits.callMate = call
    end)

    local function submit(arg, dead)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 30 })
        local id = player:getID()
        local card =
        {
            id = 987654, name = 'Menuwhm', slot = 1, mjob = xi.job.WHM, race = 1, nation = 0,
            jobs = { [xi.job.WHM] = { level = 30 } },
        }
        local called = 0
        local looked = 0
        rawset(_G, 'GetSquad', function(owner)
            if owner == id then
                looked = looked + 1
                return { card }
            end

            return roster(owner)
        end)

        xi.recruits.callMate = function(owner, mate, timed)
            if owner:getID() == id and mate.id == card.id and timed and owner:isDead() == dead then
                called = called + 1
            end

            return true
        end

        if dead then
            player:setHP(0)
            xi.test.world:tick(xi.tick.ZONE)
            assert(player:isDead())
        end

        local packet = ffi.new('uint8_t[134]')
        ffi.copy(packet + 6, '!squad call ' .. arg)
        player.packets:send(0x0B5, packet, assert(ffi.sizeof(packet)))
        xi.test.world:tick()
        assert(looked > 0, 'the test roster was not consulted')
        assert(called == 1, 'expected one timed V2 call, got ' .. called)
    end

    it('passes a slot call from a standing player', function()
        submit('1', false)
    end)

    it('passes a slot call from a fallen player', function()
        submit('1', true)
    end)

    it('passes Call all from a fallen player', function()
        submit('all', true)
    end)
end)

-- First call creates a recruit character. Keep this off shared databases.
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('Fallen owner calls a V2 healer', function()
    local player, card, id
    local slot = 1
    after_each(function()
        if id then
            xi.recruits.dismiss(player, tostring(id), true, 'player')
            BotLogout(id)
            xi.test.world:tick()
            xi.test.world:skipTime(11)
        end

        if player and card then
            for _, row in ipairs(GetSquad(player:getID())) do
                if row.id == card and row.slot == slot then
                    DeleteSquadMate(player:getID(), slot)
                    break
                end
            end
        end

        xi.recruits.forgetState()
        id, card, player = nil, nil, nil
    end)

    local function callAndRaise(arg, name)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 40 })
        local owner = player:getID()
        assert(owner >= 20000000 and owner < 21000000 and #GetSquad(owner) == 0, 'expected an empty test roster')
        card = SaveSquadMate(owner, slot, { name = name, race = xi.race.HUME_M, mjob = xi.job.WHM })
        assert(card and card > 0, 'missing White Mage card')
        SetSquadJob(card, xi.job.WHM, 40, 0)

        player:setHP(0)
        xi.test.world:tick(xi.tick.ZONE)
        xi.test.world:skipTime(5)
        assert(player:isDead() and not player:hasRaiseTractorMenu(), 'owner is not waiting for a Raise')
        local packet = ffi.new('uint8_t[134]')
        ffi.copy(packet + 6, string.format('!squad call %s', arg))
        player.packets:send(0x0B5, packet, assert(ffi.sizeof(packet)))
        xi.test.world:tick()
        id = assert(xi.recruits.bodyOf(owner, card), 'call did not create the healer')
        local start = os.time()
        for second = 1, 20 do
            xi.recruits.tick(start + second)
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            -- Membership can precede the recruit kit and its job by SETTLE_S.
            local bot = GetPlayerByID(id)
            if player:getPartySize() == 2 and bot and bot:getMainJob() == xi.job.WHM and bot:getMainLvl() == 40 then
                break
            end
        end

        local healer = assert(GetPlayerByID(id), 'healer did not log in')
        assert(player:isDead() and player:getPartySize() == 2, 'healer did not join the fallen owner')
        assert(healer:getMainJob() == xi.job.WHM and healer:getMainLvl() == 40,
            string.format('unexpected healer job %d or level %d', healer:getMainJob(), healer:getMainLvl()))
        if not healer:hasSpell(xi.magic.spell.RAISE) then
            healer:addSpell(xi.magic.spell.RAISE)
        end

        healer:setMP(healer:getMaxMP())
        healer:setGambitsEnabled(true)
        healer:removeAllGambits()
        healer:setLocalVar('SQUAD_REST_RULES', 1)
        healer:addGambit(ai.t.PARTY_FALLEN, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.RAISE })
        for _ = 1, 30 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if player:hasRaiseTractorMenu() then
                break
            end
        end

        local report = healer:getGambitReports()[1] or {}
        assert(player:hasRaiseTractorMenu(), string.format('no Raise offered, reason %s', report.reason))
        player.actions:acceptRaise()
        xi.test.world:skipTime(10)
        xi.test.world:tick()
        assert(player:getHP() > 0 and player:getPartySize() == 2, 'owner did not return to the same party')
    end

    it('accepts a Raise after calling a White Mage by slot at zero HP', function()
        callAndRaise('1', 'Kosingle')
    end)

    it('accepts a Raise after Call all at zero HP', function()
        callAndRaise('all', 'Kohealer')
    end)
end)
