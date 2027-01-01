-----------------------------------
-- The first call converts a saved Ninja card into a persistent V2 character.
-- Use only a disposable world with synthetic accounts.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('V2 Ninja scrolls on first call', function()
    local player, card, id, slot, oldLoad, oldValue, override
    local config = 'modules/custom/lua/squad_config'
    local spell = xi.magic.spell
    local party = require('modules/custom/lua/bots_party')
    local locked = require('modules/custom/lua/squad_spells_locked')
    local members = xi.v2.member

    before_each(function()
        oldLoad, oldValue = package.preload[config], package.loaded[config]
        package.preload[config] = function()
            return { spell_scrolls = true, call_cooldown_min = 0 }
        end

        override = members.override('spells') or 'preset'
        members.setOverride('spells', 'on')
        player = xi.test.world:spawnPlayer({ zone = xi.zone.SOUTHERN_SAN_DORIA, job = xi.job.WAR, level = 75 })
        local owner = player:getID()
        assert(owner >= 20000000 and owner < 21000000)
        assert(squadScrollsOn(player) and party.scrollsOn(nil, true), 'scroll switch was not enabled')
        local rows = GetSquad(owner)
        slot = (#rows > 0 and rows[#rows].slot or 0) + 1
        card = SaveSquadMate(owner, slot, { name = 'Scrollninja', race = xi.race.HUME_M, mjob = xi.job.NIN })
        assert(card and card > 0, 'no Ninja card')
        SetSquadJob(card, xi.job.NIN, 40, 0)
    end)

    after_each(function()
        package.preload[config], package.loaded[config] = oldLoad, oldValue
        members.setOverride('spells', override)
        party.scrollsOn(nil, true)
        if player then
            party.scrollsOn(nil, true, player)
        end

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

    it('keeps missing scrolls locked from the away sheet through town shopping and a level change', function()
        local owner = player:getID()
        local function sheet()
            local lines = {}
            local context = { jobNames = { [xi.job.NIN] = 'NIN' }, spellKey = SQUAD_SPELL_KEY }
            function context.say(_, line)
                lines[#lines + 1] = line
            end

            locked.sheet(player, { id = card, mjob = xi.job.NIN }, 40, 0, 0, GetSquadUnlocks(owner), context)
            return table.concat(lines, '\n')
        end

        assert(sheet():find('lockedspell|kurayami_ichi|19|NIN', 1, true), 'missing away row')
        xi.squad.command(player, 'call', tostring(slot))
        id = assert(xi.recruits.bodyOf(owner, card), 'call did not convert the saved card')
        local start = os.time()
        for second = 1, 16 do
            xi.recruits.tick(start + second)
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        local ninja = assert(GetPlayerByID(id))
        assert(ninja:getMainJob() == xi.job.NIN and ninja:getMainLvl() == 40, 'wrong active card')
        assert(members.perk(ninja, 'spells') and player:getPartySize() == 2, 'expected a sharing member')
        assert(ninja:hasSpell(spell.UTSUSEMI_ICHI), 'level 12 spell missing')
        assert(not ninja:hasSpell(spell.KURAYAMI_ICHI) and not ninja:hasSpell(spell.UTSUSEMI_NI), 'unearned spells on first call')
        assert(sheet():find('lockedspell|kurayami_ichi|19|NIN', 1, true), 'missing live row')
        ninja:addGil(100000)
        local gil = ninja:getGil()
        assert(party.buyScrolls(ninja) == 0 and ninja:getGil() == gil, 'shopping bought a shared scroll')
        ninja:setLevel(41)
        assert(party.learn(ninja, player) == true)
        assert(not ninja:hasSpell(spell.KURAYAMI_ICHI) and not ninja:hasSpell(spell.UTSUSEMI_NI), 'unearned spells at level 41')

        -- The launcher rewrites this file. A partial read must not grant permanent spells.
        local valid = package.preload[config]
        ninja:addSpell(spell.HOJO_ICHI)
        package.preload[config] = function()
            error('simulated interrupted rules write')
        end

        ninja:setLevel(42)
        party.learn(ninja, player)
        assert(not ninja:hasSpell(spell.KURAYAMI_ICHI) and not ninja:hasSpell(spell.UTSUSEMI_NI), 'read failure granted locked spells')
        package.preload[config] = valid
        assert(party.learn(ninja, player) == true, 'the same level did not retry')
        assert(ninja:hasSpell(spell.HOJO_ICHI), 'the retry deleted a learned spell')
        assert(not ninja:hasSpell(spell.KURAYAMI_ICHI) and not ninja:hasSpell(spell.UTSUSEMI_NI), 'retry granted locked spells')
    end)
end)
