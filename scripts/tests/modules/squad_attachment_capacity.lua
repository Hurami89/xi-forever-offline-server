describe('Squad automaton capacity', function()
    it('uses the attachment costs loaded by the map server', function()
        local puppet = SQUAD_PUPPET
        local first  = puppet.BY_TRADE[xi.item.INHIBITOR]
        local second = puppet.BY_TRADE[xi.item.INHIBITOR_II]
        local spring = puppet.BY_TRADE[xi.item.TENSION_SPRING_II]
        local strobe = xi.item.STROBE_ATTACHMENT

        assert(SquadAttachmentSlots(first) == 1)
        assert(SquadAttachmentSlots(second) == 2)
        assert(SquadAttachmentSlots(xi.item.HARLEQUIN_FRAME) == 0)
        local fire = SquadAttachmentSlots(spring)
        assert(fire == 2 or fire == 3)
        assert(puppet.used({ spring })[1] == fire)

        local other = fire == 3 and strobe or xi.item.ATTUNER_ATTACHMENT
        local list  = { spring, other }
        assert(puppet.used(list)[1] == 4)
        assert(puppet.fitReason('harlequin', 'harlequin', list, first) == nil)
        assert(puppet.fitReason('harlequin', 'harlequin', list, second) ~= nil)
    end)
end)
