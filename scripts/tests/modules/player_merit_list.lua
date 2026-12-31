-----------------------------------
-- A client may hide the optional job groups even when the world has them.
-- Exercise the registered command and its actual generated enums.
-----------------------------------
describe('Player merit list', function()
    local examples =
    {
        DNC = { 'step accuracy', 'saber dance' },
        SCH = { 'grimoire recast', 'altruism' },
        GEO = { 'full circle effect', 'mending halation' },
        RUN = { 'rune enhance', 'battuta' },
    }

    for job, names in pairs(examples) do
        it('lists only ' .. job .. ' without changing ranks', function()
            local output = {}
            local player =
            {
                getMainJob = function() return xi.job[job] end,
                getMeritCount = function() return 8 end,
                getMeritUpgrade = function(_, id)
                    local base = id - id % 64
                    assert(base == xi.meritCategory[job .. '_GROUP_1'] or base == xi.meritCategory[job .. '_GROUP_2'])
                    if id == base then
                        return { count = 1, max = 5, next = 2 }
                    elseif id == base + 2 then
                        return { count = 0, max = 0 }
                    end

                    return nil
                end,
                raiseMerit = function() error('list should never spend points') end,
                printToPlayer = function(_, text)
                    output[#output + 1] = text
                end,
            }
            xi.commands.merits.onTrigger(player, 'LIST')
            assert(#output == 3)
            assert(output[1]:find(job .. ' merits', 1, true))
            for i, name in ipairs(names) do
                assert(output[i + 1]:find('Group ' .. i .. ': ' .. name .. ' 1/5, next costs 2', 1, true))
            end
        end)
    end
end)
