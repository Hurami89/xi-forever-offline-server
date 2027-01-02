-----------------------------------
-- Creates a temporary squad body. Run only on an isolated, disposable database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('V2 Red Mage Convert', function()
    local id, leader, slot, card
    after_each(function()
        if id then
            xi.recruits.dismiss(leader, tostring(id), true, 'player')
            BotLogout(id)
            xi.test.world:tick()
            xi.test.world:skipTime(11)
        end

        if card and leader then
            for _, row in ipairs(GetSquad(leader:getID())) do
                if row.id == card and row.slot == slot then
                    DeleteSquadMate(leader:getID(), slot)
                    break
                end
            end
        end

        xi.recruits.forgetState()
    end)

    local function redMage(prefix)
        id, leader, slot, card = nil, nil, nil, nil
        local zone, job = xi.zone.WEST_RONFAURE, xi.job.RDM
        leader = xi.test.world:spawnPlayer({ zone = zone, job = job, level = 75 })
        local owner = leader:getID()
        assert(owner >= 20000000 and owner < 21000000, 'expected a test character')
        local cards = GetSquad(owner)
        slot = (#cards > 0 and cards[#cards].slot or 0) + 1
        local name = string.format('%s%c%c', prefix, 97 + owner % 26, 97 + slot % 26)
        card = SaveSquadMate(owner, slot, { name = name, race = xi.race.HUME_M, mjob = job })
        assert(card and card > 0)
        SetSquadJob(card, job, 75, 0)
        local e = { owner = owner, mate = card, name = name, mn = name, on = leader:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = 75 }
        local p = leader:getPos()
        id = BotCreateSquad(name, xi.race.HUME_M, 0, job, xi.nation.SANDORIA, zone, p.x + 1, p.y, p.z, e)
        assert(id and id > 0)
        xi.recruits.forgetState()
        assert(BotLogin(id))
        local bot = assert(GetPlayerByID(id))
        local state = assert(xi.bots.state(id))
        state.token, state.thoughtAt = nil, nil
        bot:unlockJob(job)
        if bot:getMainJob() ~= job then
            bot:changeJob(job)
        end

        bot:setLevel(75)
        bot:updateHealth()
        assert(BotJoinParty(id, owner), 'recruit did not join its owner')
        xi.test.world:skipTime(5)
        assert(bot:getMainJob() == job and bot:getMainLvl() == 75, 'expected a level 75 RDM')
        -- Isolate the one action from follow-up Gambit spells.
        if bot:getGambitsEnabled() then
            bot:removeAllGambits()
        end

        return bot
    end

    local function checkOwner(expectedHP, expectedMP)
        -- Verify the last value sent to the owner's party UI as well as server state.
        local reader = require('scripts.tests.helpers.packet_reader')
        local sentHP, sentMP
        for _, packet in ipairs(leader.packets:getIncoming()) do
            if (packet.type == 0x0DD or packet.type == 0x0DF) and packet.size >= 16 and reader.readU32(packet.data, 4) == id then
                sentHP, sentMP = reader.readU32(packet.data, 8), reader.readU32(packet.data, 12)
            end
        end

        assert(sentHP == expectedHP and sentMP == expectedMP, string.format('owner received HP %s MP %s', tostring(sentHP), tostring(sentMP)))
    end

    it('restores MP after a recruit uses Convert through BotAbility', function()
        local bot = redMage('Rdmswap')
        local uses, casts = 0, 0
        bot:addListener('ABILITY_STATE_EXIT', 'V2_CONVERT_EXIT', function(_, ability)
            if ability:getID() == xi.jobAbility.CONVERT then
                uses = uses + 1
            end
        end)

        bot:addListener('MAGIC_START', 'V2_CONVERT_CAST', function()
            casts = casts + 1
        end)

        local hp, mp = 143, 25
        assert(bot:getMaxHP() > hp and bot:getMaxMP() > hp)
        bot:setHP(hp)
        bot:setMP(mp)
        assert(bot:getHP() == hp and bot:getMP() == mp)
        leader.packets:clear()
        assert(BotAbility(id, xi.jobAbility.CONVERT, bot), 'Convert packet was refused')
        xi.test.world:tickEntity(bot)
        -- An injected action is accepted before the ability state has necessarily exited.
        xi.test.world:skipTime(4)
        xi.test.world:tick()
        local function check(when)
            assert(casts == 0, 'an intervening spell used MP')
            assert(bot:getHP() == mp and bot:getMP() == hp, string.format(
                '%s expected HP %d MP %d, got HP %d MP %d with %d Convert exits',
                when, mp, hp, bot:getHP(), bot:getMP(), uses))
            assert(uses == 1, 'expected one completed Convert')
        end

        check('after execution and tick')
        xi.test.world:skipTime(2)
        check('two seconds later')
        checkOwner(mp, hp)
        bot:removeListener('V2_CONVERT_EXIT')
        bot:removeListener('V2_CONVERT_CAST')
    end)

    it('caps Convert at the current MP limit and accounts for an equipment change and Cure', function()
        local bot = redMage('Rdmcure')
        local cure = xi.magic.spell.CURE
        if not bot:hasSpell(cure) then
            bot:addSpell(cure)
        end

        if bot:getEquipID(xi.slot.HEAD) ~= 0 then
            bot:unequipItem(xi.slot.HEAD)
        end

        bot:updateHealth()
        local base = bot:getMaxMP()
        bot:addItem(xi.item.SILVER_HAIRPIN)
        bot:equipItem(xi.item.SILVER_HAIRPIN, nil, xi.slot.HEAD)
        bot:updateHealth()
        local cap = bot:getMaxMP()
        assert(cap > base and bot:getMaxHP() > cap, 'expected extra MP from the hairpin')
        bot:setHP(bot:getMaxHP())
        bot:setMP(25)
        leader.packets:clear()
        assert(BotAbility(id, xi.jobAbility.CONVERT, bot))
        xi.test.world:tickEntity(bot)
        xi.test.world:skipTime(4)
        xi.test.world:tick()
        assert(bot:getHP() == 25 and bot:getMP() == cap, 'Convert must fill the equipped MP pool')
        checkOwner(25, cap)

        bot:unequipItem(xi.slot.HEAD)
        bot:updateHealth()
        assert(bot:getMaxMP() == base and bot:getMP() == base, 'only MP above the new cap should be lost')
        leader.packets:clear()
        assert(BotCast(id, cure, bot))
        xi.test.world:tickEntity(bot)
        xi.test.world:skipTime(5)
        xi.test.world:tick()
        local left = base - GetSpell(cure):getMPCost()
        assert(bot:getHP() > 25 and bot:getMP() == left, 'expected one self Cure paid from the swapped MP')
        checkOwner(bot:getHP(), left)
    end)
end)
