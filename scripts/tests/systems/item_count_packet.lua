-----------------------------------
-- The count packet (0x01E) of a stack that is used up bit by bit. It carries the item's lock flag too: 5 while the item
-- is equipped. Sent as 0, the client takes equipped arrows for a loose stack after every shot.
-----------------------------------
local reader = require('scripts.tests.helpers.packet_reader')

describe('Item count packet', function()
    ---@type CClientEntityPair
    local player

    -- { count, flag } of the last count packet, or nil
    local function lastCount()
        local last
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x01E then
                last = { count = reader.readU32(packet.data, 0x04), flag = packet.data[0x0A] }
            end
        end

        return last
    end

    before_each(function()
        player = xi.test.world:spawnPlayer(
            {
                zone = xi.zone.SOUTHERN_SAN_DORIA,
                job = xi.job.RNG,
                level = 75,
            })
        player:addItem(xi.item.WOODEN_ARROW, 99)
    end)

    it('keeps the equipped flag when ammo in use is spent', function()
        player:equipItem(xi.item.WOODEN_ARROW)
        assert(player:getEquipID(xi.slot.AMMO) == xi.item.WOODEN_ARROW, 'the arrows are not equipped')
        player.packets:clear()
        player:removeAmmo(1)

        local sent = lastCount()
        assert(sent ~= nil, 'no count packet was sent')
        assert(sent.count == 98, string.format('expected 98 arrows, saw %d', sent.count))
        assert(sent.flag == 5, string.format('expected the equipped flag (5), saw %d', sent.flag))
    end)

    it('sends no flag for a loose stack', function()
        player.packets:clear()
        player:delItem(xi.item.WOODEN_ARROW, 1)

        local sent = lastCount()
        assert(sent ~= nil, 'no count packet was sent')
        assert(sent.count == 98, string.format('expected 98 arrows, saw %d', sent.count))
        assert(sent.flag == 0, string.format('expected no flag (0), saw %d', sent.flag))
    end)
end)
