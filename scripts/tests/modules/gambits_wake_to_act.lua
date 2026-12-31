-----------------------------------
-- A resting member's rules: only those marked "Wake to act" run, and between fights with full MP its support rules as well.
-----------------------------------
describe('Gambits of a resting member', function()
    local leader
    local healer
    local casts

    local function advance(seconds)
        for _ = 1, seconds do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    local function isSeated()
        return healer:getAnimation() == xi.animation.HEALING
    end

    -- the healer sits beside its hurt leader, with this share of its MP
    local function sitDown(mpp)
        healer:setMP(math.floor(healer:getMaxMP() * mpp / 100))
        healer:addStatusEffect(xi.effect.HEALING, { origin = healer })
        healer:setAnimation(xi.animation.HEALING)
        assert(isSeated(), 'the healer should sit')
    end

    local function cureBelow(hpp)
        healer:addGambit(ai.t.PARTY, { ai.c.HPP_LT, hpp }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.CURE })
    end

    before_each(function()
        leader = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75 })
        healer = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WHM, level = 75 })
        leader.actions:inviteToParty(healer)
        healer.actions:acceptPartyInvite()
        xi.test.world:tick()
        assert(leader:getPartySize() == 2, 'expected a party of two')
        healer:setPos(leader:getPos())
        healer:addSpell(xi.magic.spell.CURE)
        healer:addSpell(xi.magic.spell.PROTECT)
        healer:setHP(healer:getMaxHP())
        leader:setHP(math.floor(leader:getMaxHP() * 0.3))
        advance(5)

        casts = {}
        healer:addListener('MAGIC_USE', 'TEST_WAKE_TO_ACT', function(_, _, spell)
            table.insert(casts, spell:getID())
        end)
        healer:setGambitsEnabled(true, leader)
        healer:removeAllGambits()
    end)

    after_each(function()
        healer:removeListener('TEST_WAKE_TO_ACT')
        healer:removeAllGambits()
        healer:setGambitsEnabled(false)
    end)

    it('stays seated for a rule that is not marked', function()
        cureBelow(75)
        sitDown(50)
        advance(12)
        assert(#casts == 0 and isSeated(), 'an unmarked Cure stood it up')
    end)

    it('stays seated for one that is not marked with the rest rules of a plan', function()
        healer:setLocalVar('SQUAD_REST_RULES', 1)
        cureBelow(75)
        sitDown(50)
        advance(12)
        healer:setLocalVar('SQUAD_REST_RULES', 0)
        assert(#casts == 0 and isSeated(), 'an unmarked Cure stood it up')
    end)

    it('stands up for a marked rule, and runs no other while it is up', function()
        healer:addGambit(ai.t.SELF, { ai.c.NOT_STATUS, xi.effect.PROTECT }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.PROTECT })
        healer:addGambit(ai.t.PARTY, { { ai.c.HPP_LT, 75 }, { ai.c.WAKE, 0 } }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.CURE })
        sitDown(50)
        for _ = 1, 12 do
            advance(1)
            if #casts > 0 then
                break
            end
        end

        assert(casts[1] == xi.magic.spell.CURE, 'expected the marked Cure, saw ' .. tostring(casts[1]))
        leader:setHP(leader:getMaxHP())
        advance(3)
        assert(#casts == 1, 'an unmarked rule ran before it sat again')
    end)

    it('runs its support rules between fights once its MP is full', function()
        cureBelow(75)
        sitDown(100)
        advance(12)
        assert(casts[1] == xi.magic.spell.CURE, 'expected a Cure at full MP, saw ' .. tostring(casts[1]))
    end)
end)
