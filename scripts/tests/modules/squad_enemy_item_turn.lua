-----------------------------------
-- Reproduce the Beastmasters' Terroanima rule on two test clients.
-- Run with XI_MAIN_SQUAD_ALLIANCES=1 on an isolated test database.
-----------------------------------
if not xi.squad or not xi.squad.alliancesOn() then
    return
end

describe('Use in turn on an enemy item', function()
    local members = {}
    local bottle = xi.item.BOTTLE_OF_TERROANIMA

    after_each(function()
        for _, mate in ipairs(members) do
            mate:removeListener('TEST_ANIMA_TURN')
            mate:removeAllGambits()
            mate:setGambitsEnabled(false)
        end
    end)

    it('shares Then wait across two Beastmasters even after a refused request', function()
        local leader = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        local enemy = leader.entities:moveTo('Wild_Rabbit')
        enemy:respawn()
        xi.test.world:skipTime(7)
        enemy:setUnkillable(true)
        enemy:setMobMod(xi.mobMod.NO_MOVE, 1)
        enemy:setAutoAttackEnabled(false)
        enemy:setMobAbilityEnabled(false)
        enemy:setMagicCastingEnabled(false)
        leader:setUnkillable(true)
        enemy:updateClaim(leader)
        enemy:updateEnmity(leader)
        for _ = 1, 2 do
            local mate = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BST, level = 75 })
            table.insert(members, mate)
            leader.actions:inviteToParty(mate)
            mate.actions:acceptPartyInvite()
            xi.test.world:tick()
            mate.actions:move(enemy:getXPos() + 6, enemy:getYPos(), enemy:getZPos())
            mate:setUnkillable(true)
            mate:setGambitsEnabled(true, leader)
            mate:removeAllGambits()
            mate:addItem(bottle)
            assert(mate:hasItem(bottle))
        end

        assert(leader:getPartySize() == 3)
        xi.test.world:skipTime(5)
        leader:engage(enemy:getTargID())
        for _, mate in ipairs(members) do
            mate:engage(enemy:getTargID())
        end

        xi.test.world:skipTime(3)
        local requests = 0
        for _, mate in ipairs(members) do
            assert(mate:isEngaged())
            -- No registered bot sessions in xi_test. Use a native test-client packet.
            -- The first dispatch is a false positive: it creates no item state.
            local client = mate
            mate:addListener('SQUAD_ITEM_REQUEST', 'TEST_ANIMA_TURN', function(actor, id, _, target)
                assert(id == bottle and target:getID() == enemy:getID())
                requests = requests + 1
                if requests > 1 and client:hasItem(bottle) then
                    client.actions:useItem(enemy, client:findItem(bottle):getSlotID())
                end

                actor:setLocalVar('SQUAD_ITEM_USED', 1)
            end)

            local row = mate:addGambit(ai.t.TARGET, { { ai.c.ALWAYS, 0 }, { ai.c.IN_TURN, 1 } }, { ai.r.ITEM, ai.s.SPECIFIC, bottle }, 30)
            assert(row and row ~= '')
        end

        local first
        local second
        for tick = 1, 140 do
            xi.test.world:tick()
            local left = 0
            for _, mate in ipairs(members) do
                if mate:hasItem(bottle) then
                    left = left + 1
                end
            end

            if left == 1 and not first then
                first = tick
            elseif left == 0 then
                second = tick
                break
            end
        end

        -- One world tick is 400 ms. Permit a tick of rounding at the boundary.
        assert(first and first < 45, 'a refused packet must leave the turn open')
        assert(second and second - first >= 74, 'the second Terroanima must wait 30 seconds and then go off')
    end)
end)
