-----------------------------------
-- Squad bags, the squad scripts' side (modules/custom/lua/squad_bags.lua, squad_meds.lua, squad_juice.lua) against the
-- real C++ module and the real (disposable) database.
-- (2026-12-03 evening, squad-bags-levels-plan-2026-12-03.md) Bags are level 3 of the launcher's choice for the whole
-- world (main.XITROVE_SQUAD_BAGS together with XITROVE_ENABLED), no longer a choice per character. Covered here: the
-- level rule (D1, D8), the old counters turned into bag items every time a mate is called at level 3 (D16), what a
-- mate's bag gives the medicine / juice / food routines, and the rule against deleting a mate whose bag holds anything.
-- No squad mate is called out here: what a mate does in a fight is not covered by this file.
-----------------------------------
local bags  = require('modules/custom/lua/squad_bags')
local meds  = require('modules/custom/lua/squad_meds')
local juice = require('modules/custom/lua/squad_juice')
local food  = require('modules/custom/lua/squad_food')

local item =
{
    ECHO_DROPS   = 4151,
    REMEDY       = 4155,
    ORANGE_JUICE = 4422,
    APPLE_PIE    = 4413,  -- a food squad_food.lua lists
    BRONZE_SWORD = 16535,
}

describe('Module: squad bags (the squad scripts)', function()
    local players = {}
    local saved   = {}

    -- the world's level as the launcher writes it: 1 = no trove, 2 = trove, 3 = trove + squad bags
    local function setLevel(level)
        xi.settings.main.XITROVE_ENABLED    = level >= 2
        xi.settings.main.XITROVE_SQUAD_BAGS = level >= 3
    end

    local function spawn()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        players[#players + 1] = p
        assert(XiTroveInfo(p).ok, 'fixture: the trove of a new character')
        return p, XiTroveTest.accid(p)
    end

    local function squadOf(p, ...)
        local squad = {}
        for i, name in ipairs({ ... }) do
            local id = XiTroveTest.makeMate(p:getID(), i)
            assert(id and id > 0, 'fixture: a squad mate')
            squad[i] = { id = id, slot = i, name = name }
        end

        return squad
    end

    local counters =
    {
        { var = meds.varName, items = meds.items },
        { var = juice.varName, items = juice.items },
    }

    local function sayInto(said)
        return function(_, text) said[#said + 1] = text end
    end

    local function has(said, text)
        for _, line in ipairs(said) do
            if string.find(line, text, 1, true) then
                return true
            end
        end

        return false
    end

    local function bagOf(accid, mate)
        local out = {}
        for _, row in ipairs(XiTroveTest.bagRows(accid)) do
            if row.mate_id == mate then
                out[row.itemid] = (out[row.itemid] or 0) + row.quantity
            end
        end

        return out
    end

    before_each(function()
        saved.enabled, saved.bags = xi.settings.main.XITROVE_ENABLED, xi.settings.main.XITROVE_SQUAD_BAGS
        XiTroveTest.reset()
        XiTroveTest.setEnabled(true)
        XiTroveTest.coopGuestTable(false)
        setLevel(3)
        players = {}
    end)

    after_each(function()
        XiTroveTest.clearFault()
        for _, p in ipairs(players) do
            XiTroveTest.cleanMates(p:getID())
            XiTroveTest.cleanAccount(XiTroveTest.accid(p))
        end

        XiTroveTest.setBagsAvailable(nil)
        XiTroveTest.reset()
        xi.settings.main.XITROVE_ENABLED, xi.settings.main.XITROVE_SQUAD_BAGS = saved.enabled, saved.bags
    end)

    it('levels 1 and 2: no bag mode; the routines read the old counters and nothing moves', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        p:setCharVar(meds.varName(squad[1].id, item.ECHO_DROPS), 3)
        p:setCharVar('SQUAD_BAGS', 1) -- (the old per-character switch is ignored)

        for _, level in ipairs({ 1, 2 }) do
            setLevel(level)
            assert(bags.worldOn() == false and bags.mode(p) == false, 'bag mode at level ' .. level)
            assert(meds.stock(p, squad[1].id)[item.ECHO_DROPS] == 3, 'the counter is not read at level ' .. level)
            assert(bags.convert(p, squad[1], counters, sayInto({})) == 0, 'counters moved at level ' .. level)
        end

        assert(p:getCharVar(meds.varName(squad[1].id, item.ECHO_DROPS)) == 3 and next(bagOf(accid, squad[1].id)) == nil, 'something moved')
        assert(bags.deleteBlock(p, squad[1]) == nil, 'a character that never had bags cannot delete a mate')

        -- D1: level 3 asked for while the trove is off counts as off
        xi.settings.main.XITROVE_ENABLED, xi.settings.main.XITROVE_SQUAD_BAGS = false, true
        assert(bags.worldOn() == false and bags.mode(p) == false, 'bags without the trove')
    end)

    it('level 3: the counters go into the bags every time a mate is called (also after a Hub visit); the routines read the bags', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega', 'Altair')
        local a, b     = squad[1].id, squad[2].id
        p:setCharVar(meds.varName(a, item.ECHO_DROPS), 3)
        p:setCharVar(meds.varName(a, item.REMEDY), 14)
        p:setCharVar(juice.varName(b, item.ORANGE_JUICE), 2)

        local said = {}
        assert(bags.mode(p) == true, 'level 3 is bag mode')
        assert(bags.convert(p, squad[1], counters, sayInto(said)) == 17 and bags.convert(p, squad[2], counters, sayInto(said)) == 2,
            'moved: ' .. table.concat(said, ' / '))
        assert(has(said, 'Vega put 17 medicines and juices'), 'what was moved is said: ' .. table.concat(said, ' / '))
        assert(p:getCharVar('SQUAD_BAGS_EVER') == 1, 'the character is not marked as having bags')
        local bagA, bagB = bagOf(accid, a), bagOf(accid, b)
        assert(bagA[item.ECHO_DROPS] == 3 and bagA[item.REMEDY] == 14 and bagB[item.ORANGE_JUICE] == 2, 'the bags')
        assert(p:getCharVar(meds.varName(a, item.ECHO_DROPS)) == 0 and p:getCharVar(meds.varName(a, item.REMEDY)) == 0 and
            p:getCharVar(juice.varName(b, item.ORANGE_JUICE)) == 0, 'the counters are not empty')

        -- called again with empty counters: nothing moves, nothing is said
        said = {}
        assert(bags.convert(p, squad[1], counters, sayInto(said)) == 0 and #said == 0, 'a second call moved something')

        -- medicines traded on the co-op Hub come home in the counter: the next call moves them too (D16)
        p:setCharVar(meds.varName(a, item.ECHO_DROPS), 2)
        assert(bags.convert(p, squad[1], counters, sayInto({})) == 2 and bagOf(accid, a)[item.ECHO_DROPS] == 5, 'after the Hub')
        assert(p:getCharVar(meds.varName(a, item.ECHO_DROPS)) == 0, 'the Hub counter is not empty')

        -- the routines' view: the bag, per mate
        local stockA = meds.stock(p, a)
        assert(stockA[item.ECHO_DROPS] == 5 and stockA[item.REMEDY] == 14 and meds.stock(p, b)[item.ECHO_DROPS] == nil, 'medicines of each mate')
        assert(juice.stock(p, b)[item.ORANGE_JUICE] == 2 and juice.stock(p, a)[item.ORANGE_JUICE] == nil, 'juices of each mate')

        -- one is used: gone from the bag, and the view follows
        local took, left = bags.use(p, a, item.ECHO_DROPS)
        assert(took == true and left == 4 and meds.stock(p, a)[item.ECHO_DROPS] == 4, 'a use: ' .. tostring(left))
        local none, code = bags.use(p, b, item.ECHO_DROPS)
        assert(none == false and code == 'gone', 'a mate without the item gets nothing: ' .. tostring(code))

        -- !squad bags at level 3: how full each bag is
        said = {}
        bags.command(p, squad, '', { say = sayInto(said) })
        -- (each add makes its own plain stacks: the stack counts come from the C++ module, so only the lines are checked)
        local stacksA, stacksB = bags.used(p, a), bags.used(p, b)
        assert(stacksA > 0 and stacksB > 0, 'fixture: stacks in both bags')
        assert(has(said, string.format('1 Vega: %d of 150', stacksA)) and has(said, string.format('2 Altair: %d of 150', stacksB)),
            'status: ' .. table.concat(said, ' / '))
    end)

    it('level 3 while the bags cannot be reached: the counters stay, mates use nothing', function()
        local p     = spawn()
        local squad = squadOf(p, 'Vega')
        p:setCharVar(meds.varName(squad[1].id, item.ECHO_DROPS), 3)
        XiTroveTest.setBagsAvailable(false)
        assert(bags.convert(p, squad[1], counters, sayInto({})) == 0, 'counters moved without the bags')
        assert(p:getCharVar(meds.varName(squad[1].id, item.ECHO_DROPS)) == 3, 'the counter was touched')
        assert(next(meds.stock(p, squad[1].id)) == nil, 'a bag that cannot be read still gave a medicine')
        assert(bags.use(p, squad[1].id, item.ECHO_DROPS) == false, 'a use without the bags')
    end)

    -- (2026-12-09, B2, the owner's play test) level 3's starter gear: into the bag, worn through the mate's ordinary
    -- outfit (squad_equip, what the Gear view shows), only in an empty slot, once per mate; no level-1/2 starter mark.
    it('level 3: the starter gear goes into the bag and is worn in squad_equip, the outfit the Gear view shows', function()
        assert(type(GetSquad) == 'function' and type(SetSquadEquip) == 'function', 'this test build has no squad module')
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        local mateId   = squad[1].id
        local gear     = require('modules/custom/lua/squad_bag_gear')
        local SWORD, HARNESS, HELM = item.BRONZE_SWORD, 12568, 12497 -- (Leather Vest / Brass Hairpin: any gear works here)
        local fresh = function()
            for _, m in ipairs(GetSquad(p:getID())) do
                if m.id == mateId then
                    return m
                end
            end
        end

        local job = fresh().mjob
        assert(job and job > 0, 'fixture: the mate\'s job')
        SetSquadEquip(mateId, job, 4, HELM) -- (already wears a head piece: it stays)
        local mate = fresh()

        assert(gear.starter(p, mate, { [0] = SWORD, [4] = 13184, [5] = HARNESS }) == 3, 'three pieces into the bag')
        local worn = gear.outfits(p, mate.id)[job] or {}
        assert(worn[0] == SWORD and worn[5] == HARNESS, 'the starter pieces are worn in squad_equip')
        assert(worn[4] == HELM, 'a piece it already wore was replaced')
        assert(worn[gear.STARTER_MARK] == nil, 'the level-1/2 starter mark was set')
        assert(p:getCharVar('SQUAD_BEQJ_' .. mate.id) == 0, 'the old char vars were written')
        assert(bagOf(accid, mate.id)[SWORD] == 1 and bagOf(accid, mate.id)[13184] == 1, 'the pieces are in the bag')

        -- worn counts follow the outfit: taken off the ordinary way, it is no longer worn
        assert(gear.wornCount(p, fresh(), SWORD, nil) == 1, 'the sword is worn')
        SetSquadEquip(mate.id, job, 0, 0)
        assert(gear.wornCount(p, fresh(), SWORD, nil) == 0, 'the sword is still worn after it was taken off')

        -- once per mate
        assert(gear.starter(p, fresh(), { [0] = SWORD }) == 0 and bagOf(accid, mate.id)[SWORD] == 1, 'a second starter')
    end)

    -- (step 3) the map server's ammunition hook against the real bag. The mate is a stand-in table: no mate is called
    -- out in this file, so the C++ side (counting shots, stopping at 0) is covered by the Catch2 tests only.
    it('level 3: shots are taken out of the bag; the bag wins; the owner is told once at zero', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        local mateId   = squad[1].id
        local ARROW    = 17320 -- Iron Arrow
        local gear     = require('modules/custom/lua/squad_bag_gear')
        assert(bags.add(p, mateId, ARROW, 12, 'test') == true, 'fixture: arrows into the bag')

        local lv   = { SQUAD_ID = mateId }
        local mate =
        {
            getPacketName = function() return 'Vega' end,
            getLocalVar   = function(_, k) return lv[k] or 0 end,
            setLocalVar   = function(_, k, v) lv[k] = v end,
            getMaster     = function() return p end,
            getMainJob    = function() return xi.job.RNG end,
        }

        assert(gear.armAmmo(p, mate, squad[1], { [3] = ARROW }) == 12 and lv.SQUAD_AMMO_BAG == 1, 'armed: ' .. tostring(lv.SQUAD_AMMO_LEFT))

        lv.SQUAD_AMMO_LEFT = 9 -- what the map server counts after a Triple Shot
        xi.squad.onAmmoUsed(mate, ARROW, 3, 9)
        assert(bagOf(accid, mateId)[ARROW] == 9 and lv.SQUAD_AMMO_LEFT == 9, 'after three shots: ' .. tostring(bagOf(accid, mateId)[ARROW]))

        -- 8 of the 9 taken out with the Bag window meanwhile: the next shot empties the bag and the mate stops
        for _ = 1, 8 do
            assert(bags.use(p, mateId, ARROW) == true, 'fixture: taking arrows out')
        end

        lv.SQUAD_AMMO_LEFT = 8
        xi.squad.onAmmoUsed(mate, ARROW, 1, 8)
        assert((bagOf(accid, mateId)[ARROW] or 0) == 0 and lv.SQUAD_AMMO_LEFT == 0 and lv.SQUAD_AMMO_TOLD == 1, 'the bag did not win')

        -- one more shot reported (it cannot happen once the map server sees 0, but must do no harm)
        xi.squad.onAmmoUsed(mate, ARROW, 1, 0)
        assert(lv.SQUAD_AMMO_LEFT == 0 and (bagOf(accid, mateId)[ARROW] or 0) == 0, 'a shot from an empty bag')

        -- below level 3 nothing is counted
        setLevel(2)
        lv = { SQUAD_ID = mateId }
        assert(gear.armAmmo(p, mate, squad[1], { [3] = ARROW }) == 0 and lv.SQUAD_AMMO_BAG == nil, 'counted at level 2')
    end)

    -- (step 4) jugs, pet food, ninja tools and cards against the real bag, the real item data and the real hook the map
    -- server calls. The mate is a stand-in table; the map server's own side (ninjutsu refused without a tool) is not run here.
    it('level 3: jugs, pet food, ninja tools and cards come out of the bag', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        local mateId   = squad[1].id
        local items    = require('modules/custom/lua/squad_bag_items')
        local JUG      = xi.item.JUG_OF_CARROT_BROTH
        local BISCUIT  = xi.item.PET_FOOD_ALPHA_BISCUIT
        local SHIHEI   = xi.item.SHIHEI
        local FIRE     = xi.item.FIRE_CARD
        local TRUMP    = xi.item.TRUMP_CARD
        for _, put in ipairs({ { JUG, 2 }, { BISCUIT, 3 }, { SHIHEI, 5 }, { FIRE, 1 }, { TRUMP, 1 } }) do
            assert(bags.add(p, mateId, put[1], put[2], 'test') == true, 'fixture: item ' .. put[1] .. ' into the bag')
        end

        local lv     = { SQUAD_ID = mateId }
        local selfId = 990000 + mateId
        local mate   =
        {
            getID         = function() return selfId end,
            getPacketName = function() return 'Vega' end,
            getLocalVar   = function(_, k) return lv[k] or 0 end,
            setLocalVar   = function(_, k, v) lv[k] = v end,
            getMaster     = function() return p end,
            getMainJob    = function() return xi.job.BST end,
            getSubJob     = function() return xi.job.NIN end,
        }

        assert(items.arm(p, mate, mateId) == 5 and items.on(mate), 'arm')
        assert(items.count(mate, SHIHEI) == 5 and items.count(mate, JUG) == 2, 'the copy')

        -- the jug's pet comes from the real item data (item_weapon.subskill, GetSquadItemInfo)
        local info = GetSquadItemInfo(JUG)
        assert(info.valid and info.skill == 0 and info.subskill >= items.FIRST_JUG_PET, 'jug item data: subskill ' .. tostring(info.subskill))
        local jug, pet = items.jugFor(mate, 75)
        assert(jug == JUG and pet == info.subskill, 'jug: ' .. tostring(jug) .. ' pet ' .. tostring(pet))
        assert(items.jugFor(mate, info.level - 1) == nil, 'a jug above the level')
        assert(items.take(mate, jug, 1) and bagOf(accid, mateId)[JUG] == 1, 'one jug used')

        assert(items.biscuitFor(mate, 75) == BISCUIT and items.take(mate, BISCUIT, 1) and bagOf(accid, mateId)[BISCUIT] == 2, 'a biscuit')

        -- ninja tools: the hook the map server calls after it lowered the copy (Futae: two)
        lv['SQUAD_BAG_' .. SHIHEI] = 3
        xi.squad.onBagItemUsed(mate, SHIHEI, 2)
        assert(bagOf(accid, mateId)[SHIHEI] == 3, 'tools out of the bag: ' .. tostring(bagOf(accid, mateId)[SHIHEI]))

        -- cards: its own, then a Trump Card, then none
        assert(items.cardFor(mate, FIRE) == FIRE and items.take(mate, FIRE, 1), 'fire card')
        assert(items.cardFor(mate, FIRE) == TRUMP and items.take(mate, TRUMP, 1), 'trump card')
        assert(items.cardFor(mate, FIRE) == nil and (bagOf(accid, mateId)[FIRE] or 0) == 0 and (bagOf(accid, mateId)[TRUMP] or 0) == 0, 'no card left')

        -- a stack put in (as a trade does): the copy follows the bag
        assert(bags.add(p, mateId, FIRE, 4, 'test') == true, 'fixture: more cards')
        items.refill(p, mate, FIRE)
        assert(items.count(mate, FIRE) == 4 and items.cardFor(mate, FIRE) == FIRE, 'refill')

        -- below level 3 nothing is counted
        setLevel(2)
        lv = { SQUAD_ID = mateId }
        assert(items.arm(p, mate, mateId) == 0 and not items.on(mate), 'counted at level 2')
    end)

    -- (step 5, D14) the Gambit action "Use item": what the map server's request (SQUAD_ITEM_REQUEST) runs, against the real
    -- bag, the real counter and the real item script. The mate is a stand-in table; the map server's own side
    -- (G_REACTION::ITEM, the listener on a called mate) is not run here.
    it('Use item: level 3 out of the bag, level 2 out of the counter, nothing when there is none', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        local mateId   = squad[1].id
        local itemRule = require('modules/custom/lua/squad_item_rule')
        assert(SquadItemEngine ~= nil and SquadItemEngine() == 1, 'the map server marker SquadItemEngine')
        assert(itemRule.itemId('ECHO_DROPS') == item.ECHO_DROPS, 'the name ECHO_DROPS')

        local lv, effects = { SQUAD_ID = mateId }, {}
        local mate =
        {
            getPacketName   = function() return 'Vega' end,
            getLocalVar     = function(_, k) return lv[k] or 0 end,
            setLocalVar     = function(_, k, v) lv[k] = v end,
            getMaster       = function() return p end,
            isAlive         = function() return true end,
            getMaxMP        = function() return 100 end,
            hasStatusEffect = function(_, id) return effects[id] == true end,
            delStatusEffect = function(_, id) effects[id] = nil return true end,
            addStatusEffect = function(_, id) effects[id] = true return true end,
        }

        -- level 3: two Echo Drops in the bag, the counter (left from level 2) is not touched
        p:setCharVar(meds.varName(mateId, item.ECHO_DROPS), 4)
        assert(bags.add(p, mateId, item.ECHO_DROPS, 2, 'test') == true, 'fixture: Echo Drops into the bag')
        itemRule.onRequest(mate, item.ECHO_DROPS)
        assert(lv.SQUAD_ITEM_USED == 0 and bagOf(accid, mateId)[item.ECHO_DROPS] == 2, 'used without Silence')

        effects[xi.effect.SILENCE] = true
        itemRule.onRequest(mate, item.ECHO_DROPS)
        assert(lv.SQUAD_ITEM_USED == 1, 'not used while silenced')
        assert(effects[xi.effect.SILENCE] == nil, 'the real item script did not remove Silence')
        assert(bagOf(accid, mateId)[item.ECHO_DROPS] == 1, 'the bag: ' .. tostring(bagOf(accid, mateId)[item.ECHO_DROPS]))
        assert(p:getCharVar(meds.varName(mateId, item.ECHO_DROPS)) == 4, 'level 3 touched the counter')

        -- a juice out of the bag: Refresh
        assert(bags.add(p, mateId, item.ORANGE_JUICE, 1, 'test') == true, 'fixture: juice into the bag')
        itemRule.onRequest(mate, item.ORANGE_JUICE)
        assert(lv.SQUAD_ITEM_USED == 1 and effects[xi.effect.REFRESH] == true and (bagOf(accid, mateId)[item.ORANGE_JUICE] or 0) == 0, 'juice')

        -- the bag has no Remedy: nothing used (the counter does not stand in at level 3)
        effects[xi.effect.POISON] = true
        p:setCharVar(meds.varName(mateId, item.REMEDY), 3)
        itemRule.onRequest(mate, item.REMEDY)
        assert(lv.SQUAD_ITEM_USED == 0 and p:getCharVar(meds.varName(mateId, item.REMEDY)) == 3, 'Remedy from the counter at level 3')

        -- level 2: the counter, the bag is not touched
        setLevel(2)
        effects[xi.effect.SILENCE] = true
        itemRule.onRequest(mate, item.ECHO_DROPS)
        assert(lv.SQUAD_ITEM_USED == 1 and effects[xi.effect.SILENCE] == nil, 'level 2: not used')
        assert(p:getCharVar(meds.varName(mateId, item.ECHO_DROPS)) == 3, 'level 2: the counter')
        assert(bagOf(accid, mateId)[item.ECHO_DROPS] == 1, 'level 2 touched the bag')

        -- level 2 with an empty counter: nothing
        p:setCharVar(meds.varName(mateId, item.ECHO_DROPS), 0)
        effects[xi.effect.SILENCE] = true
        itemRule.onRequest(mate, item.ECHO_DROPS)
        assert(lv.SQUAD_ITEM_USED == 0 and effects[xi.effect.SILENCE] == true, 'level 2: used with none left')
    end)

    -- (step 6, D11/D12) the Squads menu's Food tab against the real bag and the real food data (squad_meals.lua M.uiLines),
    -- and the level-3 food modes (B.pickFood). The mate is a stand-in table.
    it('Food tab: level 3 lists the foods in the real bag; the modes; level 2 the unlock lists', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        local mate     = { id = squad[1].id, slot = 1, name = 'Vega', mjob = xi.job.BLM, jobs = { [xi.job.BLM] = { level = 30 } } }
        local meals    = require('modules/custom/lua/squad_meals')
        local deps     = { food = food, say = function() end, trusts = {}, chooseFood = function() return nil end }
        assert(bags.add(p, mate.id, item.APPLE_PIE, 3, 'test') == true and bags.add(p, mate.id, item.ECHO_DROPS, 2, 'test') == true, 'fixture: the bag')

        local lines = meals.uiLines(p, { mate }, 1, nil, nil, deps)
        local joined = table.concat(lines, '\n')
        assert(string.find(joined, 'squadfood:hdr|1|', 1, true), 'level 3 header: ' .. joined)
        assert(string.find(joined, 'squadfood:b|' .. item.APPLE_PIE .. '.3', 1, true) and not string.find(joined, tostring(item.ECHO_DROPS), 1, true),
            'the foods in the bag, not the medicine: ' .. joined)
        assert(not string.find(joined, 'squadfood:k|', 1, true), 'no unlock lists at level 3')

        lines = meals.uiLines(p, { mate }, 1, 'pick', tostring(item.APPLE_PIE), deps)
        assert(string.find(table.concat(lines, '\n'), 'note|ok|', 1, true) and p:getCharVar(meals.pickVar(mate.id)) == item.APPLE_PIE, 'pick from the bag')
        meals.uiLines(p, { mate }, 1, 'mode', '1', deps)
        assert(p:getCharVar(meals.modeVar(mate.id)) == 1, 'mode only this one')

        -- the eating side: the chosen food while there is one, then nothing (only this one)
        local lv  = { SQUAD_ID = mate.id }
        local mob =
        {
            getPacketName = function() return 'Vega' end,
            getLocalVar   = function(_, k) return lv[k] or 0 end,
            setLocalVar   = function(_, k, v) lv[k] = v end,
            getMaster     = function() return p end,
        }
        meals.onSpawn(p, mob, mate)
        assert((bags.pickFood(p, mob, food, meals) or {}).id == item.APPLE_PIE, 'the chosen food')
        for _ = 1, 3 do
            assert(bags.use(p, mate.id, item.APPLE_PIE) == true, 'fixture: eating the pies')
        end
        assert(bags.pickFood(p, mob, food, meals) == nil and lv.SQUAD_FOOD_OUTTOLD == 1, 'only this one: none left, nothing')

        -- level 2: the unlock lists, no bag line
        setLevel(2)
        joined = table.concat(meals.uiLines(p, { mate }, 1, nil, nil, deps), '\n')
        assert(string.find(joined, 'squadfood:hdr|0|', 1, true) and string.find(joined, 'squadfood:k|mage|', 1, true) and
            not string.find(joined, 'squadfood:b|', 1, true), 'level 2: ' .. joined)
    end)

    it('offers the Power Gi only after a successful Overnight Delivery', function()
        local p, accid = spawn()
        local squad = squadOf(p, 'Vega')
        local mate = squad[1]
        mate.mjob = xi.job.MNK
        mate.jobs = { [xi.job.MNK] = { level = 13 } }
        local rewards = require('modules/custom/lua/squad_rewards')
        local gi = xi.item.POWER_GI
        local cape = xi.item.WHITE_CAPE
        local log, quest = xi.questLog.WINDURST, xi.quest.id.windurst.OVERNIGHT_DELIVERY
        p:addGil(10000 - p:getGil())
        p:addQuest(log, quest)
        p:delQuest(log, quest)
        assert(not rewards.buy(p, mate, gi) and p:getGil() == 10000)
        p:completeQuest(log, quest)
        local rows = rewards.uiLines(p, squad, 1)
        assert(has(rows, string.format('%d.6500.0.1.32', gi)))
        assert(has(rows, string.format('%d~Overnight Delivery', gi)))
        assert(not has(rows, string.format('%d~Distant Loyalties', cape)))
        assert(rewards.buy(p, mate, gi))
        assert(not rewards.buy(p, mate, gi))
        assert(p:getGil() == 3500 and bagOf(accid, mate.id)[gi] == 1)
        p:completeQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.DISTANT_LOYALTIES)
        rows = rewards.uiLines(p, squad, 1)
        assert(has(rows, string.format('%d~Distant Loyalties', cape)))
        assert(has(rows, string.format('%d.16000.0.0.32768', cape)))
    end)

    -- (step 6b, D23) a copy of a one-time quest reward (Rare + Ex) bought into the real bag (squad_rewards.lua R.uiLines)
    it('Rewards: a Rare/Ex quest reward is bought into the real bag after its tier quest, once, for level x 500 gil', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        local mate     = { id = squad[1].id, slot = 1, name = 'Vega', mjob = xi.job.WAR, jobs = { [xi.job.WAR] = { level = 50 } } }
        local rewards  = require('modules/custom/lua/squad_rewards')
        local RAZOR    = xi.item.RAZOR_AXE
        assert(rewards.entry(RAZOR) ~= nil, 'fixture: Razor Axe is in the data')
        p:addGil(50000 - p:getGil())

        local joined = table.concat(rewards.uiLines(p, { mate }, 1, 'buy', tostring(RAZOR)), '\n')
        assert(string.find(joined, 'note|bad|', 1, true) and next(bagOf(accid, mate.id)) == nil and p:getGil() == 50000,
            'refused before the quest: ' .. joined)

        -- (D24) any job's AF1 quest opens every AF1 reward: SMN's The Puppet Master opens the WAR Razor Axe
        p:completeQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_PUPPET_MASTER)
        assert(not p:hasCompletedQuest(xi.questLog.BASTOK, xi.quest.id.bastok.THE_DOORMAN), 'fixture: The Doorman not done')
        joined = table.concat(rewards.uiLines(p, { mate }, 1, 'buy', tostring(RAZOR)), '\n')
        assert(string.find(joined, 'note|ok|', 1, true), 'bought: ' .. joined)
        assert(bagOf(accid, mate.id)[RAZOR] == 1 and p:getGil() == 30000, 'one Razor Axe in the real bag for 20000 gil')
        assert(string.find(joined, 'squadreward:r|' .. RAZOR .. '.20000.1.1', 1, true), 'listed as in the bag: ' .. joined)

        joined = table.concat(rewards.uiLines(p, { mate }, 1, 'buy', tostring(RAZOR)), '\n')
        assert(string.find(joined, 'already has', 1, true) and bagOf(accid, mate.id)[RAZOR] == 1 and p:getGil() == 30000,
            'not a second copy: ' .. joined)

        setLevel(2)
        joined = table.concat(rewards.uiLines(p, { mate }, 1), '\n')
        assert(string.find(joined, 'squadreward:hdr|0|', 1, true) and not string.find(joined, 'squadreward:r|', 1, true), 'level 2: ' .. joined)
    end)

    it('a mate whose bag holds anything is not deleted, at any level; an emptied one is', function()
        local p, accid = spawn()
        local squad    = squadOf(p, 'Vega')
        local mate     = squad[1].id
        assert(bags.convert(p, squad[1], counters) == 0, 'fixture: called at level 3')
        assert(bags.add(p, mate, item.ECHO_DROPS, 5, 'trade') == true, 'fixture: into the bag')
        assert(string.find(bags.deleteBlock(p, squad[1]) or '', '1 stack', 1, true), 'level 3, a stack: ' .. tostring(bags.deleteBlock(p, squad[1])))

        -- level 2: the bag is not shown, its contents are kept, the mate is kept
        setLevel(2)
        assert(next(meds.stock(p, mate)) == nil, 'level 2: the (empty) counters are read, not the bag')
        assert(bagOf(accid, mate)[item.ECHO_DROPS] == 5, 'going to level 2 touched the bag')
        assert(string.find(bags.deleteBlock(p, squad[1]) or '', 'level 3', 1, true), 'level 2, a stack: ' .. tostring(bags.deleteBlock(p, squad[1])))

        -- level 1 (no trove): the bag cannot be read: kept as well
        setLevel(1)
        XiTroveTest.setBagsAvailable(false)
        assert(bags.deleteBlock(p, squad[1]) ~= nil, 'level 1: deleted although the bag may hold something')
        XiTroveTest.setBagsAvailable(nil)

        setLevel(3)
        XiTroveTest.setBagsAvailable(false)
        assert(string.find(bags.deleteBlock(p, squad[1]) or '', 'cannot be read', 1, true), 'level 3, bags cannot be read: not deleted')
        XiTroveTest.setBagsAvailable(nil)

        for _ = 1, 5 do
            assert(bags.use(p, mate, item.ECHO_DROPS) == true, 'fixture: emptying the bag')
        end

        assert(bags.deleteBlock(p, squad[1]) == nil, 'an empty bag: the mate can be deleted')
        setLevel(2)
        assert(bags.deleteBlock(p, squad[1]) == nil, 'level 2, an empty bag: the mate can be deleted')
    end)

    it('food: the one it was told to eat if the bag has it, else the first food in the bag; never anything that is not food', function()
        local p     = spawn()
        local squad = squadOf(p, 'Vega')
        local mate  = squad[1].id
        local vars = { SQUAD_ID = mate, SQUAD_FOOD_PICK = 0 }
        local mob  = { getLocalVar = function(_, key) return vars[key] or 0 end }
        local meals = { foodScript = function(itemId) if itemId == 5555 then return 'Stand-in Stew', 600 end end }

        assert(bags.pickFood(p, mob, food, meals) == nil, 'an empty bag gave food')
        assert(bags.add(p, mate, item.ECHO_DROPS, 2, 'trade') and bags.add(p, mate, item.BRONZE_SWORD, 1, 'trade'), 'fixture')
        assert(bags.pickFood(p, mob, food, meals) == nil, 'a medicine or a sword was taken for food')
        assert(bags.add(p, mate, item.APPLE_PIE, 3, 'trade'), 'fixture: a listed food')
        local meal = bags.pickFood(p, mob, food, meals)
        assert(meal ~= nil and meal.id == item.APPLE_PIE and meal.duration > 0, 'the first food in the bag')
        -- a food the mate was told to eat, but the bag has none of it: still what the bag has
        vars.SQUAD_FOOD_PICK = 4456
        assert(bags.pickFood(p, mob, food, meals).id == item.APPLE_PIE, 'a chosen food that is not in the bag')
        vars.SQUAD_FOOD_PICK = item.APPLE_PIE
        assert(bags.pickFood(p, mob, food, meals).id == item.APPLE_PIE, 'the chosen food')
        -- eating uses one up
        local took, left = bags.use(p, mate, item.APPLE_PIE)
        assert(took == true and left == 2, 'eating: ' .. tostring(left))
    end)
end)
