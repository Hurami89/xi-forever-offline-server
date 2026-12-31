-----------------------------------
-- Exercise the job scorer and native item definitions with private gear choices.
-----------------------------------
describe('Squad Light Crossbow and stat ammunition', function()
    local bow    = xi.item.LIGHT_CROSSBOW
    local bolt   = xi.item.CROSSBOW_BOLT
    local coin   = xi.item.MANTRA_COIN
    local needle = xi.item.OPTICAL_NEEDLE
    local ranged = xi.slot.RANGED
    local ammo   = xi.slot.AMMO
    local owner
    local card
    local pool
    local locks
    local outfit

    before_each(function()
        owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WHM, level = 75 })
        outfit = {}
        card = { id = 0, mjob = xi.job.WHM, sjob = 0, race = xi.race.HUME_M, jobs = {}, equip = {} }
        for _, job in ipairs({ xi.job.WHM, xi.job.WAR, xi.job.RNG, xi.job.COR }) do
            card.jobs[job] = { level = 75 }
            card.equip[job] = outfit
        end

        pool = { [bow] = true, [bolt] = true, [coin] = true, [needle] = true }
        locks = 0
        stub('GetSquadUnlocks', function()
            return pool
        end)
        stub('squadAllGear', false)
        stub('squadGearLocks', function()
            return locks
        end)
        stub('SetSquadEquip', true)
    end)

    it('replaces an unlocked pulling set with MP on WHM and stays stable', function()
        outfit[ranged] = bow
        outfit[ammo] = bolt
        assert(squadAutoEquip(owner, card) == 2)
        assert(not outfit[ranged] and outfit[ammo] == coin)
        assert(squadAutoEquip(owner, card) == 0)
    end)

    it('chooses accuracy on WAR even when the ranged slot starts empty', function()
        card.mjob = xi.job.WAR
        squadAutoEquip(owner, card)
        assert(not outfit[ranged] and outfit[ammo] == needle)
    end)

    it('chooses MP when the unlocked crossbow has no bolts', function()
        pool[bolt] = nil
        squadAutoEquip(owner, card)
        assert(not outfit[ranged] and outfit[ammo] == coin)
    end)

    it('keeps the stronger pair when accuracy adds nothing to a WHM', function()
        pool[coin] = nil
        squadAutoEquip(owner, card)
        assert(outfit[ranged] == bow and outfit[ammo] == bolt)
    end)

    it('requires the level to wear the stat item', function()
        card.jobs[xi.job.WHM].level = 49
        squadAutoEquip(owner, card)
        assert(outfit[ranged] == bow and outfit[ammo] == bolt)
    end)

    it('still equips a WHM to pull when no stat piece is available', function()
        pool[coin] = nil
        pool[needle] = nil
        squadAutoEquip(owner, card)
        assert(outfit[ranged] == bow and outfit[ammo] == bolt)
    end)

    it('keeps a ranged attack choice', function()
        owner:setCharVar('SQUAD_AUTOATK_0', 4)
        squadAutoEquip(owner, card)
        assert(outfit[ranged] == bow and outfit[ammo] == bolt)
    end)

    it('keeps a ranged opener', function()
        owner:setCharVar('SQUAD_PULLOPEN_0', SQUAD_CAMPX.OPENERS.ranged)
        squadAutoEquip(owner, card)
        assert(outfit[ranged] == bow and outfit[ammo] == bolt)
    end)

    it('keeps a locked crossbow and chooses compatible ammunition', function()
        locks = bit.lshift(1, ranged)
        outfit[ranged] = bow
        squadAutoEquip(owner, card)
        assert(outfit[ranged] == bow and outfit[ammo] == bolt)
    end)

    it('keeps locked bolts and chooses a compatible ranged weapon', function()
        locks = bit.lshift(1, ammo)
        outfit[ammo] = bolt
        squadAutoEquip(owner, card)
        assert(outfit[ranged] == bow and outfit[ammo] == bolt)
    end)

    it('keeps ranged gear on Ranger and Corsair', function()
        for _, job in ipairs({ xi.job.RNG, xi.job.COR }) do
            card.mjob = job
            outfit[ranged], outfit[ammo] = nil, nil
            squadAutoEquip(owner, card)
            assert(outfit[ranged] == bow and outfit[ammo] == bolt)
        end
    end)
end)
