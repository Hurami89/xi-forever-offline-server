-----------------------------------
-- (2027-01-01) Gear > "When to wear" on the real map server: a New squad mate (a character) whose RULES name no gear set wears
-- what its player's list says, for every kind of action, also those that run outside the rules:
--   * the list is kept and read back by the real database functions (squad_gearsets.h);
--   * a spell: the Precast set as it begins, the Midcast sets as it lands, its own gear after;
--   * Protectra cast after the mate stepped in; Sneak Attack, Trick Attack and their weapon skill; an automatic weapon skill;
--   * what Lua sends itself (BotCast, BotAbility, BotWeaponSkill, BotShoot: a request in party chat ...), past the rules;
--   * a Bard's area sleep: the engine is told whether the list may change its instrument.
-- It creates characters: only on an isolated, disposable database (XI_TEST_DISPOSABLE_ALLIANCE=1).
-- Helpers: modules/custom/tests/lib_squad_fight.lua. Run: xi_test --file squad_gearwhen
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local F = require('modules/custom/tests/lib_squad_fight')
local S = xi.magic.spell
local SA, TA = xi.jobAbility.SNEAK_ATTACK, xi.jobAbility.TRICK_ATTACK
-- (CAP: a Copper Hairpin, every job may wear it)
local RING, CAP, TERRAS, HARP = xi.item.COPPER_RING, 12496, 17552, xi.item.MAPLE_HARP

local SETS =
{
    { num = 1, id = 'test.when.stone', name = 'Stone', job = 'BLM', rules = { { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'spell', 'STONE' } } } },
    { num = 2, id = 'test.when.ra', name = 'Protectra', job = 'WHM', rules =
    {
        { on = true, target = 'PARTY', cond = { 'NOT_STATUS', 'PROTECT' }, ooc = true, wake = true, action = { 'family', 'PROTECTRA' } },
    } },
    { num = 3, id = 'test.when.sata', name = 'Both, then the weapon skill', job = 'THF', rules =
    {
        { on = true, target = 'SELF', conds = { { 'TP_GTE', 1000 } }, action = { 'sata', 'VIPER_BITE' } },
    } },
    { num = 4, id = 'test.when.old', name = 'Gear from before', job = 'BLM', gear = { fight = 'Hat', idle = 'Hat' }, rules =
    {
        { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'spell', 'STONE' }, gs = 'Fast', gss = 'Fast' },
    } },
    -- (rules that never come true: whatever this mate does, the test sent it)
    { num = 5, id = 'test.when.idlewhm', name = 'Nothing WHM', job = 'WHM', rules = { { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'spell', 'STONE' } } } },
    { num = 7, id = 'test.when.idlethf', name = 'Nothing THF', job = 'THF', rules = { { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'ja', 'FLEE' } } } },
    { num = 6, id = 'test.when.idlerng', name = 'Nothing RNG', job = 'RNG', rules = { { on = true, target = 'SELF', conds = { { 'HPP_LT', 1 } }, action = { 'ja', 'SHARPSHOT' } } } },
}

describe('Squad V2 combat: gear by "When to wear", no set on any rule', function()
    local player, mob, swap, realBefore, realStarted
    local G = require('modules/custom/lua/squad_gearsets')
    local W = require('modules/custom/lua/squad_gearwhen')
    local asked -- every call of the engine: { kind, id, n, on }

    before_each(function()
        F.startClock(true)
        F.useRuleSets(SETS)
        player = F.player()
        swap, asked = xi.v2.gearswap, {}
        realBefore, realStarted = swap.before, swap.started
        swap.before = function(bot, kind, id, n)
            n = n or 0 -- (the engine gives the number of a rule's set; Lua's own actions none)
            local on = realBefore(bot, kind, id, n)
            asked[#asked + 1] = { kind = kind, id = id, n = n, on = on }
            F.note('asked: %s %d, number %d -> %s; Main %d, head %d, ring %d', kind, id, n, tostring(on), bot:getEquipID(xi.slot.MAIN), bot:getEquipID(xi.slot.HEAD),
                bot:getEquipID(xi.slot.RING1))
            return on
        end
    end)

    after_each(function()
        swap.before, swap.started = realBefore, realStarted
        F.cleanUp(player)
        if mob then
            pcall(function() mob:despawn() end)
            mob = nil
            F.advance(1)
        end

        F.stopClock()
    end)

    -- the player's sets and list of this job, through the real database functions
    -- (every test player has the same id: the sets of the case before are still there, and the rows name sets by number)
    local function list(job, sets, rows)
        if #sets > 0 then
            assert(W.save(player, job, {}), 'the list was not emptied')
            G.forget()
            for no in pairs(GetSquadGearSets(player:getID(), job)) do
                assert(DeleteSquadGearSet(player:getID(), job, no), 'an old set was not deleted')
            end

            G.forget()
        end

        for _, set in ipairs(sets) do
            assert(G.save(player, job, set[1], set[2]), 'the gear set was not saved')
        end

        local out = {}
        for i, text in ipairs(rows) do
            out[i] = assert(W.readRow(text))
        end

        assert(W.save(player, job, out), 'the list was not saved')
        G.forget()
        W.forget()
        local back = W.list(player, job)
        assert(back ~= nil and #back == #rows, 'the list did not come back from the database')
        for i, text in ipairs(rows) do
            assert(W.writeRow(back[i]) == text, 'row ' .. i .. ' came back as ' .. W.writeRow(back[i]))
        end
    end

    local function carry(m, ...)
        for _, id in ipairs({ ... }) do
            if not m.body():hasItem(id) then
                m.body():addItem(id)
            end

            assert(m.body():canEquipItem(id, true), 'the mate cannot wear the test piece ' .. id)
        end
    end

    local function monster()
        mob = F.monster(player, 'Wild_Rabbit')
        mob:setMobAbilityEnabled(false)
        mob:setAutoAttackEnabled(false)
        mob:setMaxHP(60000)
        mob:setHP(60000)
        return mob
    end

    local function calls(kind, id)
        local n, on = 0, 0
        for _, a in ipairs(asked) do
            if a.kind == kind and (id == nil or a.id == id) then
                n, on = n + 1, on + (a.on and 1 or 0)
                assert(a.n == 0, 'a rule of this test names a set')
            end
        end

        return n, on
    end

    it('keeps the list whole: a shorter one replaces it, an empty one empties it, another job has its own', function()
        list(xi.job.BLM, { { 'A', { [xi.slot.RING1] = RING } } }, { 'ma;1;0;', 'sk36;0;1;and(night,mpb50)', 'mfight;0;1;' })
        list(xi.job.WHM, {}, { 'ja;0;1;' })
        list(xi.job.BLM, {}, { 'midle;0;1;' })
        list(xi.job.BLM, {}, {})
        assert(#W.list(player, xi.job.WHM) == 1, 'another job lost its rows')
        assert(SaveSquadGearWhen(player:getID(), xi.job.WHM, { 'ja;0;1;', string.rep('x', 121) }) == false, 'a row that is too long was taken')
        W.forget()
        assert(#W.list(player, xi.job.WHM) == 1, 'a list that was refused changed the one that was there')
    end)

    -- staffOn: the mate (without an outfit) had the staff of the set in its hands already, as the bots' own dressing may do
    local function stone(staffOn)
        list(xi.job.BLM, { { 'Fast', { [xi.slot.RING1] = RING } }, { 'Nuke', { [xi.slot.HEAD] = CAP } }, { 'Earth', { [xi.slot.MAIN] = TERRAS } } },
            { 'ma;1;0;', 'sk36;0;2;', 'el4;0;3;' })
        monster()
        local m = F.mate(player, { job = xi.job.BLM, set = 1 })
        carry(m, RING, CAP, TERRAS)
        if staffOn then
            for _, it in ipairs(m.body():findItems(TERRAS)) do
                m.body():equipItem(TERRAS, it:getLocationID(), xi.slot.MAIN)
            end

            F.note('the staff is put on: Main %d', m.body():getEquipID(xi.slot.MAIN))
            assert(m.body():getEquipID(xi.slot.MAIN) == TERRAS, 'the staff did not go on' .. F.story())
        end

        local function worn()
            local b = m.body()
            return { main = b:getEquipID(xi.slot.MAIN), sub = b:getEquipID(xi.slot.SUB), head = b:getEquipID(xi.slot.HEAD), ring = b:getEquipID(xi.slot.RING1) }
        end

        local first, pre, mid, after
        swap.started = function(bot)
            if pre == nil then
                pre = worn()
            end

            local off = realStarted(bot)
            local w = worn()
            F.note('started -> %s: Main %d, Sub %d, head %d, ring %d', tostring(off), w.main, w.sub, w.head, w.ring)
            return off
        end
        m.body():addListener('MAGIC_USE', 'TEST_WHEN_USE', function(_, _, spell)
            if spell:getID() == S.STONE and mid == nil then
                mid = worn()
                F.note('Stone lands: Main %d, Sub %d, head %d, ring %d; before it all: Main %d, Sub %d, head %d, ring %d', mid.main, mid.sub, mid.head, mid.ring,
                    first.main, first.sub, first.head, first.ring)
            end
        end)
        m.body():setMP(m.body():getMaxMP())
        player.actions:engage(mob)
        F.hurry = true
        F.advance(90, function()
            if #asked == 0 then
                first = worn()
            end

            if mid ~= nil and not swap.acting(m.body()) then
                after = worn()
            end

            return after ~= nil
        end)
        F.hurry = false
        assert(first and pre and mid and after, 'Stone was never cast to its end' .. F.story())
        assert(pre.ring == RING and pre.head == first.head and pre.main == first.main, 'not (only) the Precast set as Stone began' .. F.story())
        assert(mid.head == CAP and mid.main == TERRAS and mid.ring == first.ring, 'not (only) the Midcast sets as Stone landed' .. F.story())
        for k, v in pairs(first) do
            assert(after[k] == v, string.format('after Stone its %s is %d, before it was %d', k, after[k], v) .. F.story())
        end

        print('[gearwhen] spell' .. F.story())
    end

    it('a spell: Precast as it begins, Midcast as it lands, its own gear after', function()
        stone(false)
    end)

    it('a spell, the staff of its Midcast set in its hands shortly before', function()
        stone(true)
    end)

    it('a Rule Set that still names gear: nothing of it is worn, and its player is told once', function()
        list(xi.job.BLM, { { 'Fast', { [xi.slot.RING1] = RING } }, { 'Hat', { [xi.slot.HEAD] = CAP } } }, {})
        player:setCharVar(swap.MOVED_VAR, 0)
        monster()
        local m = F.mate(player, { job = xi.job.BLM, set = 4 })
        assert(player:getCharVar(swap.MOVED_VAR) == 1, 'its player was not told' .. F.story())
        carry(m, RING, CAP)
        local casts, wore = 0, false
        m.body():addListener('MAGIC_USE', 'TEST_WHEN_OLD', function(_, _, spell)
            casts = casts + (spell:getID() == S.STONE and 1 or 0)
        end)
        m.body():setMP(m.body():getMaxMP())
        player.actions:engage(mob)
        F.hurry = true
        F.advance(90, function()
            local b = m.body()
            -- (not by what it wears: a mate without an outfit puts on better pieces from its bag by itself, "[bots-live] keep")
            wore = wore or swap.acting(b)
            return casts >= 2
        end)
        F.hurry = false
        local n, on = calls('ma', S.STONE)
        print(string.format('[gearwhen] old gear: %d casts, asked %d times, %d with a set', casts, n, on))
        assert(casts >= 2 and n >= 2 and on == 0 and not wore, 'gear of the old Rule Set was worn' .. F.story())
    end)

    it('Protectra after the mate stepped in', function()
        list(xi.job.WHM, { { 'Fast', { [xi.slot.RING1] = RING } }, { 'Buff', { [xi.slot.HEAD] = CAP } } }, { 'ma;1;0;', 'sk34;0;2;' })
        mob = F.monster(player, 'Wild_Rabbit') -- (the player stands at a known open spot)
        local m = F.mate(player, { job = xi.job.WHM, set = 2 })
        carry(m, RING, CAP)
        local at = player:getPos()
        local landed, stepped = nil, false
        m.body():addListener('MAGIC_USE', 'TEST_WHEN_USE', function(caster, _, spell)
            landed = { id = spell:getID(), head = caster:getEquipID(xi.slot.HEAD), stepped = stepped }
        end)
        F.hurry = true
        local seen = nil
        for try = 1, 8 do
            landed, stepped = nil, false
            m.body():setMP(m.body():getMaxMP())
            player:setPos(at.x + (try % 2 == 1 and 33 or 0), at.y, at.z, 0)
            player:delStatusEffect(xi.effect.PROTECT)
            m.body():delStatusEffect(xi.effect.PROTECT)
            F.advance(25, function()
                if m.body():getLocalVar('GAMBIT_STEPIN') ~= 0 then
                    stepped = true
                end

                return landed ~= nil
            end)
            F.note('try %d: landed %s, head %s, stepped in %s', try, tostring(landed and landed.id), tostring(landed and landed.head), tostring(landed and landed.stepped))
            if landed ~= nil then
                assert(landed.head == CAP, 'the Midcast set was not on as it landed' .. F.story())
                seen = seen or (landed.stepped and landed)
            end

            if seen then
                break
            end

            F.advance(6)
        end

        F.hurry = false
        assert(seen, 'no Protectra was cast after a step-in' .. F.story())
        print('[gearwhen] step-in' .. F.story())
    end)

    it('Sneak Attack, Trick Attack and their weapon skill; never a weapon for the weapon skill', function()
        list(xi.job.THF, { { 'Ja', { [xi.slot.RING1] = RING } }, { 'Ws', { [xi.slot.HEAD] = CAP, [xi.slot.MAIN] = xi.item.BRONZE_DAGGER } } },
            { 'ja' .. SA .. ';0;1;', 'ja' .. TA .. ';0;1;', 'ws;0;2;' })
        monster()
        local m = F.mate(player, { job = xi.job.THF, set = 3, gear = { { xi.item.BRONZE_KNIFE, xi.slot.MAIN } } })
        carry(m, RING, CAP, xi.item.BRONZE_DAGGER)
        assert(F.engage(player, m, mob, 40), 'the thief does not fight' .. F.story())
        local b = m.body()
        b:setSkillLevel(xi.skill.DAGGER, 2690)
        local main, ws = b:getEquipID(xi.slot.MAIN), nil
        b:addListener('WEAPONSKILL_USE', 'TEST_WHEN_WS', function(entity)
            ws = { main = entity:getEquipID(xi.slot.MAIN), head = entity:getEquipID(xi.slot.HEAD) }
        end)
        b:resetRecasts()
        b:setTP(1000)
        F.advance(40, function()
            return ws ~= nil
        end)
        assert(ws, 'no weapon skill' .. F.story())
        local _, sa = calls('ja', SA)
        local _, ta = calls('ja', TA)
        assert(sa > 0 and ta > 0, 'Sneak Attack or Trick Attack went without its set' .. F.story())
        assert(ws.head == CAP and ws.main == main, 'the weapon skill\'s set: head ' .. ws.head .. ', Main ' .. ws.main .. ' (before: ' .. main .. ')' .. F.story())
        print('[gearwhen] sata' .. F.story())
    end)

    it('an automatic weapon skill, and an action without a row', function()
        list(xi.job.WAR, { { 'Ws', { [xi.slot.HEAD] = CAP } } }, { 'ws;0;1;' })
        monster()
        local m = F.mate(player, { job = xi.job.WAR, gear = { { xi.item.BRONZE_SWORD, xi.slot.MAIN } } }) -- (no Rule Set of its own)
        carry(m, CAP)
        assert(F.engage(player, m, mob, 40), 'the mate does not fight' .. F.story())
        m.body():setSkillLevel(xi.skill.SWORD, 2690)
        local head = nil
        m.body():addListener('WEAPONSKILL_USE', 'TEST_WHEN_WS', function(entity)
            head = entity:getEquipID(xi.slot.HEAD)
        end)
        m.body():setTP(3000)
        F.advance(40, function()
            return head ~= nil
        end)
        assert(head == CAP, 'the weapon skill landed with head ' .. tostring(head) .. F.story())
        local _, on = calls('ja')
        assert(on == 0, 'an ability wore a set though the list has no row for it' .. F.story())
        print('[gearwhen] automatic weapon skill' .. F.story())
    end)

    -- what it wears at each step of one action that Lua sends; wear: the slots looked at
    local function sends(m, what, event, send)
        local b, at = m.body(), {}
        local function look()
            return { ring = b:getEquipID(xi.slot.RING1), head = b:getEquipID(xi.slot.HEAD), main = b:getEquipID(xi.slot.MAIN) }
        end

        F.advance(12, function() -- (the pause after what it did before)
            return BotCanAct(m.id) and not swap.acting(b)
        end)
        at.first = look()
        b:addListener(event, 'TEST_WHEN_SENT', function()
            at.lands = at.lands or look()
        end)
        at.answer = send()
        at.began, at.sent = SquadActionBusy(b), look()
        F.advance(30, function()
            at.after = at.lands ~= nil and not swap.acting(b) and look() or nil
            return at.after ~= nil
        end)
        b:removeListener('TEST_WHEN_SENT')
        F.note('%s: answer %s, began %s', what, tostring(at.answer), tostring(at.began))
        for _, step in ipairs({ 'first', 'sent', 'lands', 'after' }) do
            local w = at[step] or {}
            F.note('   %s: ring %s, head %s, Main %s', step, tostring(w.ring), tostring(w.head), tostring(w.main))
        end

        assert(at.began and at.lands and at.after, what .. ' did not run to its end' .. F.story())
        for k, v in pairs(at.first) do
            assert(at.after[k] == v, string.format('after %s its %s is %d, before it was %d', what, k, at.after[k], v) .. F.story())
        end

        return at
    end

    it('what Lua sends itself: a spell and an ability', function()
        list(xi.job.WHM, { { 'Fast', { [xi.slot.RING1] = RING } }, { 'Hat', { [xi.slot.HEAD] = CAP } } }, { 'sp1;1;2;', 'ja;0;2;' })
        monster()
        local m = F.mate(player, { job = xi.job.WHM, set = 5, gear = { { xi.item.BRONZE_MACE, xi.slot.MAIN } } })
        carry(m, RING, CAP)
        local b = m.body()
        b:setMP(b:getMaxMP())
        local c = sends(m, 'Cure', 'MAGIC_USE', function() return BotCast(m.id, S.CURE, b) end)
        assert(c.lands.head == CAP and c.lands.ring == c.first.ring, 'Cure landed without (only) its Midcast set' .. F.story())
        -- (right after the call the cast has begun: the Precast set has done its work and is off)
        assert(c.sent.head == CAP and c.sent.ring == c.first.ring, 'the Precast set stayed on after the start' .. F.story())

        b:resetRecasts()
        local j = sends(m, 'Divine Seal', 'ABILITY_USE', function() return BotAbility(m.id, xi.jobAbility.DIVINE_SEAL, b) end)
        assert(j.lands.head == CAP, 'Divine Seal was used without its set' .. F.story())

        -- on recast now: sent, refused, and nothing was put on for it
        local n = #asked
        BotAbility(m.id, xi.jobAbility.DIVINE_SEAL, b)
        assert(#asked == n and not swap.acting(b) and b:getEquipID(xi.slot.HEAD) == j.first.head, 'a refused ability changed the gear' .. F.story())

        print('[gearwhen] sent by Lua' .. F.story())
    end)

    it('what Lua sends itself: a weapon skill, without the set\'s weapon', function()
        list(xi.job.THF, { { 'Ws', { [xi.slot.HEAD] = CAP, [xi.slot.MAIN] = xi.item.BRONZE_DAGGER } } }, { 'ws;0;1;' })
        monster()
        local m = F.mate(player, { job = xi.job.THF, set = 7, gear = { { xi.item.BRONZE_KNIFE, xi.slot.MAIN } } })
        carry(m, CAP, xi.item.BRONZE_DAGGER)
        assert(F.engage(player, m, mob, 40), 'the thief does not fight' .. F.story())
        local b = m.body()
        b:setSkillLevel(xi.skill.DAGGER, 2690)
        b:setTP(0)
        local w = sends(m, 'Viper Bite', 'WEAPONSKILL_USE', function()
            b:setTP(1000)
            b:lookAt(mob:getPos())
            return BotWeaponSkill(m.id, xi.weaponskill.VIPER_BITE, mob)
        end)
        assert(w.lands.head == CAP and w.lands.main == w.first.main, 'the weapon skill landed without its set' .. F.story())
        print('[gearwhen] weapon skill by Lua' .. F.story())
    end)

    it('what Lua sends itself: a shot', function()
        list(xi.job.RNG, { { 'Snap', { [xi.slot.RING1] = RING } }, { 'Hat', { [xi.slot.HEAD] = CAP } } }, { 'ra;1;2;' })
        monster()
        local m = F.mate(player, { job = xi.job.RNG, set = 6, gear = { { xi.item.SHORTBOW, xi.slot.RANGED }, { xi.item.WOODEN_ARROW, xi.slot.AMMO } } })
        carry(m, RING, CAP)
        local b = m.body()
        F.advance(30, function()
            return b:checkDistance(mob) < 15 and not BotIsMoving(m.id)
        end)
        b:lookAt(mob:getPos())
        local r = sends(m, 'a shot', 'RANGE_STATE_EXIT', function() return BotShoot(m.id, mob) end)
        assert(r.sent.head == CAP and r.sent.ring == r.first.ring, 'aiming: not (only) the Midcast set' .. F.story())
        local _, on = calls('ra')
        assert(on == 1, 'the list was not asked for the shot' .. F.story())
        print('[gearwhen] shot by Lua' .. F.story())
    end)

    it('(2027-01-02) rows for one mate, and the new conditions, on the real map server', function()
        list(xi.job.THF, { { 'Fight', { [xi.slot.RING1] = RING } }, { 'Acc', { [xi.slot.HEAD] = CAP } } }, { 'mfight;0;1;' })
        monster()
        local m = F.mate(player, { job = xi.job.THF, set = 7, gear = { { xi.item.BRONZE_KNIFE, xi.slot.MAIN } } })
        carry(m, RING, CAP)
        assert(F.engage(player, m, mob, 40), 'the thief does not fight' .. F.story())
        local b = m.body()
        local card = xi.v2.member.cardOf(b)
        assert(card and card > 0, 'no card')
        local plain = b:getEquipID(xi.slot.HEAD)
        assert(plain ~= CAP, 'the cap is on already')

        -- is the cap of set 2 on, some seconds after these rows were saved?
        local function cap(...)
            list(xi.job.THF, {}, { 'mfight;0;1;', ... })
            swap.changed(player)
            F.advance(8)
            assert(b:isEngaged(), 'it stopped fighting' .. F.story())
            return b:getEquipID(xi.slot.HEAD) == CAP
        end

        local rate = 100 * xi.combat.physicalHitRate.getPhysicalHitRate(b, mob, 0, 0, false)
        local ahead = mob:getMainLvl() - b:getMainLvl()
        F.note('it hits %.0f %%; the enemy is %d levels above it; card %d', rate, ahead, card)
        assert(cap('mfight;0;2;;' .. card), 'its own row did not count' .. F.story())
        assert(not cap('mfight;0;2;;' .. (card + 1)), 'another mate\'s row counted' .. F.story())

        mob:addMod(xi.mod.EVA, 1000)
        assert(cap('mfight;0;2;hrb50'), 'it cannot hit: the accuracy set should be on' .. F.story())
        mob:delMod(xi.mod.EVA, 1000)
        mob:addMod(xi.mod.EVA, -1000)
        assert(not cap('mfight;0;2;hrb50'), 'it always hits: the accuracy set should be off' .. F.story())
        mob:delMod(xi.mod.EVA, -1000)

        b:addMod(xi.mod.ACC, 1)
        assert(cap('mfight;0;2;lva1') == (ahead >= 1), 'the level' .. F.story())
        local sub = b:getSubJob()
        assert(not cap('mfight;0;2;sj' .. (sub == 1 and 2 or 1)), 'another support job' .. F.story())
        if sub > 0 then
            assert(cap('mfight;0;2;sj' .. sub), 'its support job' .. F.story())
        end

        assert(not cap('mfight;0;2;pet'), 'it has no pet' .. F.story())
        mob:setAutoAttackEnabled(true)
        b:setUnkillable(true)
        mob:resetEnmity(player)
        mob:addEnmity(b, 30000, 30000)
        local hated = cap('mfight;0;2;hate')
        local at = mob:getTarget()
        F.note('the enemy looks at %s', at and at:getName() or 'nobody')
        assert(at and at:getID() == b:getID(), 'the test could not turn the enemy to the mate' .. F.story())
        assert(hated, 'an enemy attacks it: the set should be on' .. F.story())
        b:resetEnmity(b)
        mob:resetEnmity(b)
        mob:addEnmity(player, 30000, 30000)
        player:setUnkillable(true)
        assert(not cap('mfight;0;2;hate'), 'the enemy looks at the player now' .. F.story())
        print('[gearwhen] one mate, new conditions' .. F.story())
    end)

    it('(2027-01-02) the magic hit rate of a spell, on the real map server', function()
        list(xi.job.BLM, { { 'Nuke', { [xi.slot.RING1] = RING } }, { 'Acc', { [xi.slot.HEAD] = CAP } } }, { 'ma;0;1;', 'sk36;0;2;mrb60' })
        monster()
        local m = F.mate(player, { job = xi.job.BLM, set = 1 })
        carry(m, RING, CAP)
        local b = m.body()
        local when = require('modules/custom/lua/squad_gearwhen')
        b:setMP(b:getMaxMP())
        F.advance(30, function()
            return b:checkDistance(mob) < 15 and not BotIsMoving(m.id)
        end)
        for _, name in ipairs({ 'STONE', 'BIND', 'DRAIN', 'SLEEP', 'SLOW', 'BURN', 'FOE_LULLABY', 'FOE_REQUIEM', 'MAGIC_FINALE', 'ABSORB_STR' }) do
            local rate = when.magicRate(b, mob, xi.magic.spell[name])
            F.note('%s: %s', name, tostring(rate))
            assert(type(rate) == 'number' and rate >= 0 and rate <= 95, 'no rate for ' .. name .. F.story())
            assert(when.magicRate(b, mob, xi.magic.spell[name]) == rate, 'another answer for ' .. name .. F.story())
        end

        assert(when.magicRate(b, player, S.STONE) == nil and when.magicRate(b, mob, S.HASTE or xi.magic.spell.HASTE) == nil, 'a rate for a friend or for Haste' .. F.story())

        -- the same as the server's own rolls: how many of 5000 are not resisted at all
        local even, said, whole = 0, 95, 0
        while said > 62 and even < 2000 do
            even = even + 10
            mob:addMod(xi.mod.MEVA, 10)
            said = when.magicRate(b, mob, S.STONE)
        end

        local stone = GetSpell(S.STONE)
        local row = xi.spells.damage.pTable[S.STONE]
        for _ = 1, 5000 do
            whole = whole + (xi.combat.magicHitRate.calculateResistRate(b, mob, { magicalElement = stone:getElement(), skillType = stone:getSkillType(),
                spellGroup = stone:getSpellGroup(), actorStat = row[1], bonusMacc = row[2] }) == 1 and 1 or 0)
        end

        mob:delMod(xi.mod.MEVA, even)
        F.note('Stone with evasion %+d: the condition says %.0f %%, 5000 rolls say %.1f %%', even, said, whole / 50)
        assert(said > 20 and said < 95 and math.abs(said - whole / 50) < 4, 'not what the server rolls' .. F.story())
        local function stoneWith(meva)
            mob:addMod(xi.mod.MEVA, meva)
            b:resetRecasts()
            b:setMP(b:getMaxMP())
            local r = sends(m, 'Stone', 'MAGIC_USE', function()
                b:lookAt(mob:getPos())
                return BotCast(m.id, S.STONE, mob)
            end)
            F.note('evasion %+d: %s %%, head %d, ring %d', meva, tostring(when.magicRate(b, mob, S.STONE)), r.lands.head, r.lands.ring)
            mob:delMod(xi.mod.MEVA, meva)
            F.advance(5)
            return r
        end

        -- its own Stone, by its rules
        local function ownStone(meva)
            local at = nil
            mob:addMod(xi.mod.MEVA, meva)
            b:setMP(b:getMaxMP())
            F.advance(12, function() -- (one that had begun before)
                return BotCanAct(m.id) and not swap.acting(b)
            end)
            b:addListener('MAGIC_USE', 'TEST_WHEN_OWN', function(_, _, spell)
                at = at or (spell:getID() == S.STONE and { lands = { head = b:getEquipID(xi.slot.HEAD), ring = b:getEquipID(xi.slot.RING1) } } or nil)
            end)
            player.actions:engage(mob)
            F.advance(40, function()
                return at ~= nil
            end)
            b:removeListener('TEST_WHEN_OWN')
            mob:delMod(xi.mod.MEVA, meva)
            assert(at, 'it cast no Stone by itself' .. F.story())
            F.note('its own, evasion %+d: head %d, ring %d', meva, at.lands.head, at.lands.ring)
            return at
        end

        local hard, easy, hard2 = stoneWith(even + 60), ownStone(0), ownStone(even + 60)
        assert(hard2.lands.head == CAP and hard2.lands.ring == RING, 'its own spell that is resisted: both sets should be on' .. F.story())
        assert(hard.lands.head == CAP and hard.lands.ring == RING, 'a spell that is resisted: both sets should be on' .. F.story())
        assert(easy.lands.head ~= CAP and easy.lands.ring == RING, 'a spell that lands: only the usual set' .. F.story())
        print('[gearwhen] magic hit rate' .. F.story())
    end)

    it('a Bard\'s area sleep: told whether the list may change the instrument', function()
        list(xi.job.BRD, { { 'Harp', { [xi.slot.RANGED] = HARP } }, { 'Song', { [xi.slot.HEAD] = CAP } } }, {})
        local m = F.mate(player, { job = xi.job.BRD })
        local function told(rows)
            list(xi.job.BRD, {}, rows)
            swap.changed(player)
            F.advance(6)
            return m.body():getLocalVar('SQUAD_GEAR_SONGS')
        end

        local none, harp, hat, other = told({}), told({ 'sk40;0;1;' }), told({ 'sk40;0;2;' }), told({ 'sk33;0;1;' })
        print(string.format('[gearwhen] songs: no list %d, a harp %d, a hat %d, a harp for cures %d', none, harp, hat, other))
        assert(none == 0 and harp == 2 and hat == 1 and other == 1)
    end)
end)
