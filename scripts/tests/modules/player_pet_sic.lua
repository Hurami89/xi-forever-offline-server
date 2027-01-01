-----------------------------------
-- A charmed pet is eligible for Sic even without the earlier jug-pet era override.
-----------------------------------
describe('Player Beastmaster Sic target', function()
    it('uses stock Reward and added Sic on a charmed pet with a distant enemy', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.BST, level = 75 })
        local function ticks(n)
            for _ = 1, n do
                xi.test.world:skipTime(1)
                xi.test.world:tick()
            end
        end

        local rabbit = player.entities:moveTo(17186822)
        local target = player.entities:get(17186823)
        rabbit:respawn()
        target:respawn()
        ticks(5)
        player:setUnkillable(true)
        for _, mob in ipairs({ rabbit, target }) do
            mob:setUnkillable(true)
            mob:setMobMod(xi.mobMod.NO_MOVE, 1)
            mob:setAutoAttackEnabled(false)
        end

        target:setMaxHP(6000)
        target:setHP(6000)
        player:setPos(rabbit:getXPos() + 1, rabbit:getYPos(), rabbit:getZPos())
        player:charm(rabbit, 600)
        local pet = assert(player:getPet(), 'charm did not attach the pet')
        assert(pet:isCharmed() and pet:hasTPMoves(), 'expected a charmed rabbit with TP moves')
        player:setPos(target:getXPos() + 2, target:getYPos(), target:getZPos())
        player:lookAt(target:getPos())
        target:updateClaim(player)
        target:updateEnmity(player)
        player:engage(target:getTargID())
        ticks(2)
        player:setPos(target:getXPos() + 12, target:getYPos(), target:getZPos())
        player:lookAt(target:getPos())
        pet:setPos(player:getXPos() + 1, player:getYPos(), player:getZPos())
        pet:setMobMod(xi.mobMod.NO_MOVE, 1)
        pet:setAutoAttackEnabled(false)
        pet:setTP(0)
        pet:engage(target:getTargID())
        ticks(2)
        assert(player:isEngaged() and pet:getTarget(), 'both owner and pet must have a target')
        assert(player:checkDistance(pet) < 4 and player:checkDistance(target) > 4 + target:getHitboxSize() + player:getHitboxSize())
        local food = xi.item.PET_FOOD_ALPHA_BISCUIT
        player:addItem(food, 2)
        player:equipItem(food, nil, xi.slot.AMMO)
        assert(player:getEquipID(xi.slot.AMMO) == food)
        pet:setHP(math.floor(pet:getMaxHP() / 4))
        local hp = pet:getHP()
        player:setGambitsEnabled(true)
        local member = require('modules/custom/lua/gambits_member')
        local owner = assert(GetPlayerByID(player:getID()))
        assert(member.install(owner, owner), 'could not install stock rules for the player')
        assert(player:getLocalVar('SQUAD_PET_RULES') == 3, 'stock pet rows missing')
        player:addGambit(ai.t.SELF, { ai.c.HAS_PET, 0 }, { ai.r.JA, ai.s.SPECIFIC, xi.jobAbility.SIC })
        ticks(18)
        local reports = player:getGambitReports()
        local report = reports[#reports] or {}
        assert(player:getItemCount(food) == 1 and pet:getHP() > hp, string.format(
            'stock Reward failed, HP %d to %d, food %d', hp, pet:getHP(), player:getItemCount(food)))
        assert(pet:getLocalVar('sicQueued') == 1 or player:hasRecast(xi.recast.ABILITY, GetAbility(xi.jobAbility.SIC):getRecastID()),
            'Sic did not reach the nearby pet, reason ' .. tostring(report.reason))
    end)
end)
