-----------------------------------
-- XI: Forever Offline (2026-12-30) "Sneak + Trick Attack, then weapon skill" on a thief that closes a skillchain: both abilities go
-- before the close, and the close still lands (gambits_sata.h AbilitySeesOpening, WindowNeedsHurry; TryUseSataWhenReady). Before,
-- Trick Attack was left out whenever the squad's shortcut used Sneak Attack, so it was both or one from fight to fight.
--
-- In real time (F.startClock(true)): the engine measures these waits with the program's clock.
-- Run: xi_test --file squad_sata_close
-----------------------------------
local F = dofile('modules/custom/tests/lib_squad_fight.lua')

local SA, TA = xi.jobAbility.SNEAK_ATTACK, xi.jobAbility.TRICK_ATTACK
local LATEST = 8.8 -- (the last use, 5.2 s, the ability's 2 s and two ticks; a tick is 0.8 s here: 0.4 s waited, 0.4 s added)
local TIMES  = 5 -- (which way Sneak Attack goes depends on where the rules' 2-3 s pass falls)

-- the engine's own clock, in seconds
local function now()
    return xi.test.world:getSteadyTime()
end

local SETS =
{
    { num = 1, id = 'test.sata.close', name = 'Close with both', job = 'THF', rules =
    {
        { on = true, target = 'SELF', conds = { { 'TP_GTE', 1000 }, { 'SC_AVAILABLE', of = 'ENEMY' } }, action = { 'sata', 'VIPER_BITE' } },
    } },
    { num = 2, id = 'test.sata.any', name = 'Both, then the weapon skill', job = 'THF', rules =
    {
        { on = true, target = 'SELF', conds = { { 'TP_GTE', 1000 } }, action = { 'sata', 'VIPER_BITE' } },
    } },
    { num = 3, id = 'test.sata.tank', name = 'A player tank', job = 'THF', rules =
    {
        { on = true, target = 'SELF', conds = { { 'TP_GTE', 1000 }, { 'SC_AVAILABLE', of = 'ENEMY' } }, action = { 'sata', 'BEST' } },
    } },
}

describe('Squad V2: Sneak Attack and Trick Attack before a weapon skill that closes #exhaustive', function()
    local player, mob, m

    before_each(function()
        F.startClock()
        F.useRuleSets(SETS)
        player = nil
    end)

    after_each(function()
        F.cleanUp(player)
        F.stopClock()
    end)

    local function start(num)
        if num == 3 then
            -- Settle the recruit on the controller's clock before opening the chain.
            F.startClock(true)
            xi.recruits.forgetState()
            player = F.player({ job = xi.job.PLD, level = 47 })
            local jobs = require('modules/custom/lua/squad_jobs')
            assert(jobs.setRole(player, nil, 17), 'could not assign a player tank')
        else
            player = F.player()
        end

        F.monster(player, 'Forest_Hare') -- (the player goes to it, so the mate comes there)
        m   = F.mate(player, { job = xi.job.THF, level = num == 3 and 47 or 75, set = num, gear = { { xi.item.BRONZE_KNIFE, xi.slot.MAIN } } })
        mob = F.monster(player, 'Forest_Hare')
        assert(F.engage(player, m, mob), 'the thief does not fight' .. F.story())
        m.body():setSkillLevel(xi.skill.DAGGER, num == 3 and 1400 or 2690)
        m.at = {}
        m.body():addListener('ABILITY_USE', 'TEST_SATA_JA', function(_, _, ability)
            m.at[#m.at + 1] = ability:getID() == SA and 'SA' or ability:getID() == TA and 'TA' or tostring(ability:getID())
            F.note('%s %.1f s after the opening', m.at[#m.at], now() - (m.openedAt or 0))
        end)
        m.body():addListener('WEAPONSKILL_USE', 'TEST_SATA_WS', function(entity)
            m.at[#m.at + 1] = 'WS'
            m.wsAfter = now() - (m.openedAt or 0)
        end)
        F.startClock(true)
        F.log = {}
    end

    -- an opening on the monster, the thief with the TP for one weapon skill: what it does until the weapon skill has gone
    local function round(property, wait)
        local b = m.body()
        b:setTP(0)
        b:delStatusEffect(xi.effect.SNEAK_ATTACK)
        b:delStatusEffect(xi.effect.TRICK_ATTACK)
        b:resetRecasts()
        mob:delStatusEffect(xi.effect.SKILLCHAIN)
        F.advance(wait)
        m.at, m.wsAfter = {}, nil
        mob:addStatusEffect(xi.effect.SKILLCHAIN, { power = property, tier = 0, duration = 10, origin = player })
        m.openedAt = now()
        F.note('opening')
        m.body():setTP(1000)
    end

    local function untilWs(seconds)
        F.advance(seconds, function()
            return m.wsAfter ~= nil
        end)
        return table.concat(m.at, ' ')
    end

    it('uses Trick Attack for a Best close with a PLD47 player assigned to Tank', function()
        start(3)
        assert(player:getMainJob() == xi.job.PLD and player:getMainLvl() == 47)
        local thief = m.body()
        assert(thief:getMainLvl() == 47)
        assert(SquadPreferWeaponSkills(thief, { xi.weaponskill.VIPER_BITE }) == 1)
        mob:addEnmity(thief, 8000, 8000)
        round(xi.skillchainType.LIQUEFACTION, 4)
        assert(player:getLocalVar('SQUAD_ROLE') == 17, 'player tank role was lost')
        assert(xi.bots.trickAnchor(thief, mob, thief):getID() == player:getID(), 'tank out of reach')
        local did = untilWs(12)
        assert((did == 'SA TA WS' or did == 'TA SA WS') and m.wsAfter <= LATEST, 'did ' .. did .. F.story())
    end)

    it('closes with both, every time', function()
        start(1)
        local both = 0
        for i = 1, TIMES do
            round(xi.skillchainType.LIQUEFACTION, 3 + i * 0.5)
            local did = untilWs(12)
            F.note('round %d: %s, the weapon skill %.1f s after the opening', i, did, m.wsAfter or -1)
            assert(m.wsAfter and m.wsAfter > 3 and m.wsAfter <= LATEST, 'the close did not land in the window' .. F.story())
            if did == 'SA TA WS' or did == 'TA SA WS' then
                both = both + 1
            end
        end

        print('[sata]' .. F.story())
        assert(both == TIMES, string.format('both in %d of %d', both, TIMES) .. F.story())
    end)

    it('closes without them when neither is ready', function()
        start(1)
        round(xi.skillchainType.LIQUEFACTION, 3)
        m.body():addRecast(xi.recast.ABILITY, GetAbility(SA):getRecastID(), 60)
        m.body():addRecast(xi.recast.ABILITY, GetAbility(TA):getRecastID(), 60)
        local did = untilWs(12)
        assert(did == 'WS' and m.wsAfter <= LATEST, 'did ' .. did .. F.story())
    end)

    it('waits for both when its weapon skill does not close the skillchain that is there', function()
        start(2)
        for i = 1, 3 do
            round(xi.skillchainType.SCISSION, 2) -- (Viper Bite does not chain on it)
            m.body():setTP(0)
            F.advance(3.4 + i * 0.4) -- the window is open when the thief gets its TP
            m.at, m.wsAfter = {}, nil
            m.body():setTP(1000)
            local did = untilWs(14)
            F.note('round %d: %s', i, did)
            assert(did == 'SA TA WS' or did == 'TA SA WS', 'did ' .. did .. F.story())
        end
    end)
end)
