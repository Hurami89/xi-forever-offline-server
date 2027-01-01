-----------------------------------
-- Both visits to Jaucribaix require zoning, even with short waits.
-----------------------------------
local moduleTest = require('scripts.tests.helpers.modules')

describe('Yomi Okuri handoff', function()
    it('handles saved timers and preserves both zone requirements', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.NORG, job = xi.job.SAM, level = 60 })
        local quest = moduleTest.container('scripts/quests/outlands/SAM_AF2_Yomi_Okuri')
        local start = quest.sections[1][xi.zone.NORG]
        local active = quest.sections[2][xi.zone.NORG]
        local ok, config = pcall(require, 'modules/custom/lua/quest_waits_config')
        local short = not ok or config.short ~= false
        local deadline = GetSystemTime() + 7200

        quest:setMustZone(player)
        quest:setVar(player, 'Timer', deadline)
        assert(start['Jaucribaix'].onTrigger(player, nil).id == 142)
        player:gotoZone(xi.zone.YUHTUNGA_JUNGLE)
        player:gotoZone(xi.zone.NORG)
        assert(not quest:getMustZone(player))
        if not short then
            assert(start['Jaucribaix'].onTrigger(player, nil).id == 142)
            quest:setVar(player, 'Timer', 0)
        end

        assert(start['Jaucribaix'].onTrigger(player, nil).id == 146)
        start.onEventFinish[146](player, 146, 1, nil)
        quest:setVar(player, 'Prog', 3)
        player:addKeyItem(xi.keyItem.YOMOTSU_FEATHER)
        assert(active['Jaucribaix'].onTrigger(player, nil).id == 152)
        active.onEventFinish[152](player, 152, 0, nil)
        assert(not player:hasKeyItem(xi.keyItem.YOMOTSU_FEATHER))
        assert(quest:getMustZone(player))
        quest:setVar(player, 'Wait', deadline)
        assert(active['Jaucribaix'].onTrigger(player, nil).id == 153)
        assert(quest:getVar(player, 'Wait') == deadline)
        player:gotoZone(xi.zone.YUHTUNGA_JUNGLE)
        player:gotoZone(xi.zone.NORG)
        assert(not quest:getMustZone(player))
        if not short then
            assert(active['Jaucribaix'].onTrigger(player, nil).id == 153)
            assert(quest:getVar(player, 'Wait') == deadline)
            quest:setVar(player, 'Wait', 0)
        end

        assert(active['Jaucribaix'].onTrigger(player, nil).id == 154)
        active.onEventFinish[154](player, 154, 0, nil)
        assert(player:hasKeyItem(xi.keyItem.YOMOTSU_HIRASAKA))
        assert(quest:getVar(player, 'Prog') == 5)
        assert(active['Jaucribaix'].onTrigger(player, nil).id == 155)
    end)
end)
