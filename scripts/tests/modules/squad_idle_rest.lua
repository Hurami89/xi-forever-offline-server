-----------------------------------
-- A spell request can time out while Escape or Teleport is still casting.
-----------------------------------
describe('Module: squad idle rest', function()
    it('fills the Idle MP cap without interrupting healing or removing Regen', function()
        local body = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME, job = xi.job.WHM, level = 75 })
        body:addItem(xi.item.COPPER_HAIRPIN)
        body:setHP(body:getMaxHP())
        body:setMP(body:getMaxMP())
        body:addStatusEffect(xi.effect.REGEN, { power = 1, duration = 60, origin = body })
        body:addStatusEffect(xi.effect.HEALING, { origin = body })
        local mp = body:getMP()
        local state = { resting = true }
        stub('xi.v2.gearswap.finishRest', function(bot)
            if bot:getEquipID(xi.slot.HEAD) == xi.item.COPPER_HAIRPIN then
                return false
            end

            bot:equipItem(xi.item.COPPER_HAIRPIN, nil, xi.slot.HEAD)
            return true
        end)

        assert(not xi.bots.idleRestDone(body, state, false, 100, false))
        assert(body:getMaxMP() > mp and body:getMP() == mp)
        assert(body:hasStatusEffect(xi.effect.HEALING) and body:hasStatusEffect(xi.effect.REGEN))
        body:setMP(body:getMaxMP())
        assert(xi.bots.idleRestDone(body, state, false, 100, false))
        assert(state.restTopUp == nil)
    end)

    it('waits for the cast and distinguishes logout from intentional healing', function()
        local caster = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local leader = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local bot = {}
        function bot:getID()
            return caster:getID()
        end
        function bot:getCurrentAction()
            return xi.action.category.MAGIC_CASTING
        end

        assert(xi.bots.idleRestBusy(bot, leader, {}, false))
        assert(not xi.bots.idleRestBusy(caster, leader, {}, false))
        local leaving = {}
        function leaving:hasStatusEffect(effect)
            return effect == xi.effect.LEAVEGAME
        end

        assert(xi.bots.idleRestBusy(caster, leaving, {}, false))
        assert(xi.bots.idleRestBusy(caster, leaving, {}, true))
    end)
end)
