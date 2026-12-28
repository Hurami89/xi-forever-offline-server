-----------------------------------
-- Nobody is called to a player inside a Mog House. Asked of the real server function: a fake player in a test
-- answers to any name, also to one the server no longer has.
-----------------------------------
describe('Module: Mog House guards', function()
    local player

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.BASTOK_MINES })
    end)

    it('refuses a squadmate inside, and not outside', function()
        player:gotoMogHouse(xi.zone.BASTOK_MINES)
        assert(player:inMogHouse())
        local called, why = xi.recruits.call(player, 'Nobody')
        assert(called == false and why == 'in a Mog House', string.format('refused with: %s', tostring(why)))

        player:gotoZone(xi.zone.NORTH_GUSTABERG)
        assert(not player:inMogHouse())
        called, why = xi.recruits.call(player, 'Nobody')
        assert(not called and why ~= 'in a Mog House')
    end)

    it('refuses to form an alliance inside, and not outside', function()
        if xi.alliance == nil then
            return -- (no alliances here: switched off, or the modules loaded by folder as in CI, alliance.lua before squad.lua)
        end

        local text = 'Leave the Mog House first'
        player:gotoMogHouse(xi.zone.BASTOK_MINES)
        local lines, ok = xi.alliance.form.start(player)
        assert(ok == false and string.find(lines[1], text, 1, true), lines[1])

        player:gotoZone(xi.zone.NORTH_GUSTABERG)
        lines, ok = xi.alliance.form.start(player)
        assert(ok == false and not string.find(lines[1], text, 1, true), lines[1])
    end)
end)
