-----------------------------------
-- A Cipher look on a squad mate's character (squad_ciphers.lua, bots_party.lua P.setLook): what other players are sent.
-- Creates a temporary squad body. Run only on an isolated, disposable database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local reader = require('scripts.tests.helpers.packet_reader')
local party  = require('modules/custom/lua/bots_party')

describe('Cipher looks on a squad mate', function()
    local LION     = 3011
    local OWN_LOOK = xi.race.MITHRA * 0x100 + 3
    local leader, bot, id, slot, card
    local run = 0

    before_each(function()
        run = run + 1
        local zone, job = xi.zone.WEST_RONFAURE, xi.job.WAR
        leader = xi.test.world:spawnPlayer({ zone = zone, job = job, level = 30 })
        leader:setUnkillable(true)
        local owner = leader:getID()
        assert(owner >= 20000000 and owner < 21000000, 'expected a test character')
        local cards = GetSquad(owner)
        slot = (#cards > 0 and cards[#cards].slot or 0) + 1
        local name = 'Cipher' .. string.char(97 + owner % 26, 97 + slot % 26, 97 + run)
        card = SaveSquadMate(owner, slot, { name = name, race = xi.race.MITHRA, face = 3, mjob = job })
        assert(card and card > 0)
        SetSquadJob(card, job, 30, 0)
        local p = leader:getPos()
        local row =
        {
            owner = owner, mate = card, name = name, mn = name, on = leader:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = 30,
        }
        id = BotCreateSquad(name, xi.race.MITHRA, 3, job, xi.nation.SANDORIA, zone, p.x + 1, p.y, p.z, row)
        assert(id and id > 0, 'the character was not made')
        xi.recruits.forgetState()
        assert(BotLogin(id))
        bot = assert(GetPlayerByID(id))
        local state = assert(xi.bots.state(id))
        state.token, state.thoughtAt = nil, nil
        bot:setUnkillable(true)
        assert(BotJoinParty(id, owner), 'the mate did not join')
        UnlockSquadItem(owner, xi.item.CIPHER_OF_LIONS_ALTER_EGO)
        SQUAD_CIPHERS.setWay(0)
        xi.test.world:skipTime(2)
        xi.test.world:tick()
    end)

    after_each(function()
        SQUAD_CIPHERS.setWay(0)
        leader:setCharVar('SQUAD_CIPHER_' .. card, 0)
        BotLeaveParty(id)
        xi.recruits.dismiss(leader, tostring(id), true, 'player')
        BotLogout(id)
        xi.test.world:tick()
        xi.test.world:skipTime(11)
        for _, row in ipairs(GetSquad(leader:getID())) do
            if row.id == card and row.slot == slot then
                DeleteSquadMate(leader:getID(), slot)
                break
            end
        end

        xi.recruits.forgetState()
    end)

    -- runs fn, then reads the mate's last update (0x00D GP_SERV_CHAR_PC): its costume, and GrapIDTbl[0] and [8]
    local function sent(fn)
        leader.packets:clear()
        fn()
        for _ = 1, 4 do
            xi.test.world:tick()
        end

        local costume, model, ranged
        for _, packet in ipairs(leader.packets:getIncoming()) do
            if packet.type == 0x00D and reader.readU32(packet.data, 0x04) == id then
                costume = reader.readU16(packet.data, 0x30)
                if bit.band(packet.data[0x0A], 0x10) ~= 0 then
                    model, ranged = reader.readU16(packet.data, 0x48), reader.readU16(packet.data, 0x58)
                end
            end
        end

        return costume, model, ranged
    end

    local function choose(word)
        return function()
            xi.squad.command(leader, 'cipher', tostring(slot), word)
        end
    end

    it('draws the chosen character at once and keeps the mate itself', function()
        local costume, model = sent(choose('lion'))
        assert(costume == LION, 'the costume sent is ' .. tostring(costume))
        assert(model == OWN_LOOK and bot:getRace() == xi.race.MITHRA, 'race and face must stay its own')

        costume = sent(choose('off'))
        assert(costume == 0 and bot:getCostume() == 0, 'off must bring its own look back')
    end)

    it('shows its own body on a chocobo and the look again after it', function()
        sent(choose('lion'))
        local costume = sent(function()
            bot:addStatusEffect(xi.effect.MOUNTED, { power = xi.mount.CHOCOBO, duration = 60, origin = bot, silent = true })
        end)
        assert(costume == 0, 'riding with costume ' .. tostring(costume))
        costume = sent(function()
            bot:delStatusEffect(xi.effect.MOUNTED)
        end)
        assert(costume == LION, 'after the ride: ' .. tostring(costume))
    end)

    it('leaves a frog song alone and puts the look back after it', function()
        sent(choose('lion'))
        bot:addStatusEffect(xi.effect.COSTUME, { power = 1812, duration = 60, origin = bot })
        party.setLook(bot, {})
        assert(bot:getCostume() == 1812, 'the frog must stay')
        bot:delStatusEffect(xi.effect.COSTUME)
        assert(bot:getCostume() == 0)
        party.setLook(bot, {})
        assert(bot:getCostume() == LION, 'the look must come back')
    end)

    it('takes the look off a character that is no squad mate any more', function()
        sent(choose('lion'))
        local cardOf = stub('xi.v2.member.cardOf', function()
            return nil
        end)
        party.setLook(bot, {})
        assert(cardOf ~= nil and bot:getCostume() == 0)
    end)

    it('sends the whole model number the second way, on a Mithra too', function()
        SQUAD_CIPHERS.setWay(2)
        assert(SQUAD_CIPHERS.way() == 2, 'this map server should know the second way')
        local costume, model, ranged = sent(choose('lion'))
        assert(costume == 0 and model == LION and ranged == 0xFFFF,
            string.format('costume %s, model %s, ranged %s', tostring(costume), tostring(model), tostring(ranged)))
        costume, model, ranged = sent(choose('off'))
        assert(costume == 0 and model == OWN_LOOK and ranged ~= 0xFFFF, 'off must bring race and face back')
    end)

    it('unlocks a Cipher with !squad give', function()
        local zeid = xi.item.CIPHER_OF_ZEIDS_ALTER_EGO
        assert(leader:addItem(zeid))
        xi.squad.command(leader, 'give', tostring(zeid))
        assert(not leader:hasItem(zeid) and GetSquadUnlocks(leader:getID())[zeid], 'the Cipher must be used up and the look unlocked')
        local costume = sent(choose('zeid'))
        assert(costume == SQUAD_CIPHERS.byKey.zeid.model)
    end)
end)
