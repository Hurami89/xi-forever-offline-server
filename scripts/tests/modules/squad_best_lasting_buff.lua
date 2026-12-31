-----------------------------------
-- XI: Forever Offline (2026-12-29) "best of Protectra / Protect / Shellra / Shell" keeps to the highest tier the mate has: it
-- replaces a weaker one between fights and waits for its MP instead of going down a tier (gambits_container.cpp
-- ReplacesWeakerBuff, mob_spell_container.cpp BestLastingBuff; "Keep buffs up": squad_smart.lua). Cures still go down.
--
-- Run: xi_test --file squad_best_lasting_buff
-----------------------------------
local F = dofile('modules/custom/tests/lib_squad_fight.lua')
local S = xi.magic.spell

-- (wake: a mate low on MP sits down to rest between fights, and then no rule would be asked at all)
local function row(target, cond, action)
    return { on = true, target = target, cond = cond, ooc = true, wake = true, action = action }
end

local SETS =
{
    { num = 1, id = 'test.lasting.ra', name = 'Protectra and Shellra', job = 'WHM', rules =
    {
        row('PARTY', { 'NOT_STATUS', 'PROTECT' }, { 'family', 'PROTECTRA' }),
        row('PARTY', { 'NOT_STATUS', 'SHELL' }, { 'family', 'SHELLRA' }),
    } },
    { num = 2, id = 'test.lasting.one', name = 'Protect', job = 'WHM', rules = { row('PARTY', { 'NOT_STATUS', 'PROTECT' }, { 'family', 'PROTECT' }) } },
    { num = 3, id = 'test.lasting.keep', name = 'Keep buffs up', job = 'WHM', rules = { row('SELF', { 'ALWAYS' }, { 'keepbuffs', 32 + 64 }) } },
    { num = 4, id = 'test.lasting.cure', name = 'Cure', job = 'WHM', rules = { row('PARTY', { 'HPP_LT', 75 }, { 'family', 'CURE' }) } },
    { num = 5, id = 'test.lasting.sub', name = 'A support job Protectra', job = 'BLM', rules = { row('PARTY', { 'NOT_STATUS', 'PROTECT' }, { 'family', 'PROTECTRA' }) } },
}

local PROTECTRA = { S.PROTECTRA, S.PROTECTRA_II, S.PROTECTRA_III, S.PROTECTRA_IV, S.PROTECTRA_V }
local SHELLRA   = { S.SHELLRA, S.SHELLRA_II, S.SHELLRA_III, S.SHELLRA_IV, S.SHELLRA_V }

describe('Squad V2: a lasting buff keeps to its highest tier #exhaustive', function()
    local player

    before_each(function()
        F.startClock()
        F.useRuleSets(SETS)
        player = F.player()
    end)

    after_each(function()
        F.cleanUp(player)
        F.stopClock()
    end)

    -- how often each spell was cast: "129 x1"
    local function casts(m)
        local out = {}
        for id, n in pairs(m.cast) do
            out[#out + 1] = string.format('%d x%d', id, n)
        end

        table.sort(out)
        return table.concat(out, ', ')
    end

    local function give(m, effect, tier)
        for _, who in ipairs({ player, m.body() }) do
            who:delStatusEffect(effect)
            if tier ~= nil then
                who:addStatusEffect(effect, { power = 20, duration = 1800, origin = who, tier = tier })
            end
        end
    end

    local function tierOf(who, effect)
        local e = who:getStatusEffect(effect)
        return e ~= nil and e:getTier() or 0
    end

    -- a mate with every tier; its MP held at mp while time goes on (a mate that rests would get it back)
    local function healer(num, top)
        local m = F.mate(player, { job = xi.job.WHM, sub = xi.job.BLM, set = num })
        local b = m.body()
        for _, list in ipairs({ PROTECTRA, SHELLRA }) do
            for tier, id in ipairs(list) do
                if tier <= (top or 5) then
                    b:addSpell(id)
                else
                    b:delSpell(id)
                end
            end
        end

        F.advance(45) -- (its spell list is read again, and its first casts are over before anything is counted)
        return m
    end

    local function run(m, seconds, mp, stop)
        m.cast = {}
        F.advance(seconds, function()
            if mp ~= nil then
                m.body():setMP(mp)
            end

            return stop ~= nil and stop() or false
        end)
    end

    it('replaces IV with V between fights, once', function()
        local m = healer(1)
        give(m, xi.effect.PROTECT, 4)
        give(m, xi.effect.SHELL, 4)
        run(m, 90, m.body():getMaxMP())
        assert(casts(m) == '129 x1, 134 x1', 'cast ' .. casts(m) .. F.story())
        for _, who in ipairs({ player, m.body() }) do
            assert(tierOf(who, xi.effect.PROTECT) == 5 and tierOf(who, xi.effect.SHELL) == 5, 'V is not on both' .. F.story())
        end
    end)

    it('leaves a higher one, and one without a tier, alone', function()
        local m = healer(1, 4)
        give(m, xi.effect.PROTECT, 5)
        give(m, xi.effect.SHELL, 0)
        run(m, 45, m.body():getMaxMP())
        assert(casts(m) == '', 'cast ' .. casts(m) .. F.story())
    end)

    it('waits for the MP of V instead of casting IV', function()
        local m = healer(1)
        give(m, xi.effect.PROTECT)
        give(m, xi.effect.SHELL, 5)
        run(m, 45, 70) -- (IV costs 65, V 84)
        assert(casts(m) == '', 'with 70 MP it cast ' .. casts(m) .. F.story())
        run(m, 60, m.body():getMaxMP())
        assert(casts(m) == '129 x1', 'with its MP back it cast ' .. casts(m) .. F.story())
    end)

    it('takes the best it can ever pay for when V costs more than all its MP', function()
        local m = healer(1)
        give(m, xi.effect.PROTECT)
        give(m, xi.effect.SHELL, 5)
        local b = m.body()
        b:addMod(xi.mod.MP, 70 - b:getMaxMP())
        b:updateHealth()
        assert(b:getMaxMP() >= 65 and b:getMaxMP() < 84, 'its max MP is ' .. b:getMaxMP())
        run(m, 60, b:getMaxMP())
        assert(casts(m) == '128 x1', 'cast ' .. casts(m) .. F.story())
    end)

    it('replaces nothing in a fight', function()
        F.monster(player, 'Forest_Hare') -- (the player goes to it, so the mate comes there)
        local m = healer(1)
        local mob = F.monster(player, 'Forest_Hare')
        F.engage(player, m, mob) -- (the healer stands back: only the fight counts)
        assert(player:isEngaged(), 'no fight' .. F.story())
        give(m, xi.effect.PROTECT, 4)
        give(m, xi.effect.SHELL)
        run(m, 45, m.body():getMaxMP())
        assert(casts(m) == '134 x1', 'the missing Shell only was expected, cast ' .. casts(m) .. F.story())
    end)

    it('does the same for the single Protect', function()
        local m = healer(2)
        m.body():addSpell(S.PROTECT_IV)
        F.advance(45)
        give(m, xi.effect.PROTECT, 3)
        run(m, 90, m.body():getMaxMP())
        assert(casts(m) == '46 x2', 'cast ' .. casts(m) .. F.story())
    end)

    it('does the same in Keep buffs up', function()
        local m = healer(3)
        give(m, xi.effect.PROTECT, 4)
        give(m, xi.effect.SHELL)
        run(m, 45, 80) -- (Shellra IV costs 75, V 93)
        assert(casts(m) == '', 'with 80 MP it cast ' .. casts(m) .. F.story())
        run(m, 90, m.body():getMaxMP())
        assert(casts(m) == '129 x1, 134 x1', 'cast ' .. casts(m) .. F.story())
    end)

    it('still goes down a tier for a Cure', function()
        local m = healer(4)
        player:setHP(math.floor(player:getMaxHP() / 2))
        run(m, 30, 10, function()
            return next(m.cast) ~= nil
        end)
        assert(m.cast[S.CURE] ~= nil, 'cast ' .. casts(m) .. F.story())
    end)

    it('leaves it to the White Mage when a support job has a lower one', function()
        local m = healer(1)
        local s = F.mate(player, { job = xi.job.BLM, sub = xi.job.WHM, set = 5 })
        s.body():addSpell(S.PROTECTRA)
        s.body():addSpell(S.PROTECTRA_II)
        F.advance(120) -- (it leaves the spell to the White Mage for 20 s in a minute: that minute starts anew)
        for _, who in ipairs({ player, m.body(), s.body() }) do
            who:delStatusEffect(xi.effect.PROTECT)
            who:addStatusEffect(xi.effect.SHELL, { power = 20, duration = 1800, origin = who, tier = 5 })
        end

        s.cast = {}
        run(m, 90, m.body():getMaxMP())
        assert(casts(m) == '129 x1' and casts(s) == '', 'the White Mage cast ' .. casts(m) .. ', the other ' .. casts(s) .. F.story())
    end)
end)
