-- Exercise the body learning and shopping paths without registering a persistent squad.
describe('V2 shared spell learning', function()
    local function exercise(job, level, missing)
        local zone = xi.zone.SOUTHERN_SAN_DORIA
        local owner = xi.test.world:spawnPlayer({ job = xi.job.WAR, level = 75, zone = zone })
        local body = xi.test.world:spawnPlayer({ job = job, level = level, zone = zone })
        local member = {}
        local env = setmetatable({ xi = { v2 = { member = member }, bots = {}, job = xi.job } }, { __index = _G })
        function member.cardOf()
            return 7, owner:getID()
        end

        function member.heldBy()
            return nil
        end

        function member.perk(_, perk)
            return perk == 'spells'
        end

        function env.squadScrollsOn(player)
            return player == owner
        end

        local party = setfenv(assert(loadfile('modules/custom/lua/bots_party.lua')), env)()
        assert(not body:hasSpell(missing))
        assert(party.learn(body, owner) == true)
        assert(not body:hasSpell(missing))

        function env.squadScrollsOn()
            return true
        end

        body:addGil(100000)
        local gil = body:getGil()
        assert(party.scrollsOn(nil, true))
        assert(party.buyScrolls(body) == 0)
        assert(body:getGil() == gil and not body:hasSpell(missing))

        body:addSpell(missing)
        party.learn(body, owner)
        assert(body:hasSpell(missing))
    end

    it('keeps Kurayami Ichi locked until learned', function()
        exercise(xi.job.NIN, 19, xi.magic.spell.KURAYAMI_ICHI)
    end)

    it('keeps Aspir locked until learned', function()
        exercise(xi.job.BLM, 25, xi.magic.spell.ASPIR)
    end)
end)
